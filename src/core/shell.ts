import { spawn } from "node:child_process";
import { statSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";
import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import { commandsMayRun, wrapLowPriorityCommand } from "./exec";

export const SHELL_DEFAULT_TIMEOUT_SECONDS = 120;
export const SHELL_MAX_TIMEOUT_SECONDS = 600;
export const SHELL_OUTPUT_HEAD_CHARS = 4000;
export const SHELL_OUTPUT_TAIL_CHARS = 8000;

const KILL_GRACE_MS = 2000;
const DRAIN_AFTER_EXIT_MS = 300;
const ANSI = /\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[@-Z\\-_]/g;

export interface ShellRequest {
  command: string;
  cwd?: string;
  timeoutSeconds?: number;
  shell?: string;
  env?: Record<string, string | undefined>;
  stopLeftovers?: boolean;
}

export interface ShellResult {
  cwd: string;
  exit_code: number | null;
  signal?: string;
  timed_out?: boolean;
  stopped?: boolean;
  duration_ms: number;
  output: string;
  omitted_characters?: number;
}

class OutputWindow {
  private head = "";
  private tail = "";
  private total = 0;

  push(chunk: string): void {
    this.total += chunk.length;
    const room = SHELL_OUTPUT_HEAD_CHARS - this.head.length;
    const rest = room > 0 ? chunk.slice(room) : chunk;
    if (room > 0) {
      this.head += chunk.slice(0, room);
    }
    if (rest) {
      this.tail = `${this.tail}${rest}`.slice(-SHELL_OUTPUT_TAIL_CHARS);
    }
  }

  read(): { output: string; omitted: number } {
    const omitted = this.total - this.head.length - this.tail.length;
    const output =
      omitted > 0 ? `${this.head}\n[… ${omitted} characters omitted …]\n${this.tail}` : `${this.head}${this.tail}`;
    return { output: output.replace(ANSI, ""), omitted };
  }
}

export function resolveShellFolder(raw: string | undefined): string {
  const requested = raw?.trim() || "~";
  const expanded =
    requested === "~" ? homedir() : requested.startsWith("~/") ? join(homedir(), requested.slice(2)) : requested;
  if (!isAbsolute(expanded)) {
    throw new Error("cwd must be an absolute path or start with ~/");
  }
  let isFolder = false;
  try {
    isFolder = statSync(expanded).isDirectory();
  } catch {}
  if (!isFolder) {
    throw new Error(`No such folder: ${expanded}`);
  }
  return expanded;
}

function signalGroup(pid: number, signal: NodeJS.Signals): void {
  try {
    process.kill(-pid, signal);
  } catch {}
}

export async function runShell(request: ShellRequest, abort?: AbortSignal): Promise<ShellResult> {
  if (DEMO_MODE) {
    throw new Error(demoUnavailableMessage("external commands"));
  }
  const command = request.command.trim();
  if (!command || command.includes("\0")) {
    throw new Error("command is required");
  }
  const cwd = resolveShellFolder(request.cwd);
  const seconds = Math.min(
    SHELL_MAX_TIMEOUT_SECONDS,
    Math.max(1, Math.floor(Number(request.timeoutSeconds) || SHELL_DEFAULT_TIMEOUT_SECONDS))
  );
  await commandsMayRun();
  if (abort?.aborted) {
    throw new Error("Stopped before the command started");
  }

  return new Promise((resolve, reject) => {
    const started = Date.now();
    const window = new OutputWindow();
    const [spawnFile, ...spawnArgs] = wrapLowPriorityCommand([request.shell ?? "/bin/bash", "-c", command]);
    const child = spawn(spawnFile, spawnArgs, {
      cwd,
      detached: true,
      stdio: ["ignore", "pipe", "pipe"],
      env: { ...(request.env ?? process.env), TERM: "dumb", PAGER: "cat", GIT_PAGER: "cat", GIT_TERMINAL_PROMPT: "0", NO_COLOR: "1" },
    });
    let timedOut = false;
    let stopped = false;
    let settled = false;
    let hardKill: ReturnType<typeof setTimeout> | undefined;
    let drain: ReturnType<typeof setTimeout> | undefined;

    const killGroup = () => {
      if (!child.pid) {
        return;
      }
      const pid = child.pid;
      signalGroup(pid, "SIGTERM");
      hardKill = setTimeout(() => signalGroup(pid, "SIGKILL"), KILL_GRACE_MS);
    };
    const timer = setTimeout(() => {
      timedOut = true;
      killGroup();
    }, seconds * 1000);
    const onAbort = () => {
      stopped = true;
      killGroup();
    };
    abort?.addEventListener("abort", onAbort, { once: true });

    const finish = (code: number | null, signal: NodeJS.Signals | null) => {
      if (settled) {
        return;
      }
      settled = true;
      clearTimeout(timer);
      clearTimeout(drain);
      abort?.removeEventListener("abort", onAbort);
      if (!timedOut && !stopped) {
        clearTimeout(hardKill);
      }
      if (request.stopLeftovers && child.pid) {
        signalGroup(child.pid, "SIGKILL");
      }
      child.stdout?.destroy();
      child.stderr?.destroy();
      const { output, omitted } = window.read();
      resolve({
        cwd,
        exit_code: code,
        ...(signal ? { signal } : {}),
        ...(timedOut ? { timed_out: true } : {}),
        ...(stopped ? { stopped: true } : {}),
        duration_ms: Date.now() - started,
        output,
        ...(omitted > 0 ? { omitted_characters: omitted } : {}),
      });
    };

    for (const stream of [child.stdout, child.stderr]) {
      const decoder = new TextDecoder();
      stream?.on("data", (chunk: Buffer) => window.push(decoder.decode(chunk, { stream: true })));
    }
    child.on("error", (err) => {
      if (settled) {
        return;
      }
      settled = true;
      clearTimeout(timer);
      abort?.removeEventListener("abort", onAbort);
      reject(new Error(`The command could not be started: ${err.message}`));
    });
    child.on("exit", (code, signal) => {
      drain = setTimeout(() => finish(code, signal), DRAIN_AFTER_EXIT_MS);
    });
    child.on("close", (code, signal) => finish(code, signal));
  });
}
