import type { K9Database } from "./db";
import { getFollowupHistory, readAdhocSpec, runReplyText, type AdhocTaskSpec } from "./engine";
import type { FollowupMessage, RunRecord, RunRequester, RunResult, RunStatus, WorkbenchMessage } from "./types";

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

function isWorkbenchDispatch(db: K9Database, taskId: string): boolean {
  return db.listWorkbenchMessagesMentioning(taskId).some((raw) => {
    let messages: unknown;
    try {
      messages = JSON.parse(raw);
    } catch {
      return false;
    }
    return (
      Array.isArray(messages) &&
      (messages as WorkbenchMessage[]).some(
        (message) =>
          message?.role === "tool" &&
          message.tool_name === "dispatch_adhoc" &&
          message.tool_ok !== false &&
          message.task_id === taskId
      )
    );
  });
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
