import { existsSync } from "node:fs";
import {
  Agent,
  type AgentEvent,
  type AgentMessage,
  type AgentTool,
  type AgentToolResult,
} from "@earendil-works/pi-agent-core";
import type { AssistantMessage, Message, ToolCall, Usage } from "@earendil-works/pi-ai";
import { agentModels, agentProviderLabel, resolveAgentModel, type AgentModelChoice } from "./agent-model";
import { loadConfig } from "./config";
import type { K9Database } from "./db";
import { readDecisionLog } from "./decision-log";
import { describeReportLanguage } from "./dispatcher";
import {
  approveTaskForExecution,
  archiveTaskAction,
  enqueueIssue,
  enqueuePR,
  followupTaskAction,
  getFollowupHistory,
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
  RunRecord,
  TaskRecord,
  TaskStatus,
  WorkbenchActivity,
  WorkbenchEventCode,
  WorkbenchMessage,
  WorkbenchNoticeCode,
  WorkbenchRole,
  WorkbenchSessionRecord,
  WorkbenchState,
} from "./types";

interface WorkbenchEventMessage {
  role: "k9_event";
  event_id: string;
  task_id: string;
  task_status?: TaskStatus;
  code: WorkbenchEventCode;
  summary: string;
  content: string;
  timestamp: number;
}

declare module "@earendil-works/pi-agent-core" {
  interface CustomAgentMessages {
    k9_event: WorkbenchEventMessage;
  }
}

export interface WorkbenchHost {
  db: K9Database;
  log: (message: string) => void;
  isPaused: () => boolean;
  setPaused: (paused: boolean) => void;
  syncNow: () => void;
  changed: (refreshRex: boolean) => void;
}

interface WorkbenchConversation {
  id: string;
  messages: WorkbenchMessage[];
  history: AgentMessage[];
}

export interface WorkbenchTurnInput {
  text: string;
  taskIds: string[];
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
  sessionId: string;
}

interface ToolHandler {
  name: string;
  description: string;
  parameters: Record<string, unknown>;
  mutates: boolean;
  dispatches?: boolean;
  run: (input: Record<string, unknown>, ctx: ToolContext) => Promise<unknown>;
}

interface ToolDetails {
  summary: string;
  detail?: string;
  task_id?: string;
  mutated: boolean;
}

interface WorkbenchWatch {
  session_id: string;
  task_id: string;
  tool: string;
  since: string;
  after_run_id: number;
  asked?: boolean;
}

interface LiveRun {
  host: WorkbenchHost;
  conversation: WorkbenchConversation;
  agent: Agent | null;
  inputIndex: number;
  steps: number;
  nudged: boolean;
  refused: boolean;
  stopped: boolean;
  inputStartedMs: number;
  turnStartedAt: string;
  toolStarts: Map<string, { startedMs: number; args: Record<string, unknown> }>;
  announced: Set<string>;
}

const MESSAGE_LIMIT = 300;
const TITLE_LIMIT = 60;
const PREVIEW_LIMIT = 120;
const HISTORY_LIMIT = 80;
const MAX_STEPS = 12;
const MAX_OUTPUT_TOKENS = 32000;
const TOOL_OUTPUT_LIMIT = 16000;
const TOOL_DETAIL_LIMIT = 2400;
const RENAME_LIMIT = 80;
const ATTACH_LIMIT = 8;
const WATCH_INTERVAL_MS = 5000;
const WATCH_META_KEY = "workbench_watches";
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
const EMPTY_USAGE: Usage = {
  input: 0,
  output: 0,
  cacheRead: 0,
  cacheWrite: 0,
  totalTokens: 0,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
};

let messageCounter = 0;
const activities = new Map<string, WorkbenchActivity>();
const liveRuns = new Map<string, LiveRun>();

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
    const role = history[start].role;
    if (role === "user" || role === "k9_event") {
      return history.slice(start);
    }
  }
  return history;
}

function legacyBlocks(content: unknown): Array<Record<string, unknown>> {
  if (typeof content === "string") {
    return content.trim() ? [{ type: "text", text: content.trim() }] : [];
  }
  return Array.isArray(content) ? content.filter(isRecord) : [];
}

function legacyResultText(content: unknown): string {
  if (typeof content === "string") return content;
  return legacyBlocks(content)
    .filter((block) => block.type === "text" && typeof block.text === "string")
    .map((block) => String(block.text))
    .join("\n");
}

function restoreHistory(raw: string | null | undefined): AgentMessage[] {
  const entries = parseArray<Record<string, unknown>>(raw);
  if (entries.every((entry) => typeof entry.timestamp === "number")) {
    return entries as unknown as AgentMessage[];
  }
  const restored: AgentMessage[] = [];
  const toolNames = new Map<string, string>();
  for (const entry of entries) {
    const blocks = legacyBlocks(entry.content);
    if (entry.role === "assistant") {
      const content: AssistantMessage["content"] = [];
      for (const block of blocks) {
        if (block.type === "text" && typeof block.text === "string" && block.text.trim()) {
          content.push({ type: "text", text: block.text });
        } else if (block.type === "tool_use" && typeof block.id === "string" && typeof block.name === "string") {
          toolNames.set(block.id, block.name);
          content.push({
            type: "toolCall",
            id: block.id,
            name: block.name,
            arguments: (isRecord(block.input) ? block.input : {}) as ToolCall["arguments"],
          });
        }
      }
      if (content.length === 0) continue;
      restored.push({
        role: "assistant",
        content,
        api: "anthropic-messages",
        provider: "anthropic",
        model: "legacy",
        usage: EMPTY_USAGE,
        stopReason: content.some((block) => block.type === "toolCall") ? "toolUse" : "stop",
        timestamp: 0,
      });
      continue;
    }
    if (entry.role !== "user") continue;
    const text = blocks
      .filter((block) => block.type === "text" && typeof block.text === "string")
      .map((block) => String(block.text))
      .join("\n")
      .trim();
    for (const block of blocks) {
      if (block.type !== "tool_result" || typeof block.tool_use_id !== "string") continue;
      restored.push({
        role: "toolResult",
        toolCallId: block.tool_use_id,
        toolName: toolNames.get(block.tool_use_id) ?? "unknown",
        content: [{ type: "text", text: legacyResultText(block.content) }],
        isError: block.is_error === true,
        timestamp: 0,
      });
    }
    if (text) {
      restored.push({ role: "user", content: text, timestamp: 0 });
    }
  }
  return restored;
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
  conversation.history = trimHistory(conversation.history.filter((message) => message.role !== "system"));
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

function loadConversation(session: WorkbenchSessionRecord): WorkbenchConversation {
  return {
    id: session.id,
    messages: parseArray<WorkbenchMessage>(session.messages_json),
    history: restoreHistory(session.history_json),
  };
}

function loadWatches(db: K9Database): WorkbenchWatch[] {
  return parseArray<WorkbenchWatch>(db.getMeta(WATCH_META_KEY));
}

function saveWatches(db: K9Database, watches: WorkbenchWatch[]): void {
  db.setMeta(WATCH_META_KEY, JSON.stringify(watches));
}

export function workbenchSnapshot(config: K9Config, db: K9Database): WorkbenchState {
  const watching = new Map<string, string[]>();
  for (const watch of loadWatches(db)) {
    watching.set(watch.session_id, [...(watching.get(watch.session_id) ?? []), watch.task_id]);
  }
  return {
    provider: agentProviderLabel(config),
    sessions: db.listWorkbenchSessions().map((row) => ({
      ...row,
      busy: liveRuns.has(row.id),
      activity: liveRuns.has(row.id) ? (activities.get(row.id) ?? null) : null,
      watching: watching.get(row.id) ?? [],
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
  if (archived && liveRuns.has(sessionId)) {
    throw new Error("Stop the agent in this conversation before archiving it");
  }
  db.setWorkbenchSessionStatus(sessionId, archived ? "archived" : "active");
  if (archived) {
    saveWatches(db, loadWatches(db).filter((watch) => watch.session_id !== sessionId));
  }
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

function taskLabel(task: TaskRecord): string {
  const group = kindGroup(task);
  if (group === "pr") return `PR #${task.number}`;
  if (group === "issue") return `Issue #${task.number}`;
  return task.id;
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
    monitored: loadWatches(host.db).some((watch) => watch.task_id === task.id) || undefined,
  });
}

async function readLogs(input: Record<string, unknown>): Promise<unknown> {
  const lines = Math.min(300, Math.max(1, Number(input.lines) || 80));
  const contains = optionalString(input, "contains")?.toLowerCase();
  const tail = await tailLog(contains ? 2000 : lines);
  const filtered = contains ? tail.filter((line) => line.toLowerCase().includes(contains)) : tail;
  return { lines: filtered.slice(-lines) };
}

function isTaskBusy(db: K9Database, task: TaskRecord): boolean {
  return ACTIVE_STATUSES.has(task.status) || db.listOpenRuns().some((run) => run.task_id === task.id);
}

function lastSettledRunId(db: K9Database, taskId: string): number {
  return db.listRuns(taskId).find((run) => run.status !== "pending" && run.status !== "running")?.id ?? 0;
}

function watchTask(db: K9Database, sessionId: string, taskId: string, tool: string, afterRunId: number): boolean {
  const task = db.getTask(taskId);
  if (!task || !isTaskBusy(db, task)) {
    return false;
  }
  const watches = loadWatches(db).filter((watch) => !(watch.session_id === sessionId && watch.task_id === taskId));
  watches.push({
    session_id: sessionId,
    task_id: taskId,
    tool,
    since: new Date().toISOString(),
    after_run_id: afterRunId,
  });
  saveWatches(db, watches);
  return true;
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
    name: "get_overview",
    description:
      "System overview: polling state, providers, task counts per queue and status, tasks in progress with their current step and open runs, items waiting on the maintainer, PRs ready to merge, failed or stalled tasks, pending drafts, simulators and recent errors. Start here for broad questions.",
    parameters: EMPTY_SCHEMA,
    mutates: false,
    run: (_input, ctx) => overview(ctx),
  },
  {
    name: "list_tasks",
    description: "List tasks with optional filters. Archived tasks are left out unless include_archived is true.",
    parameters: {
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
    mutates: false,
    run: async (input, ctx) => listTasks(ctx, input),
  },
  {
    name: "get_task",
    description:
      "Everything K9 knows about one task: status and step, summary, decision brief, issue brief, verifier verdict, comment scan, adversarial review, CI checks, review state, recent runs, follow-ups, decision log and pending drafts.",
    parameters: taskSchema(),
    mutates: false,
    run: async (input, ctx) => taskDetail(ctx, input),
  },
  {
    name: "read_logs",
    description: "Tail of the K9 server log, optionally filtered by a case-insensitive substring.",
    parameters: {
      type: "object",
      properties: {
        lines: { type: "integer", minimum: 1, maximum: 300 },
        contains: { type: "string" },
      },
      additionalProperties: false,
    },
    mutates: false,
    run: (input) => readLogs(input),
  },
  {
    name: "watch_task",
    description:
      "Monitor a task that is queued or running. K9 posts a [K9 event] message to this conversation when it finishes, fails, stalls or waits for input. Work you dispatch with the other tools is monitored without this.",
    parameters: taskSchema(),
    mutates: false,
    run: async (input, { host, sessionId }) => {
      const task = requireTask(host.db, input);
      const watching = watchTask(host.db, sessionId, task.id, "watch_task", lastSettledRunId(host.db, task.id));
      return { monitoring: watching, task: compactTask(task) };
    },
  },
  {
    name: "enqueue_pr",
    description:
      "Fetch a GitHub PR, pre-screen its diff and queue local QA for it. Enqueueing a PR K9 already tracks refreshes it and runs QA again on a new head.",
    parameters: NUMBER_SCHEMA,
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(await enqueuePR(config, host.db, requireNumber(input), { log: host.log })),
  },
  {
    name: "enqueue_issue",
    description:
      "Fetch a GitHub issue and triage it. Like the poller, triage may add K9's triage labels to the issue on GitHub.",
    parameters: NUMBER_SCHEMA,
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(await enqueueIssue(config, host.db, requireNumber(input), { log: host.log })),
  },
  {
    name: "start_task",
    description:
      "Approve a task that waits on the maintainer (needs_decision, needs_review, needs_info, failed, stalled and similar) and queue its default agent run: local QA for a PR, reproduction or evaluation for an issue.",
    parameters: taskSchema(),
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(await approveTaskForExecution(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    name: "implement_issue",
    description:
      "Have an agent implement an issue in a local worktree and commit it locally so the maintainer can create a PR. Nothing is pushed.",
    parameters: taskSchema({
      guidance: { type: "string", description: "Optional direction from the maintainer for the implementation" },
    }),
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(
        await implementIssueAction(config, host.db, requireTask(host.db, input).id, {
          guidance: optionalString(input, "guidance"),
          log: host.log,
        })
      ),
  },
  {
    name: "rerun_task",
    description: "Stop the task's current agent run if there is one and run the task again from scratch.",
    parameters: taskSchema(),
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(await rerunTaskAction(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    name: "send_followup",
    description:
      "Send a follow-up request to the agent of a task that is not running. The agent edits and commits in the task's worktree without pushing; K9 pushes PR fixes only when the maintainer merges.",
    parameters: taskSchema({ message: { type: "string", description: "What the agent should do" } }, ["message"]),
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(
        await followupTaskAction(config, host.db, requireTask(host.db, input).id, {
          message: optionalString(input, "message") ?? "",
          log: host.log,
        })
      ),
  },
  {
    name: "run_verify",
    description: "Queue an independent verification run for a PR or local branch.",
    parameters: taskSchema(),
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(await runIndependentVerifyAction(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    name: "run_interrogate",
    description: "Queue an adversarial review run for a PR or local branch.",
    parameters: taskSchema(),
    mutates: true,
    dispatches: true,
    run: async (input, { host, config }) =>
      compactTask(await runInterrogateAction(config, host.db, requireTask(host.db, input).id, { log: host.log })),
  },
  {
    name: "scan_comments",
    description: "Rescan a task's worktree diff for added code comments, lint suppressions and TODO markers.",
    parameters: taskSchema(),
    mutates: true,
    run: async (input, { host, config }) => {
      const { report } = await scanCommentSlopAction(config, host.db, requireTask(host.db, input).id, host.log);
      return { passed: report.passed, must_fix: report.mustKillCount, findings: report.totalFindings };
    },
  },
  {
    name: "stop_task",
    description: "Kill the running agent of a task and cancel its open runs.",
    parameters: taskSchema(),
    mutates: true,
    run: async (input, { host }) => compactTask(await killTaskSession(host.db, requireTask(host.db, input).id, host.log)),
  },
  {
    name: "hold_task",
    description:
      "Put a task on hold. It comes back when its GitHub item gets a new comment or the maintainer takes it off hold.",
    parameters: taskSchema({ reason: { type: "string" } }),
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(
        await holdTaskAction(config, host.db, requireTask(host.db, input).id, optionalString(input, "reason"), host.log)
      ),
  },
  {
    name: "unhold_task",
    description: "Take a task off hold and restore its previous status.",
    parameters: taskSchema(),
    mutates: true,
    run: async (input, { host }) => compactTask(unholdTaskAction(host.db, requireTask(host.db, input).id, host.log)),
  },
  {
    name: "archive_task",
    description:
      "Archive a task locally. This deletes its worktree, including commits that were never pushed, and closes its Rex tab. The GitHub item stays open.",
    parameters: taskSchema({ reason: { type: "string" } }),
    mutates: true,
    run: async (input, { host, config }) =>
      compactTask(
        await archiveTaskAction(config, host.db, requireTask(host.db, input).id, optionalString(input, "reason"), host.log)
      ),
  },
  {
    name: "set_polling",
    description: "Pause or resume K9's GitHub polling and automatic dispatch of queued tasks.",
    parameters: {
      type: "object",
      properties: { paused: { type: "boolean" } },
      required: ["paused"],
      additionalProperties: false,
    },
    mutates: true,
    run: async (input, { host }) => {
      host.setPaused(input.paused === true);
      return { polling: host.isPaused() ? "paused" : "running" };
    },
  },
  {
    name: "sync_now",
    description: "Run one polling tick now: sync GitHub items, reap finished runs and dispatch queued tasks.",
    parameters: EMPTY_SCHEMA,
    mutates: true,
    run: async (_input, { host }) => {
      host.syncNow();
      return { triggered: true };
    },
  },
];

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

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

async function executeTool(
  ctx: ToolContext,
  tool: ToolHandler,
  input: Record<string, unknown>
): Promise<AgentToolResult<ToolDetails>> {
  const summary = describeInput(tool.name, input);
  const taskId = referencedTaskId(tool.name, input);
  if (tool.mutates) {
    ctx.host.log(`Workbench agent: ${tool.name}${summary ? ` ${summary}` : ""}`);
  }
  const baselineRunId = tool.dispatches && taskId ? (ctx.host.db.listRuns(taskId)[0]?.id ?? 0) : 0;
  try {
    let result = await tool.run(input, ctx);
    if (tool.dispatches && taskId && watchTask(ctx.host.db, ctx.sessionId, taskId, tool.name, baselineRunId)) {
      result = {
        ...(isRecord(result) ? result : { result }),
        monitoring: "K9 watches this task and posts a [K9 event] message here when it finishes, fails, stalls or waits for input.",
      };
    }
    const encoded = JSON.stringify(result);
    const output = encoded.length > TOOL_OUTPUT_LIMIT ? `${encoded.slice(0, TOOL_OUTPUT_LIMIT)}… (truncated)` : encoded;
    return {
      content: [{ type: "text", text: output }],
      details: prune({
        summary,
        detail: clip(JSON.stringify(result, null, 2), TOOL_DETAIL_LIMIT),
        task_id: taskId,
        mutated: tool.mutates,
      }) as unknown as ToolDetails,
    };
  } catch (err) {
    const message = errorText(err);
    return {
      content: [{ type: "text", text: message }],
      details: prune({
        summary: summary ? `${summary} · ${message}` : message,
        task_id: taskId,
        mutated: tool.mutates,
      }) as unknown as ToolDetails,
      isError: true,
    };
  }
}

function agentTools(ctx: ToolContext): AgentTool<any, ToolDetails>[] {
  return TOOLS.map((tool) => ({
    name: tool.name,
    label: tool.name,
    description: tool.description,
    parameters: tool.parameters,
    executionMode: tool.mutates ? "sequential" : "parallel",
    execute: (_toolCallId, params) => executeTool(ctx, tool, isRecord(params) ? params : {}),
  }));
}

function buildSystemPrompt(config: K9Config): string {
  return [
    `You are the K9 workbench agent. K9 is the maintainer's local orchestrator for the GitHub repo ${config.repo}: it polls issues and PRs, triages them through an API channel, runs coding agents in Rex terminal tabs inside git worktrees, verifies changes on iOS simulators and keeps the maintainer's decisions in an inbox. You talk to the maintainer from the Workbench page of the K9 Mac app.`,
    "",
    "What you can do:",
    "- Inspect the whole system with get_overview, list_tasks, get_task and read_logs.",
    "- Start and steer local work with the other tools. They change K9's local state and start agent runs. None of them pushes, merges, closes, comments or opens a PR on GitHub.",
    "- Monitor work. K9 watches every task you dispatch work to (enqueue_pr, enqueue_issue, start_task, implement_issue, rerun_task, send_followup, run_verify, run_interrogate) and any task you pass to watch_task. When a watched task finishes, fails, stalls or waits for input, K9 posts a [K9 event] message to this conversation and you get a turn to handle it.",
    "",
    "Rules:",
    "- Check with tools before you state any fact about tasks, runs or logs. Never guess a status.",
    "- Take an action only when the maintainer asks for it or confirms one you proposed. When they only ask a question, inspect, answer and suggest the action instead of taking it.",
    "- archive_task deletes the worktree and stop_task kills a running agent. Use them only on the task the maintainer named.",
    "- GitHub-facing steps stay with the maintainer: merging, closing, publishing a draft comment, creating a PR and pushing fixes. Name the button in the app that does it (Merge PR, Close, Approve & Publish, Create PR).",
    "- After you dispatch work, say in one line what started and that you will report back when it finishes. Do not poll a running task with repeated tool calls.",
    "- When a [K9 event] arrives, report the outcome in a few lines: what the run did, the result or verdict, and the next step for the maintainer. Read get_task only when the event lacks what you need. Do not start new work unless the maintainer asked for it.",
    "- Mention tasks as PR #1185 or Issue #989 together with their status.",
    "- After an action, say in one line what changed. When a tool fails, say so with its error.",
    "- Keep replies short: the answer first, then a few bullets. Use plain Markdown without tables.",
    `- Write in ${describeReportLanguage(config.report_language)}. Keep ids, branch names, commands and code as they are.`,
    `- Timestamps are UTC. Show times in the maintainer's time zone, ${Intl.DateTimeFormat().resolvedOptions().timeZone}.`,
    "",
    "Each maintainer message ends with a [Context] line giving the time it was sent and the polling state. Tasks the maintainer attached to a message follow it under [Attached tasks] as JSON, one per line.",
  ].join("\n");
}

function convertToLlm(messages: AgentMessage[]): Message[] {
  return messages.flatMap((message): Message[] => {
    if (message.role === "k9_event") {
      return [{ role: "user", content: message.content, timestamp: message.timestamp }];
    }
    if (
      message.role === "system" ||
      message.role === "user" ||
      message.role === "assistant" ||
      message.role === "toolResult"
    ) {
      return [message];
    }
    return [];
  });
}

function assistantText(message: AssistantMessage): string {
  return message.content
    .filter((block) => block.type === "text")
    .map((block) => block.text)
    .join("\n")
    .trim();
}

function hasToolCalls(message: AssistantMessage): boolean {
  return message.content.some((block) => block.type === "toolCall");
}

function setActivity(run: LiveRun, phase: WorkbenchActivity["phase"], toolName?: string, detail?: string): void {
  activities.set(run.conversation.id, {
    phase,
    step: Math.max(1, run.steps),
    started_at: new Date().toISOString(),
    turn_started_at: run.turnStartedAt,
    ...(toolName ? { tool_name: toolName } : {}),
    ...(detail ? { detail } : {}),
  });
  run.host.changed(false);
}

function persist(run: LiveRun): void {
  if (run.agent) {
    run.conversation.history = run.agent.state.messages.filter((message) => message.role !== "system");
  }
  saveConversation(run.host.db, run.conversation);
}

function announceEvent(run: LiveRun, event: WorkbenchEventMessage): void {
  if (run.announced.has(event.event_id)) return;
  run.announced.add(event.event_id);
  run.conversation.messages.push(
    makeMessage("event", event.summary, {
      code: event.code,
      task_id: event.task_id,
      ...(event.task_status ? { task_status: event.task_status } : {}),
    })
  );
}

function beginInput(run: LiveRun): void {
  run.steps = 1;
  run.nudged = false;
  run.inputStartedMs = Date.now();
  run.turnStartedAt = new Date().toISOString();
  run.inputIndex = run.agent
    ? run.agent.state.messages.filter((message) => message.role !== "system").length
    : run.conversation.history.length;
}

function handleAssistantEnd(run: LiveRun, message: AssistantMessage): void {
  const { conversation, host } = run;
  if (message.stopReason === "aborted") {
    conversation.messages.push(notice("stopped"));
    host.log("Workbench agent stopped");
    return;
  }
  if (message.stopReason === "error") {
    if (message.rawStopReason === "refusal") {
      run.refused = true;
      conversation.messages.push(notice("refused"));
      host.log("Workbench agent: the model declined the request");
    } else {
      const detail = message.errorMessage || "The request failed";
      conversation.messages.push(notice("failed", detail));
      host.log(`Workbench agent failed: ${detail}`);
    }
    return;
  }
  const text = assistantText(message);
  if (text) {
    conversation.messages.push(
      makeMessage("assistant", text, hasToolCalls(message) ? {} : { duration_ms: Date.now() - run.inputStartedMs })
    );
  }
  if (message.stopReason === "length") {
    conversation.messages.push(notice("truncated"));
  }
}

function handleToolEnd(run: LiveRun, event: Extract<AgentEvent, { type: "tool_execution_end" }>): void {
  const started = run.toolStarts.get(event.toolCallId);
  run.toolStarts.delete(event.toolCallId);
  const details = isRecord(event.result?.details) ? (event.result.details as Partial<ToolDetails>) : {};
  const args = started?.args ?? {};
  const resultText = Array.isArray(event.result?.content)
    ? event.result.content
        .filter((block: { type: string }) => block.type === "text")
        .map((block: { text: string }) => block.text)
        .join(" ")
    : "";
  const fallback = describeInput(event.toolName, args);
  const summary =
    details.summary ?? (event.isError && resultText ? [fallback, clip(resultText, 200)].filter(Boolean).join(" · ") : fallback);
  const taskId = details.task_id ?? referencedTaskId(event.toolName, args);
  run.conversation.messages.push(
    makeMessage("tool", summary, {
      tool_name: event.toolName,
      tool_ok: !event.isError,
      duration_ms: event.durationMs ?? (started ? Date.now() - started.startedMs : undefined),
      ...(taskId ? { task_id: taskId } : {}),
      ...(details.detail ? { detail: details.detail } : {}),
    })
  );
  persist(run);
  run.host.changed(details.mutated === true);
}

function handleEvent(run: LiveRun, event: AgentEvent): void {
  switch (event.type) {
    case "turn_start":
      run.steps += 1;
      setActivity(run, "thinking");
      break;
    case "message_start":
      if (event.message.role === "k9_event") {
        announceEvent(run, event.message);
        beginInput(run);
        setActivity(run, "thinking");
      }
      break;
    case "message_end":
      if (event.message.role === "assistant") {
        handleAssistantEnd(run, event.message);
        persist(run);
        run.host.changed(false);
      }
      break;
    case "tool_execution_start": {
      const args = isRecord(event.args) ? event.args : {};
      run.toolStarts.set(event.toolCallId, { startedMs: Date.now(), args });
      setActivity(run, "tool", event.toolName, describeInput(event.toolName, args) || undefined);
      break;
    }
    case "tool_execution_end":
      handleToolEnd(run, event);
      break;
    default:
      break;
  }
}

function createAgent(run: LiveRun, config: K9Config, choice: AgentModelChoice): Agent {
  const agent: Agent = new Agent({
    initialState: {
      systemPrompt: buildSystemPrompt(config),
      model: choice.model,
      thinkingLevel: choice.thinkingLevel,
      tools: agentTools({ host: run.host, config, sessionId: run.conversation.id }),
      messages: run.conversation.history,
    },
    convertToLlm,
    streamFn: (model, context, options) =>
      agentModels.streamSimple(model, context, { ...options, maxTokens: MAX_OUTPUT_TOKENS }),
    getApiKey: () => choice.apiKey,
    sessionId: run.conversation.id,
    followUpMode: "all",
    identity: { attribution: null },
    finishTurn: ({ message }) => {
      if (message.stopReason === "error" || message.stopReason === "aborted") {
        return undefined;
      }
      if (hasToolCalls(message)) {
        if (run.steps >= MAX_STEPS) {
          run.conversation.messages.push(notice("step_limit"));
          return { action: "end" };
        }
        return undefined;
      }
      if (!assistantText(message)) {
        if (!run.nudged && message.stopReason === "stop") {
          run.nudged = true;
          agent.followUp({ role: "user", content: CONTINUE_PROMPT, timestamp: Date.now() });
        } else {
          run.conversation.messages.push(notice("empty"));
        }
      }
      return undefined;
    },
  });
  agent.subscribe((event) => handleEvent(run, event));
  return agent;
}

async function execute(run: LiveRun): Promise<void> {
  let config: K9Config;
  let choice: AgentModelChoice;
  try {
    config = loadConfig();
    choice = resolveAgentModel(config);
  } catch (err) {
    const detail = errorText(err);
    run.conversation.messages.push(notice("failed", detail));
    run.host.log(`Workbench agent failed: ${detail}`);
    return;
  }
  const agent = createAgent(run, config, choice);
  run.agent = agent;
  await agent.continue();
  while (agent.hasQueuedMessages() && !run.stopped) {
    await agent.continue();
  }
}

function settle(run: LiveRun): void {
  const { conversation, host } = run;
  const leftovers = run.agent ? run.agent.peekQueuedMessages() : [];
  run.agent?.clearAllQueues();
  if (run.agent) {
    conversation.history = run.agent.state.messages.filter((message) => message.role !== "system");
  }
  if (run.refused) {
    conversation.history.splice(run.inputIndex);
  }
  for (const message of leftovers) {
    if (message.role === "k9_event") {
      announceEvent(run, message);
      conversation.history.push(message);
    }
  }
  run.agent = null;
  liveRuns.delete(conversation.id);
  activities.delete(conversation.id);
  saveConversation(host.db, conversation);
  host.changed(false);
}

function launch(host: WorkbenchHost, conversation: WorkbenchConversation, input: AgentMessage): void {
  const run: LiveRun = {
    host,
    conversation,
    agent: null,
    inputIndex: 0,
    steps: 0,
    nudged: false,
    refused: false,
    stopped: false,
    inputStartedMs: Date.now(),
    turnStartedAt: new Date().toISOString(),
    toolStarts: new Map(),
    announced: new Set(),
  };
  if (input.role === "k9_event") {
    announceEvent(run, input);
  }
  conversation.history.push(input);
  liveRuns.set(conversation.id, run);
  activities.set(conversation.id, {
    phase: "thinking",
    step: 1,
    started_at: run.turnStartedAt,
    turn_started_at: run.turnStartedAt,
  });
  saveConversation(host.db, conversation);
  run.inputIndex = conversation.history.length - 1;
  host.changed(false);
  void execute(run)
    .catch((err) => {
      run.conversation.messages.push(notice("failed", errorText(err)));
      host.log(`Workbench agent failed: ${errorText(err)}`);
    })
    .finally(() => settle(run));
}

export function stopWorkbenchSession(sessionId: string): boolean {
  const run = liveRuns.get(sessionId);
  if (!run) return false;
  run.stopped = true;
  run.agent?.abort();
  return true;
}

export function sendWorkbenchMessage(host: WorkbenchHost, sessionId: string | null, input: WorkbenchTurnInput): string {
  const { text } = input;
  if (sessionId && liveRuns.has(sessionId)) {
    throw new Error("The agent is still working on the previous message in this conversation");
  }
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
  const conversation = loadConversation(session);
  conversation.messages.push(
    makeMessage("user", text, attached.length > 0 ? { task_ids: attached.map((task) => task.id) } : {})
  );
  const context = attached.map((task) => JSON.stringify(compactTask(task)));
  const parts = [
    text,
    context.length > 0 ? `[Attached tasks]\n${context.join("\n")}` : "",
    `[Context] Sent at ${new Date().toISOString()}. Polling is ${host.isPaused() ? "paused" : "running"}.`,
  ];
  launch(host, conversation, { role: "user", content: parts.filter(Boolean).join("\n\n"), timestamp: Date.now() });
  return conversation.id;
}

function eventCode(task: TaskRecord, runs: RunRecord[]): WorkbenchEventCode {
  if (task.status === "stalled") return "stalled";
  if (task.status === "failed" || runs.some((run) => run.status === "failed")) return "failed";
  return "finished";
}

const EVENT_TEXT: Record<WorkbenchEventCode, string> = {
  finished: "finished",
  failed: "failed",
  stalled: "stalled",
  needs_input: "is waiting for input",
  closed: "is no longer tracked",
};

function followupReply(taskId: string): string | undefined {
  const reply = [...getFollowupHistory(taskId)].reverse().find((message) => message.role === "assistant");
  return reply && reply.status !== "running" ? clip(reply.content, 2400) : undefined;
}

function buildEvent(
  db: K9Database,
  watch: WorkbenchWatch,
  task: TaskRecord | null,
  code: WorkbenchEventCode
): WorkbenchEventMessage {
  const runs = task ? db.listRuns(task.id).filter((run) => run.id > watch.after_run_id).reverse() : [];
  const label = task ? taskLabel(task) : watch.task_id;
  const summary = `${label} ${EVENT_TEXT[code]}${task && code !== "closed" ? ` · ${task.status}` : ""}`;
  const latest = runs[runs.length - 1];
  const instruction =
    code === "needs_input"
      ? "Its coding agent is waiting for input in the task's Rex tab. Tell the maintainer what it is asking if the task shows it, and that they can answer in Rex."
      : code === "closed"
        ? "Tell the maintainer in one line."
        : "Report the outcome to the maintainer in a few lines: what the run did, the result or verdict, and their next step.";
  const lines = [
    `[K9 event] ${summary}.`,
    `You have been watching ${watch.task_id} since ${watch.since}, after ${watch.tool}. Event time: ${new Date().toISOString()}.`,
    task ? `Task: ${JSON.stringify(compactTask(task))}` : "The task was removed from K9.",
    code === "needs_input" && task?.live_activity ? `Live activity: ${clip(task.live_activity, 600)}` : "",
    runs.length > 0
      ? `Runs since then: ${JSON.stringify(
          runs.map((run) =>
            prune({
              id: run.id,
              kind: run.kind,
              status: run.status,
              engine: run.engine,
              verdict: run.verdict,
              finished_at: run.finished_at,
            })
          )
        )}`
      : "",
    task && latest?.kind === "followup" && code !== "needs_input"
      ? `Coding agent's reply to the follow-up: ${followupReply(task.id) ?? "(none)"}`
      : "",
    instruction,
  ];
  return {
    role: "k9_event",
    event_id: `${watch.session_id}:${watch.task_id}:${Date.now().toString(36)}`,
    task_id: watch.task_id,
    ...(task ? { task_status: task.status } : {}),
    code,
    summary,
    content: lines.filter(Boolean).join("\n"),
    timestamp: Date.now(),
  };
}

function deliverEvent(host: WorkbenchHost, sessionId: string, event: WorkbenchEventMessage): void {
  const run = liveRuns.get(sessionId);
  if (run?.agent) {
    run.agent.followUp(event);
    return;
  }
  if (run) {
    announceEvent(run, event);
    run.conversation.history.push(event);
    return;
  }
  const session = host.db.getWorkbenchSession(sessionId);
  if (!session || session.status === "archived") return;
  host.log(`Workbench agent: ${event.summary}`);
  launch(host, loadConversation(session), event);
}

function checkWorkbenchWatches(host: WorkbenchHost): void {
  const watches = loadWatches(host.db);
  if (watches.length === 0) return;
  const openTasks = new Set(host.db.listOpenRuns().map((run) => run.task_id));
  const kept: WorkbenchWatch[] = [];
  const events: Array<{ sessionId: string; event: WorkbenchEventMessage }> = [];
  for (const watch of watches) {
    const session = host.db.getWorkbenchSession(watch.session_id);
    if (!session || session.status === "archived") continue;
    const task = host.db.getTask(watch.task_id);
    if (!task || task.status === "archived") {
      events.push({ sessionId: watch.session_id, event: buildEvent(host.db, watch, task, "closed") });
      continue;
    }
    if (task.status === "awaiting_input") {
      if (!watch.asked) {
        events.push({ sessionId: watch.session_id, event: buildEvent(host.db, watch, task, "needs_input") });
      }
      kept.push({ ...watch, asked: true });
      continue;
    }
    if (ACTIVE_STATUSES.has(task.status) || openTasks.has(task.id)) {
      kept.push({ ...watch, asked: false });
      continue;
    }
    const runs = host.db.listRuns(task.id).filter((run) => run.id > watch.after_run_id);
    events.push({ sessionId: watch.session_id, event: buildEvent(host.db, watch, task, eventCode(task, runs)) });
  }
  if (JSON.stringify(kept) !== JSON.stringify(watches)) {
    saveWatches(host.db, kept);
  }
  for (const { sessionId, event } of events) {
    deliverEvent(host, sessionId, event);
  }
  if (events.length > 0) {
    host.changed(false);
  }
}

export function startWorkbenchMonitor(host: WorkbenchHost): () => void {
  const timer = setInterval(() => {
    try {
      checkWorkbenchWatches(host);
    } catch (err) {
      host.log(`Workbench monitor error: ${errorText(err)}`);
    }
  }, WATCH_INTERVAL_MS);
  return () => clearInterval(timer);
}
