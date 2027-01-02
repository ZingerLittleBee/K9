import { Database } from "bun:sqlite";
import { ensureK9Home } from "./config";
import { DB_PATH } from "./paths";
import { renamedTaskUrl } from "./projects";
import type {
  ApiUsageDay,
  ApiUsageInsert,
  ApiUsagePurposeTotal,
  ApiUsageRecord,
  ApiUsageTotals,
  CIStatus,
  CommentSummary,
  CommentTranslation,
  DraftKind,
  DraftRecord,
  DraftStatus,
  MemoryBatch,
  MemoryBatchKind,
  MemoryChange,
  MemoryEntry,
  MemoryEvidence,
  MemoryUndo,
  MergeableStatus,
  MergeCIWait,
  OpenRunSummary,
  RelatedPRRecord,
  RepoBaselineRecord,
  RunKind,
  RunRecord,
  RunRequester,
  RunStatus,
  SimulatorFamily,
  SimulatorLease,
  TaskKind,
  TaskRecord,
  TaskStatus,
  WebPreviewRecord,
  WebPreviewStatus,
  WorkbenchSessionRecord,
  WorkbenchSessionRow,
  WorkbenchSessionStatus,
} from "./types";

const API_USAGE_TOTALS_SQL = `
  COALESCE(SUM(cost_usd), 0) AS cost_usd,
  COUNT(*) AS calls,
  COALESCE(SUM(CASE WHEN cost_usd IS NULL THEN 1 ELSE 0 END), 0) AS unpriced_calls,
  COALESCE(SUM(CASE WHEN price_source = 'subscription' THEN 1 ELSE 0 END), 0) AS subscription_calls,
  COALESCE(SUM(input_tokens), 0) AS input_tokens,
  COALESCE(SUM(output_tokens), 0) AS output_tokens,
  COALESCE(SUM(cache_read_tokens), 0) AS cache_read_tokens,
  COALESCE(SUM(cache_write_tokens), 0) AS cache_write_tokens
`;

const REPO_BASELINE_ADOPTION_META = "repo_baseline_adoption";

const ARCHIVED_AT_SQL = "archived_at = CASE WHEN ? = 'archived' THEN COALESCE(archived_at, ?) END";

const TASK_ORDER_SQL = `
  ORDER BY
    CASE status
      WHEN 'awaiting_input' THEN 0
      WHEN 'running' THEN 1
      WHEN 'triaging' THEN 1
      WHEN 'needs_decision' THEN 2
      WHEN 'queued' THEN 2
      WHEN 'ready_to_merge' THEN 3
      WHEN 'took_over_and_fixed' THEN 3
      WHEN 'fix_ready_for_pr' THEN 3
      WHEN 'fixed_ready' THEN 3
      WHEN 'needs_device' THEN 3
      WHEN 'reproduced' THEN 3
      WHEN 'needs_review' THEN 3
      WHEN 'needs_info' THEN 3
      WHEN 'tracking' THEN 3
      WHEN 'close_recommended' THEN 3
      WHEN 'failed' THEN 4
      WHEN 'stalled' THEN 4
      WHEN 'security_blocked' THEN 4
      WHEN 'blocked' THEN 4
      WHEN 'on_hold' THEN 5
      WHEN 'archived' THEN 6
      ELSE 4
    END ASC,
    number DESC,
    id ASC
`;

function countPendingActionsInMessagesJson(raw: string | null): number {
  if (!raw || !raw.includes('"state":"pending"')) {
    return 0;
  }
  try {
    const parsed = JSON.parse(raw) as unknown;
    if (!Array.isArray(parsed)) {
      return 0;
    }
    let count = 0;
    for (const item of parsed) {
      if (item && typeof item === "object") {
        const action = (item as { action?: { state?: unknown } }).action;
        if (action && action.state === "pending") {
          count += 1;
        }
      }
    }
    return count;
  } catch {
    return 0;
  }
}

export type FinishedRunRow = Pick<RunRecord, "id" | "task_id" | "kind" | "engine"> & {
  started_at: string;
  finished_at: string;
  memory_ids: string | null;
};

type MemoryRow = Omit<MemoryEntry, "how_to" | "evidence"> & { how_to: number; evidence_json: string };
type MemoryBatchRow = Omit<MemoryBatch, "changes"> & { changes_json: string };

function memoryEntry({ how_to, evidence_json, ...row }: MemoryRow): MemoryEntry {
  return { ...row, how_to: how_to === 1, evidence: JSON.parse(evidence_json) as MemoryEvidence[] };
}

function memoryBatch({ changes_json, ...row }: MemoryBatchRow): MemoryBatch {
  return { ...row, changes: JSON.parse(changes_json) as MemoryChange[] };
}

export const MEMORY_DB = ":memory:";

export class K9Database {
  private db: Database;
  private confirm: (() => Promise<void>) | null = null;

  constructor(path = DB_PATH) {
    ensureK9Home();
    this.db = new Database(path, { create: true });
    this.db.exec("PRAGMA journal_mode = WAL;");
    this.db.exec("PRAGMA busy_timeout = 5000;");
    this.migrate();
  }

  get handle(): Database {
    return this.db;
  }

  runMigrations(): void {
    this.migrate();
  }

  confirmWith(confirm: () => Promise<void>): void {
    this.confirm = confirm;
  }

  async confirmed(): Promise<void> {
    await this.confirm?.();
  }

  private migrate(): void {
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS tasks (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        number INTEGER NOT NULL,
        title TEXT NOT NULL,
        url TEXT NOT NULL,
        author TEXT NOT NULL,
        head_sha TEXT,
        status TEXT NOT NULL,
        engine TEXT,
        worktree_path TEXT,
        branch_name TEXT,
        rex_session_id TEXT,
        rex_session_label TEXT,
        simulator_udid TEXT,
        summary TEXT,
        report_path TEXT,
        fixes_json TEXT,
        needs_device INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        started_at TEXT,
        finished_at TEXT
      );

      CREATE TABLE IF NOT EXISTS drafts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id TEXT NOT NULL,
        target_type TEXT NOT NULL,
        target_number INTEGER NOT NULL,
        kind TEXT NOT NULL,
        body TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        resolved_at TEXT
      );

      CREATE TABLE IF NOT EXISTS simulator_leases (
        udid TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        task_id TEXT,
        leased_at TEXT
      );

      CREATE TABLE IF NOT EXISTS meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS runs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        status TEXT NOT NULL,
        requested_by TEXT NOT NULL,
        engine TEXT,
        request_json TEXT,
        head_sha TEXT,
        patch_id TEXT,
        verdict TEXT,
        result_json TEXT,
        created_at TEXT NOT NULL,
        started_at TEXT,
        finished_at TEXT
      );

      CREATE INDEX IF NOT EXISTS runs_task_status ON runs (task_id, status);

      CREATE TABLE IF NOT EXISTS workbench_sessions (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active',
        preview TEXT,
        message_count INTEGER NOT NULL DEFAULT 0,
        pending_action_count INTEGER NOT NULL DEFAULT 0,
        open_question_count INTEGER NOT NULL DEFAULT 0,
        messages_json TEXT NOT NULL DEFAULT '[]',
        history_json TEXT NOT NULL DEFAULT '[]',
        plan_json TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS api_usage (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at TEXT NOT NULL,
        provider TEXT NOT NULL,
        provider_type TEXT NOT NULL,
        model TEXT NOT NULL,
        purpose TEXT NOT NULL,
        project_id TEXT,
        task_id TEXT,
        session_id TEXT,
        input_tokens INTEGER NOT NULL DEFAULT 0,
        output_tokens INTEGER NOT NULL DEFAULT 0,
        cache_read_tokens INTEGER NOT NULL DEFAULT 0,
        cache_write_tokens INTEGER NOT NULL DEFAULT 0,
        reasoning_tokens INTEGER NOT NULL DEFAULT 0,
        cost_usd REAL,
        price_source TEXT NOT NULL,
        ok INTEGER NOT NULL DEFAULT 1
      );

      CREATE TABLE IF NOT EXISTS web_previews (
        task_id TEXT PRIMARY KEY,
        port INTEGER NOT NULL UNIQUE,
        pid INTEGER,
        status TEXT NOT NULL DEFAULT 'stopped',
        command TEXT,
        error TEXT,
        started_at TEXT,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS comment_translations (
        comment_id TEXT NOT NULL,
        language TEXT NOT NULL,
        body_hash TEXT NOT NULL,
        same_language INTEGER NOT NULL DEFAULT 0,
        text TEXT NOT NULL,
        provider TEXT,
        created_at TEXT NOT NULL,
        PRIMARY KEY (comment_id, language)
      );

      CREATE TABLE IF NOT EXISTS comment_summaries (
        task_id TEXT NOT NULL,
        language TEXT NOT NULL,
        source_hash TEXT NOT NULL,
        summary_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        PRIMARY KEY (task_id, language)
      );

      CREATE TABLE IF NOT EXISTS memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id TEXT NOT NULL,
        repo_key TEXT,
        status TEXT NOT NULL,
        source TEXT NOT NULL,
        topic TEXT NOT NULL,
        how_to INTEGER NOT NULL DEFAULT 0,
        text TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT '',
        trap TEXT NOT NULL DEFAULT '',
        hold TEXT NOT NULL DEFAULT '',
        evidence_json TEXT NOT NULL DEFAULT '[]',
        active_since TEXT,
        shown INTEGER NOT NULL DEFAULT 0,
        recurred INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS memory_batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        session_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        read_until TEXT NOT NULL,
        episodes INTEGER NOT NULL DEFAULT 0,
        lines INTEGER NOT NULL DEFAULT 0,
        changes_json TEXT NOT NULL DEFAULT '[]',
        error TEXT,
        undone_at TEXT
      );

      CREATE INDEX IF NOT EXISTS memories_project_status ON memories (project_id, status);
      CREATE INDEX IF NOT EXISTS memory_batches_project ON memory_batches (project_id, id DESC);
      CREATE INDEX IF NOT EXISTS api_usage_provider_created ON api_usage (provider, created_at);
      CREATE INDEX IF NOT EXISTS api_usage_created ON api_usage (created_at);
      CREATE INDEX IF NOT EXISTS api_usage_task ON api_usage (task_id);
      CREATE INDEX IF NOT EXISTS api_usage_session ON api_usage (session_id);
    `);

    const adoptCommentReadCursor = !this.hasColumn("tasks", "comments_read_at");
    const backfillPendingActionCount = !this.hasColumn("workbench_sessions", "pending_action_count");
    const backfillAutoMergeCIWait =
      this.hasColumn("tasks", "auto_merge_skip_ci") && !this.hasColumn("tasks", "auto_merge_ci_wait");
    const additions = [
      "ALTER TABLE tasks ADD COLUMN progress_percent INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN progress_step TEXT",
      "ALTER TABLE tasks ADD COLUMN live_activity TEXT",
      "ALTER TABLE tasks ADD COLUMN screenshot_count INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN last_activity_at TEXT",
      "ALTER TABLE tasks ADD COLUMN ci_status TEXT",
      "ALTER TABLE tasks ADD COLUMN ci_checks_json TEXT",
      "ALTER TABLE tasks ADD COLUMN mergeable TEXT",
      "ALTER TABLE tasks ADD COLUMN merge_state_status TEXT",
      "ALTER TABLE tasks ADD COLUMN local_merge_clean INTEGER",
      "ALTER TABLE tasks ADD COLUMN conflict_files_json TEXT",
      "ALTER TABLE tasks ADD COLUMN auto_merge_method TEXT",
      "ALTER TABLE tasks ADD COLUMN auto_merge_sha TEXT",
      "ALTER TABLE tasks ADD COLUMN auto_merge_ci_wait TEXT",
      "ALTER TABLE tasks ADD COLUMN hold_by TEXT",
      "ALTER TABLE tasks ADD COLUMN hold_reason TEXT",
      "ALTER TABLE tasks ADD COLUMN hold_previous_status TEXT",
      "ALTER TABLE tasks ADD COLUMN hold_comment_count INTEGER",
      "ALTER TABLE tasks ADD COLUMN linked_pr_number INTEGER",
      "ALTER TABLE tasks ADD COLUMN linked_pr_url TEXT",
      "ALTER TABLE tasks ADD COLUMN rex_window_id TEXT",
      "ALTER TABLE tasks ADD COLUMN ci_fix_loop_active INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN ci_fix_attempt INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN ci_fix_max_attempts INTEGER NOT NULL DEFAULT 5",
      "ALTER TABLE tasks ADD COLUMN ci_fix_watched_sha TEXT",
      "ALTER TABLE tasks ADD COLUMN ci_fix_pushed_at TEXT",
      "ALTER TABLE tasks ADD COLUMN retry_count INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN max_retries INTEGER NOT NULL DEFAULT 3",
      "ALTER TABLE tasks ADD COLUMN last_retry_at TEXT",
      "ALTER TABLE tasks ADD COLUMN last_error TEXT",
      "ALTER TABLE tasks ADD COLUMN base_branch TEXT DEFAULT 'main'",
      "ALTER TABLE tasks ADD COLUMN head_ref_name TEXT",
      "ALTER TABLE tasks ADD COLUMN parent_task_id TEXT",
      "ALTER TABLE tasks ADD COLUMN stack_id TEXT",
      "ALTER TABLE tasks ADD COLUMN stack_order INTEGER",
      "ALTER TABLE tasks ADD COLUMN stack_total INTEGER",
      "ALTER TABLE tasks ADD COLUMN review_decision TEXT",
      "ALTER TABLE tasks ADD COLUMN unresolved_threads_count INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN review_threads_json TEXT",
      "ALTER TABLE tasks ADD COLUMN blocker_tier TEXT",
      "ALTER TABLE tasks ADD COLUMN additions INTEGER",
      "ALTER TABLE tasks ADD COLUMN deletions INTEGER",
      "ALTER TABLE tasks ADD COLUMN changed_files INTEGER",
      "ALTER TABLE tasks ADD COLUMN rebase_attempts INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN autonomy_level TEXT",
      "ALTER TABLE tasks ADD COLUMN existing_fix_ref TEXT",
      "ALTER TABLE tasks ADD COLUMN verified_patch_id TEXT",
      "ALTER TABLE tasks ADD COLUMN verified_head_sha TEXT",
      "ALTER TABLE tasks ADD COLUMN verifier_verdict TEXT",
      "ALTER TABLE tasks ADD COLUMN verifier_engine TEXT",
      "ALTER TABLE tasks ADD COLUMN verifier_summary TEXT",
      "ALTER TABLE tasks ADD COLUMN interrogate_report_json TEXT",
      "ALTER TABLE tasks ADD COLUMN decision_brief_json TEXT",
      "ALTER TABLE tasks ADD COLUMN comment_slop_json TEXT",
      "ALTER TABLE tasks ADD COLUMN followup_messages_json TEXT",
      "ALTER TABLE tasks ADD COLUMN issue_body TEXT",
      "ALTER TABLE tasks ADD COLUMN issue_brief_json TEXT",
      "ALTER TABLE tasks ADD COLUMN archive_reason TEXT",
      "ALTER TABLE tasks ADD COLUMN archive_note TEXT",
      "ALTER TABLE tasks ADD COLUMN eval_stage TEXT",
      "ALTER TABLE tasks ADD COLUMN eval_recommendation TEXT",
      "ALTER TABLE tasks ADD COLUMN eval_needs_hands_on_test INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN eval_hands_on_test_plan TEXT",
      "ALTER TABLE tasks ADD COLUMN eval_tested_at TEXT",
      "ALTER TABLE tasks ADD COLUMN eval_auto_pr INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE simulator_leases ADD COLUMN family TEXT",
      "ALTER TABLE simulator_leases ADD COLUMN released_at TEXT",
      "ALTER TABLE simulator_leases ADD COLUMN last_task_id TEXT",
      "ALTER TABLE tasks ADD COLUMN repo_key TEXT",
      "ALTER TABLE tasks ADD COLUMN related_prs_json TEXT",
      "ALTER TABLE tasks ADD COLUMN accepted_head_sha TEXT",
      "ALTER TABLE tasks ADD COLUMN restack_onto_sha TEXT",
      "ALTER TABLE tasks ADD COLUMN restack_onto_base TEXT",
      "ALTER TABLE tasks ADD COLUMN is_cross_repository INTEGER",
      "ALTER TABLE tasks ADD COLUMN comments_seen_at TEXT",
      "ALTER TABLE tasks ADD COLUMN comments_read_at TEXT",
      "ALTER TABLE tasks ADD COLUMN comments_scanned_at TEXT",
      "ALTER TABLE tasks ADD COLUMN latest_comment_at TEXT",
      "ALTER TABLE tasks ADD COLUMN latest_comment_author TEXT",
      "ALTER TABLE tasks ADD COLUMN unread_comment_count INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE tasks ADD COLUMN comment_activity_json TEXT",
      "ALTER TABLE tasks ADD COLUMN github_synced_at TEXT",
      "ALTER TABLE tasks ADD COLUMN screen_json TEXT",
      "ALTER TABLE tasks ADD COLUMN decision_after_run TEXT",
      "ALTER TABLE tasks ADD COLUMN decision_after_run_status TEXT",
      "ALTER TABLE tasks ADD COLUMN requirements_json TEXT",
      "ALTER TABLE tasks ADD COLUMN merged_fix_checked TEXT",
      "ALTER TABLE tasks ADD COLUMN fixed_by_pr INTEGER",
      "ALTER TABLE tasks ADD COLUMN archived_at TEXT",
      "ALTER TABLE workbench_sessions ADD COLUMN project_id TEXT",
      "ALTER TABLE workbench_sessions ADD COLUMN pending_action_count INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE workbench_sessions ADD COLUMN open_question_count INTEGER NOT NULL DEFAULT 0",
      "ALTER TABLE workbench_sessions ADD COLUMN plan_json TEXT",
      "CREATE INDEX IF NOT EXISTS tasks_repo_key_number ON tasks (repo_key, number)",
      "CREATE INDEX IF NOT EXISTS tasks_status ON tasks (status)",
      "CREATE INDEX IF NOT EXISTS runs_status ON runs (status)",
      "CREATE INDEX IF NOT EXISTS drafts_status_id ON drafts (status, id DESC)",
      "CREATE INDEX IF NOT EXISTS drafts_task_status ON drafts (task_id, status)",
      "CREATE INDEX IF NOT EXISTS workbench_sessions_updated ON workbench_sessions (updated_at DESC)",
    ];
    for (const sql of additions) {
      try {
        this.db.exec(sql);
      } catch {}
    }
    if (this.hasColumn("tasks", "risk_floor")) {
      this.db.exec("ALTER TABLE tasks DROP COLUMN risk_floor");
    }
    this.assertColumn("tasks", "auto_merge_ci_wait");
    if (backfillAutoMergeCIWait) {
      this.db.exec(`
        UPDATE tasks
        SET auto_merge_ci_wait = CASE WHEN auto_merge_skip_ci = 1 THEN 'none' ELSE 'all' END
        WHERE auto_merge_method IS NOT NULL
      `);
    }
    this.assertColumn("tasks", "repo_key");
    this.assertColumn("tasks", "related_prs_json");
    this.assertColumn("tasks", "accepted_head_sha");
    this.assertColumn("tasks", "restack_onto_sha");
    this.assertColumn("tasks", "restack_onto_base");
    this.assertColumn("tasks", "is_cross_repository");
    this.assertColumn("tasks", "comments_seen_at");
    for (const column of [
      "comments_read_at",
      "comments_scanned_at",
      "latest_comment_at",
      "latest_comment_author",
      "unread_comment_count",
      "comment_activity_json",
      "github_synced_at",
      "screen_json",
      "decision_after_run",
      "decision_after_run_status",
      "requirements_json",
      "merged_fix_checked",
      "fixed_by_pr",
      "archived_at",
      "additions",
      "deletions",
      "changed_files",
    ]) {
      this.assertColumn("tasks", column);
    }
    if (adoptCommentReadCursor) {
      this.db
        .query("UPDATE tasks SET comments_read_at = ? WHERE comments_read_at IS NULL")
        .run(new Date().toISOString());
    }
    if (this.getMeta("comment_activity_version") !== "2") {
      this.db.exec("UPDATE tasks SET comments_scanned_at = NULL");
      this.setMeta("comment_activity_version", "2");
    }
    this.db.exec(
      "UPDATE tasks SET archived_at = COALESCE(finished_at, created_at) WHERE status = 'archived' AND archived_at IS NULL"
    );
    this.db.exec("UPDATE tasks SET progress_step = 'Finished' WHERE progress_step LIKE 'Finished (%'");
    this.db.exec(
      "UPDATE tasks SET summary = substr(summary, length('Needs decision: ') + 1) WHERE summary LIKE 'Needs decision: %'"
    );
    this.assertColumn("workbench_sessions", "project_id");
    this.assertColumn("workbench_sessions", "pending_action_count");
    this.assertColumn("workbench_sessions", "open_question_count");
    this.assertColumn("workbench_sessions", "plan_json");
    if (backfillPendingActionCount) {
      const pendingRows = this.db
        .query("SELECT id, messages_json FROM workbench_sessions WHERE instr(messages_json, ?) > 0")
        .all('"state":"pending"') as Array<{ id: string; messages_json: string | null }>;
      const updateStmt = this.db.query("UPDATE workbench_sessions SET pending_action_count = ? WHERE id = ?");
      for (const row of pendingRows) {
        updateStmt.run(countPendingActionsInMessagesJson(row.messages_json), row.id);
      }
    }
    this.assertColumn("simulator_leases", "released_at");
    this.assertColumn("simulator_leases", "last_task_id");

    this.db.exec(`
      UPDATE tasks
      SET status = 'on_hold',
          hold_by = 'ai',
          hold_reason = CASE
            WHEN summary LIKE '%Draft PR%' THEN 'Draft PR (waiting until marked Ready for Review)'
            ELSE COALESCE(NULLIF(hold_reason, ''), NULLIF(summary, ''), 'Automatically placed on hold by AI')
          END
      WHERE status = 'skipped';
    `);

    this.db.exec(`
      UPDATE tasks
      SET archive_reason = CASE
        WHEN summary IN ('已关闭，已自动归档并清理', 'Cleaned up (CLOSED)') THEN 'external_closed'
        ELSE 'closed_k9'
      END
      WHERE status = 'archived'
        AND archive_reason IS NULL
        AND summary IN ('已关闭，已自动归档并清理', 'Cleaned up (CLOSED)', '已通过 K9 关闭，已自动归档并清理', 'Closed via K9');
    `);

    this.db.exec(`
      UPDATE tasks
      SET status = 'archived',
          archive_reason = 'handed_to_pr',
          finished_at = COALESCE(finished_at, updated_at)
      WHERE status = 'pr_created';
    `);

    this.db.exec(`
      UPDATE drafts
      SET status = 'dismissed',
          resolved_at = COALESCE(resolved_at, created_at)
      WHERE status = 'pending'
        AND task_id IN (SELECT id FROM tasks WHERE status = 'archived');
    `);

    this.migrateRepoBaselines();
  }

  private migrateRepoBaselines(): void {
    this.db
      .transaction(() => {
        if (this.db.query("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'repo_baselines'").get()) {
          return;
        }
        this.db.exec(`
          CREATE TABLE repo_baselines (
            repo_key TEXT PRIMARY KEY,
            repo TEXT,
            baseline_at TEXT,
            created_at TEXT NOT NULL,
            missing_since TEXT,
            missing_until TEXT
          );
        `);
        const used =
          Boolean(this.db.query("SELECT 1 FROM tasks LIMIT 1").get()) || this.getMeta("last_tick_at") !== null;
        if (!used) {
          return;
        }
        const now = new Date().toISOString();
        this.db
          .query(
            "INSERT INTO repo_baselines (repo_key, created_at) SELECT DISTINCT repo_key, ? FROM tasks WHERE repo_key IS NOT NULL"
          )
          .run(now);
        this.setMeta(REPO_BASELINE_ADOPTION_META, now);
      })
      .immediate();
  }

  private hasColumn(table: string, column: string): boolean {
    const rows = this.db.query(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>;
    return rows.some((row) => row.name === column);
  }

  private assertColumn(table: string, column: string): void {
    if (!this.hasColumn(table, column)) {
      throw new Error(`state.db is missing ${table}.${column}`);
    }
  }

  backfillRepoKeys(repoKey: string, urlMarker: string): { assigned: number; left: number } {
    const res = this.db
      .query(
        "UPDATE tasks SET repo_key = ? WHERE repo_key IS NULL AND (url NOT LIKE 'http%' OR instr(lower(url), ?) > 0)"
      )
      .run(repoKey, urlMarker);
    const row = this.db.query("SELECT COUNT(*) AS count FROM tasks WHERE repo_key IS NULL").get() as { count: number };
    return { assigned: Number(res.changes), left: row.count };
  }

  adoptRenamedRepoRows(repoKey: string, currentSlug: string, configuredSlug: string): number {
    const from = `/${currentSlug}/`;
    const res = this.db
      .query("UPDATE tasks SET repo_key = ?, url = replace(url, ?, ?) WHERE repo_key IS NULL AND instr(url, ?) > 0")
      .run(repoKey, from, `/${configuredSlug}/`, from);
    return Number(res.changes);
  }

  renameRepo(repoKey: string, from: string, to: string): number {
    const rows = this.db.query("SELECT id, url FROM tasks WHERE repo_key = ?").all(repoKey) as Array<{
      id: string;
      url: string;
    }>;
    let moved = 0;
    for (const { id, url } of rows) {
      const renamed = renamedTaskUrl(url, from, to);
      if (renamed !== null) {
        this.db.query("UPDATE tasks SET url = ? WHERE id = ?").run(renamed, id);
        moved += 1;
      }
    }
    this.db.query("UPDATE repo_baselines SET repo = ? WHERE repo_key = ?").run(to, repoKey);
    return moved;
  }

  unassignedOpenTaskUrls(): string[] {
    const rows = this.db
      .query("SELECT url FROM tasks WHERE repo_key IS NULL AND status != 'archived'")
      .all() as Array<{ url: string }>;
    return rows.map((row) => row.url);
  }

  listRepoBaselines(): RepoBaselineRecord[] {
    return this.db.query("SELECT * FROM repo_baselines ORDER BY repo_key").all() as RepoBaselineRecord[];
  }

  getRepoBaseline(repoKey: string): RepoBaselineRecord | null {
    return this.db.query("SELECT * FROM repo_baselines WHERE repo_key = ?").get(repoKey) as RepoBaselineRecord | null;
  }

  createRepoBaseline(repoKey: string, repo: string, baselineAt: string | null): void {
    this.db
      .query("INSERT OR IGNORE INTO repo_baselines (repo_key, repo, baseline_at, created_at) VALUES (?, ?, ?, ?)")
      .run(repoKey, repo, baselineAt, new Date().toISOString());
  }

  adoptPendingRepoBaselines(repos: Array<{ key: string; repo: string }>): string[] | null {
    return this.db
      .transaction(() => {
        if (this.getMeta(REPO_BASELINE_ADOPTION_META) === null) {
          return null;
        }
        for (const repo of repos) {
          this.createRepoBaseline(repo.key, repo.repo, null);
        }
        this.deleteMeta(REPO_BASELINE_ADOPTION_META);
        return this.listRepoBaselines()
          .filter((row) => row.baseline_at === null)
          .map((row) => row.repo_key);
      })
      .immediate();
  }

  markRepoBaselineSeen(repoKey: string, repo: string): void {
    this.db
      .query("UPDATE repo_baselines SET repo = ?, missing_since = NULL, missing_until = NULL WHERE repo_key = ?")
      .run(repo, repoKey);
  }

  markRepoBaselineMissing(repoKey: string, at: string): void {
    this.db
      .query(
        "UPDATE repo_baselines SET missing_since = COALESCE(missing_since, ?), missing_until = ? WHERE repo_key = ?"
      )
      .run(at, at, repoKey);
  }

  deleteRepoBaseline(repoKey: string): void {
    this.db.query("DELETE FROM repo_baselines WHERE repo_key = ?").run(repoKey);
  }

  skipRepoBacklog(repoKey: string, at: string): void {
    this.db.query("UPDATE repo_baselines SET baseline_at = ? WHERE repo_key = ?").run(at, repoKey);
    this.db
      .query(
        "UPDATE tasks SET comments_seen_at = ? WHERE repo_key = ? AND status != 'archived' AND (comments_seen_at IS NULL OR comments_seen_at < ?)"
      )
      .run(at, repoKey, at);
  }

  close(): void {
    this.db.close();
  }

  transaction<T>(work: () => T): T {
    return this.db.transaction(work).immediate();
  }

  setMeta(key: string, value: string): void {
    this.db
      .query("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")
      .run(key, value);
  }

  listWorkbenchSessions(limit = 300): WorkbenchSessionRow[] {
    return this.db
      .query(
        "SELECT id, project_id, title, status, preview, message_count, pending_action_count, open_question_count, created_at, updated_at FROM workbench_sessions ORDER BY updated_at DESC LIMIT ?"
      )
      .all(limit) as WorkbenchSessionRow[];
  }

  listWorkbenchMessagesMentioning(text: string): string[] {
    const rows = this.db
      .query("SELECT messages_json FROM workbench_sessions WHERE instr(messages_json, ?) > 0")
      .all(text) as Array<{ messages_json: string | null }>;
    return rows.flatMap((row) => (row.messages_json ? [row.messages_json] : []));
  }

  listWorkbenchSessionIdsMentioning(text: string): string[] {
    const rows = this.db
      .query("SELECT id FROM workbench_sessions WHERE instr(messages_json, ?) > 0")
      .all(text) as Array<{ id: string }>;
    return rows.map((row) => row.id);
  }

  getWorkbenchSession(id: string): WorkbenchSessionRecord | null {
    return this.db.query("SELECT * FROM workbench_sessions WHERE id = ?").get(id) as WorkbenchSessionRecord | null;
  }

  createWorkbenchSession(id: string, title: string, projectId: string | null): WorkbenchSessionRecord {
    const now = new Date().toISOString();
    this.db
      .query("INSERT INTO workbench_sessions (id, title, project_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?)")
      .run(id, title, projectId ?? null, now, now);
    return this.getWorkbenchSession(id)!;
  }

  saveWorkbenchSession(
    id: string,
    patch: {
      messages_json: string;
      history_json: string;
      preview: string | null;
      message_count: number;
      pending_action_count?: number;
      open_question_count?: number;
      plan_json?: string | null;
    }
  ): void {
    const pendingCount =
      typeof patch.pending_action_count === "number"
        ? patch.pending_action_count
        : countPendingActionsInMessagesJson(patch.messages_json);
    this.db
      .query(
        "UPDATE workbench_sessions SET messages_json = ?, history_json = ?, preview = ?, message_count = ?, pending_action_count = ?, open_question_count = ?, plan_json = ?, updated_at = ? WHERE id = ?"
      )
      .run(
        patch.messages_json,
        patch.history_json,
        patch.preview,
        patch.message_count,
        pendingCount,
        patch.open_question_count ?? 0,
        patch.plan_json ?? null,
        new Date().toISOString(),
        id
      );
  }

  setWorkbenchSessionStatus(id: string, status: WorkbenchSessionStatus): WorkbenchSessionRecord | null {
    this.db.query("UPDATE workbench_sessions SET status = ? WHERE id = ?").run(status, id);
    return this.getWorkbenchSession(id);
  }

  renameWorkbenchSession(id: string, title: string): WorkbenchSessionRecord | null {
    this.db.query("UPDATE workbench_sessions SET title = ? WHERE id = ?").run(title, id);
    return this.getWorkbenchSession(id);
  }

  insertApiUsage(row: ApiUsageInsert): void {
    this.db
      .query(
        `INSERT INTO api_usage (
          created_at, provider, provider_type, model, purpose, project_id, task_id, session_id,
          input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens,
          cost_usd, price_source, ok
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      )
      .run(
        row.created_at,
        row.provider,
        row.provider_type,
        row.model,
        row.purpose,
        row.project_id,
        row.task_id,
        row.session_id,
        row.input_tokens,
        row.output_tokens,
        row.cache_read_tokens,
        row.cache_write_tokens,
        row.reasoning_tokens,
        row.cost_usd,
        row.price_source,
        row.ok ? 1 : 0
      );
  }

  apiUsageCostSince(provider: string, since: string): number {
    const row = this.db
      .query("SELECT COALESCE(SUM(cost_usd), 0) AS cost FROM api_usage WHERE provider = ? AND created_at >= ?")
      .get(provider, since) as { cost: number };
    return row.cost;
  }

  apiUsageTotals(where: string, ...params: Array<string | null>): ApiUsageTotals {
    return this.db
      .query(`SELECT ${API_USAGE_TOTALS_SQL} FROM api_usage WHERE ${where}`)
      .get(...params) as ApiUsageTotals;
  }

  apiUsageTotalsByProvider(since: string): Array<ApiUsageTotals & { provider: string }> {
    return this.db
      .query(
        `SELECT provider, ${API_USAGE_TOTALS_SQL} FROM api_usage WHERE created_at >= ? GROUP BY provider ORDER BY provider`
      )
      .all(since) as Array<ApiUsageTotals & { provider: string }>;
  }

  apiUsageTotalsBySession(sessionIds: string[]): Map<string, ApiUsageTotals> {
    const totals = new Map<string, ApiUsageTotals>();
    if (sessionIds.length === 0) return totals;
    const rows = this.db
      .query(
        `SELECT session_id, ${API_USAGE_TOTALS_SQL} FROM api_usage
         WHERE session_id IN (SELECT value FROM json_each(?)) GROUP BY session_id`
      )
      .all(JSON.stringify(sessionIds)) as Array<ApiUsageTotals & { session_id: string }>;
    for (const { session_id, ...rest } of rows) {
      totals.set(session_id, rest);
    }
    return totals;
  }

  apiUsageDays(since: string): ApiUsageDay[] {
    return this.db
      .query(
        `SELECT date(created_at, 'localtime') AS date, provider,
                COALESCE(SUM(cost_usd), 0) AS cost_usd, COUNT(*) AS calls
         FROM api_usage WHERE created_at >= ? GROUP BY date, provider ORDER BY date, provider`
      )
      .all(since) as ApiUsageDay[];
  }

  apiUsagePurposes(since: string): ApiUsagePurposeTotal[] {
    return this.db
      .query(
        `SELECT purpose, COALESCE(SUM(cost_usd), 0) AS cost_usd, COUNT(*) AS calls,
                COALESCE(SUM(CASE WHEN price_source = 'subscription' THEN 1 ELSE 0 END), 0) AS subscription_calls
         FROM api_usage WHERE created_at >= ? GROUP BY purpose ORDER BY cost_usd DESC, purpose`
      )
      .all(since) as ApiUsagePurposeTotal[];
  }

  listApiUsageForTask(taskId: string): ApiUsageRecord[] {
    return this.db
      .query("SELECT * FROM api_usage WHERE task_id = ? ORDER BY created_at, id")
      .all(taskId) as ApiUsageRecord[];
  }

  renameApiUsageProvider(from: string, to: string): number {
    const res = this.db.query("UPDATE api_usage SET provider = ? WHERE provider = ?").run(to, from);
    return Number(res.changes);
  }

  deleteMeta(key: string): void {
    this.db.query("DELETE FROM meta WHERE key = ?").run(key);
  }

  listMemories(projectId: string): MemoryEntry[] {
    const rows = this.db.query("SELECT * FROM memories WHERE project_id = ? ORDER BY id").all(projectId) as MemoryRow[];
    return rows.map(memoryEntry);
  }

  getMemory(id: number): MemoryEntry | null {
    const row = this.db.query("SELECT * FROM memories WHERE id = ?").get(id) as MemoryRow | null;
    return row ? memoryEntry(row) : null;
  }

  listMemoryBatches(projectId: string, limit: number): MemoryBatch[] {
    const rows = this.db
      .query(
        `SELECT * FROM memory_batches
         WHERE project_id = ?1 AND (changes_json != '[]' OR id IN (
           (SELECT MAX(id) FROM memory_batches WHERE project_id = ?1),
           (SELECT MAX(id) FROM memory_batches WHERE project_id = ?1 AND error IS NULL)
         ))
         ORDER BY id DESC LIMIT ?2`
      )
      .all(projectId, limit) as MemoryBatchRow[];
    return rows.map(memoryBatch);
  }

  listMemoryBatchesOf(memoryId: number): MemoryBatch[] {
    const rows = this.db
      .query(
        `SELECT * FROM memory_batches
         WHERE EXISTS (
           SELECT 1 FROM json_each(changes_json)
           WHERE ?1 IN (json_extract(value, '$.memory_id'), json_extract(value, '$.same_as')) AND NOT json_extract(value, '$.refused')
         ) ORDER BY id DESC`
      )
      .all(memoryId) as MemoryBatchRow[];
    return rows.map(memoryBatch);
  }

  listUndoneMemoryBatches(projectId: string): MemoryBatch[] {
    const rows = this.db
      .query("SELECT * FROM memory_batches WHERE project_id = ? AND undone_at IS NOT NULL")
      .all(projectId) as MemoryBatchRow[];
    return rows.map(memoryBatch);
  }

  lastMemoryBatch(projectId: string, kind: MemoryBatchKind, before = Number.MAX_SAFE_INTEGER): MemoryBatch | null {
    const row = this.db
      .query("SELECT * FROM memory_batches WHERE project_id = ? AND kind = ? AND id < ? ORDER BY id DESC LIMIT 1")
      .get(projectId, kind, before) as MemoryBatchRow | null;
    return row ? memoryBatch(row) : null;
  }

  projectActiveSince(projectId: string, repoKeys: string[], since: string): boolean {
    const row = this.db
      .query(
        `SELECT EXISTS (
                  SELECT 1 FROM memory_batches
                  WHERE project_id = ? AND kind = 'learn' AND created_at > ? AND episodes + lines > 0
                ) OR EXISTS (
                  SELECT 1 FROM runs JOIN tasks ON tasks.id = runs.task_id
                  WHERE runs.finished_at > ? AND tasks.repo_key IN (SELECT value FROM json_each(?))
                ) AS active`
      )
      .get(projectId, since, since, JSON.stringify(repoKeys)) as { active: number };
    return row.active === 1;
  }

  commitMemoryBatch(
    batch: Omit<MemoryBatch, "id" | "undone_at">,
    counters: Map<number, { shown: number; recurred: number }>
  ): MemoryBatch {
    return this.db
      .transaction(() => {
        const changes = batch.changes.map((change) => this.applyMemoryChange(change));
        const count = this.db.query(
          "UPDATE memories SET shown = shown + ?, recurred = recurred + ? WHERE id = ? AND active_since < ?"
        );
        for (const [id, { shown, recurred }] of counters) {
          count.run(shown, recurred, id, batch.created_at);
        }
        const row = this.db
          .query(
            `INSERT INTO memory_batches (project_id, kind, session_id, created_at, read_until, episodes, lines, changes_json, error)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING *`
          )
          .get(
            batch.project_id,
            batch.kind,
            batch.session_id,
            batch.created_at,
            batch.read_until,
            batch.episodes,
            batch.lines,
            JSON.stringify(changes.map((change) => ({ ...change, after: change.after && { ...change.after, evidence: [] } }))),
            batch.error
          ) as MemoryBatchRow;
        return memoryBatch(row);
      })
      .immediate();
  }

  undoMemoryBatch(id: number, now: string, hold: string): MemoryUndo {
    return this.db
      .transaction(() => {
        const row = this.db.query("SELECT * FROM memory_batches WHERE id = ?").get(id) as MemoryBatchRow | null;
        if (!row) {
          throw new Error(`There is no memory batch ${id}`);
        }
        const { changes, undone_at } = memoryBatch(row);
        const open = changes.filter((change) => change.after && !change.undone_at);
        const undo: MemoryUndo = { batch_id: id, restored: [], removed: [], kept: [] };
        for (const change of open) {
          const { op, before } = change;
          const current = this.getMemory(Number(change.memory_id));
          if (current && current.hold !== hold && op !== "seen") {
            const later = this.memoryBatchBuiltOn(id, change, current);
            if (later) {
              undo.kept.push({ memory_id: current.id, ...later });
              if (!later.retired) continue;
            } else {
              const standing = before && this.standingMemory(id, before);
              const counted =
                standing?.active_since === current.active_since
                  ? { shown: current.shown, recurred: current.recurred }
                  : { active_since: standing?.active_since ? now : null, shown: 0, recurred: 0 };
              this.updateMemory(
                standing
                  ? { ...standing, ...counted }
                  : { ...current, status: "retired", hold, active_since: null, updated_at: now },
                current.updated_at
              );
              (standing ? undo.restored : undo.removed).push(current.id);
            }
          }
          change.undone_at = now;
        }
        const blocked = undo.kept.find((item) => !item.retired);
        if (open.every((change) => !change.undone_at) && (blocked || undone_at)) {
          throw new Error(
            blocked
              ? `batch ${blocked.batch_id} built on m${blocked.memory_id}, undo that batch first`
              : `Memory batch ${id} is already undone`
          );
        }
        this.db
          .query("UPDATE memory_batches SET undone_at = ?, changes_json = ? WHERE id = ?")
          .run(now, JSON.stringify(changes), id);
        return undo;
      })
      .immediate();
  }

  private memoryBatchBuiltOn(
    batchId: number,
    { before, after }: MemoryChange,
    { id, status }: MemoryEntry
  ): { batch_id: number; retired: boolean } | undefined {
    const onlyStatus = before?.text === after?.text && before?.detail === after?.detail;
    const reworded = ({ before: from, after: to }: MemoryChange) =>
      from?.text !== to?.text || (from?.status === "active" && from.detail !== to?.detail);
    const builtOn = (next: MemoryChange) =>
      next.memory_id !== id
        ? next.op === "retire"
        : before
          ? next.op !== "seen" || onlyStatus
          : next.op === "update" && reworded(next);
    const later = this.listMemoryBatchesOf(id)
      .filter((batch) => batch.id > batchId)
      .flatMap((batch) => batch.changes.map((next) => ({ next, batch_id: batch.id })))
      .filter(({ next }) => [next.memory_id, next.same_as].includes(id) && !next.refused && !next.undone_at);
    const moved = later.find(({ next }) => next.memory_id !== id && next.op === "update");
    if (moved) {
      return { batch_id: moved.batch_id, retired: false };
    }
    const retired = status === "retired";
    const found = before || !retired ? later.find(({ next }) => builtOn(next)) : undefined;
    return found && { batch_id: found.batch_id, retired };
  }

  private standingMemory(batchId: number, before: MemoryEntry): MemoryEntry {
    const earlier = this.listMemoryBatchesOf(before.id)
      .filter((batch) => batch.id < batchId)
      .flatMap((batch) => batch.changes)
      .filter((change) => change.memory_id === before.id && change.op !== "seen" && !change.refused);
    let standing = before;
    for (const { before: from, after: to, undone_at } of earlier) {
      if (!undone_at) break;
      if (from && to?.status === standing.status && to.text === standing.text && to.detail === standing.detail) {
        standing = from;
      }
    }
    return standing;
  }

  private applyMemoryChange(change: MemoryChange): MemoryChange {
    const { after, before } = change;
    if (change.refused || !after) {
      return change;
    }
    if (!before) {
      const row = this.db
        .query("INSERT INTO memories (project_id, status, source, topic, text, created_at, updated_at) VALUES (?, '', '', '', '', ?, '') RETURNING id")
        .get(after.project_id, after.created_at) as { id: number };
      const added = { ...after, id: row.id };
      this.updateMemory(added, "");
      return { ...change, memory_id: added.id, after: added };
    }
    return this.updateMemory(after, before.updated_at)
      ? change
      : { ...change, refused: true, reason: "the entry changed while the batch ran", after: null };
  }

  private updateMemory(entry: MemoryEntry, expectedUpdatedAt: string): boolean {
    const result = this.db
      .query(
        `UPDATE memories SET repo_key = ?, status = ?, source = ?, topic = ?, how_to = ?, text = ?, detail = ?, trap = ?, hold = ?,
           evidence_json = ?, active_since = ?, shown = ?, recurred = ?, updated_at = ?
         WHERE id = ? AND updated_at = ?`
      )
      .run(
        entry.repo_key,
        entry.status,
        entry.source,
        entry.topic,
        entry.how_to ? 1 : 0,
        entry.text,
        entry.detail,
        entry.trap,
        entry.hold,
        JSON.stringify(entry.evidence),
        entry.active_since,
        entry.shown,
        entry.recurred,
        entry.updated_at,
        entry.id,
        expectedUpdatedAt
      );
    return Number(result.changes) > 0;
  }

  listFinishedRuns(since: string, until: string): FinishedRunRow[] {
    return this.db
      .query(
        `SELECT id, task_id, kind, engine, started_at, finished_at,
                CASE WHEN json_valid(request_json) THEN json_extract(request_json, '$.memory_ids') END AS memory_ids FROM runs
         WHERE started_at IS NOT NULL AND finished_at > ? AND finished_at <= ? ORDER BY finished_at, id`
      )
      .all(since, until) as FinishedRunRow[];
  }

  listTaskIdsWithFollowups(since: string): string[] {
    const rows = this.db
      .query("SELECT id FROM tasks WHERE followup_messages_json IS NOT NULL AND updated_at > ? ORDER BY id")
      .all(since) as Array<{ id: string }>;
    return rows.map((row) => row.id);
  }

  listWorkbenchSessionsUpdatedSince(since: string): WorkbenchSessionRecord[] {
    return this.db
      .query("SELECT * FROM workbench_sessions WHERE updated_at > ? ORDER BY id")
      .all(since) as WorkbenchSessionRecord[];
  }

  getCommentTranslation(commentId: string, language: string, bodyHash: string): CommentTranslation | null {
    const row = this.db
      .query(
        "SELECT same_language, text FROM comment_translations WHERE comment_id = ? AND language = ? AND body_hash = ?"
      )
      .get(commentId, language, bodyHash) as { same_language: number; text: string } | null;
    return row ? { comment_id: commentId, same_language: row.same_language === 1, text: row.text } : null;
  }

  saveCommentTranslation(
    translation: CommentTranslation,
    language: string,
    bodyHash: string,
    provider: string
  ): void {
    this.db
      .query(
        `INSERT INTO comment_translations (comment_id, language, body_hash, same_language, text, provider, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(comment_id, language) DO UPDATE SET
           body_hash = excluded.body_hash,
           same_language = excluded.same_language,
           text = excluded.text,
           provider = excluded.provider,
           created_at = excluded.created_at`
      )
      .run(
        translation.comment_id,
        language,
        bodyHash,
        translation.same_language ? 1 : 0,
        translation.text,
        provider,
        new Date().toISOString()
      );
  }

  getCommentSummary(taskId: string, language: string): { sourceHash: string; summary: CommentSummary } | null {
    const row = this.db
      .query("SELECT source_hash, summary_json FROM comment_summaries WHERE task_id = ? AND language = ?")
      .get(taskId, language) as { source_hash: string; summary_json: string } | null;
    if (!row) {
      return null;
    }
    try {
      return { sourceHash: row.source_hash, summary: JSON.parse(row.summary_json) as CommentSummary };
    } catch {
      return null;
    }
  }

  saveCommentSummary(taskId: string, sourceHash: string, summary: CommentSummary): void {
    this.db
      .query(
        `INSERT INTO comment_summaries (task_id, language, source_hash, summary_json, created_at)
         VALUES (?, ?, ?, ?, ?)
         ON CONFLICT(task_id, language) DO UPDATE SET
           source_hash = excluded.source_hash,
           summary_json = excluded.summary_json,
           created_at = excluded.created_at`
      )
      .run(taskId, summary.language, sourceHash, JSON.stringify(summary), new Date().toISOString());
  }

  getMeta(key: string): string | null {
    const row = this.db.query("SELECT value FROM meta WHERE key = ?").get(key) as { value: string } | null;
    return row ? row.value : null;
  }

  listTasks(includeArchived = false): TaskRecord[] {
    if (includeArchived) {
      return this.db.query(`SELECT * FROM tasks ${TASK_ORDER_SQL}`).all() as TaskRecord[];
    }
    return this.db
      .query(`SELECT * FROM tasks WHERE status != 'archived' ${TASK_ORDER_SQL}`)
      .all() as TaskRecord[];
  }

  listStackTasks(stackId: string): TaskRecord[] {
    return this.db
      .query("SELECT * FROM tasks WHERE stack_id = ? AND status != 'archived' ORDER BY stack_order ASC, number ASC")
      .all(stackId) as TaskRecord[];
  }

  listChildTasks(parentTaskId: string): TaskRecord[] {
    return this.db
      .query("SELECT * FROM tasks WHERE parent_task_id = ? AND status != 'archived' ORDER BY stack_order ASC, number ASC")
      .all(parentTaskId) as TaskRecord[];
  }

  listArchivedPRsIntoBranch(repoKey: string | null, branch: string): TaskRecord[] {
    return this.db
      .query("SELECT * FROM tasks WHERE repo_key IS ? AND kind = 'pr' AND status = 'archived' AND base_branch = ?")
      .all(repoKey, branch) as TaskRecord[];
  }

  listTasksForRepo(repoKey: string, includeArchived = false): TaskRecord[] {
    const filter = includeArchived ? "" : "AND status != 'archived'";
    return this.db
      .query(`SELECT * FROM tasks WHERE repo_key = ? ${filter} ${TASK_ORDER_SQL}`)
      .all(repoKey) as TaskRecord[];
  }

  listTasksLinkedToPR(repoKey: string, prNumber: number): TaskRecord[] {
    return this.db
      .query(
        `SELECT * FROM tasks
         WHERE repo_key = ? AND linked_pr_number = ? AND kind != 'pr'
         ORDER BY number ASC`
      )
      .all(repoKey, prNumber) as TaskRecord[];
  }

  countOpenTasksForRepo(repoKey: string): number {
    const row = this.db
      .query("SELECT COUNT(*) AS count FROM tasks WHERE repo_key = ? AND status != 'archived'")
      .get(repoKey) as { count: number };
    return row.count;
  }

  openTaskCountsByRepo(): Record<string, number> {
    const rows = this.db
      .query(
        "SELECT repo_key, COUNT(*) AS count FROM tasks WHERE status != 'archived' AND repo_key IS NOT NULL GROUP BY repo_key"
      )
      .all() as Array<{ repo_key: string; count: number }>;
    return Object.fromEntries(rows.map((row) => [row.repo_key, row.count]));
  }

  repoKeyUsage(repoKey: string): { total: number; unsuffixed: number; sample_url: string | null } {
    return this.db
      .query(
        `SELECT COUNT(*) AS total,
                COALESCE(SUM(CASE WHEN instr(id, '@') = 0 THEN 1 ELSE 0 END), 0) AS unsuffixed,
                MAX(CASE WHEN url LIKE 'http%' THEN url END) AS sample_url
         FROM tasks WHERE repo_key = ?`
      )
      .get(repoKey) as { total: number; unsuffixed: number; sample_url: string | null };
  }

  idFormsByRepo(): Array<{ repo_key: string; unsuffixed: number; suffixed: number }> {
    return this.db
      .query(
        `SELECT repo_key,
                SUM(CASE WHEN instr(id, '@') = 0 THEN 1 ELSE 0 END) AS unsuffixed,
                SUM(CASE WHEN instr(id, '@') > 0 THEN 1 ELSE 0 END) AS suffixed
         FROM tasks WHERE repo_key IS NOT NULL AND status != 'archived' GROUP BY repo_key`
      )
      .all() as Array<{ repo_key: string; unsuffixed: number; suffixed: number }>;
  }

  getTask(id: string): TaskRecord | null {
    return this.db.query("SELECT * FROM tasks WHERE id = ?").get(id) as TaskRecord | null;
  }

  upsertTask(input: {
    id: string;
    repo_key: string;
    base_branch: string;
    kind: TaskKind;
    number: number;
    title: string;
    url: string;
    author: string;
    head_sha?: string | null;
    status: TaskStatus;
    engine?: string | null;
    summary?: string | null;
    head_ref_name?: string | null;
    is_cross_repository?: number | null;
  }): TaskRecord {
    if (typeof input.repo_key !== "string" || !input.repo_key) {
      throw new Error(`upsertTask requires repo_key (task ${input.id})`);
    }
    if (typeof input.base_branch !== "string" || !input.base_branch) {
      throw new Error(`upsertTask requires base_branch (task ${input.id})`);
    }
    const now = new Date().toISOString();
    const existing = this.getTask(input.id);
    if (existing && existing.repo_key && existing.repo_key !== input.repo_key) {
      throw new Error(
        `Task ${input.id} belongs to repository ${existing.repo_key}, not ${input.repo_key}`
      );
    }
    if (!existing) {
      this.db
        .query(
          `INSERT INTO tasks (
            id, repo_key, kind, number, title, url, author, head_sha, status, engine, summary, base_branch, head_ref_name, is_cross_repository, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
        )
        .run(
          input.id,
          input.repo_key,
          input.kind,
          input.number,
          input.title,
          input.url,
          input.author,
          input.head_sha ?? null,
          input.status,
          input.engine ?? null,
          input.summary ?? null,
          input.base_branch,
          input.head_ref_name ?? null,
          input.is_cross_repository ?? null,
          now,
          now
        );
    } else {
      this.db
        .query(
          `UPDATE tasks
           SET kind = ?, title = ?, url = ?, author = ?, head_sha = COALESCE(?, head_sha),
               status = ?, engine = COALESCE(?, engine), summary = COALESCE(?, summary),
               head_ref_name = COALESCE(?, head_ref_name), is_cross_repository = COALESCE(?, is_cross_repository),
               repo_key = COALESCE(repo_key, ?), updated_at = ?, ${ARCHIVED_AT_SQL}
           WHERE id = ?`
        )
        .run(
          input.kind,
          input.title,
          input.url,
          input.author,
          input.head_sha ?? null,
          input.status,
          input.engine ?? null,
          input.summary ?? null,
          input.head_ref_name ?? null,
          input.is_cross_repository ?? null,
          input.repo_key,
          now,
          input.status,
          now,
          input.id
        );
    }
    return this.getTask(input.id)!;
  }

  updateTask(id: string, patch: Partial<Omit<TaskRecord, "id" | "created_at" | "repo_key">>): TaskRecord | null {
    if (Object.hasOwn(patch, "repo_key")) {
      throw new Error("repo_key cannot be changed with updateTask");
    }
    const keys = Object.keys(patch) as (keyof typeof patch)[];
    if (keys.length === 0) {
      return this.getTask(id);
    }
    const now = new Date().toISOString();
    const sets = [...keys.map((k) => `${k} = ?`), "updated_at = ?"];
    const values = [...keys.map((k) => patch[k] ?? null), now];
    if (patch.status && !Object.hasOwn(patch, "archived_at")) {
      sets.push(ARCHIVED_AT_SQL);
      values.push(patch.status, now);
    }
    this.db.query(`UPDATE tasks SET ${sets.join(", ")} WHERE id = ?`).run(...values, id);
    if (patch.status === "archived") {
      this.dismissPendingDraftsForTask(id);
    }
    return this.getTask(id);
  }

  setIssueBody(id: string, body: string): void {
    this.db.query("UPDATE tasks SET issue_body = ? WHERE id = ?").run(body, id);
  }

  markCommentsSeen(id: string, seenAt: string): void {
    const normalized = new Date(seenAt).toISOString();
    this.db
      .query(
        "UPDATE tasks SET comments_seen_at = ? WHERE id = ? AND (comments_seen_at IS NULL OR comments_seen_at < ?)"
      )
      .run(normalized, id, normalized);
  }

  setCommentActivity(
    id: string,
    activity: Pick<
      TaskRecord,
      "latest_comment_at" | "latest_comment_author" | "unread_comment_count" | "comment_activity_json"
    >
  ): boolean {
    const res = this.db
      .query(
        `UPDATE tasks SET latest_comment_at = ?, latest_comment_author = ?, unread_comment_count = ?, comment_activity_json = ?
         WHERE id = ? AND (latest_comment_at IS NOT ? OR latest_comment_author IS NOT ? OR unread_comment_count IS NOT ? OR comment_activity_json IS NOT ?)`
      )
      .run(
        activity.latest_comment_at,
        activity.latest_comment_author,
        activity.unread_comment_count,
        activity.comment_activity_json,
        id,
        activity.latest_comment_at,
        activity.latest_comment_author,
        activity.unread_comment_count,
        activity.comment_activity_json
      );
    return res.changes > 0;
  }

  setGitHubSyncedAt(id: string, syncedAt: string): void {
    this.db.query("UPDATE tasks SET github_synced_at = ? WHERE id = ?").run(syncedAt, id);
  }

  setCommentsScannedAt(id: string, scannedAt: string): void {
    this.db
      .query("UPDATE tasks SET comments_scanned_at = ? WHERE id = ? AND comments_scanned_at IS NOT ?")
      .run(scannedAt, id, scannedAt);
  }

  setCommentsRead(id: string, readAt: string, unreadCount: number): boolean {
    const res = this.db
      .query(
        "UPDATE tasks SET comments_read_at = ?, unread_comment_count = ? WHERE id = ? AND (comments_read_at IS NOT ? OR unread_comment_count IS NOT ?)"
      )
      .run(readAt, unreadCount, id, readAt, unreadCount);
    return res.changes > 0;
  }

  setUnreadCommentCount(id: string, unreadCount: number): boolean {
    const res = this.db
      .query("UPDATE tasks SET unread_comment_count = ? WHERE id = ? AND unread_comment_count IS NOT ?")
      .run(unreadCount, id, unreadCount);
    return res.changes > 0;
  }

  setIssueBrief(id: string, briefJson: string): void {
    this.db.query("UPDATE tasks SET issue_brief_json = ? WHERE id = ?").run(briefJson, id);
  }

  setMergedFixChecked(id: string, key: string): void {
    this.db.query("UPDATE tasks SET merged_fix_checked = ? WHERE id = ?").run(key, id);
  }

  setRelatedPRs(id: string, prs: RelatedPRRecord[]): boolean {
    const existing = this.getTask(id);
    if (!existing) {
      return false;
    }
    const serialized = JSON.stringify(prs);
    if (existing.related_prs_json === serialized) {
      return false;
    }
    this.db
      .query("UPDATE tasks SET related_prs_json = ?, updated_at = ? WHERE id = ?")
      .run(serialized, new Date().toISOString(), id);
    return true;
  }

  updateTaskCI(id: string, ciStatus: CIStatus, ciChecksJson: string): void {
    this.db
      .query("UPDATE tasks SET ci_status = ?, ci_checks_json = ? WHERE id = ?")
      .run(ciStatus, ciChecksJson, id);
  }

  updateTaskMergeState(
    id: string,
    input: {
      mergeable: MergeableStatus | null;
      merge_state_status: string | null;
      local_merge_clean: number | null;
      conflict_files_json: string | null;
    }
  ): void {
    this.db
      .query(
        `UPDATE tasks
         SET mergeable = ?, merge_state_status = ?, local_merge_clean = ?, conflict_files_json = ?
         WHERE id = ?`
      )
      .run(
        input.mergeable,
        input.merge_state_status,
        input.local_merge_clean,
        input.conflict_files_json,
        id
      );
  }

  listArmedAutoMergeTasks(): TaskRecord[] {
    return this.db
      .query(
        "SELECT * FROM tasks WHERE status != 'archived' AND auto_merge_method IS NOT NULL ORDER BY updated_at DESC"
      )
      .all() as TaskRecord[];
  }

  setTaskAutoMerge(
    id: string,
    method: "squash" | "merge" | "rebase" | null,
    sha: string | null,
    ciWait?: MergeCIWait
  ): TaskRecord | null {
    const now = new Date().toISOString();
    this.db
      .query(
        "UPDATE tasks SET auto_merge_method = ?1, auto_merge_sha = ?2, auto_merge_ci_wait = CASE WHEN ?1 IS NULL THEN NULL ELSE COALESCE(?3, auto_merge_ci_wait) END, updated_at = ?4 WHERE id = ?5"
      )
      .run(method, sha, ciWait ?? null, now, id);
    return this.getTask(id);
  }

  listActiveCIFixLoopTasks(): TaskRecord[] {
    return this.db
      .query(
        "SELECT * FROM tasks WHERE status != 'archived' AND ci_fix_loop_active = 1 ORDER BY updated_at DESC"
      )
      .all() as TaskRecord[];
  }

  setTaskCIFixLoop(
    id: string,
    input: {
      active: boolean;
      attempt?: number;
      maxAttempts?: number;
      watchedSha?: string | null;
      pushedAt?: string | null;
    }
  ): TaskRecord | null {
    const existing = this.getTask(id);
    if (!existing) {
      return null;
    }
    const now = new Date().toISOString();
    const activeInt = input.active ? 1 : 0;
    const attempt = input.attempt !== undefined ? input.attempt : existing.ci_fix_attempt;
    const maxAttempts =
      input.maxAttempts !== undefined ? input.maxAttempts : existing.ci_fix_max_attempts || 5;
    const watchedSha = input.watchedSha !== undefined ? input.watchedSha : existing.ci_fix_watched_sha;
    const pushedAt = input.pushedAt !== undefined ? input.pushedAt : existing.ci_fix_pushed_at;
    this.db
      .query(
        `UPDATE tasks
         SET ci_fix_loop_active = ?, ci_fix_attempt = ?, ci_fix_max_attempts = ?, ci_fix_watched_sha = ?, ci_fix_pushed_at = ?, updated_at = ?
         WHERE id = ?`
      )
      .run(activeInt, attempt, maxAttempts, watchedSha, pushedAt, now, id);
    return this.getTask(id);
  }

  createRun(input: {
    task_id: string;
    kind: RunKind;
    requested_by: RunRequester;
    engine?: string | null;
    request?: unknown;
  }): RunRecord {
    const row = this.db
      .query(
        `INSERT INTO runs (task_id, kind, status, requested_by, engine, request_json, created_at)
         VALUES (?, ?, 'pending', ?, ?, ?, ?) RETURNING *`
      )
      .get(
        input.task_id,
        input.kind,
        input.requested_by,
        input.engine ?? null,
        input.request === undefined ? null : JSON.stringify(input.request),
        new Date().toISOString()
      ) as RunRecord;
    return row;
  }

  getRun(id: number): RunRecord | null {
    return this.db.query("SELECT * FROM runs WHERE id = ?").get(id) as RunRecord | null;
  }

  updateRun(id: number, patch: Partial<Omit<RunRecord, "id" | "task_id" | "created_at">>): RunRecord | null {
    const keys = Object.keys(patch) as (keyof typeof patch)[];
    if (keys.length > 0) {
      const sets = keys.map((k) => `${k} = ?`);
      const values = [...keys.map((k) => patch[k] ?? null), id];
      this.db.query(`UPDATE runs SET ${sets.join(", ")} WHERE id = ?`).run(...values);
    }
    return this.getRun(id);
  }

  nextPendingRun(taskId: string, requestedBy: RunRequester | null = null): RunRecord | null {
    return this.db
      .query(
        "SELECT * FROM runs WHERE task_id = ?1 AND status = 'pending' AND (?2 IS NULL OR requested_by = ?2) ORDER BY id ASC LIMIT 1"
      )
      .get(taskId, requestedBy) as RunRecord | null;
  }

  findPendingRun(taskId: string, kind: RunKind): RunRecord | null {
    return this.db
      .query("SELECT * FROM runs WHERE task_id = ? AND status = 'pending' AND kind = ? ORDER BY id ASC LIMIT 1")
      .get(taskId, kind) as RunRecord | null;
  }

  getRunningRun(taskId: string): RunRecord | null {
    return this.db
      .query("SELECT * FROM runs WHERE task_id = ? AND status = 'running' ORDER BY id DESC LIMIT 1")
      .get(taskId) as RunRecord | null;
  }

  listOpenRuns(): OpenRunSummary[] {
    return this.db
      .query("SELECT task_id, kind, status FROM runs WHERE status IN ('pending', 'running') ORDER BY id")
      .all() as OpenRunSummary[];
  }

  listRunsStartedAfter(startedAt: string): RunRecord[] {
    return this.db
      .query(
        `SELECT * FROM runs WHERE started_at > ? AND NOT EXISTS (
           SELECT 1 FROM runs AS original
           WHERE original.id < runs.id AND original.kind = runs.kind
             AND original.started_at = runs.started_at AND original.finished_at = runs.finished_at
         ) ORDER BY started_at ASC, id ASC`
      )
      .all(startedAt) as RunRecord[];
  }

  listRuns(taskId: string, filter: { kind?: RunKind; status?: RunStatus } = {}): RunRecord[] {
    const clauses = ["task_id = ?"];
    const values: string[] = [taskId];
    if (filter.kind) {
      clauses.push("kind = ?");
      values.push(filter.kind);
    }
    if (filter.status) {
      clauses.push("status = ?");
      values.push(filter.status);
    }
    return this.db
      .query(`SELECT * FROM runs WHERE ${clauses.join(" AND ")} ORDER BY id DESC`)
      .all(...values) as RunRecord[];
  }

  listRunTaskIdsStartedAt(startedAt: string, kind: RunKind, excludeTaskId: string): string[] {
    const rows = this.db
      .query("SELECT DISTINCT task_id FROM runs WHERE started_at = ? AND kind = ? AND task_id != ?")
      .all(startedAt, kind, excludeTaskId) as Array<{ task_id: string }>;
    return rows.map((row) => row.task_id);
  }

  closeOpenRuns(taskId: string, runningStatus: "failed" | "cancelled" = "cancelled"): void {
    const now = new Date().toISOString();
    this.db
      .query("UPDATE runs SET status = ?, finished_at = ? WHERE task_id = ? AND status = 'running'")
      .run(runningStatus, now, taskId);
    this.db
      .query("UPDATE runs SET status = 'cancelled', finished_at = ? WHERE task_id = ? AND status = 'pending'")
      .run(now, taskId);
  }

  copyFinishedRuns(fromTaskId: string, toTaskId: string): void {
    this.db
      .query(
        `INSERT INTO runs (
           task_id, kind, status, requested_by, engine, request_json, head_sha, patch_id, verdict,
           result_json, created_at, started_at, finished_at
         )
         SELECT ?, kind, status, requested_by, engine, request_json, head_sha, patch_id, verdict,
                result_json, created_at, started_at, finished_at
         FROM runs WHERE task_id = ? AND status = 'done' ORDER BY id ASC`
      )
      .run(toTaskId, fromTaskId);
  }

  countRunningTasks(): number {
    const row = this.db
      .query("SELECT COUNT(*) as count FROM tasks WHERE status IN ('running', 'awaiting_input')")
      .get() as { count: number };
    return row.count;
  }

  listDrafts(status?: DraftStatus): DraftRecord[] {
    if (status) {
      return this.db
        .query("SELECT * FROM drafts WHERE status = ? ORDER BY id DESC")
        .all(status) as DraftRecord[];
    }
    return this.db.query("SELECT * FROM drafts ORDER BY id DESC").all() as DraftRecord[];
  }

  getDraft(id: number): DraftRecord | null {
    return this.db.query("SELECT * FROM drafts WHERE id = ?").get(id) as DraftRecord | null;
  }

  createDraft(input: {
    task_id: string;
    target_type: "pr" | "issue";
    target_number: number;
    kind: DraftKind;
    body: string;
  }): DraftRecord {
    const now = new Date().toISOString();
    this.db
      .query("UPDATE drafts SET status = 'dismissed', resolved_at = ? WHERE task_id = ? AND status = 'pending'")
      .run(now, input.task_id);
    const archived = this.getTask(input.task_id)?.status === "archived";
    const res = this.db
      .query(
        `INSERT INTO drafts (task_id, target_type, target_number, kind, body, status, created_at, resolved_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
      )
      .run(
        input.task_id,
        input.target_type,
        input.target_number,
        input.kind,
        input.body,
        archived ? "dismissed" : "pending",
        now,
        archived ? now : null
      );
    return this.getDraft(Number(res.lastInsertRowid))!;
  }

  resolveDraft(id: number, status: "approved" | "dismissed", editedBody?: string): DraftRecord | null {
    const now = new Date().toISOString();
    if (typeof editedBody === "string" && editedBody.trim()) {
      this.db
        .query("UPDATE drafts SET status = ?, body = ?, resolved_at = ? WHERE id = ?")
        .run(status, editedBody.trim(), now, id);
    } else {
      this.db
        .query("UPDATE drafts SET status = ?, resolved_at = ? WHERE id = ?")
        .run(status, now, id);
    }
    return this.getDraft(id);
  }

  dismissPendingDraftsForTask(taskId: string): void {
    const now = new Date().toISOString();
    this.db
      .query("UPDATE drafts SET status = 'dismissed', resolved_at = ? WHERE task_id = ? AND status = 'pending'")
      .run(now, taskId);
  }

  updateDraftBody(id: number, body: string): DraftRecord | null {
    this.db.query("UPDATE drafts SET body = ? WHERE id = ?").run(body, id);
    return this.getDraft(id);
  }

  syncSimulators(devices: Array<{ udid: string; name: string; family: SimulatorFamily }>): void {
    const keepUdids = new Set(devices.map((d) => d.udid));
    const existing = this.listSimulators();
    for (const row of existing) {
      if (!keepUdids.has(row.udid) && !row.task_id) {
        this.db.query("DELETE FROM simulator_leases WHERE udid = ?").run(row.udid);
      }
    }
    for (const d of devices) {
      this.db
        .query(
          `INSERT INTO simulator_leases (udid, name, family, task_id, leased_at)
           VALUES (?, ?, ?, NULL, NULL)
           ON CONFLICT(udid) DO UPDATE SET name = excluded.name, family = excluded.family`
        )
        .run(d.udid, d.name, d.family);
    }
  }

  listSimulators(): SimulatorLease[] {
    return this.db.query("SELECT * FROM simulator_leases ORDER BY name ASC").all() as SimulatorLease[];
  }

  countLeasedSimulators(): number {
    const row = this.db
      .query("SELECT COUNT(*) as count FROM simulator_leases WHERE task_id IS NOT NULL")
      .get() as { count: number };
    return row.count;
  }

  private preferredSimulatorUdidsForTask(taskId: string): string[] {
    const preferred: string[] = [];
    const seen = new Set<string>();
    const add = (udid: unknown) => {
      if (typeof udid !== "string") {
        return;
      }
      const trimmed = udid.trim();
      if (trimmed && trimmed !== "NONE" && !seen.has(trimmed)) {
        seen.add(trimmed);
        preferred.push(trimmed);
      }
    };

    const taskRow = this.db
      .query("SELECT simulator_udid FROM tasks WHERE id = ?")
      .get(taskId) as { simulator_udid: string | null } | null;
    add(taskRow?.simulator_udid);

    const lastLease = this.db
      .query("SELECT udid FROM simulator_leases WHERE last_task_id = ? ORDER BY released_at DESC LIMIT 1")
      .get(taskId) as { udid: string } | null;
    add(lastLease?.udid);

    const recentRuns = this.db
      .query("SELECT result_json FROM runs WHERE task_id = ? AND result_json IS NOT NULL ORDER BY id DESC LIMIT 10")
      .all(taskId) as Array<{ result_json: string | null }>;
    for (const row of recentRuns) {
      if (!row.result_json) {
        continue;
      }
      try {
        const parsed = JSON.parse(row.result_json) as { simulator_udid?: unknown };
        add(parsed.simulator_udid);
      } catch {}
    }

    return preferred;
  }

  acquireSimulator(taskId: string, family: SimulatorFamily, maxInUse = Infinity): SimulatorLease | null {
    const existing = this.db
      .query("SELECT * FROM simulator_leases WHERE task_id = ?")
      .get(taskId) as SimulatorLease | null;
    if (existing) {
      return existing;
    }
    if (this.countLeasedSimulators() >= maxInUse) {
      return null;
    }
    let chosen: SimulatorLease | null = null;
    for (const preferredUdid of this.preferredSimulatorUdidsForTask(taskId)) {
      const candidate = this.db
        .query("SELECT * FROM simulator_leases WHERE udid = ? AND task_id IS NULL AND family = ? LIMIT 1")
        .get(preferredUdid, family) as SimulatorLease | null;
      if (candidate) {
        chosen = candidate;
        break;
      }
    }
    if (!chosen) {
      chosen = this.db
        .query("SELECT * FROM simulator_leases WHERE task_id IS NULL AND family = ? ORDER BY name ASC LIMIT 1")
        .get(family) as SimulatorLease | null;
    }
    if (!chosen) {
      return null;
    }
    const now = new Date().toISOString();
    this.db
      .query("UPDATE simulator_leases SET task_id = ?, last_task_id = ?, leased_at = ? WHERE udid = ? AND task_id IS NULL")
      .run(taskId, taskId, now, chosen.udid);
    return this.db
      .query("SELECT * FROM simulator_leases WHERE udid = ?")
      .get(chosen.udid) as SimulatorLease | null;
  }

  releaseSimulator(taskId: string): void {
    this.db
      .query("UPDATE simulator_leases SET task_id = NULL, leased_at = NULL, released_at = ? WHERE task_id = ?")
      .run(new Date().toISOString(), taskId);
  }

  listPreviews(): WebPreviewRecord[] {
    return this.db.query("SELECT * FROM web_previews ORDER BY port ASC").all() as WebPreviewRecord[];
  }

  getPreview(taskId: string): WebPreviewRecord | null {
    return (this.db.query("SELECT * FROM web_previews WHERE task_id = ?").get(taskId) as WebPreviewRecord | null) ?? null;
  }

  insertPreview(taskId: string, port: number): WebPreviewRecord | null {
    const result = this.db
      .query("INSERT OR IGNORE INTO web_previews (task_id, port, status, updated_at) VALUES (?, ?, 'stopped', ?)")
      .run(taskId, port, new Date().toISOString());
    return result.changes > 0 ? this.getPreview(taskId) : null;
  }

  updatePreview(
    taskId: string,
    patch: { status: WebPreviewStatus; pid?: number | null; command?: string | null; error?: string | null; started_at?: string | null }
  ): WebPreviewRecord | null {
    const fields: string[] = ["status = ?", "updated_at = ?"];
    const values: Array<string | number | null> = [patch.status, new Date().toISOString()];
    for (const key of ["pid", "command", "error", "started_at"] as const) {
      if (patch[key] !== undefined) {
        fields.push(`${key} = ?`);
        values.push(patch[key] ?? null);
      }
    }
    this.db.query(`UPDATE web_previews SET ${fields.join(", ")} WHERE task_id = ?`).run(...values, taskId);
    return this.getPreview(taskId);
  }

  deletePreview(taskId: string): void {
    this.db.query("DELETE FROM web_previews WHERE task_id = ?").run(taskId);
  }
}
