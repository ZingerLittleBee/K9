import { existsSync } from "node:fs";
import { loadConfig } from "./config";
import type { K9Database } from "./db";
import { readDecisionLog } from "./decision-log";
import {
  agentProviderName,
  callAgentModel,
  describeReportLanguage,
  resolveAgentProvider,
  type AgentContentBlock,
  type AgentMessage,
  type AgentToolSpec,
} from "./dispatcher";
import {
  approveTaskForExecution,
  archiveTaskAction,
  enqueueIssue,
  enqueuePR,
  followupTaskAction,
  holdTaskAction,
  implementIssueAction,
  killTaskSession,
  rerunTaskAction,
  runIndependentVerifyAction,
  runInterrogateAction,
  scanCommentSlopAction,
  unholdTaskAction,
} from "./engine";
import { LOG_PATH } from "./paths";
import { getRunDir } from "./prompts";
import type {
  K9Config,
  TaskRecord,
  TaskStatus,
  WorkbenchActivity,
  WorkbenchMessage,
  WorkbenchMode,
  WorkbenchNoticeCode,
  WorkbenchRole,
  WorkbenchSessionRecord,
  WorkbenchState,
} from "./types";

export interface WorkbenchHost {
  db: K9Database;
  log: (message: string) => void;
  isPaused: () => boolean;
  setPaused: (paused: boolean) => void;
  syncNow: () => void;
  changed: (refreshRex: boolean) => void;
}

export interface WorkbenchConversation {
  id: string;
  mode: WorkbenchMode;
  messages: WorkbenchMessage[];
  history: AgentMessage[];
}

export interface WorkbenchTurnInput {
  text: string;
  taskIds: string[];
  mode: WorkbenchMode;
}

export interface WorkbenchSessionView {
  id: string;
  title: string;
  status: WorkbenchSessionRecord["status"];
  messages: WorkbenchMessage[];
}

interface ToolContext {
  host: WorkbenchHost;
  config: K9Config;
  readOnly: boolean;
}

interface ToolHandler {
  spec: AgentToolSpec;
  mutates: boolean;
  run: (input: Record<string, unknown>, ctx: ToolContext) => Promise<unknown>;
}

const MESSAGE_LIMIT = 300;
const TITLE_LIMIT = 60;
const PREVIEW_LIMIT = 120;
const HISTORY_LIMIT = 48;
const MAX_STEPS = 12;
const TOOL_OUTPUT_LIMIT = 16000;
const TOOL_DETAIL_LIMIT = 2400;
const RENAME_LIMIT = 80;
const ATTACH_LIMIT = 8;
const CONTINUE_PROMPT = "Continue, and answer my last message using the tool results above.";

const ALL_STATUSES: TaskStatus[] = [
  "queued",
  "triaging",
  "tracking",
  "running",
  "awaiting_input",
  "needs_decision",
  "ready_to_merge",
  "took_over_and_fixed",
  "needs_device",
  "reproduced",
  "fix_ready_for_pr",
  "pr_created",
  "needs_info",
  "needs_review",
  "close_recommended",
  "security_blocked",
  "stalled",
  "failed",
  "on_hold",
  "archived",
];
const ACTIVE_STATUSES = new Set<TaskStatus>(["queued", "triaging", "running", "awaiting_input"]);
const WAITING_STATUSES = new Set<TaskStatus>([
  "needs_decision",
  "needs_review",
  "needs_info",
  "needs_device",
  "fix_ready_for_pr",
  "reproduced",
  "close_recommended",
]);
const READY_STATUSES = new Set<TaskStatus>(["ready_to_merge", "took_over_and_fixed"]);
const BROKEN_STATUSES = new Set<TaskStatus>(["failed", "stalled", "security_blocked"]);

let messageCounter = 0;
const activities = new Map<string, WorkbenchActivity>();

function parseArray<T>(raw: string | null | undefined): T[] {
  try {
    const parsed = JSON.parse(raw || "[]");
    return Array.isArray(parsed) ? (parsed as T[]) : [];
  } catch {
    return [];
  }
}

function trimHistory(history: AgentMessage[]): AgentMessage[] {
  if (history.length <= HISTORY_LIMIT) {
    return history;
  }
  for (let start = history.length - HISTORY_LIMIT; start < history.length; start += 1) {
    const entry = history[start];
    if (entry.role === "user" && typeof entry.content === "string") {
      return history.slice(start);
    }
  }
  return history;
}

function firstLine(text: string, max: number): string {
  const line =
    text
      .split("\n")
      .map((part) => part.replace(/[*`#>]/g, "").replace(/^\s*[-+]\s+/, "").trim())
      .find(Boolean) ?? "";
  return line.length > max ? `${line.slice(0, max)}…` : line;
}

function conversationPreview(messages: WorkbenchMessage[]): string | null {
  const last =
    [...messages].reverse().find((message) => message.role === "assistant") ??
    [...messages].reverse().find((message) => message.role === "user");
  return last ? firstLine(last.text, PREVIEW_LIMIT) || null : null;
}

function saveConversation(db: K9Database, conversation: WorkbenchConversation): void {
  conversation.messages = conversation.messages.slice(-MESSAGE_LIMIT);
  conversation.history = trimHistory(conversation.history);
  db.saveWorkbenchSession(conversation.id, {
    messages_json: JSON.stringify(conversation.messages),
    history_json: JSON.stringify(conversation.history),
    preview: conversationPreview(conversation.messages),
    message_count: conversation.messages.length,
  });
}

function requireSession(db: K9Database, sessionId: string): WorkbenchSessionRecord {
  const session = db.getWorkbenchSession(sessionId);
  if (!session) {
    throw new Error(`Conversation ${sessionId} not found`);
  }
  return session;
}

export function workbenchSnapshot(config: K9Config, db: K9Database, busy: Set<string>): WorkbenchState {
  const name = agentProviderName(config);
  return {
    provider: name ? `${name} · ${config.dispatcher.providers[name].model}` : null,
    sessions: db.listWorkbenchSessions().map((row) => ({
      ...row,
      busy: busy.has(row.id),
      activity: busy.has(row.id) ? (activities.get(row.id) ?? null) : null,
    })),
  };
}

export function getWorkbenchSession(db: K9Database, sessionId: string): WorkbenchSessionView {
  const session = requireSession(db, sessionId);
  return {
    id: session.id,
    title: session.title,
    status: session.status,
    messages: parseArray<WorkbenchMessage>(session.messages_json),
  };
}

export function setWorkbenchSessionArchived(db: K9Database, sessionId: string, archived: boolean): void {
  requireSession(db, sessionId);
  db.setWorkbenchSessionStatus(sessionId, archived ? "archived" : "active");
}

export function renameWorkbenchSession(db: K9Database, sessionId: string, title: string): void {
  requireSession(db, sessionId);
  const next = title.replace(/\s+/g, " ").trim();
  if (!next) {
    throw new Error("A conversation needs a title");
  }
  db.renameWorkbenchSession(sessionId, next.length > RENAME_LIMIT ? next.slice(0, RENAME_LIMIT) : next);
}

function makeMessage(role: WorkbenchRole, text: string, extra: Partial<WorkbenchMessage> = {}): WorkbenchMessage {
  messageCounter += 1;
  return {
    id: `${Date.now().toString(36)}-${messageCounter}`,
    role,
    text,
    created_at: new Date().toISOString(),
    ...extra,
  };
}

function notice(code: WorkbenchNoticeCode, text = ""): WorkbenchMessage {
  return makeMessage("error", text, { code });
}

function clip(value: string | null | undefined, max: number): string | undefined {
  if (!value) return undefined;
  const trimmed = value.trim();
  if (!trimmed) return undefined;
  return trimmed.length > max ? `${trimmed.slice(0, max)}…` : trimmed;
}

function parseJson<T>(raw: string | null | undefined): T | null {
  if (!raw) return null;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return null;
  }
}

function prune(record: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(record)) {
    if (value === undefined || value === null || value === "") continue;
    if (Array.isArray(value) && value.length === 0) continue;
    out[key] = value;
  }
  return out;
}

function errorText(err: unknown): string {
  return err instanceof Error ? err.message : String(err);
}

function kindGroup(task: TaskRecord): "pr" | "issue" | "local" {
  if (task.kind === "pr") return "pr";
  if (task.kind === "local") return "local";
  return "issue";
}

function compactTask(task: TaskRecord): Record<string, unknown> {
  const slop = parseJson<{ mustKillCount?: number }>(task.comment_slop_json);
  const active = ACTIVE_STATUSES.has(task.status);
  return prune({
    id: task.id,
    kind: task.kind,
    number: task.number || undefined,
    title: task.title,
    status: task.status,
    author: task.author,
    progress: active ? `${task.progress_percent}%` : undefined,
    step: active ? clip(task.progress_step, 160) : undefined,
    hold_reason: task.status === "on_hold" ? clip(task.hold_reason, 200) : undefined,
    verifier: task.verifier_verdict,
    ci: task.ci_status && task.ci_status !== "none" ? task.ci_status : undefined,
    comment_findings: slop?.mustKillCount || undefined,
    unresolved_threads: task.unresolved_threads_count || undefined,
    last_error: clip(task.last_error, 200),
    summary: clip(task.summary, 240),
    updated_at: task.updated_at,
  });
}

function briefTask(task: TaskRecord): Record<string, unknown> {
  return prune({
    id: task.id,
    title: task.title,
    status: task.status,
    summary: clip(task.summary, 160),
    last_error: BROKEN_STATUSES.has(task.status) ? clip(task.last_error, 200) : undefined,
  });
}

function requireTask(db: K9Database, input: Record<string, unknown>): TaskRecord {
  const taskId = typeof input.task_id === "string" ? input.task_id.trim() : "";
  if (!taskId) {
    throw new Error("task_id is required");
  }
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found. Task ids look like pr-1185, issue-989 or local-<branch>`);
  }
  return task;
}

function requireNumber(input: Record<string, unknown>): number {
  const value = Number(input.number);
  if (!Number.isInteger(value) || value <= 0) {
    throw new Error("number must be a positive GitHub item number");
  }
  return value;
}

function optionalString(input: Record<string, unknown>, key: string): string | undefined {
  const value = input[key];
  return typeof value === "string" && value.trim() ? value.trim() : undefined;
}

async function tailLog(lines: number): Promise<string[]> {
  if (!existsSync(LOG_PATH)) return [];
  const file = Bun.file(LOG_PATH);
  const text = await file.slice(Math.max(0, file.size - 262144)).text();
  return text
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean)
    .slice(-lines);
}

async function overview({ host, config }: ToolContext): Promise<unknown> {
  const tasks = host.db.listTasks(false);
  const openRuns = host.db.listOpenRuns();
  const counts: Record<string, Record<string, number>> = {};
  for (const task of tasks) {
    const group = (counts[kindGroup(task)] ??= {});
    group[task.status] = (group[task.status] ?? 0) + 1;
  }
  const recentErrors = (await tailLog(400))
    .filter((line) => /error|fail/i.test(line) && !line.includes("Workbench agent"))
    .slice(-8);
  return prune({
    repo: config.repo,
    polling: host.isPaused() ? "paused" : "running",
    poll_interval_seconds: config.poll_interval_seconds,
    max_concurrency: config.max_concurrency,
    last_tick_at: host.db.getMeta("last_tick_at"),
    api_provider: config.dispatcher.active_provider,
    coding_engine: config.executor.active_engine,
    task_counts: counts,
    in_progress: tasks
      .filter((task) => ACTIVE_STATUSES.has(task.status))
      .map((task) => ({
        ...compactTask(task),
        open_runs: openRuns.filter((run) => run.task_id === task.id).map((run) => `${run.kind}:${run.status}`),
      })),
    waiting_on_maintainer: tasks.filter((task) => WAITING_STATUSES.has(task.status)).map(briefTask),
    ready_to_merge: tasks.filter((task) => READY_STATUSES.has(task.status)).map(briefTask),
    failed_or_stalled: tasks.filter((task) => BROKEN_STATUSES.has(task.status)).map(briefTask),
    on_hold_count: tasks.filter((task) => task.status === "on_hold").length,
    pending_drafts: host.db
      .listDrafts("pending")
      .map((draft) => ({ id: draft.id, task_id: draft.task_id, kind: draft.kind })),
    simulators: host.db.listSimulators().map((sim) => prune({ name: sim.name, busy_with: sim.task_id })),
    recent_errors: recentErrors,
  });
}

function listTasks({ host }: ToolContext, input: Record<string, unknown>): unknown {
  const kind = optionalString(input, "kind");
  const statuses = Array.isArray(input.status) ? input.status.map(String) : [];
  const query = optionalString(input, "query")?.toLowerCase();
  const includeArchived = input.include_archived === true || statuses.includes("archived");
  const limit = Math.min(100, Math.max(1, Number(input.limit) || 40));
  const matches = host.db.listTasks(includeArchived).filter((task) => {
    if (kind && kindGroup(task) !== kind) return false;
    if (statuses.length > 0 && !statuses.includes(task.status)) return false;
    if (query) {
      const haystack = `${task.id} #${task.number} ${task.title} ${task.author} ${task.summary ?? ""}`.toLowerCase();
      if (!haystack.includes(query)) return false;
    }
    return true;
  });
  return { total: matches.length, tasks: matches.slice(0, limit).map(compactTask) };
}

function taskDetail({ host }: ToolContext, input: Record<string, unknown>): unknown {
  const task = requireTask(host.db, input);
  const slop = parseJson<{
    passed?: boolean;
    mustKillCount?: number;
    findings?: Array<{ file: string; line: number; rule: string; snippet: string }>;
  }>(task.comment_slop_json);
  const interrogate = parseJson<{
    summary?: string;
    findings?: Array<{ severity?: string; title: string; file?: string; line?: number; recommendation?: string }>;
  }>(task.interrogate_report_json);
  const followups = parseJson<Array<{ role: string; content: string; status?: string }>>(task.followup_messages_json);
  const checks = parseJson<Array<{ name: string; status: string; conclusion: string | null }>>(task.ci_checks_json);
  return prune({
    ...compactTask(task),
    url: task.url,
    engine: task.engine,
    branch: task.branch_name,
    base_branch: task.base_branch,
    worktree: task.worktree_path,
    progress: `${task.progress_percent}%`,
    step: clip(task.progress_step, 240),
    live_activity: ACTIVE_STATUSES.has(task.status) ? clip(task.live_activity, 240) : undefined,
    summary: clip(task.summary, 2000),
    retries: task.retry_count ? `${task.retry_count}/${task.max_retries}` : undefined,
    hold: task.status === "on_hold" ? prune({ by: task.hold_by, reason: task.hold_reason }) : undefined,
    linked_pr: task.linked_pr_number ? `#${task.linked_pr_number}` : undefined,
    existing_fix: task.existing_fix_ref,
    review: prune({
      decision: task.review_decision,
      unresolved_threads: task.unresolved_threads_count || undefined,
      mergeable: task.mergeable,
      blocker: task.blocker_tier,
    }),
    ci_checks: checks?.slice(0, 15).map((check) => `${check.name}: ${check.conclusion || check.status}`),
    auto_merge: task.auto_merge_method ? `armed (${task.auto_merge_method})` : undefined,
    ci_fix_loop: task.ci_fix_loop_active ? `round ${task.ci_fix_attempt}/${task.ci_fix_max_attempts}` : undefined,
    decision_brief: parseJson<Record<string, unknown>>(task.decision_brief_json) ?? undefined,
    issue_brief: parseJson<Record<string, unknown>>(task.issue_brief_json) ?? undefined,
    issue_body: task.issue_brief_json ? undefined : clip(task.issue_body, 3000),
    verifier: task.verifier_verdict
      ? prune({
          verdict: task.verifier_verdict,
          engine: task.verifier_engine,
          summary: clip(task.verifier_summary, 1500),
        })
      : undefined,
    comment_scan: slop
      ? prune({
          passed: slop.passed,
          must_fix: slop.mustKillCount,
          findings: (slop.findings ?? [])
            .slice(0, 10)
            .map((finding) => `${finding.file}:${finding.line} [${finding.rule}] ${clip(finding.snippet, 100) ?? ""}`),
        })
      : undefined,
    adversarial_review: interrogate
      ? prune({
          summary: clip(interrogate.summary, 600),
          findings: (interrogate.findings ?? []).slice(0, 8).map((finding) =>
            prune({
              severity: finding.severity,
              title: finding.title,
              where: finding.file ? `${finding.file}${finding.line ? `:${finding.line}` : ""}` : undefined,
              recommendation: clip(finding.recommendation, 240),
            })
          ),
        })
      : undefined,
    recent_runs: host.db
      .listRuns(task.id)
      .slice(0, 8)
      .map((run) =>
        prune({
          id: run.id,
          kind: run.kind,
          status: run.status,
          by: run.requested_by,
          engine: run.engine,
          verdict: run.verdict,
          created_at: run.created_at,
          finished_at: run.finished_at,
        })
      ),
    followups: followups
      ?.slice(-4)
      .map((message) => prune({ role: message.role, status: message.status, text: clip(message.content, 300) })),
    decision_log: readDecisionLog(getRunDir(task.id))
      .slice(-8)
      .map((entry) => `[${entry.phase}] ${entry.decision}: ${clip(entry.result || entry.why, 200) ?? ""}`),
    pending_drafts: host.db
      .listDrafts("pending")
      .filter((draft) => draft.task_id === task.id)
      .map((draft) => ({ id: draft.id, kind: draft.kind, body: clip(draft.body, 400) })),
  });
}

async function readLogs(input: Record<string, unknown>): Promise<unknown> {
  const lines = Math.min(300, Math.max(1, Number(input.lines) || 80));
  const contains = optionalString(input, "contains")?.toLowerCase();
  const tail = await tailLog(contains ? 2000 : lines);
  const filtered = contains ? tail.filter((line) => line.toLowerCase().includes(contains)) : tail;
  return { lines: filtered.slice(-lines) };
}

const TASK_ID_PROPERTY = {
  type: "string",
  description: "Task id, e.g. pr-1185, issue-989 or local-<branch>",
};

function taskSchema(extra: Record<string, unknown> = {}, required: string[] = []): Record<string, unknown> {
  return {
    type: "object",
    properties: { task_id: TASK_ID_PROPERTY, ...extra },
    required: ["task_id", ...required],
    additionalProperties: false,
  };
}

const NUMBER_SCHEMA = {
  type: "object",
  properties: { number: { type: "integer", minimum: 1, description: "GitHub PR or issue number" } },
  required: ["number"],
  additionalProperties: false,
};

const EMPTY_SCHEMA = { type: "object", properties: {}, additionalProperties: false };

const TOOLS: ToolHandler[] = [
  {
    spec: {
      name: "get_overview",
      description:
        "System overview: polling state, providers, task counts per queue and status, tasks in progress with their current step and open runs, items waiting on the maintainer, PRs ready to merge, failed or stalled tasks, pending drafts, simulators and recent errors. Start here for broad questions.",
      input_schema: EMPTY_SCHEMA,
    },
    mutates: false,
    run: (_input, ctx) => overview(ctx),
  },
  {
    spec: {
      name: "list_tasks",
      description: "List tasks with optional filters. Archived tasks are left out unless include_archived is true.",
      input_schema: {
        type: "object",
        properties: {
          kind: { type: "string", enum: ["pr", "issue", "local"] },
          status: { type: "array", items: { type: "string", enum: ALL_STATUSES }, description: "Only these statuses" },
          query: { type: "string", description: "Case-insensitive match on id, number, title, author or summary" },
          include_archived: { type: "boolean" },
          limit: { type: "integer", minimum: 1, maximum: 100 },
        },
        additionalProperties: false,
      },
    },
    mutates: false,
    run: async (input, ctx) => listTasks(ctx, input),
  },
  {
    spec: {
      name: "get_task",
      description:
        "Everything K9 knows about one task: status and step, summary, decision brief, issue brief, verifier verdict, comment scan, adversarial review, CI checks, review state, recent runs, follow-ups, decision log and pending drafts.",
      input_schema: taskSchema(),
    },
    mutates: false,
    run: async (input, ctx) => taskDetail(ctx, input),
  },
  {
    spec: {
      name: "read_logs",
      description: "Tail of the K9 server log, optionally filtered by a case-insensitive substring.",
      input_schema: {
        type: "object",
        properties: {
          lines: { type: "integer", minimum: 1, maximum: 300 },
          contains: { type: "string" },
        },
        additionalProperties: false,
      },
    },
    mutates: false,
    run: (input) => readLogs(input),
  },
  {
    spec: {
      name: "enqueue_pr",
      description:
        "Fetch a GitHub PR, pre-screen its diff and queue local QA for it. Enqueueing a PR K9 already tracks refreshes it and runs QA again on a new head.",
      input_schema: NUMBER_SCHEMA,
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(await enqueuePR(config, host.db, requireNumber(input), { log: host.log })),
  },
  {
    spec: {
      name: "enqueue_issue",
      description:
        "Fetch a GitHub issue and triage it. Like the poller, triage may add K9's triage labels to the issue on GitHub.",
      input_schema: NUMBER_SCHEMA,
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(await enqueueIssue(config, host.db, requireNumber(input), { log: host.log })),
  },
  {
    spec: {
      name: "start_task",
      description:
        "Approve a task that waits on the maintainer (needs_decision, needs_review, needs_info, failed, stalled and similar) and queue its default agent run: local QA for a PR, reproduction or evaluation for an issue.",
      input_schema: taskSchema(),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(await approveTaskForExecution(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    spec: {
      name: "implement_issue",
      description:
        "Have an agent implement an issue in a local worktree and commit it locally so the maintainer can create a PR. Nothing is pushed.",
      input_schema: taskSchema({
        guidance: { type: "string", description: "Optional direction from the maintainer for the implementation" },
      }),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(
        await implementIssueAction(config, host.db, requireTask(host.db, input).id, {
          guidance: optionalString(input, "guidance"),
          log: host.log,
        })
      ),
  },
  {
    spec: {
      name: "rerun_task",
      description: "Stop the task's current agent run if there is one and run the task again from scratch.",
      input_schema: taskSchema(),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(await rerunTaskAction(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    spec: {
      name: "send_followup",
      description:
        "Send a follow-up request to the agent of a task that is not running. The agent edits and commits in the task's worktree without pushing; K9 pushes PR fixes only when the maintainer merges.",
      input_schema: taskSchema({ message: { type: "string", description: "What the agent should do" } }, ["message"]),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(
        await followupTaskAction(config, host.db, requireTask(host.db, input).id, {
          message: optionalString(input, "message") ?? "",
          log: host.log,
        })
      ),
  },
  {
    spec: {
      name: "run_verify",
      description: "Queue an independent verification run for a PR or local branch.",
      input_schema: taskSchema(),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(await runIndependentVerifyAction(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    spec: {
      name: "run_interrogate",
      description: "Queue an adversarial review run for a PR or local branch.",
      input_schema: taskSchema(),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(await runInterrogateAction(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    spec: {
      name: "scan_comments",
      description: "Rescan a task's worktree diff for added code comments, lint suppressions and TODO markers.",
      input_schema: taskSchema(),
    },
    mutates: true,
    run: async (input, { host, config }) => {
      const { report } = await scanCommentSlopAction(config, host.db, requireTask(host.db, input).id, host.log);
      return { passed: report.passed, must_fix: report.mustKillCount, findings: report.totalFindings };
    },
  },
  {
    spec: {
      name: "stop_task",
      description: "Kill the running agent of a task and cancel its open runs.",
      input_schema: taskSchema(),
    },
    mutates: true,
    run: async (input, { host }) =>
      compactTask(await killTaskSession(host.db, requireTask(host.db, input).id, host.log)),
  },
  {
    spec: {
      name: "hold_task",
      description:
        "Put a task on hold. It comes back when its GitHub item gets a new comment or the maintainer takes it off hold.",
      input_schema: taskSchema({ reason: { type: "string" } }),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(
        await holdTaskAction(config, host.db, requireTask(host.db, input).id, optionalString(input, "reason"), host.log)
      ),
  },
  {
    spec: {
      name: "unhold_task",
      description: "Take a task off hold and restore its previous status.",
      input_schema: taskSchema(),
    },
    mutates: true,
    run: async (input, { host }) => compactTask(unholdTaskAction(host.db, requireTask(host.db, input).id, host.log)),
  },
  {
    spec: {
      name: "archive_task",
      description:
        "Archive a task locally. This deletes its worktree, including commits that were never pushed, and closes its Rex tab. The GitHub item stays open.",
      input_schema: taskSchema({ reason: { type: "string" } }),
    },
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(
        await archiveTaskAction(config, host.db, requireTask(host.db, input).id, optionalString(input, "reason"), host.log)
      ),
  },
  {
    spec: {
      name: "set_polling",
      description: "Pause or resume K9's GitHub polling and automatic dispatch of queued tasks.",
      input_schema: {
        type: "object",
        properties: { paused: { type: "boolean" } },
        required: ["paused"],
        additionalProperties: false,
      },
    },
    mutates: true,
    run: async (input, { host }) => {
      host.setPaused(input.paused === true);
      return { polling: host.isPaused() ? "paused" : "running" };
    },
  },
  {
    spec: {
      name: "sync_now",
      description: "Run one polling tick now: sync GitHub items, reap finished runs and dispatch queued tasks.",
      input_schema: EMPTY_SCHEMA,
    },
    mutates: true,
    run: async (_input, { host }) => {
      host.syncNow();
      return { triggered: true };
    },
  },
];

const TOOL_SPECS = TOOLS.map((tool) => tool.spec);
const TOOLS_BY_NAME = new Map(TOOLS.map((tool) => [tool.spec.name, tool]));

function describeInput(name: string, input: Record<string, unknown>): string {
  const parts: string[] = [];
  if (typeof input.task_id === "string") parts.push(input.task_id);
  if (input.number !== undefined) parts.push(`#${String(input.number)}`);
  if (typeof input.kind === "string") parts.push(`kind=${input.kind}`);
  if (Array.isArray(input.status) && input.status.length > 0) parts.push(`status=${input.status.join(",")}`);
  if (typeof input.query === "string") parts.push(`"${clip(input.query, 40)}"`);
  if (typeof input.contains === "string") parts.push(`"${clip(input.contains, 40)}"`);
  if (input.lines !== undefined) parts.push(`${String(input.lines)} lines`);
  if (name === "set_polling") parts.push(input.paused === true ? "pause" : "resume");
  for (const key of ["message", "guidance", "reason"]) {
    const text = optionalString(input, key);
    if (text) parts.push(`"${clip(text, 60)}"`);
  }
  return parts.join(" · ");
}

function referencedTaskId(name: string, input: Record<string, unknown>): string | undefined {
  if (typeof input.task_id === "string" && input.task_id.trim()) return input.task_id.trim();
  const number = Number(input.number);
  if (!Number.isInteger(number) || number <= 0) return undefined;
  if (name === "enqueue_pr") return `pr-${number}`;
  if (name === "enqueue_issue") return `issue-${number}`;
  return undefined;
}

async function runTool(
  ctx: ToolContext,
  name: string,
  input: Record<string, unknown>
): Promise<{ ok: boolean; output: string; summary: string; detail?: string; taskId?: string; mutated: boolean }> {
  const tool = TOOLS_BY_NAME.get(name);
  const summary = describeInput(name, input);
  const taskId = referencedTaskId(name, input);
  if (!tool) {
    return { ok: false, output: `Unknown tool ${name}`, summary, taskId, mutated: false };
  }
  if (tool.mutates && ctx.readOnly) {
    const message = "Refused: this message was sent in read-only mode. Tell the maintainer what you would do and ask them to switch to Act mode.";
    return { ok: false, output: message, summary: summary ? `${summary} · read-only` : "read-only", taskId, mutated: false };
  }
  if (tool.mutates) {
    ctx.host.log(`Workbench agent: ${name}${summary ? ` ${summary}` : ""}`);
  }
  try {
    const result = await tool.run(input, ctx);
    const encoded = JSON.stringify(result);
    const output =
      encoded.length > TOOL_OUTPUT_LIMIT ? `${encoded.slice(0, TOOL_OUTPUT_LIMIT)}… (truncated)` : encoded;
    const detail = clip(JSON.stringify(result, null, 2), TOOL_DETAIL_LIMIT);
    return { ok: true, output, summary, detail, taskId, mutated: tool.mutates };
  } catch (err) {
    const message = errorText(err);
    return {
      ok: false,
      output: message,
      summary: summary ? `${summary} · ${message}` : message,
      taskId,
      mutated: tool.mutates,
    };
  }
}

function buildSystemPrompt(config: K9Config, paused: boolean, mode: WorkbenchMode): string {
  return [
    `You are the K9 workbench agent. K9 is the maintainer's local orchestrator for the GitHub repo ${config.repo}: it polls issues and PRs, triages them through an API channel, runs coding agents in Rex terminal tabs inside git worktrees, verifies changes on iOS simulators and keeps the maintainer's decisions in an inbox. You talk to the maintainer from the Workbench page of the K9 Mac app.`,
    "",
    "What you can do:",
    "- Inspect the whole system with get_overview, list_tasks, get_task and read_logs.",
    "- Start and steer local work with the other tools. They change K9's local state and start agent runs. None of them pushes, merges, closes, comments or opens a PR on GitHub.",
    "",
    "Rules:",
    "- Check with tools before you state any fact about tasks, runs or logs. Never guess a status.",
    "- Take an action only when the maintainer asks for it or confirms one you proposed. When they only ask a question, inspect, answer and suggest the action instead of taking it.",
    "- archive_task deletes the worktree and stop_task kills a running agent. Use them only on the task the maintainer named.",
    "- GitHub-facing steps stay with the maintainer: merging, closing, publishing a draft comment, creating a PR and pushing fixes. Name the button in the app that does it (Merge PR, Close, Approve & Publish, Create PR).",
    "- Mention tasks as PR #1185 or Issue #989 together with their status.",
    "- After an action, say in one line what changed. When a tool fails, say so with its error.",
    "- Keep replies short: the answer first, then a few bullets. Use plain Markdown without tables.",
    `- Write in ${describeReportLanguage(config.report_language)}. Keep ids, branch names, commands and code as they are.`,
    `- Tool timestamps are UTC. Show times in the maintainer's time zone, ${Intl.DateTimeFormat().resolvedOptions().timeZone}.`,
    "",
    `Turn started at ${new Date().toISOString()} with polling ${paused ? "paused" : "running"}. Call get_overview for the current polling state.`,
    mode === "ask"
      ? "The maintainer sent this message in read-only mode: inspect and answer only. Action tools are refused in this turn, so describe the action instead and say it needs Act mode."
      : "The maintainer sent this message in Act mode: you may take the actions they ask for.",
    "Tasks the maintainer attached to a message follow it under [Attached tasks] as JSON, one per line.",
  ].join("\n");
}

function requestHistory(history: AgentMessage[], turnEntry: AgentMessage): AgentMessage[] {
  const turnStart = history.indexOf(turnEntry);
  return history.map((entry, index) => {
    if (index >= turnStart || entry.role !== "assistant" || !Array.isArray(entry.content)) {
      return entry;
    }
    const content = entry.content.filter((block) => block.type !== "thinking" && block.type !== "redacted_thinking");
    return { role: "assistant", content: content.length > 0 ? content : "(no reply)" };
  });
}

function settleHistory(history: AgentMessage[], note: string): void {
  const last = history[history.length - 1];
  if (last?.role === "assistant" && Array.isArray(last.content)) {
    const pending = last.content.filter((block) => block.type === "tool_use");
    if (pending.length > 0) {
      history.push({
        role: "user",
        content: pending.map((block) => ({ type: "tool_result", tool_use_id: block.id, content: note, is_error: true })),
      });
    }
  }
  if (history[history.length - 1]?.role === "user") {
    history.push({ role: "assistant", content: note });
  }
}

export function beginWorkbenchTurn(
  host: WorkbenchHost,
  sessionId: string | null,
  input: WorkbenchTurnInput
): WorkbenchConversation {
  const { text, mode } = input;
  let session: WorkbenchSessionRecord;
  if (sessionId) {
    session = requireSession(host.db, sessionId);
    if (session.status === "archived") {
      throw new Error("This conversation is archived. Restore it before continuing");
    }
  } else {
    const id = `wb-${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
    session = host.db.createWorkbenchSession(id, firstLine(text, TITLE_LIMIT) || "Conversation");
  }
  const attached = [...new Set(input.taskIds)]
    .map((id) => host.db.getTask(id))
    .filter((task): task is TaskRecord => Boolean(task))
    .slice(0, ATTACH_LIMIT);
  const state: WorkbenchConversation = {
    id: session.id,
    mode,
    messages: parseArray<WorkbenchMessage>(session.messages_json),
    history: parseArray<AgentMessage>(session.history_json),
  };
  state.messages.push(
    makeMessage("user", text, {
      mode,
      ...(attached.length > 0 ? { task_ids: attached.map((task) => task.id) } : {}),
    })
  );
  const context = attached.map((task) => JSON.stringify(compactTask(task)));
  state.history.push({
    role: "user",
    content: context.length > 0 ? `${text}\n\n[Attached tasks]\n${context.join("\n")}` : text,
  });
  saveConversation(host.db, state);
  return state;
}

function setActivity(
  host: WorkbenchHost,
  sessionId: string,
  turnStartedAt: string,
  step: number,
  phase: WorkbenchActivity["phase"],
  toolName?: string,
  detail?: string
): void {
  activities.set(sessionId, {
    phase,
    step,
    started_at: new Date().toISOString(),
    turn_started_at: turnStartedAt,
    ...(toolName ? { tool_name: toolName } : {}),
    ...(detail ? { detail } : {}),
  });
  host.changed(false);
}

export async function runWorkbenchTurn(
  host: WorkbenchHost,
  state: WorkbenchConversation,
  signal: AbortSignal
): Promise<void> {
  const turnStartedAt = new Date().toISOString();
  const turnStartedMs = Date.now();
  try {
    const config = loadConfig();
    const agent = resolveAgentProvider(config);
    const ctx: ToolContext = { host, config, readOnly: state.mode === "ask" };
    const system = buildSystemPrompt(config, host.isPaused(), state.mode);
    const turnEntry = state.history[state.history.length - 1];
    let nudged = false;
    for (let step = 0; step < MAX_STEPS; step += 1) {
      setActivity(host, state.id, turnStartedAt, step + 1, "thinking");
      const reply = await callAgentModel(agent, system, TOOL_SPECS, requestHistory(state.history, turnEntry), signal);
      const uses = reply.content.filter((block) => block.type === "tool_use");
      const proceeding = reply.stopReason === "tool_use" && uses.length > 0;
      const kept = proceeding ? reply.content : reply.content.filter((block) => block.type !== "tool_use");
      const text = reply.content
        .filter((block) => block.type === "text")
        .map((block) => String(block.text ?? ""))
        .join("\n")
        .trim();
      if (reply.stopReason === "refusal") {
        const start = state.history.indexOf(turnEntry);
        if (start >= 0) {
          state.history.splice(start);
        }
        state.messages.push(notice("refused"));
        host.log("Workbench agent: the model declined the request");
        return;
      }
      if (!proceeding && !text) {
        if (!nudged && reply.stopReason === "end_turn") {
          nudged = true;
          state.history.push({ role: "user", content: CONTINUE_PROMPT });
          continue;
        }
        state.history.push({ role: "assistant", content: kept.length > 0 ? kept : "(no reply)" });
        state.messages.push(notice("empty"));
        return;
      }
      state.history.push({ role: "assistant", content: kept.length > 0 ? kept : "(no reply)" });
      if (text) {
        state.messages.push(
          makeMessage("assistant", text, proceeding ? {} : { duration_ms: Date.now() - turnStartedMs })
        );
      }
      if (reply.stopReason === "max_tokens") {
        state.messages.push(notice("truncated"));
      }
      saveConversation(host.db, state);
      host.changed(false);
      if (!proceeding) {
        return;
      }

      const results: AgentContentBlock[] = [];
      for (const use of uses) {
        if (signal.aborted) {
          results.push({ type: "tool_result", tool_use_id: use.id, content: "Stopped by the maintainer", is_error: true });
          continue;
        }
        const name = String(use.name ?? "");
        const input = (use.input && typeof use.input === "object" ? use.input : {}) as Record<string, unknown>;
        setActivity(host, state.id, turnStartedAt, step + 1, "tool", name, describeInput(name, input) || undefined);
        const toolStartedMs = Date.now();
        const outcome = await runTool(ctx, name, input);
        state.messages.push(
          makeMessage("tool", outcome.summary, {
            tool_name: name,
            tool_ok: outcome.ok,
            duration_ms: Date.now() - toolStartedMs,
            ...(outcome.taskId ? { task_id: outcome.taskId } : {}),
            ...(outcome.detail ? { detail: outcome.detail } : {}),
          })
        );
        results.push({
          type: "tool_result",
          tool_use_id: use.id,
          content: outcome.output,
          ...(outcome.ok ? {} : { is_error: true }),
        });
        saveConversation(host.db, state);
        host.changed(outcome.mutated);
      }
      state.history.push({ role: "user", content: results });
      saveConversation(host.db, state);
      if (signal.aborted) {
        throw new Error("Stopped by the maintainer");
      }
    }
    settleHistory(state.history, `Stopped after ${MAX_STEPS} tool steps.`);
    state.messages.push(notice("step_limit"));
  } catch (err) {
    const stopped = signal.aborted;
    const detail = stopped ? "Stopped by the maintainer" : errorText(err);
    settleHistory(state.history, stopped ? "Stopped by the maintainer." : "The turn ended with an error.");
    state.messages.push(stopped ? notice("stopped") : notice("failed", detail));
    host.log(`Workbench agent ${stopped ? "stopped" : `failed: ${detail}`}`);
  } finally {
    activities.delete(state.id);
    saveConversation(host.db, state);
    host.changed(false);
  }
}
