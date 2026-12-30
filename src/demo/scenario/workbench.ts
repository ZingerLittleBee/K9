import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { readDecisionLog } from "../../core/decision-log";
import { TASK_ID_SEPARATOR, hasGitHubItem, parseTaskId } from "../../core/projects";
import { getRunDir, parseRelatedPRs } from "../../core/prompts";
import type {
  RunRecord,
  RunResult,
  TaskRecord,
  TaskStatus,
  WorkbenchEventCode,
  WorkbenchImage,
} from "../../core/types";
import { usageCost } from "../../core/usage";
import { TOOL_OUTPUT_LIMIT, describeInput } from "../../core/workbench";
import { hashHex, sha, type SeedContext, type WorkbenchMessageSeed } from "../context";
import { PROJECTS, SIMULATORS, projectOfRepo, providerByName, repoByKey } from "../world";

type Json = Record<string, unknown>;
type MessageBody = Omit<WorkbenchMessageSeed, "at">;

const TOOL_DETAIL_LIMIT = 2400;
const TITLE_LIMIT = 60;
const CACHE_TTL_MS = 5 * 60_000;
const PROMPT_TOKENS_PROJECT = 17_400;
const PROMPT_TOKENS_UNBOUND = 15_900;
const K9_AGENT_TARGET_USD = 6.02;
const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const MONITORING_NOTE =
  "K9 watches this task and posts a [K9 event] message here when it finishes, fails, stalls or waits for input.";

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

const EVENT_TEXT: Record<WorkbenchEventCode, string> = {
  finished: "finished",
  failed: "failed",
  stalled: "stalled",
  needs_input: "is waiting for input",
  closed: "is no longer tracked",
  action_done: "ran",
  action_failed: "failed",
};

const STATUS_PHRASE: Partial<Record<TaskStatus, string>> = {
  ready_to_merge: "ready to merge",
  took_over_and_fixed: "fixed by K9 and waiting for your review",
  needs_review: "needs your review",
  needs_decision: "needs a decision",
  needs_device: "needs a check on a real device",
  needs_info: "waits on the reporter",
  reproduced: "is reproduced and waits for your go to fix",
  fix_ready_for_pr: "has a fix ready for a PR",
  close_recommended: "is recommended for closing",
  security_blocked: "is security-blocked",
  failed: "failed",
  stalled: "stalled",
  on_hold: "is on hold",
};

const COUNT_WORDS = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"];

interface ToolSeed {
  name: string;
  input: Json;
  ms: number;
  result?: unknown;
  error?: string;
  dispatches?: boolean;
}

interface RoundSeed {
  think: number;
  output: number;
  tools: ToolSeed[];
  preface?: string;
}

interface FinalSeed {
  think: number;
  output: number;
  text: string;
}

interface UsageCall {
  atMs: number;
  session: string;
  project: string | null;
  input: number;
  output: number;
  cacheRead: number;
  cacheWrite: number;
}

interface WatchSeed {
  session_id: string;
  task_id: string;
  tool: string;
  since: string;
  after_run_id: number;
}

interface CiFixTimeline {
  at: (atMs: number) => TaskRecord;
  watch: WatchSeed;
}

function clip(value: string | null | undefined, max: number): string | undefined {
  if (!value) return undefined;
  const trimmed = value.trim();
  if (!trimmed) return undefined;
  return trimmed.length > max ? `${trimmed.slice(0, max)}…` : trimmed;
}

function prune(record: Json): Json {
  const out: Json = {};
  for (const [key, value] of Object.entries(record)) {
    if (value === undefined || value === null || value === "") continue;
    if (Array.isArray(value) && value.length === 0) continue;
    out[key] = value;
  }
  return out;
}

function parseJson<T>(raw: string | null | undefined): T | null {
  if (!raw) return null;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return null;
  }
}

function isRecord(value: unknown): value is Json {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function parseMs(iso: string | null | undefined): number | null {
  if (!iso) return null;
  const ms = Date.parse(iso);
  return Number.isFinite(ms) ? ms : null;
}

function isoOf(ms: number): string {
  return new Date(Math.round(ms)).toISOString();
}

function githubTime(ms: number): string {
  return new Date(Math.floor(ms / 1000) * 1000).toISOString().replace(".000Z", "Z");
}

function xcodeStamp(ms: number): string {
  return new Date(ms).toISOString().replace("T", " ").replace("Z", "");
}

function agoOf(ctx: SeedContext, ms: number): string {
  return `${Math.max(1, ctx.now - Math.round(ms)) / 1000}s`;
}

function tokens(text: string): number {
  return Math.ceil(text.length / 3.6);
}

function short(value: string): string {
  return value.slice(0, 7);
}

function joinList(items: string[]): string {
  if (items.length <= 1) return items.join("");
  return `${items.slice(0, -1).join(", ")} and ${items[items.length - 1]}`;
}

function firstLine(text: string, max: number): string {
  const line =
    text
      .split("\n")
      .map((part) => part.replace(/[*`#>]/g, "").replace(/^\s*[-+]\s+/, "").trim())
      .find(Boolean) ?? "";
  return line.length > max ? `${line.slice(0, max)}…` : line;
}

function sessionId(createdMs: number, label: string): string {
  return `wb-${Math.round(createdMs).toString(36)}${hashHex(`workbench:${label}`, 4)}`;
}

function sanitizeStem(raw: string): string {
  const cleaned = raw
    .replace(/[^a-zA-Z0-9._-]+/g, "-")
    .replace(/-+/g, "-")
    .replace(/^[.-]+|[.-]+$/g, "")
    .slice(0, 48);
  return cleaned || "image";
}

function localStamp(ms: number): string {
  const date = new Date(ms);
  const two = (value: number) => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${two(date.getMonth() + 1)}-${two(date.getDate())} at ${two(date.getHours())}.${two(
    date.getMinutes()
  )}.${two(date.getSeconds())}`;
}

function optionalString(input: Json, key: string): string | undefined {
  const value = input[key];
  return typeof value === "string" && value.trim() ? value.trim() : undefined;
}

function extractResultTaskId(result: unknown): string | undefined {
  if (!isRecord(result)) return undefined;
  if (typeof result.task_id === "string" && result.task_id.trim()) return result.task_id.trim();
  if (isRecord(result.task) && typeof result.task.id === "string" && result.task.id.trim()) {
    return result.task.id.trim();
  }
  if (typeof result.id === "string" && /^(pr|issue|local|eval)-/.test(result.id)) {
    return result.id;
  }
  return undefined;
}

function kindGroup(task: TaskRecord): "pr" | "issue" | "feature_eval" | "local" {
  if (task.kind === "pr") return "pr";
  if (task.kind === "local") return "local";
  if (task.kind === "feature_eval") return "feature_eval";
  return "issue";
}

function labelSuffix(task: TaskRecord): string {
  const key = parseTaskId(task.id).repo_key;
  return key ? ` ${TASK_ID_SEPARATOR}${key}` : "";
}

function taskLabel(task: TaskRecord): string {
  const group = kindGroup(task);
  if (group === "pr") return `PR #${task.number}${labelSuffix(task)}`;
  if (group === "issue") return `Issue #${task.number}${labelSuffix(task)}`;
  if (group === "feature_eval" && task.number > 0) return `Eval #${task.number}${labelSuffix(task)}`;
  return task.id;
}

function proseLabel(task: TaskRecord): string {
  if (task.kind === "feature_eval" && task.number > 0) return `Issue #${task.number}${labelSuffix(task)}`;
  return taskLabel(task);
}

function compactTask(task: TaskRecord): Json {
  const slop = parseJson<{ mustKillCount?: number }>(task.comment_slop_json);
  const relatedPRs = parseRelatedPRs(task.related_prs_json);
  const active = ACTIVE_STATUSES.has(task.status);
  return prune({
    id: task.id,
    repo: task.repo_key ?? undefined,
    ref: labelSuffix(task) ? taskLabel(task) : undefined,
    kind: task.kind,
    number: hasGitHubItem(task) ? task.number : undefined,
    title: task.title,
    status: task.status,
    author: task.author,
    progress: active ? `${task.progress_percent}%` : undefined,
    step: active ? clip(task.progress_step, 160) : undefined,
    hold_reason: task.status === "on_hold" ? clip(task.hold_reason, 200) : undefined,
    archive_reason: task.status === "archived" ? task.archive_reason ?? undefined : undefined,
    archive_note: task.status === "archived" ? clip(task.archive_note, 200) : undefined,
    eval_stage: task.kind === "feature_eval" ? task.eval_stage ?? undefined : undefined,
    eval_recommendation: task.kind === "feature_eval" ? task.eval_recommendation ?? undefined : undefined,
    eval_needs_hands_on_test: task.kind === "feature_eval" && task.eval_needs_hands_on_test === 1 ? true : undefined,
    eval_auto_pr: task.kind === "feature_eval" && task.eval_auto_pr === 1 ? true : undefined,
    related_prs:
      relatedPRs.length > 0
        ? relatedPRs.map((pr) =>
            prune({
              number: pr.number,
              state: pr.state,
              is_draft: pr.is_draft || undefined,
              title: clip(pr.title, 120),
              url: pr.url,
              merged_at: pr.merged_at ?? undefined,
              author: pr.author ?? undefined,
            })
          )
        : undefined,
    verifier: task.verifier_verdict,
    ci: task.ci_status && task.ci_status !== "none" ? task.ci_status : undefined,
    comment_findings: slop?.mustKillCount || undefined,
    unresolved_threads: task.unresolved_threads_count || undefined,
    last_error: clip(task.last_error, 200),
    summary: clip(task.summary, 240),
    updated_at: task.updated_at,
  });
}

function briefTask(task: TaskRecord): Json {
  return prune({
    id: task.id,
    repo: task.repo_key ?? undefined,
    ref: labelSuffix(task) ? taskLabel(task) : undefined,
    title: task.title,
    status: task.status,
    summary: clip(task.summary, 160),
    last_error: BROKEN_STATUSES.has(task.status) ? clip(task.last_error, 200) : undefined,
  });
}

function requireTask(ctx: SeedContext, id: string): TaskRecord {
  const task = ctx.db.getTask(id);
  if (!task) {
    throw new Error(`seedWorkbench needs task ${id}; seed it before the workbench scenario`);
  }
  return task;
}

function readRunJson<T>(taskId: string, fileName: string): T | null {
  const path = join(getRunDir(taskId), fileName);
  if (!existsSync(path)) return null;
  return parseJson<T>(readFileSync(path, "utf8"));
}

function readRexTail(taskId: string, lines: number): string | null {
  const path = join(getRunDir(taskId), "rex-final.log");
  if (!existsSync(path)) return null;
  const all = readFileSync(path, "utf8").replace(/\r/g, "").split("\n").map((line) => line.trimEnd());
  while (all.length > 0 && !all[all.length - 1]) all.pop();
  const tail = all.slice(-lines).join("\n").trim();
  return tail || null;
}

function runStatusAt(run: RunRecord, atMs: number): string {
  const finished = parseMs(run.finished_at);
  if (finished !== null && finished <= atMs) return run.status;
  if (finished === null && run.status !== "running" && run.status !== "pending") return run.status;
  const started = parseMs(run.started_at);
  return started !== null && started <= atMs ? "running" : "pending";
}

function runsBefore(ctx: SeedContext, taskId: string, atMs: number): RunRecord[] {
  return ctx.db.listRuns(taskId).filter((run) => (parseMs(run.created_at) ?? 0) <= atMs);
}

function lastSettledRunId(ctx: SeedContext, taskId: string, atMs: number): number {
  return (
    runsBefore(ctx, taskId, atMs).find((run) => {
      const status = runStatusAt(run, atMs);
      return status !== "pending" && status !== "running";
    })?.id ?? 0
  );
}

function lastTouch(ctx: SeedContext, task: TaskRecord, atMs: number): number {
  const stamps: Array<string | null> = [task.last_activity_at, task.finished_at, task.started_at];
  for (const run of ctx.db.listRuns(task.id)) {
    stamps.push(run.created_at, run.started_at, run.finished_at);
  }
  const past = stamps.map(parseMs).filter((ms): ms is number => ms !== null && ms <= atMs - 1000);
  return past.length > 0 ? Math.max(...past) : atMs - 47 * MINUTE;
}

function viewAt(ctx: SeedContext, base: TaskRecord, atMs: number, over: Partial<TaskRecord> = {}): TaskRecord {
  return { ...base, updated_at: isoOf(lastTouch(ctx, base, atMs)), ...over };
}

function stateAt(ctx: SeedContext, task: TaskRecord, atMs: number): TaskRecord {
  const started = parseMs(task.started_at);
  const finished = parseMs(task.finished_at);
  const queuedStep = task.kind === "pr" ? "Queued for PR verification" : "Queued";
  if (!ACTIVE_STATUSES.has(task.status) && finished !== null && finished > atMs) {
    if (started !== null && started <= atMs) {
      return viewAt(ctx, task, atMs, {
        status: "running",
        progress_percent: 45,
        progress_step: `Launched in Rex (${task.engine || "claude"})`,
        live_activity: null,
        finished_at: null,
      });
    }
    return viewAt(ctx, task, atMs, {
      status: "queued",
      progress_percent: 0,
      progress_step: queuedStep,
      live_activity: null,
      started_at: null,
      finished_at: null,
    });
  }
  if (ACTIVE_STATUSES.has(task.status) && started !== null && started > atMs) {
    return viewAt(ctx, task, atMs, {
      status: "queued",
      progress_percent: 0,
      progress_step: queuedStep,
      live_activity: null,
      started_at: null,
      simulator_udid: null,
    });
  }
  return viewAt(ctx, task, atMs);
}

function detailAt(ctx: SeedContext, base: TaskRecord, atMs: number, over: Partial<TaskRecord> = {}): Json {
  const task = viewAt(ctx, base, atMs, over);
  const repo = task.repo_key ? repoByKey(task.repo_key) : null;
  const slop = parseJson<{
    passed?: boolean;
    mustKillCount?: number;
    findings?: Array<{ file: string; line: number; rule: string; snippet: string }>;
  }>(task.comment_slop_json);
  const interrogate = parseJson<{
    outdated?: boolean;
    summary?: string;
    findings?: Array<{ severity?: string; title: string; file?: string; line?: number; recommendation?: string }>;
  }>(task.interrogate_report_json);
  const followups = parseJson<Array<{ role: string; content: string; status?: string; createdAt?: string }>>(
    task.followup_messages_json
  );
  const checks = parseJson<Array<{ name: string; status: string; conclusion: string | null }>>(task.ci_checks_json);
  return prune({
    ...compactTask(task),
    repository: repo
      ? prune({
          key: repo.key,
          github: repo.slug,
          project: projectOfRepo(repo.key).id,
          role: repo.role,
          platform: repo.platform,
          base_branch: repo.baseBranch,
        })
      : "not configured: the task is inert until its repository is added back in Settings > Projects",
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
    evaluation:
      task.kind === "feature_eval"
        ? prune({
            stage: task.eval_stage,
            recommendation: task.eval_recommendation,
            needs_hands_on_test: task.eval_needs_hands_on_test === 1,
            hands_on_test_plan: clip(task.eval_hands_on_test_plan, 500),
            tested_at: task.eval_tested_at,
            auto_pr: task.eval_auto_pr === 1,
          })
        : undefined,
    archive:
      task.status === "archived" ? prune({ reason: task.archive_reason, note: clip(task.archive_note, 500) }) : undefined,
    linked_pr: task.linked_pr_number ? `PR #${task.linked_pr_number}${labelSuffix(task)}` : undefined,
    related_prs: (() => {
      const prs = parseRelatedPRs(task.related_prs_json);
      return prs.length > 0 ? prs : undefined;
    })(),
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
    decision_brief: parseJson<Json>(task.decision_brief_json) ?? undefined,
    issue_brief: parseJson<Json>(task.issue_brief_json) ?? undefined,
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
          outdated: interrogate.outdated
            ? "covers an earlier commit; the change was updated since, so do not report these findings as open"
            : undefined,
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
    recent_runs: runsBefore(ctx, task.id, atMs)
      .slice(0, 8)
      .map((run) => {
        const finished = parseMs(run.finished_at);
        const settled = finished !== null && finished <= atMs;
        return prune({
          id: run.id,
          kind: run.kind,
          status: runStatusAt(run, atMs),
          by: run.requested_by,
          engine: run.engine,
          verdict: settled ? run.verdict : undefined,
          created_at: run.created_at,
          finished_at: settled ? run.finished_at : undefined,
        });
      }),
    followups: followups
      ?.filter((message) => (parseMs(message.createdAt) ?? 0) <= atMs)
      .slice(-4)
      .map((message) => prune({ role: message.role, status: message.status, text: clip(message.content, 300) })),
    decision_log: readDecisionLog(getRunDir(task.id))
      .filter((entry) => (parseMs(entry.ts) ?? 0) <= atMs)
      .slice(-8)
      .map((entry) => `[${entry.phase}] ${entry.decision}: ${clip(entry.result || entry.why, 200) ?? ""}`),
    pending_drafts: ctx.db
      .listDrafts("pending")
      .filter((draft) => draft.task_id === task.id)
      .map((draft) => ({ id: draft.id, kind: draft.kind, body: clip(draft.body, 400) })),
  });
}

function overviewAt(ctx: SeedContext, atMs: number, tasks: TaskRecord[]): Json {
  const counts: Record<string, Record<string, number>> = {};
  for (const task of tasks) {
    const group = (counts[kindGroup(task)] ??= {});
    group[task.status] = (group[task.status] ?? 0) + 1;
  }
  const openRuns = (task: TaskRecord) =>
    runsBefore(ctx, task.id, atMs)
      .map((run) => ({ run, status: runStatusAt(run, atMs) }))
      .filter((entry) => entry.status === "pending" || entry.status === "running")
      .map((entry) => `${entry.run.kind}:${entry.status}`);
  return prune({
    repositories: PROJECTS.flatMap((project) =>
      project.repos.map((repo) =>
        prune({
          key: repo.key,
          github: repo.slug,
          project: project.id,
          role: repo.role,
          platform: repo.platform,
          open_tasks: tasks.filter((task) => task.repo_key === repo.key).length,
        })
      )
    ),
    polling: "running",
    poll_interval_seconds: 120,
    max_concurrency: 3,
    max_simulators_in_use: 3,
    last_tick_at: isoOf(atMs - 71_000),
    api_provider: "claude",
    coding_engine: "claude",
    task_counts: counts,
    in_progress: tasks
      .filter((task) => ACTIVE_STATUSES.has(task.status))
      .map((task) => ({ ...compactTask(task), open_runs: openRuns(task) })),
    waiting_on_maintainer: tasks.filter((task) => WAITING_STATUSES.has(task.status)).map(briefTask),
    ready_to_merge: tasks.filter((task) => READY_STATUSES.has(task.status)).map(briefTask),
    failed_or_stalled: tasks.filter((task) => BROKEN_STATUSES.has(task.status)).map(briefTask),
    on_hold_count: tasks.filter((task) => task.status === "on_hold").length,
    pending_drafts: ctx.db
      .listDrafts("pending")
      .map((draft) => ({ id: draft.id, task_id: draft.task_id, kind: draft.kind })),
    simulators: SIMULATORS.map((sim) =>
      prune({
        name: sim.name,
        busy_with: tasks.find(
          (task) => task.simulator_udid === sim.udid && (task.status === "running" || task.status === "awaiting_input")
        )?.id,
      })
    ),
    recent_errors: [],
  });
}

function repoFile(repo: string, path: string, totalLines: number, startLine: number, lines: string[]): Json {
  return {
    repo,
    path,
    total_lines: totalLines,
    start_line: startLine,
    end_line: startLine + lines.length - 1,
    truncated: false,
    content: lines.map((line, index) => `${startLine + index}: ${line}`).join("\n"),
  };
}

function wholeFile(repo: string, path: string, lines: string[]): Json {
  const all = [...lines, ""];
  return repoFile(repo, path, all.length, 1, all);
}

function toolPayload(tool: ToolSeed): unknown {
  return tool.dispatches && isRecord(tool.result) ? { ...tool.result, monitoring: MONITORING_NOTE } : tool.result;
}

function toolTokens(tool: ToolSeed): number {
  if (tool.error !== undefined) return tokens(tool.error) + 30;
  const encoded = JSON.stringify(toolPayload(tool)) ?? "";
  return tokens(encoded.length > TOOL_OUTPUT_LIMIT ? encoded.slice(0, TOOL_OUTPUT_LIMIT) : encoded) + 30;
}

function toolMessage(tool: ToolSeed): MessageBody {
  const summary = describeInput(tool.name, tool.input);
  const inputTaskId = optionalString(tool.input, "task_id");
  if (tool.error !== undefined) {
    return {
      role: "tool",
      text: summary ? `${summary} · ${tool.error}` : tool.error,
      tool_name: tool.name,
      tool_ok: false,
      duration_ms: tool.ms,
      ...(inputTaskId ? { task_id: inputTaskId } : {}),
    };
  }
  const payload = toolPayload(tool);
  const taskId = inputTaskId ?? extractResultTaskId(payload);
  const detail = clip(JSON.stringify(payload, null, 2), TOOL_DETAIL_LIMIT);
  return {
    role: "tool",
    text: summary,
    tool_name: tool.name,
    tool_ok: true,
    duration_ms: tool.ms,
    ...(taskId ? { task_id: taskId } : {}),
    ...(detail ? { detail } : {}),
  };
}

function roundSpan(round: RoundSeed): number {
  return Math.round(round.think * 1000) + 4 + Math.max(0, ...round.tools.map((tool) => tool.ms)) + 25;
}

function startBefore(callMs: number, rounds: RoundSeed[], lastThink: number): number {
  return callMs - Math.round(lastThink * 1000) - rounds.reduce((sum, round) => sum + roundSpan(round), 0);
}

class SessionScript {
  readonly messages: WorkbenchMessageSeed[] = [];
  lastMs = 0;
  private context = 0;
  private pending: number;
  private lastCallMs = 0;

  constructor(
    private readonly ctx: SeedContext,
    readonly id: string,
    readonly project: string | null,
    private readonly calls: UsageCall[]
  ) {
    this.pending = project ? PROMPT_TOKENS_PROJECT : PROMPT_TOKENS_UNBOUND;
  }

  private push(atMs: number, body: MessageBody): void {
    this.messages.push({ ...body, at: agoOf(this.ctx, atMs) });
    this.lastMs = Math.max(this.lastMs, atMs);
  }

  user(atMs: number, text: string, options: { taskIds?: string[]; images?: WorkbenchImage[] } = {}): void {
    const taskIds = options.taskIds ?? [];
    const images = options.images ?? [];
    this.push(atMs, {
      role: "user",
      text,
      ...(taskIds.length > 0 ? { task_ids: taskIds } : {}),
      ...(images.length > 0 ? { images } : {}),
    });
    this.pending += tokens(text) + 42 + taskIds.length * 180 + images.length * 1580;
  }

  event(atMs: number, task: TaskRecord, code: WorkbenchEventCode, status: TaskStatus): string {
    const text = `${taskLabel(task)} ${EVENT_TEXT[code]}${code !== "closed" ? ` · ${status}` : ""}`;
    this.push(atMs, { role: "event", text, code, task_id: task.id, task_status: status });
    this.pending += 260 + tokens(JSON.stringify(compactTask({ ...task, status })));
    return text;
  }

  private call(atMs: number, output: number): void {
    const fresh = this.lastCallMs === 0 || atMs - this.lastCallMs > CACHE_TTL_MS;
    const prompt = this.context + this.pending;
    const input = 3 + (Number.parseInt(hashHex(`${this.id}:${atMs}`, 2), 16) % 11);
    this.calls.push({
      atMs,
      session: this.id,
      project: this.project,
      input,
      output,
      cacheRead: fresh ? 0 : this.context,
      cacheWrite: fresh ? prompt : this.pending,
    });
    this.context = prompt + output;
    this.pending = 0;
    this.lastCallMs = atMs;
  }

  round(startMs: number, round: RoundSeed): number {
    const callMs = startMs + Math.round(round.think * 1000);
    this.call(callMs, round.output);
    if (round.preface) {
      this.push(callMs, { role: "assistant", text: round.preface });
    }
    const ends = round.tools
      .map((tool) => ({ tool, endMs: callMs + 4 + tool.ms }))
      .sort((a, b) => a.endMs - b.endMs);
    let endMs = callMs;
    for (const entry of ends) {
      this.push(entry.endMs, toolMessage(entry.tool));
      this.pending += toolTokens(entry.tool);
      endMs = Math.max(endMs, entry.endMs);
    }
    return endMs + 25;
  }

  turn(startMs: number, rounds: RoundSeed[], final: FinalSeed): number {
    let cursor = startMs;
    for (const round of rounds) {
      cursor = this.round(cursor, round);
    }
    const doneMs = cursor + Math.round(final.think * 1000);
    this.call(doneMs, final.output);
    this.push(doneMs, { role: "assistant", text: final.text, duration_ms: doneMs - startMs });
    return doneMs;
  }

  pendingCall(startMs: number, think: number, output: number): number {
    const callMs = startMs + Math.round(think * 1000);
    this.call(callMs, output);
    this.lastMs = Math.max(this.lastMs, callMs);
    return callMs;
  }
}

function busySession(ctx: SeedContext, calls: UsageCall[]): void {
  const pr486 = requireTask(ctx, "pr-486");
  const pr131 = requireTask(ctx, "pr-131@sprout-api");
  const createdMs = ctx.ms("6m14s");
  const firstText = "How close is the DST reminder fix?\npriya wants to cut 3.4.1 today.";
  const script = new SessionScript(ctx, sessionId(createdMs, "dst-reminder-fix"), "sprout", calls);
  script.user(createdMs, firstText, { taskIds: [pr486.id] });

  const progress = Math.max(24, pr486.progress_percent - 9);
  const step = pr486.progress_step?.trim() || "Running WateringScheduleTests on iPhone 17 Pro";
  const tail =
    readRexTail(pr486.id, 30) ??
    [
      "Test Suite 'WateringScheduleTests' started.",
      "Test Case '-[SproutKitTests.WateringScheduleTests testSpringForwardSkipsMissingHour]' started.",
      "Test Case '-[SproutKitTests.WateringScheduleTests testSpringForwardSkipsMissingHour]' passed (0.021 seconds).",
      "Test Case '-[SproutKitTests.WateringScheduleTests testFallBackKeepsOneReminderPerPlantAndDay]' started.",
    ].join("\n");
  const firstCallMs = createdMs + 6900;
  script.turn(
    createdMs,
    [
      {
        think: 6.9,
        output: 980,
        tools: [
          {
            name: "get_task",
            input: { task_id: pr486.id },
            ms: 31,
            result: detailAt(ctx, pr486, firstCallMs, { progress_percent: progress }),
          },
          {
            name: "capture_rex_tail",
            input: { task_id: pr486.id },
            ms: 446,
            result: prune({
              task_id: pr486.id,
              status: pr486.status,
              rex_session_id: pr486.rex_session_id,
              rex_window_id: pr486.rex_window_id,
              rex_label: pr486.rex_session_label,
              has_output: true,
              output: tail,
            }),
          },
        ],
      },
    ],
    {
      think: 15.6,
      output: 2140,
      text: [
        `PR #486 is ${progress}% through QA and nothing is blocked. Current step: ${step}.`,
        "",
        "- The agent reproduced the bug before changing anything: `before-1.png` shows the same watering reminder listed twice after the DST change.",
        "- The Rex tab is in the middle of the test run; the Reminders UI pass and the after screenshot come next.",
        "- No input needed. QA runs on this repository usually take another 10 to 15 minutes from this point.",
        "",
        "If 3.4.1 should include the fix, hold the cut until it reports.",
      ].join("\n"),
    }
  );

  const turnMs = ctx.ms("41s");
  script.user(turnMs, "If it passes, can it ship on its own, or does it have to wait for priya's dedupe in PR #131 @sprout-api?");
  const branch = pr486.branch_name || "k9/pr-486";
  const diffArgs = ["--stat", `origin/main...${branch}`];
  let cursor = script.round(turnMs, {
    think: 8.1,
    output: 760,
    tools: [{ name: "get_task", input: { task_id: pr131.id }, ms: 24, result: detailAt(ctx, pr131, turnMs + 8100) }],
  });
  cursor = script.round(cursor, {
    think: 11.3,
    output: 1180,
    tools: [
      {
        name: "run_git_read",
        input: { repo: "sprout-ios", subcommand: "diff", args: diffArgs },
        ms: 68,
        result: {
          repo: "sprout-ios",
          subcommand: "diff",
          args: diffArgs,
          truncated: false,
          output: [
            " SproutKit/Sources/SproutKit/Reminders/ReminderIdentifier.swift |  41 ++++++",
            " SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift  |  63 +++++----",
            " SproutKit/Tests/SproutKitTests/WateringScheduleTests.swift     | 118 ++++++++++++++++++",
            " Sprout/Features/Reminders/ReminderListView.swift               |   6 +-",
            " 4 files changed, 197 insertions(+), 31 deletions(-)",
            "",
          ].join("\n"),
        },
      },
    ],
  });
  const searchInput = { repo: "sprout-api", path: "internal/reminders", pattern: "UpsertReminderJob" };
  const callMs = script.pendingCall(cursor, 17.6, 1320);
  ctx.workbench({
    id: script.id,
    title: firstLine(firstText, TITLE_LIMIT),
    project: script.project,
    status: "active",
    created: agoOf(ctx, createdMs),
    updated: agoOf(ctx, callMs),
    messages: script.messages,
    activity: {
      phase: "tool",
      toolName: "search_repo",
      detail: describeInput("search_repo", searchInput),
      step: 3,
      started: agoOf(ctx, callMs + 140),
      turnStarted: agoOf(ctx, turnMs),
    },
  });
}

function ciWorkflowRun(
  task: TaskRecord,
  headBranch: string,
  id: number,
  createdMs: number,
  durationSeconds: number,
  conclusion: string,
  headSha: string
): Json {
  return {
    databaseId: id,
    name: "iOS CI",
    workflowName: "iOS CI",
    displayTitle: task.title,
    status: "completed",
    conclusion,
    event: "pull_request",
    headBranch,
    headSha,
    createdAt: githubTime(createdMs),
    updatedAt: githubTime(createdMs + (durationSeconds + 11) * 1000),
    startedAt: githubTime(createdMs),
    url: `https://github.com/fernleaf/sprout-ios/actions/runs/${id}`,
    durationSeconds,
  };
}

function ciJob(
  runId: number,
  id: number,
  name: string,
  startMs: number,
  conclusion: string,
  steps: Array<[string, number, string]>
): { job: Json; endMs: number } {
  let cursor = startMs;
  const rows = steps.map(([stepName, seconds, stepConclusion], index) => {
    const started = cursor;
    cursor += seconds * 1000;
    return {
      number: index + 1,
      name: stepName,
      status: "completed",
      conclusion: stepConclusion,
      startedAt: githubTime(started),
      completedAt: githubTime(cursor),
      durationSeconds: seconds,
    };
  });
  return {
    job: {
      databaseId: id,
      name,
      status: "completed",
      conclusion,
      startedAt: githubTime(startMs),
      completedAt: githubTime(cursor),
      durationSeconds: Math.round((cursor - startMs) / 1000),
      url: `https://github.com/fernleaf/sprout-ios/actions/runs/${runId}/job/${id}`,
      steps: rows,
    },
    endMs: cursor,
  };
}

const PLANT_MODEL_LINES = [
  "import Foundation",
  "import SwiftData",
  "",
  "@Model",
  "public final class Plant {",
  "    @Attribute(.unique) public var id: UUID",
  "    public var name: String",
  "    public var species: String",
  "    public var nickname: String?",
  "    public var room: Room?",
  "    public var acquiredAt: Date",
  "    public var wateringIntervalDays: Int",
  "    public var notes: String",
  "    public var lastWateredAt: Date?",
  "    public var createdAt: Date",
  "    public var editedAt: Date",
  "",
  "    @Relationship(deleteRule: .cascade, inverse: \\PlantPhoto.plant)",
  "    public var photos: [PlantPhoto] = []",
  "",
  "    @Relationship(deleteRule: .cascade, inverse: \\JournalEntry.plant)",
  "    public var journal: [JournalEntry] = []",
  "",
  "    @Relationship(deleteRule: .nullify, inverse: \\Reminder.plant)",
  "    public var reminders: [Reminder] = []",
  "",
  "    public init(",
  "        id: UUID = UUID(),",
  "        name: String,",
  "        species: String,",
  "        room: Room? = nil,",
  "        wateringIntervalDays: Int,",
  "        acquiredAt: Date = .now",
  "    ) {",
  "        self.id = id",
  "        self.name = name",
  "        self.species = species",
  "        self.room = room",
  "        self.wateringIntervalDays = wateringIntervalDays",
  "        self.acquiredAt = acquiredAt",
  "        self.notes = \"\"",
  "        self.createdAt = .now",
  "        self.editedAt = .now",
  "    }",
  "",
  "    public var isOverdue: Bool {",
  "        guard let lastWateredAt else { return true }",
  "        return Calendar.current.dateComponents([.day], from: lastWateredAt, to: .now).day ?? 0 >= wateringIntervalDays",
];

function ciFixSession(ctx: SeedContext, calls: UsageCall[]): CiFixTimeline {
  const pr470 = requireTask(ctx, "pr-470");
  const runsAsc = ctx.db.listRuns(pr470.id).slice().reverse();
  const fixRuns = runsAsc.filter((run) => run.kind === "fix_ci");
  const anchor = fixRuns.find((run) => run.requested_by === "k9_agent") ?? fixRuns[0] ?? null;
  const anchorCreated = (anchor ? parseMs(anchor.created_at) : null) ?? ctx.ms("52m");
  const predecessor = anchor
    ? runsAsc.filter((run) => run.id < anchor.id).pop() ?? null
    : runsAsc[runsAsc.length - 1] ?? null;
  const later = anchor ? fixRuns.filter((run) => run.id > anchor.id) : [];
  const roundOne = anchor && anchor.status !== "running" && anchor.status !== "pending" && later.length > 0 ? anchor : null;
  const roundTwo = roundOne ? later[later.length - 1] : null;

  const anchorRequest = parseJson<Json>(anchor?.request_json) ?? {};
  const defaultRun = runsAsc.filter((run) => run.kind === "default" && (!anchor || run.id < anchor.id)).pop() ?? null;
  const defaultResult = parseJson<RunResult>(defaultRun?.result_json);
  const requestedPrior =
    typeof anchorRequest.prior_status === "string" && !ACTIVE_STATUSES.has(anchorRequest.prior_status as TaskStatus)
      ? (anchorRequest.prior_status as TaskStatus)
      : null;
  const priorStatus: TaskStatus =
    requestedPrior ?? (defaultResult?.status && defaultResult.status !== "failed" ? defaultResult.status : "needs_review");
  const priorSummary =
    (typeof anchorRequest.prior_summary === "string" && anchorRequest.prior_summary.trim()) ||
    defaultResult?.summary ||
    pr470.summary;
  const headRef = pr470.head_ref_name || "fix/delete-plant-pending-reminders";
  const headBefore =
    predecessor?.head_sha || defaultRun?.head_sha || (roundOne ? sha("pr-470-before-ci-fix") : pr470.head_sha) || sha("pr-470-head");
  const engine = anchor?.engine || pr470.engine || "agy";
  const priorView: Partial<TaskRecord> = {
    status: priorStatus,
    progress_percent: 100,
    progress_step: `Finished (${priorStatus})`,
    live_activity: null,
    summary: priorSummary,
    ci_status: "failing",
    ci_fix_loop_active: 0,
    ci_fix_attempt: 0,
    head_sha: headBefore,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    started_at: defaultRun?.started_at ?? pr470.started_at,
    finished_at: defaultRun?.finished_at ?? null,
    engine: defaultRun?.engine ?? pr470.engine,
  };

  const ciRunId = 13418734211;
  const ciCreated = anchorCreated - 2 * HOUR - 6 * MINUTE;
  const build = ciJob(ciRunId, 37719550231, "Build", ciCreated + 6000, "success", [
    ["Set up job", 2, "success"],
    ["Checkout", 4, "success"],
    ["Select Xcode 26.2", 1, "success"],
    ["Restore DerivedData cache", 21, "success"],
    ["Build Sprout (iPhone 17)", 371, "success"],
    ["Save DerivedData cache", 6, "success"],
    ["Complete job", 1, "success"],
  ]);
  const lint = ciJob(ciRunId, 37719550274, "SwiftLint", ciCreated + 7000, "success", [
    ["Set up job", 2, "success"],
    ["Checkout", 3, "success"],
    ["make lint", 31, "success"],
    ["Complete job", 1, "success"],
  ]);
  const unit = ciJob(ciRunId, 37719687410, "Unit Tests", build.endMs + 5000, "success", [
    ["Set up job", 2, "success"],
    ["Checkout", 4, "success"],
    ["Select Xcode 26.2", 1, "success"],
    ["Restore DerivedData cache", 19, "success"],
    ["make test", 312, "success"],
    ["Upload xcresult", 9, "success"],
    ["Complete job", 1, "success"],
  ]);
  const ui = ciJob(ciRunId, 37719687433, "UI Tests (iPhone 17)", build.endMs + 5000, "failure", [
    ["Set up job", 2, "success"],
    ["Checkout", 4, "success"],
    ["Select Xcode 26.2", 1, "success"],
    ["Restore DerivedData cache", 20, "success"],
    ["Boot iPhone 17 simulator", 48, "success"],
    ["make ui-test DEVICE=\"iPhone 17\"", 903, "failure"],
    ["Upload xcresult", 14, "success"],
    ["Complete job", 1, "success"],
  ]);
  const ciDuration = Math.round((Math.max(build.endMs, lint.endMs, unit.endMs, ui.endMs) - (ciCreated + 6000)) / 1000);
  const latestRun = ciWorkflowRun(pr470, headRef, ciRunId, ciCreated, ciDuration, "failure", headBefore);
  const logTime = (offsetSeconds: number) =>
    new Date(ui.endMs - 30_000 - offsetSeconds * 1000).toISOString().replace("Z", "1234Z");
  const failedLog = [
    [96, "Test Case '-[SproutUITests.PlantDeletionUITests testDeletePlantWithPendingReminders]' started."],
    [95, `    t =     0.00s Start Test at ${xcodeStamp(ui.endMs - 30_000 - 95_000)}`],
    [91, "    t =     4.21s Tap \"Monstera Deliciosa\" Cell"],
    [89, "    t =     6.02s Tap \"Delete Plant\" Button"],
    [88, "    t =     6.71s Tap \"Delete\" Button"],
    [87, "    t =     7.33s Tap \"Today\" Button"],
    [86, "    t =     7.94s Get number of matches for: Descendants matching type Cell matching identifier 'reminder-row'"],
    [
      86,
      "/Users/runner/work/sprout-ios/sprout-ios/SproutUITests/PlantDeletionUITests.swift:58: error: -[SproutUITests.PlantDeletionUITests testDeletePlantWithPendingReminders] : XCTAssertEqual failed: (\"1\") is not equal to (\"0\") - Today should not list reminders for a deleted plant",
    ],
    [85, "Test Case '-[SproutUITests.PlantDeletionUITests testDeletePlantWithPendingReminders]' failed (9.442 seconds)."],
    [41, `Test Suite 'SproutUITests.xctest' failed at ${xcodeStamp(ui.endMs - 30_000 - 41_000)}.`],
    [41, "\t Executed 38 tests, with 1 failure (0 unexpected) in 412.118 (412.904) seconds"],
    [33, "** TEST FAILED **"],
    [32, "make: *** [ui-test] Error 65"],
    [31, "##[error]Process completed with exit code 2."],
  ]
    .map(([offset, line]) => `UI Tests (iPhone 17)\tmake ui-test DEVICE="iPhone 17"\t${logTime(Number(offset))} ${line}`)
    .join("\n");

  const guidance =
    "UI Tests (iPhone 17) fails in PlantDeletionUITests.testDeletePlantWithPendingReminders (PlantDeletionUITests.swift:58): Today still lists a reminder after the plant is deleted. Plant.reminders uses deleteRule .nullify, so Reminder rows survive with plant == nil. Delete the plant's reminders in PlantStore.delete(_:) before deleting the plant instead of changing the delete rule, which would need a SwiftData schema migration. Run make ui-test ONLY_TESTING=SproutUITests/PlantDeletionUITests on iPhone 17 and make test before committing.";
  const fixInput = { task_id: pr470.id, guidance };
  const fixToolMs = 5210;
  const fixToolStart = anchorCreated - 3650;
  const fixEnd = fixToolStart + fixToolMs;
  const queuedView = viewAt(ctx, pr470, fixEnd, {
    ...priorView,
    status: "queued",
    progress_percent: 0,
    progress_step: "Queued for CI fix (round 1/5)",
    summary: "CI auto-fix round 1/5",
    ci_fix_loop_active: 1,
    ci_fix_attempt: 1,
    ci_fix_max_attempts: 5,
    finished_at: null,
    engine,
    updated_at: isoOf(fixEnd - 40),
  });

  const rounds: RoundSeed[] = [
    {
      think: 5.4,
      output: 690,
      preface: "Checking the task and its latest CI run first.",
      tools: [{ name: "get_task", input: { task_id: pr470.id }, ms: 33, result: null }],
    },
    {
      think: 6.3,
      output: 820,
      tools: [
        {
          name: "list_ci_runs",
          input: { repo: "sprout-ios", branch: headRef, limit: 5 },
          ms: 2140,
          result: {
            repo: "sprout-ios",
            github: "fernleaf/sprout-ios",
            count: 3,
            runs: [
              latestRun,
              ciWorkflowRun(
                pr470,
                headRef,
                13412207790,
                ciCreated - 19 * HOUR - 22 * MINUTE,
                1497,
                "failure",
                sha("pr-470-push-2")
              ),
              ciWorkflowRun(
                pr470,
                headRef,
                13411873005,
                ciCreated - 19 * HOUR - 51 * MINUTE,
                214,
                "cancelled",
                sha("pr-470-push-1")
              ),
            ],
          },
        },
      ],
    },
    {
      think: 7.1,
      output: 910,
      tools: [
        {
          name: "get_ci_run_details",
          input: { repo: "sprout-ios", run_id: ciRunId, include_failed_logs: true },
          ms: 3870,
          result: { ...latestRun, jobs: [build.job, lint.job, unit.job, ui.job], failedLogs: failedLog },
        },
      ],
    },
    {
      think: 9.8,
      output: 1240,
      tools: [
        {
          name: "read_repo_file",
          input: {
            repo: "sprout-ios",
            path: "SproutKit/Sources/SproutKit/Models/Plant.swift",
            start_line: 1,
            end_line: 48,
          },
          ms: 11,
          result: repoFile("sprout-ios", "SproutKit/Sources/SproutKit/Models/Plant.swift", 86, 1, PLANT_MODEL_LINES.slice(0, 48)),
        },
      ],
    },
  ];
  const fixRound: RoundSeed = {
    think: 13.6,
    output: 1530,
    tools: [{ name: "fix_pr_ci", input: fixInput, ms: fixToolMs, result: compactTask(queuedView), dispatches: true }],
  };
  const userMs = startBefore(fixToolStart - 4, rounds, fixRound.think);
  rounds[0].tools[0].result = detailAt(ctx, pr470, userMs + 5400, priorView);

  const firstText =
    "PR #470 is red again on UI Tests (iPhone 17).\nFind out why and get it fixed, sokafor is out until Monday.";
  const script = new SessionScript(ctx, sessionId(userMs, "pr-470-ci"), "sprout", calls);
  script.user(userMs, firstText, { taskIds: [pr470.id] });
  let cursor = userMs;
  for (const round of rounds) {
    cursor = script.round(cursor, round);
  }
  cursor = script.round(cursor, fixRound);
  const firstReplyEnd = script.turn(cursor, [], {
    think: 14.9,
    output: 2380,
    text: [
      `Started CI fix round 1/5 on PR #470 with ${engine}. K9 pushes the agent's commit and re-checks CI after each round; I'll report back when it finishes.`,
      "",
      "Why it is red:",
      `- \`UI Tests (iPhone 17)\` fails in run ${ciRunId} at \`PlantDeletionUITests.swift:58\`: after deleting Monstera Deliciosa, Today still lists one reminder.`,
      "- The crash fix cancels the pending notification requests, but `Plant.reminders` is declared with `deleteRule: .nullify` (`SproutKit/Sources/SproutKit/Models/Plant.swift:24`), so the `Reminder` rows survive with `plant == nil` and Today keeps rendering them.",
      "- `Build`, `Unit Tests` and `SwiftLint` pass. The unit tests only assert on pending notification requests, which is why they miss it.",
      "",
      "I asked the agent to delete the reminders in `PlantStore.delete(_:)` instead of changing the delete rule, which would need a SwiftData schema migration.",
    ].join("\n"),
  });
  if (anchor?.requested_by !== "k9_agent") {
    ctx.log(agoOf(ctx, fixToolStart), `Workbench agent: fix_pr_ci ${describeInput("fix_pr_ci", fixInput)}`);
  }

  let watch: WatchSeed = {
    session_id: script.id,
    task_id: pr470.id,
    tool: "fix_pr_ci",
    since: isoOf(fixEnd - 2),
    after_run_id: predecessor?.id ?? 0,
  };
  let roundOneEnd = Number.POSITIVE_INFINITY;
  let roundTwoCreated = Number.POSITIVE_INFINITY;
  let roundOneStatus: TaskStatus = "took_over_and_fixed";

  if (roundOne && roundTwo) {
    const roundOneResult = parseJson<RunResult>(roundOne.result_json);
    roundOneStatus =
      roundOneResult?.status && roundOneResult.status !== "failed" ? roundOneResult.status : "took_over_and_fixed";
    roundTwoCreated = parseMs(roundTwo.created_at) ?? ctx.ms("20m");
    roundOneEnd = parseMs(roundOne.finished_at) ?? Math.max(firstReplyEnd + 15 * MINUTE, roundTwoCreated - 25 * MINUTE);
    const eventMs = Math.max(firstReplyEnd + 60_000, Math.min(roundOneEnd + 41_000, roundTwoCreated - 45_000));
    const code: WorkbenchEventCode = roundOne.status === "failed" ? "failed" : "finished";
    const eventText = script.event(eventMs, pr470, code, roundOneStatus);
    ctx.log(agoOf(ctx, eventMs), `Workbench agent: ${eventText}`);
    const pushed = roundTwo.head_sha || pr470.head_sha || sha("pr-470-ci-round-1");
    const roundOneSummary = clip((roundOneResult?.fix_summary || roundOneResult?.summary || "").replace(/\s+/g, " "), 320);
    const eventReplyEnd = script.turn(eventMs + 240, [], {
      think: 9.6,
      output: 1260,
      text: [
        `Round 1 on PR #470 ${code === "failed" ? "failed" : "finished"} and K9 pushed \`${short(pushed)}\` to \`${headRef}\`.`,
        "",
        roundOneSummary
          ? `- ${roundOneSummary}`
          : "- The agent deletes the plant's reminders in `PlantStore.delete(_:)` before the plant and reran `PlantDeletionUITests` on iPhone 17 locally.",
        "- GitHub CI is running on the new head. If `UI Tests (iPhone 17)` fails again, the fix loop starts round 2 by itself (5 rounds at most).",
        "",
        "Nothing for you to do until CI reports.",
      ].join("\n"),
    });

    let askMs = Math.min(roundTwoCreated + 80_000, ctx.now - 150_000);
    askMs = Math.max(askMs, roundTwoCreated + 5000, eventReplyEnd + 30_000);
    askMs = Math.min(askMs, ctx.now - 30_000);
    script.user(askMs, "UI Tests failed again on that push and round 2 just started. Keep an eye on it and tell me when it's done.");
    const attempt = pr470.ci_fix_attempt || 2;
    const maxAttempts = pr470.ci_fix_max_attempts || 5;
    const nowProgress = Math.max(5, pr470.progress_percent - (ctx.now - askMs > 10 * MINUTE ? 12 : 4));
    const roundTwoView: Partial<TaskRecord> = { progress_percent: nowProgress };
    let turnCursor = script.round(askMs, {
      think: 5.2,
      output: 610,
      tools: [
        {
          name: "get_task",
          input: { task_id: pr470.id },
          ms: 27,
          result: detailAt(ctx, pr470, askMs + 5200, roundTwoView),
        },
      ],
    });
    const watchCallMs = turnCursor + 4400;
    turnCursor = script.round(turnCursor, {
      think: 4.4,
      output: 380,
      tools: [
        {
          name: "watch_task",
          input: { task_id: pr470.id },
          ms: 6,
          result: { monitoring: true, task: compactTask(viewAt(ctx, pr470, watchCallMs, roundTwoView)) },
        },
      ],
    });
    const step = pr470.progress_step?.trim() || `CI auto-fix round ${attempt}/${maxAttempts}`;
    const live = clip(pr470.live_activity?.replace(/\s+/g, " "), 200);
    script.turn(turnCursor, [], {
      think: 6.8,
      output: 940,
      text: [
        `Watching PR #470. Round ${attempt}/${maxAttempts} is running on ${pr470.engine || engine} (${nowProgress}%, ${step}).`,
        "",
        ...(live ? [`- Latest from the agent: ${live}`] : []),
        "- When it commits, K9 pushes and waits for CI again. I'll report back when the round finishes, fails or needs input.",
      ].join("\n"),
    });
    watch = {
      session_id: script.id,
      task_id: pr470.id,
      tool: "watch_task",
      since: isoOf(watchCallMs + 8),
      after_run_id: lastSettledRunId(ctx, pr470.id, watchCallMs),
    };
  }

  ctx.workbench({
    id: script.id,
    title: firstLine(firstText, TITLE_LIMIT),
    project: script.project,
    status: "active",
    created: agoOf(ctx, userMs),
    updated: agoOf(ctx, script.lastMs),
    messages: script.messages,
  });

  const dispatchMs = fixEnd;
  return {
    watch,
    at: (atMs: number) => {
      if (atMs < dispatchMs) return viewAt(ctx, pr470, atMs, priorView);
      if (roundOne && atMs < roundOneEnd) {
        return viewAt(ctx, pr470, atMs, {
          ...priorView,
          status: "running",
          progress_percent: 40,
          progress_step: "CI auto-fix round 1/5",
          summary: "CI auto-fix round 1/5",
          ci_fix_loop_active: 1,
          ci_fix_attempt: 1,
          finished_at: null,
          engine,
        });
      }
      if (roundOne && atMs < roundTwoCreated) {
        return viewAt(ctx, pr470, atMs, {
          status: roundOneStatus,
          progress_percent: 100,
          progress_step: `Finished (${roundOneStatus})`,
          live_activity: null,
          ci_status: "pending",
          ci_fix_attempt: 1,
        });
      }
      return stateAt(ctx, pr470, atMs);
    },
  };
}

const PLANT_ROW_LINES = [
  "import SwiftUI",
  "import SproutKit",
  "",
  "struct PlantRowView: View {",
  "    let plant: Plant",
  "    let nextWatering: Date?",
  "",
  "    var body: some View {",
  "        HStack(spacing: 12) {",
  "            PlantThumbnail(photo: plant.coverPhoto)",
  "                .frame(width: 56, height: 56)",
  "                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))",
  "",
  "            VStack(alignment: .leading, spacing: 2) {",
  "                Text(plant.name)",
  "                    .font(.headline)",
  "                HStack(spacing: 4) {",
  "                    Image(systemName: plant.room?.symbolName ?? \"house\")",
  "                    Text(plant.room?.name ?? String(localized: \"No room\"))",
  "                }",
  "                .font(.subheadline)",
  "                .foregroundStyle(.secondary)",
  "            }",
  "",
  "            Spacer(minLength: 8)",
  "",
  "            if let nextWatering {",
  "                WaterDueBadge(date: nextWatering, isOverdue: plant.isOverdue)",
  "            }",
  "        }",
  "        .padding(.vertical, 6)",
  "        .contentShape(Rectangle())",
  "    }",
  "}",
  "",
  "struct WaterDueBadge: View {",
  "    let date: Date",
  "    let isOverdue: Bool",
  "",
  "    var body: some View {",
  "        HStack(spacing: 3) {",
  "            Image(systemName: isOverdue ? \"drop.triangle.fill\" : \"drop.fill\")",
  "            Text(date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))",
  "        }",
  "        .font(.caption.weight(.semibold))",
  "        .foregroundStyle(isOverdue ? .orange : .teal)",
  "        .padding(.horizontal, 8)",
  "        .padding(.vertical, 4)",
  "        .background(.thinMaterial, in: Capsule())",
  "    }",
  "}",
];

const TODAY_ROW_LINES = [
  "import SwiftUI",
  "import SproutKit",
  "",
  "struct TodayReminderRow: View {",
  "    let reminder: Reminder",
  "    let onDone: () -> Void",
  "",
  "    var body: some View {",
  "        HStack(spacing: 12) {",
  "            PlantThumbnail(photo: reminder.plant?.coverPhoto)",
  "                .frame(width: 44, height: 44)",
  "                .clipShape(Circle())",
  "",
  "            VStack(alignment: .leading, spacing: 2) {",
  "                Text(reminder.plant?.name ?? String(localized: \"Plant\"))",
  "                    .font(.body.weight(.semibold))",
  "                Label(reminder.kind.title, systemImage: reminder.kind.symbolName)",
  "                    .font(.subheadline)",
  "                    .foregroundStyle(.secondary)",
  "            }",
  "",
  "            Spacer(minLength: 8)",
  "",
  "            Text(reminder.dueAt, style: .time)",
  "                .font(.subheadline.monospacedDigit())",
  "                .foregroundStyle(.secondary)",
  "",
  "            Button(action: onDone) {",
  "                Image(systemName: \"checkmark.circle\")",
  "                    .font(.title3)",
  "            }",
  "            .buttonStyle(.borderless)",
  "        }",
  "        .padding(.vertical, 4)",
  "    }",
  "}",
];

function adhocReport(task: TaskRecord, status: TaskStatus, result: RunResult | null, branch: string): string {
  const lines = [`${task.id} finished: ${STATUS_PHRASE[status] ?? status}.`, ""];
  const summary = clip(result?.summary?.replace(/\s+/g, " "), 420);
  if (summary) lines.push(summary, "");
  for (const fix of (result?.fixes_applied_by_agent ?? []).slice(0, 4)) {
    const text = clip(fix.replace(/\s+/g, " "), 220);
    if (text) lines.push(`- ${text}`);
  }
  const checks = result?.checks ?? [];
  if (checks.length > 0) {
    const failed = checks.filter((check) => !check.passed);
    lines.push(
      `- Checks: ${checks.length - failed.length}/${checks.length} passed${
        failed.length > 0 ? ` (failed: ${failed.map((check) => check.name).join(", ")})` : ""
      }.`
    );
  }
  const commit = result?.local_commit_sha || result?.fix_commit;
  lines.push(
    `- ${commit ? `Committed \`${short(commit)}\` on \`${branch}\`` : `The changes are on \`${branch}\``}; nothing is pushed.`
  );
  const hasShots = (result?.screenshot_pairs?.length ?? 0) > 0 || (result?.screenshots?.length ?? 0) > 0;
  lines.push(
    "",
    hasShots
      ? "Next: compare the before and after screenshots in the task, then use Create PR when the labels read right to you."
      : "Next: read the diff in the task, then use Create PR when the labels read right to you."
  );
  return lines.join("\n");
}

function voiceOverSession(ctx: SeedContext, calls: UsageCall[]): void {
  const adhoc = requireTask(ctx, "local-adhoc-audit-voiceover-labels-4");
  const runsAsc = ctx.db.listRuns(adhoc.id).slice().reverse();
  const dispatchRun = runsAsc.find((run) => run.requested_by === "k9_agent") ?? runsAsc[0] ?? null;
  const runCreated = (dispatchRun ? parseMs(dispatchRun.created_at) : null) ?? ctx.ms("1d2h");
  const runStarted = (dispatchRun ? parseMs(dispatchRun.started_at) : null) ?? runCreated + 1400;
  const runFinished =
    (dispatchRun ? parseMs(dispatchRun.finished_at) : null) ?? parseMs(adhoc.finished_at) ?? runStarted + 31 * MINUTE;
  const spec = readRunJson<{ needSimulator?: boolean }>(adhoc.id, "adhoc-spec.json");
  const needSimulator = spec?.needSimulator !== false;
  const result = parseJson<RunResult>(dispatchRun?.result_json) ?? readRunJson<RunResult>(adhoc.id, "result.json");
  const finalStatus = (result?.status ?? adhoc.status) as TaskStatus;
  const engine = dispatchRun?.engine || adhoc.engine || "claude";
  const branch = adhoc.branch_name || "k9/adhoc-audit-voiceover-labels-4";
  const worktree = adhoc.worktree_path || ctx.worktree("sprout-ios", "adhoc-audit-voiceover-labels-4");

  const dispatchToolMs = Math.min(15_000, Math.max(5200, runStarted - runCreated + 5950));
  const dispatchStart = runCreated - 5600;
  const dispatchEnd = dispatchStart + dispatchToolMs;
  const stepLabel = `Ad-hoc task in Rex (${engine})`;
  const instructions = [
    "Audit and fix VoiceOver on the Garden plant list (Sprout/Features/Home).",
    "",
    "Each PlantRowView row currently reads as separate stops: thumbnail, plant name, room symbol, room name and WaterDueBadge (\"drop fill, in 2 days\"). Make each row one accessibility element whose label reads like \"Monstera Deliciosa, Living room, water in 2 days\" (\"water overdue\" when isOverdue), keep the row tap as the default action and hide decorative symbols. Give the room section headers the header trait.",
    "",
    "Check every other element on the Garden tab (Add plant, empty state, section headers) with the Accessibility Inspector on the simulator and fix labels where needed. Add a UI test in SproutUITests that asserts the label of the first plant row, and capture before and after screenshots of the Garden tab.",
  ].join("\n");

  const rounds: RoundSeed[] = [
    {
      think: 6.2,
      output: 840,
      tools: [
        {
          name: "search_repo",
          input: { repo: "sprout-ios", path: "Sprout/Features/Home", pattern: "accessibility(Label|Hint|Element)" },
          ms: 188,
          result: {
            repo: "sprout-ios",
            pattern: "accessibility(Label|Hint|Element)",
            path: "Sprout/Features/Home",
            matches: [
              "Sprout/Features/Home/HomeView.swift:64:                .accessibilityLabel(\"Add plant\")",
              "Sprout/Features/Home/HomeView.swift:65:                .accessibilityHint(\"Opens the plant picker\")",
              "Sprout/Features/Home/EmptyGardenView.swift:19:            .accessibilityElement(children: .combine)",
            ],
            total_shown: 3,
            truncated: false,
          },
        },
      ],
    },
    {
      think: 7.4,
      output: 690,
      tools: [
        {
          name: "read_repo_file",
          input: { repo: "sprout-ios", path: "Sprout/Features/Home/PlantRowView.swift" },
          ms: 9,
          result: wholeFile("sprout-ios", "Sprout/Features/Home/PlantRowView.swift", PLANT_ROW_LINES),
        },
      ],
    },
  ];
  const dispatchRound: RoundSeed = {
    think: 12.8,
    output: 1690,
    tools: [],
  };
  const userMs = startBefore(dispatchStart - 4, rounds, dispatchRound.think);
  const createdMs = userMs;
  const id = sessionId(createdMs, "voiceover-garden");
  const shotMs = userMs - 3 * MINUTE - 12_000;
  const shotName = `Simulator Screenshot - iPhone 17 Pro - ${localStamp(shotMs)}.png`;
  const storedName = `${Math.round(userMs - 900).toString(36)}-${hashHex("workbench:voiceover-shot", 6)}-${sanitizeStem(
    shotName.replace(/\.png$/, "")
  )}.png`;
  const image: WorkbenchImage = { ...ctx.workbenchImage(id, storedName, "home.png"), name: shotName };

  const dispatchInput: Json = {
    title: adhoc.title,
    instructions,
    need_simulator: needSimulator,
    image_paths: [image.path],
    repo: "sprout-ios",
  };
  const runningView = viewAt(ctx, adhoc, dispatchEnd, {
    status: "running",
    progress_percent: 5,
    progress_step: stepLabel,
    summary: stepLabel,
    live_activity: "Initializing agent session...",
    verifier_verdict: null,
    ci_status: null,
    comment_slop_json: null,
    last_error: null,
    engine,
    updated_at: isoOf(runStarted),
  });
  dispatchRound.tools.push({
    name: "dispatch_adhoc",
    input: dispatchInput,
    ms: dispatchToolMs,
    result: { branch, worktree_path: worktree, task: compactTask(runningView) },
    dispatches: true,
  });

  const firstText = [
    "VoiceOver on the Garden list is a mess, see screenshot.",
    "Each plant row reads as five stops: the photo, the name, the room icon, the room, then \"drop fill, in 2 days\". It should be one element per plant with the watering state in the label. Can you get an agent to audit the plant list labels and fix them? Use the simulator so it can check with the Accessibility Inspector.",
  ].join("\n");
  const script = new SessionScript(ctx, id, "sprout", calls);
  script.user(userMs, firstText, { images: [image] });
  let cursor = userMs;
  for (const round of rounds) {
    cursor = script.round(cursor, round);
  }
  cursor = script.round(cursor, dispatchRound);
  const replyEnd = script.turn(cursor, [], {
    think: 6.1,
    output: 1120,
    text: [
      `Dispatched ${adhoc.id} on \`${branch}\` with ${engine}${needSimulator ? " and an iPhone simulator" : ""}; it has your screenshot. I'll report back when it finishes.`,
      "",
      "What I pointed it at:",
      "- `PlantRowView` (`Sprout/Features/Home/PlantRowView.swift`) has no accessibility modifiers, so the thumbnail, name, room symbol, room name and `WaterDueBadge` are five separate stops.",
      "- The only labels under `Sprout/Features/Home` are on the Add plant button and the empty state.",
      "- Target: one element per row that reads like \"Monstera Deliciosa, Living room, water in 2 days\", the tap staying the default action, plus a UI test for the first row's label.",
    ].join("\n"),
  });
  if (dispatchRun?.requested_by !== "k9_agent") {
    ctx.log(agoOf(ctx, dispatchStart), `Workbench agent: dispatch_adhoc ${describeInput("dispatch_adhoc", dispatchInput)}`);
  }

  const eventMs = Math.min(Math.max(runFinished + 37_000, replyEnd + 60_000), ctx.now - 90_000);
  const code: WorkbenchEventCode = dispatchRun?.status === "failed" ? "failed" : "finished";
  const eventText = script.event(eventMs, adhoc, code, finalStatus);
  ctx.log(agoOf(ctx, eventMs), `Workbench agent: ${eventText}`);
  const reportEnd = script.turn(eventMs + 260, [], {
    think: 11.4,
    output: 1640,
    text: adhocReport(adhoc, finalStatus, result, branch),
  });

  const followMs = reportEnd + 4 * MINUTE + 10_000;
  if (followMs < ctx.now - 2 * MINUTE) {
    script.user(followMs, "Does the Today list have the same problem?");
    script.turn(
      followMs,
      [
        {
          think: 5.9,
          output: 620,
          tools: [
            {
              name: "search_repo",
              input: { repo: "sprout-ios", path: "Sprout/Features/Today", pattern: "accessibility" },
              ms: 143,
              result: {
                repo: "sprout-ios",
                pattern: "accessibility",
                path: "Sprout/Features/Today",
                matches: [],
                total_shown: 0,
                truncated: false,
              },
            },
          ],
        },
        {
          think: 6.6,
          output: 540,
          tools: [
            {
              name: "read_repo_file",
              input: { repo: "sprout-ios", path: "Sprout/Features/Today/TodayReminderRow.swift" },
              ms: 8,
              result: wholeFile("sprout-ios", "Sprout/Features/Today/TodayReminderRow.swift", TODAY_ROW_LINES),
            },
          ],
        },
      ],
      {
        think: 14.2,
        output: 1830,
        text: [
          "Yes, and it is a little worse there.",
          "",
          "- `Sprout/Features/Today` has no accessibility modifiers at all, so `TodayReminderRow` reads the thumbnail, plant name, reminder label and due time as separate stops.",
          "- The Done control is an icon-only button (`Image(systemName: \"checkmark.circle\")`, `TodayReminderRow.swift:29`), which VoiceOver announces as \"checkmark circle, button\".",
          "- Because of that button a plain `.accessibilityElement(children: .combine)` would swallow the action. The row needs `.accessibilityElement(children: .ignore)` with a composed label and `.accessibilityAction(named: \"Mark as done\", onDone)`.",
          "",
          "Want me to dispatch the same audit for the Today tab?",
        ].join("\n"),
      }
    );
  }

  ctx.workbench({
    id,
    title: firstLine(firstText, TITLE_LIMIT),
    project: script.project,
    status: "active",
    created: agoOf(ctx, createdMs),
    updated: agoOf(ctx, script.lastMs),
    messages: script.messages,
  });
}

function morningAnswer(ctx: SeedContext, states: TaskRecord[]): string {
  const byId = new Map(states.map((task) => [task.id, task]));
  const items: string[] = [];
  const used = new Set<string>();
  const add = (id: string, statuses: TaskStatus[], text: (task: TaskRecord) => string) => {
    const task = byId.get(id);
    if (task && statuses.includes(task.status)) {
      items.push(text(task));
      used.add(id);
    }
  };
  add(
    "pr-485",
    ["awaiting_input"],
    () =>
      "**PR #485** is waiting for input in its Rex tab: the Lock Screen widget agent asks whether to raise the widget extension's deployment target. Answer it there."
  );
  add(
    "pr-473",
    ["security_blocked"],
    () =>
      "**PR #473** is security-blocked: rkapoor's signing change edits `.github/workflows/release.yml` and `fastlane/Fastfile`, so K9 stopped before running anything."
  );
  add(
    "pr-56@fernleaf-web",
    ["needs_decision"],
    () =>
      "**PR #56 @fernleaf-web** needs a decision: kai-dev's first contribution fixes the hero layout shift but also changes the analytics snippet."
  );
  const pr470 = byId.get("pr-470");
  if (pr470 && pr470.ci_status === "failing" && !ACTIVE_STATUSES.has(pr470.status)) {
    items.push("**PR #470** passed QA, but `UI Tests (iPhone 17)` is failing on GitHub.");
    used.add(pr470.id);
  }
  add(
    "pr-479",
    ["needs_review"],
    () =>
      "**PR #479** failed verification: back-swipe from Notifications pops two levels on iPad. A comment for priya-n is drafted and waits for your approval."
  );
  add("pr-129@sprout-api", ["needs_review"], (task) => {
    const threads = task.unresolved_threads_count || 2;
    return `**PR #129 @sprout-api** has changes requested and ${threads} unresolved review thread${threads === 1 ? "" : "s"}.`;
  });

  const ready = states
    .filter((task) => READY_STATUSES.has(task.status) && !used.has(task.id))
    .map((task) => `${proseLabel(task)}${task.auto_merge_method ? " (auto-merge armed)" : ""}`);
  const others = states
    .filter((task) => WAITING_STATUSES.has(task.status) && !used.has(task.id))
    .map((task) => `${proseLabel(task)} ${STATUS_PHRASE[task.status] ?? task.status}`);
  const draftTasks = [...new Set(ctx.db.listDrafts("pending").map((draft) => draft.task_id))]
    .map((taskId) => byId.get(taskId))
    .filter((task): task is TaskRecord => Boolean(task))
    .map(proseLabel);
  const broken = states.filter((task) => task.status === "failed" || task.status === "stalled");

  const count = COUNT_WORDS[items.length] ?? String(items.length);
  const lines =
    items.length === 0
      ? ["Nothing urgent needs you today."]
      : items.length === 1
        ? ["One thing needs you today:", "", `1. ${items[0]}`]
        : [`${count} things need you today, most urgent first:`, "", ...items.map((text, index) => `${index + 1}. ${text}`)];
  if (ready.length > 0) lines.push("", `Ready to merge: ${joinList(ready)}.`);
  if (others.length > 0) lines.push("", `Also waiting: ${joinList(others)}.`);
  if (draftTasks.length > 0) {
    lines.push("", `Drafts waiting for your approval: ${joinList(draftTasks)}.`);
  }
  lines.push("", broken.length === 0 ? "Nothing has failed or stalled." : `Failed or stalled: ${joinList(broken.map(proseLabel))}.`);
  return lines.join("\n");
}

function morningSession(ctx: SeedContext, calls: UsageCall[], pr470At: (atMs: number) => TaskRecord): void {
  const createdMs = ctx.ms("1h52m");
  const firstText = "Morning. What needs me today, most urgent first?";
  const script = new SessionScript(ctx, sessionId(createdMs, "morning"), null, calls);
  script.user(createdMs, firstText);
  const overviewMs = createdMs + 5100;
  const states = ctx.db
    .listTasks(false)
    .map((task) => (task.id === "pr-470" ? pr470At(overviewMs) : stateAt(ctx, task, overviewMs)));
  script.turn(
    createdMs,
    [{ think: 5.1, output: 520, tools: [{ name: "get_overview", input: {}, ms: 92, result: overviewAt(ctx, overviewMs, states) }] }],
    { think: 21.7, output: 2680, text: morningAnswer(ctx, states) }
  );

  const pr473 = requireTask(ctx, "pr-473");
  const askMs = createdMs + 5 * MINUTE + 40_000;
  script.user(askMs, "Why exactly is #473 blocked? rkapoor needs it for the release on Thursday.");
  const note = clip(pr473.summary?.replace(/^\[[^\]]+\]\s*/, "").replace(/\s+/g, " "), 240);
  const ciPhrase: Partial<Record<string, string>> = {
    passing: "all checks pass",
    failing: "some checks fail",
    pending: "checks are still running",
  };
  const ci = pr473.ci_status ? ciPhrase[pr473.ci_status] : undefined;
  script.turn(
    askMs,
    [
      {
        think: 4.6,
        output: 430,
        tools: [{ name: "get_task", input: { task_id: pr473.id }, ms: 22, result: detailAt(ctx, pr473, askMs + 4600) }],
      },
    ],
    {
      think: 16.3,
      output: 1960,
      text: [
        "PR #473 was stopped at pre-screen, before any agent ran, because it changes CI and signing files.",
        "",
        "- It edits `.github/workflows/release.yml` and `fastlane/Fastfile`. K9 never builds a PR that touches `.github/` or release signing until you have read it, because a worktree build would run that code on this Mac.",
        `- Nothing was built or tested${note ? `. Pre-screen note: "${note}"` : "."}`,
        ...(ci ? [`- On GitHub, ${ci}.`] : []),
        "",
        "To unblock it for Thursday: read the two files on GitHub. If they only switch to the 2027 distribution certificate and its provisioning profile, start the task from its row (or tell me to) and K9 runs QA as usual. The release job itself only runs on tags, so QA cannot exercise the new signing step.",
      ].join("\n"),
    }
  );

  ctx.workbench({
    id: script.id,
    title: firstLine(firstText, TITLE_LIMIT),
    project: null,
    status: "active",
    created: agoOf(ctx, createdMs),
    updated: agoOf(ctx, script.lastMs),
    messages: script.messages,
  });
}

const HELP_ARTICLE = [
  "---",
  "title: \"When the same plant is edited on two devices\"",
  "description: \"How Sprout decides which change wins after you have been offline.\"",
  "category: sync",
  "updated: 2026-12-11",
  "---",
  "",
  "Sprout keeps working without a connection. Changes you make offline are saved on the device and sent to your account the next time it connects. If you edited the same plant on another device in the meantime, Sprout merges the two versions using these rules.",
  "",
  "## Each field is merged on its own",
  "",
  "If you renamed a plant on your iPhone and moved it to another room on your iPad, both changes are kept. Sprout only has to choose when both devices changed the **same** field.",
  "",
  "## The most recent change wins",
  "",
  "When both devices changed the same field, the change that reached Sprout last is kept. For example, if your iPhone syncs at 9:00 and your iPad at 9:05, the iPad's watering interval is kept.",
  "",
  "## Photos and journal entries are never overwritten",
  "",
  "Photos and journal entries are only ever added. If both devices added photos while offline, you will see all of them.",
  "",
  "## Deleting a plant",
  "",
  "<Callout type=\"warning\">",
  "If you delete a plant on one device, it is removed everywhere, even if it was edited on another device while offline.",
  "</Callout>",
  "",
  "Still seeing something unexpected? [Contact support](/help/contact) and include the time of the change on each device.",
  "",
];

const MERGE_GO_LINES = [
  "type PlantChange struct {",
  "\tFields []FieldChange",
  "\tPhotos []Photo",
  "}",
  "",
  "func mergePlant(stored Plant, change PlantChange) (Plant, []FieldConflict) {",
  "\tif stored.DeletedAt != nil {",
  "\t\treturn stored, nil",
  "\t}",
  "\tmerged := stored.clone()",
  "\tvar conflicts []FieldConflict",
  "\tfor _, field := range change.Fields {",
  "\t\tcurrent, ok := stored.FieldEdits[field.Name]",
  "\t\tif !ok {",
  "\t\t\tmerged.apply(field)",
  "\t\t\tcontinue",
  "\t\t}",
  "\t\tif !newerEdit(field.Edit, current) {",
  "\t\t\tconflicts = append(conflicts, FieldConflict{Field: field.Name, Kept: current, Dropped: field.Edit})",
  "\t\t\tcontinue",
  "\t\t}",
  "\t\tmerged.apply(field)",
  "\t}",
  "\tmerged.Photos = mergePhotos(stored.Photos, change.Photos)",
  "\treturn merged, conflicts",
  "}",
  "",
  "func newerEdit(incoming, current Edit) bool {",
  "\tif !incoming.EditedAt.Equal(current.EditedAt) {",
  "\t\treturn incoming.EditedAt.After(current.EditedAt)",
  "\t}",
  "\treturn incoming.DeviceID > current.DeviceID",
  "}",
  "",
  "func mergePhotos(stored []Photo, incoming []Photo) []Photo {",
  "\tseen := make(map[uuid.UUID]bool, len(stored))",
  "\tout := append([]Photo(nil), stored...)",
  "\tfor _, p := range stored {",
  "\t\tseen[p.ID] = true",
  "\t}",
  "\tfor _, p := range incoming {",
  "\t\tif !seen[p.ID] {",
  "\t\t\tout = append(out, p)",
  "\t\t}",
  "\t}",
  "\treturn out",
  "}",
];

function helpArticleSession(ctx: SeedContext, calls: UsageCall[]): void {
  const pr57 = requireTask(ctx, "pr-57@fernleaf-web");
  const finished57 = parseMs(pr57.finished_at);
  const createdMs = Math.min(
    Math.max(ctx.ms("20h14m"), finished57 !== null ? finished57 + 25 * MINUTE : 0),
    ctx.ms("41m")
  );
  const firstText =
    "Before I merge PR #57: does the help article match the API?\nI want to be sure it describes what sprout-api actually does when two devices edit the same plant offline.";
  const script = new SessionScript(ctx, sessionId(createdMs, "offline-sync-article"), "fernleaf-web", calls);
  script.user(createdMs, firstText, { taskIds: [pr57.id] });
  const branch = pr57.branch_name || "k9/pr-57";
  const showArgs = [`${branch}:content/help/offline-sync-conflicts.mdx`];
  const replyEnd = script.turn(
    createdMs,
    [
      {
        think: 5.8,
        output: 560,
        tools: [{ name: "get_task", input: { task_id: pr57.id }, ms: 25, result: detailAt(ctx, pr57, createdMs + 5800) }],
      },
      {
        think: 6.4,
        output: 640,
        tools: [
          {
            name: "run_git_read",
            input: { repo: "fernleaf-web", subcommand: "show", args: showArgs },
            ms: 47,
            result: {
              repo: "fernleaf-web",
              subcommand: "show",
              args: showArgs,
              truncated: false,
              output: HELP_ARTICLE.join("\n"),
            },
          },
        ],
      },
      {
        think: 8.9,
        output: 870,
        tools: [
          {
            name: "search_repo",
            input: { repo: "sprout-api", path: "internal/sync", pattern: "newerEdit|DeletedAt|mergePhotos" },
            ms: 162,
            result: {
              repo: "sprout-api",
              pattern: "newerEdit|DeletedAt|mergePhotos",
              path: "internal/sync",
              matches: [
                "internal/sync/merge.go:42:\tif stored.DeletedAt != nil {",
                "internal/sync/merge.go:53:\t\tif !newerEdit(field.Edit, current) {",
                "internal/sync/merge.go:59:\tmerged.Photos = mergePhotos(stored.Photos, change.Photos)",
                "internal/sync/merge.go:63:func newerEdit(incoming, current Edit) bool {",
                "internal/sync/merge.go:70:func mergePhotos(stored []Photo, incoming []Photo) []Photo {",
                "internal/sync/store.go:57:\t\t\t&p.DeletedAt,",
                "internal/sync/merge_test.go:88:\tstored.DeletedAt = &deletedAt",
              ],
              total_shown: 7,
              truncated: false,
            },
          },
        ],
      },
      {
        think: 5.7,
        output: 480,
        tools: [
          {
            name: "read_repo_file",
            input: { repo: "sprout-api", path: "internal/sync/merge.go", start_line: 36, end_line: 82 },
            ms: 7,
            result: repoFile("sprout-api", "internal/sync/merge.go", 131, 36, MERGE_GO_LINES),
          },
        ],
      },
    ],
    {
      think: 24.8,
      output: 2920,
      text: [
        "Three of the four sections match `internal/sync/merge.go`; \"The most recent change wins\" does not.",
        "",
        "- **Each field is merged on its own**: matches. `mergePlant` compares edits per field name (`merge.go:47-58`).",
        "- **The most recent change wins**: wrong as written. `newerEdit` compares `EditedAt`, the device time of the edit, not when it reached the server (`merge.go:63-68`), and ties go to the higher device ID. In the article's example the iPad wins only if it was edited later, whichever device syncs last.",
        "- **Photos are never overwritten**: matches, `mergePhotos` only appends (`merge.go:70-82`). I did not check journal entries; they sync through a separate endpoint.",
        "- **Deleting a plant**: matches. A stored tombstone returns before any field is merged (`merge.go:42-44`).",
        "",
        "I'd fix that example before merging PR #57 @fernleaf-web. The people who read this page are the ones who edited on a flight and synced later, which is exactly the case it gets wrong.",
      ].join("\n"),
    }
  );

  const askMs = replyEnd + 3 * MINUTE + 25_000;
  script.user(askMs, "Agreed. Write the replacement as a suggestion I can paste into the review.");
  script.turn(askMs, [], {
    think: 13.1,
    output: 1410,
    text: [
      "Paste this on the \"The most recent change wins\" heading in `content/help/offline-sync-conflicts.mdx`:",
      "",
      "```suggestion",
      "## The most recent edit wins",
      "",
      "When both devices changed the same field, Sprout keeps the edit that was made last, based on each device's clock at the time of the edit. When a device syncs does not matter. For example, if you changed the watering interval on your iPad at 8:50 and on your iPhone at 8:55, the iPhone's change is kept, even if the iPad connects later.",
      "```",
      "",
      "It keeps nadia-h's structure and only changes the rule and the example. Selecting the heading through the example paragraph (lines 14 to 16 of the file) gives the suggestion the right range.",
    ].join("\n"),
  });

  ctx.workbench({
    id: script.id,
    title: firstLine(firstText, TITLE_LIMIT),
    project: "fernleaf-web",
    status: "active",
    created: agoOf(ctx, createdMs),
    updated: agoOf(ctx, script.lastMs),
    messages: script.messages,
  });
}

function undoSession(ctx: SeedContext, calls: UsageCall[]): void {
  const pr468 = requireTask(ctx, "pr-468");
  const runs = ctx.db.listRuns(pr468.id);
  const finishes = runs.map((run) => parseMs(run.finished_at)).filter((ms): ms is number => ms !== null);
  const mergeMs = parseMs(pr468.finished_at) ?? ctx.ms("1d");
  const lastFinished = finishes.length > 0 ? Math.max(...finishes.filter((ms) => ms < mergeMs), 0) : 0;
  let createdMs = lastFinished > 0 ? lastFinished + 25 * MINUTE : mergeMs - 2 * HOUR;
  createdMs = Math.min(createdMs, mergeMs - 15 * MINUTE);
  const readyView: Partial<TaskRecord> = {
    status: "ready_to_merge",
    archive_reason: null,
    archive_note: null,
    finished_at: lastFinished > 0 ? isoOf(lastFinished) : pr468.finished_at,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
  };
  const firstText =
    "Undo after deleting a plant brings it back twice\nA beta tester emailed about it this morning. Do we already have a fix in flight?";
  const script = new SessionScript(ctx, sessionId(createdMs, "undo-duplicate"), "sprout", calls);
  script.user(createdMs, firstText);
  const listMs = createdMs + 6300;
  const verdict = pr468.verifier_verdict;
  const ciPhrase =
    pr468.ci_status === "passing" ? "is green" : pr468.ci_status === "failing" ? "is red" : "has no failing checks";
  const replyEnd = script.turn(
    createdMs,
    [
      {
        think: 6.3,
        output: 610,
        tools: [
          {
            name: "list_tasks",
            input: { query: "undo" },
            ms: 18,
            result: { total: 1, tasks: [compactTask(viewAt(ctx, pr468, listMs, readyView))] },
          },
        ],
      },
      {
        think: 4.9,
        output: 420,
        tools: [{ name: "get_task", input: { task_id: pr468.id }, ms: 29, result: detailAt(ctx, pr468, listMs + 4950, readyView) }],
      },
    ],
    {
      think: 12.7,
      output: 1490,
      text: [
        `Yes. PR #468 "${pr468.title}" by ${pr468.author} is ready to merge and covers exactly this.`,
        "",
        `- ${verdict ? `QA passed and the independent verifier returned ${verdict}.` : "QA passed in the simulator."}`,
        `- CI ${ciPhrase}${pr468.head_sha ? ` on \`${short(pr468.head_sha)}\`` : ""}.`,
        "",
        "Merging it covers the tester's report. If they also file an issue, K9 will link it to PR #468 when it triages it.",
      ].join("\n"),
    }
  );

  ctx.workbench({
    id: script.id,
    title: firstLine(firstText, TITLE_LIMIT),
    project: "sprout",
    status: "archived",
    created: agoOf(ctx, createdMs),
    updated: agoOf(ctx, Math.min(Math.max(replyEnd + 3 * HOUR + 12 * MINUTE, mergeMs + 4 * MINUTE), ctx.now - MINUTE)),
    messages: script.messages,
  });
}

function recordUsage(ctx: SeedContext, calls: UsageCall[]): void {
  const provider = providerByName("claude");
  const scaled = (call: UsageCall, factor: number) => ({
    input: call.input,
    output: Math.round(call.output * factor),
    cacheRead: Math.round(call.cacheRead * factor),
    cacheWrite: Math.round(call.cacheWrite * factor),
    reasoning: 0,
  });
  const base = calls.reduce((sum, call) => sum + (usageCost(provider, scaled(call, 1)).cost_usd ?? 0), 0);
  const factor = base > 0 ? K9_AGENT_TARGET_USD / base : 1;
  for (const call of calls.slice().sort((a, b) => a.atMs - b.atMs)) {
    const tokensUsed = scaled(call, factor);
    ctx.usage({
      at: agoOf(ctx, call.atMs),
      provider: provider.name,
      purpose: "k9_agent",
      input: tokensUsed.input,
      output: tokensUsed.output,
      cacheRead: tokensUsed.cacheRead,
      cacheWrite: tokensUsed.cacheWrite,
      task: null,
      session: call.session,
      project: call.project,
    });
  }
}

export function seedWorkbench(ctx: SeedContext): void {
  const calls: UsageCall[] = [];
  undoSession(ctx, calls);
  voiceOverSession(ctx, calls);
  helpArticleSession(ctx, calls);
  const ciFix = ciFixSession(ctx, calls);
  morningSession(ctx, calls, ciFix.at);
  busySession(ctx, calls);
  ctx.meta("workbench_watches", JSON.stringify([ciFix.watch]));
  recordUsage(ctx, calls);
}
