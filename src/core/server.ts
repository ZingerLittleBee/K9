import {
  appendFileSync,
  existsSync,
  mkdirSync,
  readFileSync,
  realpathSync,
  statSync,
  unlinkSync,
  watch,
  writeFileSync,
  type FSWatcher,
} from "node:fs";
import net from "node:net";
import { basename, dirname } from "node:path";
import { agentProviderLabel } from "./agent-model";
import { buildCloudTestSnapshot, cloudTestSlotsDir } from "./cloud-test";
import { commentFeed, markCommentsRead, taskCommentsResponse } from "./comment-activity";
import { commentLanguage, composeGitHubComment, summarizeComments, translateComments } from "./comment-ai";
import { defaultConfig, ensureK9Home, loadConfig } from "./config";
import { getTaskConversation, getTaskRexConversations, inspectTaskRexConversations, type ResolvedTaskRexConversation } from "./conversation";
import { openState, StateStartError, type OpenState } from "./state";
import { DEMO_MODE, demoUnavailableMessage, readDemoState } from "./demo";
import { apiChannelReady, testProviderChannel } from "./dispatcher";
import { runEnvironmentCheck } from "./doctor";
import {
  approveDraftAction,
  approveEvaluationAction,
  approvePRWorkflowsAction,
  approveTaskForExecution,
  archiveTaskAction,
  auditDiskAction,
  babysitPRAction,
  backfillAcceptedPRHeads,
  cancelAutoMergeAction,
  cancelFixCILoopAction,
  checkActiveCIFixLoops,
  checkArmedAutoMerges,
  cleanDiskAction,
  closeTaskAction,
  commentPending,
  createFeatureEvalAction,
  createIssueAction,
  createPRFromIssueAction,
  dismissDraftAction,
  dispatchAdhocTaskAction,
  dispatchQueuedTasks,
  enqueueIssue,
  enqueueLocalBranchAction,
  enqueuePR,
  fixPRCIAction,
  followupTaskAction,
  getDecisionLogAction,
  holdTaskAction,
  implementIssueAction,
  installOnDeviceAction,
  killTaskSession,
  latestTaskAgentSession,
  markUncheckedInterrogateReports,
  mergeLocalTaskAction,
  mergePRAction,
  onLaunchRetryDue,
  parseMergeCIWait,
  postGitHubCommentAction,
  reapCompletedAndStalledRunsDetailed,
  reconcileTaskScreenshotCounts,
  refreshDecisionBriefs,
  refreshDecisionSummaryAction,
  refreshIssueBriefs,
  refreshTaskFromGitHub,
  regenerateDraftAction,
  rejectEvaluationAction,
  replyReviewThreadAction,
  reportTaskProgress,
  rerunTaskAction,
  restackStackAction,
  runGC,
  runIndependentVerifyAction,
  runInterrogateAction,
  runTick,
  scanCommentSlopAction,
  setTaskAutonomyAction,
  shipStackAction,
  skipTaskAction,
  stopInterrogationReruns,
  syncDecisionBriefsToCommentGate,
  syncSimulatorPool,
  testEvaluationAction,
  triageReviewThreadsAction,
  unacceptedPRRunRefusal,
  unarchiveTaskAction,
  unholdTaskAction,
} from "./engine";
import { getCanonicalRepoSlug } from "./github";
import { startHubPublisher } from "./hub-publisher";
import { simulatorBooted, watchSimulators } from "./idle-simulators";
import { closeIdleFinishedTabs } from "./idle-tabs";
import { isServerAlive, NdjsonLineBuffer, sendIpcRequest, startingServerPid } from "./ipc";
import { memoryReport } from "./memory-report";
import { runDueMemoryBatch, undoMemoryBatch } from "./memory-schedule";
import { AUTH_PATH, CONFIG_PATH, EXECUTABLE_PATH, IS_STANDALONE, LOG_PATH, PID_PATH, RUNS_DIR, SOCK_PATH } from "./paths";
import {
  dismissProjectDraft,
  dropProjectDraft,
  getProjectDraft,
  projectDraftsSnapshot,
  startProjectDraft,
  stopAllProjectDrafts,
  stopProjectDraft,
  type ProjectDraftHost,
} from "./project-draft";
import {
  ensureProjectInstructions,
  findProject,
  findRepo,
  hasAnyGitHubSyncRepo,
  idFormProblems,
  legacyRepo,
  listRepos,
  readProjectDocument,
  repoNameOf,
  repoOwnerOf,
  repoUrlMarker,
  resolveRepoSelector,
  rexLabelSuffix,
  sameRepoSlug,
  summarizeProjects,
  tryScopeConfigForTask,
  writeProjectInstructions,
} from "./projects";
import { projectPausedSince } from "./project-pause";
import { previewSnapshots, readPreviewLogTail, reconcilePreviews, startPreview, stopPreview } from "./preview";
import { getRexFinalLogPath, snapshotPromptTemplates } from "./prompts";
import {
  activateSubscriptionChannel,
  addReposBatch,
  applySettingsMutation,
  buildSettingsPayload,
  ensureSubscriptionChannel,
  refreshGitHubLogin,
  rememberSetupEnvironment,
  warmSettingsCaches,
  type SettingsEffects,
  type SettingsMutation,
  type SettingsServerInfo,
} from "./settings";
import {
  cancelSubscriptionLogin,
  getSubscriptionLogin,
  respondSubscriptionLogin,
  startSubscriptionLogin,
  stopAllSubscriptionLogins,
  subscriptionLoginsSnapshot,
  type SubscriptionLoginHost,
} from "./subscriptions";
import { taskState } from "./task-state";
import { getFollowupTranscript } from "./transcript";
import { bindUsageLedger, buildApiUsageReport, taskApiUsage } from "./usage";
import { K9_VERSION } from "./version";
import {
  checkWorkbenchWatches,
  closeWorkbenchQuestion,
  compactWorkbenchSession,
  expireWorkbenchActions,
  getWorkbenchSession,
  hasWorkbenchWatches,
  renameWorkbenchSession,
  resolveWorkbenchAction,
  sendWorkbenchMessage,
  setWorkbenchSessionArchived,
  startWorkbenchMonitor,
  stopWorkbenchSession,
  watchTaskForSession,
  workbenchSnapshot,
  type WorkbenchHost,
} from "./workbench";
import { parseAnswer, parseViewing } from "./workbench-thread";
import {
  buildAgentResumeCommand,
  buildStrictAgentResumeCommand,
  captureRexTaskTail,
  clearLiveRexBinding,
  closeRexTaskTab,
  focusRexTaskTab,
  formatRexTabLabel,
  formatRunRexTabLabel,
  getLiveRexBinding,
  inspectLiveRexTaskTab,
  listRexSessionsWithWindows,
  recordLiveRexBinding,
  waitForAgentSessionRelease,
  type RexFocusResult,
} from "./rex";
import type {
  AgentCli,
  AutonomyLevel,
  IpcEvent,
  IpcRequest,
  K9Config,
  ProjectConfig,
  RepoConfig,
  RexSessionInfo,
  ServerSnapshot,
  SnapshotTask,
  TaskRecord,
  WorkbenchStreamEvent,
} from "./types";
import { IPC_ACTIONS } from "./types";
import { startWebConsoleServer } from "../web/server";
import type { WebConsoleHandle, WebStreamEvent } from "../web/types";

const TASK_REFRESH_MIN_INTERVAL_MS = 15_000;
const ACTIVITY_BROADCAST_MIN_INTERVAL_MS = 25_000;

const DEMO_ACTIONS = new Set<IpcRequest["action"]>([
  "ping",
  "status",
  "subscribe",
  "get_task_conversation",
  "get_task_rex_conversations",
  "get_followup_transcript",
  "get_decision_log",
  "get_api_usage",
  "get_task_api_usage",
  "memory_list",
  "get_task_comments",
  "get_comment_feed",
  "set_comments_read",
  "workbench_get_session",
  "get_project_document",
  "get_project_document_draft",
  "settings_get",
  "capture_rex",
  "tick",
  "pause",
  "resume",
  "shutdown",
  "workbench_archive",
  "workbench_unarchive",
  "workbench_rename",
  "set_task_autonomy",
  "cycle_provider",
  "cycle_engine",
  "set_provider",
  "set_engine",
  "settings_set",
  "dismiss_draft",
  "set_project_document",
  "stop_project_document_draft",
  "dismiss_project_document_draft",
]);

async function openStateWhenReady(log: (message: string) => void): Promise<OpenState> {
  let told: string | null = null;
  for (let wait = 2_000; ; wait = Math.min(wait * 2, 30_000)) {
    try {
      return await openState(log);
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      if (!(err instanceof StateStartError) || !err.retry) {
        log(`K9 server cannot start: ${message}`);
        console.error(`[${new Date().toISOString()}] K9 server cannot start: ${message}`);
        try {
          unlinkSync(PID_PATH);
        } catch {}
        process.exit(1);
      }
      if (message !== told) {
        told = message;
        log(`${message} K9 starts as soon as it does.`);
      }
      await Bun.sleep(wait);
    }
  }
}

export async function runServerDaemon(): Promise<void> {
  ensureK9Home();
  if ((await isServerAlive()) || startingServerPid() !== null) {
    return;
  }
  const promptsProblem = snapshotPromptTemplates();
  if (promptsProblem && IS_STANDALONE) {
    console.error(`[${new Date().toISOString()}] K9 server cannot start: ${promptsProblem}. Reinstall K9.app to restore them.`);
    process.exit(1);
  }
  if (existsSync(SOCK_PATH)) {
    try {
      unlinkSync(SOCK_PATH);
    } catch {}
  }

  writeFileSync(PID_PATH, String(process.pid), "utf8");
  let stateLog = (message: string) => {
    try {
      appendFileSync(LOG_PATH, `[${new Date().toISOString()}] ${message}\n`, "utf8");
    } catch {}
  };
  const state = await openStateWhenReady((message) => stateLog(message));
  const db = state.db;
  const startedAt = readDemoState()?.server_started_at ?? new Date().toISOString();
  let lastConfigReadError: string | null = null;
  let lastValidConfig: K9Config;
  try {
    lastValidConfig = loadConfig();
  } catch (err) {
    lastConfigReadError = err instanceof Error ? err.message : String(err);
    lastValidConfig = defaultConfig();
  }
  let configEverRead = lastConfigReadError === null;
  let backfillPending = !DEMO_MODE;
  let startupPending = !DEMO_MODE;
  let onConfigRecovered: ((cfg: K9Config) => void) | null = null;
  let pollIntervalEffectiveSeconds = lastValidConfig.poll_interval_seconds;
  const subscribers = new Set<net.Socket>();
  const webListeners = new Set<(event: WebStreamEvent) => void>();
  let webConsole: WebConsoleHandle | null = null;
  let paused = false;
  let pauseCount = 0;
  let ticking = false;
  let tickRequested = false;
  let manualTickRequested = false;
  let monitoring = false;
  let checkingAutoMerge = false;
  let briefingIssues = false;
  let curatingMemory: AbortController | null = null;
  let stopWorkbenchMonitor: (() => void) | null = null;
  let lastError: string | null = null;
  let lastActivityBroadcastAt = 0;
  let shuttingDown = false;
  let intervalTimer: ReturnType<typeof setInterval> | null = null;
  let monitorTimer: ReturnType<typeof setInterval> | null = null;
  let autoMergeTimer: ReturnType<typeof setInterval> | null = null;
  let configWatcher: FSWatcher | null = null;
  let configWatchDebounce: ReturnType<typeof setTimeout> | null = null;
  let authWatchDebounce: ReturnType<typeof setTimeout> | null = null;
  let cloudSlotsWatcher: FSWatcher | null = null;
  let cloudSlotsWatchDebounce: ReturnType<typeof setTimeout> | null = null;
  let lastCloudTestsSignature = "";
  let cachedRexSessions: RexSessionInfo[] = [];
  const focusRexLocks = new Map<string, Promise<unknown>>();
  const serializeFocusRex = <T>(key: string, fn: () => Promise<T>): Promise<T> => {
    const previous = focusRexLocks.get(key) ?? Promise.resolve();
    const next = previous.catch(() => {}).then(fn);
    const tail = next.then(
      () => {
        if (focusRexLocks.get(key) === tail) {
          focusRexLocks.delete(key);
        }
      },
      () => {
        if (focusRexLocks.get(key) === tail) {
          focusRexLocks.delete(key);
        }
      }
    );
    focusRexLocks.set(key, tail);
    return next;
  };
  const recentLogs: string[] = [];

  if (existsSync(LOG_PATH)) {
    try {
      const lines = readFileSync(LOG_PATH, "utf8")
        .split("\n")
        .map((l) => l.trim())
        .filter(Boolean)
        .slice(-40)
        .map((l) =>
          DEMO_MODE ? l.replace(/^\[(\d{4}-\d{2}-\d{2}T[^\]]+)\]/, (_, iso: string) => `[${iso.slice(11, 19)}]`) : l
        );
      recentLogs.push(...lines);
    } catch {}
  }

  const log = (message: string) => {
    const stamped = `[${new Date().toISOString().slice(11, 19)}] ${message}`;
    recentLogs.push(stamped);
    if (recentLogs.length > 60) {
      recentLogs.splice(0, recentLogs.length - 60);
    }
    const line = `[${new Date().toISOString()}] ${message}\n`;
    try {
      appendFileSync(LOG_PATH, line, "utf8");
    } catch {}
    const ev: IpcEvent = { type: "log", message: stamped };
    const encoded = `${JSON.stringify(ev)}\n`;
    for (const sock of subscribers) {
      try {
        sock.write(encoded);
      } catch {}
    }
    for (const listener of webListeners) {
      try {
        listener({ type: "log", message: stamped });
      } catch {}
    }
  };
  stateLog = log;
  bindUsageLedger(db, log);

  const readConfigRaw = (): string | null => {
    try {
      return readFileSync(CONFIG_PATH, "utf8");
    } catch {
      return null;
    }
  };
  let lastConfigRaw = readConfigRaw();
  let lastConfigProblems = "";
  const readConfig = (): K9Config | null => {
    try {
      lastValidConfig = loadConfig();
      if (!lastValidConfig.memory.enabled) {
        curatingMemory?.abort();
      }
      configEverRead = true;
      if (lastConfigReadError !== null) {
        lastConfigReadError = null;
        if (lastError?.startsWith("config.toml could not be read")) {
          lastError = null;
        }
        log("config.toml can be read again");
      }
      if ((backfillPending || startupPending) && onConfigRecovered) {
        onConfigRecovered(lastValidConfig);
      }
      return lastValidConfig;
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      if (message !== lastConfigReadError) {
        lastConfigReadError = message;
        log(`config.toml could not be read: ${message}`);
      }
      return null;
    }
  };

  if (lastConfigReadError !== null) {
    log(`config.toml could not be read: ${lastConfigReadError}`);
  }
  if (promptsProblem) {
    log(
      `Prompt template snapshot unavailable: ${promptsProblem}. Prompts are read from disk without a startup fallback until the server restarts.`
    );
  }

  const setPaused = (next: boolean) => {
    if (paused === next) return;
    paused = next;
    if (next) {
      pauseCount += 1;
    }
    log(next ? "Polling paused" : "Polling resumed");
  };

  const noteConfigProblems = (problems: string[]) => {
    const joined = problems.join("\n");
    if (joined === lastConfigProblems) return;
    lastConfigProblems = joined;
    for (const problem of problems) {
      log(`Config problem: ${problem}`);
    }
  };

  const requireProject = (cfg: K9Config, raw: unknown): ProjectConfig => {
    const id = typeof raw === "string" ? raw.trim() : "";
    if (!id) {
      throw new Error("project_id is required");
    }
    const project = findProject(cfg, id);
    if (!project) {
      throw new Error(`Unknown project: ${id}`);
    }
    return project;
  };

  const requireItemNumber = (raw: unknown, what: string): number => {
    const value = Number(raw);
    if (!Number.isInteger(value) || value <= 0) {
      throw new Error(`number must be a positive ${what} number`);
    }
    return value;
  };

  const adoptRenamedLegacyRows = async (legacy: RepoConfig) => {
    try {
      const current = await getCanonicalRepoSlug(legacy.repo);
      if (sameRepoSlug(current, legacy.repo)) {
        return;
      }
      const adopted = db.adoptRenamedRepoRows(
        legacy.key,
        current,
        `${repoOwnerOf(legacy.repo)}/${repoNameOf(legacy.repo)}`
      );
      if (adopted > 0) {
        log(
          `Assigned ${adopted} existing task(s) of ${current} to repository ${legacy.key}: GitHub reports ${current} as the current name of ${legacy.repo}`
        );
      }
    } catch (err) {
      log(`Could not check the current GitHub name of ${legacy.repo}: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  const archiveOpenTasks = async (cfg: K9Config, repoKeys: string[], reason: string) => {
    for (const key of repoKeys) {
      for (const task of db.listTasksForRepo(key)) {
        await archiveTaskAction(cfg, db, task.id, reason, log);
      }
    }
  };

  const backfillLegacyRepo = (bootConfig: K9Config) => {
    try {
      const legacy = legacyRepo(bootConfig);
      if (legacy) {
        const { assigned, left } = db.backfillRepoKeys(legacy.key, repoUrlMarker(legacy));
        if (assigned > 0) {
          log(`Assigned ${assigned} existing task(s) to repository ${legacy.key}`);
        }
        if (left > 0) {
          log(`${left} task(s) from before projects do not belong to ${legacy.repo} and stay unassigned`);
          void adoptRenamedLegacyRows(legacy);
        }
      }
    } catch (err) {
      log(`Repository backfill error: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  const backfillAcceptedHeads = (cfg: K9Config) => {
    try {
      const accepted = backfillAcceptedPRHeads(cfg, db);
      if (accepted > 0) {
        log(`Accepted the recorded head of ${accepted} existing PR task(s) by your self_authors`);
      }
    } catch (err) {
      log(`Accepted head backfill error: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  const runPendingBackfill = (cfg: K9Config) => {
    if (!backfillPending) return;
    backfillPending = false;
    backfillLegacyRepo(cfg);
    backfillAcceptedHeads(cfg);
  };

  if (!DEMO_MODE) {
    const bootConfig = readConfig();
    if (bootConfig) {
      runPendingBackfill(bootConfig);
    }
  }

  try {
    const updatedCounts = DEMO_MODE ? 0 : reconcileTaskScreenshotCounts(db);
    if (updatedCounts > 0) {
      log(`Reconciled curated screenshot_count for ${updatedCounts} task(s)`);
    }
  } catch (err) {
    log(`Screenshot count reconciliation error: ${err instanceof Error ? err.message : String(err)}`);
  }

  try {
    const closedActions = DEMO_MODE ? 0 : expireWorkbenchActions(db);
    if (closedActions > 0) {
      log(`Closed ${closedActions} K9 Agent confirmation card(s) left open by the previous server`);
    }
  } catch (err) {
    log(`K9 Agent confirmation card cleanup error: ${err instanceof Error ? err.message : String(err)}`);
  }

  const checkInterrogateReports = async () => {
    try {
      const marked = await markUncheckedInterrogateReports(db);
      if (marked > 0) {
        log(`Checked which commit the adversarial review of ${marked} task(s) covers`);
        broadcastSnapshot();
      }
    } catch (err) {
      log(`Adversarial review check error: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  const refreshRexSessions = async () => {
    if (DEMO_MODE) {
      cachedRexSessions = readDemoState()?.rex_sessions ?? [];
      return;
    }
    try {
      cachedRexSessions = await listRexSessionsWithWindows();
    } catch {}
  };

  const toSnapshotTask = (cfg: K9Config, task: TaskRecord): SnapshotTask => ({
    ...task,
    ...taskState(task),
    comment_activity_json: null,
    screen_json: null,
    comment_slop_json: cfg.autonomy.comment_gate ? task.comment_slop_json : null,
    run_needs_approval: unacceptedPRRunRefusal(cfg, task) !== null,
  });

  const buildSnapshot = (): ServerSnapshot => {
    const cfg = readConfig() ?? lastValidConfig;
    const fileProblems = [
      ...cfg.config_problems,
      ...idFormProblems(cfg, db.idFormsByRepo(), db.unassignedOpenTaskUrls()).map((problem) => problem.message),
    ];
    noteConfigProblems(fileProblems);
    const configProblems = lastConfigReadError
      ? [
          configEverRead
            ? `config.toml could not be read (${lastConfigReadError}). K9 shows the last settings it could read and does no work until the file is fixed.`
            : `config.toml could not be read (${lastConfigReadError}). K9 shows its default settings and does no work until the file is fixed.`,
          ...fileProblems,
        ]
      : fileProblems;
    syncDecisionBriefsToCommentGate(cfg, db);
    const allTasks = db.listTasks(true);
    const archivedCount = allTasks.filter((t) => t.status === "archived").length;
    const cloudTestSnapshot = buildCloudTestSnapshot(cfg, allTasks);
    lastCloudTestsSignature = JSON.stringify(cloudTestSnapshot);
    return {
      pid: process.pid,
      started_at: startedAt,
      last_tick_at: db.getMeta("last_tick_at"),
      paused,
      poll_interval_seconds: cfg.poll_interval_seconds,
      poll_interval_effective_seconds: pollIntervalEffectiveSeconds,
      max_concurrency: cfg.max_concurrency,
      active_provider: cfg.dispatcher.active_provider,
      fallback_providers: cfg.dispatcher.fallback_providers,
      provider_effort: cfg.dispatcher.effort,
      available_providers: Object.keys(cfg.dispatcher.providers),
      active_engine: cfg.executor.active_engine,
      fallback_engines: cfg.executor.fallback_engines,
      engine_effort: cfg.executor.effort,
      available_engines: Object.keys(cfg.executor.engines),
      repo: (legacyRepo(cfg) ?? listRepos(cfg)[0])?.repo ?? "",
      projects: summarizeProjects(cfg, (projectId) => projectPausedSince(db, projectId)),
      project_drafts: projectDraftsSnapshot(cfg),
      project_draft_provider: agentProviderLabel(cfg),
      subscription_logins: subscriptionLoginsSnapshot(),
      api_channel_ready: apiChannelReady(cfg),
      config_problems: configProblems,
      autonomy: cfg.autonomy,
      tasks: allTasks.map((task) => toSnapshotTask(cfg, task)),
      open_runs: db.listOpenRuns(),
      archived_count: archivedCount,
      drafts: db.listDrafts("pending"),
      simulators: db.listSimulators().map((sim) => ({ ...sim, booted: simulatorBooted(sim.udid) })),
      simulator_limit: cfg.simulators.max_in_use,
      cloud_tests: cloudTestSnapshot.cloud_tests,
      cloud_test_limit: cloudTestSnapshot.cloud_test_limit,
      previews: previewSnapshots(db),
      rex_sessions: cachedRexSessions,
      recent_logs: recentLogs.slice(-30),
      last_error: lastError,
      workbench: workbenchSnapshot(cfg, db),
    };
  };

  const broadcastSnapshot = (): ServerSnapshot | undefined => {
    let snapshot: ServerSnapshot;
    let encoded: string;
    try {
      snapshot = buildSnapshot();
      const ev: IpcEvent = { type: "snapshot", snapshot };
      encoded = `${JSON.stringify(ev)}\n`;
    } catch (err) {
      log(`Snapshot error: ${err instanceof Error ? err.message : String(err)}`);
      return undefined;
    }
    lastActivityBroadcastAt = Date.now();
    for (const sock of subscribers) {
      try {
        sock.write(encoded);
      } catch {}
    }
    for (const listener of webListeners) {
      try {
        listener({ type: "snapshot", snapshot });
      } catch {}
    }
    return snapshot;
  };

  const broadcastSettingsUpdated = () => {
    if (shuttingDown || subscribers.size === 0) return;
    const ev: IpcEvent = { type: "settings_updated" };
    const encoded = `${JSON.stringify(ev)}\n`;
    for (const sock of subscribers) {
      try {
        sock.write(encoded);
      } catch {}
    }
  };

  const broadcastWorkbenchStream = (stream: WorkbenchStreamEvent) => {
    if (shuttingDown || subscribers.size === 0) return;
    const ev: IpcEvent = { type: "workbench_stream", stream };
    const encoded = `${JSON.stringify(ev)}\n`;
    for (const sock of subscribers) {
      try {
        sock.write(encoded);
      } catch {}
    }
  };

  const executeTick = async (manual = false) => {
    if (ticking || shuttingDown) return;
    if (paused && !manual) return;
    if (DEMO_MODE) {
      db.setMeta("last_tick_at", new Date().toISOString());
      broadcastSnapshot();
      return;
    }
    const cfg = readConfig();
    if (cfg && listRepos(cfg).length === 0) {
      syncPollingLifecycle(cfg);
      if (manual) {
        broadcastSnapshot();
      }
      return;
    }
    ticking = true;
    try {
      if (cfg) {
        await runTick(cfg, db, log);
        await refreshRexSessions();
        lastError = null;
      } else {
        lastError = `config.toml could not be read: ${lastConfigReadError}`;
      }
    } catch (err) {
      lastError = err instanceof Error ? err.message : String(err);
      log(`Tick error: ${lastError}`);
    } finally {
      ticking = false;
      broadcastSnapshot();
    }
    void executeIssueBriefs();
    void executeMemory();
    if (tickRequested) {
      const manualRequested = manualTickRequested;
      tickRequested = false;
      manualTickRequested = false;
      void executeTick(manualRequested);
    }
  };

  const requestTick = (manual = false): boolean => {
    if (ticking) {
      tickRequested = true;
      manualTickRequested ||= manual;
      return true;
    }
    void executeTick(manual);
    return false;
  };

  const taskRefreshes = new Map<string, { at: number; pending: Promise<boolean> | null }>();
  const refreshTask = (taskId: string, force: boolean): Promise<boolean> => {
    const entry = taskRefreshes.get(taskId);
    if (entry?.pending) {
      return entry.pending;
    }
    if (!force && entry && Date.now() - entry.at < TASK_REFRESH_MIN_INTERVAL_MS) {
      return Promise.resolve(false);
    }
    const cfg = readConfig();
    if (!cfg) {
      return Promise.reject(new Error(`config.toml could not be read: ${lastConfigReadError}`));
    }
    const pending = refreshTaskFromGitHub(cfg, db, taskId, log)
      .then((result) => {
        if (result.headMoved || result.closed) {
          requestTick();
        }
        broadcastSnapshot();
        return true;
      })
      .finally(() => {
        taskRefreshes.set(taskId, { at: Date.now(), pending: null });
      });
    taskRefreshes.set(taskId, { at: entry?.at ?? 0, pending });
    return pending;
  };

  const executeIssueBriefs = async () => {
    if (briefingIssues || shuttingDown) return;
    const cfg = readConfig();
    if (!cfg) return;
    briefingIssues = true;
    try {
      const written = await refreshIssueBriefs(cfg, db, log);
      if (written > 0) {
        broadcastSnapshot();
      }
    } catch (err) {
      log(`Issue summary error: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      briefingIssues = false;
    }
  };

  const executeMemory = async () => {
    if (curatingMemory || paused || shuttingDown) return;
    const cfg = readConfig();
    if (!cfg?.memory.enabled) return;
    curatingMemory = new AbortController();
    try {
      await runDueMemoryBatch(cfg, db, {
        log,
        enabled: () => readConfig()?.memory.enabled === true,
        signal: curatingMemory.signal,
      });
    } catch (err) {
      log(`Memory error: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      curatingMemory = null;
    }
  };

  const executeMonitor = async () => {
    if (DEMO_MODE || monitoring || shuttingDown) return;
    const cfg = readConfig();
    if (!cfg) return;
    if (listRepos(cfg).length === 0) {
      syncPollingLifecycle(cfg);
      return;
    }
    monitoring = true;
    try {
      const previewsChanged = await reconcilePreviews(cfg, db, log, broadcastSnapshot);
      const reaped = await reapCompletedAndStalledRunsDetailed(cfg, db, log);
      const stateChanged = reaped.stateChanged;
      if (previewsChanged && !stateChanged) {
        broadcastSnapshot();
      }
      if (stateChanged) {
        if (!paused && !ticking && db.countRunningTasks() < cfg.max_concurrency) {
          await dispatchQueuedTasks(cfg, db, log);
        }
      }
      const closedTabs = await closeIdleFinishedTabs(cfg, db, log);
      const simulatorsChanged = await watchSimulators(cfg, db, log);
      const cloudTestsChanged =
        JSON.stringify(buildCloudTestSnapshot(cfg, db.listTasks(true))) !== lastCloudTestsSignature;
      if (stateChanged || closedTabs) {
        await refreshRexSessions();
        broadcastSnapshot();
      } else if (simulatorsChanged || cloudTestsChanged) {
        broadcastSnapshot();
      } else if (
        reaped.activityChanged &&
        Date.now() - lastActivityBroadcastAt >= ACTIVITY_BROADCAST_MIN_INTERVAL_MS
      ) {
        broadcastSnapshot();
      }
    } catch (err) {
      log(`Monitor error: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      monitoring = false;
    }
  };

  onLaunchRetryDue(() => {
    if (DEMO_MODE || paused || shuttingDown) return;
    const cfg = readConfig();
    if (!cfg) return;
    void dispatchQueuedTasks(cfg, db, log)
      .then(refreshRexSessions)
      .then(broadcastSnapshot)
      .catch((err) => {
        log(`Launch retry error: ${err instanceof Error ? err.message : String(err)}`);
      });
  });

  const executeAutoMergeWatch = async () => {
    if (DEMO_MODE || checkingAutoMerge || shuttingDown) return;
    if (db.listArmedAutoMergeTasks().length === 0 && db.listActiveCIFixLoopTasks().length === 0) {
      return;
    }
    const cfg = readConfig();
    if (!cfg) return;
    if (listRepos(cfg).length === 0) {
      syncPollingLifecycle(cfg);
      return;
    }
    checkingAutoMerge = true;
    try {
      const ciFixChanged = await checkActiveCIFixLoops(cfg, db, log);
      const autoMergeChanged = await checkArmedAutoMerges(cfg, db, log);
      if (ciFixChanged || autoMergeChanged) {
        await refreshRexSessions();
        broadcastSnapshot();
      }
    } catch (err) {
      log(`CI/Auto-merge watch error: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      checkingAutoMerge = false;
    }
  };

  const settingsServerInfo = (): SettingsServerInfo => ({
    pid: process.pid,
    started_at: startedAt,
    poll_interval_effective_seconds: pollIntervalEffectiveSeconds,
    paused,
    last_tick_at: db.getMeta("last_tick_at"),
  });

  const applySettingsEffects = (effects: SettingsEffects) => {
    if (DEMO_MODE) return;
    if (effects.decisionBriefs) {
      refreshDecisionBriefs(loadConfig(), db);
    }
    if (effects.tick) {
      requestTick();
    }
    if (effects.simulatorPool) {
      const cfg = loadConfig();
      const followUp = paused
        ? syncSimulatorPool(cfg, db)
        : dispatchQueuedTasks(cfg, db, log).then(refreshRexSessions);
      void followUp.then(broadcastSnapshot).catch((err) => {
        log(`Settings follow-up error: ${err instanceof Error ? err.message : String(err)}`);
      });
    }
  };

  const workbenchHost: WorkbenchHost = {
    db,
    log,
    isPaused: () => paused,
    pauseId: () => (paused ? pauseCount : null),
    setPaused,
    currentConfig: () => {
      const cfg = readConfig();
      if (!cfg) {
        throw new Error(`config.toml could not be read (${lastConfigReadError}). K9 does no work until the file is fixed.`);
      }
      return cfg;
    },
    syncNow: () => {
      requestTick(true);
    },
    changed: (refreshRex) => {
      if (refreshRex) {
        void refreshRexSessions().then(broadcastSnapshot);
      } else {
        broadcastSnapshot();
      }
    },
    stream: broadcastWorkbenchStream,
    request: async (action, payload) => {
      const response = await sendIpcRequest(action, payload, 300000);
      if (!response.ok) {
        throw new Error(response.error || `${action} failed`);
      }
      return response.data;
    },
  };

  const syncWorkbenchMonitor = (hasRepos: boolean, flushFirst: boolean) => {
    if (DEMO_MODE || shuttingDown) return;
    if (hasRepos) {
      if (!stopWorkbenchMonitor) {
        stopWorkbenchMonitor = startWorkbenchMonitor(workbenchHost);
      }
      return;
    }
    if (flushFirst && hasWorkbenchWatches(db)) {
      try {
        checkWorkbenchWatches(workbenchHost);
      } catch (err) {
        log(`Workbench monitor error: ${err instanceof Error ? err.message : String(err)}`);
      }
    }
    if (hasWorkbenchWatches(db)) {
      if (!stopWorkbenchMonitor) {
        stopWorkbenchMonitor = startWorkbenchMonitor(workbenchHost);
      }
    } else if (stopWorkbenchMonitor) {
      stopWorkbenchMonitor();
      stopWorkbenchMonitor = null;
    }
  };

  const syncPollingLifecycle = (
    cfg: K9Config | null,
    options?: { triggerTickOnStart?: boolean; initial?: boolean }
  ) => {
    if (DEMO_MODE || shuttingDown) return;
    const repoCount = cfg ? listRepos(cfg).length : 0;
    const shouldPoll = repoCount > 0;
    const wasPolling = intervalTimer !== null || monitorTimer !== null || autoMergeTimer !== null;

    if (!shouldPoll) {
      if (wasPolling) {
        if (intervalTimer) {
          clearInterval(intervalTimer);
          intervalTimer = null;
        }
        if (monitorTimer) {
          clearInterval(monitorTimer);
          monitorTimer = null;
        }
        if (autoMergeTimer) {
          clearInterval(autoMergeTimer);
          autoMergeTimer = null;
        }
        if (cfg) {
          pollIntervalEffectiveSeconds = cfg.poll_interval_seconds;
        }
        tickRequested = false;
        manualTickRequested = false;
        syncWorkbenchMonitor(false, true);
        log("No repositories configured; stopped background polling");
      } else {
        if (cfg) {
          pollIntervalEffectiveSeconds = cfg.poll_interval_seconds;
        }
        syncWorkbenchMonitor(false, options?.initial === true);
        if (options?.initial) {
          log("No repositories configured; background polling paused until a repository is added");
        }
      }
      return;
    }

    const effectiveCfg = cfg!;
    if (!wasPolling) {
      pollIntervalEffectiveSeconds = effectiveCfg.poll_interval_seconds;
      intervalTimer = setInterval(() => {
        void executeTick(false);
      }, pollIntervalEffectiveSeconds * 1000);
      monitorTimer = setInterval(() => {
        void executeMonitor();
      }, 5000);
      autoMergeTimer = setInterval(() => {
        void executeAutoMergeWatch();
      }, 20000);
      syncWorkbenchMonitor(true, false);
      if (hasAnyGitHubSyncRepo(effectiveCfg)) {
        void refreshGitHubLogin(broadcastSettingsUpdated);
      }
      if (!options?.initial) {
        log(
          `Configured ${repoCount} ${repoCount === 1 ? "repository" : "repositories"}; started background polling (every ${pollIntervalEffectiveSeconds}s)`
        );
      }
      if (options?.triggerTickOnStart) {
        requestTick();
      }
      void executeMonitor();
      return;
    }

    syncWorkbenchMonitor(true, false);
  };

  const scheduleConfigWatchCheck = () => {
    if (shuttingDown) return;
    if (configWatchDebounce) {
      clearTimeout(configWatchDebounce);
    }
    configWatchDebounce = setTimeout(() => {
      configWatchDebounce = null;
      if (shuttingDown) return;
      const currentRaw = readConfigRaw();
      if (currentRaw === lastConfigRaw && lastConfigReadError === null) {
        return;
      }
      lastConfigRaw = currentRaw;
      const cfg = readConfig();
      if (cfg) {
        syncPollingLifecycle(cfg, { triggerTickOnStart: true });
      }
      broadcastSnapshot();
      broadcastSettingsUpdated();
    }, 150);
  };

  const changeSettings = async (action: SettingsMutation, payload: Record<string, unknown> | undefined) => {
    const effects = await applySettingsMutation(action, payload, log, db);
    scheduleConfigWatchCheck();
    return effects;
  };

  const authFingerprint = (): string => {
    try {
      const stat = statSync(AUTH_PATH);
      return `${stat.ino}:${stat.size}:${stat.mtimeMs}`;
    } catch {
      return "";
    }
  };
  let lastAuthFingerprint = authFingerprint();

  const scheduleAuthWatchCheck = () => {
    if (shuttingDown) return;
    if (authWatchDebounce) {
      clearTimeout(authWatchDebounce);
    }
    authWatchDebounce = setTimeout(() => {
      authWatchDebounce = null;
      if (shuttingDown) return;
      const current = authFingerprint();
      if (current === lastAuthFingerprint) {
        return;
      }
      lastAuthFingerprint = current;
      broadcastSnapshot();
      broadcastSettingsUpdated();
    }, 150);
  };

  const startConfigWatcher = () => {
    if (DEMO_MODE || shuttingDown || configWatcher) return;
    const configDir = dirname(CONFIG_PATH);
    const configFilename = basename(CONFIG_PATH);
    const authFilename = dirname(AUTH_PATH) === configDir ? basename(AUTH_PATH) : null;
    try {
      const watchDir = existsSync(configDir) ? realpathSync(configDir) : configDir;
      const watcher = watch(watchDir, (_eventType, filename) => {
        const changed = filename ? basename(String(filename)) : null;
        if (authFilename && (changed === null || changed === authFilename)) {
          scheduleAuthWatchCheck();
        }
        if (changed !== null && changed !== configFilename) {
          return;
        }
        scheduleConfigWatchCheck();
      });
      watcher.on("error", (err) => {
        log(`Config watcher error: ${err instanceof Error ? err.message : String(err)}`);
      });
      configWatcher = watcher;
    } catch (err) {
      log(`Could not watch config directory: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  const scheduleCloudSlotsWatchCheck = () => {
    if (shuttingDown) return;
    if (cloudSlotsWatchDebounce) {
      clearTimeout(cloudSlotsWatchDebounce);
    }
    cloudSlotsWatchDebounce = setTimeout(() => {
      cloudSlotsWatchDebounce = null;
      if (shuttingDown) return;
      const cfg = readConfig() ?? lastValidConfig;
      const nextSignature = JSON.stringify(buildCloudTestSnapshot(cfg, db.listTasks(true)));
      if (nextSignature === lastCloudTestsSignature) {
        return;
      }
      broadcastSnapshot();
    }, 120);
  };

  const startCloudSlotsWatcher = () => {
    if (DEMO_MODE || shuttingDown || cloudSlotsWatcher) return;
    const slotsDir = cloudTestSlotsDir();
    try {
      mkdirSync(slotsDir, { recursive: true });
      const watchDir = existsSync(slotsDir) ? realpathSync(slotsDir) : slotsDir;
      const watcher = watch(watchDir, () => {
        scheduleCloudSlotsWatchCheck();
      });
      watcher.on("error", (err) => {
        log(`Cloud slots watcher error: ${err instanceof Error ? err.message : String(err)}`);
      });
      cloudSlotsWatcher = watcher;
    } catch (err) {
      log(`Could not watch cloud test slots directory: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  const projectDraftHost: ProjectDraftHost = {
    log,
    changed: () => {
      if (!shuttingDown) {
        broadcastSnapshot();
      }
    },
  };

  const subscriptionLoginHost: SubscriptionLoginHost = {
    log,
    changed: () => {
      if (!shuttingDown) {
        broadcastSnapshot();
      }
    },
    completed: (def, activate) => {
      const outcome = ensureSubscriptionChannel(def.id, { activate, log });
      broadcastSettingsUpdated();
      return outcome;
    },
  };

  const server = net.createServer((socket) => {
    const lineBuffer = new NdjsonLineBuffer();

    socket.on("data", async (chunk) => {
      for (const line of lineBuffer.push(chunk)) {
        if (!line.trim()) continue;
        let req: IpcRequest;
        try {
          req = JSON.parse(line) as IpcRequest;
        } catch {
          continue;
        }

        const sendResp = (ok: boolean, data?: unknown, error?: string, snapshot?: ServerSnapshot) => {
          const ev: IpcEvent = { type: "response", id: req.id, ok, data, error, snapshot };
          try {
            socket.write(`${JSON.stringify(ev)}\n`);
          } catch {}
        };

        if (DEMO_MODE && !DEMO_ACTIONS.has(req.action)) {
          sendResp(false, undefined, demoUnavailableMessage(req.action));
          continue;
        }

        try {
          switch (req.action) {
            case "ping": {
              sendResp(true, {
                pid: process.pid,
                version: K9_VERSION,
                standalone: IS_STANDALONE,
                executable: EXECUTABLE_PATH,
                actions: IPC_ACTIONS,
              });
              break;
            }
            case "status": {
              sendResp(true, undefined, undefined, buildSnapshot());
              break;
            }
            case "subscribe": {
              subscribers.add(socket);
              const ev: IpcEvent = { type: "snapshot", snapshot: buildSnapshot() };
              socket.write(`${JSON.stringify(ev)}\n`);
              break;
            }
            case "pause": {
              setPaused(true);
              const snapshot = broadcastSnapshot();
              sendResp(true, undefined, undefined, snapshot);
              break;
            }
            case "resume": {
              setPaused(false);
              const snapshot = broadcastSnapshot();
              sendResp(true, undefined, undefined, snapshot);
              break;
            }
            case "tick": {
              const queued = requestTick(true);
              sendResp(true, { triggered: true, queued });
              break;
            }
            case "refresh_task": {
              const taskId = String(req.payload?.task_id || "").trim();
              if (!taskId) {
                throw new Error("task_id is required");
              }
              const refreshed = await refreshTask(taskId, req.payload?.force === true);
              if (!refreshed) {
                sendResp(true, { refreshed: false, task_id: taskId });
                break;
              }
              const updatedTask = db.getTask(taskId);
              const cfg = readConfig() ?? lastValidConfig;
              sendResp(true, {
                refreshed: true,
                task_id: taskId,
                ...(updatedTask ? { task: toSnapshotTask(cfg, updatedTask) } : {}),
              });
              break;
            }
            case "gc": {
              const cfg = loadConfig();
              const cleaned = await runGC(cfg, db, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { cleaned }, undefined, snapshot);
              break;
            }
            case "enqueue_pr": {
              const cfg = resolveRepoSelector(loadConfig(), req.payload?.repo);
              const num = requireItemNumber(req.payload?.number, "PR");
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await enqueuePR(cfg, db, num, { preferredEngine, log });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "enqueue_issue": {
              const cfg = resolveRepoSelector(loadConfig(), req.payload?.repo);
              const num = requireItemNumber(req.payload?.number, "issue");
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await enqueueIssue(cfg, db, num, { preferredEngine, requestedBy: "operator", log });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "dispatch_task": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await approveTaskForExecution(cfg, db, taskId, { preferredEngine, log });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "rerun_task": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await rerunTaskAction(cfg, db, taskId, { preferredEngine, log });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "kill_task": {
              const taskId = String(req.payload?.task_id || "");
              const task = await killTaskSession(db, taskId, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "capture_rex": {
              const taskId = String(req.payload?.task_id || "");
              const task = db.getTask(taskId);
              const output = await captureRexTaskTail(
                task?.rex_session_id || null,
                task?.rex_window_id || null,
                task?.rex_session_label || taskId,
                getRexFinalLogPath(taskId)
              );
              sendResp(true, { output });
              break;
            }
            case "focus_rex": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "").trim();
              const openExternal = req.payload?.open_external !== false;
              const explicitSessionId =
                typeof req.payload?.session_id === "string" ? req.payload.session_id : null;
              const explicitWindowId =
                typeof req.payload?.window_id === "string" ? req.payload.window_id : null;
              const preferPrimary = req.payload?.prefer_primary === true;
              const rawRunId = req.payload?.run_id;
              let requestedRunId: number | null = null;
              if (rawRunId !== undefined && rawRunId !== null) {
                if (typeof rawRunId !== "number" || !Number.isSafeInteger(rawRunId) || rawRunId <= 0) {
                  sendResp(false, { focused: false, error: "run_id must be a positive integer" }, "run_id must be a positive integer");
                  break;
                }
                requestedRunId = rawRunId;
              }
              const lockKey = taskId || explicitWindowId || explicitSessionId || "__shell__";
              const result = await serializeFocusRex<RexFocusResult>(lockKey, async () => {
                const task = taskId ? db.getTask(taskId) : null;
                if (requestedRunId !== null && !task) {
                  return {
                    focused: false,
                    error: taskId ? `Task ${taskId} not found` : "task_id is required when run_id is specified",
                  };
                }
                if (!task) {
                  const tabLabel = String(req.payload?.label || taskId || "Shell");
                  return focusRexTaskTab({
                    sessionId: explicitSessionId,
                    windowId: explicitWindowId,
                    tabLabel,
                    worktreePath: null,
                    openExternal,
                    agentCommand: null,
                  });
                }

                const scoped = tryScopeConfigForTask(cfg, task);
                const primaryTabLabel = scoped
                  ? formatRexTabLabel(task.kind, task.number, false, task.branch_name, rexLabelSuffix(scoped))
                  : task.rex_session_label || task.id;
                const liveWindow = await inspectLiveRexTaskTab(
                  explicitSessionId || task.rex_session_id || null,
                  explicitWindowId || task.rex_window_id || null,
                  task.rex_session_label || primaryTabLabel
                );
                if (!liveWindow) {
                  clearLiveRexBinding(task.id);
                }
                const inspected = await inspectTaskRexConversations(cfg, db, task, cachedRexSessions, { liveWindow });
                const currentGroup = inspected.groups.find((g) => g.item.is_current_rex) ?? null;
                const taskBusy =
                  task.status === "running" || task.status === "awaiting_input" || inspected.activeRun !== null;

                const openConversationTarget = async (target: ResolvedTaskRexConversation): Promise<RexFocusResult> => {
                  const sessionId = target.item.agent_session_id;
                  if (!target.agentSessionKind || !sessionId || !target.resumableCwd) {
                    return {
                      focused: false,
                      error: `Cannot resume run #${target.item.run_id}: no resumable ${target.item.engine} session available`,
                    };
                  }
                  const resumeCmd = await buildStrictAgentResumeCommand(cfg, target.item.engine, sessionId);
                  if (!resumeCmd) {
                    return {
                      focused: false,
                      error: `Cannot resume run #${target.item.run_id}: engine "${target.item.engine}" cannot resume sessions`,
                    };
                  }
                  if (liveWindow) {
                    await closeRexTaskTab(liveWindow.sessionId, liveWindow.windowId, liveWindow.label);
                  } else if (task.rex_session_id) {
                    await closeRexTaskTab(task.rex_session_id, task.rex_window_id, task.rex_session_label);
                  }
                  clearLiveRexBinding(task.id);
                  await waitForAgentSessionRelease(sessionId);

                  const targetLabel = scoped
                    ? formatRunRexTabLabel(
                        task.kind,
                        task.number,
                        false,
                        task.branch_name,
                        rexLabelSuffix(scoped),
                        target.item.primary_run_kind
                      )
                    : primaryTabLabel;
                  const launched = await focusRexTaskTab({
                    taskId: task.id,
                    sessionId: null,
                    windowId: null,
                    tabLabel: targetLabel,
                    worktreePath: target.resumableCwd,
                    openExternal,
                    forceFresh: true,
                    agentCommand: async () => resumeCmd,
                  });
                  if (!launched.focused || !launched.sessionId) {
                    return launched;
                  }
                  db.updateTask(task.id, {
                    rex_session_id: launched.sessionId,
                    rex_window_id: launched.windowId || null,
                    rex_session_label: launched.label || targetLabel,
                  });
                  recordLiveRexBinding({
                    taskId: task.id,
                    sessionId: launched.sessionId,
                    windowId: launched.windowId || null,
                    runId: target.item.run_id,
                    agentSessionId: sessionId,
                  });
                  return {
                    ...launched,
                    runId: target.item.run_id,
                    agentSessionId: sessionId,
                  };
                };

                if (requestedRunId !== null) {
                  const target = inspected.groups.find((g) => g.runIds.includes(requestedRunId));
                  if (!target) {
                    return {
                      focused: false,
                      error: `Run #${requestedRunId} not found for task ${task.id}`,
                    };
                  }
                  const liveBinding = liveWindow ? getLiveRexBinding(task.id, liveWindow.windowId) : null;
                  const alreadyShowingTarget = Boolean(
                    liveWindow &&
                      (target.item.is_current_rex ||
                        (liveBinding?.agentSessionId &&
                          target.item.agent_session_id &&
                          liveBinding.agentSessionId === target.item.agent_session_id))
                  );
                  if (alreadyShowingTarget && liveWindow) {
                    const focused = await focusRexTaskTab({
                      sessionId: liveWindow.sessionId,
                      windowId: liveWindow.windowId,
                      tabLabel: liveWindow.label || primaryTabLabel,
                      worktreePath: null,
                      openExternal,
                    });
                    if (focused.focused && focused.sessionId) {
                      recordLiveRexBinding({
                        taskId: task.id,
                        sessionId: focused.sessionId,
                        windowId: focused.windowId || null,
                        runId: target.item.run_id,
                        agentSessionId: target.item.agent_session_id,
                      });
                    }
                    return {
                      ...focused,
                      runId: target.item.run_id,
                      agentSessionId: target.item.agent_session_id,
                    };
                  }
                  if (taskBusy && !target.item.is_active) {
                    return {
                      focused: false,
                      error: "Cannot switch Rex conversation while another run is active on this task",
                    };
                  }
                  return openConversationTarget(target);
                }

                if (preferPrimary) {
                  const primaryTarget =
                    inspected.groups.find((g) => !g.item.is_review && g.item.resumable) ?? null;
                  if (!taskBusy && liveWindow && currentGroup?.item.is_review && primaryTarget) {
                    return openConversationTarget(primaryTarget);
                  }
                  if (!liveWindow && primaryTarget) {
                    return openConversationTarget(primaryTarget);
                  }
                }

                if (liveWindow) {
                  const focused = await focusRexTaskTab({
                    sessionId: liveWindow.sessionId,
                    windowId: liveWindow.windowId,
                    tabLabel: liveWindow.label || primaryTabLabel,
                    worktreePath: null,
                    openExternal,
                  });
                  const resolvedRunId = currentGroup?.item.run_id ?? inspected.activeRun?.id ?? null;
                  const resolvedAgentSessionId = currentGroup?.item.agent_session_id ?? null;
                  if (focused.focused && focused.sessionId) {
                    if (task.rex_session_id !== focused.sessionId || task.rex_window_id !== (focused.windowId || null)) {
                      db.updateTask(task.id, {
                        rex_session_id: focused.sessionId,
                        rex_window_id: focused.windowId || null,
                        rex_session_label: focused.label || primaryTabLabel,
                      });
                    }
                    recordLiveRexBinding({
                      taskId: task.id,
                      sessionId: focused.sessionId,
                      windowId: focused.windowId || null,
                      runId: resolvedRunId,
                      agentSessionId: resolvedAgentSessionId,
                    });
                  }
                  return {
                    ...focused,
                    runId: resolvedRunId,
                    agentSessionId: resolvedAgentSessionId,
                  };
                }

                const latestSession = await latestTaskAgentSession(cfg, db, task);
                const latestGroup = latestSession
                  ? inspected.groups.find((g) => g.item.agent_session_id === latestSession.id) ?? null
                  : null;
                const opened = await focusRexTaskTab({
                  taskId: task.id,
                  sessionId: explicitSessionId || task.rex_session_id || null,
                  windowId: explicitWindowId || task.rex_window_id || null,
                  tabLabel: primaryTabLabel,
                  worktreePath: task.worktree_path || null,
                  openExternal,
                  agentCommand: () => buildAgentResumeCommand(cfg, task.engine, latestSession),
                });
                const resolvedRunId = latestGroup?.item.run_id ?? null;
                const resolvedAgentSessionId = latestSession?.id ?? null;
                if (opened.focused && opened.openedFresh && opened.sessionId) {
                  db.updateTask(task.id, {
                    rex_session_id: opened.sessionId,
                    rex_window_id: opened.windowId || null,
                    rex_session_label: opened.label || primaryTabLabel,
                  });
                  recordLiveRexBinding({
                    taskId: task.id,
                    sessionId: opened.sessionId,
                    windowId: opened.windowId || null,
                    runId: resolvedRunId,
                    agentSessionId: resolvedAgentSessionId,
                  });
                }
                return {
                  ...opened,
                  runId: resolvedRunId,
                  agentSessionId: resolvedAgentSessionId,
                };
              });

              if (!result.focused) {
                sendResp(false, result, result.error || `Could not focus Rex tab for ${taskId || "Shell"}`);
                break;
              }
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              log(
                `${result.openedFresh ? "Opened fresh" : "Focused"} Rex tab "${result.label || taskId || "Shell"}" (${result.windowId || result.sessionId})`
              );
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "report_progress": {
              const taskId = String(req.payload?.task_id || "");
              const percent = Number(req.payload?.percent ?? 0);
              const step = String(req.payload?.step || "");
              const task = reportTaskProgress(db, taskId, percent, step);
              let snapshot: ServerSnapshot | undefined;
              if (task) {
                log(`Progress ${taskId}: ${task.progress_percent}% - ${step}`);
                snapshot = broadcastSnapshot();
              }
              sendResp(true, { task }, undefined, snapshot ?? buildSnapshot());
              break;
            }
            case "skip_task": {
              const taskId = String(req.payload?.task_id || "");
              const task = await skipTaskAction(db, taskId, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "hold_task": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const reason =
                typeof req.payload?.reason === "string" ? req.payload.reason : undefined;
              const task = await holdTaskAction(cfg, db, taskId, reason, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "unhold_task": {
              const taskId = String(req.payload?.task_id || "");
              const task = unholdTaskAction(db, taskId, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "archive_task": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const reason =
                typeof req.payload?.reason === "string" ? req.payload.reason : undefined;
              const task = await archiveTaskAction(cfg, db, taskId, reason, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "unarchive_task": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const task = unarchiveTaskAction(cfg, db, taskId, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "cycle_provider": {
              const cfg = loadConfig();
              const names = Object.keys(cfg.dispatcher.providers);
              if (names.length > 0) {
                const idx = names.indexOf(cfg.dispatcher.active_provider);
                const next = names[(idx + 1) % names.length];
                await changeSettings("settings_set", {
                  changes: [{ key: "dispatcher.active_provider", value: next }],
                });
                log(`Switched active API provider -> ${next}`);
              }
              const snapshot = broadcastSnapshot();
              sendResp(true, undefined, undefined, snapshot);
              break;
            }
            case "cycle_engine": {
              const cfg = loadConfig();
              const names = Object.keys(cfg.executor.engines);
              if (names.length > 0) {
                const idx = names.indexOf(cfg.executor.active_engine);
                const next = names[(idx + 1) % names.length];
                await changeSettings("settings_set", {
                  changes: [{ key: "executor.active_engine", value: next }],
                });
                log(`Switched active Rex execution engine -> ${next}`);
              }
              const snapshot = broadcastSnapshot();
              sendResp(true, undefined, undefined, snapshot);
              break;
            }
            case "set_provider": {
              const cfg = loadConfig();
              const target = String(req.payload?.provider || "").trim();
              if (!target || !cfg.dispatcher.providers[target]) {
                throw new Error(`Unknown API provider: ${target || "(empty)"}`);
              }
              if (cfg.dispatcher.active_provider !== target) {
                await changeSettings("settings_set", {
                  changes: [{ key: "dispatcher.active_provider", value: target }],
                });
                log(`Switched active API provider -> ${target}`);
              }
              const snapshot = broadcastSnapshot();
              sendResp(true, { active_provider: target }, undefined, snapshot);
              break;
            }
            case "set_engine": {
              const cfg = loadConfig();
              const target = String(req.payload?.engine || "").trim();
              if (!target || !cfg.executor.engines[target]) {
                throw new Error(`Unknown Rex execution engine: ${target || "(empty)"}`);
              }
              if (cfg.executor.active_engine !== target) {
                await changeSettings("settings_set", {
                  changes: [{ key: "executor.active_engine", value: target }],
                });
                log(`Switched active Rex execution engine -> ${target}`);
              }
              const snapshot = broadcastSnapshot();
              sendResp(true, { active_engine: target }, undefined, snapshot);
              break;
            }
            case "approve_draft": {
              const cfg = loadConfig();
              const draftId = Number(req.payload?.id);
              const editedBody =
                typeof req.payload?.body === "string" ? req.payload.body : undefined;
              const draft = await approveDraftAction(cfg, db, draftId, editedBody, log);
              log(`Approved draft #${draftId} for ${draft.task_id}`);
              if (draft.kind === "close") {
                await refreshRexSessions();
              }
              const snapshot = broadcastSnapshot();
              sendResp(true, { draft }, undefined, snapshot);
              break;
            }
            case "dismiss_draft": {
              const draftId = Number(req.payload?.id);
              const draft = dismissDraftAction(db, draftId);
              log(`Dismissed draft #${draftId} for ${draft.task_id}`);
              const snapshot = broadcastSnapshot();
              sendResp(true, { draft }, undefined, snapshot);
              break;
            }
            case "regenerate_draft": {
              const cfg = loadConfig();
              const draftId = Number(req.payload?.id);
              const instruction =
                typeof req.payload?.instruction === "string" ? req.payload.instruction : undefined;
              const draft = await regenerateDraftAction(cfg, db, draftId, instruction, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { draft }, undefined, snapshot);
              break;
            }
            case "refresh_decision_summary": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const task = await refreshDecisionSummaryAction(cfg, db, taskId, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "implement_issue": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const guidance =
                typeof req.payload?.guidance === "string" ? req.payload.guidance : undefined;
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await implementIssueAction(cfg, db, taskId, {
                guidance,
                preferredEngine,
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "create_pr_from_issue": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const title = String(req.payload?.title || "");
              const body = String(req.payload?.body || "");
              const draft = Boolean(req.payload?.draft);
              const result = await createPRFromIssueAction(cfg, db, taskId, {
                title,
                body,
                draft,
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(
                true,
                {
                  pr_number: result.pr_number,
                  pr_url: result.pr_url,
                  pr_task_id: result.pr_task_id,
                  issue_task: result.issue_task,
                  pr_task: result.pr_task,
                },
                undefined,
                snapshot
              );
              break;
            }
            case "create_feature_eval": {
              const cfg = resolveRepoSelector(loadConfig(), req.payload?.repo);
              const title = typeof req.payload?.title === "string" ? req.payload.title : undefined;
              const description =
                typeof req.payload?.description === "string" ? req.payload.description : undefined;
              const issueNumber =
                req.payload?.issue_number !== undefined && req.payload?.issue_number !== null
                  ? requireItemNumber(req.payload.issue_number, "issue")
                  : undefined;
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await createFeatureEvalAction(
                cfg,
                db,
                { title, description, issueNumber, preferredEngine, requestedBy: "operator" },
                log
              );
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "approve_evaluation": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const guidance =
                typeof req.payload?.guidance === "string" ? req.payload.guidance : undefined;
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const draft = req.payload?.draft === true;
              const force = req.payload?.force === true;
              const prevRelatedPrsJson = db.getTask(taskId)?.related_prs_json ?? null;
              try {
                const task = await approveEvaluationAction(cfg, db, taskId, {
                  guidance,
                  preferredEngine,
                  draft,
                  force,
                  requestedBy: "operator",
                  log,
                });
                await refreshRexSessions();
                const snapshot = broadcastSnapshot();
                sendResp(true, { task }, undefined, snapshot);
              } catch (err) {
                const nextRelatedPrsJson = db.getTask(taskId)?.related_prs_json ?? null;
                const changed = nextRelatedPrsJson !== prevRelatedPrsJson;
                const snapshot = changed ? broadcastSnapshot() : undefined;
                sendResp(
                  false,
                  undefined,
                  err instanceof Error ? err.message : String(err),
                  snapshot
                );
              }
              break;
            }
            case "reject_evaluation": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const reason = typeof req.payload?.reason === "string" ? req.payload.reason : "";
              const task = await rejectEvaluationAction(cfg, db, taskId, reason, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "test_evaluation": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const guidance =
                typeof req.payload?.guidance === "string" ? req.payload.guidance : undefined;
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const needSimulator =
                typeof req.payload?.need_simulator === "boolean"
                  ? req.payload.need_simulator
                  : undefined;
              const task = await testEvaluationAction(cfg, db, taskId, {
                guidance,
                preferredEngine,
                needSimulator,
                requestedBy: "operator",
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "followup_task": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const message = typeof req.payload?.message === "string" ? req.payload.message : "";
              const screenshots = Array.isArray(req.payload?.screenshots)
                ? req.payload.screenshots.map((s) => String(s))
                : Array.isArray(req.payload?.screenshot_paths)
                  ? req.payload.screenshot_paths.map((s) => String(s))
                  : [];
              const attachments = Array.isArray(req.payload?.attachments)
                ? req.payload.attachments.map((s) => String(s))
                : Array.isArray(req.payload?.attachment_paths)
                  ? req.payload.attachment_paths.map((s) => String(s))
                  : [];
              const openInRex = Boolean(req.payload?.open_in_rex ?? req.payload?.open_rex);
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const workbenchSessionId =
                typeof req.payload?.workbench_session_id === "string" ? req.payload.workbench_session_id.trim() : "";
              const task = await followupTaskAction(cfg, db, taskId, {
                message,
                screenshots,
                attachments,
                openInRex,
                preferredEngine,
                typed: req.payload?.typed === true,
                log,
              });
              const queued = db.findPendingRun(taskId, "followup") !== null;
              if (workbenchSessionId) {
                watchTaskForSession(db, workbenchSessionId, taskId, "maintainer_followup");
              }
              const messages = getTaskConversation(db, taskId);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task, messages, queued }, undefined, snapshot);
              break;
            }
            case "get_task_comments": {
              const taskId = String(req.payload?.task_id || "").trim();
              const task = taskId ? db.getTask(taskId) : null;
              if (!task) {
                throw new Error(taskId ? `Task ${taskId} not found` : "task_id is required");
              }
              const cfg = readConfig();
              sendResp(true, taskCommentsResponse(db, task, cfg ? commentPending(cfg, db, task) : null));
              break;
            }
            case "get_comment_feed": {
              const requested = Number(req.payload?.limit);
              const limit = Number.isFinite(requested) && requested > 0 ? Math.min(Math.floor(requested), 1000) : 300;
              const cfg = readConfig();
              sendResp(true, commentFeed(db, (task) => (cfg ? commentPending(cfg, db, task) : null), limit));
              break;
            }
            case "translate_comments": {
              const taskId = String(req.payload?.task_id || "").trim();
              const rawIds: unknown = req.payload?.comment_ids;
              const ids = Array.isArray(rawIds) ? rawIds.filter((id): id is string => typeof id === "string") : [];
              sendResp(true, await translateComments(loadConfig(), db, taskId, commentLanguage(req.payload?.language), ids));
              break;
            }
            case "summarize_comments": {
              const taskId = String(req.payload?.task_id || "").trim();
              sendResp(true, await summarizeComments(loadConfig(), db, taskId, commentLanguage(req.payload?.language)));
              break;
            }
            case "compose_github_comment": {
              const taskId = String(req.payload?.task_id || "").trim();
              const notes = typeof req.payload?.notes === "string" ? req.payload.notes : "";
              sendResp(true, await composeGitHubComment(loadConfig(), db, taskId, notes));
              break;
            }
            case "post_github_comment": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "").trim();
              const body = typeof req.payload?.body === "string" ? req.payload.body : "";
              const { task, url } = await postGitHubCommentAction(cfg, db, taskId, body, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { url, comments: taskCommentsResponse(db, task, commentPending(cfg, db, task)) }, undefined, snapshot);
              break;
            }
            case "set_comments_read": {
              const taskId = String(req.payload?.task_id || "").trim();
              if (!taskId) {
                throw new Error("task_id is required");
              }
              const through = typeof req.payload?.through === "string" ? req.payload.through : null;
              const changed = markCommentsRead(db, taskId, through);
              if (changed) {
                broadcastSnapshot();
              }
              const updatedTask = db.getTask(taskId);
              const cfg = readConfig() ?? lastValidConfig;
              sendResp(true, {
                changed,
                task_id: taskId,
                ...(updatedTask ? { task: toSnapshotTask(cfg, updatedTask) } : {}),
              });
              break;
            }
            case "get_task_conversation": {
              const taskId = String(req.payload?.task_id || "").trim();
              if (!taskId) {
                throw new Error("task_id is required");
              }
              sendResp(true, { task_id: taskId, messages: getTaskConversation(db, taskId) });
              break;
            }
            case "get_task_rex_conversations": {
              const taskId = String(req.payload?.task_id || "").trim();
              if (!taskId) {
                throw new Error("task_id is required");
              }
              sendResp(true, await getTaskRexConversations(loadConfig(), db, taskId, cachedRexSessions));
              break;
            }
            case "get_followup_transcript": {
              const taskId = String(req.payload?.task_id || "").trim();
              const messageId = String(req.payload?.message_id || "").trim();
              if (!taskId || !messageId) {
                throw new Error("task_id and message_id are required");
              }
              sendResp(true, await getFollowupTranscript(loadConfig(), db, taskId, messageId));
              break;
            }
            case "fix_ci": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const guidance =
                typeof req.payload?.guidance === "string" ? req.payload.guidance : null;
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const attempt =
                typeof req.payload?.attempt === "number" ? req.payload.attempt : undefined;
              const maxAttempts =
                typeof req.payload?.max_attempts === "number" ? req.payload.max_attempts : undefined;
              const task = await fixPRCIAction(cfg, db, taskId, {
                guidance,
                preferredEngine,
                attempt,
                maxAttempts,
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "cancel_fix_ci": {
              const taskId = String(req.payload?.task_id || "");
              const task = await cancelFixCILoopAction(db, taskId, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "approve_pr_workflows": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const result = await approvePRWorkflowsAction(cfg, db, taskId, log);
              const snapshot = broadcastSnapshot();
              sendResp(
                true,
                {
                  task: result.task,
                  approved_count: result.approvedCount,
                  run_ids: result.runIds,
                },
                undefined,
                snapshot
              );
              break;
            }
            case "merge_pr": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const rawMethod = typeof req.payload?.method === "string" ? req.payload.method : "merge";
              const method =
                rawMethod === "squash" || rawMethod === "rebase" ? rawMethod : "merge";
              const pushFixes = Boolean(req.payload?.push_fixes);
              const result = await mergePRAction(cfg, db, taskId, {
                method,
                pushFixes,
                ciWait: parseMergeCIWait(req.payload?.wait_for_ci),
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task: result.task, armed: result.armed }, undefined, snapshot);
              break;
            }
            case "cancel_auto_merge": {
              const taskId = String(req.payload?.task_id || "");
              const task = cancelAutoMergeAction(db, taskId, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "close_task": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const comment =
                typeof req.payload?.comment === "string" ? req.payload.comment : undefined;
              const task = await closeTaskAction(cfg, db, taskId, { comment, log });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "preview_start": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const preview = await startPreview(cfg, db, taskId, log, broadcastSnapshot);
              sendResp(true, { preview }, undefined, buildSnapshot());
              break;
            }
            case "preview_stop": {
              const taskId = String(req.payload?.task_id || "");
              const preview = await stopPreview(db, taskId, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { preview }, undefined, snapshot);
              break;
            }
            case "preview_status": {
              const taskId = String(req.payload?.task_id || "");
              const preview = previewSnapshots(db).find((record) => record.task_id === taskId) ?? null;
              sendResp(true, { preview, log_tail: preview ? readPreviewLogTail(taskId) : "" });
              break;
            }
            case "install_on_device": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const result = await installOnDeviceAction(cfg, db, taskId, { log });
              sendResp(true, { output: result.output });
              break;
            }
            case "babysit_pr": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const result = await babysitPRAction(cfg, db, taskId, log);
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "reply_review_thread": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const threadId = String(req.payload?.thread_id || "");
              const commentId =
                typeof req.payload?.comment_id === "string" ? req.payload.comment_id : null;
              const body = String(req.payload?.body || "");
              const resolve = Boolean(req.payload?.resolve);
              const result = await replyReviewThreadAction(cfg, db, taskId, {
                threadId,
                commentId,
                body,
                resolve,
                log,
              });
              const snapshot = broadcastSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "triage_review_threads": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const guidance =
                typeof req.payload?.guidance === "string" ? req.payload.guidance : null;
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await triageReviewThreadsAction(cfg, db, taskId, {
                guidance,
                preferredEngine,
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "set_task_autonomy": {
              const taskId = String(req.payload?.task_id || "");
              const rawLevel = req.payload?.level;
              const level: AutonomyLevel | null =
                rawLevel === "manual" || rawLevel === "babysit" || rawLevel === "autopilot"
                  ? rawLevel
                  : null;
              const task = setTaskAutonomyAction(db, taskId, level, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "run_independent_verify": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await runIndependentVerifyAction(cfg, db, taskId, {
                preferredEngine,
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "run_interrogate": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const task = await runInterrogateAction(cfg, db, taskId, {
                preferredEngine,
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "get_decision_log": {
              const taskId = String(req.payload?.task_id || "");
              const entries = getDecisionLogAction(taskId);
              sendResp(true, { task_id: taskId, entries });
              break;
            }
            case "restack_stack": {
              const cfg = loadConfig();
              const target = String(req.payload?.stack_id || req.payload?.task_id || "");
              const result = await restackStackAction(cfg, db, target, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "ship_stack": {
              const cfg = loadConfig();
              const target = String(req.payload?.stack_id || req.payload?.task_id || "");
              const rawMethod = typeof req.payload?.method === "string" ? req.payload.method : "merge";
              const method =
                rawMethod === "squash" || rawMethod === "rebase" ? rawMethod : "merge";
              const result = await shipStackAction(cfg, db, target, { method, log });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "audit_disk": {
              const cfg = loadConfig();
              const report = await auditDiskAction(cfg, db);
              sendResp(true, { report });
              break;
            }
            case "clean_disk": {
              const cfg = loadConfig();
              const result = await cleanDiskAction(cfg, db, {
                cleanWorktrees: req.payload?.clean_worktrees !== false,
                cleanUnavailableSimulators: req.payload?.clean_unavailable_simulators !== false,
                cleanOrphanDerivedData: req.payload?.clean_orphan_derived_data !== false,
                log,
              });
              sendResp(true, result);
              break;
            }
            case "enqueue_local_branch": {
              const cfg = resolveRepoSelector(loadConfig(), req.payload?.repo);
              const branch = String(req.payload?.branch || "");
              const preferredEngine =
                typeof req.payload?.engine === "string" ? req.payload.engine : null;
              const guidance =
                typeof req.payload?.guidance === "string" ? req.payload.guidance : null;
              const task = await enqueueLocalBranchAction(cfg, db, branch, {
                preferredEngine,
                guidance,
                log,
              });
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, { task }, undefined, snapshot);
              break;
            }
            case "create_issue": {
              const cfg = resolveRepoSelector(loadConfig(), req.payload?.repo);
              const title = String(req.payload?.title || "");
              const body = String(req.payload?.body || "");
              const labels = Array.isArray(req.payload?.labels)
                ? req.payload.labels.filter((l: unknown): l is string => typeof l === "string")
                : undefined;
              const enqueue = req.payload?.enqueue !== false;
              const implement = req.payload?.implement === true;
              const rawCli = typeof req.payload?.agent_cli === "string" ? req.payload.agent_cli.trim() : "";
              const agentCli: AgentCli | undefined =
                rawCli === "agy" || rawCli === "claude" || rawCli === "codex" ? rawCli : undefined;
              const note = typeof req.payload?.note === "string" ? req.payload.note : undefined;
              const result = await createIssueAction(
                cfg,
                db,
                { title, body, labels, enqueue, implement, agentCli, note, requestedBy: "operator" },
                log
              );
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "dispatch_adhoc": {
              const cfg = resolveRepoSelector(loadConfig(), req.payload?.repo);
              const title = String(req.payload?.title || "");
              const instructions = String(req.payload?.instructions || "");
              const engine =
                typeof req.payload?.engine === "string" && req.payload.engine.trim()
                  ? req.payload.engine.trim()
                  : typeof req.payload?.agent_cli === "string" && req.payload.agent_cli.trim()
                    ? req.payload.agent_cli.trim()
                    : undefined;
              const baseBranch =
                typeof req.payload?.base_branch === "string" ? req.payload.base_branch : undefined;
              const needSimulator = req.payload?.need_simulator === true;
              const imagePaths = Array.isArray(req.payload?.image_paths)
                ? req.payload.image_paths.filter(
                    (item: unknown): item is string => typeof item === "string" && item.trim().length > 0
                  )
                : undefined;
              const result = await dispatchAdhocTaskAction(
                cfg,
                db,
                { title, instructions, agentCli: engine, baseBranch, needSimulator, imagePaths },
                log
              );
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(
                true,
                {
                  ...result,
                  task_id: result.task.id,
                  branch_name: result.branch,
                  worktree_path: result.worktreePath,
                  tab_id: result.task.rex_window_id ?? result.task.rex_session_id ?? null,
                  simulator_udid: result.task.simulator_udid ?? null,
                  preview_port: db.getPreview(result.task.id)?.port ?? null,
                  status: result.task.status,
                },
                undefined,
                snapshot
              );
              break;
            }
            case "merge_local_task": {
              const cfg = loadConfig();
              const rawTaskId = req.payload?.task_id;
              const taskId = typeof rawTaskId === "string" ? rawTaskId.trim() : "";
              if (!taskId) {
                sendResp(false, undefined, "task_id is required");
                break;
              }
              const rawMethod =
                typeof req.payload?.method === "string" ? req.payload.method.trim().toLowerCase() : "";
              if (rawMethod && rawMethod !== "squash" && rawMethod !== "merge" && rawMethod !== "rebase") {
                sendResp(false, undefined, `Unsupported merge method: ${rawMethod}. Use squash, merge, or rebase`);
                break;
              }
              const method = (rawMethod || "squash") as "squash" | "merge" | "rebase";
              const message = typeof req.payload?.message === "string" ? req.payload.message : undefined;
              const deleteBranch =
                typeof req.payload?.delete_branch === "boolean" ? req.payload.delete_branch : undefined;
              const result = await mergeLocalTaskAction(cfg, db, taskId, {
                method,
                message,
                deleteBranch,
                log,
              });
              if (!result.merged) {
                sendResp(false, result, result.error, buildSnapshot());
                break;
              }
              await refreshRexSessions();
              const snapshot = broadcastSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "scan_comment_slop": {
              const cfg = loadConfig();
              const taskId = String(req.payload?.task_id || "");
              const result = await scanCommentSlopAction(cfg, db, taskId, log);
              const snapshot = broadcastSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "get_api_usage": {
              const cfg = loadConfig();
              sendResp(true, { report: buildApiUsageReport(db, cfg) });
              break;
            }
            case "get_task_api_usage": {
              const rawTaskId = req.payload?.task_id;
              const taskId = typeof rawTaskId === "string" ? rawTaskId.trim() : "";
              if (!taskId) {
                throw new Error("task_id is required");
              }
              sendResp(true, { usage: taskApiUsage(db, taskId) });
              break;
            }
            case "memory_list": {
              sendResp(true, { report: memoryReport(loadConfig(), db, Number(req.payload?.memory_id) || 0, paused) });
              break;
            }
            case "memory_undo": {
              const undo = undoMemoryBatch(db, Number(req.payload?.batch_id));
              curatingMemory?.abort();
              log(`Memory batch ${undo.batch_id} undone`);
              sendResp(true, { undo });
              break;
            }
            case "workbench_send": {
              const message = String(req.payload?.message || "").trim();
              const requestedId =
                typeof req.payload?.session_id === "string" && req.payload.session_id ? req.payload.session_id : null;
              const rawImages = req.payload?.images;
              const images = Array.isArray(rawImages)
                ? rawImages
                    .filter(
                      (image: unknown): image is { path: string; name?: unknown } =>
                        typeof image === "object" &&
                        image !== null &&
                        typeof (image as { path?: unknown }).path === "string"
                    )
                    .map((image) => ({
                      path: image.path,
                      ...(typeof image.name === "string" ? { name: image.name } : {}),
                    }))
                : [];
              const rawTaskIds = req.payload?.task_ids;
              const taskIds = Array.isArray(rawTaskIds)
                ? rawTaskIds.filter((id: unknown): id is string => typeof id === "string")
                : [];
              const rawProjectId = req.payload?.project_id;
              const projectId =
                typeof rawProjectId === "string" && rawProjectId.trim() ? rawProjectId.trim() : null;
              const sessionId = await sendWorkbenchMessage(workbenchHost, requestedId, {
                text: message,
                taskIds,
                projectId,
                images,
                answer: parseAnswer(req.payload?.answer),
                viewing: parseViewing(req.payload?.viewing),
                now: req.payload?.now === true,
              });
              sendResp(true, { session_id: sessionId }, undefined, buildSnapshot());
              break;
            }
            case "workbench_get_session": {
              const sessionId = String(req.payload?.session_id || "");
              sendResp(true, { session: getWorkbenchSession(readConfig() ?? lastValidConfig, db, sessionId) });
              break;
            }
            case "workbench_stop": {
              const sessionId = String(req.payload?.session_id || "");
              sendResp(true, { stopping: stopWorkbenchSession(sessionId) });
              break;
            }
            case "workbench_compact": {
              const sessionId = String(req.payload?.session_id || "");
              const focus = typeof req.payload?.focus === "string" ? req.payload.focus : undefined;
              const result = await compactWorkbenchSession(
                db,
                readConfig() ?? lastValidConfig,
                workbenchHost,
                sessionId,
                focus
              );
              sendResp(true, result, undefined, buildSnapshot());
              break;
            }
            case "workbench_archive":
            case "workbench_unarchive": {
              const sessionId = String(req.payload?.session_id || "");
              setWorkbenchSessionArchived(db, sessionId, req.action === "workbench_archive");
              const snapshot = broadcastSnapshot();
              sendResp(true, undefined, undefined, snapshot);
              break;
            }
            case "workbench_rename": {
              renameWorkbenchSession(db, String(req.payload?.session_id || ""), String(req.payload?.title || ""));
              const snapshot = broadcastSnapshot();
              sendResp(true, undefined, undefined, snapshot);
              break;
            }
            case "workbench_close_question": {
              closeWorkbenchQuestion(
                workbenchHost,
                String(req.payload?.session_id || ""),
                String(req.payload?.question_id || "")
              );
              sendResp(true, undefined, undefined, buildSnapshot());
              break;
            }
            case "workbench_confirm_action":
            case "workbench_cancel_action": {
              resolveWorkbenchAction(
                workbenchHost,
                String(req.payload?.session_id || ""),
                String(req.payload?.action_id || ""),
                req.action === "workbench_confirm_action"
              );
              sendResp(true, undefined, undefined, buildSnapshot());
              break;
            }
            case "settings_get": {
              const probeGitHub =
                typeof req.payload?.probe_github === "boolean" ? req.payload.probe_github : undefined;
              sendResp(
                true,
                await buildSettingsPayload(db, settingsServerInfo(), {
                  probeGitHub,
                  onProbeUpdated: broadcastSettingsUpdated,
                })
              );
              break;
            }
            case "settings_add_repos": {
              const { effects, result } = await addReposBatch(req.payload, log, db);
              scheduleConfigWatchCheck();
              syncPollingLifecycle(readConfig(), { triggerTickOnStart: !effects.tick });
              applySettingsEffects(effects);
              const snapshot = result.added.length > 0 ? broadcastSnapshot() : buildSnapshot();
              sendResp(true, result, undefined, snapshot);
              break;
            }
            case "settings_set":
            case "settings_upsert_provider":
            case "settings_remove_provider":
            case "settings_upsert_engine":
            case "settings_remove_engine":
            case "settings_create_simulator":
            case "settings_upsert_project":
            case "settings_remove_project":
            case "settings_upsert_repo":
            case "settings_remove_repo":
            case "settings_set_secret":
            case "subscription_logout": {
              if (req.payload?.archive_open_tasks === true) {
                const cfg = loadConfig();
                if (req.action === "settings_remove_repo") {
                  const key = typeof req.payload?.key === "string" ? req.payload.key.trim() : "";
                  if (findRepo(cfg, key)) {
                    await archiveOpenTasks(cfg, [key], `Repository ${key} removed`);
                  }
                } else if (req.action === "settings_remove_project") {
                  const projectId = typeof req.payload?.id === "string" ? req.payload.id.trim() : "";
                  const project = findProject(cfg, projectId);
                  if (project) {
                    await archiveOpenTasks(
                      cfg,
                      project.repos.map((repo) => repo.key),
                      `Project ${project.id} removed`
                    );
                  }
                }
              }
              const effects = await changeSettings(req.action, req.payload);
              syncPollingLifecycle(readConfig(), { triggerTickOnStart: !effects.tick });
              applySettingsEffects(effects);
              if (req.action === "settings_remove_project") {
                dropProjectDraft(typeof req.payload?.id === "string" ? req.payload.id.trim() : "");
              }
              const snapshot = broadcastSnapshot();
              sendResp(
                true,
                await buildSettingsPayload(db, settingsServerInfo(), {
                  awaitSimulatorCatalog: req.action === "settings_create_simulator",
                  originUpdate: effects.originUpdate,
                  onProbeUpdated: broadcastSettingsUpdated,
                }),
                undefined,
                snapshot
              );
              break;
            }
            case "subscription_login_start": {
              const subscription = typeof req.payload?.subscription === "string" ? req.payload.subscription.trim() : "";
              const flow = await startSubscriptionLogin(
                subscriptionLoginHost,
                subscription,
                req.payload?.activate === true
              );
              sendResp(true, flow, undefined, buildSnapshot());
              break;
            }
            case "subscription_use": {
              const subscription = typeof req.payload?.subscription === "string" ? req.payload.subscription.trim() : "";
              const outcome = activateSubscriptionChannel(subscription, log);
              broadcastSettingsUpdated();
              const snapshot = broadcastSnapshot();
              sendResp(true, outcome, undefined, snapshot);
              break;
            }
            case "subscription_login_respond": {
              sendResp(
                true,
                respondSubscriptionLogin(req.payload?.flow_id, req.payload?.prompt_id, req.payload?.value)
              );
              break;
            }
            case "subscription_login_cancel": {
              sendResp(true, cancelSubscriptionLogin(req.payload?.flow_id), undefined, buildSnapshot());
              break;
            }
            case "subscription_login_get": {
              sendResp(true, getSubscriptionLogin(req.payload?.flow_id));
              break;
            }
            case "provider_test": {
              const name = typeof req.payload?.name === "string" ? req.payload.name.trim() : "";
              const outcome = await testProviderChannel(loadConfig(), name);
              log(
                outcome.ok
                  ? `Tested API provider ${name}: works (${outcome.latency_ms} ms)`
                  : `Tested API provider ${name}: ${outcome.error}`
              );
              sendResp(true, outcome);
              break;
            }
            case "environment_check": {
              const environment = await runEnvironmentCheck(readConfig() ?? lastValidConfig);
              rememberSetupEnvironment(environment);
              broadcastSettingsUpdated();
              sendResp(true, environment);
              break;
            }
            case "get_project_document": {
              const cfg = loadConfig();
              const project = requireProject(cfg, req.payload?.project_id);
              try {
                ensureProjectInstructions(project);
              } catch (err) {
                log(
                  `Could not create the project document for ${project.id}: ${err instanceof Error ? err.message : String(err)}`
                );
              }
              sendResp(true, readProjectDocument(project));
              break;
            }
            case "set_project_document": {
              const cfg = loadConfig();
              const project = requireProject(cfg, req.payload?.project_id);
              const baseRevision =
                typeof req.payload?.base_revision === "string" ? req.payload.base_revision : null;
              const document = writeProjectInstructions(project, req.payload?.text as string, baseRevision);
              log(`Saved the project document of ${project.id} (${document.inline_chars} characters for agents)`);
              sendResp(true, document);
              break;
            }
            case "draft_project_document": {
              const cfg = loadConfig();
              const project = requireProject(cfg, req.payload?.project_id);
              const draft = startProjectDraft(projectDraftHost, cfg, project, {
                notes: req.payload?.notes,
                currentText: req.payload?.current_text,
              });
              sendResp(true, { draft });
              break;
            }
            case "get_project_document_draft": {
              const project = requireProject(loadConfig(), req.payload?.project_id);
              const jobId = typeof req.payload?.job_id === "string" && req.payload.job_id ? req.payload.job_id : undefined;
              sendResp(true, getProjectDraft(project.id, jobId));
              break;
            }
            case "stop_project_document_draft": {
              const project = requireProject(loadConfig(), req.payload?.project_id);
              const stopping = stopProjectDraft(project.id);
              if (!stopping) {
                broadcastSnapshot();
              }
              sendResp(true, { stopping });
              break;
            }
            case "dismiss_project_document_draft": {
              const project = requireProject(loadConfig(), req.payload?.project_id);
              const jobId = typeof req.payload?.job_id === "string" ? req.payload.job_id : "";
              sendResp(true, { dismissed: dismissProjectDraft(project.id, jobId) });
              break;
            }
            case "shutdown": {
              sendResp(true, { stopping: true });
              shutdown("K9 server stopped by user");
              break;
            }
            default: {
              sendResp(false, undefined, `Unknown action: ${String(req.action)}`);
            }
          }
        } catch (err) {
          sendResp(false, undefined, err instanceof Error ? err.message : String(err));
        }
      }
    });

    socket.on("close", () => {
      subscribers.delete(socket);
    });
    socket.on("error", () => {
      subscribers.delete(socket);
    });
  });

  const shutdown = (reason: string) => {
    if (shuttingDown) return;
    shuttingDown = true;
    log(`Shutting down: ${reason}`);

    if (intervalTimer) {
      clearInterval(intervalTimer);
      intervalTimer = null;
    }
    if (monitorTimer) {
      clearInterval(monitorTimer);
      monitorTimer = null;
    }
    if (autoMergeTimer) {
      clearInterval(autoMergeTimer);
      autoMergeTimer = null;
    }
    if (configWatchDebounce) {
      clearTimeout(configWatchDebounce);
      configWatchDebounce = null;
    }
    if (authWatchDebounce) {
      clearTimeout(authWatchDebounce);
      authWatchDebounce = null;
    }
    if (configWatcher) {
      try {
        configWatcher.close();
      } catch {}
      configWatcher = null;
    }
    if (cloudSlotsWatchDebounce) {
      clearTimeout(cloudSlotsWatchDebounce);
      cloudSlotsWatchDebounce = null;
    }
    if (cloudSlotsWatcher) {
      try {
        cloudSlotsWatcher.close();
      } catch {}
      cloudSlotsWatcher = null;
    }
    stopWorkbenchMonitor?.();
    stopWorkbenchMonitor = null;
    stopAllProjectDrafts();
    curatingMemory?.abort();
    stopInterrogationReruns();
    stopAllSubscriptionLogins();
    stopHubPublisher();
    if (webConsole) {
      webConsole.stop();
      webConsole = null;
    }
    webListeners.clear();

    const ev: IpcEvent = { type: "shutdown", message: reason };
    const encoded = `${JSON.stringify(ev)}\n`;
    for (const sock of subscribers) {
      try {
        sock.write(encoded);
        sock.end();
      } catch {}
    }
    subscribers.clear();

    server.close(() => {
      try {
        if (existsSync(SOCK_PATH)) unlinkSync(SOCK_PATH);
      } catch {}
      try {
        if (existsSync(PID_PATH)) unlinkSync(PID_PATH);
      } catch {}
      void state.close().finally(() => process.exit(0));
    });

    setTimeout(() => {
      try {
        if (existsSync(SOCK_PATH)) unlinkSync(SOCK_PATH);
      } catch {}
      try {
        if (existsSync(PID_PATH)) unlinkSync(PID_PATH);
      } catch {}
      process.exit(0);
    }, 4000).unref();
  };

  process.on("SIGTERM", () => shutdown("Received SIGTERM"));
  process.on("SIGINT", () => shutdown("Received SIGINT"));

  const stopHubPublisher = startHubPublisher(db, readConfig, log);

  const startEmbeddedWebConsole = (cfg: K9Config) => {
    if (webConsole) return;
    const envEnabled = process.env.K9_WEB_ENABLED === "1" || process.env.K9_WEB_ENABLED === "true";
    if (!cfg.web.enabled && !envEnabled) {
      return;
    }
    const host = (process.env.K9_WEB_HOST || "").trim() || cfg.web.host;
    const rawEnvPort = process.env.K9_WEB_PORT ? Number(process.env.K9_WEB_PORT) : Number.NaN;
    const port =
      Number.isInteger(rawEnvPort) && rawEnvPort >= 0 && rawEnvPort <= 65535
        ? rawEnvPort
        : cfg.web.port;
    try {
      webConsole = startWebConsoleServer(
        {
          demoMode: DEMO_MODE,
          runsDir: RUNS_DIR,
          getSnapshot: async () => buildSnapshot(),
          subscribe: (listener) => {
            webListeners.add(listener);
            return () => {
              webListeners.delete(listener);
            };
          },
          request: async (action, payload) => {
            const res = await sendIpcRequest(action, payload, 60000);
            return {
              ok: res.ok === true,
              data: res.data,
              error: res.error,
              snapshot: res.snapshot,
            };
          },
        },
        { host, port, log }
      );
    } catch (err) {
      log(`Web Console failed to start on ${host}:${port}: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  server.listen(SOCK_PATH, async () => {
    let bootCfg: K9Config | null = null;
    if (!DEMO_MODE) {
      log(`K9 server started (pid=${process.pid}, socket=${SOCK_PATH})`);
      bootCfg = readConfig();
      warmSettingsCaches(broadcastSettingsUpdated, {
        includeGitHub: Boolean(bootCfg && hasAnyGitHubSyncRepo(bootCfg)),
      });
    }
    startEmbeddedWebConsole(bootCfg ?? readConfig() ?? lastValidConfig);
    try {
      if (bootCfg) {
        runPendingBackfill(bootCfg);
        startupPending = false;
        void checkInterrogateReports();
        await syncSimulatorPool(bootCfg, db);
        refreshDecisionBriefs(bootCfg, db, true);
      }
      await refreshRexSessions();
      broadcastSnapshot();
    } catch (err) {
      log(`Initial simulator discovery error: ${err instanceof Error ? err.message : String(err)}`);
    }

    if (DEMO_MODE) {
      pollIntervalEffectiveSeconds = (readConfig() ?? lastValidConfig).poll_interval_seconds;
      intervalTimer = setInterval(() => {
        void executeTick(false);
      }, pollIntervalEffectiveSeconds * 1000);
      return;
    }

    onConfigRecovered = (cfg) => {
      runPendingBackfill(cfg);
      if (!startupPending) return;
      startupPending = false;
      void checkInterrogateReports();
      syncPollingLifecycle(cfg, { triggerTickOnStart: true });
      void (async () => {
        await syncSimulatorPool(cfg, db);
        refreshDecisionBriefs(cfg, db, true);
        await refreshRexSessions();
        broadcastSnapshot();
      })().catch((err) => {
        log(`Startup after config recovery error: ${err instanceof Error ? err.message : String(err)}`);
      });
    };

    const currentCfg = readConfig();
    pollIntervalEffectiveSeconds = (currentCfg ?? lastValidConfig).poll_interval_seconds;
    syncPollingLifecycle(currentCfg, { initial: true, triggerTickOnStart: true });
    startConfigWatcher();
    startCloudSlotsWatcher();
  });
}
