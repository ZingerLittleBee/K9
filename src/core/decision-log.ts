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
    local_merge_clean?: number | null;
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
  language?: string;
  requireIndependentVerifier?: boolean;
  commentSlopMustKillCount?: number;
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

function formatListPreview(items: string[], maxItems = 5, isZh = false): string {
  if (items.length <= maxItems) {
    return items.join(isZh ? "、" : ", ");
  }
  const suffix = isZh
    ? ` (其余 ${items.length - maxItems} 项)`
    : ` (+${items.length - maxItems} more)`;
  return `${items.slice(0, maxItems).join(isZh ? "、" : ", ")}${suffix}`;
}

export function buildKetchupBriefing(input: KetchupBriefingInput): DecisionBriefing {
  const { task, result } = input;
  const isZh = (input.language || "").trim().toLowerCase().startsWith("zh");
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
  const commentSlopCount = Math.max(0, Number(input.commentSlopMustKillCount ?? 0));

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
    whyParts.push(
      isZh
        ? `已有相关修复: ${task.existing_fix_ref}`
        : `Existing fix reference: ${task.existing_fix_ref}`
    );
  }
  const why = whyParts.join(isZh ? "。" : " ");

  const whatChangedParts: string[] = [];
  if (card?.solution_summary) {
    whatChangedParts.push(card.solution_summary.trim());
  } else if (result?.summary) {
    whatChangedParts.push(result.summary.trim());
  } else if (task.summary) {
    whatChangedParts.push(task.summary.trim());
  } else {
    whatChangedParts.push(isZh ? `当前任务状态为 ${task.status}。` : `Task status is ${task.status}.`);
  }
  if (result?.fixes_applied_by_agent && result.fixes_applied_by_agent.length > 0) {
    whatChangedParts.push(
      isZh
        ? `已接管修复: ${formatListPreview(result.fixes_applied_by_agent, 3, true)}。`
        : `Fixes applied: ${formatListPreview(result.fixes_applied_by_agent, 3, false)}.`
    );
  }
  const whatChanged = whatChangedParts.join(" ");

  const blastParts: string[] = [];
  if (card?.risk_level) {
    const zhRisk =
      card.risk_level === "low" ? "低风险" : card.risk_level === "medium" ? "中风险" : "高风险";
    blastParts.push(isZh ? `${zhRisk}。` : `Risk: ${card.risk_level}.`);
  }
  if (card?.scope_summary) {
    blastParts.push(card.scope_summary.trim());
  }
  if (card?.files_changed && card.files_changed.length > 0) {
    blastParts.push(
      isZh
        ? `涉及 ${card.files_changed.length} 个文件: ${formatListPreview(card.files_changed, 5, true)}。`
        : `${card.files_changed.length} file(s): ${formatListPreview(card.files_changed, 5, false)}.`
    );
  } else if (task.branch_name) {
    const target = task.base_branch ? ` -> ${task.base_branch}` : "";
    blastParts.push(isZh ? `分支 ${task.branch_name}${target}。` : `Branch ${task.branch_name}${target}.`);
  }
  const blastRadius =
    blastParts.length > 0
      ? blastParts.join(" ")
      : isZh
        ? "暂未上报影响范围。"
        : "Scope not yet reported.";

  const tradeoffItems: string[] = [];
  if (card?.review_caveats && card.review_caveats.length > 0) {
    tradeoffItems.push(...card.review_caveats.map((item) => item.trim()).filter(Boolean));
  }
  if (card?.unverified_gaps && card.unverified_gaps.length > 0) {
    tradeoffItems.push(
      ...card.unverified_gaps
        .map((item) => (isZh ? `未覆盖: ${item.trim()}` : `Unverified: ${item.trim()}`))
        .filter(Boolean)
    );
  }
  const tradeoffs =
    tradeoffItems.length > 0
      ? tradeoffItems.join(isZh ? "；" : " | ")
      : isZh
        ? "暂无明显取舍或审查盲点。"
        : "No tradeoffs or review caveats recorded.";

  const verificationParts: string[] = [];
  if (checkSummary.total > 0) {
    const ciDetail = isZh
      ? `CI 通过 ${checkSummary.passed}/${checkSummary.total}`
      : `CI ${checkSummary.passed}/${checkSummary.total} passing`;
    if (checkSummary.failing.length > 0) {
      verificationParts.push(
        isZh
          ? `${ciDetail} (失败: ${formatListPreview(checkSummary.failing, 3, true)})`
          : `${ciDetail} (failing: ${formatListPreview(checkSummary.failing, 3, false)})`
      );
    } else if (checkSummary.pending.length > 0) {
      verificationParts.push(
        isZh
          ? `${ciDetail} (${checkSummary.pending.length} 项运行中)`
          : `${ciDetail} (${checkSummary.pending.length} pending)`
      );
    } else {
      verificationParts.push(isZh ? `${ciDetail} (全部通过)` : `${ciDetail} (green)`);
    }
  } else if (task.ci_status) {
    verificationParts.push(isZh ? `CI 状态: ${task.ci_status}` : `CI: ${task.ci_status}`);
  }

  if (verifierVerdict) {
    const engineSuffix = task.verifier_engine ? ` (${task.verifier_engine})` : "";
    const noteSuffix = verifierSummary ? `: ${verifierSummary}` : "";
    verificationParts.push(
      isZh
        ? `独立验证 ${verifierVerdict}${engineSuffix}${noteSuffix}`
        : `Independent verifier ${verifierVerdict}${engineSuffix}${noteSuffix}`
    );
  }

  if (result?.checks && result.checks.length > 0) {
    const passedChecks = result.checks.filter((check) => check.passed).length;
    verificationParts.push(
      isZh
        ? `自动化验证 ${passedChecks}/${result.checks.length} 通过`
        : `QA checks ${passedChecks}/${result.checks.length} passed`
    );
  }
  if (card?.verified_highlights && card.verified_highlights.length > 0) {
    verificationParts.push(
      isZh
        ? `已验证: ${formatListPreview(card.verified_highlights, 3, true)}`
        : `Verified: ${formatListPreview(card.verified_highlights, 3, false)}`
    );
  }
  if (result?.visual_change === false) {
    const skipReason = (result.visual_skip_reason || "").trim();
    verificationParts.push(
      skipReason
        ? isZh
          ? `非视觉改动（已跳过截图）: ${skipReason}`
          : `Non-visual change (screenshots skipped): ${skipReason}`
        : isZh
          ? "非视觉改动，已跳过模拟器截图"
          : "Non-visual change; Simulator screenshots skipped"
    );
  } else if ((task.screenshot_count ?? 0) > 0) {
    verificationParts.push(
      isZh
        ? `已采集 ${task.screenshot_count} 张截图`
        : `${task.screenshot_count} screenshot(s) captured`
    );
  }
  const verification =
    verificationParts.length > 0
      ? `${verificationParts.join(isZh ? "；" : ". ")}${isZh ? "。" : "."}`
      : isZh
        ? "暂无验证记录。"
        : "No verification evidence recorded yet.";

  const attention: string[] = [];
  const mergeable = (task.mergeable || "").trim().toUpperCase();
  const mergeState = (task.merge_state_status || "").trim().toUpperCase();
  const reviewDecision = (task.review_decision || "").trim().toUpperCase();
  const hasUnresolvedConflict =
    (mergeable === "CONFLICTING" || mergeState === "DIRTY" || task.blocker_tier === "merge-conflicts") &&
    task.local_merge_clean !== 1;

  if (hasUnresolvedConflict) {
    attention.push(
      isZh
        ? "与目标基准分支存在合并冲突，需先解决冲突。"
        : "Merge conflicts detected against target base branch."
    );
  } else if ((mergeable === "CONFLICTING" || mergeState === "DIRTY") && task.local_merge_clean === 1) {
    attention.push(
      isZh
        ? "远端存在冲突但本地已解决，推送即可同步。"
        : "Remote conflict already resolved locally; push fixes to sync."
    );
  }
  if (unresolvedCount > 0) {
    const samplePaths = unresolvedThreads
      .map((thread) => thread.path)
      .filter((path): path is string => Boolean(path));
    const suffix =
      samplePaths.length > 0 ? ` (${formatListPreview(samplePaths, 2, isZh)})` : "";
    attention.push(
      isZh
        ? `存在 ${unresolvedCount} 条未解决的评审评论${suffix}。`
        : `${unresolvedCount} unresolved review thread${unresolvedCount === 1 ? "" : "s"}${suffix}.`
    );
  }
  if (checkSummary.failing.length > 0) {
    attention.push(
      isZh
        ? `CI 失败: ${formatListPreview(checkSummary.failing, 3, true)}。`
        : `Failing CI: ${formatListPreview(checkSummary.failing, 3, false)}.`
    );
  } else if (task.ci_status === "failing") {
    attention.push(isZh ? "GitHub CI 检查失败。" : "CI status is failing.");
  }
  if (commentSlopCount > 0) {
    attention.push(
      isZh
        ? `检测到 ${commentSlopCount} 处新增代码注释或 lint 豁免需清理。`
        : `${commentSlopCount} newly added code comment(s) or lint suppression(s) must be removed.`
    );
  }
  if (reviewDecision === "CHANGES_REQUESTED") {
    attention.push(isZh ? "评审者要求修改后重新审查。" : "Reviewer requested changes on this PR.");
  }
  if (verifierVerdict === "FAIL") {
    attention.push(
      isZh
        ? verifierSummary
          ? `独立验证未通过: ${verifierSummary}`
          : "独立验证未通过。"
        : verifierSummary
          ? `Independent verifier failed: ${verifierSummary}`
          : "Independent verifier reported FAIL."
    );
  }
  if (needsDevice) {
    attention.push(isZh ? "建议连接真机 iPhone 完成硬件行为验证。" : "Physical iOS device verification is required.");
  }
  if (task.existing_fix_ref) {
    attention.push(
      isZh
        ? `已有候选修复: ${task.existing_fix_ref}。`
        : `Existing fix already exists: ${task.existing_fix_ref}.`
    );
  }
  if (task.last_error) {
    attention.push(isZh ? `最近错误: ${task.last_error}` : `Last error: ${task.last_error}`);
  }
  if ((task.retry_count ?? 0) >= 2) {
    attention.push(
      isZh
        ? `任务已自动重试 ${task.retry_count} 次。`
        : `Task has retried ${task.retry_count} times.`
    );
  }
  if (card?.unverified_gaps && card.unverified_gaps.length > 0) {
    for (const gap of card.unverified_gaps.slice(0, 2)) {
      attention.push(isZh ? `未验证项: ${gap}` : `Unverified gap: ${gap}`);
    }
  }

  const recentDecisions = decisions.slice(-8);
  const decisionFamily = (entry: { phase: string; decision: string }): string =>
    `${entry.phase}\u0000${entry.decision.split(":")[0]}`;
  const recentAlertDecisions = recentDecisions.filter(
    (entry, index) =>
      /fail|error|block|halt|reject|conflict/i.test(`${entry.result} ${entry.decision}`) &&
      !recentDecisions
        .slice(index + 1)
        .some((later) => decisionFamily(later) === decisionFamily(entry))
  );
  for (const entry of recentAlertDecisions.slice(-2)) {
    attention.push(`[${entry.phase}] ${entry.decision}: ${entry.result || entry.why}`);
  }

  const isIndependentlyVerified = verifierVerdict === "PASS" || verifierVerdict === "PASS+NOTES";
  let recommendedAction: string;
  if (task.status === "security_blocked") {
    recommendedAction = isZh ? "安全拦截" : "Blocked";
  } else if (hasUnresolvedConflict) {
    recommendedAction = isZh ? "先解冲突" : "Resolve Conflicts";
  } else if (unresolvedCount > 0 || task.blocker_tier === "review-threads") {
    recommendedAction = isZh ? "处理评审" : "Review Threads";
  } else if (checkSummary.failing.length > 0 || task.ci_status === "failing" || task.blocker_tier === "failing-checks") {
    recommendedAction = isZh ? "修复 CI" : "Fix CI";
  } else if (verifierVerdict === "FAIL") {
    recommendedAction = isZh ? "独立验证" : "Re-Verify";
  } else if (commentSlopCount > 0) {
    recommendedAction = isZh ? "清理注释" : "Clean Comments";
  } else if (task.existing_fix_ref && task.kind !== "pr") {
    recommendedAction = isZh ? "验证已有修复" : "Verify Fix";
  } else if (reviewDecision === "CHANGES_REQUESTED" || task.blocker_tier === "merge-gate") {
    recommendedAction = isZh ? "处理门禁" : "Merge Gate";
  } else if (task.status === "needs_decision") {
    recommendedAction = isZh ? "待拍板" : "Needs Decision";
  } else if (
    input.requireIndependentVerifier &&
    task.kind === "pr" &&
    !isIndependentlyVerified
  ) {
    recommendedAction = isZh ? "独立验证" : "Run Verify";
  } else if (needsDevice || card?.verdict === "merge_after_device_check") {
    recommendedAction = isZh ? "真机验证" : "Device Check";
  } else if (task.status === "close_recommended" || card?.verdict === "close") {
    recommendedAction = isZh ? "建议关闭" : "Close Item";
  } else if (checkSummary.pending.length > 0 || task.ci_status === "pending") {
    recommendedAction = isZh ? "等待 CI" : "Wait for CI";
  } else if (task.status === "needs_review") {
    recommendedAction = isZh ? "待复核" : "Needs Review";
  } else if (
    task.status === "ready_to_merge" ||
    task.status === "took_over_and_fixed" ||
    card?.verdict === "merge"
  ) {
    recommendedAction = isZh ? "可合并" : "Ready to Merge";
  } else if (task.status === "fix_ready_for_pr") {
    recommendedAction = isZh ? "创建 PR" : "Create PR";
  } else if (task.status === "reproduced") {
    recommendedAction = isZh ? "继续推进" : "Implement Fix";
  } else if (task.status === "needs_info") {
    recommendedAction = isZh ? "补充信息" : "Request Info";
  } else {
    recommendedAction = isZh ? "继续推进" : "Next Step";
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
