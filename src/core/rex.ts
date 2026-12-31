import { randomUUID } from "node:crypto";
import { existsSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { DEMO_MODE } from "./demo";
import { runCommand, wrapLowPriorityCommand } from "./exec";
import { IS_STANDALONE, K9_HOME, RUNTIME_DIR } from "./paths";
import type {
  AgentSessionKind,
  EngineConfig,
  K9Config,
  RexSessionInfo,
  RexWindowInfo,
  RunKind,
  TaskKind,
} from "./types";

export const K9_REX_SESSION_LABEL = "k9";

const PINNED_SESSION_PATH = join(RUNTIME_DIR, "rex-session-id");
const LEGACY_TASK_SESSION_PATTERN = /^(pr|issue)-\d+$/;
const SESSION_RELEASE_TIMEOUT_MS = 5000;
const SESSION_RELEASE_POLL_MS = 250;
export const RESUME_INSTRUCTION_LEAD = "This continues your earlier work on this task; the maintainer sent a follow-up. ";
export const INTERRUPTED_INSTRUCTION_LEAD =
  "Your earlier work on this task was interrupted. The prompt was written again and may name another Simulator, so read it first, then continue where you left off without repeating finished steps. ";
export const RETRY_INSTRUCTION =
  "The previous turn was interrupted by a transient server error. Continue where you left off without repeating finished steps, and write result.json when done.";
const SESSION_FLAGS: Record<AgentSessionKind, string[]> = {
  claude: ["--session-id", "--resume", "-r", "--continue", "-c"],
  agy: ["--conversation", "--resume", "-r"],
};
const TERMINAL_ENV_ARGS = IS_STANDALONE ? ["--env", `K9_HOME=${K9_HOME}`] : [];

export function buildTerminalEnvArgs(taskId?: string | null): string[] {
  const args = [...TERMINAL_ENV_ARGS];
  const trimmed = taskId?.trim();
  if (trimmed) {
    args.push("--env", `K9_TASK_ID=${trimmed}`);
  }
  return args;
}

export interface RexSessionSummary {
  session_id: string;
  label: string;
  active_window_id?: string;
}

export interface RexInspectedWindow {
  window_id: string;
  label: string;
  focused_block_id?: string;
}

export interface RexInspectedSession {
  session_id: string;
  label: string;
  active_window_id?: string;
  windows: RexInspectedWindow[];
}

export interface AgentSessionLaunch {
  mode: "new" | "resume";
  id: string;
}

export interface RexLaunchSession {
  kind: AgentSessionKind | null;
  id: string | null;
  resumed: boolean;
  skipped: string | null;
}

export interface RexLaunchResult {
  sessionId: string;
  windowId: string | null;
  label: string;
  engine: string;
  session: RexLaunchSession;
}

export interface RexFocusResult {
  focused: boolean;
  sessionId?: string;
  windowId?: string | null;
  blockId?: string | null;
  label?: string;
  clientId?: string;
  openedFresh?: boolean;
  runId?: number | null;
  agentSessionId?: string | null;
  error?: string;
}

export interface LiveRexBinding {
  taskId: string;
  sessionId: string;
  windowId: string | null;
  runId: number | null;
  agentSessionId: string | null;
}

export interface LiveRexWindowMatch {
  sessionId: string;
  windowId: string;
  label: string;
  blockId: string | null;
}

const liveRexBindings = new Map<string, LiveRexBinding>();

export function recordLiveRexBinding(binding: LiveRexBinding): void {
  liveRexBindings.set(binding.taskId, binding);
}

export function getLiveRexBinding(taskId: string, windowId?: string | null): LiveRexBinding | null {
  const binding = liveRexBindings.get(taskId);
  if (!binding) {
    return null;
  }
  if (windowId && binding.windowId && binding.windowId !== windowId) {
    return null;
  }
  return binding;
}

export function clearLiveRexBinding(taskId: string, windowId?: string | null): void {
  if (!windowId) {
    liveRexBindings.delete(taskId);
    return;
  }
  const existing = liveRexBindings.get(taskId);
  if (existing && (!existing.windowId || existing.windowId === windowId)) {
    liveRexBindings.delete(taskId);
  }
}

export function transferLiveRexBinding(fromTaskId: string, toTaskId: string): void {
  const existing = liveRexBindings.get(fromTaskId);
  liveRexBindings.delete(fromTaskId);
  if (existing) {
    liveRexBindings.set(toTaskId, { ...existing, taskId: toTaskId });
  }
}

interface RexClientEntry {
  client_id: string;
  connection_state?: string;
  info?: {
    kind?: string;
    platform?: string;
    name?: string;
  };
  principal?: {
    transport?: string;
  };
}

export function formatRexTabLabel(
  kind: TaskKind,
  number: number,
  awaitingInput: boolean,
  branchName: string | null | undefined,
  suffix: string
): string {
  if (typeof suffix !== "string") {
    throw new Error("formatRexTabLabel requires a label suffix; pass rexLabelSuffix(config)");
  }
  const base =
    (kind === "pr"
      ? `PR #${number}`
      : kind === "local"
        ? `Local ${branchName || number}`
        : kind === "feature_eval"
          ? number > 0
            ? `Eval #${number}`
            : `Eval ${branchName || "idea"}`
          : `Issue #${number}`) + suffix;
  return awaitingInput ? `⚠ ${base}` : base;
}

export function formatRunRexTabLabel(
  kind: TaskKind,
  number: number,
  awaitingInput: boolean,
  branchName: string | null | undefined,
  suffix: string,
  runKind?: RunKind | "adhoc" | null
): string {
  const base = formatRexTabLabel(kind, number, awaitingInput, branchName, suffix);
  if (runKind === "verify") {
    return `${base} · Verify`;
  }
  if (runKind === "interrogate") {
    return `${base} · Interrogate`;
  }
  if (runKind === "eval_test") {
    return `${base} · Test`;
  }
  return base;
}

function normalizeTabBase(label: string): string {
  return label.replace(/^⚠\s*/, "").trim();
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

export function agentSessionKind(command: string | null | undefined): AgentSessionKind | null {
  const name = command ? basename(command) : "";
  return name === "claude" || name === "agy" ? name : null;
}

function hasSessionFlag(kind: AgentSessionKind, args: string[]): boolean {
  return args.some((arg) => SESSION_FLAGS[kind].some((flag) => arg === flag || arg.startsWith(`${flag}=`)));
}

function modelFlags(engine: EngineConfig, model: string | null): string[] {
  return model && agentSessionKind(engine.command) === "claude" ? ["--model", model] : [];
}

function sessionFlags(engine: EngineConfig, session: AgentSessionLaunch | null): string[] {
  const kind = agentSessionKind(engine.command);
  if (!session || !kind || hasSessionFlag(kind, engine.args)) {
    return [];
  }
  if (kind === "claude") {
    return session.mode === "resume" ? ["--resume", session.id] : ["--session-id", session.id];
  }
  return session.mode === "resume" ? ["--conversation", session.id] : [];
}

function buildEngineCommand(
  engine: EngineConfig,
  effort: K9Config["executor"]["effort"],
  instruction: string,
  session: AgentSessionLaunch | null,
  model: string | null
): string[] {
  const args = [...engine.args, ...modelFlags(engine, model)];
  if (effort && !args.includes("--effort")) {
    args.push("--effort", effort);
  }
  args.push(...sessionFlags(engine, session));
  if (engine.prompt_mode === "flag_i") {
    return [engine.command, ...args, "-i", instruction];
  }
  return [engine.command, ...args, instruction];
}

function withAgySessionTrust(command: string[], workspace: string): string[] {
  if (
    agentSessionKind(command[0]) !== "agy" ||
    command.some((arg) => arg === "--settings" || arg.startsWith("--settings="))
  ) {
    return command;
  }
  const paths = [resolve(workspace)];
  try {
    const real = realpathSync(workspace);
    if (!paths.includes(real)) {
      paths.push(real);
    }
  } catch {}
  return [command[0], "--settings", JSON.stringify({ trustedWorkspaces: paths }), ...command.slice(1)];
}

function escapeRegex(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

async function isHeldByProcess(pattern: string): Promise<boolean> {
  const res = await runCommand(["pgrep", "-f", escapeRegex(pattern)], { timeoutMs: SESSION_RELEASE_TIMEOUT_MS });
  return res.exitCode !== 1;
}

async function waitForSessionRelease(patterns: string[]): Promise<boolean> {
  const deadline = Date.now() + SESSION_RELEASE_TIMEOUT_MS;
  while (true) {
    const held = await Promise.all(patterns.map(isHeldByProcess));
    if (!held.some(Boolean)) {
      return true;
    }
    if (Date.now() >= deadline) {
      return false;
    }
    await Bun.sleep(SESSION_RELEASE_POLL_MS);
  }
}

async function planAgentSession(
  engineName: string,
  engine: EngineConfig,
  resume: { engine: string; id: string } | null,
  promptPath: string
): Promise<{ launch: AgentSessionLaunch | null; session: RexLaunchSession }> {
  const kind = agentSessionKind(engine.command);
  if (kind && hasSessionFlag(kind, engine.args)) {
    return {
      launch: null,
      session: { kind, id: null, resumed: false, skipped: resume ? `engine ${engineName} args already select a session` : null },
    };
  }
  let skipped: string | null = null;
  if (resume) {
    if (resume.engine !== engineName || !kind) {
      skipped = `resume target uses engine ${resume.engine}, launching ${engineName}`;
    } else if (!(await waitForSessionRelease([resume.id, promptPath]))) {
      skipped = `session ${resume.id} is still held by a running process`;
    } else {
      return {
        launch: { mode: "resume", id: resume.id },
        session: { kind, id: resume.id, resumed: true, skipped: null },
      };
    }
  }
  if (kind === "claude") {
    const id = randomUUID();
    return { launch: { mode: "new", id }, session: { kind, id, resumed: false, skipped } };
  }
  return { launch: null, session: { kind, id: null, resumed: false, skipped } };
}

async function isCommandAvailable(command: string): Promise<boolean> {
  const res = await runCommand(["which", command], { timeoutMs: 5000 });
  return res.exitCode === 0 && res.stdout.trim().length > 0;
}

export async function inspectRexSession(
  sessionIdOrLabel: string
): Promise<RexInspectedSession | null> {
  const res = await runCommand(["rex", "session", "inspect", sessionIdOrLabel, "--json"], {
    timeoutMs: 10000,
  });
  if (res.exitCode !== 0) {
    return null;
  }
  try {
    const parsed = JSON.parse(res.stdout) as {
      session_id?: string;
      label?: string;
      active_window_id?: string;
      windows?: Array<{ window_id: string; label?: string; focused_block_id?: string }>;
    };
    if (!parsed.session_id) {
      return null;
    }
    const windows: RexInspectedWindow[] = Array.isArray(parsed.windows)
      ? parsed.windows.map((w) => ({
          window_id: w.window_id,
          label: w.label || "",
          focused_block_id: w.focused_block_id,
        }))
      : [];
    return {
      session_id: parsed.session_id,
      label: parsed.label || "",
      active_window_id: parsed.active_window_id,
      windows,
    };
  } catch {
    return null;
  }
}

function matchWindowInSession(
  inspected: RexInspectedSession,
  windowId?: string | null,
  fallbackLabel?: string | null
): RexInspectedWindow | null {
  if (windowId) {
    const byId = inspected.windows.find((w) => w.window_id === windowId);
    if (byId) {
      return byId;
    }
  }
  if (fallbackLabel) {
    const targetBase = normalizeTabBase(fallbackLabel);
    const byLabel = inspected.windows.find(
      (w) => w.label === fallbackLabel || normalizeTabBase(w.label) === targetBase
    );
    if (byLabel) {
      return byLabel;
    }
  }
  if (LEGACY_TASK_SESSION_PATTERN.test(inspected.label)) {
    return (
      inspected.windows.find((w) => w.window_id === inspected.active_window_id) ||
      inspected.windows[0] ||
      null
    );
  }
  return null;
}

function readPinnedSessionId(): string | null {
  try {
    return readFileSync(PINNED_SESSION_PATH, "utf8").trim() || null;
  } catch {
    return null;
  }
}

function pinSessionId(sessionId: string): void {
  if (sessionId !== readPinnedSessionId()) {
    writeFileSync(PINNED_SESSION_PATH, `${sessionId}\n`, "utf8");
  }
}

async function findK9Session(): Promise<RexSessionSummary | null> {
  const sessions = await listRexSessions();
  const pinnedId = readPinnedSessionId();
  const session =
    sessions.find((s) => s.session_id === pinnedId) ||
    sessions.find((s) => s.label === K9_REX_SESSION_LABEL) ||
    null;
  if (!session) {
    return null;
  }
  pinSessionId(session.session_id);
  if (session.label !== K9_REX_SESSION_LABEL) {
    await runCommand(["rex", "session", "rename", session.session_id, K9_REX_SESSION_LABEL], {
      timeoutMs: 5000,
    });
  }
  return session;
}

export async function restoreK9RexSessionLabel(): Promise<void> {
  await findK9Session();
}

async function killAbandonedSession(sessionId: string): Promise<void> {
  if (sessionId === readPinnedSessionId()) {
    return;
  }
  const inspected = await inspectRexSession(sessionId);
  if (inspected && inspected.windows.length === 0 && inspected.label !== K9_REX_SESSION_LABEL) {
    await runCommand(["rex", "session", "kill", inspected.session_id], { timeoutMs: 10000 });
  }
}

async function renameBlockBestEffort(
  sessionId: string,
  windowId: string | null,
  blockId: string | null | undefined,
  label: string
): Promise<void> {
  if (!blockId) {
    return;
  }
  const args = ["rex", "block", "rename", "-s", sessionId];
  if (windowId) {
    args.push("-w", windowId);
  }
  args.push(blockId, label);
  await runCommand(args, { timeoutMs: 5000 });
}

export async function renameRexTaskTab(
  sessionId: string | null,
  windowId: string | null,
  label: string
): Promise<boolean> {
  if (!sessionId || !windowId) {
    return false;
  }
  const res = await runCommand(["rex", "window", "rename", "-s", sessionId, windowId, label], {
    timeoutMs: 5000,
  });
  return res.exitCode === 0;
}

export async function launchRexAgent(input: {
  config: K9Config;
  taskId?: string | null;
  label: string;
  cwd: string;
  promptPath: string;
  resultPath: string;
  preferredEngine?: string | null;
  existingWindowId?: string | null;
  resume?: { engine: string; id: string; interrupted?: boolean } | null;
  model?: string | null;
}): Promise<RexLaunchResult> {
  const order = getEngineOrder(input.config, input.preferredEngine);
  if (order.length === 0) {
    throw new Error("No execution engines configured in ~/.k9/config.toml");
  }

  const instruction = `Read ${input.promptPath} carefully and complete every step. Leave the Rex session as it is: do not rename it or create new sessions, because other K9 tasks share it. When finished, atomically write your structured JSON result to ${input.resultPath}.tmp and rename it to ${input.resultPath}.`;
  const resumeLead = input.resume?.interrupted ? INTERRUPTED_INSTRUCTION_LEAD : RESUME_INSTRUCTION_LEAD;
  const errors: string[] = [];

  for (const engineName of order) {
    const engine = input.config.executor.engines[engineName];
    const available = await isCommandAvailable(engine.command);
    if (!available) {
      errors.push(`${engineName}: command "${engine.command}" not found in PATH`);
      continue;
    }

    const existingK9 = await findK9Session();

    if (existingK9) {
      const inspectedBefore = await inspectRexSession(existingK9.session_id);
      if (inspectedBefore) {
        const stale = matchWindowInSession(inspectedBefore, input.existingWindowId, input.label);
        if (stale) {
          await closeRexTaskTab(existingK9.session_id, stale.window_id, input.label);
        }
      }
    }

    const plan = await planAgentSession(engineName, engine, input.resume || null, input.promptPath);
    const agentCmd = wrapLowPriorityCommand(
      withAgySessionTrust(
        buildEngineCommand(
          engine,
          input.config.executor.effort,
          plan.launch?.mode === "resume" ? `${resumeLead}${instruction}` : instruction,
          plan.launch,
          engineName === input.preferredEngine ? input.model || null : null
        ),
        input.cwd
      )
    );

    const envArgs = buildTerminalEnvArgs(input.taskId);

    if (existingK9) {
      const res = await runCommand(
        [
          "rex",
          "window",
          "new",
          "-s",
          existingK9.session_id,
          input.label,
          "--cwd",
          input.cwd,
          "--keep-open",
          "--focus=false",
          "--json",
          ...envArgs,
          "--",
          ...agentCmd,
        ],
        { timeoutMs: 20000 }
      );
      if (res.exitCode !== 0) {
        errors.push(`${engineName}: rex window new failed (${res.stderr.trim() || res.stdout.trim()})`);
        continue;
      }

      let windowId: string | null = null;
      let blockId: string | null = null;
      try {
        const parsed = JSON.parse(res.stdout) as {
          window_id?: string;
          id?: string;
          focused_block_id?: string;
          block_id?: string;
        };
        windowId = parsed.window_id || parsed.id || null;
        blockId = parsed.focused_block_id || parsed.block_id || null;
      } catch {}

      if (!windowId || !blockId) {
        const inspectedAfter = await inspectRexSession(existingK9.session_id);
        if (inspectedAfter) {
          const created = matchWindowInSession(inspectedAfter, windowId, input.label);
          if (created) {
            windowId = created.window_id;
            blockId = blockId || created.focused_block_id || null;
          }
        }
      }

      await renameBlockBestEffort(existingK9.session_id, windowId, blockId, input.label);

      return {
        sessionId: existingK9.session_id,
        windowId,
        label: input.label,
        engine: engineName,
        session: plan.session,
      };
    }

    const res = await runCommand(
      [
        "rex",
        "new",
        K9_REX_SESSION_LABEL,
        "--cwd",
        input.cwd,
        "--keep-open",
        "--json",
        ...envArgs,
        "--",
        ...agentCmd,
      ],
      { timeoutMs: 20000 }
    );

    if (res.exitCode !== 0) {
      errors.push(`${engineName}: rex new failed (${res.stderr.trim() || res.stdout.trim()})`);
      continue;
    }

    let sessionId = K9_REX_SESSION_LABEL;
    let windowId: string | null = null;
    let blockId: string | null = null;
    try {
      const parsed = JSON.parse(res.stdout) as {
        session_id?: string;
        id?: string;
        window_id?: string;
        active_window_id?: string;
        focused_block_id?: string;
        block_id?: string;
      };
      sessionId = parsed.session_id || parsed.id || K9_REX_SESSION_LABEL;
      windowId = parsed.window_id || parsed.active_window_id || null;
      blockId = parsed.focused_block_id || parsed.block_id || null;
    } catch {
      const line = res.stdout.trim().split("\n").pop();
      if (line) {
        sessionId = line.trim();
      }
    }

    const inspected = await inspectRexSession(sessionId);
    if (inspected) {
      sessionId = inspected.session_id;
      pinSessionId(sessionId);
      const firstWin =
        inspected.windows.find((w) => w.window_id === inspected.active_window_id) ||
        inspected.windows[0];
      if (firstWin) {
        windowId = windowId || firstWin.window_id;
        blockId = blockId || firstWin.focused_block_id || null;
      }
    }

    if (windowId) {
      await renameRexTaskTab(sessionId, windowId, input.label);
    }
    await renameBlockBestEffort(sessionId, windowId, blockId, input.label);

    return {
      sessionId,
      windowId,
      label: input.label,
      engine: engineName,
      session: plan.session,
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

export async function listRexSessionsWithWindows(): Promise<RexSessionInfo[]> {
  const sessions = await listRexSessions();
  const enriched = await Promise.all(
    sessions.map(async (s): Promise<RexSessionInfo> => {
      const inspected = await inspectRexSession(s.session_id);
      const windows: RexWindowInfo[] = inspected
        ? inspected.windows.map((w) => ({
            window_id: w.window_id,
            label: w.label,
            focused_block_id: w.focused_block_id || null,
          }))
        : [];
      return {
        session_id: s.session_id,
        label: s.label,
        active_window_id: inspected?.active_window_id || s.active_window_id,
        windows,
      };
    })
  );
  return enriched;
}

export async function isRexTaskTabAlive(
  sessionId: string | null,
  windowId: string | null,
  fallbackLabel?: string | null
): Promise<{ ok: boolean; alive: boolean; windowId: string | null }> {
  if (!sessionId) {
    return { ok: true, alive: false, windowId: null };
  }
  const sessionsRes = await listRexSessionsResult();
  if (!sessionsRes.ok) {
    return { ok: false, alive: true, windowId };
  }
  const exists = sessionsRes.sessions.some((s) => s.session_id === sessionId || s.label === sessionId);
  if (!exists) {
    return { ok: true, alive: false, windowId: null };
  }
  const inspected = await inspectRexSession(sessionId);
  if (!inspected) {
    return { ok: false, alive: true, windowId };
  }
  const matched = matchWindowInSession(inspected, windowId, fallbackLabel);
  if (matched) {
    return { ok: true, alive: true, windowId: matched.window_id };
  }
  return { ok: true, alive: false, windowId: null };
}

export async function closeRexTaskTab(
  sessionId: string | null,
  windowId: string | null,
  fallbackLabel?: string | null
): Promise<boolean> {
  if (sessionId) {
    const inspected = await inspectRexSession(sessionId);
    if (!inspected) {
      return false;
    }
    if (windowId || !LEGACY_TASK_SESSION_PATTERN.test(inspected.label)) {
      const matched = matchWindowInSession(inspected, windowId, fallbackLabel);
      if (!matched) {
        return false;
      }
      const res = await runCommand(
        ["rex", "window", "close", "-s", inspected.session_id, matched.window_id],
        { timeoutMs: 10000 }
      );
      if (res.exitCode !== 0) {
        return false;
      }
      await killAbandonedSession(inspected.session_id);
      return true;
    }
    const res = await runCommand(["rex", "session", "kill", inspected.session_id], {
      timeoutMs: 10000,
    });
    return res.exitCode === 0;
  }

  if (fallbackLabel && /^(pr|issue)-\d+$/.test(fallbackLabel)) {
    const sessions = await listRexSessions();
    const legacy = sessions.find(
      (s) => s.label === fallbackLabel && s.label !== K9_REX_SESSION_LABEL
    );
    if (legacy) {
      const res = await runCommand(["rex", "session", "kill", legacy.session_id], {
        timeoutMs: 10000,
      });
      return res.exitCode === 0;
    }
  }

  return false;
}

export async function captureRexBlock(sessionId: string, blockId: string): Promise<string | null> {
  const res = await runCommand(["rex", "capture", "-s", sessionId, "-b", blockId, "--trim"], {
    timeoutMs: 10000,
  });
  return res.exitCode === 0 ? res.stdout : null;
}

export async function captureRexTaskTail(
  sessionId: string | null,
  windowId?: string | null,
  fallbackLabel?: string | null,
  finalLogPath?: string | null
): Promise<string> {
  if (sessionId && !DEMO_MODE) {
    const inspected = await inspectRexSession(sessionId);
    if (inspected) {
      const targetWin = matchWindowInSession(inspected, windowId, fallbackLabel);
      if (targetWin?.focused_block_id) {
        const captured = await captureRexBlock(inspected.session_id, targetWin.focused_block_id);
        if (captured !== null) {
          return captured.split("\n").slice(-50).join("\n");
        }
      }
    }
  }

  if (finalLogPath && existsSync(finalLogPath)) {
    try {
      return readFileSync(finalLogPath, "utf8").split("\n").slice(-50).join("\n");
    } catch {}
  }

  return "";
}

export async function sendRexTaskMessage(
  sessionId: string | null,
  windowId: string | null,
  fallbackLabel: string | null,
  message: string
): Promise<boolean> {
  if (!sessionId) {
    return false;
  }
  const inspected = await inspectRexSession(sessionId);
  if (!inspected) {
    return false;
  }
  const targetWin = matchWindowInSession(inspected, windowId, fallbackLabel);
  const blockId = targetWin?.focused_block_id;
  if (!blockId) {
    return false;
  }
  const sendRes = await runCommand(
    ["rex", "block", "send", "-s", inspected.session_id, "-b", blockId, message],
    { timeoutMs: 10000 }
  );
  if (sendRes.exitCode !== 0) {
    return false;
  }
  await Bun.sleep(120);
  const enterRes = await runCommand(
    ["rex", "send-key", "-s", inspected.session_id, "-b", blockId, "enter"],
    { timeoutMs: 10000 }
  );
  return enterRes.exitCode === 0;
}

async function findLocalRexAppClientId(): Promise<string | null> {
  const res = await runCommand(["rex", "client", "ls", "--json"], { timeoutMs: 10000 });
  if (res.exitCode !== 0) {
    return null;
  }
  try {
    const parsed = JSON.parse(res.stdout) as { clients?: RexClientEntry[] };
    const clients = Array.isArray(parsed.clients) ? parsed.clients : [];
    const connectedApps = clients.filter(
      (c) =>
        c.client_id &&
        c.connection_state === "connected" &&
        c.info?.kind === "app" &&
        c.info?.platform === "macos"
    );
    const localUnix = connectedApps.find((c) => c.principal?.transport === "unix");
    return (localUnix || connectedApps[0])?.client_id || null;
  } catch {
    return null;
  }
}

export async function waitForAgentSessionRelease(sessionId: string): Promise<boolean> {
  return waitForSessionRelease([sessionId]);
}

export function findLiveRexWindowInSessions(
  sessions: RexSessionInfo[],
  sessionId: string | null,
  windowId: string | null,
  fallbackLabel?: string | null
): LiveRexWindowMatch | null {
  if (!sessionId && !windowId && !fallbackLabel) {
    return null;
  }
  const candidates: RexSessionInfo[] = [];
  if (sessionId) {
    const direct = sessions.find((s) => s.session_id === sessionId || s.label === sessionId);
    if (direct) {
      candidates.push(direct);
    }
  }
  const pinnedId = readPinnedSessionId();
  const k9 =
    sessions.find((s) => s.session_id === pinnedId) ||
    sessions.find((s) => s.label === K9_REX_SESSION_LABEL);
  if (k9 && !candidates.some((s) => s.session_id === k9.session_id)) {
    candidates.push(k9);
  }
  for (const session of candidates) {
    const inspected: RexInspectedSession = {
      session_id: session.session_id,
      label: session.label,
      active_window_id: session.active_window_id,
      windows: (session.windows || []).map((w) => ({
        window_id: w.window_id,
        label: w.label,
        focused_block_id: w.focused_block_id || undefined,
      })),
    };
    const matched = matchWindowInSession(inspected, windowId, fallbackLabel);
    if (matched) {
      return {
        sessionId: session.session_id,
        windowId: matched.window_id,
        label: matched.label,
        blockId: matched.focused_block_id || null,
      };
    }
  }
  return null;
}

export async function inspectLiveRexTaskTab(
  sessionId: string | null,
  windowId: string | null,
  fallbackLabel?: string | null
): Promise<LiveRexWindowMatch | null> {
  if (sessionId) {
    const inspected = await inspectRexSession(sessionId);
    if (inspected) {
      const win = matchWindowInSession(inspected, windowId, fallbackLabel);
      if (win) {
        return {
          sessionId: inspected.session_id,
          windowId: win.window_id,
          label: win.label,
          blockId: win.focused_block_id || null,
        };
      }
    }
  }
  const k9Session = await findK9Session();
  if (k9Session && k9Session.session_id !== sessionId) {
    const inspected = await inspectRexSession(k9Session.session_id);
    if (inspected) {
      const win = matchWindowInSession(inspected, windowId, fallbackLabel);
      if (win) {
        return {
          sessionId: inspected.session_id,
          windowId: win.window_id,
          label: win.label,
          blockId: win.focused_block_id || null,
        };
      }
    }
  }
  return null;
}

export function canEngineResumeSessions(
  config: K9Config,
  engineName: string,
  kind: AgentSessionKind | null
): boolean {
  if (!kind) {
    return false;
  }
  const engine = config.executor.engines[engineName];
  if (!engine) {
    return false;
  }
  return agentSessionKind(engine.command) === kind && !hasSessionFlag(kind, engine.args);
}

export async function buildStrictAgentResumeCommand(
  config: K9Config,
  engineName: string,
  sessionId: string
): Promise<string[] | null> {
  const engine = config.executor.engines[engineName];
  if (!engine) {
    return null;
  }
  const kind = agentSessionKind(engine.command);
  if (!kind || hasSessionFlag(kind, engine.args)) {
    return null;
  }
  const available = await isCommandAvailable(engine.command);
  if (!available) {
    return null;
  }
  const args = [...engine.args];
  if (config.executor.effort && !args.includes("--effort")) {
    args.push("--effort", config.executor.effort);
  }
  return [engine.command, ...args, kind === "claude" ? "--resume" : "--conversation", sessionId];
}

export async function buildAgentResumeCommand(
  config: K9Config,
  preferredEngine?: string | null,
  session?: { engine: string; id: string } | null
): Promise<string[] | null> {
  const order = getEngineOrder(config, preferredEngine);
  for (const engineName of order) {
    const engine = config.executor.engines[engineName];
    if (!engine) continue;
    const available = await isCommandAvailable(engine.command);
    if (!available) continue;

    const args = [...engine.args];
    if (config.executor.effort && !args.includes("--effort")) {
      args.push("--effort", config.executor.effort);
    }

    const kind = agentSessionKind(engine.command);
    const knownId =
      kind && session && session.engine === engineName && !hasSessionFlag(kind, engine.args) ? session.id : null;

    if (knownId) {
      return [engine.command, ...args, kind === "claude" ? "--resume" : "--conversation", knownId];
    }
    return [engine.command, ...args];
  }
  return null;
}

export async function focusRexTaskTab(input: {
  taskId?: string | null;
  sessionId: string | null;
  windowId: string | null;
  tabLabel: string;
  worktreePath: string | null;
  openExternal?: boolean;
  forceFresh?: boolean;
  agentCommand?: (() => Promise<string[] | null>) | null;
}): Promise<RexFocusResult> {
  let matchedSessionId: string | null = null;
  let matchedWindowId: string | null = null;
  let matchedBlockId: string | null = null;
  let matchedLabel: string | null = null;
  let openedFresh = false;
  const openExternal = input.openExternal !== false;

  if (!input.forceFresh) {
    const live = await inspectLiveRexTaskTab(input.sessionId, input.windowId, input.tabLabel);
    if (live) {
      matchedSessionId = live.sessionId;
      matchedWindowId = live.windowId;
      matchedBlockId = live.blockId;
      matchedLabel = live.label || input.tabLabel;
    }
  }

  if (!matchedSessionId && input.worktreePath && existsSync(input.worktreePath)) {
    const k9Session = await findK9Session();
    const resolvedCommand = input.agentCommand ? await input.agentCommand() : null;
    const agentCommand = resolvedCommand
      ? wrapLowPriorityCommand(withAgySessionTrust(resolvedCommand, input.worktreePath))
      : null;
    const envArgs = buildTerminalEnvArgs(input.taskId);
    const cmdTail =
      agentCommand && agentCommand.length > 0 ? ["--keep-open", "--json", "--", ...agentCommand] : ["--json"];
    if (k9Session) {
      const res = await runCommand(
        [
          "rex",
          "window",
          "new",
          "-s",
          k9Session.session_id,
          input.tabLabel,
          "--cwd",
          input.worktreePath,
          ...envArgs,
          ...cmdTail,
        ],
        { timeoutMs: 15000 }
      );
      if (res.exitCode === 0) {
        matchedSessionId = k9Session.session_id;
        let blockId: string | null = null;
        try {
          const parsed = JSON.parse(res.stdout) as {
            window_id?: string;
            id?: string;
            focused_block_id?: string;
            block_id?: string;
          };
          matchedWindowId = parsed.window_id || parsed.id || null;
          blockId = parsed.focused_block_id || parsed.block_id || null;
        } catch {}
        if (!matchedWindowId || !blockId) {
          const inspected = await inspectRexSession(k9Session.session_id);
          if (inspected) {
            const win = matchWindowInSession(inspected, matchedWindowId, input.tabLabel);
            if (win) {
              matchedWindowId = win.window_id;
              blockId = blockId || win.focused_block_id || null;
            }
          }
        }
        matchedBlockId = blockId;
        await renameBlockBestEffort(k9Session.session_id, matchedWindowId, blockId, input.tabLabel);
        openedFresh = true;
      }
    } else {
      const res = await runCommand(
        ["rex", "new", K9_REX_SESSION_LABEL, "--cwd", input.worktreePath, ...envArgs, ...cmdTail],
        { timeoutMs: 15000 }
      );
      if (res.exitCode === 0) {
        let newSessionId = K9_REX_SESSION_LABEL;
        let blockId: string | null = null;
        try {
          const parsed = JSON.parse(res.stdout) as {
            session_id?: string;
            id?: string;
            window_id?: string;
            active_window_id?: string;
            focused_block_id?: string;
            block_id?: string;
          };
          newSessionId = parsed.session_id || parsed.id || K9_REX_SESSION_LABEL;
          matchedWindowId = parsed.window_id || parsed.active_window_id || null;
          blockId = parsed.focused_block_id || parsed.block_id || null;
        } catch {}
        const inspected = await inspectRexSession(newSessionId);
        if (inspected) {
          matchedSessionId = inspected.session_id;
          pinSessionId(matchedSessionId);
          const firstWin =
            inspected.windows.find((w) => w.window_id === inspected.active_window_id) ||
            inspected.windows[0];
          if (firstWin) {
            matchedWindowId = matchedWindowId || firstWin.window_id;
            blockId = blockId || firstWin.focused_block_id || null;
          }
        } else {
          matchedSessionId = newSessionId;
        }
        matchedBlockId = blockId;
        if (matchedSessionId && matchedWindowId) {
          await renameRexTaskTab(matchedSessionId, matchedWindowId, input.tabLabel);
          await renameBlockBestEffort(matchedSessionId, matchedWindowId, blockId, input.tabLabel);
        }
        openedFresh = true;
      }
    }
  }

  if (!matchedSessionId) {
    return {
      focused: false,
      error: `No active Rex tab or local worktree for "${input.tabLabel}"`,
    };
  }

  if (!openExternal) {
    return {
      focused: true,
      sessionId: matchedSessionId,
      windowId: matchedWindowId,
      blockId: matchedBlockId,
      label: matchedLabel || input.tabLabel,
      openedFresh,
    };
  }

  let clientId = await findLocalRexAppClientId();
  if (!clientId) {
    await runCommand(["open", "-a", "Rex"], { timeoutMs: 5000 });
    await Bun.sleep(900);
    clientId = await findLocalRexAppClientId();
  }
  if (!clientId) {
    return {
      focused: false,
      sessionId: matchedSessionId,
      windowId: matchedWindowId,
      blockId: matchedBlockId,
      error: "No connected local Rex.app client found",
    };
  }

  if (matchedWindowId) {
    await runCommand(["rex", "window", "focus", "-s", matchedSessionId, matchedWindowId], {
      timeoutMs: 5000,
    });
  }

  const selectArgs = ["rex", "-C", clientId, "do", "session.select", `session_id=${matchedSessionId}`];
  if (matchedWindowId) {
    selectArgs.push(`window_id=${matchedWindowId}`);
  }
  let selectRes = await runCommand(selectArgs, { timeoutMs: 10000 });
  if (selectRes.exitCode !== 0 && matchedWindowId) {
    selectRes = await runCommand(
      ["rex", "-C", clientId, "do", "session.select", `session_id=${matchedSessionId}`],
      { timeoutMs: 10000 }
    );
  }
  if (selectRes.exitCode !== 0) {
    const detail = selectRes.stderr.trim() || selectRes.stdout.trim() || `exit ${selectRes.exitCode}`;
    return {
      focused: false,
      sessionId: matchedSessionId,
      windowId: matchedWindowId,
      blockId: matchedBlockId,
      clientId,
      error: `Failed to select Rex tab: ${detail}`,
    };
  }

  await runCommand(["open", "-a", "Rex"], { timeoutMs: 5000 });
  return {
    focused: true,
    sessionId: matchedSessionId,
    windowId: matchedWindowId,
    blockId: matchedBlockId,
    label: matchedLabel || input.tabLabel,
    clientId,
    openedFresh,
  };
}

export async function killRexSession(sessionIdOrLabel: string): Promise<boolean> {
  if (sessionIdOrLabel === K9_REX_SESSION_LABEL) {
    return false;
  }
  const inspected = await inspectRexSession(sessionIdOrLabel);
  if (inspected && inspected.label === K9_REX_SESSION_LABEL) {
    return false;
  }
  const res = await runCommand(["rex", "session", "kill", sessionIdOrLabel], { timeoutMs: 10000 });
  return res.exitCode === 0;
}
