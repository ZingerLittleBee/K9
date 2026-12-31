import { appendFileSync, existsSync, mkdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { hasGitHubItem } from "./projects";
import { decisionAfterRunReason, isParkedAfterRun, openScopeGaps } from "./requirements";
import { resolveDisplayScreenshots } from "./screenshots";
import type {
  CICheckItem,
  CIStatus,
  DecisionRiskLevel,
  PRScreenRecord,
  RunResult,
  TaskKind,
  VerifierVerdict,
} from "./types";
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

export type BriefSignalTone = "pass" | "fail" | "pending" | "info";

export interface BriefSignal {
  label: string;
  tone: BriefSignalTone;
  detail?: string;
}

export interface DecisionBriefing {
  why: string;
  whatChanged: string;
  scope: string;
  files: string[];
  agentFixes: string[];
  signals: BriefSignal[];
  verified: string[];
  gaps: string[];
  tradeoffs: string[];
  attention: string[];
  recommendedAction: string;
  generatedAt: string;
  riskLevel?: DecisionRiskLevel;
  riskReason?: string;
  staleHead?: string;
}

export interface KetchupBriefingInput {
  task: {
    id: string;
    kind: TaskKind;
    number: number;
    status: string;
    head_sha?: string | null;
    accepted_head_sha?: string | null;
    url?: string | null;
    author?: string | null;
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
    decision_after_run?: string | null;
    decision_after_run_status?: string | null;
    requirements_json?: string | null;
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
  screen?: PRScreenRecord | null;
  staleHead?: string | null;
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
  actionRequired: string[];
  pending: string[];
} {
  if (!Array.isArray(checks) || checks.length === 0) {
    return { total: 0, passed: 0, failing: [], actionRequired: [], pending: [] };
  }

  const failStates = new Set([
    "FAILURE",
    "ERROR",
    "TIMED_OUT",
    "STARTUP_FAILURE",
    "CANCELLED",
  ]);
  const passStates = new Set(["SUCCESS", "NEUTRAL", "SKIPPED"]);

  let total = 0;
  let passed = 0;
  const failing: string[] = [];
  const actionRequired: string[] = [];
  const pending: string[] = [];

  for (const check of checks) {
    if (isExemptGateCheck(check.name)) {
      continue;
    }
    total += 1;
    const status = (check.status || "").trim().toUpperCase();
    const conclusion = (check.conclusion || "").trim().toUpperCase();
    if (conclusion && failStates.has(conclusion)) {
      failing.push(check.name);
    } else if (conclusion === "ACTION_REQUIRED" || status === "ACTION_REQUIRED") {
      actionRequired.push(check.name);
    } else if (conclusion && passStates.has(conclusion)) {
      passed += 1;
    } else {
      pending.push(check.name);
    }
  }

  return { total, passed, failing, actionRequired, pending };
}

const ENGINE_LABELS: Record<string, string> = { agy: "Antigravity", claude: "Claude", codex: "Codex" };

function formatListPreview(items: string[], maxItems = 5, isZh = false): string {
  if (items.length <= maxItems) {
    return items.join(isZh ? "、" : ", ");
  }
  const suffix = isZh
    ? `（其余 ${items.length - maxItems} 项）`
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

  const clean = (items: string[] | undefined): string[] =>
    (items ?? []).map((item) => item.trim()).filter(Boolean);

  const screen = !result && input.screen ? input.screen : null;
  const why = (card?.problem_solved || card?.problem_and_impact || screen?.purpose || "").trim();
  const whatChanged = (card?.solution_summary || result?.summary || screen?.summary || "").trim();
  const scope = (card?.scope_summary || "").trim();
  const cardFiles = clean(card?.files_changed);
  const files = cardFiles.length > 0 ? cardFiles : clean(screen?.files);
  const agentFixes = clean(result?.fixes_applied_by_agent);
  const gaps = clean(card?.unverified_gaps);
  const tradeoffs = clean(card?.review_caveats);
  const verified = clean(card?.verified_highlights);

  const signals: BriefSignal[] = [];
  if (checkSummary.total > 0) {
    if (checkSummary.failing.length > 0) {
      signals.push({
        label: isZh
          ? `CI ${checkSummary.failing.length} 项失败`
          : `CI ${checkSummary.failing.length} failing`,
        tone: "fail",
        detail: checkSummary.failing.join("\n"),
      });
    } else if (checkSummary.actionRequired.length > 0 || task.ci_status === "action_required") {
      signals.push({
        label: isZh
          ? `CI 待批准（${checkSummary.actionRequired.length || 1}）`
          : `CI approval needed (${checkSummary.actionRequired.length || 1})`,
        tone: "pending",
        detail: checkSummary.actionRequired.join("\n") || undefined,
      });
    } else if (checkSummary.pending.length > 0) {
      signals.push({
        label: isZh
          ? `CI ${checkSummary.passed}/${checkSummary.total} · ${checkSummary.pending.length} 项运行中`
          : `CI ${checkSummary.passed}/${checkSummary.total} · ${checkSummary.pending.length} running`,
        tone: "pending",
        detail: checkSummary.pending.join("\n"),
      });
    } else {
      signals.push({ label: `CI ${checkSummary.passed}/${checkSummary.total}`, tone: "pass" });
    }
  } else if (task.ci_status === "failing") {
    signals.push({ label: isZh ? "CI 失败" : "CI failing", tone: "fail" });
  } else if (task.ci_status === "action_required") {
    signals.push({ label: isZh ? "CI 待批准" : "CI approval needed", tone: "pending" });
  } else if (task.ci_status === "pending") {
    signals.push({ label: isZh ? "CI 运行中" : "CI running", tone: "pending" });
  } else if (task.ci_status === "passing") {
    signals.push({ label: isZh ? "CI 通过" : "CI passing", tone: "pass" });
  }

  if (screen) {
    const passed = screen.decision === "proceed";
    const screenedCount = screen.screened_files.length;
    if (screen.coverage === "unscreened") {
      signals.push({
        label: isZh ? "未预筛" : "Not screened",
        tone: "pending",
        detail: screen.reason || undefined,
      });
    } else if (screen.coverage === "since_accepted") {
      const since = (screen.since_head || "").slice(0, 7);
      signals.push({
        label: isZh
          ? `增量预筛 · ${screenedCount} 个文件`
          : `Screened ${screenedCount} file${screenedCount === 1 ? "" : "s"} changed since ${since}`,
        tone: passed ? "pass" : "info",
        detail: [
          isZh ? `自已接受的提交 ${since} 以来改动的文件：` : `Files changed since the accepted commit ${since}:`,
          ...screen.screened_files,
        ].join("\n"),
      });
    } else if (screen.coverage === "parts") {
      signals.push({
        label: isZh ? `分 ${screen.parts} 段预筛` : `Screened in ${screen.parts} parts`,
        tone: passed ? "pass" : "info",
        detail: isZh
          ? `diff 较长，K9 把 ${screenedCount} 个文件分成 ${screen.parts} 段逐段筛查。`
          : `The diff is long, so K9 screened its ${screenedCount} files in ${screen.parts} parts.`,
      });
    } else {
      signals.push({ label: isZh ? "已预筛" : "Pre-screened", tone: passed ? "pass" : "info" });
    }
    if (screen.oversized_files.length > 0) {
      signals.push({
        label: isZh
          ? `${screen.oversized_files.length} 个文件过大未筛查`
          : `${screen.oversized_files.length} file${screen.oversized_files.length === 1 ? "" : "s"} too large to screen`,
        tone: "pending",
        detail: screen.oversized_files.join("\n"),
      });
    }
  }

  if (result?.checks && result.checks.length > 0) {
    const passedChecks = result.checks.filter((check) => check.passed);
    const failedChecks = result.checks.filter((check) => !check.passed);
    signals.push({
      label: isZh
        ? `自动化验证 ${passedChecks.length}/${result.checks.length}`
        : `QA ${passedChecks.length}/${result.checks.length}`,
      tone: failedChecks.length > 0 ? "fail" : "pass",
      detail: result.checks.map((check) => `${check.passed ? "✓" : "✗"} ${check.name}`).join("\n"),
    });
  }

  if (verifierVerdict) {
    const verifierEngine = task.verifier_engine || "";
    const engineSuffix = verifierEngine ? ` · ${ENGINE_LABELS[verifierEngine] || verifierEngine}` : "";
    const passed = verifierVerdict === "PASS" || verifierVerdict === "PASS+NOTES";
    signals.push({
      label: passed
        ? isZh
          ? `独立验证通过${engineSuffix}`
          : `Verifier passed${engineSuffix}`
        : verifierVerdict === "FAIL"
          ? isZh
            ? `独立验证未通过${engineSuffix}`
            : `Verifier failed${engineSuffix}`
          : `${isZh ? "独立验证" : "Verifier"} ${verifierVerdict}${engineSuffix}`,
      tone: passed ? "pass" : verifierVerdict === "FAIL" ? "fail" : "info",
      detail: verifierSummary || undefined,
    });
    if (passed && verifierSummary) {
      verified.unshift(isZh ? `独立验证：${verifierSummary}` : `Independent verifier: ${verifierSummary}`);
    }
  }

  const resolvedShots = input.runDir ? resolveDisplayScreenshots(input.runDir) : null;
  const visualChangeFalse = resolvedShots
    ? resolvedShots.visualChangeFalse
    : result?.visual_change === false;
  const visualSkipReason =
    resolvedShots?.visualSkipReason || (result?.visual_skip_reason || "").trim();
  const effectiveShotCount =
    task.screenshot_count !== undefined && task.screenshot_count !== null
      ? task.screenshot_count
      : resolvedShots?.all.length ?? 0;

  if (visualChangeFalse) {
    signals.push({
      label: isZh ? "非视觉改动" : "Non-visual change",
      tone: "info",
      detail:
        visualSkipReason ||
        (isZh ? "已跳过模拟器截图" : "Simulator screenshots skipped"),
    });
  } else if (effectiveShotCount > 0) {
    signals.push({
      label: isZh ? `截图 ${effectiveShotCount} 张` : `${effectiveShotCount} screenshot${effectiveShotCount === 1 ? "" : "s"}`,
      tone: "info",
    });
  }

  const attention: string[] = [];
  const decisionAfterRun = decisionAfterRunReason(task);
  const parkedForDecision = isParkedAfterRun(task);
  const beforeItsRun = ["queued", "triaging", "running", "awaiting_input", "needs_decision", "failed", "stalled"].includes(
    task.status
  );
  if (decisionAfterRun && (parkedForDecision || beforeItsRun)) {
    const evidence =
      effectiveShotCount > 0 ? (isZh ? "报告和截图" : "report and screenshots") : isZh ? "报告" : "report";
    attention.push(
      parkedForDecision
        ? isZh
          ? `K9 已经跑完这个 PR，看完${evidence}后由你决定：${decisionAfterRun}`
          : `K9 ran this PR; decide after reviewing its ${evidence}: ${decisionAfterRun}`
        : isZh
          ? `跑完后等你决定：${decisionAfterRun}`
          : `Waits for your decision after the run: ${decisionAfterRun}`
    );
  }
  for (const gap of openScopeGaps({
    verifier_verdict: verifierVerdict as VerifierVerdict,
    requirements_json: task.requirements_json,
  })) {
    attention.push(isZh ? `需求没做全：${gap.text}` : `Not done yet: ${gap.text}`);
  }
  if (screen) {
    if (screen.build_files.length > 0) {
      attention.push(
        isZh
          ? `改动了构建、测试准备或 agent 指令文件：${formatListPreview(screen.build_files, 3, true)}。`
          : `Changes build, test setup or agent instruction files: ${formatListPreview(screen.build_files, 3, false)}.`
      );
    }
    for (const finding of screen.findings.slice(0, 3)) {
      attention.push(isZh ? `预筛发现：${finding}` : `Screening finding: ${finding}`);
    }
  }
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
      samplePaths.length > 0
        ? isZh
          ? `（${formatListPreview(samplePaths, 2, true)}）`
          : ` (${formatListPreview(samplePaths, 2, false)})`
        : "";
    attention.push(
      isZh
        ? `存在 ${unresolvedCount} 条未解决的评审评论${suffix}。`
        : `${unresolvedCount} unresolved review thread${unresolvedCount === 1 ? "" : "s"}${suffix}.`
    );
  }
  if (checkSummary.failing.length > 0) {
    attention.push(
      isZh
        ? `CI 失败：${formatListPreview(checkSummary.failing, 3, true)}。`
        : `Failing CI: ${formatListPreview(checkSummary.failing, 3, false)}.`
    );
  } else if (task.ci_status === "failing") {
    attention.push(isZh ? "GitHub CI 检查失败。" : "CI status is failing.");
  } else if (checkSummary.actionRequired.length > 0) {
    attention.push(
      isZh
        ? `GitHub Actions 工作流等待维护者批准：${formatListPreview(checkSummary.actionRequired, 3, true)}。`
        : `GitHub Actions workflow awaiting maintainer approval: ${formatListPreview(checkSummary.actionRequired, 3, false)}.`
    );
  } else if (task.ci_status === "action_required") {
    attention.push(
      isZh
        ? "GitHub Actions 工作流等待维护者批准后才能运行。"
        : "GitHub Actions workflow awaits maintainer approval before running."
    );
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
          ? `独立验证未通过：${verifierSummary}`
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
  const headAccepted = Boolean(task.accepted_head_sha) && task.accepted_head_sha === task.head_sha;
  let recommendedAction: string;
  if (task.status === "on_hold") {
    recommendedAction = isZh ? "等待" : "Wait";
  } else if (task.status === "security_blocked") {
    recommendedAction = isZh ? "安全拦截" : "Blocked";
  } else if (parkedForDecision || (task.status === "needs_decision" && task.kind === "pr" && !headAccepted)) {
    recommendedAction = isZh ? "待拍板" : "Needs Decision";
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
  } else if (checkSummary.actionRequired.length > 0 || task.ci_status === "action_required") {
    recommendedAction = isZh ? "批准 CI" : "Approve CI";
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
    recommendedAction =
      task.kind === "feature_eval"
        ? isZh ? "拒绝" : "Reject"
        : hasGitHubItem(task)
          ? isZh ? "建议关闭" : "Close Item"
          : isZh ? "归档" : "Archive";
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
    scope,
    files,
    agentFixes,
    signals,
    verified,
    gaps,
    tradeoffs,
    attention,
    recommendedAction,
    generatedAt: new Date().toISOString(),
    riskLevel: card?.risk_level,
    ...(card?.risk_reason?.trim() ? { riskReason: card.risk_reason.trim() } : {}),
    ...(typeof input.staleHead === "string" ? { staleHead: input.staleHead } : {}),
  };
}
