import { runCommand } from "./exec";
import type { EngineConfig, K9Config } from "./types";

export interface RexSessionSummary {
  session_id: string;
  label: string;
  active_window_id?: string;
}

export interface RexLaunchResult {
  sessionId: string;
  label: string;
  engine: string;
}

export function getEngineOrder(config: K9Config, preferredEngine?: string | null): string[] {
  const raw = [
    preferredEngine || config.executor.active_engine,
    config.executor.active_engine,
    ...config.executor.fallback_engines,
  ];
  const seen = new Set<string>();
  const ordered: string[] = [];
  for (const name of raw) {
    if (name && !seen.has(name) && config.executor.engines[name]) {
      seen.add(name);
      ordered.push(name);
    }
  }
  return ordered;
}

function buildEngineCommand(
  engine: EngineConfig,
  effort: K9Config["executor"]["effort"],
  instruction: string
): string[] {
  const args = [...engine.args];
  if (effort && !args.includes("--effort")) {
    args.push("--effort", effort);
  }
  if (engine.prompt_mode === "flag_i") {
    return [engine.command, ...args, "-i", instruction];
  }
  return [engine.command, ...args, instruction];
}

async function isCommandAvailable(command: string): Promise<boolean> {
  const res = await runCommand(["which", command], { timeoutMs: 5000 });
  return res.exitCode === 0 && res.stdout.trim().length > 0;
}

export async function launchRexAgent(input: {
  config: K9Config;
  label: string;
  cwd: string;
  promptPath: string;
  resultPath: string;
  preferredEngine?: string | null;
}): Promise<RexLaunchResult> {
  const order = getEngineOrder(input.config, input.preferredEngine);
  if (order.length === 0) {
    throw new Error("No execution engines configured in ~/.k9/config.toml");
  }

  const instruction = `Read ${input.promptPath} carefully and complete every step. When finished, atomically write your structured JSON result to ${input.resultPath}.tmp and rename it to ${input.resultPath}.`;
  const errors: string[] = [];

  for (const engineName of order) {
    const engine = input.config.executor.engines[engineName];
    const available = await isCommandAvailable(engine.command);
    if (!available) {
      errors.push(`${engineName}: command "${engine.command}" not found in PATH`);
      continue;
    }

    const agentCmd = buildEngineCommand(engine, input.config.executor.effort, instruction);
    const res = await runCommand(
      ["rex", "new", input.label, "--cwd", input.cwd, "--keep-open", "--json", "--", ...agentCmd],
      { timeoutMs: 20000 }
    );

    if (res.exitCode !== 0) {
      errors.push(`${engineName}: rex new failed (${res.stderr.trim() || res.stdout.trim()})`);
      continue;
    }

    let sessionId = input.label;
    try {
      const parsed = JSON.parse(res.stdout) as { session_id?: string; id?: string };
      sessionId = parsed.session_id || parsed.id || input.label;
    } catch {
      const line = res.stdout.trim().split("\n").pop();
      if (line) {
        sessionId = line.trim();
      }
    }

    return {
      sessionId,
      label: input.label,
      engine: engineName,
    };
  }

  throw new Error(`All execution engines failed (${errors.join(" | ")})`);
}

export async function listRexSessionsResult(): Promise<{
  ok: boolean;
  sessions: RexSessionSummary[];
}> {
  const res = await runCommand(["rex", "session", "ls", "--json"], { timeoutMs: 10000 });
  if (res.exitCode !== 0) {
    return { ok: false, sessions: [] };
  }
  try {
    const parsed = JSON.parse(res.stdout) as unknown;
    if (Array.isArray(parsed)) {
      return { ok: true, sessions: parsed as RexSessionSummary[] };
    }
    if (parsed && typeof parsed === "object" && "sessions" in parsed) {
      const sessions = (parsed as { sessions?: RexSessionSummary[] }).sessions;
      return { ok: true, sessions: Array.isArray(sessions) ? sessions : [] };
    }
    return { ok: true, sessions: [] };
  } catch {
    return { ok: false, sessions: [] };
  }
}

export async function listRexSessions(): Promise<RexSessionSummary[]> {
  const res = await listRexSessionsResult();
  return res.sessions;
}

export async function killRexSession(sessionIdOrLabel: string): Promise<boolean> {
  const res = await runCommand(["rex", "session", "kill", sessionIdOrLabel], { timeoutMs: 10000 });
  return res.exitCode === 0;
}

export async function captureRexSessionTail(sessionIdOrLabel: string): Promise<string> {
  const inspectRes = await runCommand(["rex", "session", "inspect", sessionIdOrLabel, "--json"], {
    timeoutMs: 10000,
  });
  if (inspectRes.exitCode !== 0) {
    return "";
  }
  try {
    const data = JSON.parse(inspectRes.stdout) as {
      session_id?: string;
      active_window_id?: string;
      windows?: Array<{ window_id: string; focused_block_id?: string }>;
    };
    const activeWindow =
      data.windows?.find((w) => w.window_id === data.active_window_id) || data.windows?.[0];
    if (!activeWindow?.focused_block_id) {
      return "";
    }
    const targetSession = data.session_id || sessionIdOrLabel;
    const capRes = await runCommand(
      ["rex", "capture", "-s", targetSession, "-b", activeWindow.focused_block_id, "--trim"],
      { timeoutMs: 10000 }
    );
    if (capRes.exitCode !== 0) {
      return "";
    }
    return capRes.stdout.split("\n").slice(-50).join("\n");
  } catch {
    return "";
  }
}
