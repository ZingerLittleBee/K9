import { appendFileSync, existsSync, mkdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import type { CICheckItem, CIStatus, DecisionRiskLevel, RunResult } from "./types";
import type { ReviewThreadSummary } from "./watch-pr";
import { isExemptGateCheck } from "./watch-pr";

export const DECISION_LOG_FILENAME = "decisions.tsv";
export const DECISION_LOG_HEADER = "ts\tphase\tdecision\twhy\tevidence\tresult";

export interface DecisionEntry {
  ts: string;
  phase: string;
  decision: string;
  why: string;
  evidence: string;
  result: string;
}

export interface DecisionBriefing {
  why: string;
  whatChanged: string;
  blastRadius: string;
  tradeoffs: string;
  verification: string;
  attention: string[];
  recommendedAction: string;
  generatedAt: string;
  riskLevel?: DecisionRiskLevel;
}

export interface KetchupBriefingInput {
  task: {
    id: string;
    kind: string;
    number?: number | null;
    title: string;
    status: string;
    url?: string | null;
    author?: string | null;
    summary?: string | null;
    branch_name?: string | null;
    base_branch?: string | null;
    ci_status?: CIStatus | string | null;
    mergeable?: string | null;
    merge_state_status?: string | null;
    blocker_tier?: string | null;
    review_decision?: string | null;
    unresolved_threads_count?: number | null;
    verifier_verdict?: string | null;
    verifier_engine?: string | null;
    verifier_summary?: string | null;
    existing_fix_ref?: string | null;
    last_error?: string | null;
    needs_device?: number | boolean | null;
    screenshot_count?: number | null;
    retry_count?: number | null;
  };
  result?: RunResult | null;
  reviewThreads?: ReviewThreadSummary[];
  ciChecks?: CICheckItem[];
  verifierVerdict?: string | null;
  verifierSummary?: string | null;
  decisions?: DecisionEntry[];
  runDir?: string;
}

export function sanitizeTsvCell(value: string): string {
  const cleaned = value.replace(/[\t\r\n]+/g, " ").trim();
  if (/^[=+\-@]/.test(cleaned)) {
    return `'${cleaned}`;
  }
  return cleaned;
}

export function appendDecisionEntry(
  runDir: string,
  entry: Omit<DecisionEntry, "ts"> & { ts?: string }
): void {
  mkdirSync(runDir, { recursive: true });
  const filePath = join(runDir, DECISION_LOG_FILENAME);
  const needsHeader = !existsSync(filePath) || statSync(filePath).size === 0;
  if (needsHeader) {
    appendFileSync(filePath, `${DECISION_LOG_HEADER}\n`, "utf8");
  }

  const ts = entry.ts && entry.ts.trim().length > 0 ? entry.ts : new Date().toISOString();
  const row = [
    sanitizeTsvCell(ts),
    sanitizeTsvCell(entry.phase),
    sanitizeTsvCell(entry.decision),
    sanitizeTsvCell(entry.why),
    sanitizeTsvCell(entry.evidence),
    sanitizeTsvCell(entry.result),
  ].join("\t");

  appendFileSync(filePath, `${row}\n`, "utf8");
}

export function readDecisionLog(runDir: string): DecisionEntry[] {
  const filePath = join(runDir, DECISION_LOG_FILENAME);
  if (!existsSync(filePath)) {
    return [];
  }

  let content: string;
  try {
    content = readFileSync(filePath, "utf8");
  } catch {
    return [];
  }

  const lines = content.split(/\r?\n/);
  const entries: DecisionEntry[] = [];

  for (const rawLine of lines) {
    if (!rawLine.trim()) {
      continue;
    }
    if (rawLine === DECISION_LOG_HEADER) {
      continue;
    }
    const parts = rawLine.split("\t");
    entries.push({
      ts: parts[0] ?? "",
      phase: parts[1] ?? "",
      decision: parts[2] ?? "",
      why: parts[3] ?? "",
      evidence: parts[4] ?? "",
      result: parts.length > 6 ? parts.slice(5).join(" ") : (parts[5] ?? ""),
    });
  }

  return entries;
}

function summarizeChecksForBriefing(checks?: CICheckItem[]): {
  total: number;
  passed: number;
  failing: string[];
  pending: string[];
} {
  if (!Array.isArray(checks) || checks.length === 0) {
    return { total: 0, passed: 0, failing: [], pending: [] };
  }

  const failStates = new Set([
    "FAILURE",
    "ERROR",
    "TIMED_OUT",
    "ACTION_REQUIRED",
    "STARTUP_FAILURE",
    "CANCELLED",
  ]);
  const passStates = new Set(["SUCCESS", "NEUTRAL", "SKIPPED"]);

  let total = 0;
  let passed = 0;
  const failing: string[] = [];
  const pending: string[] = [];

  for (const check of checks) {
    if (isExemptGateCheck(check.name)) {
      continue;
    }
    total += 1;
    const conclusion = (check.conclusion || "").trim().toUpperCase();
    if (conclusion && failStates.has(conclusion)) {
      failing.push(check.name);
    } else if (conclusion && passStates.has(conclusion)) {
      passed += 1;
    } else {
      pending.push(check.name);
    }
  }

  return { total, passed, failing, pending };
}

function formatListPreview(items: string[], maxItems = 5): string {
  if (items.length <= maxItems) {
    return items.join(", ");
  }
  return `${items.slice(0, maxItems).join(", ")} (+${items.length - maxItems} more)`;
}

export function buildKetchupBriefing(input: KetchupBriefingInput): DecisionBriefing {
  const { task, result } = input;
  const card = result?.decision_card;
  const decisions =
    input.decisions ?? (input.runDir ? readDecisionLog(input.runDir) : []);
  const unresolvedThreads = (input.reviewThreads ?? []).filter((thread) => !thread.isResolved);
  const unresolvedCount =
    unresolvedThreads.length > 0
      ? unresolvedThreads.length
      : (task.unresolved_threads_count ?? 0);

  const checkSummary = summarizeChecksForBriefing(input.ciChecks);
  const verifierVerdict = (input.verifierVerdict ?? task.verifier_verdict ?? "").trim().toUpperCase();
  const verifierSummary = (input.verifierSummary ?? task.verifier_summary ?? "").trim();
  const needsDevice = Boolean(task.needs_device || result?.needs_physical_device);

  const whyParts: string[] = [];
  if (card?.problem_solved) {
    whyParts.push(card.problem_solved.trim());
  } else if (card?.problem_and_impact) {
    whyParts.push(card.problem_and_impact.trim());
  } else {
    const label = task.number ? `#${task.number} ${task.title}` : task.title;
    whyParts.push(label.trim());
  }
  if (task.existing_fix_ref) {
    whyParts.push(`Existing fix reference: ${task.existing_fix_ref}`);
  }
  const why = whyParts.join(" ");

  const whatChangedParts: string[] = [];
  if (card?.solution_summary) {
    whatChangedParts.push(card.solution_summary.trim());
  } else if (result?.summary) {
    whatChangedParts.push(result.summary.trim());
  } else if (task.summary) {
    whatChangedParts.push(task.summary.trim());
  } else {
    whatChangedParts.push(`Task status is ${task.status}.`);
  }
  if (result?.fixes_applied_by_agent && result.fixes_applied_by_agent.length > 0) {
    whatChangedParts.push(
      `Fixes applied: ${formatListPreview(result.fixes_applied_by_agent, 3)}.`
    );
  }
  const whatChanged = whatChangedParts.join(" ");

  const blastParts: string[] = [];
  if (card?.risk_level) {
    blastParts.push(`Risk: ${card.risk_level}.`);
  }
  if (card?.scope_summary) {
    blastParts.push(card.scope_summary.trim());
  }
  if (card?.files_changed && card.files_changed.length > 0) {
    blastParts.push(
      `${card.files_changed.length} file(s): ${formatListPreview(card.files_changed, 5)}.`
    );
  } else if (task.branch_name) {
    const target = task.base_branch ? ` -> ${task.base_branch}` : "";
    blastParts.push(`Branch ${task.branch_name}${target}.`);
  }
  const blastRadius =
    blastParts.length > 0 ? blastParts.join(" ") : "Scope not yet reported.";

  const tradeoffItems: string[] = [];
  if (card?.review_caveats && card.review_caveats.length > 0) {
    tradeoffItems.push(...card.review_caveats.map((item) => item.trim()).filter(Boolean));
  }
  if (card?.unverified_gaps && card.unverified_gaps.length > 0) {
    tradeoffItems.push(
      ...card.unverified_gaps.map((item) => `Unverified: ${item.trim()}`).filter(Boolean)
    );
  }
  const tradeoffs =
    tradeoffItems.length > 0
      ? tradeoffItems.join(" | ")
      : "No tradeoffs or review caveats recorded.";

  const verificationParts: string[] = [];
  if (checkSummary.total > 0) {
    const ciDetail = `CI ${checkSummary.passed}/${checkSummary.total} passing`;
    if (checkSummary.failing.length > 0) {
      verificationParts.push(`${ciDetail} (failing: ${formatListPreview(checkSummary.failing, 3)})`);
    } else if (checkSummary.pending.length > 0) {
      verificationParts.push(`${ciDetail} (${checkSummary.pending.length} pending)`);
    } else {
      verificationParts.push(`${ciDetail} (green)`);
    }
  } else if (task.ci_status) {
    verificationParts.push(`CI: ${task.ci_status}`);
  }

  if (verifierVerdict) {
    const engineSuffix = task.verifier_engine ? ` (${task.verifier_engine})` : "";
    const noteSuffix = verifierSummary ? `: ${verifierSummary}` : "";
    verificationParts.push(`Independent verifier ${verifierVerdict}${engineSuffix}${noteSuffix}`);
  }

  if (result?.checks && result.checks.length > 0) {
    const passedChecks = result.checks.filter((check) => check.passed).length;
    verificationParts.push(`QA checks ${passedChecks}/${result.checks.length} passed`);
  }
  if (card?.verified_highlights && card.verified_highlights.length > 0) {
    verificationParts.push(
      `Verified: ${formatListPreview(card.verified_highlights, 3)}`
    );
  }
  if ((task.screenshot_count ?? 0) > 0) {
    verificationParts.push(`${task.screenshot_count} screenshot(s) captured`);
  }
  const verification =
    verificationParts.length > 0
      ? `${verificationParts.join(". ")}.`
      : "No verification evidence recorded yet.";

  const attention: string[] = [];
  const mergeable = (task.mergeable || "").trim().toUpperCase();
  const mergeState = (task.merge_state_status || "").trim().toUpperCase();
  const reviewDecision = (task.review_decision || "").trim().toUpperCase();

  if (mergeable === "CONFLICTING" || mergeState === "DIRTY") {
    attention.push("Merge conflicts detected against target base branch.");
  }
  if (unresolvedCount > 0) {
    const samplePaths = unresolvedThreads
      .map((thread) => thread.path)
      .filter((path): path is string => Boolean(path));
    const suffix = samplePaths.length > 0 ? ` (${formatListPreview(samplePaths, 2)})` : "";
    attention.push(
      `${unresolvedCount} unresolved review thread${unresolvedCount === 1 ? "" : "s"}${suffix}.`
    );
  }
  if (checkSummary.failing.length > 0) {
    attention.push(`Failing CI: ${formatListPreview(checkSummary.failing, 3)}.`);
  } else if (task.ci_status === "failing") {
    attention.push("CI status is failing.");
  }
  if (reviewDecision === "CHANGES_REQUESTED") {
    attention.push("Reviewer requested changes on this PR.");
  }
  if (verifierVerdict === "FAIL") {
    attention.push(
      verifierSummary
        ? `Independent verifier failed: ${verifierSummary}`
        : "Independent verifier reported FAIL."
    );
  }
  if (needsDevice) {
    attention.push("Physical iOS device verification is required.");
  }
  if (task.existing_fix_ref) {
    attention.push(`Existing fix already exists: ${task.existing_fix_ref}.`);
  }
  if (task.last_error) {
    attention.push(`Last error: ${task.last_error}`);
  }
  if ((task.retry_count ?? 0) >= 2) {
    attention.push(`Task has retried ${task.retry_count} times.`);
  }
  if (card?.unverified_gaps && card.unverified_gaps.length > 0) {
    for (const gap of card.unverified_gaps.slice(0, 2)) {
      attention.push(`Unverified gap: ${gap}`);
    }
  }

  const recentAlertDecisions = decisions
    .slice(-8)
    .filter((entry) => /fail|error|block|halt|reject|conflict/i.test(`${entry.result} ${entry.decision}`));
  for (const entry of recentAlertDecisions.slice(-2)) {
    attention.push(`[${entry.phase}] ${entry.decision}: ${entry.result || entry.why}`);
  }

  let recommendedAction: string;
  if (task.status === "security_blocked") {
    recommendedAction = "Keep blocked and review security findings before any execution or merge.";
  } else if (mergeable === "CONFLICTING" || mergeState === "DIRTY" || task.blocker_tier === "merge-conflicts") {
    recommendedAction = "Resolve merge conflicts and restack onto the base branch.";
  } else if (unresolvedCount > 0 || task.blocker_tier === "review-threads") {
    recommendedAction = `Triage and resolve ${unresolvedCount} unresolved review thread${unresolvedCount === 1 ? "" : "s"}.`;
  } else if (checkSummary.failing.length > 0 || task.ci_status === "failing" || task.blocker_tier === "failing-checks") {
    recommendedAction =
      checkSummary.failing.length > 0
        ? `Fix failing CI check(s): ${formatListPreview(checkSummary.failing, 3)}.`
        : "Investigate and fix failing CI checks.";
  } else if (verifierVerdict === "FAIL") {
    recommendedAction = "Address independent verifier failures and re-verify.";
  } else if (task.existing_fix_ref && task.kind !== "pr") {
    recommendedAction = `Verify existing fix (${task.existing_fix_ref}) instead of authoring a duplicate PR.`;
  } else if (reviewDecision === "CHANGES_REQUESTED") {
    recommendedAction = "Address requested review changes and request re-review.";
  } else if (needsDevice || card?.verdict === "merge_after_device_check") {
    recommendedAction = "Install and verify on a physical iOS device before merging.";
  } else if (task.status === "close_recommended" || card?.verdict === "close") {
    recommendedAction = "Approve closing this item as recommended.";
  } else if (checkSummary.pending.length > 0 || task.ci_status === "pending") {
    recommendedAction = "Wait for pending CI checks to complete.";
  } else if (
    (task.status === "ready_to_merge" || task.status === "took_over_and_fixed" || card?.verdict === "merge") &&
    (!verifierVerdict || verifierVerdict === "PASS" || verifierVerdict === "PASS+NOTES")
  ) {
    recommendedAction = verifierVerdict
      ? "Ready to merge."
      : "Run independent verification or approve merge.";
  } else if (task.status === "fix_ready_for_pr") {
    recommendedAction = "Review fix summary and create PR.";
  } else if (task.status === "reproduced") {
    recommendedAction = "Advance reproduced issue to fix implementation.";
  } else if (task.status === "needs_info") {
    recommendedAction = "Approve draft comment requesting additional details.";
  } else {
    recommendedAction = "Review briefing details and choose the next action.";
  }

  return {
    why,
    whatChanged,
    blastRadius,
    tradeoffs,
    verification,
    attention,
    recommendedAction,
    generatedAt: new Date().toISOString(),
    riskLevel: card?.risk_level,
  };
}
