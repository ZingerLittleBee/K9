import { describe, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseConfig } from "../src/core/config";
import { K9Database } from "../src/core/db";
import { collectVerifiedChecksForHead } from "../src/core/engine";
import { runCommand } from "../src/core/exec";
import { PROMPTS_DIR } from "../src/core/paths";
import { scopeConfig } from "../src/core/projects";
import { renderPromptFile } from "../src/core/prompts";
import type { RepoPlatform } from "../src/core/types";

async function git(cwd: string, ...args: string[]): Promise<string> {
  const res = await runCommand(["git", "-C", cwd, ...args], { timeoutMs: 15000 });
  if (res.exitCode !== 0) {
    throw new Error(`git ${args.join(" ")} failed: ${res.stderr}`);
  }
  return res.stdout.trim();
}

describe("verified checks injection and prompt hygiene", () => {
  test("collectVerifiedChecksForHead includes passed runs and green CI only on exact clean HEAD", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-verified-checks-"));
    const repoDir = join(dir, "repo");
    const db = new K9Database(join(dir, "state.db"));
    try {
      await runCommand(["git", "init", "-b", "main", repoDir], { timeoutMs: 15000 });
      await git(repoDir, "config", "user.email", "test@example.com");
      await git(repoDir, "config", "user.name", "Test");
      writeFileSync(join(repoDir, "a.txt"), "one\n", "utf8");
      await git(repoDir, "add", "a.txt");
      await git(repoDir, "commit", "-m", "initial");
      const sha1 = await git(repoDir, "rev-parse", "HEAD");
      writeFileSync(join(repoDir, "a.txt"), "two\n", "utf8");
      await git(repoDir, "add", "a.txt");
      await git(repoDir, "commit", "-m", "second");
      const sha2 = await git(repoDir, "rev-parse", "HEAD");

      const task = db.upsertTask({
        id: "pr-101",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 101,
        title: "Test PR",
        url: "https://github.com/org/repo/pull/101",
        author: "alice",
        head_sha: sha2,
        status: "ready_to_merge",
      });
      db.updateTaskCI(
        task.id,
        "passing",
        JSON.stringify([
          { name: "ios-unit-tests", status: "completed", conclusion: "success", url: null },
          { name: "lint-failed", status: "completed", conclusion: "failure", url: null },
        ])
      );

      const oldRun = db.createRun({ task_id: task.id, kind: "default", requested_by: "autonomy" });
      db.updateRun(oldRun.id, {
        status: "done",
        head_sha: sha1,
        result_json: JSON.stringify({
          checks: [{ name: "stale-check-on-sha1", passed: true, notes: "old" }],
        }),
      });

      const matchingRun = db.createRun({ task_id: task.id, kind: "default", requested_by: "autonomy" });
      db.updateRun(matchingRun.id, {
        status: "done",
        head_sha: sha2,
        result_json: JSON.stringify({
          checks: [
            { name: "make test-kit", passed: true, notes: "142 passed" },
            { name: "failed-check", passed: false, notes: "failed" },
          ],
        }),
      });

      const currentTask = db.getTask(task.id)!;
      const summary = await collectVerifiedChecksForHead(db, currentTask, repoDir);
      expect(summary).toContain(sha2);
      expect(summary).toContain("make test-kit");
      expect(summary).toContain("ios-unit-tests");
      expect(summary).not.toContain("stale-check-on-sha1");
      expect(summary).not.toContain("failed-check");
      expect(summary).not.toContain("lint-failed");

      writeFileSync(join(repoDir, "a.txt"), "dirty\n", "utf8");
      const dirtySummary = await collectVerifiedChecksForHead(db, currentTask, repoDir);
      expect(dirtySummary).toBe("(none)");
    } finally {
      db.close();
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("renders pr-verify.md cleanly across ios, generic, and web variants", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-prompt-render-"));
    try {
      const platforms: RepoPlatform[] = ["ios", "generic", "web"];
      for (const platform of platforms) {
        const cfg = parseConfig(`
[projects.demo]
name = "Demo"

[projects.demo.repos.app]
repo = "org/app"
repo_path = "${dir}"
platform = "${platform}"
`);
        const scoped = scopeConfig(cfg, "app");
        const promptPath = renderPromptFile(scoped, `pr-${platform}-1`, "pr-verify.md", {
          TASK_ID: `pr-${platform}-1`,
          TARGET_LABEL: "PR #1",
          REPO: "org/app",
          TITLE: "Test",
          AUTHOR: "alice",
          URL: "https://github.com/org/app/pull/1",
          WORKTREE_PATH: dir,
          BRANCH_NAME: "k9/pr-1",
          BASE_REF: "origin/main",
          BASELINE_REF: "origin/main",
          BASELINE_RULE: "",
          RUN_DIR: dir,
          RESULT_PATH: join(dir, "result.json"),
          ENGINE: "claude",
          REPORT_LANGUAGE: "en",
          ORIGINAL_REQUEST: "(none)",
          SCOPE_DECISIONS: "(none)",
          PRIOR_FINDINGS: "(none)",
          VERIFIED_CHECKS_FOR_HEAD: "- [K9 run #1 (default)] `make test-kit` — passed",
          SCREENSHOT_CONTEXT: "(none)",
          SIMULATOR_UDID: "UDID-1",
          SIMULATOR_CAPTURE_SETUP: "setup",
          SOURCE_PACKAGES_PATH: join(dir, ".ci/source-packages"),
          SIM_DERIVED_PATH: join(dir, "derived"),
          SIM_BUILD_FLAGS: "SWIFT_EMIT_LOC_STRINGS=NO",
          PREVIEW_PORT: "4100",
          PREVIEW_URL: "http://127.0.0.1:4100",
          PREVIEW_COMMAND: "(none)",
        });
        const rendered = readFileSync(promptPath, "utf8");
        expect(rendered).toContain("make test-kit");
        expect(rendered).toContain("DO NOT re-run it");
        expect(rendered).not.toMatch(/\{\{[A-Z0-9_]+\}\}/);
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("pr-qa.md gates Simulator build behind visual_change and prompts use base-app cache", () => {
    const prQa = readFileSync(join(PROMPTS_DIR, "pr-qa.md"), "utf8");
    const step2 = prQa.slice(prQa.indexOf("### Step 2:"), prQa.indexOf("### Step 3:"));
    const step3 = prQa.slice(prQa.indexOf("### Step 3:"), prQa.indexOf("### Step 4:"));
    expect(step2).not.toContain("Build, install, and launch on ONLY");
    expect(step2).toContain("visual_change");
    expect(step3).toContain("Build, install, and launch on ONLY simulator `{{SIMULATOR_UDID}}`");

    for (const rel of ["pr-interrogate.md", "generic/pr-interrogate.md"]) {
      const content = readFileSync(join(PROMPTS_DIR, rel), "utf8");
      expect(content).toContain("NEVER run full unfiltered test suites");
    }

    for (const rel of [
      "pr-qa.md",
      "pr-verify.md",
      "issue-fix.md",
      "task-followup.md",
      "local-qa.md",
      "pr-fix-ci.md",
      "adhoc-task.md",
    ]) {
      const content = readFileSync(join(PROMPTS_DIR, rel), "utf8");
      expect(content).toContain("k9 cache base-app");
      expect(content).not.toContain("worktree add --detach");
    }
  });
});
