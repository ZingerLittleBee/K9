import { copyFileSync, existsSync, readdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import {
  resolveDeviceDerivedPath,
  resolveSimBuildFlags,
  resolveSimDerivedPath,
  updateAutonomyConfig,
} from "./config";
import type { K9Database } from "./db";
import {
  appendDecisionEntry,
  buildKetchupBriefing,
  readDecisionLog,
  type DecisionEntry,
} from "./decision-log";
import {
  auditDiskUsage,
  cleanSafeDiskItems,
  type DiskAuditReport,
  type DiskCleanupResult,
} from "./disk-audit";
import {
  hasSensitiveBuildFiles,
  regenerateDraftComment,
  screenPRDiff,
  summarizeDecisionCard,
  triageIssueMetadata,
} from "./dispatcher";
import { runCommand } from "./exec";
import {
  addIssueLabels,
  closeItem,
  createPullRequest,
  fetchFailedCILogs,
  fetchPRReviewThreads,
  findExistingFixesForIssue,
  getIssue,
  getItemState,
  getPR,
  getPRDiff,
  getPRFiles,
  getPRMergeInfo,
  getPRPushTarget,
  listOpenIssues,
  listOpenPRs,
  mergePR,
  postComment,
  readBackPRMergeState,
  replyToPRReviewThread,
  resolvePRReviewThread,
  retargetPRBase,
  summarizePRChecks,
  type GitHubPR,
  type GitHubReviewThread,
  type MergeMethod,
} from "./github";
import { notifyMacOS } from "./notify";
import { LESSONS_PATH, RUNS_DIR } from "./paths";
import {
  getFixCIRequestPath,
  getFollowupHistoryPath,
  getFollowupRequestPath,
  getImplementRequestPath,
  getInterrogateRequestPath,
  getProgressPath,
  getResultPath,
  getRexFinalLogPath,
  getRunDir,
  getThreadsRequestPath,
  getVerifyRequestPath,
  renderPromptFile,
} from "./prompts";
import {
  distillLessons,
  scanDiffForCommentSlop,
  type CommentSlopReport,
  type ReflectReport,
} from "./quality-gates";
import { renderHtmlReport } from "./report";
import {
  captureRexTaskTail,
  closeRexTaskTab,
  focusRexTaskTab,
  formatRexTabLabel,
  getEngineOrder,
  isRexTaskTabAlive,
  launchRexAgent,
  renameRexTaskTab,
  sendRexTaskMessage,
} from "./rex";
import { discoverSimulators } from "./sim-pool";
import type {
  AutonomyConfig,
  AutonomyLevel,
  BlockerTier,
  CICheckItem,
  DecisionCard,
  DecisionRiskLevel,
  DecisionVerdict,
  DraftRecord,
  FollowupMessage,
  K9Config,
  MergeableStatus,
  RunResult,
  RunThreadAction,
  TaskKind,
  TaskRecord,
  TaskStatus,
  VerifierVerdict,
} from "./types";
import {
  computePatchId,
  evaluatePreMergeRebase,
  orderStack,
  selectTierMajorDecision,
  type PRWatchSnapshot,
  type ReviewThreadSummary,
  type TierDecision,
} from "./watch-pr";
import {
  checkWorktreeMergeability,
  fetchOriginBranch,
  fetchOriginMain,
  inspectLocalBranch,
  isPathInsideWorktreeRoot,
  prepareIssueWorktree,
  preparePRWorktree,
  pushWorktreeWithLease,
  rebaseWorktreeOnto,
  removeWorktree,
} from "./worktree";

export type LogFn = (message: string) => void;

export async function syncSimulatorPool(config: K9Config, db: K9Database): Promise<void> {
  const devices = await discoverSimulators(config);
  db.syncSimulators(devices);
}

function draftPRHoldReason(config: K9Config): string {
  const lang = (config.report_language || "zh-CN").toLowerCase();
  if (lang.startsWith("zh")) {
    return "草稿 PR，作者尚未标记为 Ready for Review，转正后将自动唤醒。";
  }
  return "Draft PR (not yet Ready for Review); will auto-wake when ready.";
}

function isSelfAuthoredPR(config: K9Config, author?: string | null): boolean {
  const normalizedAuthor = (author || "").trim().toLowerCase();
  if (!normalizedAuthor) {
    return false;
  }
  const list = config.pr_policy?.self_authors || [];
  return list.some((entry) => entry.trim().toLowerCase() === normalizedAuthor);
}

function selfPRTrackingSummary(config: K9Config, isDraft: boolean): string {
  const lang = (config.report_language || "zh-CN").toLowerCase();
  if (lang.startsWith("zh")) {
    return isDraft
      ? "维护者本人创建的 Draft PR，仅显示并同步 CI 与冲突，不自动处理。"
      : "维护者本人创建的 PR，仅显示并同步 CI 与冲突，不自动处理。";
  }
  return isDraft
    ? "Self-authored Draft PR; tracking CI and conflicts only without automatic execution."
    : "Self-authored PR; tracking CI and conflicts only without automatic execution.";
}

function isHeldAsDraftPR(task: TaskRecord): boolean {
  if (task.hold_by !== "ai") {
    return false;
  }
  const combined = `${task.hold_reason || ""} ${task.summary || ""}`;
  return /draft pr|草稿\s*pr/i.test(combined);
}

function normalizeMergeable(value?: string | null): MergeableStatus {
  const upper = (value || "UNKNOWN").toUpperCase();
  if (upper === "MERGEABLE" || upper === "CONFLICTING") {
    return upper;
  }
  return "UNKNOWN";
}

function parseJsonSafe<T>(raw: string | null | undefined, fallback: T): T {
  if (!raw) {
    return fallback;
  }
  try {
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

function effectiveAutonomyLevel(config: K9Config, task: TaskRecord): AutonomyLevel {
  return task.autonomy_level || config.autonomy.default_level;
}

async function resolveTaskCurrentHeadSha(task: TaskRecord): Promise<string | null> {
  if (task.worktree_path && existsSync(task.worktree_path)) {
    const headRes = await runCommand(["git", "-C", task.worktree_path, "rev-parse", "HEAD"], {
      timeoutMs: 10000,
    });
    if (headRes.exitCode === 0 && headRes.stdout.trim()) {
      return headRes.stdout.trim();
    }
  }
  return task.head_sha || null;
}

async function isDocsOnlyWorktreeDiff(
  worktreePath: string | null,
  baseRef: string
): Promise<boolean> {
  if (!worktreePath || !existsSync(worktreePath)) {
    return false;
  }
  const diffRes = await runCommand(
    ["git", "-C", worktreePath, "diff", "--name-only", `${baseRef}...HEAD`],
    { timeoutMs: 10000 }
  );
  if (diffRes.exitCode !== 0) {
    return false;
  }
  const files = diffRes.stdout
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean);
  if (files.length === 0) {
    return false;
  }
  return files.every((file) => file.toLowerCase().endsWith(".md"));
}

function resolveEffectiveRiskLevel(
  task: TaskRecord,
  result?: RunResult | null
): string | null {
  const candidates: Array<unknown> = [
    result?.decision_card?.risk_level,
    result?.risk,
    parseJsonSafe<{ riskLevel?: string } | null>(task.decision_brief_json, null)?.riskLevel,
  ];
  for (const raw of candidates) {
    if (typeof raw === "string" && raw.trim()) {
      return raw.trim().toLowerCase();
    }
  }
  return null;
}

function isMediumOrHighRisk(task: TaskRecord, result?: RunResult | null): boolean {
  const risk = resolveEffectiveRiskLevel(task, result);
  return risk === "medium" || risk === "high";
}

function isAlreadyInterrogatedForHead(
  task: TaskRecord,
  currentHeadSha: string | null
): boolean {
  if (!task.interrogate_report_json) {
    return false;
  }
  const report = parseJsonSafe<{ headSha?: string | null } | null>(
    task.interrogate_report_json,
    null
  );
  if (!report) {
    return false;
  }
  if (!currentHeadSha) {
    return true;
  }
  return Boolean(report.headSha && report.headSha === currentHeadSha);
}

function resolveBaseRef(task: Pick<TaskRecord, "base_branch">): string {
  const base = (task.base_branch || "main").trim() || "main";
  return base.startsWith("origin/") ? base : `origin/${base}`;
}

function resolveVerifierHarness(config: K9Config, authorEngine?: string | null): string {
  const configured = config.autonomy.verifier_harness;
  const engines = getEngineOrder(config, configured);
  if (configured && configured !== authorEngine && config.executor.engines[configured]) {
    return configured;
  }
  const alternate = engines.find((e) => e !== authorEngine);
  if (alternate) {
    return alternate;
  }
  return configured || config.executor.active_engine;
}

function recordTaskDecision(
  taskId: string,
  entry: { phase: string; decision: string; why: string; evidence: string; result: string }
): void {
  try {
    appendDecisionEntry(getRunDir(taskId), entry);
  } catch {}
}

const lastTriagedThreadFingerprint = new Map<string, string>();

function computeThreadFingerprint(
  task: Pick<TaskRecord, "head_sha">,
  threads: ReviewThreadSummary[]
): string {
  const ids = threads
    .filter((t) => !t.isResolved)
    .map((t) => t.id)
    .sort()
    .join(",");
  return `${task.head_sha || ""}::${ids}`;
}

function refreshTaskDecisionBrief(
  config: K9Config,
  db: K9Database,
  taskId: string,
  explicitResult?: RunResult | null
): void {
  const task = db.getTask(taskId);
  if (!task) {
    return;
  }
  const runDir = getRunDir(taskId);
  let runResult: RunResult | null = explicitResult ?? null;
  if (!runResult) {
    const resultPath = getResultPath(taskId);
    if (existsSync(resultPath)) {
      try {
        runResult = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
      } catch {}
    }
  }
  const reviewThreads = parseJsonSafe<ReviewThreadSummary[]>(task.review_threads_json, []);
  const ciChecks = parseJsonSafe<CICheckItem[]>(task.ci_checks_json, []);
  const slopReport = parseJsonSafe<CommentSlopReport | null>(task.comment_slop_json, null);
  const decisions = readDecisionLog(runDir);
  try {
    const brief = buildKetchupBriefing({
      task,
      result: runResult,
      reviewThreads,
      ciChecks,
      verifierVerdict: task.verifier_verdict,
      verifierSummary: task.verifier_summary,
      decisions,
      runDir,
      language: config.report_language,
      requireIndependentVerifier: config.autonomy.require_independent_verifier,
      commentSlopMustKillCount: slopReport?.mustKillCount ?? 0,
    });
    const encoded = JSON.stringify(brief);
    if (encoded !== task.decision_brief_json) {
      db.updateTask(taskId, { decision_brief_json: encoded });
    }
  } catch {}
}

export function refreshAllActiveDecisionBriefs(config: K9Config, db: K9Database): void {
  const active = db.listTasks(false);
  for (const task of active) {
    refreshTaskDecisionBrief(config, db, task.id);
  }
}

function buildWatchSnapshotForTask(
  task: TaskRecord,
  pr?: Partial<GitHubPR>,
  threadsOverride?: ReviewThreadSummary[]
): PRWatchSnapshot {
  const checks = parseJsonSafe<CICheckItem[]>(task.ci_checks_json, []);
  const conflictFiles = parseJsonSafe<string[]>(task.conflict_files_json, []);
  const threads = threadsOverride ?? parseJsonSafe<ReviewThreadSummary[]>(task.review_threads_json, []);
  return {
    number: task.number,
    title: pr?.title ?? task.title,
    state: pr?.state ?? (task.status === "archived" ? "CLOSED" : "OPEN"),
    isDraft: pr?.isDraft ?? isHeldAsDraftPR(task),
    headRefName: pr?.headRefName ?? task.head_ref_name ?? undefined,
    baseRefName: pr?.baseRefName ?? task.base_branch ?? "main",
    headRefOid: pr?.headRefOid ?? task.head_sha,
    mergeable: pr?.mergeable ?? task.mergeable,
    mergeStateStatus: pr?.mergeStateStatus ?? task.merge_state_status,
    reviewDecision: pr?.reviewDecision ?? task.review_decision,
    localConflictFiles: task.local_merge_clean === 0 ? conflictFiles : [],
    unresolvedThreads: threads,
    unresolvedThreadsCount: threads.length,
    checks,
  };
}

function toReviewThreadSummaries(threads: GitHubReviewThread[]): ReviewThreadSummary[] {
  return threads.map((t) => ({
    id: t.id,
    commentId: t.commentId,
    path: t.path || null,
    line: t.line,
    author: t.author,
    isBot: t.isBot,
    isBugbot: t.isBugbot,
    body: t.body,
    url: t.url || null,
    updatedAt: t.updatedAt || null,
    isOutdated: t.isOutdated,
    commentsCount: t.commentsCount,
    isResolved: false,
  }));
}

async function syncPRWatchMetadata(
  config: K9Config,
  db: K9Database,
  taskId: string,
  pr: GitHubPR,
  options: { fetchThreads?: boolean; log?: LogFn } = {}
): Promise<TierDecision | null> {
  const existing = db.getTask(taskId);
  if (!existing) {
    return null;
  }

  let threads = parseJsonSafe<ReviewThreadSummary[]>(existing.review_threads_json, []);
  if (options.fetchThreads !== false) {
    try {
      const liveThreads = await fetchPRReviewThreads(config.repo, pr.number);
      threads = toReviewThreadSummaries(liveThreads);
    } catch {}
  }

  const snapshot = buildWatchSnapshotForTask(existing, pr, threads);
  const decision = selectTierMajorDecision([snapshot]);

  const baseBranch = pr.baseRefName || existing.base_branch || "main";
  const headRefName = pr.headRefName || existing.head_ref_name || null;
  const reviewDecision = pr.reviewDecision ?? existing.review_decision ?? null;
  const threadsJson = JSON.stringify(threads);

  const patch: Partial<TaskRecord> = {};
  if (existing.base_branch !== baseBranch) {
    patch.base_branch = baseBranch;
  }
  if (existing.head_ref_name !== headRefName) {
    patch.head_ref_name = headRefName;
  }
  if (existing.review_decision !== reviewDecision) {
    patch.review_decision = reviewDecision;
  }
  if (existing.unresolved_threads_count !== threads.length) {
    patch.unresolved_threads_count = threads.length;
  }
  if (existing.review_threads_json !== threadsJson) {
    patch.review_threads_json = threadsJson;
  }
  if (existing.blocker_tier !== decision.tier) {
    patch.blocker_tier = decision.tier;
  }

  if (Object.keys(patch).length > 0) {
    db.updateTask(taskId, patch);
  }
  refreshTaskDecisionBrief(config, db, taskId);

  return decision;
}

function syncAllPRStacks(db: K9Database): void {
  const activePRs = db
    .listTasks(false)
    .filter((t) => t.kind === "pr" && Boolean(t.head_ref_name));
  if (activePRs.length === 0) {
    return;
  }
  const nodes = orderStack(
    activePRs.map((t) => ({
      number: t.number,
      headRefName: t.head_ref_name!,
      baseRefName: t.base_branch || "main",
      state: "OPEN",
    })),
    "main"
  );
  const byNumber = new Map(nodes.map((n) => [n.number, n]));
  for (const task of activePRs) {
    const node = byNumber.get(task.number);
    if (!node) {
      continue;
    }
    const parentTaskId = node.parentPrNumber !== null ? `pr-${node.parentPrNumber}` : null;
    const stackId = node.stackTotal > 1 ? node.stackId : null;
    const stackOrder = node.stackTotal > 1 ? node.stackOrder : null;
    const stackTotal = node.stackTotal > 1 ? node.stackTotal : null;
    if (
      task.parent_task_id !== parentTaskId ||
      task.stack_id !== stackId ||
      task.stack_order !== stackOrder ||
      task.stack_total !== stackTotal
    ) {
      db.updateTask(task.id, {
        parent_task_id: parentTaskId,
        stack_id: stackId,
        stack_order: stackOrder,
        stack_total: stackTotal,
      });
    }
  }
}

async function syncPRMergeState(
  config: K9Config,
  db: K9Database,
  taskId: string,
  pr: Pick<GitHubPR, "number" | "mergeable" | "mergeStateStatus"> & { baseRefName?: string }
): Promise<void> {
  const existing = db.getTask(taskId);
  if (!existing) {
    return;
  }

  let mergeable = normalizeMergeable(pr.mergeable);
  let mergeStateStatus = pr.mergeStateStatus ? pr.mergeStateStatus.toUpperCase() : null;
  if (mergeable === "UNKNOWN" || !mergeStateStatus || mergeStateStatus === "UNKNOWN") {
    try {
      const info = await getPRMergeInfo(config.repo, pr.number);
      mergeable = info.mergeable;
      mergeStateStatus = info.mergeStateStatus;
    } catch {}
  }

  let localMergeClean: number | null = null;
  let conflictFilesJson: string | null = null;
  if (existing.worktree_path && existsSync(existing.worktree_path)) {
    try {
      const baseBranch = pr.baseRefName || existing.base_branch || "main";
      const baseRef = baseBranch.startsWith("origin/") ? baseBranch : `origin/${baseBranch}`;
      if (baseBranch !== "main") {
        await fetchOriginBranch(config.repo_path, baseBranch);
      }
      const check = await checkWorktreeMergeability(existing.worktree_path, baseRef);
      localMergeClean = check.clean ? 1 : 0;
      conflictFilesJson = JSON.stringify(check.conflictFiles);
    } catch {}
  }

  if (
    existing.mergeable !== mergeable ||
    existing.merge_state_status !== mergeStateStatus ||
    existing.local_merge_clean !== localMergeClean ||
    existing.conflict_files_json !== conflictFilesJson
  ) {
    db.updateTaskMergeState(taskId, {
      mergeable,
      merge_state_status: mergeStateStatus,
      local_merge_clean: localMergeClean,
      conflict_files_json: conflictFilesJson,
    });
  }
}

export async function enqueuePR(
  config: K9Config,
  db: K9Database,
  prNumber: number,
  options: { preferredEngine?: string | null; force?: boolean; fromPoll?: boolean; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const pr = await getPR(config.repo, prNumber);
  const taskId = `pr-${pr.number}`;
  const ci = summarizePRChecks(pr.statusCheckRollup);
  const ciChecksJson = JSON.stringify(ci.checks);
  const existing = db.getTask(taskId);

  if (
    options.fromPoll &&
    !options.force &&
    isSelfAuthoredPR(config, pr.author?.login) &&
    config.pr_policy.self_pr_mode === "track_only"
  ) {
    const trackingSummary = selfPRTrackingSummary(config, Boolean(pr.isDraft));
    const task = db.upsertTask({
      id: taskId,
      kind: "pr",
      number: pr.number,
      title: pr.title,
      url: pr.url,
      author: pr.author?.login || "unknown",
      head_sha: pr.headRefOid,
      status: "tracking",
      summary: trackingSummary,
    });
    db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
    await syncPRMergeState(config, db, taskId, pr);
    log(`Tracking self-authored ${taskId} (display only)`);
    return db.getTask(taskId) || task;
  }

  if (
    existing &&
    (existing.status === "running" || existing.status === "awaiting_input") &&
    existing.head_sha === pr.headRefOid &&
    !options.force
  ) {
    db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
    await syncPRMergeState(config, db, taskId, pr);
    return db.getTask(taskId) || existing;
  }

  if (existing && (existing.status === "running" || existing.status === "awaiting_input")) {
    await stopOwnedRexSession(existing);
    db.releaseSimulator(taskId);
    notifiedInputForTask.delete(taskId);
    lastTailHash.delete(taskId);
    db.updateTask(taskId, {
      rex_session_id: null,
      rex_window_id: null,
      rex_session_label: null,
      simulator_udid: null,
      progress_percent: 0,
      progress_step: null,
      live_activity: null,
      screenshot_count: 0,
      last_activity_at: null,
      finished_at: null,
    });
  }

  if (pr.isDraft && !options.force) {
    const reason = draftPRHoldReason(config);
    const task = db.upsertTask({
      id: taskId,
      kind: "pr",
      number: pr.number,
      title: pr.title,
      url: pr.url,
      author: pr.author?.login || "unknown",
      head_sha: pr.headRefOid,
      status: "on_hold",
      summary: reason,
    });
    db.updateTask(taskId, {
      hold_by: "ai",
      hold_reason: reason,
      hold_previous_status: null,
      hold_comment_count: pr.commentsCount,
    });
    db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
    await syncPRMergeState(config, db, taskId, pr);
    log(`Placed ${taskId} on hold (Draft PR)`);
    return db.getTask(taskId) || task;
  }

  let files: string[] = [];
  let diff = "";
  try {
    [files, diff] = await Promise.all([
      getPRFiles(config.repo, pr.number),
      getPRDiff(config.repo, pr.number),
    ]);
  } catch (err) {
    log(`Could not fetch diff for ${taskId}: ${err instanceof Error ? err.message : String(err)}`);
  }

  let screenSummary = "Queued for PR verification";
  if (!options.force) {
    try {
      const outcome = await screenPRDiff(config, pr, files, diff);
      const screen = outcome.result;
      const findings = Array.isArray(screen.security_findings) ? screen.security_findings : [];
      const draftComment = typeof screen.draft_comment === "string" ? screen.draft_comment : "";
      screenSummary = `[${outcome.provider}] ${screen.summary || "Screened"}`;
      log(`Screened ${taskId} -> ${screen.decision} via ${outcome.provider}`);

      if (screen.decision !== "proceed") {
        const mappedStatus: TaskStatus =
          screen.decision === "on_hold"
            ? "on_hold"
            : screen.decision === "needs_decision"
              ? "needs_decision"
              : screen.decision === "security_blocked" || screen.decision === "close_recommended"
                ? screen.decision
                : "needs_decision";

        const aiHoldReason =
          (typeof screen.hold_reason === "string" && screen.hold_reason.trim()) ||
          screen.summary ||
          "Automatically placed on hold by AI";

        const detailText =
          mappedStatus === "on_hold"
            ? aiHoldReason
            : mappedStatus === "needs_decision"
              ? `Needs decision: ${screen.decision_reason || screen.summary}`
              : screenSummary;

        const task = db.upsertTask({
          id: taskId,
          kind: "pr",
          number: pr.number,
          title: pr.title,
          url: pr.url,
          author: pr.author?.login || "unknown",
          head_sha: pr.headRefOid,
          status: mappedStatus,
          summary: detailText,
        });

        const reportStatus =
          mappedStatus === "security_blocked"
            ? "security_blocked"
            : mappedStatus === "close_recommended"
              ? "close_recommended"
              : "needs_review";

        const reportPath = renderHtmlReport(task, {
          task_id: taskId,
          kind: "pr_qa",
          engine: outcome.provider,
          status: reportStatus,
          summary: detailText,
          details_markdown: [
            `Decision: ${screen.decision}`,
            mappedStatus === "on_hold" ? `\n## Hold Reason\n${aiHoldReason}` : "",
            screen.decision_reason ? `\n## Why Maintainer Decision Is Needed\n${screen.decision_reason}` : "",
            findings.length > 0
              ? `\n## Security Findings\n${findings.map((f) => `- ${f}`).join("\n")}`
              : "",
            files.length > 0 ? `\n## Changed Files (${files.length})\n${files.map((f) => `- ${f}`).join("\n")}` : "",
          ]
            .filter(Boolean)
            .join("\n"),
          draft_github_comment: draftComment,
        });

        db.updateTask(taskId, {
          report_path: reportPath,
          finished_at: new Date().toISOString(),
          hold_by: mappedStatus === "on_hold" ? "ai" : null,
          hold_reason: mappedStatus === "on_hold" ? aiHoldReason : null,
          hold_previous_status: null,
          hold_comment_count: mappedStatus === "on_hold" ? pr.commentsCount : null,
        });
        db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
        await syncPRMergeState(config, db, taskId, pr);

        if (mappedStatus === "close_recommended" && draftComment.trim()) {
          db.createDraft({
            task_id: taskId,
            target_type: "pr",
            target_number: pr.number,
            kind: "close",
            body: draftComment.trim(),
          });
        }

        if (config.notifications.macos_popup && mappedStatus !== "on_hold") {
          notifyMacOS(`K9 · ${taskId} (${mappedStatus})`, detailText, pr.title);
        }
        return db.getTask(taskId) || task;
      }
    } catch (err) {
      const errMsg = err instanceof Error ? err.message : String(err);
      log(`PR pre-screen error for ${taskId}: ${errMsg}`);
      if (hasSensitiveBuildFiles(files)) {
        const task = db.upsertTask({
          id: taskId,
          kind: "pr",
          number: pr.number,
          title: pr.title,
          url: pr.url,
          author: pr.author?.login || "unknown",
          head_sha: pr.headRefOid,
          status: "security_blocked",
          summary: `Blocked: touches build/script files and API pre-screen failed (${errMsg.slice(0, 90)})`,
        });
        db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
        await syncPRMergeState(config, db, taskId, pr);
        if (config.notifications.macos_popup) {
          notifyMacOS(`K9 · ${taskId} Blocked`, "Build/script changes could not be pre-screened", pr.title);
        }
        return db.getTask(taskId) || task;
      }
    }
  }

  const task = db.upsertTask({
    id: taskId,
    kind: "pr",
    number: pr.number,
    title: pr.title,
    url: pr.url,
    author: pr.author?.login || "unknown",
    head_sha: pr.headRefOid,
    status: "queued",
    engine: options.preferredEngine || existing?.engine || null,
    summary: screenSummary,
  });
  db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
  await fetchOriginMain(config.repo_path);
  await syncPRMergeState(config, db, taskId, pr);
  await syncPRWatchMetadata(config, db, taskId, pr, { log });
  syncAllPRStacks(db);
  recordTaskDecision(taskId, {
    phase: "triage",
    decision: "queued",
    why: screenSummary,
    evidence: `base=${pr.baseRefName || "main"} sha=${(pr.headRefOid || "").slice(0, 7)}`,
    result: "queued",
  });
  refreshTaskDecisionBrief(config, db, taskId);

  log(`Queued ${taskId} (${pr.title})`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export async function enqueueIssue(
  config: K9Config,
  db: K9Database,
  issueNumber: number,
  options: { preferredEngine?: string | null; force?: boolean; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const issue = await getIssue(config.repo, issueNumber);
  const taskId = `issue-${issue.number}`;
  const existing = db.getTask(taskId);
  if (existing && (existing.status === "running" || existing.status === "awaiting_input")) {
    return existing;
  }

  let kind: TaskKind = "issue_bug";
  let action: "dispatch_repro" | "needs_info" | "needs_decision" | "on_hold" = "needs_decision";
  let summary = "Awaiting screening";
  let decisionReason = "";
  let holdReason = "";
  let draftFollowup = "";
  let providerName = "manual";
  let existingFixRef: string | null = null;
  try {
    const existingFix = await findExistingFixesForIssue(config.repo, issue.number, config.repo_path);
    if (existingFix) {
      existingFixRef = `${existingFix.ref} (${existingFix.title.slice(0, 90)})`;
      log(`Detected existing fix candidate for ${taskId}: ${existingFixRef}`);
    }
  } catch {}

  if (options.force) {
    const labelNames = new Set((issue.labels || []).map((l) => l.name.toLowerCase()));
    kind = labelNames.has("enhancement") ? "issue_feature" : "issue_bug";
    action = "dispatch_repro";
    summary = "Approved by maintainer for execution";
  } else {
    try {
      const outcome = await triageIssueMetadata(config, issue);
      const decision = outcome.result;
      providerName = outcome.provider;
      summary = `[${outcome.provider}] ${decision.summary || "Triaged"}`;
      action =
        decision.action === "dispatch_repro" ||
        decision.action === "needs_info" ||
        decision.action === "needs_decision" ||
        decision.action === "on_hold"
          ? decision.action
          : "needs_decision";
      decisionReason = typeof decision.decision_reason === "string" ? decision.decision_reason : "";
      holdReason = typeof decision.hold_reason === "string" ? decision.hold_reason.trim() : "";
      draftFollowup = typeof decision.draft_followup === "string" ? decision.draft_followup : "";

      if (decision.kind === "feature") {
        kind = "issue_feature";
        await addIssueLabels(config.repo, issue.number, ["enhancement"]);
      } else if (decision.kind === "question") {
        kind = "issue_question";
        await addIssueLabels(config.repo, issue.number, ["question"]);
      } else if (decision.kind === "duplicate") {
        kind = "issue_question";
        await addIssueLabels(config.repo, issue.number, ["duplicate"]);
      } else {
        kind = "issue_bug";
        await addIssueLabels(config.repo, issue.number, ["bug"]);
      }
      log(`Triaged ${taskId} -> ${decision.kind} / ${decision.action} via ${outcome.provider}`);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      log(`API triage failed for ${taskId}: ${msg}`);
      action = "needs_decision";
      decisionReason = `API screening unavailable (${msg.slice(0, 100)})`;
      summary = decisionReason;
    }
  }

  if (action === "needs_info") {
    const task = db.upsertTask({
      id: taskId,
      kind,
      number: issue.number,
      title: issue.title,
      url: issue.url,
      author: issue.author?.login || "unknown",
      status: "needs_info",
      summary,
    });
    if (draftFollowup.trim()) {
      db.createDraft({
        task_id: taskId,
        target_type: "issue",
        target_number: issue.number,
        kind: "comment",
        body: draftFollowup.trim(),
      });
    }
    await addIssueLabels(config.repo, issue.number, ["needs-info"]);
    if (config.notifications.macos_popup) {
      notifyMacOS("K9 · Issue Needs Info", `#${issue.number} ${issue.title}`, "Draft ready in Inbox");
    }
    return task;
  }

  if (action === "needs_decision") {
    const detail = decisionReason ? `Needs decision: ${decisionReason}` : summary;
    const task = db.upsertTask({
      id: taskId,
      kind,
      number: issue.number,
      title: issue.title,
      url: issue.url,
      author: issue.author?.login || "unknown",
      status: "needs_decision",
      summary: detail,
    });
    const reportPath = renderHtmlReport(task, {
      task_id: taskId,
      kind: kind === "issue_feature" ? "issue_feature" : "issue_repro",
      engine: providerName,
      status: "needs_review",
      summary: detail,
      details_markdown: [
        `## Issue Summary\n${summary}`,
        decisionReason ? `\n## Why Maintainer Decision Is Needed\n${decisionReason}` : "",
        `\n## Next Step\nPress [y] in K9 board (or run \`k9 run ${taskId}\`) to dispatch to Rex, or press [x] to skip.`,
      ]
        .filter(Boolean)
        .join("\n"),
      draft_github_comment: draftFollowup || "",
    });
    db.updateTask(taskId, { report_path: reportPath });
    if (kind === "issue_feature") {
      await addIssueLabels(config.repo, issue.number, ["needs-review"]);
    }
    if (config.notifications.macos_popup) {
      notifyMacOS("K9 · Needs Decision", `#${issue.number} ${issue.title}`, decisionReason || summary);
    }
    return db.getTask(taskId) || task;
  }

  if (action === "on_hold") {
    const effectiveHoldReason = holdReason || summary;
    const task = db.upsertTask({
      id: taskId,
      kind,
      number: issue.number,
      title: issue.title,
      url: issue.url,
      author: issue.author?.login || "unknown",
      status: "on_hold",
      summary: effectiveHoldReason,
    });
    db.updateTask(taskId, {
      hold_by: "ai",
      hold_reason: effectiveHoldReason,
      hold_previous_status: null,
      hold_comment_count: issue.commentsCount,
    });
    if (draftFollowup.trim()) {
      db.createDraft({
        task_id: taskId,
        target_type: "issue",
        target_number: issue.number,
        kind: "comment",
        body: draftFollowup.trim(),
      });
    }
    return db.getTask(taskId) || task;
  }

  const task = db.upsertTask({
    id: taskId,
    kind,
    number: issue.number,
    title: issue.title,
    url: issue.url,
    author: issue.author?.login || "unknown",
    status: "queued",
    engine: options.preferredEngine || existing?.engine || null,
    summary,
  });
  if (existingFixRef) {
    db.updateTask(taskId, { existing_fix_ref: existingFixRef });
  }
  recordTaskDecision(taskId, {
    phase: "triage",
    decision: action,
    why: summary,
    evidence: existingFixRef ? `existing_fix=${existingFixRef}` : `kind=${kind}`,
    result: "queued",
  });
  refreshTaskDecisionBrief(config, db, taskId);

  log(`Queued ${taskId} (${kind})`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export async function approveTaskForExecution(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { preferredEngine?: string | null; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.status === "running" || task.status === "awaiting_input") {
    return task;
  }
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);
  db.updateTask(taskId, {
    status: "queued",
    engine: options.preferredEngine || task.engine || null,
    progress_percent: 0,
    progress_step: null,
    live_activity: null,
    screenshot_count: 0,
    last_activity_at: null,
    finished_at: null,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
    retry_count: 0,
    last_retry_at: null,
    last_error: null,
    summary: "Approved by maintainer, queued for Rex execution",
  });
  log(`Approved ${taskId} for Rex execution`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

const MAX_SNAPSHOT_FOLLOWUP_MESSAGES = 40;

function makeFollowupMessageId(prefix: "u" | "a"): string {
  return `${prefix}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
}

function normalizeFollowupMessage(raw: unknown): FollowupMessage | null {
  if (!raw || typeof raw !== "object") {
    return null;
  }
  const item = raw as Record<string, unknown>;
  const id = typeof item.id === "string" ? item.id.trim() : "";
  const role = item.role === "user" || item.role === "assistant" ? item.role : null;
  const createdAt = typeof item.createdAt === "string" ? item.createdAt : "";
  if (!id || !role || !createdAt) {
    return null;
  }
  const content = typeof item.content === "string" ? item.content : "";
  const attachments = Array.isArray(item.attachments)
    ? item.attachments.filter((v): v is string => typeof v === "string" && v.trim().length > 0)
    : [];
  const msg: FollowupMessage = {
    id,
    role,
    content,
    attachments,
    createdAt,
  };
  if (item.status === "running" || item.status === "done" || item.status === "failed") {
    msg.status = item.status;
  }
  if (item.commitSha !== undefined) {
    msg.commitSha =
      typeof item.commitSha === "string" && item.commitSha.trim() ? item.commitSha.trim() : null;
  }
  if (Array.isArray(item.newScreenshots)) {
    msg.newScreenshots = item.newScreenshots.filter(
      (v): v is string => typeof v === "string" && v.trim().length > 0
    );
  }
  if (item.engine !== undefined) {
    msg.engine = typeof item.engine === "string" && item.engine.trim() ? item.engine.trim() : null;
  }
  return msg;
}

export function getFollowupHistory(taskId: string): FollowupMessage[] {
  const historyPath = getFollowupHistoryPath(taskId);
  if (!existsSync(historyPath)) {
    return [];
  }
  try {
    const parsed = JSON.parse(readFileSync(historyPath, "utf8")) as unknown;
    if (!Array.isArray(parsed)) {
      return [];
    }
    const out: FollowupMessage[] = [];
    for (const entry of parsed) {
      const normalized = normalizeFollowupMessage(entry);
      if (normalized) {
        out.push(normalized);
      }
    }
    return out;
  } catch {
    return [];
  }
}

function writeFollowupHistory(taskId: string, messages: FollowupMessage[]): void {
  const historyPath = getFollowupHistoryPath(taskId);
  const tmpPath = `${historyPath}.tmp`;
  writeFileSync(tmpPath, `${JSON.stringify(messages, null, 2)}\n`, "utf8");
  renameSync(tmpPath, historyPath);
}

function serializeSnapshotFollowupMessages(messages: FollowupMessage[]): string | null {
  if (messages.length === 0) {
    return null;
  }
  return JSON.stringify(messages.slice(-MAX_SNAPSHOT_FOLLOWUP_MESSAGES));
}

function extractFollowupReply(result: RunResult): string {
  const candidates = [
    result.reply,
    result.summary,
    result.fix_summary,
    result.decision_card?.solution_summary,
    result.decision_card?.problem_solved,
  ];
  for (const candidate of candidates) {
    if (typeof candidate === "string" && candidate.trim()) {
      return candidate.trim();
    }
  }
  return `Finished (${result.status})`;
}

function extractFollowupScreenshots(taskId: string, result: RunResult): string[] {
  if (result.visual_change === false) {
    return [];
  }
  const runDir = getRunDir(taskId);
  const seen = new Set<string>();
  const out: string[] = [];
  const pushShot = (raw: string | undefined) => {
    if (typeof raw !== "string" || !raw.trim()) {
      return;
    }
    const name = basename(raw.trim());
    if (!name || seen.has(name)) {
      return;
    }
    if (!existsSync(join(runDir, name))) {
      return;
    }
    seen.add(name);
    out.push(name);
  };
  if (Array.isArray(result.screenshots)) {
    for (const shot of result.screenshots) {
      pushShot(shot);
    }
  }
  const checks = Array.isArray(result.checks) ? result.checks : [];
  for (const check of checks) {
    if (check.phase === "before") {
      continue;
    }
    if (
      typeof check.screenshot === "string" &&
      /^(before|repro)-/i.test(basename(check.screenshot.trim()))
    ) {
      continue;
    }
    pushShot(check.screenshot);
  }
  return out;
}

async function resolveFollowupCommitSha(
  result: RunResult,
  task: TaskRecord,
  headShaBefore: string | null
): Promise<string | null> {
  if (typeof result.local_commit_sha === "string" && result.local_commit_sha.trim()) {
    return result.local_commit_sha.trim();
  }
  if (typeof result.fix_commit === "string" && result.fix_commit.trim()) {
    return result.fix_commit.trim();
  }
  if (headShaBefore && task.worktree_path && existsSync(task.worktree_path)) {
    const res = await runCommand(["git", "-C", task.worktree_path, "rev-parse", "HEAD"], {
      timeoutMs: 10000,
    });
    const headAfter = res.exitCode === 0 ? res.stdout.trim() : "";
    if (headAfter && headAfter !== headShaBefore) {
      return headAfter;
    }
  }
  return null;
}

function updateRunningFollowupEngine(taskId: string, engine: string | null): string | undefined {
  if (!engine) {
    return undefined;
  }
  const history = getFollowupHistory(taskId);
  let changed = false;
  for (let i = history.length - 1; i >= 0; i -= 1) {
    const item = history[i];
    if (item.role === "assistant" && item.status === "running") {
      if (item.engine !== engine) {
        history[i] = { ...item, engine };
        changed = true;
      }
      break;
    }
  }
  if (!changed) {
    return undefined;
  }
  writeFollowupHistory(taskId, history);
  return serializeSnapshotFollowupMessages(history) ?? undefined;
}

async function completePendingFollowupMessage(
  task: TaskRecord,
  result: RunResult,
  finishedAt: string,
  headShaBefore: string | null
): Promise<string | undefined> {
  const history = getFollowupHistory(task.id);
  let targetIdx = -1;
  for (let i = history.length - 1; i >= 0; i -= 1) {
    if (history[i].role === "assistant" && history[i].status === "running") {
      targetIdx = i;
      break;
    }
  }
  if (targetIdx < 0) {
    return undefined;
  }
  const isFailed = result.status === "failed";
  const replyText = extractFollowupReply(result);
  const newScreenshots = extractFollowupScreenshots(task.id, result);
  const commitSha = await resolveFollowupCommitSha(result, task, headShaBefore);
  const existing = history[targetIdx];
  history[targetIdx] = {
    ...existing,
    content: isFailed ? replyText || "Agent run failed" : replyText,
    createdAt: finishedAt,
    status: isFailed ? "failed" : "done",
    commitSha,
    newScreenshots,
    engine: result.engine || task.engine || existing.engine || null,
  };
  writeFollowupHistory(task.id, history);
  return serializeSnapshotFollowupMessages(history) ?? undefined;
}

function failPendingFollowupMessages(taskId: string, errorMessage: string): string | undefined {
  const history = getFollowupHistory(taskId);
  const nowIso = new Date().toISOString();
  const cleanMsg = errorMessage.trim() || "Agent run failed";
  let changed = false;
  for (let i = 0; i < history.length; i += 1) {
    if (history[i].role === "assistant" && history[i].status === "running") {
      history[i] = {
        ...history[i],
        content: cleanMsg,
        createdAt: nowIso,
        status: "failed",
      };
      changed = true;
    }
  }
  if (!changed) {
    return undefined;
  }
  writeFollowupHistory(taskId, history);
  return serializeSnapshotFollowupMessages(history) ?? undefined;
}

export async function skipTaskAction(
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): Promise<TaskRecord> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  db.dismissPendingDraftsForTask(taskId);
  clearPendingRequestFiles(taskId);
  const failedFollowupJson = failPendingFollowupMessages(taskId, "Skipped and archived by maintainer");
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  const updated = db.updateTask(taskId, {
    status: "archived",
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    live_activity: null,
    ci_fix_loop_active: 0,
    ci_fix_watched_sha: null,
    ci_fix_pushed_at: null,
    ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
    summary: "Skipped and archived by maintainer",
  })!;
  log(`Skipped and archived ${taskId}`);
  return updated;
}

export async function killTaskSession(
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): Promise<TaskRecord> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  clearPendingRequestFiles(taskId);
  const failedFollowupJson = failPendingFollowupMessages(taskId, "Stopped by maintainer from K9 board");
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);
  const updated = db.updateTask(taskId, {
    status: "stalled",
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    live_activity: null,
    ci_fix_loop_active: 0,
    ci_fix_watched_sha: null,
    ci_fix_pushed_at: null,
    ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
    progress_step: "Stopped by maintainer",
    summary: "Stopped by maintainer from K9 board",
  })!;
  log(`Stopped Rex session for ${taskId}`);
  return updated;
}

export async function rerunTaskAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { preferredEngine?: string | null; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);
  const nextEngine = options.preferredEngine || config.executor.active_engine;
  const failedFollowupJson = failPendingFollowupMessages(taskId, `Superseded by rerun with ${nextEngine}`);
  db.updateTask(taskId, {
    status: "queued",
    engine: nextEngine,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    progress_percent: 0,
    progress_step: null,
    live_activity: null,
    screenshot_count: 0,
    last_activity_at: null,
    finished_at: null,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
    ci_fix_loop_active: 0,
    ci_fix_watched_sha: null,
    ci_fix_pushed_at: null,
    retry_count: 0,
    last_retry_at: null,
    last_error: null,
    ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
    summary: `Re-queued with engine ${nextEngine}`,
  });
  log(`Re-running ${taskId} with engine ${nextEngine}`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export async function dispatchQueuedTasks(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<void> {
  await syncSimulatorPool(config, db);
  const all = db.listTasks(false);
  const queued = all.filter((t) => t.status === "queued");
  if (queued.length === 0) {
    return;
  }

  const priority = (t: TaskRecord): number => {
    if (t.kind === "pr") return 0;
    if (t.kind === "issue_bug") return 1;
    return 2;
  };
  queued.sort((a, b) => priority(a) - priority(b) || a.created_at.localeCompare(b.created_at));

  for (const task of queued) {
    if (db.countRunningTasks() >= config.max_concurrency) {
      break;
    }

    const followupReqPath = getFollowupRequestPath(task.id);
    const isFollowupMode = existsSync(followupReqPath);
    const threadsReqPath = getThreadsRequestPath(task.id);
    const isThreadsMode = !isFollowupMode && task.kind === "pr" && existsSync(threadsReqPath);
    const verifyReqPath = getVerifyRequestPath(task.id);
    const isVerifyMode = !isFollowupMode && !isThreadsMode && existsSync(verifyReqPath);
    const interrogateReqPath = getInterrogateRequestPath(task.id);
    const isInterrogateMode =
      !isFollowupMode && !isThreadsMode && !isVerifyMode && existsSync(interrogateReqPath);
    const fixCIReqPath = getFixCIRequestPath(task.id);
    const isFixCIMode =
      !isFollowupMode &&
      !isThreadsMode &&
      !isVerifyMode &&
      !isInterrogateMode &&
      task.kind === "pr" &&
      existsSync(fixCIReqPath);
    const implementReqPath = getImplementRequestPath(task.id);
    const isImplementMode =
      !isFollowupMode &&
      !isThreadsMode &&
      !isVerifyMode &&
      !isInterrogateMode &&
      !isFixCIMode &&
      task.kind !== "pr" &&
      task.kind !== "local" &&
      existsSync(implementReqPath);
    const isLocalMode =
      !isFollowupMode && !isVerifyMode && !isInterrogateMode && task.kind === "local";
    const needsSim =
      !isInterrogateMode &&
      (task.kind === "pr" ||
        task.kind === "issue_bug" ||
        isLocalMode ||
        isImplementMode ||
        isFollowupMode ||
        isThreadsMode ||
        isVerifyMode);
    let simUdid = task.simulator_udid;

    if (needsSim) {
      const lease = db.acquireSimulator(task.id);
      if (!lease) {
        log(`Waiting for free simulator for ${task.id}`);
        continue;
      }
      simUdid = lease.udid;
    }

    try {
      let worktreePath = config.repo_path;
      let branchName: string | null = task.branch_name || null;
      const baseRef = resolveBaseRef(task);
      let body = "";
      let priorFindings = "(none)";
      let maintainerGuidance = "(none)";
      let attachedScreenshots = "(none)";
      let followupMessage = "";
      let failedCISummary = "(none)";
      let mergeConflictSummary = `No merge conflicts with ${baseRef}.`;
      let reviewThreadsSummary = "(none)";
      let openInRexAfterLaunch = false;
      let forceFreshRexTab = false;
      let preferredRunEngine = task.engine;

      if (isFollowupMode) {
        if (task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName =
            task.branch_name || (task.kind === "pr" ? `k9/pr-${task.number}` : `k9/issue-${task.number}`);
        } else if (task.kind === "pr") {
          const wt = await preparePRWorktree(config, task.number);
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        } else {
          const wt = await prepareIssueWorktree(config, task.number, { baseRef });
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
        try {
          const reqData = JSON.parse(readFileSync(followupReqPath, "utf8")) as {
            message?: string;
            screenshots?: Array<{ filename: string; path: string; caption?: string | null }>;
            prior_findings?: string;
            open_in_rex?: boolean;
          };
          followupMessage = (reqData.message || "").trim();
          if (reqData.prior_findings && reqData.prior_findings.trim()) {
            priorFindings = reqData.prior_findings.trim();
          }
          if (Array.isArray(reqData.screenshots) && reqData.screenshots.length > 0) {
            attachedScreenshots = reqData.screenshots
              .map(
                (shot, idx) =>
                  `${idx + 1}. \`${shot.path}\` (${shot.filename})${shot.caption ? `: ${shot.caption}` : ""}`
              )
              .join("\n");
          }
          openInRexAfterLaunch = Boolean(reqData.open_in_rex);
        } catch {}
      } else if (isThreadsMode) {
        if (task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || `k9/pr-${task.number}`;
        } else {
          const wt = await preparePRWorktree(config, task.number);
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
        try {
          const reqData = JSON.parse(readFileSync(threadsReqPath, "utf8")) as {
            threads_summary?: string;
            guidance?: string;
          };
          if (reqData.threads_summary && reqData.threads_summary.trim()) {
            reviewThreadsSummary = reqData.threads_summary.trim();
          }
          if (reqData.guidance && reqData.guidance.trim()) {
            maintainerGuidance = reqData.guidance.trim();
          }
        } catch {}
      } else if (isVerifyMode) {
        forceFreshRexTab = true;
        if (task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || (task.kind === "pr" ? `k9/pr-${task.number}` : `k9/issue-${task.number}`);
        } else if (task.kind === "pr") {
          const wt = await preparePRWorktree(config, task.number);
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
        try {
          const reqData = JSON.parse(readFileSync(verifyReqPath, "utf8")) as {
            verifier_engine?: string;
            prior_findings?: string;
          };
          if (reqData.verifier_engine) {
            preferredRunEngine = reqData.verifier_engine;
          }
          if (reqData.prior_findings && reqData.prior_findings.trim()) {
            priorFindings = reqData.prior_findings.trim();
          }
        } catch {}
      } else if (isInterrogateMode) {
        forceFreshRexTab = true;
        if (task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || (task.kind === "pr" ? `k9/pr-${task.number}` : `k9/issue-${task.number}`);
        } else if (task.kind === "pr") {
          const wt = await preparePRWorktree(config, task.number);
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
        try {
          const reqData = JSON.parse(readFileSync(interrogateReqPath, "utf8")) as {
            interrogate_engine?: string;
            prior_findings?: string;
          };
          if (reqData.interrogate_engine) {
            preferredRunEngine = reqData.interrogate_engine;
          }
          if (reqData.prior_findings && reqData.prior_findings.trim()) {
            priorFindings = reqData.prior_findings.trim();
          }
        } catch {}
      } else if (isFixCIMode) {
        if (task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || `k9/pr-${task.number}`;
        } else {
          const wt = await preparePRWorktree(config, task.number);
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
        try {
          const reqData = JSON.parse(readFileSync(fixCIReqPath, "utf8")) as {
            failed_ci_summary?: string;
            merge_conflict_summary?: string;
            prior_findings?: string;
            guidance?: string;
          };
          if (reqData.failed_ci_summary && reqData.failed_ci_summary.trim()) {
            failedCISummary = reqData.failed_ci_summary.trim();
          }
          if (reqData.merge_conflict_summary && reqData.merge_conflict_summary.trim()) {
            mergeConflictSummary = reqData.merge_conflict_summary.trim();
          }
          if (reqData.prior_findings && reqData.prior_findings.trim()) {
            priorFindings = reqData.prior_findings.trim();
          }
          if (reqData.guidance && reqData.guidance.trim()) {
            maintainerGuidance = reqData.guidance.trim();
          }
        } catch {}
      } else if (isLocalMode) {
        if (task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || task.head_ref_name || task.id;
        } else if (task.branch_name || task.head_ref_name) {
          const inspected = await inspectLocalBranch(config, task.branch_name || task.head_ref_name!);
          worktreePath = inspected.worktreePath;
          branchName = inspected.branchName;
        }
        if (task.summary) {
          maintainerGuidance = task.summary;
        }
      } else if (task.kind === "pr") {
        const pr = await getPR(config.repo, task.number);
        body = pr.body || "(no description)";
        if ((task.retry_count || 0) > 0 && task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || `k9/pr-${task.number}`;
        } else {
          const wt = await preparePRWorktree(config, task.number);
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
      } else if (isImplementMode) {
        const issue = await getIssue(config.repo, task.number);
        body = issue.body || "(no description)";
        if ((task.retry_count || 0) > 0 && task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || `k9/issue-${task.number}`;
        } else {
          const wt = await prepareIssueWorktree(config, task.number, { resetIfClean: true, baseRef });
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
        try {
          const reqData = JSON.parse(readFileSync(implementReqPath, "utf8")) as {
            guidance?: string;
            prior_findings?: string;
          };
          if (reqData.prior_findings && reqData.prior_findings.trim()) {
            priorFindings = reqData.prior_findings.trim();
          }
          if (reqData.guidance && reqData.guidance.trim()) {
            maintainerGuidance = reqData.guidance.trim();
          }
        } catch {}
      } else if (task.kind === "issue_bug") {
        const issue = await getIssue(config.repo, task.number);
        body = issue.body || "(no description)";
        if ((task.retry_count || 0) > 0 && task.worktree_path && existsSync(task.worktree_path)) {
          worktreePath = task.worktree_path;
          branchName = task.branch_name || `k9/issue-${task.number}`;
        } else {
          const wt = await prepareIssueWorktree(config, task.number, { baseRef });
          worktreePath = wt.worktreePath;
          branchName = wt.branchName;
        }
      } else {
        const issue = await getIssue(config.repo, task.number);
        body = issue.body || "(no description)";
      }

      if ((task.retry_count || 0) > 0) {
        const retryNote = `Automatic recovery attempt ${task.retry_count}/${task.max_retries || 3} after an interrupted previous run (${task.last_error || "session interrupted"}). Inspect existing edits in the worktree (git status / git diff) and existing screenshots in ${getRunDir(task.id)} so you continue from prior progress rather than starting over.`;
        maintainerGuidance =
          maintainerGuidance === "(none)" ? retryNote : `${retryNote}\n\n${maintainerGuidance}`;
      }

      const runDir = getRunDir(task.id);
      const resultPath = getResultPath(task.id);
      const progressPath = getProgressPath(task.id);
      if (existsSync(resultPath)) {
        unlinkSync(resultPath);
      }
      if (existsSync(progressPath)) {
        unlinkSync(progressPath);
      }

      const templateName = isFollowupMode
        ? "task-followup.md"
        : isThreadsMode
          ? "pr-babysit-threads.md"
          : isVerifyMode
            ? "pr-verify.md"
            : isInterrogateMode
              ? "pr-interrogate.md"
              : isFixCIMode
                ? "pr-fix-ci.md"
                : isLocalMode
                  ? "local-qa.md"
                  : task.kind === "pr"
                    ? "pr-qa.md"
                    : isImplementMode
                      ? "issue-fix.md"
                      : task.kind === "issue_bug"
                        ? "issue-repro.md"
                        : "issue-feature.md";

      const chosenEngine = preferredRunEngine || config.executor.active_engine;
      const simDerivedPath =
        config.build_cache.enabled && simUdid
          ? resolveSimDerivedPath(config, simUdid)
          : "build/DerivedData-simulator";
      const simBuildFlags = resolveSimBuildFlags(config);
      const deviceDerivedPath = config.build_cache.enabled
        ? resolveDeviceDerivedPath(config)
        : "build/DerivedData-device";
      const baseTabLabel = formatRexTabLabel(task.kind, task.number, false, branchName);
      const tabLabel = isVerifyMode
        ? `${baseTabLabel} · Verify`
        : isInterrogateMode
          ? `${baseTabLabel} · Interrogate`
          : baseTabLabel;
      const promptPath = renderPromptFile(task.id, templateName, {
        TASK_ID: task.id,
        TARGET_LABEL: baseTabLabel,
        REPO: config.repo,
        NUMBER: String(task.number),
        TITLE: task.title,
        AUTHOR: task.author,
        URL: task.url,
        BODY: body.slice(0, 8000),
        WORKTREE_PATH: worktreePath,
        BRANCH_NAME:
          branchName || (task.kind === "pr" ? `k9/pr-${task.number}` : `k9/issue-${task.number}`),
        BASE_REF: baseRef,
        EXISTING_FIX_REF: task.existing_fix_ref || "(none)",
        SIMULATOR_UDID: simUdid || "NONE",
        RUN_DIR: runDir,
        RESULT_PATH: resultPath,
        SOURCE_PACKAGES_PATH: join(config.repo_path, ".ci", "source-packages"),
        SIM_DERIVED_PATH: simDerivedPath,
        SIM_BUILD_FLAGS: simBuildFlags,
        DEVICE_DERIVED_PATH: deviceDerivedPath,
        ENGINE: chosenEngine,
        REPORT_LANGUAGE: config.report_language,
        PRIOR_FINDINGS: priorFindings.slice(0, 6000),
        MAINTAINER_GUIDANCE: maintainerGuidance.slice(0, 2000),
        ATTACHED_SCREENSHOTS: attachedScreenshots,
        FOLLOWUP_MESSAGE: followupMessage.slice(0, 4000),
        FAILED_CI_SUMMARY: failedCISummary.slice(0, 15000),
        MERGE_CONFLICT_SUMMARY: mergeConflictSummary.slice(0, 4000),
        REVIEW_THREADS_SUMMARY: reviewThreadsSummary.slice(0, 15000),
      });

      const rex = await launchRexAgent({
        config,
        label: tabLabel,
        cwd: worktreePath,
        promptPath,
        resultPath,
        preferredEngine: preferredRunEngine,
        existingWindowId: forceFreshRexTab ? null : task.rex_window_id,
      });

      const nowIso = new Date().toISOString();
      const stepLabel = isFollowupMode
        ? `Follow-up in Rex (${rex.engine})`
        : isThreadsMode
          ? `Triaging review threads (${rex.engine})`
          : isVerifyMode
            ? `Independent verification (${rex.engine})`
            : isInterrogateMode
              ? `Adversarial interrogation (${rex.engine})`
              : isLocalMode
                ? `Pre-PR local QA (${rex.engine})`
                : `Launched in Rex (${rex.engine})`;
      const updatedFollowupEngineJson = isFollowupMode
        ? updateRunningFollowupEngine(task.id, rex.engine)
        : undefined;
      db.updateTask(task.id, {
        status: "running",
        engine: isVerifyMode || isInterrogateMode ? task.engine : rex.engine,
        worktree_path: worktreePath,
        branch_name: branchName,
        rex_session_id: rex.sessionId,
        rex_window_id: rex.windowId,
        rex_session_label: rex.label,
        simulator_udid: simUdid || null,
        started_at: nowIso,
        last_activity_at: nowIso,
        progress_percent: 5,
        progress_step: stepLabel,
        live_activity: "Initializing agent session...",
        screenshot_count: countRunScreenshots(task.id),
        ...(updatedFollowupEngineJson !== undefined
          ? { followup_messages_json: updatedFollowupEngineJson }
          : {}),
        summary: stepLabel,
      });

      recordTaskDecision(task.id, {
        phase: "start",
        decision: `dispatch:${templateName}`,
        why: stepLabel,
        evidence: `engine=${rex.engine} tab=${rex.label} base=${baseRef}`,
        result: "running",
      });

      if (openInRexAfterLaunch) {
        await focusRexTaskTab({
          sessionId: rex.sessionId,
          windowId: rex.windowId,
          tabLabel: rex.label,
          worktreePath,
        });
      }

      log(`Launched ${task.id} in Rex tab "${rex.label}" (${rex.windowId || rex.sessionId}) using ${rex.engine}`);
    } catch (err) {
      if (needsSim) {
        db.releaseSimulator(task.id);
      }
      clearPendingRequestFiles(task.id);
      const message = err instanceof Error ? err.message : String(err);
      const failedFollowupJson = failPendingFollowupMessages(task.id, `Launch failed: ${message.slice(0, 180)}`);
      db.updateTask(task.id, {
        status: "failed",
        ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
        summary: `Launch failed: ${message.slice(0, 180)}`,
      });
      log(`Failed to launch ${task.id}: ${message}`);
    }
  }
}

const INPUT_PROMPT_PATTERNS: Array<{ re: RegExp; label: string }> = [
  { re: /Do you trust the contents of this project/i, label: "Waiting for folder trust confirmation in Rex" },
  { re: /Yes,\s*I trust this folder/i, label: "Waiting for folder trust confirmation in Rex" },
  { re: /trust the files in this folder/i, label: "Waiting for folder trust confirmation in Rex" },
  { re: /Do you want to proceed\?/i, label: "Waiting for confirmation prompt in Rex" },
  { re: /Allow once|Allow always/i, label: "Waiting for tool permission in Rex" },
];

const INFERRED_PHASE_RULES: Array<{ re: RegExp; percent: number; step: string }> = [
  { re: /\b(mv|rename|wrote|writing)\b[^\n]*result\.json/i, percent: 95, step: "Writing final result.json" },
  { re: /git commit|make generate/i, percent: 85, step: "Applying fixes and committing locally" },
  { re: /sim-driver\.py|simctl io.*screenshot/i, percent: 70, step: "Driving Simulator and capturing screenshots" },
  { re: /make sim-id|xcodebuild|simctl install|simctl launch/i, percent: 45, step: "Building and installing on Simulator" },
  { re: /check-invariants|check-localizations|check-lint|check-test-membership/i, percent: 30, step: "Running repository checks" },
  { re: /gh pr diff|git diff/i, percent: 15, step: "Reviewing diff and codebase" },
];

const lastTailHash = new Map<string, string>();
const notifiedInputForTask = new Set<string>();
const transientErrorSeenAt = new Map<string, { seenAt: number; message: string }>();

const TRANSIENT_ERROR_PATTERNS: RegExp[] = [
  /Our servers are experiencing high traffic/i,
  /UNAVAILABLE\s*\(code\s*503\)/i,
  /No capacity available for model/i,
  /\bHTTP\s*(503|529|429)\b/i,
  /\bstatus\s*(503|529|429)\b/i,
  /\boverloaded_error\b/i,
  /\brate_limit_error\b/i,
  /\bRESOURCE_EXHAUSTED\b/i,
  /API Error:\s*(5\d\d|429)\b/i,
  /service is currently unavailable/i,
  /upstream connect error/i,
  /stream disconnected before completion/i,
  /ECONNRESET|ETIMEDOUT|socket hang up|fetch failed/i,
];

const TRANSIENT_RETRY_COOLDOWN_MS = 25_000;

const CLI_CHROME_PATTERNS: RegExp[] = [
  /^[─━═┌┐└┘│╭╮╰╯├┤┬┴┼\s]+$/,
  /^[>❯›$%#]\s*$/,
  /^(↑\/↓|Enter to|Esc to|Press Enter|Press Ctrl\+C|ctrl\+|shift\+tab|tab to queue)/i,
  /\bshift\+tab\s+to\s+cycle\b/i,
  /^\?\s+for shortcuts\b/i,
  /^[·•│\s]*(esc|escape|ctrl\+[a-z]|shift\+tab|alt\+[a-z]|tab)\s+to\b/i,
  /^\((esc|escape|ctrl\+[a-z]|shift\+tab|alt\+[a-z])\s+to\s+[^)]+\)$/i,
  /^[\s·•|]*esc\s+to\s+interrupt\b/i,
  /^[>❯›⏵⏸▸►\s]*(Auto|Plan|Review|Request[- ]review|YOLO|Safe|Default)\s+mode\b/i,
  /^[>❯›⏵⏸▸►\s]*(bypass permissions on|accept edits on|auto-accept edits on|auto-accepting edits|plan mode on)\b/i,
  /\bno sandbox\s*\(see \/docs\)/i,
  /^using:\s+\d+\s+(GEMINI\.md|CLAUDE\.md|AGENTS\.md|MCP\b)/i,
  /^[└⎿╰│]?\s*Tip:/i,
  /^[>❯›]\s*(Type your message|Send a message|Message\b|Ask anything|Ask Codex|Ask Claude|Ask Gemini|Ask a follow-up|Enter a prompt|What would you like|Try\s+["“]|Use\s+\/)/i,
  /\b\d+%\s*(context\s+)?left\b/i,
  /\btokens?\b.*[|│·].*(\$|cost|ctx|context)/i,
  /^●\s*\[\d{2}:\d{2}:\d{2}\]/,
];

function isTerminalChromeLine(line: string): boolean {
  const trimmed = line.trim();
  if (!trimmed || trimmed.length < 2) return true;
  if (/^Error ID:/i.test(trimmed)) return true;
  if (CLI_CHROME_PATTERNS.some((re) => re.test(trimmed))) return true;
  if (/\bctx\b[^|\n]*\d+%/i.test(trimmed) && (/[|│]/.test(trimmed) || /initializing|idle|working|[█▓▒░]/i.test(trimmed))) {
    return true;
  }
  return false;
}

function isLiveActivityChromeLine(line: string): boolean {
  const trimmed = line.trim();
  if (!trimmed || trimmed.length < 3) return true;
  if (isTerminalChromeLine(trimmed)) return true;
  if (/Do you trust|Yes,\s*I trust|No,\s*exit|trust the files in this folder/i.test(trimmed)) return true;
  return false;
}

export function detectTransientAgentError(cleanTail: string): string | null {
  const rawLines = cleanTail.split("\n").map((l) => l.trim());
  let bodyEnd = rawLines.length;
  for (let i = rawLines.length - 1; i >= Math.max(0, rawLines.length - 12); i--) {
    if (/^[>❯]\s*$/.test(rawLines[i])) {
      bodyEnd = i;
      break;
    }
  }
  const lines = rawLines.slice(0, bodyEnd).filter((l) => !isTerminalChromeLine(l));
  if (lines.length === 0) {
    return null;
  }
  const recent = lines.slice(-6);
  for (let i = recent.length - 1; i >= 0; i--) {
    const line = recent[i];
    if (TRANSIENT_ERROR_PATTERNS.some((re) => re.test(line))) {
      const trailing = recent.slice(i + 1);
      const hasRecoveryOutput = trailing.some((t) => !/^(⚠|Error|Retry|Please try)/i.test(t));
      if (!hasRecoveryOutput) {
        return line.replace(/^⚠\s*/, "").slice(0, 240);
      }
    }
  }
  return null;
}

function pickFallbackEngine(config: K9Config, currentEngine: string | null): string {
  const order = getEngineOrder(config, currentEngine);
  const alt = order.find((name) => name !== currentEngine);
  return alt || currentEngine || config.executor.active_engine;
}

async function requeueTaskForAutoRetry(
  db: K9Database,
  task: TaskRecord,
  nextRetry: number,
  maxRetries: number,
  reason: string,
  nextEngine: string,
  log: LogFn
): Promise<void> {
  await stopOwnedRexSession(task);
  db.releaseSimulator(task.id);
  notifiedInputForTask.delete(task.id);
  lastTailHash.delete(task.id);
  transientErrorSeenAt.delete(task.id);
  const nowIso = new Date().toISOString();
  const updatedFollowupEngineJson = updateRunningFollowupEngine(task.id, nextEngine);
  db.updateTask(task.id, {
    status: "queued",
    engine: nextEngine,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    live_activity: null,
    retry_count: nextRetry,
    max_retries: maxRetries,
    last_retry_at: nowIso,
    last_error: reason.slice(0, 240),
    last_activity_at: nowIso,
    ...(updatedFollowupEngineJson !== undefined
      ? { followup_messages_json: updatedFollowupEngineJson }
      : {}),
    progress_step: `Auto-retrying (${nextRetry}/${maxRetries}) with ${nextEngine}`,
    summary: `Auto-retrying (${nextRetry}/${maxRetries}) with ${nextEngine}: ${reason.slice(0, 120)}`,
  });
  recordTaskDecision(task.id, {
    phase: "retry",
    decision: `auto-retry:${nextRetry}/${maxRetries}`,
    why: reason,
    evidence: `engine=${nextEngine}`,
    result: "queued",
  });
  log(`Auto-retrying ${task.id} (${nextRetry}/${maxRetries}) with ${nextEngine}: ${reason}`);
}

async function stopOwnedRexSession(
  task: Pick<TaskRecord, "rex_session_id" | "rex_window_id" | "rex_session_label">
): Promise<void> {
  await closeRexTaskTab(task.rex_session_id, task.rex_window_id, task.rex_session_label);
}

function clearPendingRequestFiles(taskId: string): void {
  for (const path of [
    getFollowupRequestPath(taskId),
    getImplementRequestPath(taskId),
    getFixCIRequestPath(taskId),
    getThreadsRequestPath(taskId),
    getVerifyRequestPath(taskId),
    getInterrogateRequestPath(taskId),
  ]) {
    if (existsSync(path)) {
      try {
        unlinkSync(path);
      } catch {}
    }
  }
}

function stripAnsi(raw: string): string {
  return raw.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "");
}

function hasActiveExecutionSignal(
  cleanTail: string,
  hasProgressFile: boolean,
  effectivePercent: number,
  shotCount: number
): boolean {
  if (hasProgressFile && effectivePercent > 0) {
    return true;
  }
  if (shotCount > 0) {
    return true;
  }
  if (/\bctx\b[^|\n]*\b[1-9]\d*%/i.test(cleanTail)) {
    return true;
  }
  return false;
}

function detectWaitingInput(cleanTail: string): string | null {
  for (const rule of INPUT_PROMPT_PATTERNS) {
    if (rule.re.test(cleanTail)) {
      return rule.label;
    }
  }
  return null;
}

function extractLiveLine(cleanTail: string): string | null {
  const lines = cleanTail
    .split("\n")
    .map((l) => l.trim().replace(/\s*\(ctrl\+[a-z]\s+to\s+expand\)\s*$/i, "").trim())
    .filter((l) => !isLiveActivityChromeLine(l));
  if (lines.length > 0) {
    return lines[lines.length - 1].slice(0, 140);
  }
  const ctxMatch = cleanTail.match(/\bctx\b[^|\n]*\b([1-9]\d*%)/i);
  if (ctxMatch) {
    return `Active in Rex (ctx ${ctxMatch[1]})`;
  }
  return null;
}

function inferProgressFromTail(
  cleanTail: string,
  resultPath: string
): { percent: number; step: string } | null {
  if (existsSync(`${resultPath}.tmp`)) {
    return { percent: 95, step: "Writing final result.json" };
  }
  for (const rule of INFERRED_PHASE_RULES) {
    if (rule.re.test(cleanTail)) {
      return { percent: rule.percent, step: rule.step };
    }
  }
  return null;
}

function countRunScreenshots(taskId: string): number {
  const dir = getRunDir(taskId);
  try {
    return readdirSync(dir).filter((f) => /\.(png|jpg|jpeg)$/i.test(f)).length;
  } catch {
    return 0;
  }
}

export function reportTaskProgress(
  db: K9Database,
  taskId: string,
  percent: number,
  step: string
): TaskRecord | null {
  const clamped = Math.max(0, Math.min(100, Math.round(percent)));
  const progressPath = getProgressPath(taskId);
  const payload = {
    task_id: taskId,
    percent: clamped,
    step,
    updated_at: new Date().toISOString(),
  };
  writeFileSync(progressPath, JSON.stringify(payload, null, 2), "utf8");
  const existing = db.getTask(taskId);
  if (!existing) {
    return null;
  }
  const patch: Partial<Omit<TaskRecord, "id" | "created_at">> = {
    progress_percent: clamped,
    progress_step: step,
    last_activity_at: payload.updated_at,
    summary: `${clamped}% · ${step}`,
  };
  if (existing.status === "awaiting_input") {
    patch.status = "running";
    notifiedInputForTask.delete(taskId);
  }
  return db.updateTask(taskId, patch);
}

export async function reapCompletedAndStalledRuns(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<boolean> {
  const active = db
    .listTasks(false)
    .filter((t) => t.status === "running" || t.status === "awaiting_input");
  if (active.length === 0) {
    return false;
  }

  let changed = false;
  const nowMs = Date.now();
  const nowIso = new Date(nowMs).toISOString();
  const stallLimitMs = config.stall_timeout_minutes * 60 * 1000;

  for (const task of active) {
    const resultPath = getResultPath(task.id);
    const shotCount = countRunScreenshots(task.id);

    if (existsSync(resultPath)) {
      try {
        const result = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
        const followupReqPath = getFollowupRequestPath(task.id);
        let followupHeadShaBefore: string | null = null;
        if (existsSync(followupReqPath)) {
          try {
            const reqData = JSON.parse(readFileSync(followupReqPath, "utf8")) as {
              head_sha_before?: string | null;
            };
            if (typeof reqData.head_sha_before === "string" && reqData.head_sha_before.trim()) {
              followupHeadShaBefore = reqData.head_sha_before.trim();
            }
          } catch {}
        }
        const reportPath = renderHtmlReport(task, result);
        clearPendingRequestFiles(task.id);

        try {
          const finalTail = await captureRexTaskTail(
            task.rex_session_id,
            task.rex_window_id,
            task.rex_session_label
          );
          if (finalTail.trim()) {
            writeFileSync(getRexFinalLogPath(task.id), `${finalTail}\n`, "utf8");
          }
        } catch {}

        const cleanTabLabel = formatRexTabLabel(task.kind, task.number, false, task.branch_name);
        if (task.rex_session_id && task.rex_window_id && task.rex_session_label !== cleanTabLabel) {
          await renameRexTaskTab(task.rex_session_id, task.rex_window_id, cleanTabLabel);
        }
        db.releaseSimulator(task.id);
        notifiedInputForTask.delete(task.id);
        lastTailHash.delete(task.id);
        transientErrorSeenAt.delete(task.id);

        const completionPatch: Partial<TaskRecord> = {
          status: result.status,
          engine:
            result.kind === "pr_verify" || result.kind === "pr_interrogate"
              ? task.engine
              : result.engine || task.engine,
          summary: result.decision_card?.problem_solved || result.summary,
          report_path: reportPath,
          fixes_json: result.fixes_applied_by_agent
            ? JSON.stringify(result.fixes_applied_by_agent)
            : task.fixes_json,
          needs_device: result.needs_physical_device ? 1 : 0,
          rex_session_label: task.rex_session_id ? cleanTabLabel : null,
          simulator_udid: null,
          progress_percent: 100,
          progress_step: `Finished (${result.status})`,
          live_activity: null,
          screenshot_count: result.visual_change === false ? 0 : shotCount,
          last_activity_at: nowIso,
          finished_at: nowIso,
          retry_count: 0,
          last_retry_at: null,
          last_error: null,
        };

        const baseRef = resolveBaseRef(task);
        if (task.worktree_path && existsSync(task.worktree_path)) {
          try {
            const slop = await scanDiffForCommentSlop(task.worktree_path, baseRef);
            completionPatch.comment_slop_json = JSON.stringify(slop);
          } catch {}
        }

        if (result.kind === "pr_verify") {
          const verdict: VerifierVerdict =
            result.verifier_verdict === "PASS" ||
            result.verifier_verdict === "PASS+NOTES" ||
            result.verifier_verdict === "FAIL"
              ? result.verifier_verdict
              : result.status === "ready_to_merge" || result.status === "needs_device"
                ? "PASS"
                : "FAIL";
          completionPatch.verifier_verdict = verdict;
          completionPatch.verifier_engine = result.engine || config.autonomy.verifier_harness;
          completionPatch.verifier_summary = result.summary;
          if (task.worktree_path && existsSync(task.worktree_path)) {
            const shaRes = await runCommand(["git", "-C", task.worktree_path, "rev-parse", "HEAD"], {
              timeoutMs: 10000,
            });
            if (shaRes.exitCode === 0 && shaRes.stdout.trim()) {
              completionPatch.verified_head_sha = shaRes.stdout.trim();
            }
            const patchId = await computePatchId(task.worktree_path, baseRef, "HEAD");
            if (patchId) {
              completionPatch.verified_patch_id = patchId;
            }
          }
          recordTaskDecision(task.id, {
            phase: "verify",
            decision: `verifier:${verdict}`,
            why: result.summary,
            evidence: `engine=${completionPatch.verifier_engine} patchId=${(completionPatch.verified_patch_id || "").slice(0, 12)}`,
            result: verdict,
          });
        } else if (result.kind === "pr_interrogate") {
          const findings = Array.isArray(result.interrogate_findings) ? result.interrogate_findings : [];
          const interrogatedHeadSha = await resolveTaskCurrentHeadSha(task);
          completionPatch.interrogate_report_json = JSON.stringify({
            engine: result.engine || config.autonomy.verifier_harness,
            summary: result.summary,
            findings,
            headSha: interrogatedHeadSha || task.head_sha || null,
            generatedAt: nowIso,
          });
          recordTaskDecision(task.id, {
            phase: "interrogate",
            decision: `findings:${findings.length}`,
            why: result.summary,
            evidence: `engine=${result.engine || config.autonomy.verifier_harness}`,
            result: findings.length === 0 ? "clean" : "findings",
          });
        } else if (result.kind === "pr_babysit_threads") {
          const actions = Array.isArray(result.thread_actions) ? result.thread_actions : [];
          const taskLevel = effectiveAutonomyLevel(config, task);
          const autoReply =
            !config.draft_only &&
            task.kind === "pr" &&
            taskLevel !== "manual" &&
            (taskLevel === "autopilot" || config.autonomy.auto_triage_review_threads);
          const published = autoReply
            ? await publishThreadActions(config, db, task, actions, log)
            : { replied: 0, held: actions.length, pushedSha: null };
          recordTaskDecision(task.id, {
            phase: "review-triage",
            decision: `threads:${actions.length}`,
            why: result.summary,
            evidence: `autoReplied=${published.replied} held=${published.held}${
              published.pushedSha ? ` commit=${published.pushedSha.slice(0, 7)}` : ""
            }`,
            result: result.status,
          });
        } else {
          recordTaskDecision(task.id, {
            phase: "complete",
            decision: result.status,
            why: result.summary,
            evidence: `kind=${result.kind} shots=${shotCount}`,
            result: result.status,
          });
        }

        const completedFollowupJson = await completePendingFollowupMessage(
          task,
          result,
          nowIso,
          followupHeadShaBefore
        );
        if (completedFollowupJson !== undefined) {
          completionPatch.followup_messages_json = completedFollowupJson;
        }

        db.updateTask(task.id, completionPatch);
        refreshTaskDecisionBrief(config, db, task.id, result);

        const refreshedAfterComplete = db.getTask(task.id) || task;
        const postRunLevel = effectiveAutonomyLevel(config, refreshedAfterComplete);

        if (
          result.kind === "issue_repro" &&
          result.status === "reproduced" &&
          !result.existing_fix_verified &&
          postRunLevel !== "manual" &&
          (postRunLevel === "autopilot" || config.autonomy.auto_advance_reproduced_issue)
        ) {
          log(`Auto-advancing confirmed reproduced ${task.id} into implementation & PR prep`);
          recordTaskDecision(task.id, {
            phase: "autonomy",
            decision: "auto-advance-issue-fix",
            why: "Reproduced issue auto-advanced per autonomy configuration",
            evidence: `autonomy=${postRunLevel}`,
            result: "queued",
          });
          void implementIssueAction(config, db, task.id, { log });
        } else if (
          result.kind === "pr_verify" &&
          (refreshedAfterComplete.kind === "pr" || refreshedAfterComplete.kind === "local") &&
          refreshedAfterComplete.ci_fix_loop_active !== 1 &&
          postRunLevel !== "manual" &&
          config.autonomy.auto_interrogate_high_risk &&
          (refreshedAfterComplete.verifier_verdict === "PASS" ||
            refreshedAfterComplete.verifier_verdict === "PASS+NOTES") &&
          isMediumOrHighRisk(refreshedAfterComplete, result)
        ) {
          const currentHeadSha = await resolveTaskCurrentHeadSha(refreshedAfterComplete);
          if (!isAlreadyInterrogatedForHead(refreshedAfterComplete, currentHeadSha)) {
            const riskLabel = resolveEffectiveRiskLevel(refreshedAfterComplete, result) || "high";
            log(
              `Auto-triggering adversarial interrogation for ${task.id} after pr_verify (risk=${riskLabel})`
            );
            recordTaskDecision(task.id, {
              phase: "autonomy",
              decision: "auto-interrogate-high-risk",
              why: `Triggered adversarial interrogation after pr_verify (risk=${riskLabel})`,
              evidence: `autonomy=${postRunLevel} risk=${riskLabel}`,
              result: "queued",
            });
            void runInterrogateAction(config, db, task.id, { log });
          }
        } else if (
          (result.kind === "pr_qa" ||
            result.kind === "pr_fix_ci" ||
            result.kind === "pr_babysit_threads" ||
            result.kind === "local_qa") &&
          (refreshedAfterComplete.kind === "pr" || refreshedAfterComplete.kind === "local") &&
          refreshedAfterComplete.ci_fix_loop_active !== 1 &&
          (result.status === "ready_to_merge" ||
            result.status === "took_over_and_fixed" ||
            result.status === "fix_ready_for_pr" ||
            result.status === "needs_review" ||
            result.status === "needs_device") &&
          postRunLevel !== "manual"
        ) {
          const currentHeadSha = await resolveTaskCurrentHeadSha(refreshedAfterComplete);
          const currentPatchId =
            refreshedAfterComplete.worktree_path && existsSync(refreshedAfterComplete.worktree_path)
              ? await computePatchId(refreshedAfterComplete.worktree_path, baseRef, "HEAD")
              : null;
          const docsOnly = await isDocsOnlyWorktreeDiff(
            refreshedAfterComplete.worktree_path,
            baseRef
          );
          const wantsAutoVerify =
            config.autonomy.auto_verify_after_qa ||
            (postRunLevel === "autopilot" && config.autonomy.require_independent_verifier);
          const hasPassingVerdict =
            refreshedAfterComplete.verifier_verdict === "PASS" ||
            refreshedAfterComplete.verifier_verdict === "PASS+NOTES";
          const patchMatches = Boolean(
            currentPatchId &&
              refreshedAfterComplete.verified_patch_id &&
              refreshedAfterComplete.verified_patch_id === currentPatchId
          );
          const headMatches = Boolean(
            currentHeadSha &&
              refreshedAfterComplete.verified_head_sha &&
              refreshedAfterComplete.verified_head_sha === currentHeadSha
          );
          const alreadyVerified = hasPassingVerdict && (patchMatches || headMatches);

          if (wantsAutoVerify && !docsOnly && !alreadyVerified) {
            log(`Auto-triggering independent verification for ${task.id} after ${result.kind}`);
            recordTaskDecision(task.id, {
              phase: "autonomy",
              decision: "auto-verify-after-qa",
              why: `Triggered independent verification after ${result.kind}`,
              evidence: `autonomy=${postRunLevel}`,
              result: "queued",
            });
            void runIndependentVerifyAction(config, db, task.id, { log });
          } else {
            if (wantsAutoVerify && docsOnly) {
              log(`Skipped auto-verify for ${task.id}: docs-only Markdown diff`);
              recordTaskDecision(task.id, {
                phase: "autonomy",
                decision: "auto-verify-skipped:docs-only",
                why: "Skipped independent verification for Markdown docs-only diff",
                evidence: `kind=${result.kind}`,
                result: "skipped",
              });
            } else if (wantsAutoVerify && alreadyVerified) {
              log(
                `Skipped auto-verify for ${task.id}: already verified (${patchMatches ? "patch-id match" : "head-sha match"})`
              );
            }
            if (
              config.autonomy.auto_interrogate_high_risk &&
              !docsOnly &&
              isMediumOrHighRisk(refreshedAfterComplete, result) &&
              !isAlreadyInterrogatedForHead(refreshedAfterComplete, currentHeadSha)
            ) {
              const riskLabel = resolveEffectiveRiskLevel(refreshedAfterComplete, result) || "high";
              log(
                `Auto-triggering adversarial interrogation for ${task.id} after ${result.kind} (risk=${riskLabel})`
              );
              recordTaskDecision(task.id, {
                phase: "autonomy",
                decision: "auto-interrogate-high-risk",
                why: `Triggered adversarial interrogation after ${result.kind} (risk=${riskLabel})`,
                evidence: `autonomy=${postRunLevel} risk=${riskLabel}`,
                result: "queued",
              });
              void runInterrogateAction(config, db, task.id, { log });
            }
          }
        }

        if (task.kind !== "pr") {
          if (result.status === "reproduced") {
            await addIssueLabels(config.repo, task.number, ["reproduced"]);
          } else if (result.status === "needs_info") {
            await addIssueLabels(config.repo, task.number, ["needs-info"]);
          } else if (result.status === "needs_review") {
            await addIssueLabels(config.repo, task.number, ["needs-review"]);
          }
        }

        if (result.draft_github_comment && result.draft_github_comment.trim()) {
          const targetType = task.kind === "pr" ? "pr" : "issue";
          const draftKind = result.status === "close_recommended" ? "close" : "comment";
          db.createDraft({
            task_id: task.id,
            target_type: targetType,
            target_number: task.number,
            kind: draftKind,
            body: result.draft_github_comment.trim(),
          });
        }

        if (task.kind === "pr" && task.ci_fix_loop_active === 1) {
          const terminalFailure =
            result.status === "failed" ||
            result.status === "close_recommended" ||
            result.status === "security_blocked";
          if (terminalFailure) {
            db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
            log(`Stopped CI auto-fix loop for ${task.id} (status=${result.status})`);
            if (config.notifications.macos_popup) {
              notifyMacOS(
                `K9 · CI Auto-Fix Stopped (${task.id})`,
                `Agent finished with ${result.status}; loop stopped`,
                task.title
              );
            }
          } else {
            const refreshedTask = db.getTask(task.id) || task;
            try {
              const pushRes = await pushPRWorktreeFixes(config, db, refreshedTask, log);
              if (pushRes.pushed && pushRes.pushedSha) {
                const attempt = refreshedTask.ci_fix_attempt || 1;
                const maxAttempts = refreshedTask.ci_fix_max_attempts || 5;
                db.setTaskCIFixLoop(task.id, {
                  active: true,
                  attempt,
                  maxAttempts,
                  watchedSha: pushRes.pushedSha,
                  pushedAt: new Date().toISOString(),
                });
                db.updateTask(task.id, {
                  progress_step: `Pushed CI fix (${attempt}/${maxAttempts}); monitoring GitHub CI...`,
                });
                if (config.notifications.macos_popup) {
                  notifyMacOS(
                    `K9 · Pushed CI Fix ${attempt}/${maxAttempts} (${task.id})`,
                    `Pushed ${pushRes.pushedSha.slice(0, 7)}; watching GitHub CI until green`,
                    task.title
                  );
                }
              } else {
                db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
                log(`CI auto-fix loop stopped for ${task.id}: no new local commits produced`);
                if (config.notifications.macos_popup) {
                  notifyMacOS(
                    `K9 · CI Auto-Fix Stopped (${task.id})`,
                    "Agent produced no new local commits to push",
                    task.title
                  );
                }
              }
            } catch (pushErr) {
              const msg = pushErr instanceof Error ? pushErr.message : String(pushErr);
              db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
              log(`CI auto-fix push failed for ${task.id}: ${msg}`);
              if (config.notifications.macos_popup) {
                notifyMacOS(`K9 · CI Fix Push Failed (${task.id})`, msg, task.title);
              }
            }
          }
        } else if (config.notifications.macos_popup) {
          notifyMacOS(`K9 · ${task.id} (${result.status})`, result.summary, task.title);
        }
        log(`Completed ${task.id} -> ${result.status}`);
        changed = true;
        continue;
      } catch (err) {
        log(`Failed to parse result.json for ${task.id}: ${err instanceof Error ? err.message : String(err)}`);
      }
    }

    const tabState = await isRexTaskTabAlive(
      task.rex_session_id,
      task.rex_window_id,
      task.rex_session_label
    );

    if (tabState.ok && !tabState.alive) {
      const currentRetries = task.retry_count || 0;
      const maxRetries = task.max_retries || 3;
      const reason = "Rex tab closed before writing result.json";
      if (currentRetries < maxRetries) {
        const nextRetry = currentRetries + 1;
        const nextEngine =
          nextRetry >= 2
            ? pickFallbackEngine(config, task.engine)
            : task.engine || config.executor.active_engine;
        await requeueTaskForAutoRetry(db, task, nextRetry, maxRetries, reason, nextEngine, log);
        changed = true;
        continue;
      }
      db.releaseSimulator(task.id);
      clearPendingRequestFiles(task.id);
      const failedFollowupJson = failPendingFollowupMessages(task.id, reason);
      notifiedInputForTask.delete(task.id);
      lastTailHash.delete(task.id);
      transientErrorSeenAt.delete(task.id);
      db.updateTask(task.id, {
        status: "stalled",
        rex_session_id: null,
        rex_window_id: null,
        rex_session_label: null,
        simulator_udid: null,
        live_activity: null,
        ci_fix_loop_active: 0,
        ci_fix_watched_sha: null,
        ci_fix_pushed_at: null,
        last_error: reason,
        ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
        progress_step: `Stalled after ${maxRetries} retries`,
        summary: `Interrupted after ${maxRetries} auto-retries: ${reason}`,
      });
      if (config.notifications.macos_popup) {
        notifyMacOS(
          `K9 · ${task.id} Failed`,
          `Auto-retry exhausted (${maxRetries}/${maxRetries}): ${reason}`,
          task.title
        );
      }
      log(`Marked ${task.id} stalled after ${maxRetries} retries (Rex tab missing)`);
      changed = true;
      continue;
    }

    const patch: Partial<TaskRecord> = {};
    if (tabState.windowId && tabState.windowId !== task.rex_window_id) {
      patch.rex_window_id = tabState.windowId;
    }
    if (shotCount !== task.screenshot_count) {
      patch.screenshot_count = shotCount;
    }

    const progressPath = getProgressPath(task.id);
    const hasProgressFile = existsSync(progressPath);
    if (hasProgressFile) {
      try {
        const p = JSON.parse(readFileSync(progressPath, "utf8")) as {
          percent?: number;
          step?: string;
          updated_at?: string;
        };
        if (typeof p.percent === "number") {
          const clamped = Math.max(0, Math.min(100, Math.round(p.percent)));
          if (clamped !== task.progress_percent) {
            patch.progress_percent = clamped;
          }
        }
        if (p.step && p.step !== task.progress_step) {
          patch.progress_step = p.step;
        }
        if (p.updated_at) {
          const prevMs = task.last_activity_at ? new Date(task.last_activity_at).getTime() : 0;
          const nextMs = new Date(p.updated_at).getTime();
          if (Number.isFinite(nextMs) && nextMs > prevMs) {
            patch.last_activity_at = p.updated_at;
          }
        }
      } catch {}
    }

    const effectiveWindowId = patch.rex_window_id ?? task.rex_window_id;
    let cleanTail = "";
    if (task.rex_session_id) {
      const tail = await captureRexTaskTail(
        task.rex_session_id,
        effectiveWindowId,
        task.rex_session_label
      );
      if (tail) {
        cleanTail = stripAnsi(tail);
        const hash = String(Bun.hash(cleanTail));
        if (lastTailHash.get(task.id) !== hash) {
          lastTailHash.set(task.id, hash);
          patch.last_activity_at = nowIso;
        }

        const liveLine = extractLiveLine(cleanTail);
        if (liveLine) {
          if (liveLine !== task.live_activity) {
            patch.live_activity = liveLine;
          }
        } else if (task.live_activity && isLiveActivityChromeLine(task.live_activity)) {
          patch.live_activity = null;
        }
      }
    }

    const percentSoFar = patch.progress_percent ?? task.progress_percent;
    const activeSignal = hasActiveExecutionSignal(cleanTail, hasProgressFile, percentSoFar, shotCount);
    const waitingLabel = cleanTail && !activeSignal ? detectWaitingInput(cleanTail) : null;

    if (waitingLabel) {
      if (task.status !== "awaiting_input") {
        const alertTabLabel = formatRexTabLabel(task.kind, task.number, true);
        await renameRexTaskTab(task.rex_session_id, effectiveWindowId, alertTabLabel);
        patch.status = "awaiting_input";
        patch.rex_session_label = alertTabLabel;
        patch.progress_step = waitingLabel;
        patch.summary = `${waitingLabel} (open Rex tab "${alertTabLabel}")`;
        if (!notifiedInputForTask.has(task.id)) {
          notifiedInputForTask.add(task.id);
          log(`${task.id} awaiting input: ${waitingLabel}`);
          if (config.notifications.macos_popup) {
            notifyMacOS(
              `K9 · ${task.id} Needs Input`,
              waitingLabel,
              `Switch to Rex tab ${alertTabLabel}`
            );
          }
        }
      }
    } else {
      if (task.status === "awaiting_input") {
        notifiedInputForTask.delete(task.id);
        const normalTabLabel = formatRexTabLabel(task.kind, task.number, false);
        await renameRexTaskTab(task.rex_session_id, effectiveWindowId, normalTabLabel);
        patch.status = "running";
        patch.rex_session_label = normalTabLabel;
        if (!patch.progress_step && (!task.progress_step || /Waiting for/i.test(task.progress_step))) {
          patch.progress_step = "Running in Rex";
        }
        log(`${task.id} resumed running in Rex`);
      }
      if (cleanTail && !hasProgressFile) {
        const inferred = inferProgressFromTail(cleanTail, resultPath);
        if (inferred) {
          if (inferred.percent > (patch.progress_percent ?? task.progress_percent)) {
            patch.progress_percent = inferred.percent;
          }
          if (inferred.step !== (patch.progress_step ?? task.progress_step)) {
            patch.progress_step = inferred.step;
          }
        }
      }
    }

    const effectivePercent = patch.progress_percent ?? task.progress_percent;
    const effectiveStep = patch.progress_step ?? task.progress_step;
    const effectiveStatus = patch.status ?? task.status;
    if (effectiveStatus === "running" && effectiveStep) {
      const nextSummary = `${effectivePercent}% · ${effectiveStep}`;
      if (nextSummary !== task.summary) {
        patch.summary = nextSummary;
      }
    }

    if (Object.keys(patch).length > 0) {
      db.updateTask(task.id, patch);
      changed = true;
    }

    if (effectiveStatus === "running" && cleanTail) {
      const transientErr = detectTransientAgentError(cleanTail);
      if (!transientErr) {
        transientErrorSeenAt.delete(task.id);
      } else {
        const seen = transientErrorSeenAt.get(task.id);
        if (!seen) {
          transientErrorSeenAt.set(task.id, { seenAt: nowMs, message: transientErr });
        } else {
          const lastRetryMs = task.last_retry_at ? new Date(task.last_retry_at).getTime() : 0;
          const sinceSeen = nowMs - seen.seenAt;
          const sinceLastRetry = Number.isFinite(lastRetryMs) && lastRetryMs > 0 ? nowMs - lastRetryMs : Infinity;
          if (sinceSeen >= TRANSIENT_RETRY_COOLDOWN_MS && sinceLastRetry >= TRANSIENT_RETRY_COOLDOWN_MS) {
            const currentRetries = task.retry_count || 0;
            const maxRetries = task.max_retries || 3;
            if (currentRetries < maxRetries) {
              const nextRetry = currentRetries + 1;
              let resumedInPlace = false;
              if (nextRetry < maxRetries) {
                resumedInPlace = await sendRexTaskMessage(
                  task.rex_session_id,
                  effectiveWindowId,
                  task.rex_session_label,
                  "The previous turn was interrupted by a transient server error. Continue where you left off without repeating finished steps, and write result.json when done."
                );
              }
              if (resumedInPlace) {
                transientErrorSeenAt.delete(task.id);
                db.updateTask(task.id, {
                  retry_count: nextRetry,
                  max_retries: maxRetries,
                  last_retry_at: nowIso,
                  last_error: transientErr,
                  last_activity_at: nowIso,
                  progress_step: `Auto-retrying (${nextRetry}/${maxRetries}) in Rex`,
                  summary: `Auto-retrying (${nextRetry}/${maxRetries}) after transient error`,
                });
                log(
                  `Sent in-place auto-retry (${nextRetry}/${maxRetries}) to ${task.id} after error: ${transientErr}`
                );
              } else {
                const nextEngine = pickFallbackEngine(config, task.engine);
                await requeueTaskForAutoRetry(
                  db,
                  task,
                  nextRetry,
                  maxRetries,
                  transientErr,
                  nextEngine,
                  log
                );
              }
              changed = true;
              continue;
            }
            transientErrorSeenAt.delete(task.id);
            db.releaseSimulator(task.id);
            clearPendingRequestFiles(task.id);
            const failedFollowupJson = failPendingFollowupMessages(task.id, transientErr);
            notifiedInputForTask.delete(task.id);
            lastTailHash.delete(task.id);
            db.updateTask(task.id, {
              status: "failed",
              simulator_udid: null,
              live_activity: null,
              ci_fix_loop_active: 0,
              ci_fix_watched_sha: null,
              ci_fix_pushed_at: null,
              last_error: transientErr,
              ...(failedFollowupJson !== undefined
                ? { followup_messages_json: failedFollowupJson }
                : {}),
              progress_step: `Failed after ${maxRetries} auto-retries`,
              summary: `Interrupted after ${maxRetries} auto-retries: ${transientErr.slice(0, 140)}`,
            });
            if (config.notifications.macos_popup) {
              notifyMacOS(
                `K9 · ${task.id} Failed`,
                `Auto-retry exhausted (${maxRetries}/${maxRetries}): ${transientErr.slice(0, 120)}`,
                task.title
              );
            }
            log(`Marked ${task.id} failed after ${maxRetries} auto-retries: ${transientErr}`);
            changed = true;
            continue;
          }
        }
      }
    }

    const referenceTime = patch.last_activity_at || task.last_activity_at || task.started_at;
    if (referenceTime && effectiveStatus === "running") {
      const idleMs = nowMs - new Date(referenceTime).getTime();
      if (idleMs > stallLimitMs) {
        const currentRetries = task.retry_count || 0;
        const maxRetries = task.max_retries || 3;
        const reason = `No activity for ${config.stall_timeout_minutes}m`;
        if (currentRetries < maxRetries) {
          const nextRetry = currentRetries + 1;
          const nextEngine =
            nextRetry >= 2
              ? pickFallbackEngine(config, task.engine)
              : task.engine || config.executor.active_engine;
          await requeueTaskForAutoRetry(db, task, nextRetry, maxRetries, reason, nextEngine, log);
          changed = true;
          continue;
        }
        db.releaseSimulator(task.id);
        clearPendingRequestFiles(task.id);
        const failedFollowupJson = failPendingFollowupMessages(task.id, reason);
        transientErrorSeenAt.delete(task.id);
        db.updateTask(task.id, {
          status: "stalled",
          simulator_udid: null,
          live_activity: null,
          ci_fix_loop_active: 0,
          ci_fix_watched_sha: null,
          ci_fix_pushed_at: null,
          last_error: reason,
          ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
          progress_step: `No activity for ${config.stall_timeout_minutes}m`,
          summary: `Timed out after ${maxRetries} auto-retries (check Rex session)`,
        });
        if (config.notifications.macos_popup) {
          notifyMacOS(
            `K9 · ${task.id} Timed Out`,
            `No activity for ${config.stall_timeout_minutes}m after ${maxRetries} retries`,
            task.title
          );
        }
        log(`Marked ${task.id} stalled after ${config.stall_timeout_minutes}m idle and ${maxRetries} retries`);
        changed = true;
      }
    }
  }

  return changed;
}

function formatAutoArchiveSummary(
  config: K9Config,
  reason: "merged_k9" | "auto_merged_k9" | "closed_k9" | "external_merged" | "external_closed" | "linked_pr_merged",
  detail?: string
): string {
  const isZh = (config.report_language || "zh-CN").toLowerCase().startsWith("zh");
  switch (reason) {
    case "merged_k9":
      return isZh
        ? `已通过 K9 合并${detail ? `（${detail}）` : ""}，已自动归档并清理`
        : `Merged via K9${detail ? ` (${detail})` : ""}`;
    case "auto_merged_k9":
      return isZh
        ? `CI 通过后已自动合并${detail ? `（${detail}）` : ""}，已归档并清理`
        : `Auto-merged via K9${detail ? ` (${detail})` : ""} after CI passed`;
    case "closed_k9":
      return isZh ? "已通过 K9 关闭，已自动归档并清理" : "Closed via K9";
    case "external_merged":
      return isZh ? "PR 已合并，已自动归档并清理" : "Cleaned up (MERGED)";
    case "external_closed":
      return isZh ? "已关闭，已自动归档并清理" : "Cleaned up (CLOSED)";
    case "linked_pr_merged":
      return isZh
        ? `关联 PR #${detail || ""} 已合并，已自动归档`
        : `Linked PR #${detail || ""} merged; archived automatically`;
  }
}

async function archiveLinkedIssuesForMergedPR(
  config: K9Config,
  db: K9Database,
  prNumber: number,
  log: LogFn
): Promise<void> {
  const activeTasks = db.listTasks(false);
  for (const candidate of activeTasks) {
    if (candidate.kind !== "pr" && candidate.linked_pr_number === prNumber) {
      await cleanupAndArchiveTask(
        config,
        db,
        candidate,
        formatAutoArchiveSummary(config, "linked_pr_merged", String(prNumber)),
        log
      );
      log(`Auto-archived linked ${candidate.id} after PR #${prNumber} merged`);
    }
  }
}

export async function runGC(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<string[]> {
  const cleaned: string[] = [];
  const tasks = db.listTasks(false).filter((t) => t.kind !== "local" && t.number > 0);
  const batchSize = 6;

  for (let i = 0; i < tasks.length; i += batchSize) {
    const batch = tasks.slice(i, i + batchSize);
    const states = await Promise.all(
      batch.map(async (task) => {
        const type = task.kind === "pr" ? "pr" : "issue";
        try {
          const state = await getItemState(config.repo, type, task.number);
          return { task, state };
        } catch {
          return { task, state: null as string | null };
        }
      })
    );

    for (const { task, state } of states) {
      if (state !== "MERGED" && state !== "CLOSED") {
        continue;
      }

      db.setTaskAutoMerge(task.id, null, null);
      await cleanupAndArchiveTask(
        config,
        db,
        task,
        formatAutoArchiveSummary(config, state === "MERGED" ? "external_merged" : "external_closed"),
        log
      );
      if (task.kind === "pr" && state === "MERGED") {
        await archiveLinkedIssuesForMergedPR(config, db, task.number, log);
      }

      cleaned.push(`${task.id} (${state})`);
      log(`GC archived ${task.id} (${state})`);
    }
  }

  return cleaned;
}

async function runAutoBabysitIfEligible(
  config: K9Config,
  db: K9Database,
  taskId: string,
  log: LogFn
): Promise<void> {
  const latest = db.getTask(taskId);
  if (
    !latest ||
    latest.ci_fix_loop_active === 1 ||
    latest.status === "archived" ||
    latest.status === "queued" ||
    latest.status === "running" ||
    latest.status === "awaiting_input" ||
    latest.status === "needs_decision" ||
    latest.status === "close_recommended" ||
    latest.status === "security_blocked" ||
    latest.status === "tracking" ||
    latest.status === "on_hold"
  ) {
    return;
  }

  const level = effectiveAutonomyLevel(config, latest);
  if (level === "manual") {
    return;
  }

  const allowAutoCI =
    level === "autopilot" ||
    (level === "babysit" && config.autonomy.auto_fix_ci_and_conflicts);
  const allowAutoThreads =
    level === "autopilot" ||
    (level === "babysit" && config.autonomy.auto_triage_review_threads);
  const remoteConflictAlreadyResolvedLocally =
    latest.blocker_tier === "merge-conflicts" &&
    latest.local_merge_clean === 1 &&
    latest.ci_status !== "failing";

  if (
    allowAutoCI &&
    !remoteConflictAlreadyResolvedLocally &&
    (latest.ci_fix_attempt || 0) < 5 &&
    (latest.blocker_tier === "merge-conflicts" || latest.blocker_tier === "failing-checks")
  ) {
    log(`Auto-babysit ${taskId}: tier=${latest.blocker_tier} -> dispatching fix_ci (level=${level})`);
    try {
      await fixPRCIAction(config, db, taskId, { log });
    } catch (err) {
      log(
        `Auto-babysit fix_ci failed for ${taskId}: ${err instanceof Error ? err.message : String(err)}`
      );
    }
  } else if (allowAutoThreads && latest.blocker_tier === "review-threads") {
    const threads = parseJsonSafe<ReviewThreadSummary[]>(latest.review_threads_json, []);
    const fingerprint = computeThreadFingerprint(latest, threads);
    if (threads.length > 0 && lastTriagedThreadFingerprint.get(taskId) !== fingerprint) {
      log(
        `Auto-babysit ${taskId}: tier=review-threads (${threads.length} unresolved) -> dispatching triage (level=${level})`
      );
      try {
        await triageReviewThreadsAction(config, db, taskId, { log });
      } catch (err) {
        log(
          `Auto-babysit triage_review_threads failed for ${taskId}: ${err instanceof Error ? err.message : String(err)}`
        );
      }
    }
  }
}

export async function pollGitHubNewItems(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<void> {
  if (!config.auto_poll_github) {
    return;
  }

  try {
    const prs = await listOpenPRs(config.repo, 50);
    if (prs.length > 0) {
      await fetchOriginMain(config.repo_path);
    }
    for (const pr of prs) {
      const taskId = `pr-${pr.number}`;
      const existing = db.getTask(taskId);
      const ci = summarizePRChecks(pr.statusCheckRollup);
      const ciChecksJson = JSON.stringify(ci.checks);
      if (existing && (existing.ci_status !== ci.ciStatus || existing.ci_checks_json !== ciChecksJson)) {
        db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
      }
      if (existing) {
        await syncPRMergeState(config, db, taskId, pr);
        await syncPRWatchMetadata(config, db, taskId, pr, { log });
      }
      if (existing?.status === "archived") {
        continue;
      }
      const isSelfPR = isSelfAuthoredPR(config, pr.author?.login);
      const selfMode = config.pr_policy.self_pr_mode;
      if (isSelfPR && selfMode === "ignore") {
        if (existing) {
          const patch: Partial<TaskRecord> = {};
          if (existing.title !== pr.title) {
            patch.title = pr.title;
          }
          if (pr.headRefOid && existing.head_sha !== pr.headRefOid) {
            patch.head_sha = pr.headRefOid;
          }
          if (Object.keys(patch).length > 0) {
            db.updateTask(taskId, patch);
          }
          if (existing.status !== "tracking") {
            await runAutoBabysitIfEligible(config, db, taskId, log);
          }
        }
        continue;
      }
      if (isSelfPR && selfMode === "track_only") {
        if (!existing) {
          const trackingSummary = selfPRTrackingSummary(config, Boolean(pr.isDraft));
          db.upsertTask({
            id: taskId,
            kind: "pr",
            number: pr.number,
            title: pr.title,
            url: pr.url,
            author: pr.author?.login || "unknown",
            head_sha: pr.headRefOid,
            status: "tracking",
            summary: trackingSummary,
          });
          db.updateTaskCI(taskId, ci.ciStatus, ciChecksJson);
          await syncPRMergeState(config, db, taskId, pr);
          await syncPRWatchMetadata(config, db, taskId, pr, { log });
          log(`Tracking self-authored ${taskId} (display only)`);
        } else {
          const patch: Partial<TaskRecord> = {};
          if (existing.title !== pr.title) {
            patch.title = pr.title;
          }
          if (pr.headRefOid && existing.head_sha !== pr.headRefOid) {
            patch.head_sha = pr.headRefOid;
          }
          if (existing.status === "tracking") {
            const nextSummary = selfPRTrackingSummary(config, Boolean(pr.isDraft));
            if (existing.summary !== nextSummary) {
              patch.summary = nextSummary;
            }
          }
          if (Object.keys(patch).length > 0) {
            db.updateTask(taskId, patch);
          }
          if (existing.status !== "tracking") {
            await runAutoBabysitIfEligible(config, db, taskId, log);
          }
        }
        continue;
      }
      if (existing?.status === "on_hold") {
        const heldAsDraft = isHeldAsDraftPR(existing);
        if (pr.isDraft && heldAsDraft) {
          const localizedReason = draftPRHoldReason(config);
          if (
            existing.hold_reason !== localizedReason ||
            existing.hold_comment_count === null
          ) {
            db.updateTask(taskId, {
              hold_by: "ai",
              hold_reason: localizedReason,
              hold_comment_count: existing.hold_comment_count ?? pr.commentsCount,
              summary: localizedReason,
            });
          }
        }
        if ((!pr.isDraft && heldAsDraft) || (existing.head_sha && existing.head_sha !== pr.headRefOid)) {
          db.updateTask(taskId, {
            hold_by: null,
            hold_reason: null,
            hold_previous_status: null,
            hold_comment_count: null,
          });
          await enqueuePR(config, db, pr.number, { fromPoll: true, log });
          if (config.notifications.macos_popup) {
            const wakeMsg = !pr.isDraft && heldAsDraft
              ? `PR #${pr.number} marked Ready for Review; resumed from On Hold`
              : `PR #${pr.number} updated with new commits; resumed from On Hold`;
            notifyMacOS("K9 · Resumed from On Hold", wakeMsg, pr.title);
          }
        } else if (
          typeof existing.hold_comment_count === "number" &&
          pr.commentsCount > existing.hold_comment_count
        ) {
          unholdTaskAction(db, taskId, log);
          if (config.notifications.macos_popup) {
            notifyMacOS(
              "K9 · Resumed from On Hold",
              `PR #${pr.number} received a new comment; resumed from On Hold`,
              pr.title
            );
          }
        }
        continue;
      }
      if (existing?.ci_fix_loop_active === 1) {
        continue;
      }
      if (!existing || (existing.head_sha && existing.head_sha !== pr.headRefOid)) {
        await enqueuePR(config, db, pr.number, { fromPoll: true, log });
        continue;
      }
      await runAutoBabysitIfEligible(config, db, taskId, log);
    }
    syncAllPRStacks(db);
  } catch (err) {
    log(`PR poll error: ${err instanceof Error ? err.message : String(err)}`);
  }

  try {
    const issues = await listOpenIssues(config.repo, 50);
    for (const issue of issues) {
      const taskId = `issue-${issue.number}`;
      const existing = db.getTask(taskId);
      if (existing?.status === "on_hold") {
        if (
          typeof existing.hold_comment_count === "number" &&
          issue.commentsCount > existing.hold_comment_count
        ) {
          unholdTaskAction(db, taskId, log, { promoteNeedsInfoToDecision: true });
          if (config.notifications.macos_popup) {
            notifyMacOS(
              "K9 · Resumed from On Hold",
              `Issue #${issue.number} received a new reply; resumed from On Hold`,
              issue.title
            );
          }
        }
        continue;
      }
      if (!existing) {
        await enqueueIssue(config, db, issue.number, { log });
      }
    }
  } catch (err) {
    log(`Issue poll error: ${err instanceof Error ? err.message : String(err)}`);
  }
}

export async function runTick(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<void> {
  await syncSimulatorPool(config, db);
  await reapCompletedAndStalledRuns(config, db, log);
  await checkActiveCIFixLoops(config, db, log);
  await checkArmedAutoMerges(config, db, log);
  await runGC(config, db, log);
  await pollGitHubNewItems(config, db, log);
  refreshAllActiveDecisionBriefs(config, db);
  await dispatchQueuedTasks(config, db, log);
  db.setMeta("last_tick_at", new Date().toISOString());
}

export async function archiveTaskAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  reason?: string,
  log: LogFn = () => {}
): Promise<TaskRecord> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.status === "archived") {
    return task;
  }
  clearPendingRequestFiles(taskId);
  const failedFollowupJson = failPendingFollowupMessages(taskId, "Archived by maintainer");
  if (failedFollowupJson !== undefined) {
    db.updateTask(taskId, { followup_messages_json: failedFollowupJson });
  }
  db.setTaskAutoMerge(taskId, null, null);
  const lang = (config.report_language || "zh-CN").toLowerCase();
  const defaultSummary = lang.startsWith("zh")
    ? "已手动归档（未关闭 GitHub 条目）"
    : "Manually archived (GitHub item left open)";
  const finalSummary = reason?.trim() || defaultSummary;
  const updated = await cleanupAndArchiveTask(config, db, task, finalSummary, log);
  log(`Archived ${taskId}`);
  return updated;
}

export function unarchiveTaskAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): TaskRecord {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.status !== "archived") {
    return task;
  }
  const restoreTracking =
    task.kind === "pr" &&
    isSelfAuthoredPR(config, task.author) &&
    config.pr_policy.self_pr_mode === "track_only";
  const nextStatus: TaskStatus = restoreTracking ? "tracking" : "needs_decision";
  const lang = (config.report_language || "zh-CN").toLowerCase();
  const nextSummary = restoreTracking
    ? selfPRTrackingSummary(config, false)
    : lang.startsWith("zh")
      ? "已取消归档，等待处理"
      : "Restored from archive";
  const updated = db.updateTask(taskId, {
    status: nextStatus,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
    summary: nextSummary,
  })!;
  log(`Unarchived ${taskId} -> ${nextStatus}`);
  return updated;
}

export async function approveDraftAction(
  config: K9Config,
  db: K9Database,
  draftId: number,
  editedBody?: string,
  log: LogFn = () => {}
): Promise<DraftRecord> {
  const draft = db.getDraft(draftId);
  if (!draft) {
    throw new Error(`Draft #${draftId} not found`);
  }
  if (draft.status !== "pending") {
    return draft;
  }
  const finalBody =
    typeof editedBody === "string" && editedBody.trim() ? editedBody.trim() : draft.body;
  if (draft.kind === "close") {
    await closeItem(config.repo, draft.target_type, draft.target_number, finalBody);
    const resolved = db.resolveDraft(draftId, "approved", finalBody)!;
    const task = db.getTask(draft.task_id);
    if (task && task.status !== "archived") {
      await cleanupAndArchiveTask(
        config,
        db,
        task,
        formatAutoArchiveSummary(config, "closed_k9"),
        log
      );
    }
    return resolved;
  }
  await postComment(config.repo, draft.target_type, draft.target_number, finalBody);
  return db.resolveDraft(draftId, "approved", finalBody)!;
}

export function dismissDraftAction(db: K9Database, draftId: number): DraftRecord {
  const draft = db.getDraft(draftId);
  if (!draft) {
    throw new Error(`Draft #${draftId} not found`);
  }
  return db.resolveDraft(draftId, "dismissed")!;
}

export async function regenerateDraftAction(
  config: K9Config,
  db: K9Database,
  draftId: number,
  instruction?: string | null,
  log: LogFn = () => {}
): Promise<DraftRecord> {
  const draft = db.getDraft(draftId);
  if (!draft) {
    throw new Error(`Draft #${draftId} not found`);
  }
  const task = db.getTask(draft.task_id);
  const outcome = await regenerateDraftComment(config, task, draft, instruction);
  const nextBody = typeof outcome.result?.body === "string" ? outcome.result.body.trim() : "";
  if (!nextBody) {
    throw new Error(`Provider ${outcome.provider} returned an empty draft comment`);
  }
  const updated = db.updateDraftBody(draftId, nextBody)!;
  log(`Regenerated draft #${draftId} via ${outcome.provider}`);
  return updated;
}

function normalizeStringList(value: unknown): string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  return value
    .map((entry) => (typeof entry === "string" ? entry.trim() : ""))
    .filter(Boolean);
}

function normalizeDecisionVerdict(value: unknown, fallback: DecisionVerdict): DecisionVerdict {
  if (
    value === "merge" ||
    value === "merge_after_device_check" ||
    value === "needs_review" ||
    value === "close"
  ) {
    return value;
  }
  return fallback;
}

function normalizeDecisionRisk(value: unknown, fallback: DecisionRiskLevel): DecisionRiskLevel {
  if (value === "low" || value === "medium" || value === "high") {
    return value;
  }
  return fallback;
}

export async function refreshDecisionSummaryAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): Promise<TaskRecord> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }

  const resultPath = getResultPath(taskId);
  if (!existsSync(resultPath)) {
    throw new Error(`No verification result.json found for ${taskId}`);
  }

  const runResult = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;

  let itemTitle = task.title;
  let itemBody = "";
  let filesChanged: string[] = runResult.decision_card?.files_changed || [];

  try {
    if (task.kind === "pr") {
      const [pr, files] = await Promise.all([
        getPR(config.repo, task.number),
        getPRFiles(config.repo, task.number).catch(() => [] as string[]),
      ]);
      itemTitle = pr.title || task.title;
      itemBody = pr.body || "";
      if (files.length > 0) {
        filesChanged = files;
      }
    } else {
      const issue = await getIssue(config.repo, task.number);
      itemTitle = issue.title || task.title;
      itemBody = issue.body || "";
    }
  } catch (err) {
    log(
      `Could not fetch GitHub metadata for ${taskId} during summary refresh: ${
        err instanceof Error ? err.message : String(err)
      }`
    );
  }

  const outcome = await summarizeDecisionCard(config, {
    task,
    itemTitle,
    itemBody,
    filesChanged,
    runResult,
  });

  const raw = outcome.result;
  const fallbackVerdict: DecisionVerdict =
    runResult.status === "close_recommended" || runResult.status === "security_blocked"
      ? "close"
      : runResult.needs_physical_device || task.needs_device
        ? "merge_after_device_check"
        : runResult.status === "ready_to_merge" || runResult.status === "took_over_and_fixed"
          ? "merge"
          : "needs_review";

  const problemSolved =
    typeof raw.problem_solved === "string" ? raw.problem_solved.trim() : "";
  const solutionSummary =
    typeof raw.solution_summary === "string" ? raw.solution_summary.trim() : "";
  const problemAndImpact =
    (typeof raw.problem_and_impact === "string" && raw.problem_and_impact.trim()) ||
    [problemSolved, solutionSummary].filter(Boolean).join(" ") ||
    runResult.summary;
  const normalizedFiles = normalizeStringList(raw.files_changed);

  const normalizedCard: DecisionCard = {
    verdict: normalizeDecisionVerdict(raw.verdict, fallbackVerdict),
    risk_level: normalizeDecisionRisk(raw.risk_level, "medium"),
    problem_solved: problemSolved,
    solution_summary: solutionSummary,
    problem_and_impact: problemAndImpact,
    scope_summary:
      (typeof raw.scope_summary === "string" && raw.scope_summary.trim()) ||
      (filesChanged.length > 0 ? `${filesChanged.length} files changed` : ""),
    files_changed: normalizedFiles.length > 0 ? normalizedFiles : filesChanged,
    verified_highlights: normalizeStringList(raw.verified_highlights),
    unverified_gaps: normalizeStringList(raw.unverified_gaps),
    review_caveats: normalizeStringList(raw.review_caveats),
  };

  const updatedResult: RunResult = {
    ...runResult,
    decision_card: normalizedCard,
  };

  const tmpPath = `${resultPath}.tmp`;
  writeFileSync(tmpPath, `${JSON.stringify(updatedResult, null, 2)}\n`, "utf8");
  renameSync(tmpPath, resultPath);

  const reportPath = renderHtmlReport(task, updatedResult);
  const nextSummary = (problemSolved || problemAndImpact || task.summary || "").slice(0, 220);
  const updatedTask = db.updateTask(taskId, {
    summary: nextSummary,
    report_path: reportPath,
  })!;
  refreshTaskDecisionBrief(config, db, taskId, updatedResult);

  log(`Refreshed decision summary for ${taskId} via ${outcome.provider}`);
  return db.getTask(taskId) || updatedTask;
}

export async function implementIssueAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { guidance?: string | null; preferredEngine?: string | null; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.kind === "pr") {
    throw new Error(`Task ${taskId} is a pull request, not an issue`);
  }

  const runDir = getRunDir(taskId);
  const resultPath = getResultPath(taskId);
  const progressPath = getProgressPath(taskId);
  const implementReqPath = getImplementRequestPath(taskId);

  const priorParts: string[] = [];
  if (existsSync(resultPath)) {
    try {
      const prior = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
      if (prior.decision_card?.problem_solved) {
        priorParts.push(`Problem: ${prior.decision_card.problem_solved}`);
      }
      if (prior.decision_card?.solution_summary) {
        priorParts.push(`Prior Findings: ${prior.decision_card.solution_summary}`);
      }
      if (prior.summary && !prior.decision_card?.problem_solved) {
        priorParts.push(`Summary: ${prior.summary}`);
      }
      if (prior.decision_card?.review_caveats && prior.decision_card.review_caveats.length > 0) {
        priorParts.push(
          `Notes:\n${prior.decision_card.review_caveats.map((c) => `- ${c}`).join("\n")}`
        );
      }
      if (prior.details_markdown) {
        priorParts.push(`Details:\n${prior.details_markdown.slice(0, 4000)}`);
      }
      const reproBackupPath = join(runDir, "result-repro.json");
      if (prior.kind === "issue_repro" && !existsSync(reproBackupPath)) {
        try {
          copyFileSync(resultPath, reproBackupPath);
        } catch {}
      }
    } catch {}
    try {
      copyFileSync(resultPath, join(runDir, "result-prior.json"));
      unlinkSync(resultPath);
    } catch {}
  } else if (task.summary) {
    priorParts.push(task.summary);
  }

  if (existsSync(progressPath)) {
    try {
      unlinkSync(progressPath);
    } catch {}
  }

  const requestPayload = {
    guidance: (options.guidance || "").trim(),
    prior_findings: priorParts.join("\n\n").trim() || "(none)",
    requested_at: new Date().toISOString(),
  };
  writeFileSync(implementReqPath, `${JSON.stringify(requestPayload, null, 2)}\n`, "utf8");

  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);

  const nextEngine = options.preferredEngine || task.engine || config.executor.active_engine;
  db.updateTask(taskId, {
    status: "queued",
    engine: nextEngine,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    progress_percent: 0,
    progress_step: "Queued for fix & PR preparation",
    live_activity: null,
    screenshot_count: 0,
    last_activity_at: null,
    finished_at: null,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
    retry_count: 0,
    last_retry_at: null,
    last_error: null,
    summary: "Queued for fix & PR preparation",
  });

  log(`Queued ${taskId} for implementation & PR preparation (${nextEngine})`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export async function createPRFromIssueAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { title: string; body: string; draft?: boolean; log?: LogFn }
): Promise<{
  pr_number: number;
  pr_url: string;
  pr_task_id: string;
  issue_task: TaskRecord;
  pr_task: TaskRecord;
}> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.kind === "pr") {
    throw new Error(`Task ${taskId} is already a pull request`);
  }

  const title = options.title.trim();
  const body = options.body.trim();
  if (!title) {
    throw new Error("PR title is required");
  }
  if (!task.worktree_path || !existsSync(task.worktree_path)) {
    throw new Error(`Worktree not found for ${taskId}; implement the fix first`);
  }
  const branchName = task.branch_name || task.head_ref_name || `k9/issue-${task.number}`;
  const baseBranch = task.base_branch || "main";
  const baseRef = resolveBaseRef(task);

  await fetchOriginBranch(config.repo_path, baseBranch);
  const aheadRes = await runCommand(
    ["git", "-C", task.worktree_path, "rev-list", "--count", `${baseRef}..HEAD`],
    { timeoutMs: 15000 }
  );
  if (aheadRes.exitCode !== 0) {
    throw new Error(`Could not inspect commits in ${task.worktree_path}: ${aheadRes.stderr.trim()}`);
  }
  const aheadCount = Number(aheadRes.stdout.trim() || "0");
  if (aheadCount <= 0) {
    throw new Error(`Branch ${branchName} has no commits ahead of ${baseRef} to open a PR`);
  }

  log(`Pushing ${branchName} (${aheadCount} commit(s)) to origin for ${taskId}...`);
  const pushRes = await runCommand(["git", "-C", task.worktree_path, "push", "-u", "origin", branchName], {
    timeoutMs: 45000,
  });
  if (pushRes.exitCode !== 0) {
    const detail = pushRes.stderr.trim() || pushRes.stdout.trim() || `exit ${pushRes.exitCode}`;
    throw new Error(`Failed to push branch ${branchName}: ${detail}`);
  }

  const revRes = await runCommand(["git", "-C", task.worktree_path, "rev-parse", "HEAD"], {
    timeoutMs: 10000,
  });
  const localHeadSha = revRes.exitCode === 0 ? revRes.stdout.trim() : null;

  log(`Creating GitHub PR from ${branchName}...`);
  const created = await createPullRequest(config.repo, {
    head: branchName,
    base: baseBranch,
    title,
    body,
    draft: Boolean(options.draft),
  });

  const prTaskId = `pr-${created.number}`;
  const worktreePath = task.worktree_path;
  const rexSessionId = task.rex_session_id;
  const rexWindowId = task.rex_window_id;
  const rexSessionLabel = rexWindowId ? formatRexTabLabel("pr", created.number) : task.rex_session_label;
  if (rexSessionId && rexWindowId && rexSessionLabel) {
    await renameRexTaskTab(rexSessionId, rexWindowId, rexSessionLabel);
  }
  const engine = task.engine;
  const summary = task.summary || title;
  const needsDevice = task.needs_device;
  const screenshotCount = task.screenshot_count;
  const fixesJson = task.fixes_json;

  const updatedIssue = db.updateTask(taskId, {
    status: "pr_created",
    linked_pr_number: created.number,
    linked_pr_url: created.url,
    worktree_path: null,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    summary: `PR #${created.number} created: ${title}`,
  })!;

  let fetchedPR: GitHubPR | null = null;
  try {
    fetchedPR = await getPR(config.repo, created.number);
  } catch {}

  const handoffStatus: TaskStatus = needsDevice ? "needs_device" : "ready_to_merge";
  const nowIso = new Date().toISOString();

  const prTaskBase = db.upsertTask({
    id: prTaskId,
    kind: "pr",
    number: created.number,
    title: fetchedPR?.title || title,
    url: fetchedPR?.url || created.url,
    author: fetchedPR?.author?.login || task.author,
    head_sha: fetchedPR?.headRefOid || localHeadSha,
    status: handoffStatus,
    engine,
    summary,
  });

  const issueRunDir = getRunDir(taskId);
  const prRunDir = getRunDir(prTaskId);
  let prReportPath: string | null = null;

  try {
    for (const file of readdirSync(issueRunDir)) {
      if (file === "implement_request.json" || file === "followup_request.json" || file === "progress.json") {
        continue;
      }
      const src = join(issueRunDir, file);
      const dst = join(prRunDir, file);
      if (file === "result.json") {
        try {
          const parsed = JSON.parse(readFileSync(src, "utf8")) as RunResult;
          const rewritten: RunResult = {
            ...parsed,
            task_id: prTaskId,
            kind: "pr_qa",
            status: handoffStatus,
          };
          writeFileSync(dst, `${JSON.stringify(rewritten, null, 2)}\n`, "utf8");
          prReportPath = renderHtmlReport(prTaskBase, rewritten);
        } catch {
          copyFileSync(src, dst);
        }
      } else if (file !== "index.html") {
        try {
          copyFileSync(src, dst);
        } catch {}
      }
    }
    if (!prReportPath && existsSync(join(issueRunDir, "index.html"))) {
      copyFileSync(join(issueRunDir, "index.html"), join(prRunDir, "index.html"));
      prReportPath = join(prRunDir, "index.html");
    }
  } catch {}

  db.updateTask(prTaskId, {
    worktree_path: worktreePath,
    branch_name: branchName,
    head_ref_name: branchName,
    base_branch: baseBranch,
    rex_session_id: rexSessionId,
    rex_window_id: rexWindowId,
    rex_session_label: rexSessionLabel,
    needs_device: needsDevice,
    fixes_json: fixesJson,
    screenshot_count: screenshotCount,
    verified_patch_id: task.verified_patch_id,
    verified_head_sha: task.verified_head_sha,
    verifier_verdict: task.verifier_verdict,
    verifier_engine: task.verifier_engine,
    verifier_summary: task.verifier_summary,
    comment_slop_json: task.comment_slop_json,
    followup_messages_json: task.followup_messages_json,
    progress_percent: 100,
    progress_step: `Finished (${handoffStatus})`,
    live_activity: null,
    report_path: prReportPath,
    last_activity_at: nowIso,
    finished_at: nowIso,
  });
  syncAllPRStacks(db);
  refreshTaskDecisionBrief(config, db, prTaskId);

  if (fetchedPR) {
    const ci = summarizePRChecks(fetchedPR.statusCheckRollup);
    db.updateTaskCI(prTaskId, ci.ciStatus, JSON.stringify(ci.checks));
    await syncPRMergeState(config, db, prTaskId, fetchedPR);
  } else {
    db.updateTaskCI(prTaskId, "pending", "[]");
    await syncPRMergeState(config, db, prTaskId, {
      number: created.number,
      mergeable: "MERGEABLE",
      mergeStateStatus: "CLEAN",
    });
  }

  const updatedPR = db.getTask(prTaskId) || prTaskBase;
  log(`Created PR #${created.number} from ${taskId} and handed off to ${prTaskId}`);
  if (config.notifications.macos_popup) {
    notifyMacOS(`K9 · Created PR #${created.number}`, `Handed off ${taskId} to PR queue`, title);
  }

  return {
    pr_number: created.number,
    pr_url: created.url,
    pr_task_id: prTaskId,
    issue_task: updatedIssue,
    pr_task: updatedPR,
  };
}

export async function fixPRCIAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: {
    guidance?: string | null;
    preferredEngine?: string | null;
    attempt?: number;
    maxAttempts?: number;
    log?: LogFn;
  } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.kind !== "pr") {
    throw new Error(`Task ${taskId} is not a pull request`);
  }
  if (task.status === "running" || task.status === "awaiting_input") {
    throw new Error("Task is already running in Rex; wait for it to finish or open Rex directly");
  }

  const maxAttempts = Math.max(1, Math.min(10, options.maxAttempts ?? task.ci_fix_max_attempts ?? 5));
  const attempt = Math.max(1, options.attempt ?? 1);

  let liveChecks: import("./types").CICheckItem[] = [];
  let livePR: GitHubPR | null = null;
  try {
    await fetchOriginMain(config.repo_path);
  } catch {}
  try {
    livePR = await getPR(config.repo, task.number);
    const ci = summarizePRChecks(livePR.statusCheckRollup);
    liveChecks = ci.checks;
    db.updateTaskCI(taskId, ci.ciStatus, JSON.stringify(ci.checks));
    await syncPRMergeState(config, db, taskId, livePR);
  } catch {
    if (task.ci_checks_json) {
      try {
        liveChecks = JSON.parse(task.ci_checks_json) as import("./types").CICheckItem[];
      } catch {}
    }
  }

  const refreshedForConflict = db.getTask(taskId) || task;
  let conflictFiles: string[] = [];
  if (refreshedForConflict.conflict_files_json) {
    try {
      const parsed = JSON.parse(refreshedForConflict.conflict_files_json);
      if (Array.isArray(parsed)) {
        conflictFiles = parsed.filter((f): f is string => typeof f === "string" && f.trim().length > 0);
      }
    } catch {}
  }
  const hasMergeConflict =
    refreshedForConflict.mergeable === "CONFLICTING" ||
    refreshedForConflict.merge_state_status === "DIRTY" ||
    refreshedForConflict.local_merge_clean === 0 ||
    conflictFiles.length > 0;
  const mergeConflictSummary = hasMergeConflict
    ? [
        "THIS PR HAS MERGE CONFLICTS WITH `origin/main`.",
        conflictFiles.length > 0
          ? `Conflicting file(s): ${conflictFiles.map((f) => `\`${f}\``).join(", ")}`
          : "GitHub reports `CONFLICTING` / `DIRTY` against `origin/main`.",
        "FIRST run `git fetch origin main && git merge origin/main` in the worktree and resolve all conflicts cleanly before running and fixing CI checks.",
      ].join("\n")
    : "No merge conflicts with origin/main.";

  const failedEntries = await fetchFailedCILogs(config.repo, liveChecks);
  const failedCISummary =
    failedEntries.length > 0
      ? failedEntries
          .map(
            (entry, idx) =>
              [
                `### ${idx + 1}. ${entry.name}${entry.workflow ? ` (${entry.workflow})` : ""} — ${entry.conclusion || "FAILURE"}`,
                entry.url ? `URL: ${entry.url}` : "",
                "```",
                entry.logExcerpt,
                "```",
              ]
                .filter(Boolean)
                .join("\n")
          )
          .join("\n\n")
      : "No failing GitHub Actions logs were returned; inspect recent CI checks and run local test targets to verify.";

  const runDir = getRunDir(taskId);
  const resultPath = getResultPath(taskId);
  const progressPath = getProgressPath(taskId);
  const fixCIReqPath = getFixCIRequestPath(taskId);

  const priorParts: string[] = [];
  if (existsSync(resultPath)) {
    try {
      const prior = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
      if (prior.decision_card?.problem_solved) {
        priorParts.push(`Problem: ${prior.decision_card.problem_solved}`);
      }
      if (prior.decision_card?.solution_summary) {
        priorParts.push(`Previous Solution: ${prior.decision_card.solution_summary}`);
      }
      if (prior.fixes_applied_by_agent && prior.fixes_applied_by_agent.length > 0) {
        priorParts.push(
          `Previous Agent Fixes:\n${prior.fixes_applied_by_agent.map((f) => `- ${f}`).join("\n")}`
        );
      }
      if (prior.details_markdown) {
        priorParts.push(`Details:\n${prior.details_markdown.slice(0, 3000)}`);
      }
      const reproBackupPath = join(runDir, "result-repro.json");
      if (prior.kind === "issue_repro" && !existsSync(reproBackupPath)) {
        try {
          copyFileSync(resultPath, reproBackupPath);
        } catch {}
      }
    } catch {}
    try {
      copyFileSync(resultPath, join(runDir, "result-prior.json"));
      unlinkSync(resultPath);
    } catch {}
  } else if (task.summary) {
    priorParts.push(task.summary);
  }

  if (existsSync(progressPath)) {
    try {
      unlinkSync(progressPath);
    } catch {}
  }

  const roundNote = hasMergeConflict
    ? attempt > 1
      ? `Automated conflict & CI fix round ${attempt} of ${maxAttempts}. Merge latest origin/main to clear all conflicts first, then fix every failing CI check and run the FULL failing test suite locally before committing.`
      : `Automated conflict & CI fix round 1 of ${maxAttempts}. FIRST merge origin/main and resolve all conflicts cleanly, then fix all failing CI checks and run the FULL failing test suite locally before committing; K9 will auto-push and monitor until conflicts are cleared and CI passes.`
    : attempt > 1
      ? `This is automated CI fix round ${attempt} of ${maxAttempts}. Previous push still failed GitHub CI; inspect the fresh logs above carefully and run the FULL failing test suite locally before committing.`
      : `Automated CI fix round 1 of ${maxAttempts}. Run the FULL failing CI check locally before committing; K9 will automatically push your commit and monitor GitHub CI until all checks pass.`;
  const mergedGuidance = [roundNote, (options.guidance || "").trim()].filter(Boolean).join("\n\n");

  writeFileSync(
    fixCIReqPath,
    `${JSON.stringify(
      {
        failed_ci_summary: failedCISummary,
        merge_conflict_summary: mergeConflictSummary,
        prior_findings: priorParts.join("\n\n").trim() || "(none)",
        guidance: mergedGuidance,
        attempt,
        max_attempts: maxAttempts,
        requested_at: new Date().toISOString(),
      },
      null,
      2
    )}\n`,
    "utf8"
  );

  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  db.setTaskAutoMerge(taskId, null, null);
  db.setTaskCIFixLoop(taskId, {
    active: true,
    attempt,
    maxAttempts,
    watchedSha: null,
    pushedAt: null,
  });
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);

  const nextEngine = options.preferredEngine || task.engine || config.executor.active_engine;
  db.updateTask(taskId, {
    status: "queued",
    engine: nextEngine,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    progress_percent: 0,
    progress_step: hasMergeConflict
      ? `Queued for conflict & CI fix (round ${attempt}/${maxAttempts})`
      : `Queued for CI fix (round ${attempt}/${maxAttempts})`,
    live_activity: null,
    last_activity_at: null,
    finished_at: null,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
    retry_count: 0,
    last_retry_at: null,
    last_error: null,
    summary: hasMergeConflict
      ? `Conflict & CI auto-fix round ${attempt}/${maxAttempts}`
      : `CI auto-fix round ${attempt}/${maxAttempts}`,
  });

  log(
    `Queued CI fix round ${attempt}/${maxAttempts} for ${taskId} (${failedEntries.length} failing job(s), engine=${nextEngine})`
  );
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export async function cancelFixCILoopAction(
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): Promise<TaskRecord> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  clearPendingRequestFiles(taskId);
  db.setTaskCIFixLoop(taskId, {
    active: false,
    watchedSha: null,
    pushedAt: null,
  });

  if (task.status === "running" || task.status === "awaiting_input" || task.status === "queued") {
    await stopOwnedRexSession(task);
    db.releaseSimulator(taskId);
    notifiedInputForTask.delete(taskId);
    lastTailHash.delete(taskId);
    const fallbackStatus: TaskStatus =
      existsSync(getResultPath(taskId)) || task.fixes_json ? "took_over_and_fixed" : "needs_decision";
    db.updateTask(taskId, {
      status: fallbackStatus,
      rex_session_id: null,
      rex_window_id: null,
      rex_session_label: null,
      simulator_udid: null,
      live_activity: null,
      progress_step: "CI auto-fix loop cancelled",
    });
  } else {
    db.updateTask(taskId, {
      progress_step: "CI auto-fix loop cancelled",
    });
  }

  log(`Cancelled CI auto-fix loop for ${taskId}`);
  return db.getTask(taskId) || task;
}

export async function followupTaskAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: {
    message: string;
    screenshots?: string[];
    openInRex?: boolean;
    preferredEngine?: string | null;
    log?: LogFn;
  }
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const trimmedMessage = (options.message || "").trim();
  if (!trimmedMessage) {
    throw new Error("Follow-up message cannot be empty");
  }

  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.status === "running" || task.status === "awaiting_input") {
    throw new Error("Task is already running in Rex; wait for it to finish or open Rex directly");
  }

  const runDir = getRunDir(taskId);
  const resultPath = getResultPath(taskId);
  const progressPath = getProgressPath(taskId);
  const followupReqPath = getFollowupRequestPath(taskId);

  const captionByFile = new Map<string, string>();
  const priorParts: string[] = [];
  const history = getFollowupHistory(taskId);

  if (history.length === 0 && existsSync(followupReqPath) && existsSync(resultPath)) {
    try {
      const legacyReq = JSON.parse(readFileSync(followupReqPath, "utf8")) as {
        message?: string;
        screenshots?: Array<{ filename?: string }>;
        requested_at?: string;
      };
      const legacyResult = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
      const legacyMsg = (legacyReq.message || "").trim();
      if (legacyMsg) {
        const legacyTs = legacyReq.requested_at || task.finished_at || new Date().toISOString();
        history.push({
          id: makeFollowupMessageId("u"),
          role: "user",
          content: legacyMsg,
          attachments: Array.isArray(legacyReq.screenshots)
            ? legacyReq.screenshots
                .map((s) => (typeof s?.filename === "string" ? s.filename : ""))
                .filter(Boolean)
            : [],
          createdAt: legacyTs,
        });
        history.push({
          id: makeFollowupMessageId("a"),
          role: "assistant",
          content: extractFollowupReply(legacyResult),
          attachments: [],
          createdAt: task.finished_at || legacyTs,
          status: legacyResult.status === "failed" ? "failed" : "done",
          commitSha: legacyResult.local_commit_sha || legacyResult.fix_commit || null,
          newScreenshots: extractFollowupScreenshots(taskId, legacyResult),
          engine: legacyResult.engine || task.engine || null,
        });
      }
    } catch {}
  }

  const recentHistoryTurns = history.filter((m) => m.status !== "running" && m.content.trim()).slice(-6);
  if (recentHistoryTurns.length > 0) {
    const formattedTurns = recentHistoryTurns
      .map((m) => `${m.role === "user" ? "Maintainer" : "Agent"}: ${m.content.slice(0, 600)}`)
      .join("\n");
    priorParts.push(`Recent Follow-Up Conversation:\n${formattedTurns}`);
  }

  if (existsSync(resultPath)) {
    try {
      const prior = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
      for (const check of prior.checks || []) {
        if (check.screenshot) {
          const safe = basename(check.screenshot);
          captionByFile.set(
            safe,
            check.notes ? `${check.name}: ${check.notes}` : check.name
          );
        }
      }
      if (prior.decision_card?.problem_solved) {
        priorParts.push(`Problem: ${prior.decision_card.problem_solved}`);
      }
      if (prior.decision_card?.solution_summary) {
        priorParts.push(`Previous Solution / Findings: ${prior.decision_card.solution_summary}`);
      }
      if (prior.summary && !prior.decision_card?.problem_solved) {
        priorParts.push(`Summary: ${prior.summary}`);
      }
      if (prior.fixes_applied_by_agent && prior.fixes_applied_by_agent.length > 0) {
        priorParts.push(
          `Previous Agent Fixes:\n${prior.fixes_applied_by_agent.map((f) => `- ${f}`).join("\n")}`
        );
      }
      if (prior.details_markdown) {
        priorParts.push(`Details:\n${prior.details_markdown.slice(0, 3500)}`);
      }
      const reproBackupPath = join(runDir, "result-repro.json");
      if (prior.kind === "issue_repro" && !existsSync(reproBackupPath)) {
        try {
          copyFileSync(resultPath, reproBackupPath);
        } catch {}
      }
    } catch {}
    try {
      copyFileSync(resultPath, join(runDir, "result-prior.json"));
      unlinkSync(resultPath);
    } catch {}
  } else if (task.summary) {
    priorParts.push(task.summary);
  }

  if (existsSync(progressPath)) {
    try {
      unlinkSync(progressPath);
    } catch {}
  }

  const seenShots = new Set<string>();
  const resolvedScreenshots: Array<{ filename: string; path: string; caption: string | null }> = [];
  for (const rawName of options.screenshots || []) {
    if (typeof rawName !== "string") continue;
    const safeName = basename(rawName.trim());
    if (!safeName || seenShots.has(safeName)) continue;
    const fullPath = join(runDir, safeName);
    if (!existsSync(fullPath)) continue;
    seenShots.add(safeName);
    resolvedScreenshots.push({
      filename: safeName,
      path: fullPath,
      caption: captionByFile.get(safeName) || null,
    });
  }

  let headShaBefore: string | null = null;
  if (task.worktree_path && existsSync(task.worktree_path)) {
    const shaRes = await runCommand(["git", "-C", task.worktree_path, "rev-parse", "HEAD"], {
      timeoutMs: 10000,
    });
    if (shaRes.exitCode === 0 && shaRes.stdout.trim()) {
      headShaBefore = shaRes.stdout.trim();
    }
  }

  const nowIso = new Date().toISOString();
  const nextEngine = options.preferredEngine || task.engine || config.executor.active_engine;

  for (let i = 0; i < history.length; i += 1) {
    if (history[i].role === "assistant" && history[i].status === "running") {
      history[i] = {
        ...history[i],
        status: "failed",
        content: "Superseded by a newer follow-up message",
        createdAt: nowIso,
      };
    }
  }

  const userMessage: FollowupMessage = {
    id: makeFollowupMessageId("u"),
    role: "user",
    content: trimmedMessage,
    attachments: resolvedScreenshots.map((s) => s.filename),
    createdAt: nowIso,
  };
  const assistantPlaceholder: FollowupMessage = {
    id: makeFollowupMessageId("a"),
    role: "assistant",
    content: "",
    attachments: [],
    createdAt: nowIso,
    status: "running",
    commitSha: null,
    newScreenshots: [],
    engine: nextEngine,
  };
  history.push(userMessage, assistantPlaceholder);
  writeFollowupHistory(taskId, history);
  const followupMessagesJson = serializeSnapshotFollowupMessages(history);

  const requestPayload = {
    message: trimmedMessage,
    screenshots: resolvedScreenshots,
    prior_findings: priorParts.join("\n\n").trim() || "(none)",
    open_in_rex: Boolean(options.openInRex),
    requested_at: nowIso,
    head_sha_before: headShaBefore,
    assistant_message_id: assistantPlaceholder.id,
  };
  writeFileSync(followupReqPath, `${JSON.stringify(requestPayload, null, 2)}\n`, "utf8");

  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);

  db.updateTask(taskId, {
    status: "queued",
    engine: nextEngine,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    progress_percent: 0,
    progress_step: "Queued for screenshot follow-up",
    live_activity: null,
    last_activity_at: null,
    finished_at: null,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
    retry_count: 0,
    last_retry_at: null,
    last_error: null,
    followup_messages_json: followupMessagesJson,
    summary: "Queued for screenshot follow-up",
  });

  log(
    `Queued follow-up for ${taskId} (${resolvedScreenshots.length} screenshot(s), engine=${nextEngine})`
  );
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

async function cleanupAndArchiveTask(
  config: K9Config,
  db: K9Database,
  task: TaskRecord,
  summary: string,
  log: LogFn
): Promise<TaskRecord> {
  await stopOwnedRexSession(task);
  db.releaseSimulator(task.id);
  db.dismissPendingDraftsForTask(task.id);
  notifiedInputForTask.delete(task.id);
  lastTailHash.delete(task.id);

  const resolvedRepoPath = resolve(config.repo_path);
  if (
    task.worktree_path &&
    resolve(task.worktree_path) !== resolvedRepoPath &&
    isPathInsideWorktreeRoot(config.worktree_root, task.worktree_path)
  ) {
    await removeWorktree(config.repo_path, task.worktree_path, task.branch_name);
  }

  const nowIso = new Date().toISOString();
  const failedFollowupJson = failPendingFollowupMessages(task.id, summary || "Task archived");
  const updated = db.updateTask(task.id, {
    status: "archived",
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    live_activity: null,
    auto_merge_method: null,
    auto_merge_sha: null,
    ci_fix_loop_active: 0,
    ci_fix_watched_sha: null,
    ci_fix_pushed_at: null,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
    ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
    summary,
    finished_at: task.finished_at || nowIso,
  })!;
  log(`Archived ${task.id}: ${summary}`);
  return updated;
}

const SAFE_RESTORE_STATUSES = new Set<TaskStatus>([
  "ready_to_merge",
  "took_over_and_fixed",
  "fix_ready_for_pr",
  "pr_created",
  "needs_device",
  "reproduced",
  "needs_info",
  "needs_review",
  "needs_decision",
  "close_recommended",
  "security_blocked",
  "stalled",
  "failed",
]);

export async function holdTaskAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  reason?: string | null,
  log: LogFn = () => {}
): Promise<TaskRecord> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }

  let commentsCount: number | null = task.hold_comment_count ?? null;
  try {
    if (task.kind === "pr") {
      const pr = await getPR(config.repo, task.number);
      commentsCount = pr.commentsCount;
    } else {
      const issue = await getIssue(config.repo, task.number);
      commentsCount = issue.commentsCount;
    }
  } catch {}

  if (task.rex_session_id || task.status === "running" || task.status === "awaiting_input") {
    await stopOwnedRexSession(task);
    db.releaseSimulator(taskId);
  }
  clearPendingRequestFiles(taskId);
  const failedFollowupJson = failPendingFollowupMessages(taskId, "Placed on hold by maintainer");
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);

  const prevStatus = task.status === "on_hold" ? task.hold_previous_status : task.status;
  const trimmedReason = reason && reason.trim() ? reason.trim() : null;

  const updated = db.updateTask(taskId, {
    status: "on_hold",
    hold_by: "manual",
    hold_reason: trimmedReason,
    hold_previous_status: prevStatus,
    hold_comment_count: commentsCount,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    live_activity: null,
    auto_merge_method: null,
    auto_merge_sha: null,
    ci_fix_loop_active: 0,
    ci_fix_watched_sha: null,
    ci_fix_pushed_at: null,
    ...(failedFollowupJson !== undefined ? { followup_messages_json: failedFollowupJson } : {}),
  })!;
  log(`Put ${taskId} on hold${trimmedReason ? ` (${trimmedReason})` : ""}`);
  return updated;
}

export function unholdTaskAction(
  db: K9Database,
  taskId: string,
  log: LogFn = () => {},
  options: { promoteNeedsInfoToDecision?: boolean } = {}
): TaskRecord {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }

  const prev = task.hold_previous_status as TaskStatus | null;
  let restoredStatus: TaskStatus = "needs_decision";
  if (options.promoteNeedsInfoToDecision && prev === "needs_info") {
    restoredStatus = "needs_decision";
  } else if (prev && SAFE_RESTORE_STATUSES.has(prev)) {
    restoredStatus = prev;
  }

  const updated = db.updateTask(taskId, {
    status: restoredStatus,
    hold_by: null,
    hold_reason: null,
    hold_previous_status: null,
    hold_comment_count: null,
  })!;
  log(`Resumed ${taskId} from on hold -> ${restoredStatus}`);
  return updated;
}

async function pushPRWorktreeFixes(
  config: K9Config,
  db: K9Database,
  task: TaskRecord,
  log: LogFn
): Promise<{ pushed: boolean; aheadCount: number; pushedSha: string | null }> {
  if (!task.worktree_path || !existsSync(task.worktree_path)) {
    throw new Error(`Worktree not found for ${task.id}; cannot push local fixes`);
  }
  const target = await getPRPushTarget(config.repo, task.number);
  const aheadRes = await runCommand(
    ["git", "-C", task.worktree_path, "rev-list", "--count", "--first-parent", `${target.headRefOid}..HEAD`],
    { timeoutMs: 15000 }
  );
  if (aheadRes.exitCode !== 0) {
    throw new Error(
      `PR #${task.number} head (${target.headRefOid.slice(0, 7)}) is not an ancestor of local HEAD; rerun before pushing fixes.`
    );
  }
  const aheadCount = Number(aheadRes.stdout.trim() || "0");
  if (aheadCount <= 0) {
    return { pushed: false, aheadCount: 0, pushedSha: null };
  }

  let pushRemote = "origin";
  if (target.isCrossRepository) {
    if (!target.maintainerCanModify) {
      throw new Error(
        `Maintainer edits are disabled on fork PR #${task.number}; push fixes manually or ask the contributor to update the branch.`
      );
    }
    const owner = target.headRepositoryOwner?.login;
    const repoName = target.headRepository?.name;
    if (!owner || !repoName) {
      throw new Error(`Could not resolve fork repository for PR #${task.number}`);
    }
    const originUrlRes = await runCommand(["git", "-C", config.repo_path, "remote", "get-url", "origin"], {
      timeoutMs: 10000,
    });
    const useSsh = originUrlRes.stdout.trim().startsWith("git@");
    pushRemote = useSsh
      ? `git@github.com:${owner}/${repoName}.git`
      : `https://github.com/${owner}/${repoName}.git`;
  }

  log(`Pushing ${aheadCount} local fix commit(s) for ${task.id} to ${target.headRefName}...`);
  const pushRes = await runCommand(
    ["git", "-C", task.worktree_path, "push", pushRemote, `HEAD:refs/heads/${target.headRefName}`],
    { timeoutMs: 45000 }
  );
  if (pushRes.exitCode !== 0) {
    const detail = pushRes.stderr.trim() || pushRes.stdout.trim() || `exit ${pushRes.exitCode}`;
    throw new Error(`Failed to push local fixes for PR #${task.number}: ${detail}`);
  }
  const revRes = await runCommand(["git", "-C", task.worktree_path, "rev-parse", "HEAD"], {
    timeoutMs: 10000,
  });
  const pushedSha = revRes.exitCode === 0 ? revRes.stdout.trim() : null;
  if (pushedSha) {
    db.updateTask(task.id, { head_sha: pushedSha });
  }
  db.updateTaskCI(task.id, "pending", "[]");
  let localClean = 1;
  let remainingConflicts: string[] = [];
  try {
    const check = await checkWorktreeMergeability(task.worktree_path);
    localClean = check.clean ? 1 : 0;
    remainingConflicts = check.conflictFiles;
  } catch {}
  db.updateTaskMergeState(task.id, {
    mergeable: localClean === 1 ? "MERGEABLE" : "CONFLICTING",
    merge_state_status: localClean === 1 ? "CLEAN" : "DIRTY",
    local_merge_clean: localClean,
    conflict_files_json: JSON.stringify(remainingConflicts),
  });
  log(`Pushed ${aheadCount} local fix commit(s) for ${task.id}`);
  return { pushed: true, aheadCount, pushedSha };
}

async function publishThreadActions(
  config: K9Config,
  db: K9Database,
  task: TaskRecord,
  actions: RunThreadAction[],
  log: LogFn
): Promise<{ replied: number; held: number; pushedSha: string | null }> {
  const botThreadIds = new Set(
    parseJsonSafe<ReviewThreadSummary[]>(task.review_threads_json, [])
      .filter((thread) => thread.isBot)
      .map((thread) => thread.id)
  );

  let pushedSha: string | null = null;
  if (actions.some((act) => act.action === "fix")) {
    try {
      const pushRes = await pushPRWorktreeFixes(config, db, db.getTask(task.id) || task, log);
      pushedSha = pushRes.pushed ? pushRes.pushedSha : null;
    } catch (err) {
      log(
        `Holding review thread replies for ${task.id}: push failed (${err instanceof Error ? err.message : String(err)})`
      );
    }
  }

  let replied = 0;
  for (const act of actions) {
    const reply = (act.reply || "").trim();
    if (!act.thread_id || !reply) {
      continue;
    }
    const body =
      act.action === "fix" && pushedSha
        ? `${reply} (${pushedSha.slice(0, 7)})`
        : act.action === "dismiss" && botThreadIds.has(act.thread_id)
          ? reply
          : null;
    if (!body) {
      continue;
    }
    try {
      await replyToPRReviewThread(config.repo, task.number, act.thread_id, body);
      if (act.resolve !== false) {
        await resolvePRReviewThread(act.thread_id);
      }
      replied += 1;
    } catch (err) {
      log(
        `Failed to reply/resolve thread ${act.thread_id} on ${task.id}: ${err instanceof Error ? err.message : String(err)}`
      );
    }
  }

  return { replied, held: actions.length - replied, pushedSha };
}

export async function checkActiveCIFixLoops(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<boolean> {
  const activeLoops = db.listActiveCIFixLoopTasks();
  if (activeLoops.length === 0) {
    return false;
  }

  let changed = false;
  for (const task of activeLoops) {
    if (task.kind !== "pr") {
      db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
      changed = true;
      continue;
    }

    if (task.status === "queued" || task.status === "running" || task.status === "awaiting_input") {
      continue;
    }

    if (!task.ci_fix_watched_sha) {
      db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
      changed = true;
      continue;
    }

    let pr: GitHubPR;
    try {
      pr = await getPR(config.repo, task.number);
    } catch (err) {
      log(`CI fix loop check failed for ${task.id}: ${err instanceof Error ? err.message : String(err)}`);
      continue;
    }

    if (pr.state === "MERGED" || pr.state === "CLOSED") {
      db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
      await cleanupAndArchiveTask(
        config,
        db,
        task,
        formatAutoArchiveSummary(config, pr.state === "MERGED" ? "external_merged" : "external_closed"),
        log
      );
      if (pr.state === "MERGED") {
        await archiveLinkedIssuesForMergedPR(config, db, task.number, log);
      }
      changed = true;
      continue;
    }

    const pushedAgeMs = task.ci_fix_pushed_at
      ? Math.max(0, Date.now() - Date.parse(task.ci_fix_pushed_at))
      : 999_999;

    if (pr.headRefOid && pr.headRefOid !== task.ci_fix_watched_sha) {
      if (pushedAgeMs < 90_000) {
        continue;
      }
      db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
      log(`Stopped CI fix loop for ${task.id}: external head change to ${pr.headRefOid.slice(0, 7)}`);
      changed = true;
      continue;
    }

    const ci = summarizePRChecks(pr.statusCheckRollup);
    if (ci.ciStatus === "none" && pushedAgeMs < 45_000) {
      continue;
    }

    const ciChecksJson = JSON.stringify(ci.checks);
    if (task.ci_status !== ci.ciStatus || task.ci_checks_json !== ciChecksJson) {
      db.updateTaskCI(task.id, ci.ciStatus, ciChecksJson);
      changed = true;
    }

    try {
      await syncPRMergeState(config, db, task.id, pr);
    } catch {}

    const latestAfterSync = db.getTask(task.id) || task;
    const stillConflicting =
      latestAfterSync.mergeable === "CONFLICTING" ||
      latestAfterSync.merge_state_status === "DIRTY" ||
      latestAfterSync.local_merge_clean === 0;
    const currentAttempt = task.ci_fix_attempt || 1;
    const maxAttempts = task.ci_fix_max_attempts || 5;

    if (ci.ciStatus === "none") {
      if (stillConflicting) {
        if (currentAttempt < maxAttempts) {
          const nextAttempt = currentAttempt + 1;
          log(
            `PR #${task.number} has merge conflicts preventing GitHub CI from running; starting conflict & CI fix round ${nextAttempt}/${maxAttempts}...`
          );
          try {
            await fixPRCIAction(config, db, task.id, {
              attempt: nextAttempt,
              maxAttempts,
              log,
            });
          } catch (err) {
            const msg = err instanceof Error ? err.message : String(err);
            db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
            log(`Failed to dispatch conflict-resolution round ${nextAttempt} for ${task.id}: ${msg}`);
          }
        } else {
          db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
          db.updateTask(task.id, {
            progress_step: `Merge conflicts still block GitHub CI after ${maxAttempts} round(s)`,
          });
          if (config.notifications.macos_popup) {
            notifyMacOS(
              `K9 · PR #${task.number} Conflicts Remain`,
              `Merge conflicts still block GitHub CI after ${maxAttempts} auto-fix round(s)`,
              task.title
            );
          }
          log(`Stopped CI auto-fix loop for ${task.id}: merge conflicts remain after ${maxAttempts} round(s)`);
        }
        changed = true;
        continue;
      }

      if (pushedAgeMs >= 5 * 60_000) {
        db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
        db.updateTask(task.id, {
          progress_step: "No GitHub CI checks reported within 5m after push",
        });
        if (config.notifications.macos_popup) {
          notifyMacOS(
            `K9 · PR #${task.number} No CI Triggered`,
            "No GitHub CI checks started within 5m after push; check PR workflow approvals",
            task.title
          );
        }
        log(`Stopped CI auto-fix loop for ${task.id}: no GitHub CI checks started within 5m`);
        changed = true;
        continue;
      }
    }

    if (ci.ciStatus === "passing") {
      if (stillConflicting && currentAttempt < maxAttempts) {
        const nextAttempt = currentAttempt + 1;
        log(
          `CI passed for ${task.id} but merge conflicts with origin/main remain; starting round ${nextAttempt}/${maxAttempts}...`
        );
        try {
          await fixPRCIAction(config, db, task.id, {
            attempt: nextAttempt,
            maxAttempts,
            log,
          });
        } catch (err) {
          const msg = err instanceof Error ? err.message : String(err);
          db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
          log(`Failed to dispatch conflict-resolution round ${nextAttempt} for ${task.id}: ${msg}`);
        }
        changed = true;
        continue;
      }
      db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
      db.updateTask(task.id, {
        progress_step: `GitHub CI passed after ${task.ci_fix_attempt} fix round(s)`,
      });
      log(`CI auto-fix loop succeeded for ${task.id} after ${task.ci_fix_attempt} round(s)`);
      if (config.notifications.macos_popup) {
        notifyMacOS(
          `K9 · PR #${task.number} CI Passed!`,
          `All GitHub CI checks passed after ${task.ci_fix_attempt} fix round(s)`,
          task.title
        );
      }
      changed = true;
      continue;
    }

    if (ci.ciStatus === "failing") {
      const pendingCount = ci.checks.filter(
        (c) => !c.conclusion || ["PENDING", "IN_PROGRESS", "QUEUED", "EXPECTED", "WAITING", "REQUESTED"].includes(c.conclusion.toUpperCase())
      ).length;
      const failedCount = ci.checks.filter(
        (c) =>
          c.conclusion &&
          ["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE", "ERROR", "STALE"].includes(
            c.conclusion.toUpperCase()
          )
      ).length;

      if (pendingCount > 0) {
        const waitingStep = `${failedCount} CI check(s) failed; waiting for ${pendingCount} remaining check(s)...`;
        if (task.progress_step !== waitingStep) {
          db.updateTask(task.id, { progress_step: waitingStep });
          changed = true;
        }
        continue;
      }

      const maxAttempts = task.ci_fix_max_attempts || 5;
      if (task.ci_fix_attempt < maxAttempts) {
        const nextAttempt = task.ci_fix_attempt + 1;
        log(
          `CI still failing for ${task.id} (${failedCount} job(s)); auto-starting fix round ${nextAttempt}/${maxAttempts}...`
        );
        if (config.notifications.macos_popup) {
          notifyMacOS(
            `K9 · CI Fix Round ${nextAttempt}/${maxAttempts} (${task.id})`,
            `${failedCount} check(s) still failing; automatically retrying in Rex`,
            task.title
          );
        }
        try {
          await fixPRCIAction(config, db, task.id, {
            attempt: nextAttempt,
            maxAttempts,
            log,
          });
          changed = true;
        } catch (err) {
          const msg = err instanceof Error ? err.message : String(err);
          db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
          log(`Failed to dispatch CI fix round ${nextAttempt} for ${task.id}: ${msg}`);
          changed = true;
        }
      } else {
        db.setTaskCIFixLoop(task.id, { active: false, watchedSha: null, pushedAt: null });
        db.updateTask(task.id, {
          progress_step: `CI still failing after ${maxAttempts} auto-fix rounds`,
        });
        log(`CI auto-fix loop reached max rounds (${maxAttempts}) for ${task.id}`);
        if (config.notifications.macos_popup) {
          notifyMacOS(
            `K9 · CI Auto-Fix Stopped (${task.id})`,
            `Still failing after ${maxAttempts} rounds; manual review needed`,
            task.title
          );
        }
        changed = true;
      }
    }
  }

  return changed;
}

export async function mergePRAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { method?: MergeMethod; pushFixes?: boolean; waitForCI?: boolean; log?: LogFn } = {}
): Promise<{ task: TaskRecord; armed: boolean }> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (task.kind !== "pr") {
    throw new Error(`Task ${taskId} is not a pull request`);
  }

  const method: MergeMethod =
    options.method === "squash" || options.method === "rebase" ? options.method : "merge";

  const baseBranch = task.base_branch || "main";
  const baseRef = resolveBaseRef(task);
  if (
    config.autonomy.require_independent_verifier &&
    task.verifier_verdict !== "PASS" &&
    task.verifier_verdict !== "PASS+NOTES"
  ) {
    throw new Error(
      `Cannot merge PR #${task.number}: independent verification is required (current verdict: ${task.verifier_verdict || "none"}). Run Independent Verify first.`
    );
  }

  await fetchOriginBranch(config.repo_path, baseBranch);
  let localClean: boolean | null =
    task.local_merge_clean === 1 ? true : task.local_merge_clean === 0 ? false : null;
  let localConflictFiles: string[] = [];
  if (task.worktree_path && existsSync(task.worktree_path)) {
    try {
      const check = await checkWorktreeMergeability(task.worktree_path, baseRef);
      localClean = check.clean;
      localConflictFiles = check.conflictFiles;
    } catch {}
    try {
      const rebaseAssessment = await evaluatePreMergeRebase(
        task.worktree_path,
        baseRef,
        task.rebase_attempts || 0
      );
      recordTaskDecision(taskId, {
        phase: "rebase",
        decision: rebaseAssessment.recommendation,
        why: rebaseAssessment.reason,
        evidence: `base=${baseRef} behind=${rebaseAssessment.commitsBehind} attempts=${rebaseAssessment.rebaseAttempts}`,
        result: rebaseAssessment.mergeTreeClean ? "clean" : "conflicting",
      });
      if (rebaseAssessment.recommendation === "halt_max_rebases") {
        throw new Error(
          `Cannot merge PR #${task.number}: ${rebaseAssessment.reason}. Resolve manually before retrying.`
        );
      }
      if (
        (rebaseAssessment.recommendation === "safe_rebase" ||
          rebaseAssessment.recommendation === "lockfile_rebase") &&
        options.pushFixes
      ) {
        const rebased = await rebaseWorktreeOnto(task.worktree_path, baseRef);
        const nextAttempts = (task.rebase_attempts || 0) + 1;
        if (!rebased.ok) {
          db.updateTask(taskId, { rebase_attempts: nextAttempts });
          throw new Error(
            `Pre-merge rebase onto ${baseRef} failed for PR #${task.number}: ${rebased.error || "conflict"}`
          );
        }
        const newPatchId = await computePatchId(task.worktree_path, baseRef, "HEAD");
        const preserveVerdict = Boolean(task.verified_patch_id && newPatchId === task.verified_patch_id);
        db.updateTask(taskId, {
          rebase_attempts: nextAttempts,
          verified_head_sha: preserveVerdict ? rebased.headSha : task.verified_head_sha,
          verifier_verdict: preserveVerdict ? task.verifier_verdict : null,
        });
        localClean = true;
        localConflictFiles = [];
      }
    } catch (err) {
      if (err instanceof Error && err.message.startsWith("Cannot merge PR") || (err instanceof Error && err.message.startsWith("Pre-merge rebase"))) {
        throw err;
      }
    }
  }

  let remoteMergeable: MergeableStatus = normalizeMergeable(task.mergeable);
  let remoteMergeState = task.merge_state_status;
  let currentHeadSha = task.head_sha;
  let currentCiStatus = task.ci_status || "none";
  try {
    const livePR = await getPR(config.repo, task.number);
    currentHeadSha = livePR.headRefOid || currentHeadSha;
    const liveCi = summarizePRChecks(livePR.statusCheckRollup);
    currentCiStatus = liveCi.ciStatus;
    db.updateTaskCI(taskId, liveCi.ciStatus, JSON.stringify(liveCi.checks));
    remoteMergeable = normalizeMergeable(livePR.mergeable);
    remoteMergeState = livePR.mergeStateStatus ? livePR.mergeStateStatus.toUpperCase() : null;
    if (remoteMergeable === "UNKNOWN" || !remoteMergeState || remoteMergeState === "UNKNOWN") {
      const liveInfo = await getPRMergeInfo(config.repo, task.number);
      remoteMergeable = liveInfo.mergeable;
      remoteMergeState = liveInfo.mergeStateStatus;
    }
  } catch {}

  db.updateTaskMergeState(taskId, {
    mergeable: remoteMergeable,
    merge_state_status: remoteMergeState,
    local_merge_clean: localClean === null ? null : localClean ? 1 : 0,
    conflict_files_json: localClean === null ? task.conflict_files_json : JSON.stringify(localConflictFiles),
  });

  if (localClean === false) {
    const fileSummary =
      localConflictFiles.length > 0 ? ` (${localConflictFiles.slice(0, 5).join(", ")})` : "";
    throw new Error(
      `Cannot merge PR #${task.number}: merge conflicts detected against latest origin/main${fileSummary}. Resolve conflicts in Rex first.`
    );
  }

  const remoteConflicting = remoteMergeable === "CONFLICTING" || remoteMergeState === "DIRTY";
  if (remoteConflicting && (!options.pushFixes || localClean !== true)) {
    throw new Error(
      `Cannot merge PR #${task.number}: GitHub reports merge conflicts with main. Resolve conflicts in Rex or push a verified conflict-free local resolution first.`
    );
  }

  let pushedNewCommits = false;
  let pushedSha: string | null = null;

  if (options.pushFixes) {
    const pushRes = await pushPRWorktreeFixes(config, db, task, log);
    if (pushRes.pushed) {
      pushedSha = pushRes.pushedSha;
      pushedNewCommits = true;
      currentCiStatus = "pending";
    }
  }

  const shouldWaitForCI =
    options.waitForCI !== undefined
      ? options.waitForCI
      : pushedNewCommits || currentCiStatus !== "passing";

  if (shouldWaitForCI && (pushedNewCommits || currentCiStatus !== "passing")) {
    const expectedSha = pushedSha || currentHeadSha;
    const armedTask = db.setTaskAutoMerge(taskId, method, expectedSha) || db.getTask(taskId) || task;
    log(`Armed CI auto-merge for ${taskId} (${method})`);
    if (config.notifications.macos_popup) {
      notifyMacOS("K9 · Auto-Merge Armed", `Waiting for CI to pass on PR #${task.number}`, task.title);
    }
    return { task: armedTask, armed: true };
  }

  if (pushedNewCommits) {
    await Bun.sleep(1000);
  }
  log(`Merging PR #${task.number} via ${method}...`);
  await mergePR(config.repo, task.number, method);
  const readBack = await readBackPRMergeState(config.repo, task.number);
  const confirmedMerged = readBack.state === "MERGED" && Boolean(readBack.mergedAt);
  recordTaskDecision(taskId, {
    phase: "merge",
    decision: confirmedMerged ? `merged:${method}` : `merge-queued:${readBack.state}`,
    why: confirmedMerged
      ? `Confirmed MERGED at ${readBack.mergedAt}`
      : `PR remained ${readBack.state} after merge request (likely merge queue)`,
    evidence: `base=${readBack.baseRefName} mergeState=${readBack.mergeStateStatus || "UNKNOWN"}`,
    result: confirmedMerged ? "MERGED" : readBack.state,
  });

  if (!confirmedMerged) {
    const expectedSha = pushedSha || readBack.headRefOid || currentHeadSha;
    const armedTask = db.setTaskAutoMerge(taskId, method, expectedSha) || db.getTask(taskId) || task;
    db.updateTask(taskId, {
      progress_step: `Merge queued on GitHub (${readBack.state}); watching until confirmed merged`,
    });
    refreshTaskDecisionBrief(config, db, taskId);
    return { task: db.getTask(taskId) || armedTask, armed: true };
  }

  db.setTaskAutoMerge(taskId, null, null);
  const updated = await cleanupAndArchiveTask(
    config,
    db,
    task,
    formatAutoArchiveSummary(config, "merged_k9", method),
    log
  );
  await archiveLinkedIssuesForMergedPR(config, db, task.number, log);
  if (config.autonomy.auto_restack_children) {
    await restackChildrenAfterParentMerge(config, db, task.number, readBack.baseRefName || baseBranch, log);
  }
  syncAllPRStacks(db);
  if (config.notifications.macos_popup) {
    notifyMacOS(`K9 · Merged PR #${task.number}`, `Merged (${method}) and cleaned up worktree`, task.title);
  }
  return { task: updated, armed: false };
}

export function cancelAutoMergeAction(
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): TaskRecord {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  const updated = db.setTaskAutoMerge(taskId, null, null) || task;
  log(`Cancelled CI auto-merge for ${taskId}`);
  return updated;
}

export async function checkArmedAutoMerges(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<boolean> {
  const armedTasks = db.listArmedAutoMergeTasks();
  if (armedTasks.length === 0) {
    return false;
  }

  let changed = false;
  for (const task of armedTasks) {
    if (task.kind !== "pr" || !task.auto_merge_method) {
      continue;
    }

    let pr: GitHubPR;
    try {
      pr = await getPR(config.repo, task.number);
    } catch (err) {
      log(`Auto-merge check failed for ${task.id}: ${err instanceof Error ? err.message : String(err)}`);
      continue;
    }

    if (pr.state === "MERGED" || pr.state === "CLOSED") {
      db.setTaskAutoMerge(task.id, null, null);
      await cleanupAndArchiveTask(
        config,
        db,
        task,
        formatAutoArchiveSummary(config, pr.state === "MERGED" ? "external_merged" : "external_closed"),
        log
      );
      if (pr.state === "MERGED") {
        await archiveLinkedIssuesForMergedPR(config, db, task.number, log);
      }
      log(`Auto-archived ${task.id} (${pr.state})`);
      changed = true;
      continue;
    }

    const ci = summarizePRChecks(pr.statusCheckRollup);
    const ciChecksJson = JSON.stringify(ci.checks);
    if (task.ci_status !== ci.ciStatus || task.ci_checks_json !== ciChecksJson) {
      db.updateTaskCI(task.id, ci.ciStatus, ciChecksJson);
      changed = true;
    }

    let mergeable = normalizeMergeable(pr.mergeable);
    let mergeStateStatus = pr.mergeStateStatus ? pr.mergeStateStatus.toUpperCase() : null;
    if (mergeable === "UNKNOWN" || !mergeStateStatus || mergeStateStatus === "UNKNOWN") {
      try {
        const info = await getPRMergeInfo(config.repo, task.number);
        mergeable = info.mergeable;
        mergeStateStatus = info.mergeStateStatus;
      } catch {}
    }
    if (task.mergeable !== mergeable || task.merge_state_status !== mergeStateStatus) {
      db.updateTaskMergeState(task.id, {
        mergeable,
        merge_state_status: mergeStateStatus,
        local_merge_clean: task.local_merge_clean,
        conflict_files_json: task.conflict_files_json,
      });
      changed = true;
    }

    if (task.auto_merge_sha && pr.headRefOid && pr.headRefOid !== task.auto_merge_sha) {
      db.setTaskAutoMerge(task.id, null, null);
      log(`Disarmed auto-merge for ${task.id}: PR head changed to ${pr.headRefOid.slice(0, 7)}`);
      if (config.notifications.macos_popup) {
        notifyMacOS(
          "K9 · Auto-Merge Cancelled",
          `PR #${task.number} updated with new commits; auto-merge cancelled`,
          task.title
        );
      }
      changed = true;
      continue;
    }

    if (ci.ciStatus === "failing") {
      db.setTaskAutoMerge(task.id, null, null);
      log(`Disarmed auto-merge for ${task.id}: GitHub CI failed`);
      if (config.notifications.macos_popup) {
        notifyMacOS(
          "K9 · Auto-Merge Cancelled",
          `PR #${task.number} CI failed; auto-merge cancelled`,
          task.title
        );
      }
      changed = true;
      continue;
    }

    if (ci.ciStatus === "passing" && mergeable !== "CONFLICTING" && mergeStateStatus !== "DIRTY") {
      if (
        config.autonomy.require_independent_verifier &&
        task.verifier_verdict !== "PASS" &&
        task.verifier_verdict !== "PASS+NOTES"
      ) {
        db.setTaskAutoMerge(task.id, null, null);
        log(`Disarmed auto-merge for ${task.id}: independent verification required`);
        changed = true;
        continue;
      }
      const method = task.auto_merge_method;
      try {
        log(`CI passed for ${task.id}; auto-merging PR #${task.number} via ${method}...`);
        await mergePR(config.repo, task.number, method);
        const readBack = await readBackPRMergeState(config.repo, task.number);
        const confirmedMerged = readBack.state === "MERGED" && Boolean(readBack.mergedAt);
        recordTaskDecision(task.id, {
          phase: "merge",
          decision: confirmedMerged ? `auto-merged:${method}` : `merge-queued:${readBack.state}`,
          why: confirmedMerged
            ? `Confirmed MERGED at ${readBack.mergedAt}`
            : `Remained ${readBack.state} after merge request`,
          evidence: `base=${readBack.baseRefName}`,
          result: confirmedMerged ? "MERGED" : readBack.state,
        });
        if (!confirmedMerged) {
          db.updateTask(task.id, {
            progress_step: `Merge queued on GitHub (${readBack.state}); watching until confirmed merged`,
          });
          changed = true;
          continue;
        }
        db.setTaskAutoMerge(task.id, null, null);
        await cleanupAndArchiveTask(
          config,
          db,
          task,
          formatAutoArchiveSummary(config, "auto_merged_k9", method),
          log
        );
        await archiveLinkedIssuesForMergedPR(config, db, task.number, log);
        if (config.autonomy.auto_restack_children) {
          await restackChildrenAfterParentMerge(
            config,
            db,
            task.number,
            readBack.baseRefName || task.base_branch || "main",
            log
          );
        }
        syncAllPRStacks(db);
        if (config.notifications.macos_popup) {
          notifyMacOS(`K9 · Auto-Merged PR #${task.number}`, "CI passed; merged and cleaned up", task.title);
        }
        changed = true;
      } catch (err) {
        log(
          `Auto-merge failed for ${task.id}: ${err instanceof Error ? err.message : String(err)}`
        );
      }
    }
  }

  return changed;
}

export async function closeTaskAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { comment?: string; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  const targetType = task.kind === "pr" ? "pr" : "issue";
  log(`Closing ${targetType} #${task.number} on GitHub...`);
  await closeItem(config.repo, targetType, task.number, options.comment);
  const updated = await cleanupAndArchiveTask(
    config,
    db,
    task,
    formatAutoArchiveSummary(config, "closed_k9"),
    log
  );
  if (config.notifications.macos_popup) {
    notifyMacOS(`K9 · Closed ${task.id}`, "Closed on GitHub and cleaned up worktree", task.title);
  }
  return updated;
}

let installingDeviceInFlight: string | null = null;

export async function installOnDeviceAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { log?: LogFn } = {}
): Promise<{ output: string }> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (!task.worktree_path || !existsSync(task.worktree_path)) {
    throw new Error(`Worktree not found for ${taskId}; rerun task to recreate worktree`);
  }
  if (installingDeviceInFlight) {
    throw new Error(
      `Another device install (${installingDeviceInFlight}) is already in progress; wait for it to finish.`
    );
  }

  installingDeviceInFlight = taskId;
  try {
    const makeArgs = ["make", "install"];
    if (config.build_cache.enabled) {
      const deviceDerived = resolveDeviceDerivedPath(config);
      makeArgs.push(`DERIVED=${deviceDerived}`);
      log(`Installing ${taskId} on physical iOS device (make install DERIVED=${deviceDerived})...`);
    } else {
      log(`Installing ${taskId} on physical iOS device (make install)...`);
    }

    const res = await runCommand(makeArgs, {
      cwd: task.worktree_path,
      timeoutMs: 240000,
    });

    const combined = stripAnsi(`${res.stdout}\n${res.stderr}`).trim();
    const tailLines = combined
      .split("\n")
      .map((l) => l.trimEnd())
      .filter(Boolean)
      .slice(-40)
      .join("\n");

    if (res.exitCode !== 0) {
      log(`make install failed for ${taskId} (exit ${res.exitCode})`);
      if (res.exitCode === 124) {
        throw new Error("make install timed out after 240s; unlock your iPhone and check USB/Wi-Fi connection.");
      }
      if (/no connected|no eligible|unable to find a destination|not connected/i.test(combined)) {
        throw new Error("No unlocked physical iPhone detected. Connect and unlock your device, then retry.");
      }
      if (/locked|passcode/i.test(combined)) {
        throw new Error("Physical iPhone appears locked. Unlock your device and retry make install.");
      }
      const shortErr = tailLines.split("\n").slice(-6).join(" | ");
      throw new Error(`make install failed (exit ${res.exitCode}): ${shortErr || "unknown build/install error"}`);
    }

    log(`Installed ${taskId} on physical iOS device`);
    if (config.notifications.macos_popup) {
      notifyMacOS(`K9 · Installed ${taskId}`, "make install succeeded on iPhone", task.title);
    }
    return { output: tailLines };
  } finally {
    installingDeviceInFlight = null;
  }
}

function readPriorFindingsSummary(taskId: string, fallback?: string | null): string {
  const resultPath = getResultPath(taskId);
  const parts: string[] = [];
  if (existsSync(resultPath)) {
    try {
      const prior = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
      if (prior.decision_card?.problem_solved) {
        parts.push(`Problem: ${prior.decision_card.problem_solved}`);
      }
      if (prior.decision_card?.solution_summary) {
        parts.push(`Solution: ${prior.decision_card.solution_summary}`);
      }
      if (prior.summary && parts.length === 0) {
        parts.push(prior.summary);
      }
      if (Array.isArray(prior.fixes_applied_by_agent) && prior.fixes_applied_by_agent.length > 0) {
        parts.push(`Fixes:\n${prior.fixes_applied_by_agent.map((f) => `- ${f}`).join("\n")}`);
      }
    } catch {}
  }
  if (parts.length === 0 && fallback) {
    parts.push(fallback);
  }
  return parts.join("\n\n").trim() || "(none)";
}

export async function replyReviewThreadAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { threadId: string; commentId?: string | null; body: string; resolve?: boolean; log?: LogFn }
): Promise<{ task: TaskRecord; unresolvedCount: number }> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task || task.kind !== "pr") {
    throw new Error(`PR task ${taskId} not found`);
  }
  const targetId = (options.commentId || options.threadId || "").trim();
  if (!targetId) {
    throw new Error("Review thread ID is required");
  }
  await replyToPRReviewThread(config.repo, task.number, targetId, options.body);
  if (options.resolve && options.threadId) {
    await resolvePRReviewThread(options.threadId);
  }

  let unresolvedCount = task.unresolved_threads_count;
  try {
    const livePR = await getPR(config.repo, task.number);
    await syncPRWatchMetadata(config, db, taskId, livePR, { fetchThreads: true, log });
    unresolvedCount = db.getTask(taskId)?.unresolved_threads_count ?? unresolvedCount;
  } catch {}

  recordTaskDecision(taskId, {
    phase: "review-triage",
    decision: options.resolve ? "reply+resolve" : "reply",
    why: options.body.slice(0, 120),
    evidence: `thread=${options.threadId}`,
    result: `unresolved=${unresolvedCount}`,
  });
  refreshTaskDecisionBrief(config, db, taskId);
  log(`Replied to review thread ${options.threadId} on ${taskId}`);
  return { task: db.getTask(taskId) || task, unresolvedCount };
}

export async function triageReviewThreadsAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { guidance?: string | null; preferredEngine?: string | null; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task || task.kind !== "pr") {
    throw new Error(`PR task ${taskId} not found`);
  }

  const livePR = await getPR(config.repo, task.number);
  await syncPRWatchMetadata(config, db, taskId, livePR, { fetchThreads: true, log });
  const refreshed = db.getTask(taskId) || task;
  const threads = parseJsonSafe<ReviewThreadSummary[]>(refreshed.review_threads_json, []);
  if (threads.length === 0) {
    throw new Error(`PR #${task.number} has no unresolved review threads to triage`);
  }
  lastTriagedThreadFingerprint.set(taskId, computeThreadFingerprint(refreshed, threads));

  const threadsSummary = threads
    .map((t, idx) => {
      const loc = t.path ? `${t.path}${t.line ? `:${t.line}` : ""}` : "(general)";
      const badge = t.isBugbot ? "[bot/bugbot]" : t.isBot ? "[bot]" : "[human]";
      return [
        `### Thread ${idx + 1} (${t.id}) ${badge} by @${t.author} at \`${loc}\``,
        t.url ? `URL: ${t.url}` : "",
        `Comment:\n${t.body.slice(0, 1200)}`,
      ]
        .filter(Boolean)
        .join("\n");
    })
    .join("\n\n");

  const runDir = getRunDir(taskId);
  const resultPath = getResultPath(taskId);
  if (existsSync(resultPath)) {
    try {
      copyFileSync(resultPath, join(runDir, "result-prior.json"));
      unlinkSync(resultPath);
    } catch {}
  }
  const progressPath = getProgressPath(taskId);
  if (existsSync(progressPath)) {
    try {
      unlinkSync(progressPath);
    } catch {}
  }

  writeFileSync(
    getThreadsRequestPath(taskId),
    `${JSON.stringify(
      {
        threads_summary: threadsSummary,
        guidance: (options.guidance || "").trim(),
        requested_at: new Date().toISOString(),
      },
      null,
      2
    )}\n`,
    "utf8"
  );

  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);

  const nextEngine = options.preferredEngine || task.engine || config.executor.active_engine;
  db.updateTask(taskId, {
    status: "queued",
    engine: nextEngine,
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    progress_percent: 0,
    progress_step: `Queued to triage ${threads.length} review thread(s)`,
    live_activity: null,
    finished_at: null,
    retry_count: 0,
    last_error: null,
    summary: `Queued to triage ${threads.length} review thread(s)`,
  });

  recordTaskDecision(taskId, {
    phase: "review-triage",
    decision: "queue-triage",
    why: `Dispatching agent to triage ${threads.length} unresolved review thread(s)`,
    evidence: `engine=${nextEngine}`,
    result: "queued",
  });
  log(`Queued review thread triage for ${taskId} (${threads.length} thread(s))`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || refreshed;
}

export async function babysitPRAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): Promise<{ task: TaskRecord; decision: TierDecision; actionTaken: string }> {
  const task = db.getTask(taskId);
  if (!task || task.kind !== "pr") {
    throw new Error(`PR task ${taskId} not found`);
  }

  const livePR = await getPR(config.repo, task.number);
  const ci = summarizePRChecks(livePR.statusCheckRollup);
  db.updateTaskCI(taskId, ci.ciStatus, JSON.stringify(ci.checks));
  await fetchOriginBranch(config.repo_path, livePR.baseRefName || task.base_branch || "main");
  await syncPRMergeState(config, db, taskId, livePR);
  const decision =
    (await syncPRWatchMetadata(config, db, taskId, livePR, { fetchThreads: true, log })) ||
    selectTierMajorDecision([buildWatchSnapshotForTask(db.getTask(taskId) || task, livePR)]);
  syncAllPRStacks(db);

  let actionTaken = "none";
  if (decision.tier === "merge-conflicts" || decision.tier === "failing-checks") {
    await fixPRCIAction(config, db, taskId, { log });
    actionTaken = `dispatched_fix_ci (${decision.tier})`;
  } else if (decision.tier === "review-threads") {
    await triageReviewThreadsAction(config, db, taskId, { log });
    actionTaken = "dispatched_triage_review_threads";
  } else if (decision.tier === "merge-gate") {
    actionTaken = `waiting_merge_gate (${decision.gateReason || decision.reason})`;
  } else {
    actionTaken = "ready";
  }

  recordTaskDecision(taskId, {
    phase: "babysit",
    decision: decision.tier,
    why: decision.reason,
    evidence: `action=${actionTaken}`,
    result: decision.tier,
  });
  refreshTaskDecisionBrief(config, db, taskId);
  log(`Babysit ${taskId}: tier=${decision.tier} -> ${actionTaken}`);
  return { task: db.getTask(taskId) || task, decision, actionTaken };
}

export function setAutonomyConfigAction(
  patch: Partial<AutonomyConfig>,
  log: LogFn = () => {}
): AutonomyConfig {
  const updated = updateAutonomyConfig(patch);
  log(`Updated autonomy config: default=${updated.default_level}`);
  return updated;
}

export function setTaskAutonomyAction(
  db: K9Database,
  taskId: string,
  level: AutonomyLevel | null,
  log: LogFn = () => {}
): TaskRecord {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  const validLevel: AutonomyLevel | null =
    level === "manual" || level === "babysit" || level === "autopilot" ? level : null;
  const updated = db.updateTask(taskId, { autonomy_level: validLevel }) || task;
  recordTaskDecision(taskId, {
    phase: "autonomy",
    decision: `set-level:${validLevel || "inherit"}`,
    why: "Maintainer updated per-task autonomy level",
    evidence: `task=${taskId}`,
    result: validLevel || "inherit",
  });
  log(`Updated autonomy level for ${taskId} -> ${validLevel || "inherit"}`);
  return updated;
}

export async function runIndependentVerifyAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { preferredEngine?: string | null; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  const verifierEngine = options.preferredEngine || resolveVerifierHarness(config, task.engine);
  const priorFindings = readPriorFindingsSummary(taskId, task.summary);

  const runDir = getRunDir(taskId);
  const resultPath = getResultPath(taskId);
  if (existsSync(resultPath)) {
    try {
      copyFileSync(resultPath, join(runDir, "result-author.json"));
      unlinkSync(resultPath);
    } catch {}
  }
  const progressPath = getProgressPath(taskId);
  if (existsSync(progressPath)) {
    try {
      unlinkSync(progressPath);
    } catch {}
  }

  writeFileSync(
    getVerifyRequestPath(taskId),
    `${JSON.stringify(
      {
        verifier_engine: verifierEngine,
        author_engine: task.engine || config.executor.active_engine,
        base_ref: resolveBaseRef(task),
        prior_findings: priorFindings,
        requested_at: new Date().toISOString(),
      },
      null,
      2
    )}\n`,
    "utf8"
  );

  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);

  db.updateTask(taskId, {
    status: "queued",
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    progress_percent: 0,
    progress_step: `Queued for independent verification (${verifierEngine})`,
    live_activity: null,
    finished_at: null,
    retry_count: 0,
    last_error: null,
    summary: `Queued for independent verification (${verifierEngine})`,
  });

  recordTaskDecision(taskId, {
    phase: "verify",
    decision: `queue-verifier:${verifierEngine}`,
    why: `Independent verification requested (author=${task.engine || "unknown"})`,
    evidence: `verifier=${verifierEngine}`,
    result: "queued",
  });
  log(`Queued independent verification for ${taskId} using ${verifierEngine}`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export async function runInterrogateAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  options: { preferredEngine?: string | null; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  const interrogateEngine = options.preferredEngine || resolveVerifierHarness(config, task.engine);
  const priorFindings = readPriorFindingsSummary(taskId, task.summary);

  const runDir = getRunDir(taskId);
  const resultPath = getResultPath(taskId);
  if (existsSync(resultPath)) {
    try {
      copyFileSync(resultPath, join(runDir, "result-prior.json"));
      unlinkSync(resultPath);
    } catch {}
  }
  const progressPath = getProgressPath(taskId);
  if (existsSync(progressPath)) {
    try {
      unlinkSync(progressPath);
    } catch {}
  }

  writeFileSync(
    getInterrogateRequestPath(taskId),
    `${JSON.stringify(
      {
        interrogate_engine: interrogateEngine,
        author_engine: task.engine || config.executor.active_engine,
        base_ref: resolveBaseRef(task),
        prior_findings: priorFindings,
        requested_at: new Date().toISOString(),
      },
      null,
      2
    )}\n`,
    "utf8"
  );

  await stopOwnedRexSession(task);
  db.releaseSimulator(taskId);
  notifiedInputForTask.delete(taskId);
  lastTailHash.delete(taskId);
  transientErrorSeenAt.delete(taskId);

  db.updateTask(taskId, {
    status: "queued",
    rex_session_id: null,
    rex_window_id: null,
    rex_session_label: null,
    simulator_udid: null,
    progress_percent: 0,
    progress_step: `Queued for adversarial interrogation (${interrogateEngine})`,
    live_activity: null,
    finished_at: null,
    retry_count: 0,
    last_error: null,
    summary: `Queued for adversarial interrogation (${interrogateEngine})`,
  });

  recordTaskDecision(taskId, {
    phase: "interrogate",
    decision: `queue-interrogate:${interrogateEngine}`,
    why: `Adversarial cross-model review requested (author=${task.engine || "unknown"})`,
    evidence: `reviewer=${interrogateEngine}`,
    result: "queued",
  });
  log(`Queued adversarial interrogation for ${taskId} using ${interrogateEngine}`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export function getDecisionLogAction(taskId: string): DecisionEntry[] {
  return readDecisionLog(getRunDir(taskId));
}

async function restackSingleChildPR(
  config: K9Config,
  db: K9Database,
  child: TaskRecord,
  newBaseBranch: string,
  retargetRemote: boolean,
  log: LogFn
): Promise<{ taskId: string; ok: boolean; verdictRetained: boolean; error?: string }> {
  const targetBaseRef = newBaseBranch.startsWith("origin/") ? newBaseBranch : `origin/${newBaseBranch}`;
  if (retargetRemote && child.base_branch !== newBaseBranch) {
    try {
      await retargetPRBase(config.repo, child.number, newBaseBranch);
      db.updateTask(child.id, { base_branch: newBaseBranch });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      return { taskId: child.id, ok: false, verdictRetained: false, error: msg };
    }
  }

  let worktreePath = child.worktree_path;
  if (!worktreePath || !existsSync(worktreePath)) {
    try {
      const wt = await preparePRWorktree(config, child.number);
      worktreePath = wt.worktreePath;
      db.updateTask(child.id, { worktree_path: wt.worktreePath, branch_name: wt.branchName });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      return { taskId: child.id, ok: false, verdictRetained: false, error: msg };
    }
  }

  const rebaseRes = await rebaseWorktreeOnto(worktreePath, targetBaseRef);
  const nextAttempts = (child.rebase_attempts || 0) + 1;
  if (!rebaseRes.ok) {
    db.updateTask(child.id, { rebase_attempts: nextAttempts });
    recordTaskDecision(child.id, {
      phase: "restack",
      decision: "rebase-conflict",
      why: rebaseRes.error || "Rebase conflict during restack",
      evidence: `target=${targetBaseRef}`,
      result: "conflict",
    });
    return {
      taskId: child.id,
      ok: false,
      verdictRetained: false,
      error: rebaseRes.error || "Rebase conflict",
    };
  }

  const remoteBranch = child.head_ref_name || child.branch_name || `k9/pr-${child.number}`;
  const pushRes = await pushWorktreeWithLease(worktreePath, remoteBranch);
  if (!pushRes.ok) {
    return {
      taskId: child.id,
      ok: false,
      verdictRetained: false,
      error: pushRes.error || "force-with-lease push failed",
    };
  }

  const newPatchId = await computePatchId(worktreePath, targetBaseRef, "HEAD");
  const verdictRetained = Boolean(child.verified_patch_id && newPatchId === child.verified_patch_id);
  db.updateTask(child.id, {
    base_branch: newBaseBranch,
    head_sha: pushRes.headSha || rebaseRes.headSha || child.head_sha,
    rebase_attempts: nextAttempts,
    verified_head_sha: verdictRetained ? pushRes.headSha || rebaseRes.headSha : child.verified_head_sha,
    verifier_verdict: verdictRetained ? child.verifier_verdict : null,
  });
  recordTaskDecision(child.id, {
    phase: "restack",
    decision: verdictRetained ? "restacked+verdict-retained" : "restacked",
    why: `Rebased onto ${targetBaseRef} and pushed with --force-with-lease`,
    evidence: `patchId=${(newPatchId || "").slice(0, 12)} retained=${verdictRetained}`,
    result: "ok",
  });
  refreshTaskDecisionBrief(config, db, child.id);
  log(`Restacked ${child.id} onto ${newBaseBranch} (verdictRetained=${verdictRetained})`);
  return { taskId: child.id, ok: true, verdictRetained };
}

async function restackChildrenAfterParentMerge(
  config: K9Config,
  db: K9Database,
  mergedPrNumber: number,
  targetBaseBranch: string,
  log: LogFn
): Promise<Array<{ taskId: string; ok: boolean; verdictRetained: boolean; error?: string }>> {
  const parentTaskId = `pr-${mergedPrNumber}`;
  const children = db.listChildTasks(parentTaskId);
  const results: Array<{ taskId: string; ok: boolean; verdictRetained: boolean; error?: string }> = [];
  for (const child of children) {
    if (child.kind !== "pr") {
      continue;
    }
    const res = await restackSingleChildPR(config, db, child, targetBaseBranch, true, log);
    results.push(res);
  }
  return results;
}

function resolveStackTasks(db: K9Database, stackIdOrTaskId: string): TaskRecord[] {
  const byStack = db.listStackTasks(stackIdOrTaskId);
  if (byStack.length > 0) {
    return byStack;
  }
  const task = db.getTask(stackIdOrTaskId);
  if (!task) {
    throw new Error(`Stack or task ${stackIdOrTaskId} not found`);
  }
  if (task.stack_id) {
    const grouped = db.listStackTasks(task.stack_id);
    if (grouped.length > 0) {
      return grouped;
    }
  }
  return [task];
}

export async function restackStackAction(
  config: K9Config,
  db: K9Database,
  stackIdOrTaskId: string,
  log: LogFn = () => {}
): Promise<{ results: Array<{ taskId: string; ok: boolean; verdictRetained: boolean; error?: string }> }> {
  syncAllPRStacks(db);
  const stackTasks = resolveStackTasks(db, stackIdOrTaskId);
  const results: Array<{ taskId: string; ok: boolean; verdictRetained: boolean; error?: string }> = [];

  for (let i = 0; i < stackTasks.length; i++) {
    const current = db.getTask(stackTasks[i].id) || stackTasks[i];
    if (current.kind !== "pr") {
      continue;
    }
    const parent = current.parent_task_id ? db.getTask(current.parent_task_id) : null;
    const parentMerged = parent ? parent.status === "archived" : false;
    const targetBase = parentMerged
      ? parent?.base_branch || "main"
      : current.base_branch || "main";
    const res = await restackSingleChildPR(config, db, current, targetBase, parentMerged, log);
    results.push(res);
    if (!res.ok) {
      break;
    }
  }

  syncAllPRStacks(db);
  return { results };
}

export async function shipStackAction(
  config: K9Config,
  db: K9Database,
  stackIdOrTaskId: string,
  options: { method?: MergeMethod; log?: LogFn } = {}
): Promise<{
  shipped: string[];
  restacked: string[];
  stoppedAt: string | null;
  reason: string;
}> {
  const log = options.log || (() => {});
  const method = options.method || "merge";
  syncAllPRStacks(db);
  const stackTasks = resolveStackTasks(db, stackIdOrTaskId);
  const shipped: string[] = [];
  const restacked: string[] = [];
  let stoppedAt: string | null = null;
  let reason = "All PRs in stack shipped cleanly.";

  for (let i = 0; i < stackTasks.length; i++) {
    const current = db.getTask(stackTasks[i].id) || stackTasks[i];
    if (current.kind !== "pr" || current.status === "archived") {
      continue;
    }

    const livePR = await getPR(config.repo, current.number);
    const ci = summarizePRChecks(livePR.statusCheckRollup);
    db.updateTaskCI(current.id, ci.ciStatus, JSON.stringify(ci.checks));
    await syncPRMergeState(config, db, current.id, livePR);
    const decision =
      (await syncPRWatchMetadata(config, db, current.id, livePR, { fetchThreads: true, log })) ||
      selectTierMajorDecision([buildWatchSnapshotForTask(current, livePR)]);
    const refreshed = db.getTask(current.id) || current;

    if (!decision.ready) {
      stoppedAt = refreshed.id;
      reason = `Stopped at PR #${refreshed.number} (${decision.tier}: ${decision.reason})`;
      break;
    }
    if (
      config.autonomy.require_independent_verifier &&
      refreshed.verifier_verdict !== "PASS" &&
      refreshed.verifier_verdict !== "PASS+NOTES"
    ) {
      stoppedAt = refreshed.id;
      reason = `Stopped at PR #${refreshed.number}: independent verification required`;
      break;
    }

    const mergeRes = await mergePRAction(config, db, refreshed.id, {
      method,
      pushFixes: false,
      waitForCI: false,
      log,
    });
    if (mergeRes.armed) {
      stoppedAt = refreshed.id;
      reason = `PR #${refreshed.number} queued for merge; waiting before shipping upper stack`;
      break;
    }
    shipped.push(refreshed.id);

    if (i + 1 < stackTasks.length) {
      const nextChild = db.getTask(stackTasks[i + 1].id);
      if (nextChild && nextChild.kind === "pr") {
        const restackRes = await restackSingleChildPR(
          config,
          db,
          nextChild,
          refreshed.base_branch || "main",
          true,
          log
        );
        if (!restackRes.ok) {
          stoppedAt = nextChild.id;
          reason = `Merged PR #${refreshed.number}, but restack of PR #${nextChild.number} failed: ${restackRes.error}`;
          break;
        }
        restacked.push(nextChild.id);
        if (!restackRes.verdictRetained) {
          stoppedAt = nextChild.id;
          reason = `Merged PR #${refreshed.number} and restacked PR #${nextChild.number}; stopping for fresh CI/verification after patch-id changed`;
          break;
        }
      }
    }
  }

  syncAllPRStacks(db);
  return { shipped, restacked, stoppedAt, reason };
}

export async function auditDiskAction(
  config: K9Config,
  db: K9Database
): Promise<DiskAuditReport> {
  const activeTasks = db.listTasks(false);
  const activeWorktreePaths = new Set<string>();
  const openPrBranches = new Set<string>();
  for (const task of activeTasks) {
    if (task.worktree_path) {
      activeWorktreePaths.add(resolve(task.worktree_path));
    }
    if (task.kind === "pr") {
      if (task.head_ref_name) {
        openPrBranches.add(task.head_ref_name);
      }
      if (task.branch_name) {
        openPrBranches.add(task.branch_name);
      }
    }
  }
  return auditDiskUsage({
    repoPath: config.repo_path,
    worktreeRoot: config.worktree_root,
    derivedDataRoot: config.build_cache.root,
    activeWorktreePaths,
    openPrBranches,
  });
}

export async function cleanDiskAction(
  config: K9Config,
  db: K9Database,
  options: {
    cleanWorktrees?: boolean;
    cleanUnavailableSimulators?: boolean;
    cleanOrphanDerivedData?: boolean;
    log?: LogFn;
  } = {}
): Promise<{ report: DiskAuditReport; cleanup: DiskCleanupResult }> {
  const log = options.log || (() => {});
  const report = await auditDiskAction(config, db);
  const cleanup = await cleanSafeDiskItems(report, {
    repoPath: config.repo_path,
    cleanWorktrees: options.cleanWorktrees,
    cleanUnavailableSimulators: options.cleanUnavailableSimulators,
    cleanOrphanDerivedData: options.cleanOrphanDerivedData,
  });
  log(
    `Disk cleanup reclaimed ${Math.round(cleanup.reclaimedBytes / (1024 * 1024))} MB (${cleanup.removedPaths.length} path(s), ${cleanup.removedSimulatorUdids.length} simulator(s))`
  );
  const freshReport = await auditDiskAction(config, db);
  return { report: freshReport, cleanup };
}

export async function enqueueLocalBranchAction(
  config: K9Config,
  db: K9Database,
  branchName: string,
  options: { preferredEngine?: string | null; guidance?: string | null; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const inspected = await inspectLocalBranch(config, branchName);
  const taskId = `local-${inspected.slug}`;

  const task = db.upsertTask({
    id: taskId,
    kind: "local",
    number: 0,
    title: inspected.subject,
    url: `file://${inspected.worktreePath}`,
    author: config.pr_policy.self_authors[0] || "local",
    head_sha: inspected.headSha,
    status: "queued",
    engine: options.preferredEngine || config.executor.active_engine,
    summary:
      (options.guidance && options.guidance.trim()) ||
      `Local branch ${inspected.branchName} (${inspected.aheadCount} commit(s) ahead of origin/main)`,
  });

  let slopJson: string | null = null;
  try {
    const slop = await scanDiffForCommentSlop(inspected.worktreePath, "origin/main");
    slopJson = JSON.stringify(slop);
  } catch {}

  db.updateTask(taskId, {
    worktree_path: inspected.worktreePath,
    branch_name: inspected.branchName,
    head_ref_name: inspected.branchName,
    base_branch: "main",
    comment_slop_json: slopJson,
  });

  recordTaskDecision(taskId, {
    phase: "triage",
    decision: "enqueue-local-branch",
    why: `Local branch ${inspected.branchName} queued for Pre-PR QA`,
    evidence: `ahead=${inspected.aheadCount} worktree=${inspected.worktreePath}`,
    result: "queued",
  });
  refreshTaskDecisionBrief(config, db, taskId);
  log(`Enqueued local branch ${inspected.branchName} as ${taskId}`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export async function scanCommentSlopAction(
  config: K9Config,
  db: K9Database,
  taskId: string,
  log: LogFn = () => {}
): Promise<{ task: TaskRecord; report: CommentSlopReport }> {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  if (!task.worktree_path || !existsSync(task.worktree_path)) {
    throw new Error(`Worktree not found for ${taskId}`);
  }
  const baseRef = resolveBaseRef(task);
  const report = await scanDiffForCommentSlop(task.worktree_path, baseRef);
  db.updateTask(taskId, { comment_slop_json: JSON.stringify(report) });
  recordTaskDecision(taskId, {
    phase: "quality-gate",
    decision: report.passed ? "comment-slop:clean" : `comment-slop:${report.mustKillCount}`,
    why: report.passed
      ? "Zero newly added comments or lint suppressions"
      : `${report.mustKillCount} must-kill comment/suppression finding(s)`,
    evidence: `files=${report.scannedFiles} base=${baseRef}`,
    result: report.passed ? "pass" : "fail",
  });
  refreshTaskDecisionBrief(config, db, taskId);
  log(`Scanned comment slop for ${taskId}: ${report.mustKillCount} finding(s)`);
  return { task: db.getTask(taskId) || task, report };
}

export function runReflectAction(db: K9Database, log: LogFn = () => {}): ReflectReport {
  const allTasks = db.listTasks(true);
  const enriched = allTasks.map((t) => {
    const resultPath = getResultPath(t.id);
    let resultJson: string | null = null;
    if (existsSync(resultPath)) {
      try {
        resultJson = readFileSync(resultPath, "utf8");
      } catch {}
    }
    return {
      id: t.id,
      title: t.title,
      status: t.status,
      last_error: t.last_error,
      result_json: resultJson,
      retry_count: t.retry_count,
      comment_slop_json: t.comment_slop_json,
    };
  });
  const report = distillLessons({
    tasks: enriched,
    runsDir: RUNS_DIR,
    lessonsPath: LESSONS_PATH,
  });
  log(`Distilled ${report.summary.totalLessons} recurring lesson(s) across ${report.tasksAnalyzed} task(s)`);
  return report;
}

export function getReflectLessonsAction(db: K9Database): ReflectReport {
  if (existsSync(LESSONS_PATH)) {
    try {
      return JSON.parse(readFileSync(LESSONS_PATH, "utf8")) as ReflectReport;
    } catch {}
  }
  return runReflectAction(db);
}
