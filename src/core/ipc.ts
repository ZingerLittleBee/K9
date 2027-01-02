import { closeSync, existsSync, openSync, readFileSync, unlinkSync } from "node:fs";
import net from "node:net";
import { join } from "node:path";
import { ensureK9Home } from "./config";
import { EXECUTABLE_PATH, LOG_PATH, PID_PATH, RUNTIME_DIR, SOCK_PATH, SOURCE_ROOT } from "./paths";
import type { IpcEvent, IpcRequest, ServerSnapshot } from "./types";

function makeId(): string {
  return `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
}

export class NdjsonLineBuffer {
  private chunks: Buffer[] = [];

  push(chunk: Buffer | string): string[] {
    const buf = typeof chunk === "string" ? Buffer.from(chunk, "utf8") : chunk;
    if (buf.length === 0) return [];
    const firstNewline = buf.indexOf(0x0a);
    if (firstNewline === -1) {
      this.chunks.push(buf);
      return [];
    }
    const lines: string[] = [];
    let start = 0;
    let nl = firstNewline;
    if (this.chunks.length > 0) {
      this.chunks.push(buf.subarray(0, nl));
      lines.push(Buffer.concat(this.chunks).toString("utf8"));
      this.chunks = [];
      start = nl + 1;
      nl = buf.indexOf(0x0a, start);
    }
    while (nl !== -1) {
      lines.push(buf.subarray(start, nl).toString("utf8"));
      start = nl + 1;
      nl = buf.indexOf(0x0a, start);
    }
    if (start < buf.length) {
      this.chunks.push(buf.subarray(start));
    }
    return lines;
  }
}

export function sendIpcRequest(
  action: IpcRequest["action"],
  payload?: Record<string, unknown>,
  timeoutMs = 15000
): Promise<IpcEvent> {
  return new Promise((resolve, reject) => {
    if (!existsSync(SOCK_PATH)) {
      reject(new Error("K9 server is not running"));
      return;
    }

    const reqId = makeId();
    const socket = net.createConnection(SOCK_PATH);
    const lineBuffer = new NdjsonLineBuffer();
    let settled = false;

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        socket.destroy();
        reject(new Error(`IPC request "${action}" timed out`));
      }
    }, timeoutMs);

    socket.on("connect", () => {
      const req: IpcRequest = { id: reqId, action, payload };
      socket.write(`${JSON.stringify(req)}\n`);
    });

    socket.on("data", (chunk) => {
      for (const line of lineBuffer.push(chunk)) {
        if (!line.trim()) continue;
        try {
          const ev = JSON.parse(line) as IpcEvent;
          if (ev.type === "response" && ev.id === reqId) {
            settled = true;
            clearTimeout(timer);
            socket.end();
            resolve(ev);
            return;
          }
        } catch {}
      }
    });

    socket.on("error", (err) => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(err);
      }
    });

    socket.on("close", () => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(new Error("Connection closed before response"));
      }
    });
  });
}

export async function isServerAlive(): Promise<boolean> {
  try {
    const res = await sendIpcRequest("ping", undefined, 1500);
    return res.ok === true;
  } catch {
    return false;
  }
}

export async function getServerStatus(): Promise<ServerSnapshot | null> {
  try {
    const res = await sendIpcRequest("status", undefined, 3000);
    if (res.ok && res.snapshot) {
      return res.snapshot;
    }
    return null;
  } catch {
    return null;
  }
}

const START_WAIT_MS = 45_000;

export async function startServerDetached(
  extraEnv?: Record<string, string>
): Promise<{ pid: number; alreadyRunning: boolean }> {
  ensureK9Home();
  if (await isServerAlive()) {
    const pid = existsSync(PID_PATH) ? Number(readFileSync(PID_PATH, "utf8").trim()) : 0;
    return { pid, alreadyRunning: true };
  }

  const starting = startingServerPid();
  let proc: ReturnType<typeof Bun.spawn> | null = null;
  if (starting === null) {
    if (existsSync(SOCK_PATH)) {
      try {
        unlinkSync(SOCK_PATH);
      } catch {}
    }
    const command = SOURCE_ROOT
      ? [process.execPath, join(SOURCE_ROOT, "src", "cli.ts"), "server", "__run"]
      : [EXECUTABLE_PATH, "server", "__run"];
    const logFd = openSync(LOG_PATH, "a");
    try {
      proc = Bun.spawn(command, {
        cwd: SOURCE_ROOT ?? RUNTIME_DIR,
        env: extraEnv ? { ...process.env, ...extraEnv } : process.env,
        stdin: "ignore",
        stdout: logFd,
        stderr: logFd,
        detached: true,
      });
      proc.unref();
    } finally {
      try {
        closeSync(logFd);
      } catch {}
    }
  }

  const deadline = Date.now() + START_WAIT_MS;
  while (Date.now() < deadline) {
    if (await isServerAlive()) {
      const pid = existsSync(PID_PATH) ? Number(readFileSync(PID_PATH, "utf8").trim()) : (proc?.pid ?? starting ?? 0);
      return { pid, alreadyRunning: false };
    }
    if (proc ? proc.exitCode !== null : !isK9ServerProcess(starting!)) {
      throw new Error(`K9 server exited during startup${proc ? ` (exit code ${proc.exitCode})` : ""}. Check logs at ${LOG_PATH}`);
    }
    await Bun.sleep(120);
  }

  throw new Error(`The K9 server is still starting after ${START_WAIT_MS / 1000} s, it may be waiting for its tasks. Check logs at ${LOG_PATH}`);
}

export function startingServerPid(): number | null {
  try {
    const pid = Number(readFileSync(PID_PATH, "utf8").trim());
    return pid > 0 && pid !== process.pid && isK9ServerProcess(pid) ? pid : null;
  } catch {
    return null;
  }
}

function isK9ServerProcess(pid: number): boolean {
  const ps = Bun.spawnSync(["ps", "-p", String(pid), "-o", "command="], {
    stdin: "ignore",
    stdout: "pipe",
    stderr: "ignore",
  });
  return ps.exitCode === 0 && ps.stdout.toString().includes("server __run");
}

export async function stopServer(): Promise<boolean> {
  if (await isServerAlive()) {
    try {
      await sendIpcRequest("shutdown", undefined, 5000);
    } catch {}
    const deadline = Date.now() + 4000;
    while (Date.now() < deadline) {
      if (!(await isServerAlive())) {
        return true;
      }
      await Bun.sleep(100);
    }
  }

  if (existsSync(PID_PATH)) {
    const pid = Number(readFileSync(PID_PATH, "utf8").trim());
    if (pid > 0 && isK9ServerProcess(pid)) {
      try {
        process.kill(pid, "SIGTERM");
        const deadline = Date.now() + 2500;
        while (Date.now() < deadline) {
          if (!(await isServerAlive())) {
            break;
          }
          await Bun.sleep(100);
        }
        return true;
      } catch {}
    }
    try {
      unlinkSync(PID_PATH);
    } catch {}
  }

  if (existsSync(SOCK_PATH)) {
    try {
      unlinkSync(SOCK_PATH);
    } catch {}
  }

  return false;
}

export interface ServerSubscription {
  send: (action: IpcRequest["action"], payload?: Record<string, unknown>) => Promise<IpcEvent>;
  close: () => void;
}

export function subscribeToServer(handlers: {
  onSnapshot: (snapshot: ServerSnapshot) => void;
  onShutdown: (reason: string) => void;
  onLog?: (message: string) => void;
  onSettingsUpdated?: () => void;
}): ServerSubscription {
  const socket = net.createConnection(SOCK_PATH);
  const lineBuffer = new NdjsonLineBuffer();
  let closed = false;
  let notifiedShutdown = false;

  const triggerShutdown = (reason: string) => {
    if (notifiedShutdown) return;
    notifiedShutdown = true;
    handlers.onShutdown(reason);
  };

  socket.on("connect", () => {
    const req: IpcRequest = { id: makeId(), action: "subscribe" };
    socket.write(`${JSON.stringify(req)}\n`);
  });

  socket.on("data", (chunk) => {
    for (const line of lineBuffer.push(chunk)) {
      if (!line.trim()) continue;
      try {
        const ev = JSON.parse(line) as IpcEvent;
        if (ev.type === "snapshot" && ev.snapshot) {
          handlers.onSnapshot(ev.snapshot);
        } else if (ev.type === "log" && ev.message && handlers.onLog) {
          handlers.onLog(ev.message);
        } else if (ev.type === "settings_updated" && handlers.onSettingsUpdated) {
          handlers.onSettingsUpdated();
        } else if (ev.type === "shutdown") {
          triggerShutdown(ev.message || "K9 server stopped");
        }
      } catch {}
    }
  });

  socket.on("close", () => {
    if (!closed) {
      triggerShutdown("K9 server disconnected");
    }
  });

  socket.on("error", () => {
    if (!closed) {
      triggerShutdown("Lost connection to K9 server");
    }
  });

  const longActions = new Set<IpcRequest["action"]>([
    "enqueue_pr",
    "enqueue_issue",
    "dispatch_task",
    "rerun_task",
    "gc",
    "approve_draft",
    "regenerate_draft",
    "refresh_decision_summary",
    "translate_comments",
    "summarize_comments",
    "compose_github_comment",
    "post_github_comment",
    "implement_issue",
    "create_pr_from_issue",
    "followup_task",
    "merge_pr",
    "merge_local_task",
    "close_task",
    "babysit_pr",
    "reply_review_thread",
    "triage_review_threads",
    "run_independent_verify",
    "run_interrogate",
    "restack_stack",
    "ship_stack",
    "audit_disk",
    "clean_disk",
    "enqueue_local_branch",
    "dispatch_adhoc",
    "scan_comment_slop",
    "provider_test",
    "environment_check",
  ]);

  return {
    send: (action, payload) =>
      sendIpcRequest(
        action,
        payload,
        action === "install_on_device" ? 250000 : longActions.has(action) ? 60000 : 15000
      ),
    close: () => {
      closed = true;
      socket.end();
      socket.destroy();
    },
  };
}
