import { describe, expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  DEFAULT_CLOUD_TEST_MAX_CONCURRENCY,
  parseCloudTestArgs,
  resolveCloudTestMaxConcurrency,
  runCloudTest,
} from "../src/core/cloud-test";
import { parseConfig } from "../src/core/config";
import { runCommand } from "../src/core/exec";
import { renderProjectContext, repoPolicy, scopeConfig, summarizeProjects } from "../src/core/projects";

const REPO_ROOT = join(import.meta.dir, "..");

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

function createPassingMockGrok(baseDir: string): { binPath: string; logPath: string } {
  const logPath = join(baseDir, "mock-grok-calls.json");
  const binPath = join(baseDir, "mock-grok");
  writeFileSync(logPath, JSON.stringify([]), "utf8");

  const script = `#!${process.execPath}
import { readFileSync, writeFileSync } from "node:fs";

const calls = JSON.parse(readFileSync(${JSON.stringify(logPath)}, "utf8"));
const args = process.argv.slice(2);
calls.push(args);
writeFileSync(${JSON.stringify(logPath)}, JSON.stringify(calls), "utf8");

if (args[0] === "--trust" && args[1] === "cloud" && args[2] === "send") {
  console.log(JSON.stringify({ bcId: "bc-policy-1", url: "https://cursor.com/agents/bc-policy-1", branch: "main", worktreeBranch: null }));
  process.exit(0);
}
if (args[0] === "cloud" && args[1] === "get") {
  console.log(JSON.stringify({ bcId: "bc-policy-1", status: "FINISHED" }));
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
            value: { exitCode: 0, output: "ok\\nK9_CLOUD_TEST_EXIT=0\\n" }
          }
        })
      }]
    }
  }));
  process.exit(0);
}
process.exit(1);
`;
  writeFileSync(binPath, script, "utf8");
  chmodSync(binPath, 0o755);
  return { binPath, logPath };
}

describe("cloud_test config parsing and policy resolution", () => {
  test("resolves defaults by platform and enforces repo > project > default precedence", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-policy-"));
    try {
      const cfg = parseConfig(`
[projects.ios-default]
name = "iOS Default"

[projects.ios-default.repos.app]
repo = "org/app"
repo_path = "${join(dir, "app")}"
platform = "ios"

[projects.web-default]
name = "Web Default"

[projects.web-default.repos.site]
repo = "org/site"
repo_path = "${join(dir, "site")}"
platform = "web"

[projects.web-default.repos.cli]
repo = "org/cli"
repo_path = "${join(dir, "cli")}"
platform = "generic"

[projects.override]
name = "Override"
cloud_test = "local"

[projects.override.repos.ios-inherited]
repo = "org/ios-inherited"
repo_path = "${join(dir, "ios-inherited")}"
platform = "ios"

[projects.override.repos.web-repo-cloud]
repo = "org/web-repo-cloud"
repo_path = "${join(dir, "web-repo-cloud")}"
platform = "web"
cloud_test = "cloud"

[projects.bad]
name = "Bad"
cloud_test = "invalid"

[projects.bad.repos.bad-repo]
repo = "org/bad-repo"
repo_path = "${join(dir, "bad-repo")}"
platform = "ios"
cloud_test = "nope"
`);

      const iosProject = cfg.projects.find((p) => p.id === "ios-default")!;
      const webProject = cfg.projects.find((p) => p.id === "web-default")!;
      const overrideProject = cfg.projects.find((p) => p.id === "override")!;
      const badProject = cfg.projects.find((p) => p.id === "bad")!;

      expect(repoPolicy(cfg, iosProject, iosProject.repos[0])).toMatchObject({
        effective_cloud_test: "cloud",
        cloud_test_source: "default",
      });
      expect(repoPolicy(cfg, webProject, webProject.repos[0])).toMatchObject({
        effective_cloud_test: "off",
        cloud_test_source: "default",
      });
      expect(repoPolicy(cfg, webProject, webProject.repos[1])).toMatchObject({
        effective_cloud_test: "off",
        cloud_test_source: "default",
      });
      expect(repoPolicy(cfg, overrideProject, overrideProject.repos[0])).toMatchObject({
        effective_cloud_test: "local",
        cloud_test_source: "project",
      });
      expect(repoPolicy(cfg, overrideProject, overrideProject.repos[1])).toMatchObject({
        effective_cloud_test: "cloud",
        cloud_test_source: "repo",
      });

      expect(badProject.cloud_test).toBeUndefined();
      expect(badProject.repos[0].cloud_test).toBeUndefined();
      expect(cfg.config_problems.some((p) => p.includes("[projects.bad]: cloud_test"))).toBe(true);
      expect(cfg.config_problems.some((p) => p.includes("[projects.bad.repos.bad-repo]: cloud_test"))).toBe(true);

      const summaries = summarizeProjects(cfg);
      const overrideSummary = summaries.find((p) => p.id === "override")!;
      expect(overrideSummary.cloud_test).toBe("local");
      expect(overrideSummary.repos[0].cloud_test).toBeNull();
      expect(overrideSummary.repos[0].effective_cloud_test).toBe("local");
      expect(overrideSummary.repos[0].cloud_test_source).toBe("project");
      expect(overrideSummary.repos[1].cloud_test).toBe("cloud");
      expect(overrideSummary.repos[1].effective_cloud_test).toBe("cloud");
      expect(overrideSummary.repos[1].cloud_test_source).toBe("repo");

      const iosSummary = summaries.find((p) => p.id === "ios-default")!;
      expect(iosSummary.cloud_test).toBeNull();
      expect(iosSummary.repos[0].cloud_test).toBeNull();
      expect(iosSummary.repos[0].effective_cloud_test).toBe("cloud");
      expect(iosSummary.repos[0].cloud_test_source).toBe("default");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("renderProjectContext cloud_test injection", () => {
  test("injects nothing for off, cloud guidance for cloud, and local override for local even without PROJECT.md", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-ctx-"));
    try {
      const cfg = parseConfig(`
[projects.web-off]
name = "Web Off"

[projects.web-off.repos.site]
repo = "org/site"
repo_path = "${join(dir, "site")}"
platform = "web"

[projects.ios-cloud]
name = "iOS Cloud"

[projects.ios-cloud.repos.app]
repo = "org/app"
repo_path = "${join(dir, "app")}"
platform = "ios"

[projects.ios-local]
name = "iOS Local"
cloud_test = "local"

[projects.ios-local.repos.local-app]
repo = "org/local-app"
repo_path = "${join(dir, "local-app")}"
platform = "ios"
`);

      for (const project of cfg.projects) {
        project.instructions_path = join(dir, `${project.id}-PROJECT.md`);
      }

      const offContext = renderProjectContext(scopeConfig(cfg, "site"));
      expect(offContext).toBe("");

      const cloudContext = renderProjectContext(scopeConfig(cfg, "app"));
      expect(cloudContext).toContain("cloud_test = cloud");
      expect(cloudContext).toContain('k9 cloud-test --cmd "<cmd>"');
      expect(cloudContext).toContain("--dirty");

      const localContext = renderProjectContext(scopeConfig(cfg, "local-app"));
      expect(localContext).toContain("cloud_test = local");
      expect(localContext).toContain("do NOT call `k9 cloud-test`");
      expect(localContext).toContain("PROJECT.md");

      const docPath = cfg.projects.find((p) => p.id === "ios-local")!.instructions_path;
      writeFileSync(docPath, "Use k9 cloud-test for slow tests.\n", "utf8");
      const localWithDoc = renderProjectContext(scopeConfig(cfg, "local-app"));
      const docIdx = localWithDoc.indexOf("</project_document>");
      const overrideIdx = localWithDoc.indexOf("cloud_test = local");
      expect(docIdx).toBeGreaterThan(0);
      expect(overrideIdx).toBeGreaterThan(docIdx);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("k9 cloud-test runtime guard and --force bypass", () => {
  test("parses --force flag", () => {
    expect(parseCloudTestArgs(["--cmd", "echo ok"]).force).toBe(false);
    expect(parseCloudTestArgs(["--force", "--cmd", "echo ok"]).force).toBe(true);
  });

  test("fails fast on local or off projects, bypasses with --force, and allows unconfigured repos", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-guard-"));
    try {
      const { repoDir: iosLocalRepo } = await createRepoWithOrigin(dir, "ios-local");
      const { repoDir: webOffRepo } = await createRepoWithOrigin(dir, "web-off");
      const { repoDir: iosCloudRepo } = await createRepoWithOrigin(dir, "ios-cloud");
      const { repoDir: unconfiguredRepo } = await createRepoWithOrigin(dir, "unconfigured");
      const { binPath, logPath } = createPassingMockGrok(dir);

      const cfgPath = join(dir, "config.toml");
      writeFileSync(
        cfgPath,
        `
[projects.heeler]
name = "Heeler"
cloud_test = "local"

[projects.heeler.repos.heeler-app]
repo = "org/heeler"
repo_path = "${iosLocalRepo}"
platform = "ios"

[projects.docs]
name = "Docs"

[projects.docs.repos.docs-web]
repo = "org/docs"
repo_path = "${webOffRepo}"
platform = "web"

[projects.enabled]
name = "Enabled"

[projects.enabled.repos.enabled-app]
repo = "org/enabled"
repo_path = "${iosCloudRepo}"
platform = "ios"
`,
        "utf8"
      );

      writeFileSync(join(iosLocalRepo, "dirty.txt"), "dirty\n", "utf8");
      const localRes = await runCloudTest({
        repo: iosLocalRepo,
        cmd: "echo ok",
        configPath: cfgPath,
        grokBin: binPath,
        onStderr: () => {},
      });
      expect(localRes.ok).toBe(false);
      expect(localRes.exitCode).toBe(2);
      expect(localRes.status).toBe("DISABLED");
      expect(localRes.error).toBe(
        'Cloud tests are set to local for project "heeler" (project). Run tests locally, enable with "k9 project cloud-test heeler cloud", or pass --force.'
      );

      const offRes = await runCloudTest({
        repo: webOffRepo,
        cmd: "echo ok",
        configPath: cfgPath,
        grokBin: binPath,
        onStderr: () => {},
      });
      expect(offRes.ok).toBe(false);
      expect(offRes.exitCode).toBe(2);
      expect(offRes.status).toBe("DISABLED");
      expect(offRes.error).toBe(
        'Cloud tests are set to off for project "docs" (default). Run tests locally, enable with "k9 project cloud-test docs cloud", or pass --force.'
      );

      expect(JSON.parse(readFileSync(logPath, "utf8"))).toEqual([]);

      const forcedRes = await runCloudTest({
        repo: webOffRepo,
        cmd: "echo ok",
        force: true,
        pollSec: 0.01,
        configPath: cfgPath,
        grokBin: binPath,
        onStderr: () => {},
      });
      expect(forcedRes.ok).toBe(true);
      expect(forcedRes.exitCode).toBe(0);
      expect(forcedRes.status).toBe("FINISHED");

      const enabledRes = await runCloudTest({
        repo: iosCloudRepo,
        cmd: "echo ok",
        pollSec: 0.01,
        configPath: cfgPath,
        grokBin: binPath,
        onStderr: () => {},
      });
      expect(enabledRes.ok).toBe(true);
      expect(enabledRes.exitCode).toBe(0);

      const unconfiguredRes = await runCloudTest({
        repo: unconfiguredRepo,
        cmd: "echo ok",
        pollSec: 0.01,
        configPath: cfgPath,
        grokBin: binPath,
        onStderr: () => {},
      });
      expect(unconfiguredRes.ok).toBe(true);
      expect(unconfiguredRes.exitCode).toBe(0);

      const missingConfigRes = await runCloudTest({
        repo: webOffRepo,
        cmd: "echo ok",
        pollSec: 0.01,
        configPath: join(dir, "does-not-exist.toml"),
        grokBin: binPath,
        onStderr: () => {},
      });
      expect(missingConfigRes.ok).toBe(true);
      expect(missingConfigRes.exitCode).toBe(0);

      const cliBlocked = await runCommand(
        [
          process.execPath,
          join(REPO_ROOT, "src", "cli.ts"),
          "cloud-test",
          "--repo",
          webOffRepo,
          "--json",
          "--cmd",
          "echo ok",
        ],
        {
          env: { ...process.env, K9_HOME: dir, K9_GROK_BIN: binPath },
          timeoutMs: 15_000,
        }
      );
      expect(cliBlocked.exitCode).toBe(2);
      const cliBlockedJson = JSON.parse(cliBlocked.stdout);
      expect(cliBlockedJson.status).toBe("DISABLED");

      const cliForced = await runCommand(
        [
          process.execPath,
          join(REPO_ROOT, "src", "cli.ts"),
          "cloud-test",
          "--repo",
          webOffRepo,
          "--force",
          "--poll",
          "0.01",
          "--json",
          "--cmd",
          "echo ok",
        ],
        {
          env: { ...process.env, K9_HOME: dir, K9_GROK_BIN: binPath },
          timeoutMs: 15_000,
        }
      );
      expect(cliForced.exitCode).toBe(0);
      expect(JSON.parse(cliForced.stdout).status).toBe("FINISHED");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("settings.ts cloud_test TOML persistence round-trip", () => {
  test("persists and clears cloud_test on project and repository via applySettingsMutation", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-settings-cloud-test-"));
    try {
      const { repoDir } = await createRepoWithOrigin(dir, "heeler");
      const isolatedHome = join(dir, "k9-home");
      mkdirSync(isolatedHome, { recursive: true });
      const isolatedConfigPath = join(isolatedHome, "config.toml");
      writeFileSync(
        isolatedConfigPath,
        `max_concurrency = 2

[projects.heeler]
name = "Heeler"

[projects.heeler.repos.app]
repo = "org/heeler"
repo_path = "${repoDir}"
platform = "ios"
github_sync = false
`,
        "utf8"
      );

      const script = `
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { loadConfig } from ${JSON.stringify(join(REPO_ROOT, "src", "core", "config.ts"))};
import { K9Database } from ${JSON.stringify(join(REPO_ROOT, "src", "core", "db.ts"))};
import { CONFIG_PATH } from ${JSON.stringify(join(REPO_ROOT, "src", "core", "paths.ts"))};
import { repoPolicy } from ${JSON.stringify(join(REPO_ROOT, "src", "core", "projects.ts"))};
import { applySettingsMutation } from ${JSON.stringify(join(REPO_ROOT, "src", "core", "settings.ts"))};

const db = new K9Database(join(process.env.K9_HOME, "state.db"));
const out = {};
try {
  await applySettingsMutation("settings_upsert_project", { id: "heeler", cloud_test: "local" }, () => {}, db);
  let cfg = loadConfig();
  out.afterProjectLocal = {
    project: cfg.projects[0].cloud_test ?? null,
    policy: repoPolicy(cfg, cfg.projects[0], cfg.projects[0].repos[0]),
    rawHasLocal: readFileSync(CONFIG_PATH, "utf8").includes('cloud_test = "local"'),
  };

  await applySettingsMutation(
    "settings_upsert_repo",
    { project_id: "heeler", key: "app", cloud_test: "cloud" },
    () => {},
    db
  );
  cfg = loadConfig();
  out.afterRepoCloud = {
    repo: cfg.projects[0].repos[0].cloud_test ?? null,
    policy: repoPolicy(cfg, cfg.projects[0], cfg.projects[0].repos[0]),
  };

  await applySettingsMutation(
    "settings_upsert_repo",
    { project_id: "heeler", key: "app", cloud_test: null },
    () => {},
    db
  );
  cfg = loadConfig();
  out.afterRepoClear = {
    repo: cfg.projects[0].repos[0].cloud_test ?? null,
    policy: repoPolicy(cfg, cfg.projects[0], cfg.projects[0].repos[0]),
  };

  await applySettingsMutation("settings_upsert_project", { id: "heeler", cloud_test: null }, () => {}, db);
  cfg = loadConfig();
  out.afterProjectClear = {
    project: cfg.projects[0].cloud_test ?? null,
    policy: repoPolicy(cfg, cfg.projects[0], cfg.projects[0].repos[0]),
    rawHasCloudTest: readFileSync(CONFIG_PATH, "utf8").includes("cloud_test"),
  };

  let projectInvalidThrew = false;
  try {
    await applySettingsMutation("settings_upsert_project", { id: "heeler", cloud_test: "bogus" }, () => {}, db);
  } catch {
    projectInvalidThrew = true;
  }
  let repoInvalidThrew = false;
  try {
    await applySettingsMutation("settings_upsert_repo", { project_id: "heeler", key: "app", cloud_test: "bogus" }, () => {}, db);
  } catch {
    repoInvalidThrew = true;
  }
  out.invalid = { projectInvalidThrew, repoInvalidThrew };
  console.log(JSON.stringify(out));
} finally {
  db.close();
}
`;

      const res = await runCommand([process.execPath, "-e", script], {
        env: { ...process.env, K9_HOME: isolatedHome },
        timeoutMs: 20_000,
      });
      expect(res.exitCode).toBe(0);
      const out = JSON.parse(res.stdout.trim());

      expect(out.afterProjectLocal.project).toBe("local");
      expect(out.afterProjectLocal.policy).toMatchObject({
        effective_cloud_test: "local",
        cloud_test_source: "project",
      });
      expect(out.afterProjectLocal.rawHasLocal).toBe(true);

      expect(out.afterRepoCloud.repo).toBe("cloud");
      expect(out.afterRepoCloud.policy).toMatchObject({
        effective_cloud_test: "cloud",
        cloud_test_source: "repo",
      });

      expect(out.afterRepoClear.repo).toBeNull();
      expect(out.afterRepoClear.policy).toMatchObject({
        effective_cloud_test: "local",
        cloud_test_source: "project",
      });

      expect(out.afterProjectClear.project).toBeNull();
      expect(out.afterProjectClear.policy).toMatchObject({
        effective_cloud_test: "cloud",
        cloud_test_source: "default",
      });
      expect(out.afterProjectClear.rawHasCloudTest).toBe(false);

      expect(out.invalid).toEqual({ projectInvalidThrew: true, repoInvalidThrew: true });
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

function createConcurrencyTrackingMockGrok(
  baseDir: string,
  holdMs: number
): { binPath: string; activeDir: string; peakPath: string } {
  const activeDir = join(baseDir, "active");
  const peakPath = join(baseDir, "peak.txt");
  const binPath = join(baseDir, "mock-grok-concurrency");
  mkdirSync(activeDir, { recursive: true });
  writeFileSync(peakPath, "0", "utf8");

  const script = `#!${process.execPath}
import { existsSync, readdirSync, readFileSync, unlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const activeDir = ${JSON.stringify(activeDir)};
const peakPath = ${JSON.stringify(peakPath)};
const holdMs = ${holdMs};
const args = process.argv.slice(2);

if (args[0] === "--trust" && args[1] === "cloud" && args[2] === "send") {
  const bcId = "bc-" + process.pid + "-" + Date.now() + "-" + Math.random().toString(36).slice(2, 8);
  writeFileSync(join(activeDir, bcId), String(Date.now()), "utf8");
  const activeCount = readdirSync(activeDir).length;
  const prevPeak = Number(readFileSync(peakPath, "utf8").trim()) || 0;
  if (activeCount > prevPeak) {
    writeFileSync(peakPath, String(activeCount), "utf8");
  }
  console.log(JSON.stringify({ bcId, url: "https://cursor.com/agents/" + bcId, branch: "main", worktreeBranch: null }));
  process.exit(0);
}

if (args[0] === "cloud" && args[1] === "get") {
  const bcId = args[2];
  const marker = join(activeDir, bcId);
  const started = existsSync(marker) ? Number(readFileSync(marker, "utf8").trim()) || 0 : 0;
  const status = Date.now() - started >= holdMs ? "FINISHED" : "RUNNING";
  console.log(JSON.stringify({ bcId, status }));
  process.exit(0);
}

if (args[0] === "cloud" && args[1] === "transcript") {
  const bcId = args[2];
  try {
    unlinkSync(join(activeDir, bcId));
  } catch {}
  console.log(JSON.stringify({
    role: "tool",
    message: {
      content: [{
        type: "text",
        text: JSON.stringify({
          tool_name: "run_terminal_cmd",
          tool_result: {
            resultType: "runTerminalCommandV2Result",
            value: { exitCode: 0, output: "ok\\nK9_CLOUD_TEST_EXIT=0\\n" }
          }
        })
      }]
    }
  }));
  process.exit(0);
}
process.exit(1);
`;
  writeFileSync(binPath, script, "utf8");
  chmodSync(binPath, 0o755);
  return { binPath, activeDir, peakPath };
}

describe("k9 cloud-test concurrency slot gate", () => {
  test("resolves maxConcurrency precedence (CLI > env > config > default 2)", () => {
    const prevEnv = process.env.K9_CLOUD_TEST_MAX_CONCURRENCY;
    try {
      delete process.env.K9_CLOUD_TEST_MAX_CONCURRENCY;
      const cfg = parseConfig("cloud_test_max_concurrency = 4\n");
      expect(DEFAULT_CLOUD_TEST_MAX_CONCURRENCY).toBe(2);
      expect(resolveCloudTestMaxConcurrency(undefined, null)).toBe(2);
      expect(resolveCloudTestMaxConcurrency(undefined, cfg)).toBe(4);
      process.env.K9_CLOUD_TEST_MAX_CONCURRENCY = "3";
      expect(resolveCloudTestMaxConcurrency(undefined, cfg)).toBe(3);
      expect(resolveCloudTestMaxConcurrency(5, cfg)).toBe(5);
      expect(parseCloudTestArgs(["--max-concurrency", "3", "--cmd", "echo ok"]).maxConcurrency).toBe(3);
      expect(() => parseCloudTestArgs(["--max-concurrency", "0", "--cmd", "echo ok"])).toThrow();
      expect(() => parseCloudTestArgs(["--max-concurrency", "1.5", "--cmd", "echo ok"])).toThrow();
    } finally {
      if (prevEnv === undefined) {
        delete process.env.K9_CLOUD_TEST_MAX_CONCURRENCY;
      } else {
        process.env.K9_CLOUD_TEST_MAX_CONCURRENCY = prevEnv;
      }
    }
  });

  test("caps 3 concurrent cloud runs at 2 slots, emits wait notice, and cleans up lockfiles", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-slots-"));
    try {
      const { repoDir } = await createRepoWithOrigin(dir, "slots-repo");
      const { binPath, peakPath } = createConcurrencyTrackingMockGrok(dir, 180);
      const slotsDir = join(dir, "runtime", "cloud-test-slots");
      const missingCfg = join(dir, "no-config.toml");
      const allStderr: string[] = [];

      const runs = [1, 2, 3].map((idx) =>
        runCloudTest({
          repo: repoDir,
          cmd: `echo run-${idx}`,
          maxConcurrency: 2,
          configPath: missingCfg,
          slotsDir,
          slotPollMs: 15,
          pollSec: 0.02,
          timeoutSec: 15,
          grokBin: binPath,
          onStderr: (line) => allStderr.push(line),
        })
      );

      const results = await Promise.all(runs);
      for (const res of results) {
        expect(res.ok).toBe(true);
        expect(res.exitCode).toBe(0);
      }

      const peak = Number(readFileSync(peakPath, "utf8").trim());
      expect(peak).toBe(2);
      expect(allStderr.some((line) => line.includes("k9 cloud-test: all 2 cloud slot(s) busy; waiting..."))).toBe(true);
      expect(readdirSync(slotsDir)).toEqual([]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("reclaims stale lockfiles with dead PIDs immediately and times out with heartbeat when live slots stay busy", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cloud-stale-"));
    try {
      const { repoDir } = await createRepoWithOrigin(dir, "stale-repo");
      const { binPath } = createPassingMockGrok(dir);
      const slotsDir = join(dir, "runtime", "cloud-test-slots");
      const missingCfg = join(dir, "no-config.toml");
      mkdirSync(slotsDir, { recursive: true });

      const deadProc = Bun.spawn([process.execPath, "-e", "process.exit(0)"], {
        stdout: "ignore",
        stderr: "ignore",
      });
      await deadProc.exited;
      const deadPid = deadProc.pid;

      for (const slot of [1, 2]) {
        writeFileSync(
          join(slotsDir, `slot-${slot}.lock`),
          JSON.stringify({ pid: deadPid, startedAt: new Date().toISOString(), repo: repoDir, cmd: "stale" }),
          "utf8"
        );
      }

      const reclaimedRes = await runCloudTest({
        repo: repoDir,
        cmd: "echo after-stale",
        maxConcurrency: 2,
        configPath: missingCfg,
        slotsDir,
        slotPollMs: 15,
        pollSec: 0.01,
        timeoutSec: 10,
        grokBin: binPath,
        onStderr: () => {},
      });
      expect(reclaimedRes.ok).toBe(true);
      expect(reclaimedRes.exitCode).toBe(0);

      for (const slot of [1, 2]) {
        writeFileSync(
          join(slotsDir, `slot-${slot}.lock`),
          JSON.stringify({ pid: process.pid, startedAt: new Date().toISOString(), repo: repoDir, cmd: "busy" }),
          "utf8"
        );
      }

      const waitStderr: string[] = [];
      const timeoutRes = await runCloudTest({
        repo: repoDir,
        cmd: "echo blocked",
        maxConcurrency: 2,
        configPath: missingCfg,
        slotsDir,
        slotPollMs: 15,
        heartbeatMs: 30,
        timeoutSec: 0.1,
        grokBin: binPath,
        onStderr: (line) => waitStderr.push(line),
      });
      expect(timeoutRes.ok).toBe(false);
      expect(timeoutRes.exitCode).toBe(124);
      expect(timeoutRes.status).toBe("TIMEOUT");
      expect(waitStderr.some((line) => line.includes("k9 cloud-test: all 2 cloud slot(s) busy; waiting..."))).toBe(true);
      expect(waitStderr.some((line) => line.includes("waiting for cloud slot (2/2 busy"))).toBe(true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
