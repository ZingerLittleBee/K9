import { existsSync, readFileSync } from "node:fs";
import { getResultPath } from "../core/prompts";
import type { RunResult, TaskRecord } from "../core/types";

export function statusColor(status: string): string {
  switch (status) {
    case "awaiting_input":
      return "INPUT!";
    case "ready_to_merge":
    case "took_over_and_fixed":
    case "reproduced":
      return "green";
    case "running":
      return "cyan";
    case "queued":
    case "triaging":
      return "blueBright";
    case "needs_decision":
      return "magenta";
    case "awaiting_input":
    case "needs_device":
    case "needs_info":
    case "needs_review":
      return "yellow";
    case "close_recommended":
    case "security_blocked":
    case "stalled":
    case "failed":
      return "red";
    case "skipped":
    case "archived":
      return "gray";
    default:
      return "white";
  }
}

export function statusGlyph(status: string): string {
  switch (status) {
    case "running":
      return "●";
    case "awaiting_input":
      return "⏸";
    case "queued":
    case "triaging":
      return "◐";
    case "awaiting_input":
      return "INPUT!";
    case "ready_to_merge":
    case "reproduced":
      return "✓";
    case "took_over_and_fixed":
      return "⚡";
    case "needs_decision":
      return "◆";
    case "needs_device":
    case "needs_info":
    case "needs_review":
      return "▲";
    case "security_blocked":
      return "⊘";
    case "close_recommended":
    case "stalled":
    case "failed":
      return "✗";
    case "skipped":
    case "archived":
      return "○";
    default:
      return "·";
  }
}

export function statusShortLabel(status: string): string {
  switch (status) {
    case "awaiting_input":
      return "INPUT!";
    case "ready_to_merge":
      return "ready";
    case "took_over_and_fixed":
      return "fixed+ready";
    case "needs_decision":
      return "decision";
    case "needs_device":
      return "needs-dev";
    case "needs_info":
      return "needs-info";
    case "needs_review":
      return "review";
    case "close_recommended":
      return "close-rec";
    case "security_blocked":
      return "sec-block";
    default:
      return status;
  }
}

export function kindShortLabel(kind: TaskRecord["kind"]): string {
  switch (kind) {
    case "pr":
      return "PR";
    case "issue_bug":
      return "BUG";
    case "issue_feature":
      return "FEAT";
    case "issue_question":
      return "Q&A";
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
