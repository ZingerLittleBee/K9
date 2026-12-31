import { describe, expect, test } from "bun:test";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  buildCloudTestPrompt,
  extractSentinelExitCode,
  parseCloudTestArgs,
  parseCloudTranscript,
  runCloudTest,
} from "../src/core/cloud-test";
import { runCommand } from "../src/core/exec";

const REPO_ROOT = join(import.meta.dir, "..");

async function git(cwd: string, ...args: string[]): Promise<string> {
  const res = await runCommand(["git", "-C", cwd, ...args], { timeoutMs: 15_000 });
  if (res.exitCode !== 0) {
    throw new Error(`git ${args.join(" ")} failed: ${res.stderr}`);
  }
  return res.stdout.trim();
}

async function createRepoWithOrigin(baseDir: string): Promise<{ originDir: string; repoDir: string }> {
  const originDir = join(baseDir, "origin.git");
  const repoDir = join(baseDir, "work");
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

async function originBranches(originDir: string): Promise<string[]> {
  const out = await git(originDir, "for-each-ref", "--format=%(refname:short)", "refs/heads");
  return out ? out.split("\n").map((s) => s.trim()).filter(Boolean) : [];
}

interface MockGrokConfig {
  send: {
    bcId: string;
    url: string;
    branch: string;
    worktreeBranch?: string | null;
  };
  createOriginBranch?: string;
  originDir?: string;
  statuses: string[];
  transcriptLines: unknown[];
}

function createMockGrok(baseDir: string, config: MockGrokConfig): { binPath: string; logPath: string } {
  const configPath = join(baseDir, "mock-grok-config.json");
  const statePath = join(baseDir, "mock-grok-state.json");
  const logPath = join(baseDir, "mock-grok-calls.json");
  const binPath = join(baseDir, "mock-grok");

  writeFileSync(configPath, JSON.stringify(config), "utf8");
  writeFileSync(statePath, JSON.stringify({ getCalls: 0 }), "utf8");
  writeFileSync(logPath, JSON.stringify([]), "utf8");

  const script = `#!${process.execPath}
import { readFileSync, writeFileSync } from "node:fs";

const cfg = JSON.parse(readFileSync(${JSON.stringify(configPath)}, "utf8"));
const state = JSON.parse(readFileSync(${JSON.stringify(statePath)}, "utf8"));
const calls = JSON.parse(readFileSync(${JSON.stringify(logPath)}, "utf8"));
const args = process.argv.slice(2);
calls.push(args);
writeFileSync(${JSON.stringify(logPath)}, JSON.stringify(calls), "utf8");

if (args[0] === "--trust" && args[1] === "cloud" && args[2] === "send") {
  if (cfg.createOriginBranch && cfg.originDir) {
    const head = Bun.spawnSync(["git", "-C", process.cwd(), "rev-parse", "HEAD"], { stdout: "pipe" });
    const sha = head.stdout.toString().trim();
    Bun.spawnSync(["git", "-C", cfg.originDir, "branch", "-f", cfg.createOriginBranch, sha]);
  }
  console.log(JSON.stringify(cfg.send));
  process.exit(0);
}

if (args[0] === "cloud" && args[1] === "get") {
  const idx = Math.min(state.getCalls, cfg.statuses.length - 1);
  state.getCalls += 1;
  writeFileSync(${JSON.stringify(statePath)}, JSON.stringify(state), "utf8");
  console.log(JSON.stringify({ bcId: cfg.send.bcId, status: cfg.statuses[idx] }));
  process.exit(0);
}

if (args[0] === "cloud" && args[1] === "transcript") {
  for (const line of cfg.transcriptLines) {
    console.log(typeof line === "string" ? line : JSON.stringify(line));
  }
  process.exit(0);
}

console.error("unexpected args: " + JSON.stringify(args));
process.exit(1);
`;

  writeFileSync(binPath, script, "utf8");
  chmodSync(binPath, 0o755);
  return { binPath, logPath };
}

function terminalToolEntry(value: { exitCode?: number; output?: string; outputRaw?: string }, command = "make test") {
  return {
    role: "tool",
    message: {
      content: [
        {
          type: "text",
          text: JSON.stringify({
            tool_name: "run_terminal_cmd",
            tool_args: { command },
            tool_result: {
              resultType: "runTerminalCommandV2Result",
              value,
            },
          }),
        },
      ],
    },
  };
}

function readFileToolEntry(contents: string, targetFile = "/tmp/k9-cloud-test-result.txt") {
  return {
    role: "tool",
    message: {
      content: [
        {
          type: "text",
          text: JSON.stringify({
            tool_name: "read_file",
            tool_args: { target_file: targetFile },
            tool_result: {
              resultType: "readFileResult",
              value: { contents },
            },
          }),
        },
      ],
    },
  };
}

describe("cloud-test argument parsing and transcript parsing", () => {
  test("parses flags, defaults, help, and trailing command after --", () => {
    const parsed = parseCloudTestArgs(["--repo", "/tmp/r", "--model", "grok-4.6", "--dirty", "--", "make", "test"]);
    expect(parsed.help).toBe(false);
    expect(parsed.repo).toBe("/tmp/r");
    expect(parsed.model).toBe("grok-4.6");
    expect(parsed.dirty).toBe(true);
    expect(parsed.timeoutSec).toBe(1800);
    expect(parsed.pollSec).toBe(10);
    expect(parsed.keepBranch).toBe(false);
    expect(parsed.json).toBe(false);
    expect(parsed.cmd).toBe("make test");

    const singleShell = parseCloudTestArgs(["--", "echo hi && true"]);
    expect(singleShell.cmd).toBe("echo hi && true");

    const help = parseCloudTestArgs(["--help"]);
    expect(help.help).toBe(true);

    expect(() => parseCloudTestArgs(["--cmd", "echo a", "--", "echo", "b"])).toThrow();
    expect(() => parseCloudTestArgs(["--timeout", "0", "--cmd", "echo a"])).toThrow();
    expect(() => parseCloudTestArgs([])).toThrow();
  });

  test("builds deterministic two-step runner prompt without using $status", () => {
    const prompt = buildCloudTestPrompt("make test-ci-macos-unit");
    expect(prompt).toContain("Do NOT edit");
    expect(prompt).toContain("Do NOT create git commits");
    expect(prompt).toContain("> /tmp/k9-cloud-test.log 2>&1");
    expect(prompt).toContain("rc=$?");
    expect(prompt).toContain("/tmp/k9-cloud-test-result.txt");
    expect(prompt).toContain("K9_CLOUD_TEST_EXIT=$rc");
    expect(prompt).toContain("tail -n 120 /tmp/k9-cloud-test.log");
    expect(prompt).toContain("cat /tmp/k9-cloud-test-result.txt");
    expect(prompt).toContain("make test-ci-macos-unit");
    expect(prompt).not.toContain("$status");
  });

  test("parses sentinel exit code for pass, fail, truncated output, and multiple commands", () => {
    expect(extractSentinelExitCode("ok\nK9_CLOUD_TEST_EXIT=0\n")).toBe(0);
    expect(extractSentinelExitCode("K9_CLOUD_TEST_EXIT=0\nK9_CLOUD_TEST_EXIT=3\n")).toBe(3);

    const passTranscript = [
      JSON.stringify({ role: "user", message: { content: [{ text: "run" }] } }),
      JSON.stringify(terminalToolEntry({ exitCode: 1, output: "earlier fail\nK9_CLOUD_TEST_EXIT=1\n" })),
      JSON.stringify(terminalToolEntry({ exitCode: 0, output: "all passed\nK9_CLOUD_TEST_EXIT=0\n" })),
    ].join("\n");
    const passParsed = parseCloudTranscript(passTranscript);
    expect(passParsed.found).toBe(true);
    expect(passParsed.sentinelExitCode).toBe(0);
    expect(passParsed.exitCode).toBe(0);
    expect(passParsed.output).toContain("all passed");

    const failOverridesZero = parseCloudTranscript(
      JSON.stringify(terminalToolEntry({ exitCode: 0, output: "FAIL testA\nK9_CLOUD_TEST_EXIT=2\n" }))
    );
    expect(failOverridesZero.found).toBe(true);
    expect(failOverridesZero.sentinelExitCode).toBe(2);
    expect(failOverridesZero.toolExitCode).toBe(0);
    expect(failOverridesZero.exitCode).toBe(2);

    const truncatedFallback = parseCloudTranscript(
      JSON.stringify(
        terminalToolEntry({
          exitCode: 5,
          output: "... truncated output without sentinel ...",
          outputRaw: "... truncated raw ...",
        })
      )
    );
    expect(truncatedFallback.found).toBe(true);
    expect(truncatedFallback.sentinelExitCode).toBeNull();
    expect(truncatedFallback.toolExitCode).toBe(5);
    expect(truncatedFallback.exitCode).toBe(5);

    const rawSentinel = parseCloudTranscript(
      JSON.stringify(
        terminalToolEntry({
          exitCode: 0,
          output: "... truncated ...",
          outputRaw: "tail\nK9_CLOUD_TEST_EXIT=7\n",
        })
      )
    );
    expect(rawSentinel.sentinelExitCode).toBe(7);
    expect(rawSentinel.exitCode).toBe(7);

    const strippedThenCat = parseCloudTranscript(
      [
        JSON.stringify(terminalToolEntry({ exitCode: 0, output: "", outputRaw: "" })),
        JSON.stringify(
          terminalToolEntry({
            exitCode: 1,
            output: "K9_CLOUD_TEST_EXIT=1\n--- K9_CLOUD_TEST_FAILURES ---\nFAIL FooTests\n",
            outputRaw: "K9_CLOUD_TEST_EXIT=1\n--- K9_CLOUD_TEST_FAILURES ---\nFAIL FooTests\n",
          })
        ),
      ].join("\n")
    );
    expect(strippedThenCat.found).toBe(true);
    expect(strippedThenCat.exitCode).toBe(1);
    expect(strippedThenCat.output).toContain("FAIL FooTests");

    const catThenStripped = parseCloudTranscript(
      [
        JSON.stringify(
          terminalToolEntry({
            exitCode: 1,
            output: "K9_CLOUD_TEST_EXIT=1\nFAIL BarTests\n",
          })
        ),
        JSON.stringify(terminalToolEntry({ exitCode: 0, output: "", outputRaw: "" })),
      ].join("\n")
    );
    expect(catThenStripped.found).toBe(true);
    expect(catThenStripped.exitCode).toBe(1);
    expect(catThenStripped.output).toContain("FAIL BarTests");

    const singleStripped = parseCloudTranscript(
      JSON.stringify(terminalToolEntry({ exitCode: 0, output: "", outputRaw: "" }))
    );
    expect(singleStripped.found).toBe(true);
    expect(singleStripped.outputDropped).toBe(true);
    expect(singleStripped.exitCode).toBeNull();

    const readFileFallback = parseCloudTranscript(
      [
        JSON.stringify(terminalToolEntry({ exitCode: 0, output: "", outputRaw: "" })),
        JSON.stringify(readFileToolEntry("K9_CLOUD_TEST_EXIT=0\n--- K9_CLOUD_TEST_TAIL ---\n7097 tests passed\n")),
      ].join("\n")
    );
    expect(readFileFallback.found).toBe(true);
    expect(readFileFallback.exitCode).toBe(0);
    expect(readFileFallback.output).toContain("7097 tests passed");
  });
});

describe("runCloudTest end-to-end flows with mock grok", () => {
  test("clean pushed branch runs without --push and prints bcId/url to stderr", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-clean-"));
    try {
      const { originDir, repoDir } = await createRepoWithOrigin(dir);
      const { binPath, logPath } = createMockGrok(dir, {
        send: {
          bcId: "bc-clean-1",
          url: "https://cursor.com/agents/bc-clean-1",
          branch: "main",
          worktreeBranch: null,
        },
        statuses: ["CREATING", "RUNNING", "FINISHED"],
        transcriptLines: [
          terminalToolEntry({ exitCode: 0, output: "7097 tests passed\nK9_CLOUD_TEST_EXIT=0\n" }),
        ],
      });

      const stderrLines: string[] = [];
      const res = await runCloudTest({
        repo: repoDir,
        cmd: "make test-ci-macos-unit",
        pollSec: 0.01,
        timeoutSec: 10,
        grokBin: binPath,
        onStderr: (line) => stderrLines.push(line),
      });

      expect(res.ok).toBe(true);
      expect(res.exitCode).toBe(0);
      expect(res.bcId).toBe("bc-clean-1");
      expect(res.url).toBe("https://cursor.com/agents/bc-clean-1");
      expect(res.status).toBe("FINISHED");
      expect(res.branch).toBe("main");
      expect(res.worktreeBranch).toBeNull();
      expect(res.output).toContain("7097 tests passed");
      expect(stderrLines.some((l) => l.includes("bc-clean-1") && l.includes("https://cursor.com/agents/bc-clean-1"))).toBe(true);

      const calls = JSON.parse(readFileSync(logPath, "utf8")) as string[][];
      expect(calls[0].slice(0, 3)).toEqual(["--trust", "cloud", "send"]);
      expect(calls[0]).toContain("--model");
      expect(calls[0]).toContain("grok-4.7");
      expect(calls[0]).not.toContain("--push");
      expect(await originBranches(originDir)).toEqual(["main"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("refuses dirty worktree, ahead commits, unpushed branch, detached HEAD, and non-git dir without --dirty", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-refuse-"));
    try {
      const { repoDir } = await createRepoWithOrigin(dir);
      const { binPath, logPath } = createMockGrok(dir, {
        send: { bcId: "bc-never", url: "https://example.test", branch: "main" },
        statuses: ["FINISHED"],
        transcriptLines: [],
      });

      writeFileSync(join(repoDir, "dirty.txt"), "x\n", "utf8");
      const dirtyRes = await runCloudTest({ repo: repoDir, cmd: "echo hi", grokBin: binPath });
      expect(dirtyRes.ok).toBe(false);
      expect(dirtyRes.exitCode).toBe(2);
      expect(dirtyRes.error).toContain("--dirty");

      await git(repoDir, "add", "dirty.txt");
      await git(repoDir, "commit", "-m", "unpushed commit");
      const aheadRes = await runCloudTest({ repo: repoDir, cmd: "echo hi", grokBin: binPath });
      expect(aheadRes.ok).toBe(false);
      expect(aheadRes.exitCode).toBe(2);
      expect(aheadRes.error).toContain("ahead");

      await git(repoDir, "checkout", "-b", "feat/local-only");
      const unpushedBranchRes = await runCloudTest({ repo: repoDir, cmd: "echo hi", grokBin: binPath });
      expect(unpushedBranchRes.ok).toBe(false);
      expect(unpushedBranchRes.exitCode).toBe(2);
      expect(unpushedBranchRes.error).toContain("origin/feat/local-only");

      await git(repoDir, "checkout", "--detach", "HEAD");
      const detachedRes = await runCloudTest({ repo: repoDir, cmd: "echo hi", dirty: true, grokBin: binPath });
      expect(detachedRes.ok).toBe(false);
      expect(detachedRes.exitCode).toBe(2);
      expect(detachedRes.error).toContain("detached HEAD");

      const nonGitDir = join(dir, "plain");
      await runCommand(["mkdir", "-p", nonGitDir]);
      const nonGitRes = await runCloudTest({ repo: nonGitDir, cmd: "echo hi", grokBin: binPath });
      expect(nonGitRes.ok).toBe(false);
      expect(nonGitRes.exitCode).toBe(2);
      expect(nonGitRes.error).toContain("Not a git repository");

      const calls = JSON.parse(readFileSync(logPath, "utf8")) as string[][];
      expect(calls).toEqual([]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--dirty auto-deletes cursor/cloud-agent-* branch, passes --push only when unpushed, and honors cursor/cloud-agent-* guard", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-dirty-"));
    try {
      const { originDir, repoDir } = await createRepoWithOrigin(dir);
      writeFileSync(join(repoDir, "local.txt"), "uncommitted\n", "utf8");

      const tempBranch1 = "cursor/cloud-agent-abc123";
      const mock1 = createMockGrok(dir, {
        send: {
          bcId: "bc-dirty-1",
          url: "https://cursor.com/agents/bc-dirty-1",
          branch: "main",
          worktreeBranch: tempBranch1,
        },
        createOriginBranch: tempBranch1,
        originDir,
        statuses: ["FINISHED"],
        transcriptLines: [terminalToolEntry({ exitCode: 0, output: "ok\nK9_CLOUD_TEST_EXIT=0\n" })],
      });

      const res1 = await runCloudTest({
        repo: repoDir,
        cmd: "echo ok",
        dirty: true,
        pollSec: 0.01,
        grokBin: mock1.binPath,
        onStderr: () => {},
      });
      expect(res1.ok).toBe(true);
      expect(res1.worktreeBranch).toBe(tempBranch1);
      expect(await originBranches(originDir)).toEqual(["main"]);
      const calls1 = JSON.parse(readFileSync(mock1.logPath, "utf8")) as string[][];
      expect(calls1[0]).not.toContain("--push");

      await git(repoDir, "add", "local.txt");
      await git(repoDir, "commit", "-m", "ahead commit");
      const tempBranch2 = "cursor/cloud-agent-def456";
      const mock2 = createMockGrok(dir, {
        send: {
          bcId: "bc-dirty-2",
          url: "https://cursor.com/agents/bc-dirty-2",
          branch: "main",
          worktreeBranch: tempBranch2,
        },
        createOriginBranch: tempBranch2,
        originDir,
        statuses: ["FINISHED"],
        transcriptLines: [terminalToolEntry({ exitCode: 0, output: "ok\nK9_CLOUD_TEST_EXIT=0\n" })],
      });

      const res2 = await runCloudTest({
        repo: repoDir,
        cmd: "echo ok",
        dirty: true,
        pollSec: 0.01,
        grokBin: mock2.binPath,
        onStderr: () => {},
      });
      expect(res2.ok).toBe(true);
      expect(await originBranches(originDir)).toEqual(["main"]);
      const calls2 = JSON.parse(readFileSync(mock2.logPath, "utf8")) as string[][];
      expect(calls2[0]).toContain("--push");

      const mockGuard = createMockGrok(dir, {
        send: {
          bcId: "bc-guard-1",
          url: "https://cursor.com/agents/bc-guard-1",
          branch: "main",
          worktreeBranch: "main",
        },
        statuses: ["FINISHED"],
        transcriptLines: [terminalToolEntry({ exitCode: 0, output: "ok\nK9_CLOUD_TEST_EXIT=0\n" })],
      });
      const resGuard = await runCloudTest({
        repo: repoDir,
        cmd: "echo ok",
        dirty: true,
        pollSec: 0.01,
        grokBin: mockGuard.binPath,
        onStderr: () => {},
      });
      expect(resGuard.ok).toBe(true);
      expect(await originBranches(originDir)).toEqual(["main"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("--keep-branch preserves cursor/cloud-agent-* temp branch on origin", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-keep-"));
    try {
      const { originDir, repoDir } = await createRepoWithOrigin(dir);
      writeFileSync(join(repoDir, "local.txt"), "dirty\n", "utf8");
      const tempBranch = "cursor/cloud-agent-keepme";
      const { binPath } = createMockGrok(dir, {
        send: {
          bcId: "bc-keep-1",
          url: "https://cursor.com/agents/bc-keep-1",
          branch: "main",
          worktreeBranch: tempBranch,
        },
        createOriginBranch: tempBranch,
        originDir,
        statuses: ["FINISHED"],
        transcriptLines: [terminalToolEntry({ exitCode: 0, output: "ok\nK9_CLOUD_TEST_EXIT=0\n" })],
      });

      const res = await runCloudTest({
        repo: repoDir,
        cmd: "echo keep",
        dirty: true,
        keepBranch: true,
        pollSec: 0.01,
        grokBin: binPath,
        onStderr: () => {},
      });

      expect(res.ok).toBe(true);
      expect(await originBranches(originDir)).toContain(tempBranch);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("handles ERROR, EXPIRED, missing run_terminal_cmd, timeout, and emits polling heartbeat", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-fail-"));
    try {
      const { originDir, repoDir } = await createRepoWithOrigin(dir);
      writeFileSync(join(repoDir, "local.txt"), "dirty\n", "utf8");

      const tempBranch = "cursor/cloud-agent-errcleanup";
      const errMock = createMockGrok(dir, {
        send: {
          bcId: "bc-err-1",
          url: "https://cursor.com/agents/bc-err-1",
          branch: "main",
          worktreeBranch: tempBranch,
        },
        createOriginBranch: tempBranch,
        originDir,
        statuses: ["ERROR"],
        transcriptLines: [terminalToolEntry({ exitCode: 0, output: "K9_CLOUD_TEST_EXIT=0\n" })],
      });
      const errRes = await runCloudTest({
        repo: repoDir,
        cmd: "echo fail",
        dirty: true,
        pollSec: 0.01,
        grokBin: errMock.binPath,
        onStderr: () => {},
      });
      expect(errRes.ok).toBe(false);
      expect(errRes.exitCode).toBe(1);
      expect(errRes.status).toBe("ERROR");
      expect(await originBranches(originDir)).toEqual(["main"]);

      const expMock = createMockGrok(dir, {
        send: { bcId: "bc-exp-1", url: "https://cursor.com/agents/bc-exp-1", branch: "main" },
        statuses: ["EXPIRED"],
        transcriptLines: [],
      });
      const expRes = await runCloudTest({
        repo: repoDir,
        cmd: "echo fail",
        dirty: true,
        pollSec: 0.01,
        grokBin: expMock.binPath,
        onStderr: () => {},
      });
      expect(expRes.ok).toBe(false);
      expect(expRes.exitCode).toBe(1);
      expect(expRes.status).toBe("EXPIRED");

      const missingToolMock = createMockGrok(dir, {
        send: { bcId: "bc-notool-1", url: "https://cursor.com/agents/bc-notool-1", branch: "main" },
        statuses: ["FINISHED"],
        transcriptLines: [{ role: "assistant", message: { content: [{ type: "text", text: "I skipped running tests." }] } }],
      });
      const missingToolRes = await runCloudTest({
        repo: repoDir,
        cmd: "echo fail",
        dirty: true,
        pollSec: 0.01,
        grokBin: missingToolMock.binPath,
        onStderr: () => {},
      });
      expect(missingToolRes.ok).toBe(false);
      expect(missingToolRes.exitCode).toBe(1);
      expect(missingToolRes.error).toContain("run_terminal_cmd");

      const strippedStep1ThenStep2Mock = createMockGrok(dir, {
        send: { bcId: "bc-twostep-1", url: "https://cursor.com/agents/bc-twostep-1", branch: "main" },
        statuses: ["FINISHED"],
        transcriptLines: [
          terminalToolEntry({ exitCode: 0, output: "", outputRaw: "" }),
          terminalToolEntry({
            exitCode: 1,
            output: "K9_CLOUD_TEST_EXIT=1\n--- K9_CLOUD_TEST_FAILURES ---\nAssertion failed\n",
          }),
        ],
      });
      const twoStepRes = await runCloudTest({
        repo: repoDir,
        cmd: "make test",
        dirty: true,
        pollSec: 0.01,
        grokBin: strippedStep1ThenStep2Mock.binPath,
        onStderr: () => {},
      });
      expect(twoStepRes.ok).toBe(false);
      expect(twoStepRes.exitCode).toBe(1);
      expect(twoStepRes.output).toContain("Assertion failed");

      const singleStrippedMock = createMockGrok(dir, {
        send: { bcId: "bc-stripped-1", url: "https://cursor.com/agents/bc-stripped-1", branch: "main" },
        statuses: ["FINISHED"],
        transcriptLines: [terminalToolEntry({ exitCode: 0, output: "", outputRaw: "" })],
      });
      const singleStrippedRes = await runCloudTest({
        repo: repoDir,
        cmd: "make test",
        dirty: true,
        pollSec: 0.01,
        grokBin: singleStrippedMock.binPath,
        onStderr: () => {},
      });
      expect(singleStrippedRes.ok).toBe(false);
      expect(singleStrippedRes.exitCode).toBe(1);
      expect(singleStrippedRes.error).toContain("K9_CLOUD_TEST_EXIT");

      const readFileMock = createMockGrok(dir, {
        send: { bcId: "bc-readfile-1", url: "https://cursor.com/agents/bc-readfile-1", branch: "main" },
        statuses: ["FINISHED"],
        transcriptLines: [
          terminalToolEntry({ exitCode: 0, output: "", outputRaw: "" }),
          readFileToolEntry("K9_CLOUD_TEST_EXIT=0\n--- K9_CLOUD_TEST_TAIL ---\nAll tests passed\n"),
        ],
      });
      const readFileRes = await runCloudTest({
        repo: repoDir,
        cmd: "make test",
        dirty: true,
        pollSec: 0.01,
        grokBin: readFileMock.binPath,
        onStderr: () => {},
      });
      expect(readFileRes.ok).toBe(true);
      expect(readFileRes.exitCode).toBe(0);
      expect(readFileRes.output).toContain("All tests passed");

      const heartbeatLines: string[] = [];
      const timeoutBranch = "cursor/cloud-agent-timeout";
      const timeoutMock = createMockGrok(dir, {
        send: {
          bcId: "bc-timeout-1",
          url: "https://cursor.com/agents/bc-timeout-1",
          branch: "main",
          worktreeBranch: timeoutBranch,
        },
        createOriginBranch: timeoutBranch,
        originDir,
        statuses: ["RUNNING"],
        transcriptLines: [],
      });
      const timeoutRes = await runCloudTest({
        repo: repoDir,
        cmd: "sleep 999",
        dirty: true,
        pollSec: 0.02,
        timeoutSec: 0.08,
        heartbeatMs: 25,
        grokBin: timeoutMock.binPath,
        onStderr: (line) => heartbeatLines.push(line),
      });
      expect(timeoutRes.ok).toBe(false);
      expect(timeoutRes.exitCode).toBe(124);
      expect(timeoutRes.status).toBe("TIMEOUT");
      expect(heartbeatLines.some((l) => l.includes("status=RUNNING") && l.includes("elapsed="))).toBe(true);
      expect(await originBranches(originDir)).toEqual(["main"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("CLI emits structured --json output, propagates real exit code, and honors K9_GROK_BIN", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-cli-"));
    try {
      const { repoDir } = await createRepoWithOrigin(dir);
      const { binPath } = createMockGrok(dir, {
        send: {
          bcId: "bc-cli-json-1",
          url: "https://cursor.com/agents/bc-cli-json-1",
          branch: "main",
          worktreeBranch: null,
        },
        statuses: ["FINISHED"],
        transcriptLines: [
          terminalToolEntry({ exitCode: 3, output: "2 failures\nK9_CLOUD_TEST_EXIT=3\n" }),
        ],
      });

      const res = await runCommand(
        [
          process.execPath,
          join(REPO_ROOT, "src", "cli.ts"),
          "cloud-test",
          "--repo",
          repoDir,
          "--poll",
          "0.01",
          "--json",
          "--",
          "make",
          "test",
        ],
        {
          env: { ...process.env, K9_GROK_BIN: binPath },
          timeoutMs: 20_000,
        }
      );

      expect(res.exitCode).toBe(3);
      expect(res.stderr).toContain("bc-cli-json-1");
      const payload = JSON.parse(res.stdout);
      expect(payload.ok).toBe(false);
      expect(payload.exitCode).toBe(3);
      expect(payload.bcId).toBe("bc-cli-json-1");
      expect(payload.url).toBe("https://cursor.com/agents/bc-cli-json-1");
      expect(payload.status).toBe("FINISHED");
      expect(typeof payload.durationMs).toBe("number");
      expect(payload.branch).toBe("main");
      expect(payload.worktreeBranch).toBeNull();
      expect(payload.output).toContain("2 failures");

      const helpRes = await runCommand([process.execPath, join(REPO_ROOT, "src", "cli.ts"), "cloud-test", "--help"], {
        timeoutMs: 15_000,
      });
      expect(helpRes.exitCode).toBe(0);
      expect(helpRes.stdout).toContain("Usage: k9 cloud-test");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
