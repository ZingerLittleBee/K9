import { describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseConfig } from "../src/core/config";
import { K9Database } from "../src/core/db";
import { cleanupStaleWorktreeBuilds } from "../src/core/engine";

describe("simulator affinity and stale swiftpm build cleanup", () => {
  test("acquireSimulator prefers task.simulator_udid and previous lease when free", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-sim-affinity-"));
    const db = new K9Database(join(dir, "state.db"));
    try {
      db.syncSimulators([
        { udid: "SIM-A", name: "iPhone 17 A", family: "iphone" },
        { udid: "SIM-B", name: "iPhone 17 B", family: "iphone" },
        { udid: "SIM-IPAD", name: "iPad Pro", family: "ipad" },
      ]);

      const task = db.upsertTask({
        id: "pr-401",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 401,
        title: "Visual PR",
        url: "https://github.com/org/heeler/pull/401",
        author: "alice",
        status: "queued",
      });
      db.updateTask(task.id, { simulator_udid: "SIM-B" });

      const first = db.acquireSimulator(task.id, "iphone", 3);
      expect(first?.udid).toBe("SIM-B");

      db.releaseSimulator(task.id);
      db.updateTask(task.id, { simulator_udid: null });

      const second = db.acquireSimulator(task.id, "iphone", 3);
      expect(second?.udid).toBe("SIM-B");

      db.releaseSimulator(task.id);
      const other = db.upsertTask({
        id: "pr-402",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 402,
        title: "Other PR",
        url: "https://github.com/org/heeler/pull/402",
        author: "bob",
        status: "queued",
      });
      db.updateTask(other.id, { simulator_udid: "SIM-B" });
      expect(db.acquireSimulator(other.id, "iphone", 3)?.udid).toBe("SIM-B");

      const fallback = db.acquireSimulator(task.id, "iphone", 3);
      expect(fallback?.udid).toBe("SIM-A");
    } finally {
      db.close();
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("cleanupStaleWorktreeBuilds removes archived and idle >3d .build dirs but spares active tasks", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-stale-build-"));
    const repoDir = join(dir, "repo");
    const wtRoot = join(dir, "worktrees");
    const db = new K9Database(join(dir, "state.db"));
    try {
      mkdirSync(repoDir, { recursive: true });
      mkdirSync(wtRoot, { recursive: true });
      const makeBuild = (root: string, ageDays: number): string => {
        const buildDir = join(root, "Packages", "HeelerKit", ".build");
        mkdirSync(buildDir, { recursive: true });
        writeFileSync(join(buildDir, "marker"), "x", "utf8");
        const old = new Date(Date.now() - ageDays * 24 * 60 * 60 * 1000);
        utimesSync(buildDir, old, old);
        return buildDir;
      };

      const mainBuild = makeBuild(repoDir, 10);
      const archivedWt = join(wtRoot, "pr-1");
      const archivedBuild = makeBuild(archivedWt, 0);
      const staleWt = join(wtRoot, "pr-2");
      const staleBuild = makeBuild(staleWt, 5);
      const runningWt = join(wtRoot, "pr-3");
      const runningBuild = makeBuild(runningWt, 10);
      const freshWt = join(wtRoot, "pr-4");
      const freshBuild = makeBuild(freshWt, 1);

      const oldIso = new Date(Date.now() - 5 * 24 * 60 * 60 * 1000).toISOString();
      const freshIso = new Date(Date.now() - 12 * 60 * 60 * 1000).toISOString();

      const t1 = db.upsertTask({
        id: "pr-1",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 1,
        title: "Archived",
        url: "https://github.com/org/heeler/pull/1",
        author: "a",
        status: "archived",
      });
      db.updateTask(t1.id, { worktree_path: archivedWt });

      const t2 = db.upsertTask({
        id: "pr-2",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 2,
        title: "Stale",
        url: "https://github.com/org/heeler/pull/2",
        author: "a",
        status: "ready_to_merge",
      });
      db.updateTask(t2.id, { worktree_path: staleWt, last_activity_at: oldIso, finished_at: oldIso });
      const rawDb = db as unknown as { db: { query: (sql: string) => { run: (...args: unknown[]) => void } } };
      rawDb.db.query("UPDATE tasks SET updated_at = ? WHERE id = ?").run(oldIso, t2.id);

      const t3 = db.upsertTask({
        id: "pr-3",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 3,
        title: "Running",
        url: "https://github.com/org/heeler/pull/3",
        author: "a",
        status: "running",
      });
      db.updateTask(t3.id, { worktree_path: runningWt, last_activity_at: oldIso });
      rawDb.db.query("UPDATE tasks SET updated_at = ? WHERE id = ?").run(oldIso, t3.id);

      const t4 = db.upsertTask({
        id: "pr-4",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 4,
        title: "Fresh",
        url: "https://github.com/org/heeler/pull/4",
        author: "a",
        status: "ready_to_merge",
      });
      db.updateTask(t4.id, { worktree_path: freshWt, last_activity_at: freshIso });

      const cfg = parseConfig(`
[projects.demo]
name = "Demo"

[projects.demo.repos.heeler]
repo = "org/heeler"
repo_path = "${repoDir}"
worktree_root = "${wtRoot}"
platform = "ios"
`);

      const removed = cleanupStaleWorktreeBuilds(cfg, db);
      expect(removed).toContain(archivedBuild);
      expect(removed).toContain(staleBuild);
      expect(existsSync(archivedBuild)).toBe(false);
      expect(existsSync(staleBuild)).toBe(false);
      expect(existsSync(runningBuild)).toBe(true);
      expect(existsSync(freshBuild)).toBe(true);
      expect(existsSync(mainBuild)).toBe(true);
    } finally {
      db.close();
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("cleanupStaleWorktreeBuilds cleans stale open PR builds despite recent updated_at or finished_at", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-stale-build-poll-"));
    const repoDir = join(dir, "repo");
    const wtRoot = join(dir, "worktrees");
    const db = new K9Database(join(dir, "state.db"));
    try {
      mkdirSync(repoDir, { recursive: true });
      mkdirSync(wtRoot, { recursive: true });
      const makeBuild = (root: string, ageDays: number): string => {
        const buildDir = join(root, "Packages", "HeelerKit", ".build");
        mkdirSync(buildDir, { recursive: true });
        writeFileSync(join(buildDir, "marker"), "x", "utf8");
        const ts = new Date(Date.now() - ageDays * 24 * 60 * 60 * 1000);
        utimesSync(buildDir, ts, ts);
        return buildDir;
      };

      const oldIso = new Date(Date.now() - 5 * 24 * 60 * 60 * 1000).toISOString();
      const recentIso = new Date(Date.now() - 5 * 60 * 1000).toISOString();
      const rawDb = db as unknown as { db: { query: (sql: string) => { run: (...args: unknown[]) => void } } };

      const polledWt = join(wtRoot, "pr-10");
      const polledBuild = makeBuild(polledWt, 5);
      const polledTask = db.upsertTask({
        id: "pr-10",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 10,
        title: "Polled idle PR",
        url: "https://github.com/org/heeler/pull/10",
        author: "a",
        status: "needs_decision",
      });
      db.updateTask(polledTask.id, {
        worktree_path: polledWt,
        last_activity_at: oldIso,
        finished_at: recentIso,
      });
      const oldRun = db.createRun({
        task_id: polledTask.id,
        kind: "default",
        requested_by: "system",
        engine: "claude",
      });
      rawDb.db
        .query("UPDATE runs SET status = 'done', created_at = ?, started_at = ?, finished_at = ? WHERE id = ?")
        .run(oldIso, oldIso, oldIso, oldRun.id);
      rawDb.db.query("UPDATE tasks SET updated_at = ? WHERE id = ?").run(recentIso, polledTask.id);

      const recentRunWt = join(wtRoot, "pr-11");
      const recentRunBuild = makeBuild(recentRunWt, 5);
      const recentRunTask = db.upsertTask({
        id: "pr-11",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 11,
        title: "Recently run PR",
        url: "https://github.com/org/heeler/pull/11",
        author: "a",
        status: "ready_to_merge",
      });
      db.updateTask(recentRunTask.id, {
        worktree_path: recentRunWt,
        last_activity_at: oldIso,
      });
      const recentRun = db.createRun({
        task_id: recentRunTask.id,
        kind: "verify",
        requested_by: "system",
        engine: "claude",
      });
      rawDb.db
        .query("UPDATE runs SET status = 'done', created_at = ?, started_at = ?, finished_at = ? WHERE id = ?")
        .run(recentIso, recentIso, recentIso, recentRun.id);

      const activeWt = join(wtRoot, "pr-12");
      const activeBuild = makeBuild(activeWt, 10);
      const activeTask = db.upsertTask({
        id: "pr-12",
        repo_key: "heeler",
        base_branch: "main",
        kind: "pr",
        number: 12,
        title: "Active PR",
        url: "https://github.com/org/heeler/pull/12",
        author: "a",
        status: "running",
      });
      db.updateTask(activeTask.id, {
        worktree_path: activeWt,
        last_activity_at: oldIso,
      });

      const cfg = parseConfig(`
[projects.demo]
name = "Demo"

[projects.demo.repos.heeler]
repo = "org/heeler"
repo_path = "${repoDir}"
worktree_root = "${wtRoot}"
platform = "ios"
`);

      const removed = cleanupStaleWorktreeBuilds(cfg, db);
      expect(removed).toEqual([polledBuild]);
      expect(existsSync(polledBuild)).toBe(false);
      expect(existsSync(recentRunBuild)).toBe(true);
      expect(existsSync(activeBuild)).toBe(true);
    } finally {
      db.close();
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
