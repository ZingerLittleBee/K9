import { copyFileSync, existsSync, readdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import {
  resolveDeviceDerivedPath,
  resolveSimBuildFlags,
  resolveSimDerivedPath,
} from "./config";
import type { K9Database } from "./db";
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
  summarizePRChecks,
  type GitHubPR,
  type MergeMethod,
} from "./github";
import { notifyMacOS } from "./notify";
import {
  getFixCIRequestPath,
  getFollowupRequestPath,
  getImplementRequestPath,
  getProgressPath,
  getResultPath,
  getRexFinalLogPath,
  getRunDir,
  renderPromptFile,
} from "./prompts";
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
  DecisionCard,
  DecisionRiskLevel,
  DecisionVerdict,
  DraftRecord,
  K9Config,
  MergeableStatus,
  RunResult,
  TaskKind,
  TaskRecord,
  TaskStatus,
} from "./types";
import {
  checkWorktreeMergeability,
  fetchOriginMain,
  isPathInsideWorktreeRoot,
  prepareIssueWorktree,
  preparePRWorktree,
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

async function syncPRMergeState(
  config: K9Config,
  db: K9Database,
  taskId: string,
  pr: Pick<GitHubPR, "number" | "mergeable" | "mergeStateStatus">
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
      const check = await checkWorktreeMergeability(existing.worktree_path);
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
    const fixCIReqPath = getFixCIRequestPath(task.id);
    const isFixCIMode = !isFollowupMode && task.kind === "pr" && existsSync(fixCIReqPath);
    const implementReqPath = getImplementRequestPath(task.id);
    const isImplementMode = !isFollowupMode && !isFixCIMode && task.kind !== "pr" && existsSync(implementReqPath);
    const needsSim = task.kind === "pr" || task.kind === "issue_bug" || isImplementMode || isFollowupMode;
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
      let branchName: string | null = null;
      let body = "";
      let priorFindings = "(none)";
      let maintainerGuidance = "(none)";
      let attachedScreenshots = "(none)";
      let followupMessage = "";
      let failedCISummary = "(none)";
      let mergeConflictSummary = "No merge conflicts with origin/main.";
      let openInRexAfterLaunch = false;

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
          const wt = await prepareIssueWorktree(config, task.number);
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
          const wt = await prepareIssueWorktree(config, task.number, { resetIfClean: true });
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
          const wt = await prepareIssueWorktree(config, task.number);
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
        : isFixCIMode
          ? "pr-fix-ci.md"
          : task.kind === "pr"
            ? "pr-qa.md"
            : isImplementMode
              ? "issue-fix.md"
              : task.kind === "issue_bug"
                ? "issue-repro.md"
                : "issue-feature.md";

      const chosenEngine = task.engine || config.executor.active_engine;
      const simDerivedPath =
        config.build_cache.enabled && simUdid
          ? resolveSimDerivedPath(config, simUdid)
          : "build/DerivedData-simulator";
      const simBuildFlags = resolveSimBuildFlags(config);
      const deviceDerivedPath = config.build_cache.enabled
        ? resolveDeviceDerivedPath(config)
        : "build/DerivedData-device";
      const tabLabel = formatRexTabLabel(task.kind, task.number);
      const promptPath = renderPromptFile(task.id, templateName, {
        TASK_ID: task.id,
        TARGET_LABEL: tabLabel,
        REPO: config.repo,
        NUMBER: String(task.number),
        TITLE: task.title,
        AUTHOR: task.author,
        URL: task.url,
        BODY: body.slice(0, 8000),
        WORKTREE_PATH: worktreePath,
        BRANCH_NAME:
          branchName || (task.kind === "pr" ? `k9/pr-${task.number}` : `k9/issue-${task.number}`),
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
      });

      const rex = await launchRexAgent({
        config,
        label: tabLabel,
        cwd: worktreePath,
        promptPath,
        resultPath,
        preferredEngine: task.engine,
        existingWindowId: task.rex_window_id,
      });

      const nowIso = new Date().toISOString();
      db.updateTask(task.id, {
        status: "running",
        engine: rex.engine,
        worktree_path: worktreePath,
        branch_name: branchName,
        rex_session_id: rex.sessionId,
        rex_window_id: rex.windowId,
        rex_session_label: rex.label,
        simulator_udid: simUdid || null,
        started_at: nowIso,
        last_activity_at: nowIso,
        progress_percent: 5,
        progress_step: isFollowupMode
          ? `Follow-up in Rex (${rex.engine})`
          : `Launched in Rex (${rex.engine})`,
        live_activity: "Initializing agent session...",
        screenshot_count: countRunScreenshots(task.id),
        summary: isFollowupMode
          ? `Follow-up running in Rex (${rex.engine})`
          : `Running in Rex (${rex.engine})`,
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
      db.updateTask(task.id, {
        status: "failed",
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
    progress_step: `Auto-retrying (${nextRetry}/${maxRetries}) with ${nextEngine}`,
    summary: `Auto-retrying (${nextRetry}/${maxRetries}) with ${nextEngine}: ${reason.slice(0, 120)}`,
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

        const cleanTabLabel = formatRexTabLabel(task.kind, task.number, false);
        if (task.rex_session_id && task.rex_window_id && task.rex_session_label !== cleanTabLabel) {
          await renameRexTaskTab(task.rex_session_id, task.rex_window_id, cleanTabLabel);
        }
        db.releaseSimulator(task.id);
        notifiedInputForTask.delete(task.id);
        lastTailHash.delete(task.id);
        transientErrorSeenAt.delete(task.id);
        db.updateTask(task.id, {
          status: result.status,
          engine: result.engine || task.engine,
          summary: result.decision_card?.problem_solved || result.summary,
          report_path: reportPath,
          fixes_json: result.fixes_applied_by_agent
            ? JSON.stringify(result.fixes_applied_by_agent)
            : null,
          needs_device: result.needs_physical_device ? 1 : 0,
          rex_session_label: task.rex_session_id ? cleanTabLabel : null,
          simulator_udid: null,
          progress_percent: 100,
          progress_step: `Finished (${result.status})`,
          live_activity: null,
          screenshot_count: shotCount,
          last_activity_at: nowIso,
          finished_at: nowIso,
          retry_count: 0,
          last_retry_at: null,
          last_error: null,
        });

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
        transientErrorSeenAt.delete(task.id);
        db.updateTask(task.id, {
          status: "stalled",
          simulator_udid: null,
          live_activity: null,
          ci_fix_loop_active: 0,
          ci_fix_watched_sha: null,
          ci_fix_pushed_at: null,
          last_error: reason,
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
  const tasks = db.listTasks(false);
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

export async function pollGitHubNewItems(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<void> {
  if (!config.auto_poll_github) {
    return;
  }

  try {
    const prs = await listOpenPRs(config.repo, 15);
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
      }
    }
  } catch (err) {
    log(`PR poll error: ${err instanceof Error ? err.message : String(err)}`);
  }

  try {
    const issues = await listOpenIssues(config.repo, 15);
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

  log(`Refreshed decision summary for ${taskId} via ${outcome.provider}`);
  return updatedTask;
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
  const branchName = task.branch_name || `k9/issue-${task.number}`;

  await fetchOriginMain(config.repo_path);
  const aheadRes = await runCommand(
    ["git", "-C", task.worktree_path, "rev-list", "--count", "origin/main..HEAD"],
    { timeoutMs: 15000 }
  );
  if (aheadRes.exitCode !== 0) {
    throw new Error(`Could not inspect commits in ${task.worktree_path}: ${aheadRes.stderr.trim()}`);
  }
  const aheadCount = Number(aheadRes.stdout.trim() || "0");
  if (aheadCount <= 0) {
    throw new Error(`Branch ${branchName} has no commits ahead of origin/main to open a PR`);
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
    base: "main",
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
    rex_session_id: rexSessionId,
    rex_window_id: rexWindowId,
    rex_session_label: rexSessionLabel,
    needs_device: needsDevice,
    fixes_json: fixesJson,
    screenshot_count: screenshotCount,
    progress_percent: 100,
    progress_step: `Finished (${handoffStatus})`,
    live_activity: null,
    report_path: prReportPath,
    last_activity_at: nowIso,
    finished_at: nowIso,
  });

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

  const requestPayload = {
    message: trimmedMessage,
    screenshots: resolvedScreenshots,
    prior_findings: priorParts.join("\n\n").trim() || "(none)",
    open_in_rex: Boolean(options.openInRex),
    requested_at: new Date().toISOString(),
  };
  writeFileSync(followupReqPath, `${JSON.stringify(requestPayload, null, 2)}\n`, "utf8");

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

  await fetchOriginMain(config.repo_path);
  let localClean: boolean | null =
    task.local_merge_clean === 1 ? true : task.local_merge_clean === 0 ? false : null;
  let localConflictFiles: string[] = [];
  if (task.worktree_path && existsSync(task.worktree_path)) {
    try {
      const check = await checkWorktreeMergeability(task.worktree_path);
      localClean = check.clean;
      localConflictFiles = check.conflictFiles;
    } catch {}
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
  db.setTaskAutoMerge(taskId, null, null);
  const updated = await cleanupAndArchiveTask(
    config,
    db,
    task,
    formatAutoArchiveSummary(config, "merged_k9", method),
    log
  );
  await archiveLinkedIssuesForMergedPR(config, db, task.number, log);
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
      const method = task.auto_merge_method;
      try {
        log(`CI passed for ${task.id}; auto-merging PR #${task.number} via ${method}...`);
        await mergePR(config.repo, task.number, method);
        db.setTaskAutoMerge(task.id, null, null);
        await cleanupAndArchiveTask(
          config,
          db,
          task,
          formatAutoArchiveSummary(config, "auto_merged_k9", method),
          log
        );
        await archiveLinkedIssuesForMergedPR(config, db, task.number, log);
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
