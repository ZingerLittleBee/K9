import { existsSync, readFileSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import type { K9Database } from "./db";
import { hasSensitiveBuildFiles, screenPRDiff, triageIssueMetadata } from "./dispatcher";
import {
  addIssueLabels,
  closeItem,
  getIssue,
  getItemState,
  getPR,
  getPRDiff,
  getPRFiles,
  listOpenIssues,
  listOpenPRs,
  postComment,
} from "./github";
import { notifyMacOS } from "./notify";
import { getResultPath, getRunDir, renderPromptFile } from "./prompts";
import { renderHtmlReport } from "./report";
import { captureRexSessionTail, killRexSession, launchRexAgent, listRexSessions } from "./rex";
import { discoverSimulators } from "./sim-pool";
import type { DraftRecord, K9Config, RunResult, TaskKind, TaskRecord } from "./types";
import { prepareIssueWorktree, preparePRWorktree, removeWorktree } from "./worktree";

export type LogFn = (message: string) => void;

export async function syncSimulatorPool(config: K9Config, db: K9Database): Promise<void> {
  const devices = await discoverSimulators(config);
  db.syncSimulators(devices);
}

export async function enqueuePR(
  config: K9Config,
  db: K9Database,
  prNumber: number,
  options: { preferredEngine?: string | null; force?: boolean; log?: LogFn } = {}
): Promise<TaskRecord> {
  const log = options.log || (() => {});
  const pr = await getPR(config.repo, prNumber);
  const taskId = `pr-${pr.number}`;
  const existing = db.getTask(taskId);

  if (existing && existing.status === "running" && existing.head_sha === pr.headRefOid) {
    return existing;
  }

  if (pr.isDraft && !options.force) {
    const task = db.upsertTask({
      id: taskId,
      kind: "pr",
      number: pr.number,
      title: pr.title,
      url: pr.url,
      author: pr.author?.login || "unknown",
      head_sha: pr.headRefOid,
      status: "skipped",
      summary: "Skipped: Draft PR (waiting until ready for review)",
    });
    log(`Skipped ${taskId} (Draft PR)`);
    return task;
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
      screenSummary = `[${outcome.provider}] ${screen.summary}`;
      log(`Screened ${taskId} -> ${screen.decision} via ${outcome.provider}`);

      if (screen.decision !== "proceed") {
        const mappedStatus =
          screen.decision === "skip"
            ? "skipped"
            : screen.decision === "needs_decision"
              ? "needs_decision"
              : screen.decision;

        const detailText =
          screen.decision === "needs_decision"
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
          screen.decision === "security_blocked"
            ? "security_blocked"
            : screen.decision === "close_recommended"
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
            screen.decision_reason ? `\n## Why Maintainer Decision Is Needed\n${screen.decision_reason}` : "",
            screen.security_findings.length > 0
              ? `\n## Security Findings\n${screen.security_findings.map((f) => `- ${f}`).join("\n")}`
              : "",
            files.length > 0 ? `\n## Changed Files (${files.length})\n${files.map((f) => `- ${f}`).join("\n")}` : "",
          ]
            .filter(Boolean)
            .join("\n"),
          draft_github_comment: screen.draft_comment || "",
        });

        db.updateTask(taskId, {
          report_path: reportPath,
          finished_at: new Date().toISOString(),
        });

        if (screen.decision === "close_recommended" && screen.draft_comment.trim()) {
          db.createDraft({
            task_id: taskId,
            target_type: "pr",
            target_number: pr.number,
            kind: "close",
            body: screen.draft_comment.trim(),
          });
        }

        if (config.notifications.macos_popup && screen.decision !== "skip") {
          notifyMacOS(`K9 · ${taskId} (${screen.decision})`, detailText, pr.title);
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
        if (config.notifications.macos_popup) {
          notifyMacOS(`K9 · ${taskId} Blocked`, "Build/script changes could not be pre-screened", pr.title);
        }
        return task;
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
  if (existing && existing.status === "running") {
    return existing;
  }

  let kind: TaskKind = "issue_bug";
  let action: "dispatch_repro" | "needs_info" | "needs_decision" | "skip" = "needs_decision";
  let summary = "Awaiting screening";
  let decisionReason = "";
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
      summary = `[${outcome.provider}] ${decision.summary}`;
      action = decision.action;
      decisionReason = decision.decision_reason || "";
      draftFollowup = decision.draft_followup || "";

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

  if (action === "skip") {
    const task = db.upsertTask({
      id: taskId,
      kind,
      number: issue.number,
      title: issue.title,
      url: issue.url,
      author: issue.author?.login || "unknown",
      status: "skipped",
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
    return task;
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
  if (task.status === "running") {
    return task;
  }
  db.updateTask(taskId, {
    status: "queued",
    engine: options.preferredEngine || task.engine || null,
    summary: "Approved by maintainer, queued for Rex execution",
  });
  log(`Approved ${taskId} for Rex execution`);
  await dispatchQueuedTasks(config, db, log);
  return db.getTask(taskId) || task;
}

export function skipTaskAction(db: K9Database, taskId: string): TaskRecord {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  return db.updateTask(taskId, {
    status: "archived",
    summary: "Skipped and archived by maintainer",
  })!;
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
  if (task.rex_session_id) {
    await killRexSession(task.rex_session_id);
  } else if (task.rex_session_label) {
    await killRexSession(task.rex_session_label);
  }
  db.releaseSimulator(taskId);
  const updated = db.updateTask(taskId, {
    status: "stalled",
    rex_session_id: null,
    simulator_udid: null,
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
  if (task.rex_session_id) {
    await killRexSession(task.rex_session_id);
  } else if (task.rex_session_label) {
    await killRexSession(task.rex_session_label);
  }
  db.releaseSimulator(taskId);
  const nextEngine = options.preferredEngine || config.executor.active_engine;
  db.updateTask(taskId, {
    status: "queued",
    engine: nextEngine,
    rex_session_id: null,
    simulator_udid: null,
    finished_at: null,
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

    const needsSim = task.kind === "pr" || task.kind === "issue_bug";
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

      if (task.kind === "pr") {
        const pr = await getPR(config.repo, task.number);
        body = pr.body || "(no description)";
        const wt = await preparePRWorktree(config, task.number);
        worktreePath = wt.worktreePath;
        branchName = wt.branchName;
      } else if (task.kind === "issue_bug") {
        const issue = await getIssue(config.repo, task.number);
        body = issue.body || "(no description)";
        const wt = await prepareIssueWorktree(config, task.number);
        worktreePath = wt.worktreePath;
        branchName = wt.branchName;
      } else {
        const issue = await getIssue(config.repo, task.number);
        body = issue.body || "(no description)";
      }

      const runDir = getRunDir(task.id);
      const resultPath = getResultPath(task.id);
      if (existsSync(resultPath)) {
        unlinkSync(resultPath);
      }

      const templateName =
        task.kind === "pr"
          ? "pr-qa.md"
          : task.kind === "issue_bug"
            ? "issue-repro.md"
            : "issue-feature.md";

      const chosenEngine = task.engine || config.executor.active_engine;
      const promptPath = renderPromptFile(task.id, templateName, {
        TASK_ID: task.id,
        REPO: config.repo,
        NUMBER: String(task.number),
        TITLE: task.title,
        AUTHOR: task.author,
        URL: task.url,
        BODY: body.slice(0, 8000),
        WORKTREE_PATH: worktreePath,
        SIMULATOR_UDID: simUdid || "NONE",
        RUN_DIR: runDir,
        RESULT_PATH: resultPath,
        SOURCE_PACKAGES_PATH: join(config.repo_path, ".ci", "source-packages"),
        ENGINE: chosenEngine,
      });

      const rex = await launchRexAgent({
        config,
        label: task.id,
        cwd: worktreePath,
        promptPath,
        resultPath,
        preferredEngine: task.engine,
      });

      db.updateTask(task.id, {
        status: "running",
        engine: rex.engine,
        worktree_path: worktreePath,
        branch_name: branchName,
        rex_session_id: rex.sessionId,
        rex_session_label: rex.label,
        simulator_udid: simUdid || null,
        started_at: new Date().toISOString(),
        summary: `Running in Rex (${rex.engine})`,
      });

      log(`Launched ${task.id} in Rex session ${rex.sessionId} using ${rex.engine}`);
    } catch (err) {
      if (needsSim) {
        db.releaseSimulator(task.id);
      }
      const message = err instanceof Error ? err.message : String(err);
      db.updateTask(task.id, {
        status: "failed",
        summary: `Launch failed: ${message.slice(0, 180)}`,
      });
      log(`Failed to launch ${task.id}: ${message}`);
    }
  }
}

export async function reapCompletedAndStalledRuns(
  config: K9Config,
  db: K9Database,
  log: LogFn = () => {}
): Promise<void> {
  const running = db.listTasks(false).filter((t) => t.status === "running");
  if (running.length === 0) {
    return;
  }

  const activeSessions = await listRexSessions();
  const activeIds = new Set<string>();
  for (const s of activeSessions) {
    if (s.session_id) activeIds.add(s.session_id);
    if (s.label) activeIds.add(s.label);
  }

  const nowMs = Date.now();
  const stallLimitMs = config.stall_timeout_minutes * 60 * 1000;

  for (const task of running) {
    const resultPath = getResultPath(task.id);
    if (existsSync(resultPath)) {
      try {
        const result = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
        const reportPath = renderHtmlReport(task, result);
        db.releaseSimulator(task.id);
        db.updateTask(task.id, {
          status: result.status,
          engine: result.engine || task.engine,
          summary: result.summary,
          report_path: reportPath,
          fixes_json: result.fixes_applied_by_agent
            ? JSON.stringify(result.fixes_applied_by_agent)
            : null,
          needs_device: result.needs_physical_device ? 1 : 0,
          finished_at: new Date().toISOString(),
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

        if (config.notifications.macos_popup) {
          notifyMacOS(`K9 · ${task.id} (${result.status})`, result.summary, task.title);
        }
        log(`Completed ${task.id} -> ${result.status}`);
        continue;
      } catch (err) {
        log(`Failed to parse result.json for ${task.id}: ${err instanceof Error ? err.message : String(err)}`);
      }
    }

    const sessionAlive =
      (task.rex_session_id && activeIds.has(task.rex_session_id)) ||
      (task.rex_session_label && activeIds.has(task.rex_session_label));

    if (!sessionAlive && activeSessions.length > 0) {
      db.releaseSimulator(task.id);
      db.updateTask(task.id, {
        status: "stalled",
        summary: "Rex session exited before writing result.json",
      });
      if (config.notifications.macos_popup) {
        notifyMacOS(`K9 · ${task.id} Stalled`, "Rex session ended without result.json", task.title);
      }
      log(`Marked ${task.id} stalled (Rex session missing)`);
      continue;
    }

    if (task.started_at) {
      const elapsed = nowMs - new Date(task.started_at).getTime();
      if (elapsed > stallLimitMs) {
        const tail = task.rex_session_id ? await captureRexSessionTail(task.rex_session_id) : "";
        db.updateTask(task.id, {
          status: "stalled",
          summary: `Timed out after ${config.stall_timeout_minutes}m${tail ? " (see Rex session)" : ""}`,
        });
        if (config.notifications.macos_popup) {
          notifyMacOS(
            `K9 · ${task.id} Timed Out`,
            `No result after ${config.stall_timeout_minutes}m; inspect in Rex`,
            task.title
          );
        }
        log(`Marked ${task.id} stalled after timeout`);
      }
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

  for (const task of tasks) {
    const type = task.kind === "pr" ? "pr" : "issue";
    let state: string;
    try {
      state = await getItemState(config.repo, type, task.number);
    } catch {
      continue;
    }

    if (state !== "MERGED" && state !== "CLOSED") {
      continue;
    }

    if (task.rex_session_id) {
      await killRexSession(task.rex_session_id);
    } else if (task.rex_session_label) {
      await killRexSession(task.rex_session_label);
    }

    db.releaseSimulator(task.id);

    if (task.worktree_path && task.worktree_path !== config.repo_path) {
      await removeWorktree(config.repo_path, task.worktree_path, task.branch_name);
    }

    db.updateTask(task.id, {
      status: "archived",
      rex_session_id: null,
      simulator_udid: null,
      summary: `Cleaned up (${state})`,
    });

    cleaned.push(`${task.id} (${state})`);
    log(`GC archived ${task.id} (${state})`);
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
    for (const pr of prs) {
      const taskId = `pr-${pr.number}`;
      const existing = db.getTask(taskId);
      if (!existing || (existing.head_sha && existing.head_sha !== pr.headRefOid)) {
        await enqueuePR(config, db, pr.number, { log });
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
  await runGC(config, db, log);
  await pollGitHubNewItems(config, db, log);
  await dispatchQueuedTasks(config, db, log);
  db.setMeta("last_tick_at", new Date().toISOString());
}

export async function approveDraftAction(
  config: K9Config,
  db: K9Database,
  draftId: number
): Promise<DraftRecord> {
  const draft = db.getDraft(draftId);
  if (!draft) {
    throw new Error(`Draft #${draftId} not found`);
  }
  if (draft.status !== "pending") {
    return draft;
  }
  if (draft.kind === "close") {
    await closeItem(config.repo, draft.target_type, draft.target_number, draft.body);
  } else {
    await postComment(config.repo, draft.target_type, draft.target_number, draft.body);
  }
  return db.resolveDraft(draftId, "approved")!;
}

export function dismissDraftAction(db: K9Database, draftId: number): DraftRecord {
  const draft = db.getDraft(draftId);
  if (!draft) {
    throw new Error(`Draft #${draftId} not found`);
  }
  return db.resolveDraft(draftId, "dismissed")!;
}
