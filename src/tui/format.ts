import { existsSync, readFileSync } from "node:fs";
import { parseTaskId } from "../core/projects";
import { getResultPath } from "../core/prompts";
import { decisionAfterRunReason, isParkedAfterRun, openScopeGaps } from "../core/requirements";
import { TASK_STATE_LABELS, taskState } from "../core/task-state";
import type { RepoSummary, RunResult, ServerSnapshot, TaskRecord, TaskState } from "../core/types";

export function snapshotRepos(snapshot: ServerSnapshot): RepoSummary[] {
  return (snapshot.projects ?? []).flatMap((project) => project.repos);
}

export function taskRepoEngine(snapshot: ServerSnapshot | null, task: TaskRecord): string {
  const repo = snapshot && snapshotRepos(snapshot).find((entry) => entry.key === task.repo_key);
  return repo?.effective_engine ?? snapshot?.active_engine ?? "";
}

export function headerScopeLabel(snapshot: ServerSnapshot, compact: boolean): string {
  const projects = snapshot.projects ?? [];
  const repos = projects.flatMap((project) => project.repos);
  if (repos.length === 0) {
    return snapshot.repo || "no repositories";
  }
  if (repos.length === 1) {
    return compact ? repos[0].repo.split("/").pop() || repos[0].repo : repos[0].repo;
  }
  if (projects.length === 1) {
    return `${projects[0].name} · ${repos.length} repos`;
  }
  return `${projects.length} projects · ${repos.length} repos`;
}

export function taskBaseId(task: TaskRecord): string {
  return parseTaskId(task.id).base;
}

export const COMMENT_GLYPH = "✎";

export function hasUnreadComments(task: TaskRecord): boolean {
  return task.unread_comment_count > 0 && task.status !== "archived";
}

export function unreadCommentMarker(task: TaskRecord | null | undefined): string {
  return task && hasUnreadComments(task) ? `${COMMENT_GLYPH}${task.unread_comment_count}` : "";
}

const DECISION_BEFORE_RUN_STATUSES: TaskRecord["status"][] = [
  "queued",
  "triaging",
  "running",
  "awaiting_input",
  "needs_decision",
  "failed",
  "stalled",
];

export function visibleDecisionAfterRun(task: TaskRecord): string[] {
  const parked = isParkedAfterRun(task);
  return [
    ...(parked ? openScopeGaps(task).map((gap) => `Not done yet: ${gap.text}`) : []),
    parked || DECISION_BEFORE_RUN_STATUSES.includes(task.status) ? decisionAfterRunReason(task) : "",
  ].filter(Boolean);
}

export function stripAnsi(text: string): string {
  return text.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "").replace(/\r/g, "");
}

const STATE_GLYPHS: Record<TaskState, string> = {
  stuck: "!",
  ready: "✓",
  results: "▲",
  proposal: "◆",
  running: "●",
  queued: "◐",
  merging: "◐",
  waiting: "◎",
  tracking: "◎",
  on_hold: "○",
  merged: "✓",
  closed: "✗",
  archived: "○",
};

const STATE_SHORT_LABELS: Partial<Record<TaskState, string>> = {
  ready: "Ready",
  results: "Results",
  proposal: "Go-Ahead",
  waiting: "Reply",
  tracking: "Tracking",
};

export function stateColor(task: TaskRecord): string {
  const { state, state_owner } = taskState(task);
  if (state === "merged") return "magenta";
  if (state === "queued") return "gray";
  return state_owner === "you" ? "yellow" : state_owner === "k9" ? "cyan" : "gray";
}

export function stateGlyph(task: TaskRecord): string {
  return STATE_GLYPHS[taskState(task).state];
}

export function wrapLines(text: string, width: number, maxLines: number): string[] {
  const safeWidth = Math.max(8, width);
  const cleaned = stripAnsi(text).replace(/\s+/g, " ").trim();
  if (!cleaned) {
    return ["-"];
  }
  const lines: string[] = [];
  let remaining = cleaned;
  while (remaining.length > 0 && lines.length < maxLines) {
    if (remaining.length <= safeWidth) {
      lines.push(remaining);
      break;
    }
    if (lines.length === maxLines - 1) {
      lines.push(truncate(remaining, safeWidth));
      break;
    }
    let cut = remaining.lastIndexOf(" ", safeWidth);
    if (cut < Math.floor(safeWidth * 0.4)) {
      cut = safeWidth;
    }
    lines.push(remaining.slice(0, cut).trimEnd());
    remaining = remaining.slice(cut).trimStart();
  }
  return lines;
}

export function stateShortLabel(task: TaskRecord): string {
  const { state } = taskState(task);
  return STATE_SHORT_LABELS[state] ?? TASK_STATE_LABELS[state];
}

export function kindShortLabel(kind: TaskRecord["kind"]): string {
  switch (kind) {
    case "pr":
      return "PR";
    case "issue_bug":
      return "BUG";
    case "issue_feature":
      return "FEAT";
    case "feature_eval":
      return "EVAL";
    case "issue_question":
      return "Q&A";
    case "local":
      return "LOCAL";
  }
}

export function formatAge(iso: string | null): string {
  if (!iso) return "-";
  const diffSec = Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
  if (diffSec < 60) return `${diffSec}s`;
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return `${mins}m${diffSec % 60}s`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `${hrs}h${mins % 60}m`;
  const days = Math.floor(hrs / 24);
  return `${days}d${hrs % 24}h`;
}

export function renderProgressBar(percent: number, width = 18): string {
  const clamped = Math.max(0, Math.min(100, Math.round(percent)));
  const filled = Math.round((clamped / 100) * width);
  return `[${"█".repeat(filled)}${"░".repeat(Math.max(0, width - filled))}] ${clamped}%`;
}

export function truncate(text: string, maxLen: number): string {
  if (maxLen <= 1) return text.slice(0, Math.max(0, maxLen));
  if (text.length <= maxLen) return text;
  return `${text.slice(0, maxLen - 1)}…`;
}

export function parseFixes(json: string | null): string[] {
  if (!json) return [];
  try {
    const parsed = JSON.parse(json) as unknown;
    return Array.isArray(parsed) ? parsed.map(String) : [];
  } catch {
    return [];
  }
}

export function readTaskRunResult(taskId: string): RunResult | null {
  const path = getResultPath(taskId);
  if (!existsSync(path)) {
    return null;
  }
  try {
    return JSON.parse(readFileSync(path, "utf8")) as RunResult;
  } catch {
    return null;
  }
}
