import { spawn } from "node:child_process";
import { closeSync, existsSync, mkdirSync, openSync, readFileSync } from "node:fs";
import { connect } from "node:net";
import { join } from "node:path";
import { PREVIEW_PORT_TOKEN } from "./config";
import type { K9Database } from "./db";
import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import { RUNTIME_DIR } from "./paths";
import { tryScopeConfigForTask } from "./projects";
import type { K9Config, RepoScopedConfig, WebPreviewRecord, WebPreviewSnapshot } from "./types";

type LogFn = (message: string) => void;

const PREVIEW_PORT_BASE = 4310;
const PREVIEW_PORT_END = 4410;
const READY_TIMEOUT_MS = 180_000;
const READY_POLL_MS = 500;
const STOP_GRACE_MS = 3000;
const PREVIEW_LOG_DIR = join(RUNTIME_DIR, "previews");

const watchers = new Set<string>();

export function previewUrl(port: number): string {
  return `http://localhost:${port}`;
}

export function previewLogPath(taskId: string): string {
  return join(PREVIEW_LOG_DIR, `${taskId}.log`);
}

export function renderPreviewCommand(template: string, port: number): string {
  return template.replaceAll(PREVIEW_PORT_TOKEN, String(port));
}

export function previewSnapshots(db: K9Database): WebPreviewSnapshot[] {
  return db.listPreviews().map((record) => ({
    ...record,
    url: previewUrl(record.port),
    log_path: previewLogPath(record.task_id),
  }));
}

export function readPreviewLogTail(taskId: string, lines = 20): string {
  const path = previewLogPath(taskId);
  if (!existsSync(path)) {
    return "";
  }
  return readFileSync(path, "utf8")
    .split("\n")
    .map((line) => line.trimEnd())
    .filter(Boolean)
    .slice(-lines)
    .join("\n");
}

function processAlive(pid: number | null): boolean {
  if (!pid) {
    return false;
  }
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return (error as NodeJS.ErrnoException).code === "EPERM";
  }
}

function answersOn(host: string, port: number): Promise<boolean> {
  return new Promise((resolve) => {
    const socket = connect({ host, port });
    const finish = (answered: boolean) => {
      socket.removeAllListeners();
      socket.destroy();
      resolve(answered);
    };
    socket.setTimeout(400, () => finish(false));
    socket.once("connect", () => finish(true));
    socket.once("error", () => finish(false));
  });
}

async function portAnswers(port: number): Promise<boolean> {
  const results = await Promise.all([answersOn("127.0.0.1", port), answersOn("::1", port)]);
  return results.some(Boolean);
}

function signalGroup(pid: number, signal: NodeJS.Signals): void {
  try {
    process.kill(-pid, signal);
  } catch {
    try {
      process.kill(pid, signal);
    } catch {}
  }
}

async function stopProcess(pid: number | null): Promise<void> {
  if (!pid || !processAlive(pid)) {
    return;
  }
  signalGroup(pid, "SIGTERM");
  const deadline = Date.now() + STOP_GRACE_MS;
  while (Date.now() < deadline && processAlive(pid)) {
    await Bun.sleep(100);
  }
  if (processAlive(pid)) {
    signalGroup(pid, "SIGKILL");
  }
}

export async function leasePreviewPort(db: K9Database, taskId: string): Promise<WebPreviewRecord> {
  const existing = db.getPreview(taskId);
  if (existing) {
    return existing;
  }
  const taken = new Set(db.listPreviews().map((record) => record.port));
  for (let port = PREVIEW_PORT_BASE; port < PREVIEW_PORT_END; port += 1) {
    if (taken.has(port) || (await portAnswers(port))) {
      continue;
    }
    const inserted = db.insertPreview(taskId, port);
    if (inserted) {
      return inserted;
    }
    const raced = db.getPreview(taskId);
    if (raced) {
      return raced;
    }
  }
  throw new Error(`No free preview port between ${PREVIEW_PORT_BASE} and ${PREVIEW_PORT_END - 1}`);
}

export function previewPromptVars(config: RepoScopedConfig, record: WebPreviewRecord): Record<string, string> {
  const template = config.current_repo.preview_command;
  return {
    PREVIEW_PORT: String(record.port),
    PREVIEW_URL: previewUrl(record.port),
    PREVIEW_COMMAND: template ? renderPreviewCommand(template, record.port) : "(none)",
  };
}

function scopeForPreview(cfg: K9Config, db: K9Database, taskId: string) {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  const config = tryScopeConfigForTask(cfg, task);
  if (!config) {
    throw new Error(`Repository "${task.repo_key ?? "(none)"}" of ${taskId} is not configured`);
  }
  if (config.platform !== "web") {
    throw new Error(`${taskId} belongs to ${config.repo_key}, which is not a web repository`);
  }
  return { task, config };
}

export async function startPreview(
  cfg: K9Config,
  db: K9Database,
  taskId: string,
  log: LogFn,
  onChange: () => void
): Promise<WebPreviewRecord> {
  if (DEMO_MODE) {
    throw new Error(demoUnavailableMessage("previews"));
  }
  const { task, config } = scopeForPreview(cfg, db, taskId);
  const template = config.current_repo.preview_command;
  if (!template) {
    throw new Error(
      `Repository "${config.repo_key}" has no preview command. Set one in Settings › Projects, or add preview_command to [projects.${config.project.id}.repos.${config.repo_key}] in config.toml`
    );
  }
  if (!task.worktree_path || !existsSync(task.worktree_path)) {
    throw new Error(`${taskId} has no worktree yet. Run the task first`);
  }
  const lease = await leasePreviewPort(db, taskId);
  await stopProcess(lease.pid);
  if (await portAnswers(lease.port)) {
    db.updatePreview(taskId, {
      status: "failed",
      pid: null,
      error: `Port ${lease.port} is in use by another process`,
    });
    onChange();
    throw new Error(`Port ${lease.port} of ${taskId} is in use by another process. Stop it, then start the preview again`);
  }

  const command = renderPreviewCommand(template, lease.port);
  mkdirSync(PREVIEW_LOG_DIR, { recursive: true });
  const logFd = openSync(previewLogPath(taskId), "w");
  let pid: number | undefined;
  try {
    const child = spawn("/bin/sh", ["-c", command], {
      cwd: task.worktree_path,
      detached: true,
      stdio: ["ignore", logFd, logFd],
      env: { ...process.env, PORT: String(lease.port) },
    });
    child.unref();
    pid = child.pid;
  } finally {
    closeSync(logFd);
  }
  if (!pid) {
    db.updatePreview(taskId, { status: "failed", pid: null, command, error: "The preview command could not be started" });
    onChange();
    throw new Error(`The preview command of ${taskId} could not be started`);
  }

  const record = db.updatePreview(taskId, {
    status: "starting",
    pid,
    command,
    error: null,
    started_at: new Date().toISOString(),
  })!;
  log(`Starting preview for ${taskId} on ${previewUrl(lease.port)} (${command})`);
  onChange();
  watchUntilReady(db, taskId, pid, lease.port, log, onChange);
  return record;
}

function watchUntilReady(
  db: K9Database,
  taskId: string,
  pid: number,
  port: number,
  log: LogFn,
  onChange: () => void
): void {
  const key = `${taskId}:${pid}`;
  if (watchers.has(key)) {
    return;
  }
  watchers.add(key);
  const deadline = Date.now() + READY_TIMEOUT_MS;
  const stillCurrent = () => {
    const current = db.getPreview(taskId);
    return current?.pid === pid && current.status === "starting";
  };
  void (async () => {
    try {
      while (stillCurrent()) {
        if (!processAlive(pid)) {
          const tail = readPreviewLogTail(taskId, 5);
          db.updatePreview(taskId, {
            status: "failed",
            pid: null,
            error: `The preview command exited before port ${port} answered${tail ? `: ${tail}` : ""}`,
          });
          log(`Preview for ${taskId} exited before port ${port} answered`);
          onChange();
          return;
        }
        if (await portAnswers(port)) {
          if (stillCurrent()) {
            db.updatePreview(taskId, { status: "running", error: null });
            log(`Preview for ${taskId} is running on ${previewUrl(port)}`);
            onChange();
          }
          return;
        }
        if (Date.now() > deadline) {
          await stopProcess(pid);
          db.updatePreview(taskId, {
            status: "failed",
            pid: null,
            error: `Port ${port} did not answer within ${READY_TIMEOUT_MS / 1000} s`,
          });
          log(`Preview for ${taskId} did not answer on port ${port} in time`);
          onChange();
          return;
        }
        await Bun.sleep(READY_POLL_MS);
      }
    } finally {
      watchers.delete(key);
    }
  })();
}

export async function stopPreview(db: K9Database, taskId: string, log: LogFn): Promise<WebPreviewRecord | null> {
  const record = db.getPreview(taskId);
  if (!record) {
    return null;
  }
  await stopProcess(record.pid);
  if (record.status !== "stopped") {
    log(`Stopped preview for ${taskId}`);
  }
  return db.updatePreview(taskId, { status: "stopped", pid: null, error: null });
}

export async function releasePreview(db: K9Database, taskId: string, log: LogFn): Promise<void> {
  if (!db.getPreview(taskId)) {
    return;
  }
  await stopPreview(db, taskId, log);
  db.deletePreview(taskId);
}

export function reconcilePreviews(db: K9Database, log: LogFn, onChange: () => void): boolean {
  let changed = false;
  for (const record of db.listPreviews()) {
    if (record.status !== "starting" && record.status !== "running") {
      continue;
    }
    if (!processAlive(record.pid)) {
      db.updatePreview(record.task_id, {
        status: record.status === "running" ? "stopped" : "failed",
        pid: null,
        error: record.status === "running" ? null : "The preview command exited before its port answered",
      });
      log(`Preview for ${record.task_id} is no longer running`);
      changed = true;
    } else if (record.status === "starting" && record.pid) {
      watchUntilReady(db, record.task_id, record.pid, record.port, log, onChange);
    }
  }
  return changed;
}
