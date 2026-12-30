import { dropCliStatusLine } from "./cli-screen";
import type { K9Database } from "./db";
import {
  captureRexBlock,
  clearLiveRexBinding,
  closeRexTaskTab,
  inspectRexSession,
  listRexSessionsResult,
  type RexInspectedSession,
} from "./rex";
import type { K9Config, TaskRecord, TaskStatus } from "./types";

const SWEEP_INTERVAL_MS = 60_000;
const BUSY_STATUSES: TaskStatus[] = ["queued", "triaging", "running", "awaiting_input"];

interface TabWatch {
  windowId: string;
  hash: string;
  since: number;
}

const watches = new Map<string, TabWatch>();
let lastSweepMs = 0;

function finishedTab(task: TaskRecord): { sessionId: string; windowId: string } | null {
  if (!task.rex_session_id || !task.rex_window_id || BUSY_STATUSES.includes(task.status)) {
    return null;
  }
  return { sessionId: task.rex_session_id, windowId: task.rex_window_id };
}

function forgetTab(db: K9Database, taskId: string, windowId: string): boolean {
  const current = db.getTask(taskId);
  if (!current || current.rex_window_id !== windowId || !finishedTab(current)) {
    return false;
  }
  db.updateTask(taskId, { rex_session_id: null, rex_window_id: null, rex_session_label: null });
  clearLiveRexBinding(taskId, windowId);
  watches.delete(taskId);
  return true;
}

export async function closeIdleFinishedTabs(
  config: K9Config,
  db: K9Database,
  log: (message: string) => void
): Promise<boolean> {
  if (Date.now() - lastSweepMs < SWEEP_INTERVAL_MS) {
    return false;
  }
  lastSweepMs = Date.now();
  const tasks = db.listTasks(true).filter((task) => finishedTab(task) !== null);
  const watched = new Set(tasks.map((task) => task.id));
  for (const taskId of watches.keys()) {
    if (!watched.has(taskId)) {
      watches.delete(taskId);
    }
  }
  if (tasks.length === 0) {
    return false;
  }
  const listed = await listRexSessionsResult();
  if (!listed.ok) {
    return false;
  }

  const idleLimitMs = config.finished_tab_close_minutes * 60_000;
  const inspections = new Map<string, Promise<RexInspectedSession | null>>();
  let changed = false;
  for (const task of tasks) {
    const { sessionId, windowId } = finishedTab(task)!;
    let inspected: RexInspectedSession | null = null;
    if (listed.sessions.some((session) => session.session_id === sessionId || session.label === sessionId)) {
      if (!inspections.has(sessionId)) {
        inspections.set(sessionId, inspectRexSession(sessionId));
      }
      inspected = await inspections.get(sessionId)!;
      if (!inspected) {
        continue;
      }
    }
    const window = inspected?.windows.find((candidate) => candidate.window_id === windowId);
    if (!inspected || !window) {
      changed = forgetTab(db, task.id, windowId) || changed;
      continue;
    }
    if (!window.focused_block_id) {
      continue;
    }
    const screen = await captureRexBlock(inspected.session_id, window.focused_block_id);
    if (screen === null) {
      continue;
    }
    const hash = String(Bun.hash(dropCliStatusLine(screen)));
    const watch = watches.get(task.id);
    if (!watch || watch.windowId !== windowId || watch.hash !== hash) {
      watches.set(task.id, { windowId, hash, since: Date.now() });
      continue;
    }
    if (Date.now() - watch.since < idleLimitMs) {
      continue;
    }
    const current = db.getTask(task.id);
    if (!current || current.rex_window_id !== windowId || !finishedTab(current)) {
      continue;
    }
    if (!(await closeRexTaskTab(sessionId, windowId, null))) {
      log(`Could not close idle Rex tab "${task.rex_session_label || windowId}" for ${task.id}`);
      continue;
    }
    forgetTab(db, task.id, windowId);
    changed = true;
    log(
      `Closed Rex tab "${task.rex_session_label || windowId}" for ${task.id} after ${config.finished_tab_close_minutes}m idle (${task.status})`
    );
  }
  return changed;
}
