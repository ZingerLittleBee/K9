import { existsSync } from "node:fs";
import type { K9Database } from "./db";
import { DEMO_MODE } from "./demo";
import { getFollowupHistory, isReviewRunKind, readAdhocSpec, runReplyText, type AdhocTaskSpec } from "./engine";
import {
  agentSessionKind,
  canEngineResumeSessions,
  findLiveRexWindowInSessions,
  getLiveRexBinding,
  type LiveRexWindowMatch,
} from "./rex";
import { agentSessionExists, resolveRunAgentSessionId, runAgentSession } from "./transcript";
import type {
  AgentSessionKind,
  AgentSessionRecord,
  FollowupMessage,
  K9Config,
  RexSessionInfo,
  RunRecord,
  RunRequester,
  RunResult,
  RunStatus,
  TaskRecord,
  TaskRexConversation,
  TaskRexConversationRunKind,
  TaskRexConversationsResponse,
  WorkbenchMessage,
} from "./types";

interface ConversationEntry {
  message: FollowupMessage;
  sortMs: number;
}

interface FollowupRunLink {
  requester: RunRequester;
  assistantMessageId: string | null;
  createdMs: number | null;
}

const LEGACY_SOURCE_WINDOW_MS = 2000;
const REPEATED_MIN_CHARS = 20;

export function getTaskConversation(db: K9Database, taskId: string): FollowupMessage[] {
  const entries: ConversationEntry[] = [];
  const allRuns = db.listRuns(taskId);
  const history = getFollowupHistory(taskId);
  let followupLinks: FollowupRunLink[] | null = null;
  const linksForLegacy = () =>
    (followupLinks ??= allRuns
      .filter((run) => run.kind === "followup")
      .map((run) => ({
        requester: run.requested_by,
        assistantMessageId: nonEmpty(parseObject(run.request_json).assistant_message_id),
        createdMs: parseMs(run.created_at),
      })));
  let followupMs = 0;
  history.forEach((message, index) => {
    followupMs = Math.max(followupMs, parseMs(message.createdAt) ?? followupMs);
    entries.push({ message: withLegacySource(message, history[index + 1], linksForLegacy), sortMs: followupMs });
  });
  const runs = allRuns.filter((run) => run.kind !== "followup").reverse();
  if (runs.length > 0) {
    const task = db.getTask(taskId);
    const spec = task?.kind === "local" ? readAdhocSpec(taskId) : null;
    const firstDefaultRunId = runs.find((run) => run.kind === "default")?.id ?? null;
    let workbenchDispatch: boolean | null = null;
    const dispatchedFromWorkbench = () => (workbenchDispatch ??= isWorkbenchDispatch(db, taskId));
    for (const run of runs) {
      const [request, reply] = runMessages(
        run,
        spec,
        task?.kind === "feature_eval" ? task.issue_body : null,
        run.id === firstDefaultRunId,
        dispatchedFromWorkbench
      );
      const requestMs = parseMs(request.createdAt) ?? 0;
      entries.push({ message: request, sortMs: requestMs });
      entries.push({ message: reply, sortMs: Math.max(requestMs, parseMs(reply.createdAt) ?? requestMs) });
    }
  }
  return entries
    .map((entry, index) => ({ ...entry, index }))
    .sort((a, b) => a.sortMs - b.sortMs || a.index - b.index)
    .map((entry) => entry.message);
}

export function repeatsConversation(db: K9Database, taskId: string, message: string): boolean {
  const text = message.trim();
  return getTaskConversation(db, taskId).some((item) => {
    const said = item.role === "user" && !item.typed ? item.content.trim() : "";
    return said !== "" && (said.includes(text) || (said.length >= REPEATED_MIN_CHARS && text.includes(said)));
  });
}

function runMessages(
  run: RunRecord,
  spec: AdhocTaskSpec | null,
  evalDescription: string | null,
  isFirstDefaultRun: boolean,
  dispatchedFromWorkbench: () => boolean
): [FollowupMessage, FollowupMessage] {
  const request = parseObject(run.request_json);
  const result = parseObject(run.result_json) as Partial<RunResult>;
  const runKind = request.adhoc === true || (isFirstDefaultRun && spec !== null) ? "adhoc" : run.kind;
  const instruction =
    nonEmpty(request.instructions) ??
    nonEmpty(request.guidance) ??
    nonEmpty(request.message) ??
    (spec !== null && (runKind === "adhoc" || run.kind === "default")
      ? spec.instructions
      : isFirstDefaultRun && run.kind === "default" && evalDescription
        ? nonEmpty(evalDescription) ?? ""
        : "");
  const source: RunRequester =
    runKind === "adhoc" && run.requested_by === "operator" && dispatchedFromWorkbench() ? "k9_agent" : run.requested_by;
  const commitSha = nonEmpty(result.local_commit_sha) ?? nonEmpty(result.fix_commit);
  return [
    {
      id: `run-${run.id}-request`,
      role: "user",
      content: instruction,
      attachments: [],
      createdAt: run.created_at,
      source,
      runId: run.id,
      runKind,
    },
    {
      id: `run-${run.id}`,
      role: "assistant",
      content: runReplyText(result),
      attachments: [],
      createdAt: run.started_at || run.created_at,
      status: replyStatus(run.status),
      engine: run.engine,
      runId: run.id,
      runKind,
      ...(commitSha ? { commitSha } : {}),
    },
  ];
}

function replyStatus(status: RunStatus): FollowupMessage["status"] {
  if (status === "pending" || status === "running") return "running";
  if (status === "done") return "done";
  if (status === "cancelled") return "cancelled";
  return "failed";
}

function withLegacySource(
  message: FollowupMessage,
  next: FollowupMessage | undefined,
  links: () => FollowupRunLink[]
): FollowupMessage {
  if (message.role !== "user" || message.source !== undefined) return message;
  const source = legacySource(message, next, links());
  return source ? { ...message, source } : message;
}

function legacySource(
  message: FollowupMessage,
  next: FollowupMessage | undefined,
  links: FollowupRunLink[]
): RunRequester | null {
  if (next?.role === "assistant") {
    const linked = links.find((link) => link.assistantMessageId === next.id);
    if (linked) return linked.requester;
  }
  const messageMs = parseMs(message.createdAt);
  if (messageMs === null) return null;
  let source: RunRequester | null = null;
  let bestDelta = Infinity;
  for (const link of links) {
    if (link.createdMs === null) continue;
    const delta = link.createdMs - messageMs;
    if (delta < 0 || delta > LEGACY_SOURCE_WINDOW_MS || delta >= bestDelta) continue;
    source = link.requester;
    bestDelta = delta;
  }
  return source;
}

const workbenchDispatchedTaskIdsByDb = new WeakMap<K9Database, Set<string>>();

function extractDispatchedTaskIds(messages: WorkbenchMessage[], target: Set<string>): void {
  for (const message of messages) {
    if (
      message?.role === "tool" &&
      message.tool_name === "dispatch_adhoc" &&
      message.tool_ok !== false &&
      typeof message.task_id === "string" &&
      message.task_id
    ) {
      target.add(message.task_id);
    }
  }
}

function getWorkbenchDispatchedTaskIds(db: K9Database): Set<string> {
  let ids = workbenchDispatchedTaskIdsByDb.get(db);
  if (ids) {
    return ids;
  }
  ids = new Set<string>();
  for (const raw of db.listWorkbenchMessagesMentioning('"dispatch_adhoc"')) {
    try {
      const parsed = JSON.parse(raw) as unknown;
      if (Array.isArray(parsed)) {
        extractDispatchedTaskIds(parsed as WorkbenchMessage[], ids);
      }
    } catch {}
  }
  workbenchDispatchedTaskIdsByDb.set(db, ids);
  return ids;
}

export function noteWorkbenchAdhocDispatches(db: K9Database, messages: WorkbenchMessage[]): void {
  const ids = workbenchDispatchedTaskIdsByDb.get(db);
  if (!ids) {
    return;
  }
  extractDispatchedTaskIds(messages, ids);
}

function isWorkbenchDispatch(db: K9Database, taskId: string): boolean {
  return getWorkbenchDispatchedTaskIds(db).has(taskId);
}

function parseObject(raw: string | null): Record<string, unknown> {
  if (!raw) return {};
  try {
    const parsed = JSON.parse(raw) as unknown;
    return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? (parsed as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

function nonEmpty(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

function parseMs(value: string): number | null {
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? ms : null;
}

export interface ResolvedTaskRexConversation {
  item: TaskRexConversation;
  runIds: number[];
  agentSessionKind: AgentSessionKind | null;
  resumableCwd: string | null;
  cwd: string | null;
}

export interface InspectedTaskRexConversations {
  response: TaskRexConversationsResponse;
  groups: ResolvedTaskRexConversation[];
  liveWindow: LiveRexWindowMatch | null;
  activeRun: RunRecord | null;
}

interface InternalRexGroup {
  primaryRun: RunRecord;
  primaryRunKind: TaskRexConversationRunKind;
  latestRun: RunRecord;
  latestRunKind: TaskRexConversationRunKind;
  runs: RunRecord[];
  engine: string;
  agentSessionKind: AgentSessionKind | null;
  agentSessionId: string | null;
  cwd: string | null;
  isReview: boolean;
}

function displayRunKind(
  run: RunRecord,
  request: Record<string, unknown>,
  spec: AdhocTaskSpec | null,
  firstDefaultRunId: number | null
): TaskRexConversationRunKind {
  return request.adhoc === true || (run.id === firstDefaultRunId && spec !== null) ? "adhoc" : run.kind;
}

function resolveResumableCwd(
  kind: AgentSessionKind | null,
  id: string | null,
  recordedCwd: string | null,
  taskWorktreePath: string | null
): string | null {
  if (!kind || !id) {
    return null;
  }
  if (recordedCwd && existsSync(recordedCwd) && agentSessionExists(kind, id, recordedCwd)) {
    return recordedCwd;
  }
  if (
    taskWorktreePath &&
    taskWorktreePath !== recordedCwd &&
    existsSync(taskWorktreePath) &&
    agentSessionExists(kind, id, taskWorktreePath)
  ) {
    return taskWorktreePath;
  }
  if (DEMO_MODE) {
    const demoCwd = recordedCwd || taskWorktreePath;
    if (demoCwd && agentSessionExists(kind, id, demoCwd)) {
      return demoCwd;
    }
  }
  return null;
}

function runSortMs(run: RunRecord): number {
  const started = run.started_at ? parseMs(run.started_at) : null;
  if (started !== null) {
    return started;
  }
  return parseMs(run.created_at) ?? 0;
}

export async function inspectTaskRexConversations(
  config: K9Config,
  db: K9Database,
  task: TaskRecord,
  rexSessions: RexSessionInfo[],
  options: { liveWindow?: LiveRexWindowMatch | null } = {}
): Promise<InspectedTaskRexConversations> {
  const startedRuns = db
    .listRuns(task.id)
    .filter((run) => run.started_at !== null || run.status === "running")
    .reverse();
  const spec = task.kind === "local" ? readAdhocSpec(task.id) : null;
  const firstDefaultRunId = startedRuns.find((run) => run.kind === "default")?.id ?? null;

  const groups: InternalRexGroup[] = [];
  const groupByRunId = new Map<number, InternalRexGroup>();
  const groupBySessionKey = new Map<string, InternalRexGroup>();

  for (const run of startedRuns) {
    const request = parseObject(run.request_json);
    const recorded = runAgentSession(run);
    const engine = recorded?.engine || run.engine || task.engine || config.executor.active_engine;
    const kind = recorded ? recorded.kind : agentSessionKind(config.executor.engines[engine]?.command);
    const scratchWorktree = nonEmpty(request.scratch_worktree);
    const cwd =
      recorded?.cwd || (run.kind === "interrogate" ? scratchWorktree : null) || task.worktree_path || null;

    let sessionId = recorded?.id || null;
    if (!sessionId && kind && cwd && run.started_at) {
      const resolvedId = await resolveRunAgentSessionId(config, db, run, kind, cwd);
      if (resolvedId) {
        sessionId = resolvedId;
        if (!DEMO_MODE) {
          const agentSession: AgentSessionRecord = recorded
            ? { ...recorded, id: resolvedId }
            : { engine, kind, id: resolvedId, cwd, resumed: false };
          db.updateRun(run.id, {
            request_json: JSON.stringify({
              ...request,
              agent_session: agentSession,
            }),
          });
        }
      }
    }

    const kindLabel = displayRunKind(run, request, spec, firstDefaultRunId);
    const sessionKey = kind && sessionId ? `${engine}:${kind}:${sessionId}` : null;
    const resumedFromId =
      recorded?.resumed && recorded.resumed_from_run_id ? Number(recorded.resumed_from_run_id) : Number.NaN;
    const matchedGroup =
      (sessionKey ? groupBySessionKey.get(sessionKey) : undefined) ||
      (Number.isSafeInteger(resumedFromId) && resumedFromId > 0 ? groupByRunId.get(resumedFromId) : undefined);

    if (matchedGroup) {
      matchedGroup.runs.push(run);
      matchedGroup.latestRun = run;
      matchedGroup.latestRunKind = kindLabel;
      if (matchedGroup.primaryRunKind === "followup" && kindLabel !== "followup") {
        matchedGroup.primaryRunKind = kindLabel;
      }
      if (sessionId && !matchedGroup.agentSessionId) {
        matchedGroup.agentSessionId = sessionId;
        matchedGroup.agentSessionKind = kind;
      }
      if (cwd) {
        matchedGroup.cwd = cwd;
      }
      if (sessionKey) {
        groupBySessionKey.set(sessionKey, matchedGroup);
      }
      groupByRunId.set(run.id, matchedGroup);
    } else {
      const group: InternalRexGroup = {
        primaryRun: run,
        primaryRunKind: kindLabel,
        latestRun: run,
        latestRunKind: kindLabel,
        runs: [run],
        engine,
        agentSessionKind: kind,
        agentSessionId: sessionId,
        cwd,
        isReview: isReviewRunKind(run.kind),
      };
      groups.push(group);
      groupByRunId.set(run.id, group);
      if (sessionKey) {
        groupBySessionKey.set(sessionKey, group);
      }
    }
  }

  const sortedGroups = [...groups].sort(
    (left, right) => runSortMs(right.latestRun) - runSortMs(left.latestRun) || right.latestRun.id - left.latestRun.id
  );

  const liveWindow =
    options.liveWindow !== undefined
      ? options.liveWindow
      : findLiveRexWindowInSessions(rexSessions, task.rex_session_id, task.rex_window_id, task.rex_session_label);
  const hasLiveRex = liveWindow !== null;
  const taskIsActive = task.status === "running" || task.status === "awaiting_input";
  const activeRun = taskIsActive ? db.getRunningRun(task.id) : null;

  let currentRexGroup: InternalRexGroup | null = null;
  if (hasLiveRex) {
    if (activeRun && groupByRunId.has(activeRun.id)) {
      currentRexGroup = groupByRunId.get(activeRun.id)!;
    } else {
      const binding = getLiveRexBinding(task.id, liveWindow.windowId);
      if (binding?.runId && groupByRunId.has(binding.runId)) {
        currentRexGroup = groupByRunId.get(binding.runId)!;
      } else if (binding?.agentSessionId) {
        currentRexGroup = sortedGroups.find((g) => g.agentSessionId === binding.agentSessionId) ?? null;
      }
      if (!currentRexGroup) {
        const label = liveWindow.label || task.rex_session_label || "";
        if (/·\s*Verify\s*$/i.test(label)) {
          currentRexGroup = sortedGroups.find((g) => g.primaryRunKind === "verify") ?? null;
        } else if (/·\s*Interrogate\s*$/i.test(label)) {
          currentRexGroup = sortedGroups.find((g) => g.primaryRunKind === "interrogate") ?? null;
        } else if (/·\s*Test\s*$/i.test(label)) {
          currentRexGroup = sortedGroups.find((g) => g.primaryRunKind === "eval_test") ?? null;
        }
      }
      if (!currentRexGroup) {
        currentRexGroup = sortedGroups[0] ?? null;
      }
    }
  }

  const resolved: ResolvedTaskRexConversation[] = sortedGroups.map((group) => {
    const isActive = Boolean(activeRun && group.runs.some((run) => run.id === activeRun.id));
    const isCurrentRex = Boolean(hasLiveRex && currentRexGroup === group);
    const engineConfigured = canEngineResumeSessions(config, group.engine, group.agentSessionKind);
    const resumableCwd = engineConfigured
      ? resolveResumableCwd(group.agentSessionKind, group.agentSessionId, group.cwd, task.worktree_path)
      : null;
    const resumable = isCurrentRex || resumableCwd !== null;
    return {
      item: {
        run_id: group.latestRun.id,
        primary_run_kind: group.primaryRunKind,
        latest_run_kind: group.latestRunKind,
        run_count: group.runs.length,
        engine: group.engine,
        status: group.latestRun.status,
        started_at: group.latestRun.started_at,
        finished_at: group.latestRun.finished_at,
        agent_session_id: group.agentSessionId,
        resumable,
        is_active: isActive,
        is_current_rex: isCurrentRex,
        is_default: false,
        is_review: group.isReview,
      },
      runIds: group.runs.map((run) => run.id),
      agentSessionKind: group.agentSessionKind,
      resumableCwd,
      cwd: group.cwd,
    };
  });

  const defaultTarget =
    resolved.find((entry) => entry.item.is_active) ||
    resolved.find((entry) => !entry.item.is_review && entry.item.resumable) ||
    resolved.find((entry) => !entry.item.is_review) ||
    resolved[0] ||
    null;

  if (defaultTarget) {
    defaultTarget.item.is_default = true;
  }

  const currentEntry = resolved.find((entry) => entry.item.is_current_rex) || null;
  const hasWorktree = Boolean(task.worktree_path && (DEMO_MODE || existsSync(task.worktree_path)));
  const canOpenTerminal = hasLiveRex || hasWorktree || resolved.some((entry) => entry.item.resumable);

  return {
    response: {
      task_id: task.id,
      default_run_id: defaultTarget?.item.run_id ?? null,
      current_rex_run_id: currentEntry?.item.run_id ?? null,
      has_live_rex: hasLiveRex,
      can_open_terminal: canOpenTerminal,
      conversations: resolved.map((entry) => entry.item),
    },
    groups: resolved,
    liveWindow,
    activeRun,
  };
}

export async function getTaskRexConversations(
  config: K9Config,
  db: K9Database,
  taskId: string,
  rexSessions: RexSessionInfo[]
): Promise<TaskRexConversationsResponse> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  return (await inspectTaskRexConversations(config, db, task, rexSessions)).response;
}
