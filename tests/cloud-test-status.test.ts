import { describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  buildCloudTestSnapshot,
  cloudTestSlotsDir,
  formatCloudTestsStatusLine,
  listActiveCloudTests,
  runCloudTest,
} from "../src/core/cloud-test";
import { parseConfig } from "../src/core/config";
import { buildCloudTestSnapshot as engineBuildCloudTestSnapshot } from "../src/core/engine";
import { runCommand } from "../src/core/exec";
import { buildTerminalEnvArgs } from "../src/core/rex";
import type { TaskRecord } from "../src/core/types";

async function git(cwd: string, ...args: string[]): Promise<string> {
  const res = await runCommand(["git", "-C", cwd, ...args], { timeoutMs: 15_000 });
  if (res.exitCode !== 0) {
    throw new Error(`git ${args.join(" ")} failed: ${res.stderr}`);
  }
  return res.stdout.trim();
}

async function createRepoWithOrigin(baseDir: string, name = "work"): Promise<{ originDir: string; repoDir: string }> {
  const originDir = join(baseDir, `${name}-origin.git`);
  const repoDir = join(baseDir, name);
  await runCommand(["git", "init", "--bare", originDir], { timeoutMs: 15_000 });
  await runCommand(["git", "init", "-b", "main", repoDir], { timeoutMs: 15_000 });
  await git(repoDir, "config", "user.email", "test@example.com");
  await git(repoDir, "config", "user.name", "Test");
  writeFileSync(join(repoDir, "README.md"), "hello\n", "utf8");
  await git(repoDir, "add", "README.md");
  await git(repoDir, "commit", "-m", "initial commit");
  await git(repoDir, "remote", "add", "origin", originDir);
  await git(repoDir, "push", "-u", "origin", "main");
  return { originDir, repoDir };
}

function createLifecycleObservingMockGrok(
  baseDir: string,
  slotsDir: string
): { binPath: string; startingPath: string; runningPath: string } {
  const startingPath = join(baseDir, "slot-at-send.json");
  const runningPath = join(baseDir, "slot-at-get.json");
  const binPath = join(baseDir, "mock-grok-lifecycle");

  const script = `#!${process.execPath}
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const slotsDir = ${JSON.stringify(slotsDir)};
const startingPath = ${JSON.stringify(startingPath)};
const runningPath = ${JSON.stringify(runningPath)};
const args = process.argv.slice(2);

if (args[0] === "--trust" && args[1] === "cloud" && args[2] === "send") {
  writeFileSync(startingPath, readFileSync(join(slotsDir, "slot-1.lock"), "utf8"), "utf8");
  console.log(JSON.stringify({
    bcId: "bc-lifecycle-1",
    url: "https://cursor.com/agents/bc-lifecycle-1",
    branch: "main",
    worktreeBranch: null,
  }));
  process.exit(0);
}

if (args[0] === "cloud" && args[1] === "get") {
  writeFileSync(runningPath, readFileSync(join(slotsDir, "slot-1.lock"), "utf8"), "utf8");
  console.log(JSON.stringify({ bcId: "bc-lifecycle-1", status: "FINISHED" }));
  process.exit(0);
}

if (args[0] === "cloud" && args[1] === "transcript") {
  console.log(JSON.stringify({
    role: "tool",
    message: {
      content: [{
        type: "text",
        text: JSON.stringify({
          tool_name: "run_terminal_cmd",
          tool_result: {
            resultType: "runTerminalCommandV2Result",
            value: { exitCode: 0, output: "ok\\nK9_CLOUD_TEST_EXIT=0\\n" },
          },
        }),
      }],
    },
  }));
  process.exit(0);
}

process.exit(1);
`;
  writeFileSync(binPath, script, "utf8");
  chmodSync(binPath, 0o755);
  return { binPath, startingPath, runningPath };
}

function makeTask(
  overrides: Partial<Pick<TaskRecord, "id" | "status" | "worktree_path" | "repo_key" | "updated_at">> & { id: string }
): Pick<TaskRecord, "id" | "status" | "worktree_path" | "repo_key" | "updated_at"> {
  return {
    status: "running",
    worktree_path: null,
    repo_key: null,
    updated_at: "2026-01-01T00:00:00.000Z",
    ...overrides,
  };
}

describe("cloud-test lockfile lifecycle and live status reporting", () => {
  test("transitions slot lockfile from starting to running with bcId, url, taskId, projectId, and repoKey", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-lifecycle-"));
    const prevTaskId = process.env.K9_TASK_ID;
    try {
      const { repoDir } = await createRepoWithOrigin(dir, "heeler");
      const k9Home = join(dir, "k9-home");
      const slotsDir = cloudTestSlotsDir(k9Home);
      const cfgPath = join(k9Home, "config.toml");
      mkdirSync(k9Home, { recursive: true });
      writeFileSync(
        cfgPath,
        `[projects.heeler]
name = "Heeler"

[projects.heeler.repos.heeler-app]
repo = "org/heeler"
repo_path = "${repoDir}"
platform = "ios"
`,
        "utf8"
      );

      const { binPath, startingPath, runningPath } = createLifecycleObservingMockGrok(dir, slotsDir);
      process.env.K9_TASK_ID = "pr-1476";

      const result = await runCloudTest({
        repo: repoDir,
        cmd: "make test-ci-macos-unit",
        configPath: cfgPath,
        slotsDir,
        pollSec: 0.01,
        timeoutSec: 10,
        grokBin: binPath,
        onStderr: () => {},
      });

      expect(result.ok).toBe(true);
      expect(result.bcId).toBe("bc-lifecycle-1");
      expect(result.url).toBe("https://cursor.com/agents/bc-lifecycle-1");

      const startingSlot = JSON.parse(readFileSync(startingPath, "utf8"));
      expect(startingSlot.slot).toBe(1);
      expect(startingSlot.pid).toBe(process.pid);
      expect(startingSlot.status).toBe("starting");
      expect(startingSlot.cmd).toBe("make test-ci-macos-unit");
      expect(startingSlot.taskId).toBe("pr-1476");
      expect(startingSlot.projectId).toBe("heeler");
      expect(startingSlot.repoKey).toBe("heeler-app");
      expect(startingSlot.bcId).toBeUndefined();
      expect(startingSlot.url).toBeUndefined();
      expect(typeof startingSlot.startedAt).toBe("string");
      expect(startingSlot.startedAt.length).toBeGreaterThan(0);

      const runningSlot = JSON.parse(readFileSync(runningPath, "utf8"));
      expect(runningSlot.slot).toBe(1);
      expect(runningSlot.pid).toBe(process.pid);
      expect(runningSlot.startedAt).toBe(startingSlot.startedAt);
      expect(runningSlot.status).toBe("running");
      expect(runningSlot.cmd).toBe("make test-ci-macos-unit");
      expect(runningSlot.taskId).toBe("pr-1476");
      expect(runningSlot.projectId).toBe("heeler");
      expect(runningSlot.repoKey).toBe("heeler-app");
      expect(runningSlot.bcId).toBe("bc-lifecycle-1");
      expect(runningSlot.url).toBe("https://cursor.com/agents/bc-lifecycle-1");

      expect(listActiveCloudTests(k9Home)).toEqual([]);
    } finally {
      if (prevTaskId === undefined) {
        delete process.env.K9_TASK_ID;
      } else {
        process.env.K9_TASK_ID = prevTaskId;
      }
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("listActiveCloudTests filters dead PIDs without mutating files and sorts by slot ascending", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-list-"));
    try {
      const slotsDir = cloudTestSlotsDir(dir);
      mkdirSync(slotsDir, { recursive: true });

      const deadProc = Bun.spawn([process.execPath, "-e", "process.exit(0)"], {
        stdout: "ignore",
        stderr: "ignore",
      });
      await deadProc.exited;
      const deadPid = deadProc.pid;

      const deadLockPath = join(slotsDir, "slot-1.lock");
      writeFileSync(
        deadLockPath,
        JSON.stringify({
          slot: 1,
          pid: deadPid,
          startedAt: "2026-01-01T00:00:00.000Z",
          repo: "/tmp/dead-repo",
          cmd: "make dead",
          status: "running",
        }),
        "utf8"
      );
      writeFileSync(
        join(slotsDir, "slot-3.lock"),
        JSON.stringify({
          slot: 3,
          pid: process.pid,
          startedAt: "2026-01-01T00:02:00.000Z",
          repo: "/tmp/repo-3",
          cmd: "swift test",
          bcId: "bc-3",
          url: "https://cursor.com/agents/bc-3",
          status: "running",
        }),
        "utf8"
      );
      writeFileSync(
        join(slotsDir, "slot-2.lock"),
        JSON.stringify({
          slot: 2,
          pid: process.pid,
          startedAt: "2026-01-01T00:01:00.000Z",
          repo: "/tmp/repo-2",
          cmd: "make test",
          taskId: "pr-99",
          status: "starting",
        }),
        "utf8"
      );
      writeFileSync(join(slotsDir, "slot-4.lock"), "{broken json", "utf8");
      writeFileSync(join(slotsDir, ".slot-2.tmp"), JSON.stringify({ pid: process.pid }), "utf8");

      const active = listActiveCloudTests(dir);
      expect(active).toEqual([
        {
          slot: 2,
          pid: process.pid,
          startedAt: "2026-01-01T00:01:00.000Z",
          repo: "/tmp/repo-2",
          cmd: "make test",
          taskId: "pr-99",
          projectId: null,
          repoKey: null,
          bcId: null,
          url: null,
          status: "starting",
        },
        {
          slot: 3,
          pid: process.pid,
          startedAt: "2026-01-01T00:02:00.000Z",
          repo: "/tmp/repo-3",
          cmd: "swift test",
          taskId: null,
          projectId: null,
          repoKey: null,
          bcId: "bc-3",
          url: "https://cursor.com/agents/bc-3",
          status: "running",
        },
      ]);
      expect(existsSync(deadLockPath)).toBe(true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("buildCloudTestSnapshot enriches missing task_id via worktree_path realpath matching and sets cloud_test_limit", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-snapshot-"));
    const prevEnvLimit = process.env.K9_CLOUD_TEST_MAX_CONCURRENCY;
    try {
      delete process.env.K9_CLOUD_TEST_MAX_CONCURRENCY;
      const realRepoDir = join(dir, "real-repo");
      const wtDir = join(dir, "worktrees", "pr-1476");
      const wtSymlink = join(dir, "wt-link");
      const archivedWtDir = join(dir, "worktrees", "pr-old");
      mkdirSync(realRepoDir, { recursive: true });
      mkdirSync(wtDir, { recursive: true });
      mkdirSync(archivedWtDir, { recursive: true });
      symlinkSync(wtDir, wtSymlink);

      const slotsDir = cloudTestSlotsDir(dir);
      mkdirSync(slotsDir, { recursive: true });

      writeFileSync(
        join(slotsDir, "slot-1.lock"),
        JSON.stringify({
          slot: 1,
          pid: process.pid,
          startedAt: "2026-01-01T00:00:00.000Z",
          repo: wtSymlink,
          cmd: "make test-ci-macos-unit",
          bcId: "bc-1476",
          url: "https://cursor.com/agents/bc-1476",
          status: "running",
        }),
        "utf8"
      );
      writeFileSync(
        join(slotsDir, "slot-2.lock"),
        JSON.stringify({
          slot: 2,
          pid: process.pid,
          startedAt: "2026-01-01T00:01:00.000Z",
          repo: archivedWtDir,
          cmd: "swift test",
          status: "starting",
        }),
        "utf8"
      );

      const cfg = parseConfig(`cloud_test_max_concurrency = 3

[projects.heeler]
name = "Heeler"

[projects.heeler.repos.heeler-app]
repo = "org/heeler"
repo_path = "${realRepoDir}"
worktree_root = "${join(dir, "worktrees")}"
platform = "ios"
`);

      const tasks = [
        makeTask({
          id: "pr-1476",
          status: "running",
          worktree_path: wtDir,
          repo_key: "heeler-app",
        }),
        makeTask({
          id: "pr-old",
          status: "archived",
          worktree_path: archivedWtDir,
          repo_key: "heeler-app",
        }),
      ];

      expect(engineBuildCloudTestSnapshot).toBe(buildCloudTestSnapshot);
      const snapshot = buildCloudTestSnapshot(cfg, tasks, dir);
      expect(snapshot.cloud_test_limit).toBe(3);
      expect(snapshot.cloud_tests).toEqual([
        {
          slot: 1,
          pid: process.pid,
          started_at: "2026-01-01T00:00:00.000Z",
          repo: wtSymlink,
          cmd: "make test-ci-macos-unit",
          task_id: "pr-1476",
          project_id: "heeler",
          repo_key: "heeler-app",
          bc_id: "bc-1476",
          url: "https://cursor.com/agents/bc-1476",
          status: "running",
        },
        {
          slot: 2,
          pid: process.pid,
          started_at: "2026-01-01T00:01:00.000Z",
          repo: archivedWtDir,
          cmd: "swift test",
          task_id: null,
          project_id: "heeler",
          repo_key: "heeler-app",
          bc_id: null,
          url: null,
          status: "starting",
        },
      ]);

      expect(formatCloudTestsStatusLine([], 3)).toBe("Cloud tests: 0/3");
      expect(formatCloudTestsStatusLine([snapshot.cloud_tests[0]], 2)).toBe(
        "Cloud tests: 1/2 running (pr-1476: make test-ci-macos-unit)"
      );
      expect(formatCloudTestsStatusLine(snapshot.cloud_tests, 3)).toBe(
        "Cloud tests: 2/3 running (pr-1476: make test-ci-macos-unit, heeler-app: swift test)"
      );
    } finally {
      if (prevEnvLimit === undefined) {
        delete process.env.K9_CLOUD_TEST_MAX_CONCURRENCY;
      } else {
        process.env.K9_CLOUD_TEST_MAX_CONCURRENCY = prevEnvLimit;
      }
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("buildTerminalEnvArgs appends K9_TASK_ID when taskId is provided", () => {
    expect(buildTerminalEnvArgs("pr-1476").slice(-2)).toEqual(["--env", "K9_TASK_ID=pr-1476"]);
    expect(buildTerminalEnvArgs("   ")).not.toContain("K9_TASK_ID=");
    expect(buildTerminalEnvArgs(null).some((arg) => arg.startsWith("K9_TASK_ID="))).toBe(false);
  });
});
