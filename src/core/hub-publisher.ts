import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { randomUUID } from "node:crypto";
import { join } from "node:path";
import type { K9Database } from "./db";
import { DEMO_MODE } from "./demo";
import {
  HUB_MAX_FILE_BYTES,
  HUB_MAX_FILES,
  HubError,
  finishHubRun,
  hubAccess,
  hubText,
  openHubRun,
  updateHubRun,
  uploadHubFile,
  type HubAccess,
  type HubOutcome,
} from "./hub";
import { getRunHistoryDir } from "./prompts";
import type { K9Config, RunKind, RunRecord } from "./types";

const PUBLISH_INTERVAL_MS = 10_000;
const MAX_BACKOFF_MS = 300_000;
const CONTACT_MS = 180_000;
const KEEP_TRYING_FILES_MS = 86_400_000;
const STATE_META = "hub_publisher";

const RUN_KIND_LABEL: Record<RunKind, string> = {
  default: "Task Run",
  followup: "Follow-up",
  threads: "Review Threads",
  verify: "Independent Verification",
  interrogate: "Adversarial Review",
  fix_ci: "CI Fix",
  resolve_conflicts: "Conflict Resolution",
  implement: "Implementation",
  eval_test: "Evaluation Test",
};

type Verdict = Pick<HubOutcome, "label" | "tone">;

const DONE: Verdict = { label: "Done", tone: "green" };
const NO_VERDICT: Verdict = { label: "No Verdict", tone: "grey" };
const VERDICTS: Partial<Record<RunKind, Record<string, Verdict>>> = {
  verify: {
    PASS: { label: "Verified", tone: "green" },
    "PASS+NOTES": { label: "Verified with Notes", tone: "green" },
    FAIL: { label: "Verification Failed", tone: "red" },
  },
  interrogate: {
    PASS: { label: "No Findings", tone: "green" },
    "PASS+NOTES": { label: "Minor Findings", tone: "green" },
    FAIL: { label: "Blocking Findings", tone: "red" },
  },
};
const RESULTS: Record<string, Verdict> = {
  failed: { label: "Failed", tone: "red" },
  security_blocked: { label: "Security Risk", tone: "red" },
  close_recommended: { label: "Close Recommended", tone: "grey" },
  needs_info: { label: "Needs Info", tone: "grey" },
};

interface PublisherState {
  url: string;
  seed: string;
  since: string;
  done: number[];
  open: Record<string, string>;
  shots: number[];
}

interface Sent {
  signature: string;
  at: number;
}

function resultOf(run: RunRecord): { status?: unknown; summary?: unknown } {
  try {
    return (JSON.parse(run.result_json ?? "null") as { status?: unknown; summary?: unknown } | null) ?? {};
  } catch {
    return {};
  }
}

function verdictOf(run: RunRecord): Verdict {
  if (run.status === "cancelled") {
    return { label: "Stopped", tone: "grey" };
  }
  if (run.status === "failed") {
    return RESULTS.failed;
  }
  const verdicts = VERDICTS[run.kind];
  if (verdicts) {
    return verdicts[run.verdict ?? ""] ?? NO_VERDICT;
  }
  return RESULTS[String(resultOf(run).status)] ?? DONE;
}

function readState(db: K9Database): PublisherState | null {
  try {
    return JSON.parse(db.getMeta(STATE_META) || "null") as PublisherState | null;
  } catch {
    return null;
  }
}

function screenshotsOf(run: RunRecord): string[] {
  const dir = getRunHistoryDir(run.task_id, run.id, run.kind);
  return existsSync(dir)
    ? readdirSync(dir)
        .filter((name) => /\.(png|jpe?g)$/i.test(name))
        .sort()
        .slice(0, HUB_MAX_FILES)
        .map((name) => join(dir, name))
    : [];
}

const message = (err: unknown) => (err instanceof Error ? err.message : String(err));
const backoff = (failures: number) => Date.now() + Math.min(MAX_BACKOFF_MS, PUBLISH_INTERVAL_MS * 2 ** failures);

export function startHubPublisher(db: K9Database, readConfig: () => K9Config | null, log: (line: string) => void): () => void {
  if (DEMO_MODE) {
    return () => {};
  }
  let state = readState(db);
  const sent = new Map<number, Sent>();
  const stored = new Set<string>();
  const runs = { busy: false, failures: 0, retryAt: 0 };
  const files = { busy: false, failures: 0, retryAt: 0 };
  let stopped = false;

  const save = () => db.setMeta(STATE_META, state ? JSON.stringify(state) : "");
  const hubId = (current: PublisherState, runId: number) => `${current.seed}${runId.toString(36)}`;

  const settle = (current: PublisherState, runId: number) => {
    sent.delete(runId);
    delete current.open[runId];
    current.done.push(runId);
    const started = db.listRunsStartedAfter(current.since);
    const firstOpen = started.findIndex((run) => !current.done.includes(run.id));
    const settled = firstOpen < 0 ? started : started.slice(0, firstOpen).filter((run) => run.started_at !== started[firstOpen].started_at);
    current.since = settled.at(-1)?.started_at ?? current.since;
    current.done = db.listRunsStartedAfter(current.since).map((run) => run.id).filter((id) => current.done.includes(id));
    save();
  };

  const stopReporting = async (config: K9Config) => {
    if (!state) {
      return;
    }
    const current = state;
    const hub = hubAccess(config);
    state = null;
    save();
    sent.clear();
    for (const runId of hub ? Object.keys(current.open) : []) {
      await finishHubRun(hub!, hubId(current, Number(runId)), { label: "No Longer Reported", tone: "grey" }).catch(() => {});
    }
  };

  const publish = async (hub: HubAccess, config: K9Config, current: PublisherState, run: RunRecord) => {
    const id = hubId(current, run.id);
    const task = db.getTask(run.task_id);
    const text = (value: string) => hubText(config, value, [task?.worktree_path ?? ""]);
    if (!sent.has(run.id)) {
      const machine = current.open[run.id] ?? hub.machine;
      await openHubRun({ ...hub, machine }, id, {
        title: text(task?.title ?? run.task_id),
        repo: task?.repo_key,
        task: run.task_id,
        kind: RUN_KIND_LABEL[run.kind],
        branch: task?.head_ref_name ?? task?.branch_name,
        commit: run.head_sha ?? task?.head_sha,
        ...(run.started_at ? { started_at: Date.parse(run.started_at) } : {}),
      });
      current.open[run.id] = machine;
      save();
      sent.set(run.id, { signature: "", at: 0 });
    }
    if (run.finished_at) {
      const { summary } = resultOf(run);
      await finishHubRun(hub, id, {
        ...verdictOf(run),
        summary: typeof summary === "string" ? text(summary) : null,
        finished_at: Date.parse(run.finished_at),
      });
      if (config.hub?.screenshots && screenshotsOf(run).length) {
        current.shots.push(run.id);
      }
      settle(current, run.id);
      return;
    }
    const update =
      run.status === "pending"
        ? { step: "Waiting to continue" }
        : { percent: task?.progress_percent ?? null, step: task?.progress_step ? text(task.progress_step) : null };
    const signature = JSON.stringify(update);
    const last = sent.get(run.id)!;
    if (signature !== last.signature || Date.now() - last.at >= CONTACT_MS) {
      await updateHubRun(hub, id, update).catch((err: unknown) => {
        if (!(err instanceof HubError && err.refused && err.status === 429)) {
          throw err;
        }
      });
      sent.set(run.id, { signature, at: Date.now() });
    }
  };

  const publishRuns = async (config: K9Config) => {
    if (!config.hub?.runs) {
      await stopReporting(config);
      return;
    }
    const hub = hubAccess(config);
    if (!hub) {
      return;
    }
    if (!state) {
      state = {
        url: hub.url,
        seed: randomUUID().replaceAll("-", "").slice(0, 16),
        since: new Date().toISOString(),
        done: [],
        open: {},
        shots: [],
      };
      save();
    }
    if (state.url !== hub.url) {
      state.url = hub.url;
      sent.clear();
      save();
    }
    const current = state;
    const started = db.listRunsStartedAfter(current.since).filter((run) => run.status !== "pending" && !current.done.includes(run.id));
    const requeued = Object.keys(current.open)
      .filter((id) => !started.some((run) => run.id === Number(id)))
      .map((id) => db.getRun(Number(id)))
      .filter((run) => run !== null);
    let failure: HubError | null = null;
    for (const run of [...requeued, ...started]) {
      if (stopped) {
        return;
      }
      try {
        await publish(hub, config, current, run);
      } catch (err) {
        if (!(err instanceof HubError)) {
          throw err;
        }
        if (err.refused) {
          log(`Hub refused run ${run.id} of ${run.task_id}: ${err.message}`);
          settle(current, run.id);
          continue;
        }
        failure ??= err;
        if (err.status === null || err.status === 401) {
          break;
        }
      }
    }
    if (failure) {
      throw failure;
    }
  };

  const uploadScreenshots = async (hub: HubAccess, current: PublisherState, run: RunRecord) => {
    for (const path of screenshotsOf(run)) {
      if (stopped) {
        return;
      }
      if (stored.has(path) || statSync(path).size > HUB_MAX_FILE_BYTES) {
        continue;
      }
      const name = path.slice(path.lastIndexOf("/") + 1);
      try {
        await uploadHubFile(
          hub,
          hubId(current, run.id),
          name.replace(/[^A-Za-z0-9._-]/g, "-").replace(/^[^A-Za-z0-9]+/, "").slice(-120),
          new Uint8Array(readFileSync(path))
        );
      } catch (err) {
        if (!(err instanceof HubError && err.refused)) {
          throw err;
        }
        log(`Hub refused ${name} of ${run.task_id}: ${err.message}`);
      }
      stored.add(path);
    }
  };

  const publishScreenshots = async (config: K9Config) => {
    const current = state;
    if (!current?.shots.length) {
      return;
    }
    if (!config.hub?.screenshots) {
      current.shots = [];
      save();
      return;
    }
    const hub = hubAccess(config);
    if (!hub) {
      return;
    }
    let failure: unknown = null;
    for (const runId of [...current.shots]) {
      const run = db.getRun(runId);
      try {
        if (run) {
          await uploadScreenshots(hub, current, run);
        }
      } catch (err) {
        failure ??= err;
        if (Date.now() - Date.parse(run?.finished_at ?? "") < KEEP_TRYING_FILES_MS) {
          continue;
        }
        log(`Gave up on the screenshots of run ${runId}: ${message(err)}`);
      }
      if (stopped) {
        return;
      }
      current.shots = current.shots.filter((id) => id !== runId);
      save();
    }
    if (failure) {
      throw failure;
    }
  };

  const attempt = async (lane: typeof runs, what: string, work: (config: K9Config) => Promise<void>) => {
    const config = readConfig();
    if (!config || lane.busy || stopped || Date.now() < lane.retryAt) {
      return;
    }
    lane.busy = true;
    try {
      await work(config);
      if (lane.failures > 0) {
        log(`Reporting ${what} to the hub works again`);
      }
      lane.failures = 0;
    } catch (err) {
      if (lane.failures === 0) {
        log(`Could not report ${what} to the hub, retrying: ${message(err)}`);
      }
      lane.failures += 1;
      lane.retryAt = backoff(lane.failures);
    } finally {
      lane.busy = false;
    }
  };

  const tick = async () => {
    await attempt(runs, "runs", publishRuns);
    await attempt(files, "screenshots", publishScreenshots);
  };

  void tick();
  const timer = setInterval(tick, PUBLISH_INTERVAL_MS);

  return () => {
    stopped = true;
    clearInterval(timer);
  };
}
