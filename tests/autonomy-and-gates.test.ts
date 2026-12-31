import { describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseConfig } from "../src/core/config";
import { K9Database } from "../src/core/db";
import {
  continueAfterInterrogation,
  isNonAppOrDocsOnlyFiles,
  runPostRunAutonomy,
} from "../src/core/engine";
import { runCommand } from "../src/core/exec";

async function git(cwd: string, ...args: string[]): Promise<string> {
  const res = await runCommand(["git", "-C", cwd, ...args], { timeoutMs: 15000 });
  if (res.exitCode !== 0) {
    throw new Error(`git ${args.join(" ")} failed: ${res.stderr}`);
  }
  return res.stdout.trim();
}

async function initRepoWithCommit(
  repoDir: string,
  changedFiles: Record<string, string>
): Promise<{ headSha: string }> {
  await runCommand(["git", "init", "-b", "main", repoDir], { timeoutMs: 15000 });
  await git(repoDir, "config", "user.email", "test@example.com");
  await git(repoDir, "config", "user.name", "Test");
  writeFileSync(join(repoDir, "README.md"), "base\n", "utf8");
  await git(repoDir, "add", "README.md");
  await git(repoDir, "commit", "-m", "base");
  await git(repoDir, "update-ref", "refs/remotes/origin/main", "HEAD");
  for (const [rel, content] of Object.entries(changedFiles)) {
    const full = join(repoDir, rel);
    mkdirSync(join(full, ".."), { recursive: true });
    writeFileSync(full, content, "utf8");
    await git(repoDir, "add", rel);
  }
  await git(repoDir, "commit", "-m", "change");
  const headSha = await git(repoDir, "rev-parse", "HEAD");
  return { headSha };
}

describe("risk-tiered autonomy and non-blocking interrogation", () => {
  test("isNonAppOrDocsOnlyFiles classifies non-iOS and Swift diffs accurately", () => {
    expect(isNonAppOrDocsOnlyFiles(["README.md", "docs/guide.md"], "ios")).toBe(true);
    expect(
      isNonAppOrDocsOnlyFiles(
        ["docs-site/app.tsx", "landing/index.html", "scripts/build-slot.py", "plugin/index.ts", "relay/main.go", "adhoc-host/index.ts"],
        "ios"
      )
    ).toBe(true);
    expect(isNonAppOrDocsOnlyFiles(["scripts/helper.swift"], "ios")).toBe(false);
    expect(isNonAppOrDocsOnlyFiles(["docs/a.md", "Heeler/App.swift"], "ios")).toBe(false);
    expect(isNonAppOrDocsOnlyFiles(["Packages/HeelerKit/Sources/Foo.swift"], "ios")).toBe(false);
    expect(isNonAppOrDocsOnlyFiles(["project.yml"], "ios")).toBe(false);
    expect(isNonAppOrDocsOnlyFiles(["scripts/tool.ts"], "generic")).toBe(false);
    expect(isNonAppOrDocsOnlyFiles(["docs/arch.md", "CHANGELOG.md"], "generic")).toBe(true);
  });

  test("continueAfterInterrogation skips gate_fix on PASS+NOTES and triggers on blocking findings", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-interrogate-gate-"));
    const repoDir = join(dir, "repo");
    const db = new K9Database(join(dir, "state.db"));
    try {
      const { headSha } = await initRepoWithCommit(repoDir, { "Heeler/Feature.swift": "struct A {}\n" });
      const cfg = parseConfig(`
[autonomy]
default_level = "babysit"
auto_fix_gate_findings = true
auto_ship_after_gates = false

[projects.demo]
name = "Demo"

[projects.demo.repos.heeler]
repo = "org/heeler"
repo_path = "${repoDir}"
platform = "ios"
github_sync = false
`);

      const task = db.upsertTask({
        id: "pr-201",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 201,
        title: "Non-blocking vs blocking interrogation",
        url: "https://github.com/org/heeler/pull/201",
        author: "alice",
        head_sha: headSha,
        status: "ready_to_merge",
      });
      db.updateTask(task.id, { worktree_path: repoDir, accepted_head_sha: headSha });

      const interrogateRun = db.createRun({ task_id: task.id, kind: "interrogate", requested_by: "autonomy" });
      db.updateRun(interrogateRun.id, {
        status: "done",
        head_sha: headSha,
        verdict: "PASS+NOTES",
        result_json: JSON.stringify({
          findings_reproduced: true,
          interrogate_findings: [
            { severity: "medium", title: "Minor note", command: "false", output: "note" },
          ],
        }),
      });

      await continueAfterInterrogation(
        cfg,
        db,
        task.id,
        {
          rerun: true,
          dropped: [],
          reproduced: [{ severity: "medium", title: "Minor note", command: "false", output: "note" }],
        },
        () => {}
      );
      expect(db.listRuns(task.id, { kind: "followup" })).toHaveLength(0);

      db.updateRun(interrogateRun.id, {
        verdict: "FAIL",
        result_json: JSON.stringify({
          findings_reproduced: true,
          interrogate_findings: [
            { severity: "high", title: "Crash on nil", command: "false", output: "crash" },
          ],
        }),
      });

      await continueAfterInterrogation(
        cfg,
        db,
        task.id,
        {
          rerun: true,
          dropped: [],
          reproduced: [{ severity: "high", title: "Crash on nil", command: "false", output: "crash" }],
        },
        () => {}
      );
      const followups = db.listRuns(task.id, { kind: "followup" });
      expect(followups).toHaveLength(1);
      expect(JSON.parse(followups[0].request_json || "{}").gate_fix).toBe("findings");
    } finally {
      db.close();
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("runPostRunAutonomy verifies at every risk level, skips non-app diffs, and restricts interrogate to high risk", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-autonomy-tiers-"));
    const appRepo = join(dir, "app-repo");
    const scriptsRepo = join(dir, "scripts-repo");
    const db = new K9Database(join(dir, "state.db"));
    try {
      const appCommit = await initRepoWithCommit(appRepo, { "Heeler/View.swift": "struct View {}\n" });
      const scriptsCommit = await initRepoWithCommit(scriptsRepo, { "scripts/tool.py": "print('ok')\n" });
      const cfg = parseConfig(`
[autonomy]
default_level = "babysit"
auto_verify_after_qa = true
auto_interrogate_high_risk = true
auto_ship_after_gates = false

[projects.demo]
name = "Demo"

[projects.demo.repos.heeler]
repo = "org/heeler"
repo_path = "${appRepo}"
platform = "ios"
github_sync = false

[projects.demo.repos.heeler-scripts]
repo = "org/heeler-scripts"
repo_path = "${scriptsRepo}"
platform = "ios"
github_sync = false
`);

      const makeTask = (id: string, repoKey: string, wt: string, sha: string, riskLevel: "low" | "medium" | "high") => {
        const t = db.upsertTask({
          id,
          repo_key: repoKey,
          base_branch: "main",
          kind: "pr",
          number: Number(id.replace(/\D/g, "")),
          title: id,
          url: `https://github.com/org/${repoKey}/pull/1`,
          author: "alice",
          head_sha: sha,
          status: "ready_to_merge",
        });
        db.updateTask(t.id, {
          worktree_path: wt,
          accepted_head_sha: sha,
          decision_brief_json: JSON.stringify({ riskLevel }),
        });
        return db.getTask(t.id)!;
      };

      const lowTask = makeTask("pr-301", "heeler", appRepo, appCommit.headSha, "low");
      await runPostRunAutonomy(cfg, db, lowTask.id, "default", null, () => {});
      expect(db.nextPendingRun(lowTask.id)?.kind).toBe("verify");

      const nonAppTask = makeTask("pr-302", "heeler-scripts", scriptsRepo, scriptsCommit.headSha, "high");
      await runPostRunAutonomy(cfg, db, nonAppTask.id, "default", null, () => {});
      expect(db.nextPendingRun(nonAppTask.id)).toBeNull();

      const mediumTask = makeTask("pr-303", "heeler", appRepo, appCommit.headSha, "medium");
      await runPostRunAutonomy(cfg, db, mediumTask.id, "default", null, () => {});
      const medVerify = db.nextPendingRun(mediumTask.id);
      expect(medVerify?.kind).toBe("verify");
      db.updateRun(medVerify!.id, { status: "done", head_sha: appCommit.headSha, verdict: "PASS" });
      await runPostRunAutonomy(cfg, db, mediumTask.id, "verify", null, () => {});
      expect(db.nextPendingRun(mediumTask.id)).toBeNull();

      const highTask = makeTask("pr-304", "heeler", appRepo, appCommit.headSha, "high");
      const doneVerify = db.createRun({ task_id: highTask.id, kind: "verify", requested_by: "autonomy" });
      db.updateRun(doneVerify.id, { status: "done", head_sha: appCommit.headSha, verdict: "PASS" });
      await runPostRunAutonomy(cfg, db, highTask.id, "verify", null, () => {});
      const highInterrogate = db.nextPendingRun(highTask.id);
      expect(highInterrogate?.kind).toBe("interrogate");
    } finally {
      db.close();
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
