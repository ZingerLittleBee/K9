import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { parseConfig } from "./config";
import { runCommand } from "./exec";
import { CONFIG_PATH, expandHome } from "./paths";
import { findProject, repoForCwd, repoPolicy } from "./projects";
import type { RepoPolicy } from "./types";

export const DEFAULT_CLOUD_TEST_MODEL = "grok-4.7";
export const DEFAULT_CLOUD_TEST_TIMEOUT_SEC = 1800;
export const DEFAULT_CLOUD_TEST_POLL_SEC = 10;
export const DEFAULT_CLOUD_TEST_HEARTBEAT_MS = 60_000;
export const WORKTREE_BRANCH_PREFIX = "cursor/cloud-agent-";
export const CLOUD_TEST_EXIT_SENTINEL = "K9_CLOUD_TEST_EXIT";

export const CLOUD_TEST_USAGE = `Usage: k9 cloud-test [options] [-- <shell-cmd...>]

Run a shell command in a Grok cloud agent and return its real exit code and output.

Options:
  --repo <dir>         Repository directory (default: current directory)
  --cmd <shell-cmd>    Shell command to execute remotely
  --model <name>       Cloud agent model (default: ${DEFAULT_CLOUD_TEST_MODEL})
  --dirty              Allow uncommitted changes or unpushed commits (pushes temp branch)
  --force              Run even if cloud tests are disabled for this project
  --timeout <sec>      Maximum wait time in seconds (default: ${DEFAULT_CLOUD_TEST_TIMEOUT_SEC})
  --poll <sec>         Status polling interval in seconds (default: ${DEFAULT_CLOUD_TEST_POLL_SEC})
  --keep-branch        Keep temporary cursor/cloud-agent-* branch on origin after run
  --json               Print structured JSON result to stdout
  -h, --help           Show this help message`;

export interface CloudTestCliOptions {
  help: boolean;
  repo: string;
  cmd: string;
  model: string;
  dirty: boolean;
  force: boolean;
  timeoutSec: number;
  pollSec: number;
  keepBranch: boolean;
  json: boolean;
}

export interface CloudTestOptions {
  repo?: string;
  cmd: string;
  model?: string;
  dirty?: boolean;
  force?: boolean;
  configPath?: string;
  timeoutSec?: number;
  pollSec?: number;
  keepBranch?: boolean;
  grokBin?: string;
  heartbeatMs?: number;
  signal?: AbortSignal;
  onStderr?: (line: string) => void;
}

export interface CloudTestResult {
  ok: boolean;
  exitCode: number;
  bcId: string | null;
  url: string | null;
  status: string;
  durationMs: number;
  branch: string | null;
  worktreeBranch: string | null;
  output: string;
  error?: string;
}

export interface ParsedCloudTranscript {
  found: boolean;
  sentinelExitCode: number | null;
  toolExitCode: number | null;
  exitCode: number | null;
  output: string;
  outputRaw: string;
  outputDropped?: boolean;
}

interface GitRepoState {
  ok: true;
  repoRoot: string;
  branch: string;
  dirty: boolean;
  hasOriginBranch: boolean;
  aheadCount: number;
  unpushed: boolean;
}

interface GitRepoError {
  ok: false;
  error: string;
}

interface GrokSendResponse {
  bcId: string;
  url: string | null;
  branch: string | null;
  worktreeBranch: string | null;
}

const TERMINAL_STATUSES = new Set(["FINISHED", "ERROR", "EXPIRED"]);
const SAFE_SHELL_TOKEN = /^[A-Za-z0-9_./:=+@-]+$/;

function shellQuoteToken(token: string): string {
  if (token.length === 0) {
    return "''";
  }
  if (SAFE_SHELL_TOKEN.test(token)) {
    return token;
  }
  return `'${token.replace(/'/g, `'\\''`)}'`;
}

function joinCommandTokens(tokens: string[]): string {
  if (tokens.length === 0) {
    return "";
  }
  if (tokens.length === 1) {
    return tokens[0];
  }
  return tokens.map(shellQuoteToken).join(" ");
}

function parsePositiveNumber(raw: string, flag: string): number {
  const num = Number(raw);
  if (!Number.isFinite(num) || num <= 0) {
    throw new Error(`${flag} must be a positive number, got "${raw}"`);
  }
  return num;
}

export function parseCloudTestArgs(args: string[]): CloudTestCliOptions {
  let repo = process.cwd();
  let cmdFromFlag: string | null = null;
  let model = DEFAULT_CLOUD_TEST_MODEL;
  let dirty = false;
  let force = false;
  let timeoutSec = DEFAULT_CLOUD_TEST_TIMEOUT_SEC;
  let pollSec = DEFAULT_CLOUD_TEST_POLL_SEC;
  let keepBranch = false;
  let json = false;
  let help = false;
  const trailing: string[] = [];
  let afterDoubleDash = false;

  for (let i = 0; i < args.length; i++) {
    const token = args[i];
    if (!afterDoubleDash && token === "--") {
      afterDoubleDash = true;
      continue;
    }
    if (afterDoubleDash) {
      trailing.push(token);
      continue;
    }
    if (token === "-h" || token === "--help") {
      help = true;
      continue;
    }
    if (token === "--dirty") {
      dirty = true;
      continue;
    }
    if (token === "--force") {
      force = true;
      continue;
    }
    if (token === "--keep-branch") {
      keepBranch = true;
      continue;
    }
    if (token === "--json") {
      json = true;
      continue;
    }
    if (token === "--repo" || token === "--model" || token === "--timeout" || token === "--poll" || token === "--cmd") {
      const next = args[i + 1];
      if (next === undefined || (token !== "--cmd" && (!next || next.startsWith("--")))) {
        throw new Error(`${token} needs a value`);
      }
      i += 1;
      if (token === "--repo") {
        repo = next;
      } else if (token === "--model") {
        model = next.trim();
        if (!model) {
          throw new Error("--model cannot be empty");
        }
      } else if (token === "--timeout") {
        timeoutSec = parsePositiveNumber(next, "--timeout");
      } else if (token === "--poll") {
        pollSec = parsePositiveNumber(next, "--poll");
      } else {
        cmdFromFlag = next;
      }
      continue;
    }
    if (token.startsWith("-")) {
      throw new Error(`Unknown option: ${token}`);
    }
    throw new Error(`Unexpected argument: ${token}. Pass the command via --cmd <shell-cmd> or after --`);
  }

  if (help) {
    return {
      help: true,
      repo,
      cmd: "",
      model,
      dirty,
      force,
      timeoutSec,
      pollSec,
      keepBranch,
      json,
    };
  }

  const trailingCmd = joinCommandTokens(trailing).trim();
  const flagCmd = cmdFromFlag?.trim() ?? "";

  if (cmdFromFlag !== null && trailing.length > 0) {
    throw new Error("Pass the command via either --cmd or -- <shell-cmd...>, not both");
  }
  const cmd = flagCmd || trailingCmd;
  if (!cmd) {
    throw new Error("A command is required. Pass --cmd <shell-cmd> or -- <shell-cmd...>");
  }

  return {
    help: false,
    repo,
    cmd,
    model,
    dirty,
    force,
    timeoutSec,
    pollSec,
    keepBranch,
    json,
  };
}

export function resolveGrokBin(override?: string): string {
  const direct = override?.trim() || process.env.K9_GROK_BIN?.trim();
  if (direct) {
    return direct;
  }
  const onPath = Bun.which("grok");
  if (onPath) {
    return onPath;
  }
  const localBin = join(homedir(), ".local", "bin", "grok");
  if (existsSync(localBin)) {
    return localBin;
  }
  return "grok";
}

function chooseHeredocDelimiter(command: string): string {
  const base = "__K9_CLOUD_TEST_CMD__";
  if (!command.includes(base)) {
    return base;
  }
  let counter = 1;
  while (command.includes(`__K9_CLOUD_TEST_CMD_${counter}__`)) {
    counter += 1;
  }
  return `__K9_CLOUD_TEST_CMD_${counter}__`;
}

export function buildCloudTestPrompt(command: string): string {
  const delimiter = chooseHeredocDelimiter(command);
  const step1 = [
    `bash <<'${delimiter}'`,
    "rm -f /tmp/k9-cloud-test.log /tmp/k9-cloud-test-result.txt",
    "(",
    command,
    ") > /tmp/k9-cloud-test.log 2>&1",
    "rc=$?",
    "{",
    `  echo "${CLOUD_TEST_EXIT_SENTINEL}=$rc"`,
    '  if [ "$rc" -ne 0 ]; then',
    '    echo "--- K9_CLOUD_TEST_FAILURES ---"',
    '    grep -nE "(error:|FAIL|failed|Assertion|fatal error|BUILD FAILED|TEST FAILED)" /tmp/k9-cloud-test.log | tail -n 80 || true',
    "  fi",
    '  echo "--- K9_CLOUD_TEST_TAIL ---"',
    "  tail -n 120 /tmp/k9-cloud-test.log || true",
    "} > /tmp/k9-cloud-test-result.txt",
    "exit 0",
    delimiter,
  ].join("\n");

  const step2 = `cat /tmp/k9-cloud-test-result.txt; rc=$(sed -n 's/^${CLOUD_TEST_EXIT_SENTINEL}=//p' /tmp/k9-cloud-test-result.txt | tail -n 1); exit "\${rc:-1}"`;

  return [
    "You are a strict non-interactive test runner.",
    "Rules:",
    "- Do NOT edit, create, or delete any repository files.",
    "- Do NOT create git commits, branches, or pull requests.",
    "- Do NOT inspect files, explore the repository, retry, debug, or run any extra commands.",
    "- Execute ONLY Step 1 then Step 2 below in order via run_terminal_cmd, then stop immediately and reply with K9_CLOUD_TEST_EXIT=<rc>.",
    "",
    "Step 1 (run command and capture result):",
    "```bash",
    step1,
    "```",
    "",
    "Step 2 (print captured result and exit with the real exit code):",
    "```bash",
    step2,
    "```",
  ].join("\n");
}

function parseJsonObject(raw: string): Record<string, unknown> | null {
  const trimmed = raw.trim();
  if (!trimmed) {
    return null;
  }
  try {
    const parsed = JSON.parse(trimmed);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
  } catch {}

  const lines = trimmed.split(/\r?\n/).reverse();
  for (const line of lines) {
    const candidate = line.trim();
    if (!candidate.startsWith("{") || !candidate.endsWith("}")) {
      continue;
    }
    try {
      const parsed = JSON.parse(candidate);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        return parsed as Record<string, unknown>;
      }
    } catch {}
  }
  return null;
}

export function extractSentinelExitCode(text: string): number | null {
  if (!text) {
    return null;
  }
  const anchored = new RegExp(`(?:^|\\r?\\n)${CLOUD_TEST_EXIT_SENTINEL}=(\\d+)\\b`, "g");
  let last: number | null = null;
  for (const match of text.matchAll(anchored)) {
    const parsed = Number(match[1]);
    if (Number.isInteger(parsed)) {
      last = parsed;
    }
  }
  if (last !== null) {
    return last;
  }
  const fallback = new RegExp(`${CLOUD_TEST_EXIT_SENTINEL}=(\\d+)`, "g");
  for (const match of text.matchAll(fallback)) {
    const parsed = Number(match[1]);
    if (Number.isInteger(parsed)) {
      last = parsed;
    }
  }
  return last;
}

interface ToolResultPayload {
  tool_name?: unknown;
  tool_result?: {
    resultType?: unknown;
    value?: {
      exitCode?: unknown;
      output?: unknown;
      outputRaw?: unknown;
      contents?: unknown;
      content?: unknown;
    };
  };
}

function isSupportedToolPayload(record: Record<string, unknown>): boolean {
  if (record.tool_name === "run_terminal_cmd" || record.tool_name === "read_file") {
    return true;
  }
  const toolResult = record.tool_result;
  if (toolResult && typeof toolResult === "object" && !Array.isArray(toolResult)) {
    const resultType = (toolResult as { resultType?: unknown }).resultType;
    if (resultType === "runTerminalCommandV2Result" || resultType === "readFileResult") {
      return true;
    }
  }
  return false;
}

function extractToolPayloads(entry: Record<string, unknown>): ToolResultPayload[] {
  const payloads: ToolResultPayload[] = [];
  if (isSupportedToolPayload(entry)) {
    payloads.push(entry as unknown as ToolResultPayload);
  }
  const message = entry.message;
  if (message && typeof message === "object" && !Array.isArray(message)) {
    const content = (message as { content?: unknown }).content;
    if (Array.isArray(content)) {
      for (const item of content) {
        if (!item || typeof item !== "object") {
          continue;
        }
        const record = item as Record<string, unknown>;
        if (isSupportedToolPayload(record)) {
          payloads.push(record as unknown as ToolResultPayload);
          continue;
        }
        const text = record.text;
        if (typeof text === "string") {
          const parsed = parseJsonObject(text);
          if (parsed && isSupportedToolPayload(parsed)) {
            payloads.push(parsed as unknown as ToolResultPayload);
          }
        } else if (text && typeof text === "object" && !Array.isArray(text)) {
          const nested = text as Record<string, unknown>;
          if (isSupportedToolPayload(nested)) {
            payloads.push(nested as unknown as ToolResultPayload);
          }
        }
      }
    }
  }
  return payloads;
}

interface TranscriptCandidate {
  sentinelExitCode: number | null;
  toolExitCode: number | null;
  output: string;
  outputRaw: string;
  outputDropped: boolean;
}

export function parseCloudTranscript(jsonl: string): ParsedCloudTranscript {
  let lastSentinel: TranscriptCandidate | null = null;
  let lastTerminal: TranscriptCandidate | null = null;

  for (const rawLine of jsonl.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) {
      continue;
    }
    let entry: unknown;
    try {
      entry = JSON.parse(line);
    } catch {
      continue;
    }
    if (!entry || typeof entry !== "object" || Array.isArray(entry)) {
      continue;
    }
    const obj = entry as Record<string, unknown>;
    if (obj.role !== "tool") {
      continue;
    }
    for (const payload of extractToolPayloads(obj)) {
      const value = payload.tool_result?.value;
      if (!value || typeof value !== "object") {
        continue;
      }
      const isReadFile =
        payload.tool_name === "read_file" || payload.tool_result?.resultType === "readFileResult";

      if (isReadFile) {
        const contents =
          typeof value.contents === "string"
            ? value.contents
            : typeof value.content === "string"
              ? value.content
              : "";
        const sentinelExitCode = extractSentinelExitCode(contents);
        if (sentinelExitCode !== null) {
          lastSentinel = {
            sentinelExitCode,
            toolExitCode: null,
            output: contents,
            outputRaw: contents,
            outputDropped: false,
          };
        }
        continue;
      }

      const output = typeof value.output === "string" ? value.output : "";
      const outputRaw = typeof value.outputRaw === "string" ? value.outputRaw : "";
      const sentinelExitCode = extractSentinelExitCode(output) ?? extractSentinelExitCode(outputRaw);
      const toolExitCode =
        typeof value.exitCode === "number" && Number.isInteger(value.exitCode)
          ? value.exitCode
          : null;
      const outputDropped = sentinelExitCode === null && output === "" && outputRaw === "";
      const candidate: TranscriptCandidate = {
        sentinelExitCode,
        toolExitCode,
        output: output || outputRaw,
        outputRaw,
        outputDropped,
      };
      lastTerminal = candidate;
      if (sentinelExitCode !== null) {
        lastSentinel = candidate;
      }
    }
  }

  const chosen = lastSentinel ?? lastTerminal;
  if (!chosen) {
    return {
      found: false,
      sentinelExitCode: null,
      toolExitCode: null,
      exitCode: null,
      output: "",
      outputRaw: "",
      outputDropped: false,
    };
  }

  const exitCode = chosen.outputDropped ? null : (chosen.sentinelExitCode ?? chosen.toolExitCode);
  return {
    found: true,
    sentinelExitCode: chosen.sentinelExitCode,
    toolExitCode: chosen.toolExitCode,
    exitCode,
    output: chosen.output,
    outputRaw: chosen.outputRaw,
    outputDropped: chosen.outputDropped,
  };
}

async function inspectGitRepo(repoDir: string): Promise<GitRepoState | GitRepoError> {
  if (!existsSync(repoDir)) {
    return { ok: false, error: `Repository directory does not exist: ${repoDir}` };
  }
  const top = await runCommand(["git", "-C", repoDir, "rev-parse", "--show-toplevel"], { timeoutMs: 15_000 });
  if (top.exitCode !== 0 || !top.stdout.trim()) {
    return { ok: false, error: `Not a git repository: ${repoDir}` };
  }
  const repoRoot = top.stdout.trim();

  const branchRes = await runCommand(["git", "-C", repoRoot, "symbolic-ref", "--quiet", "--short", "HEAD"], {
    timeoutMs: 15_000,
  });
  const branch = branchRes.stdout.trim();
  if (branchRes.exitCode !== 0 || !branch) {
    return { ok: false, error: "Refusing to run on detached HEAD. Check out a branch first." };
  }

  const statusRes = await runCommand(["git", "-C", repoRoot, "status", "--porcelain"], { timeoutMs: 15_000 });
  if (statusRes.exitCode !== 0) {
    return { ok: false, error: `Failed to check git status: ${statusRes.stderr.trim() || "unknown error"}` };
  }
  const dirty = statusRes.stdout.trim().length > 0;

  const originRef = `refs/remotes/origin/${branch}`;
  const originRes = await runCommand(["git", "-C", repoRoot, "rev-parse", "--verify", "--quiet", originRef], {
    timeoutMs: 15_000,
  });
  const hasOriginBranch = originRes.exitCode === 0;

  let aheadCount = 0;
  let unpushed = !hasOriginBranch;
  if (hasOriginBranch) {
    const aheadRes = await runCommand(["git", "-C", repoRoot, "rev-list", "--count", `${originRef}..HEAD`], {
      timeoutMs: 15_000,
    });
    if (aheadRes.exitCode !== 0) {
      return {
        ok: false,
        error: `Failed to compare HEAD against origin/${branch}: ${aheadRes.stderr.trim() || "unknown error"}`,
      };
    }
    aheadCount = Number(aheadRes.stdout.trim()) || 0;
    unpushed = aheadCount > 0;
  }

  return {
    ok: true,
    repoRoot,
    branch,
    dirty,
    hasOriginBranch,
    aheadCount,
    unpushed,
  };
}

function parseSendResponse(stdout: string): GrokSendResponse | null {
  const parsed = parseJsonObject(stdout);
  if (!parsed) {
    return null;
  }
  const bcId = typeof parsed.bcId === "string" ? parsed.bcId.trim() : "";
  if (!bcId) {
    return null;
  }
  const url = typeof parsed.url === "string" && parsed.url.trim() ? parsed.url.trim() : null;
  const branch = typeof parsed.branch === "string" && parsed.branch.trim() ? parsed.branch.trim() : null;
  const worktreeBranch =
    typeof parsed.worktreeBranch === "string" && parsed.worktreeBranch.trim()
      ? parsed.worktreeBranch.trim()
      : null;
  return { bcId, url, branch, worktreeBranch };
}

function sleepAbortable(ms: number, signal?: AbortSignal): Promise<void> {
  if (ms <= 0 || signal?.aborted) {
    return Promise.resolve();
  }
  return new Promise((resolveSleep) => {
    const onAbort = () => {
      clearTimeout(timer);
      resolveSleep();
    };
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolveSleep();
    }, ms);
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

async function deleteTempBranch(
  repoRoot: string,
  worktreeBranch: string,
  emitStderr: (line: string) => void
): Promise<void> {
  const res = await runCommand(["git", "-C", repoRoot, "push", "origin", "--delete", worktreeBranch], {
    timeoutMs: 30_000,
  });
  if (res.exitCode === 0) {
    emitStderr(`[k9 cloud-test] Deleted temporary branch ${worktreeBranch}`);
  } else {
    emitStderr(
      `[k9 cloud-test] Warning: failed to delete temporary branch ${worktreeBranch}: ${res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`}`
    );
  }
}

function loadConfiguredCloudTestPolicy(
  repoRoot: string,
  configPath?: string
): { projectId: string; policy: RepoPolicy } | null {
  const path =
    configPath ??
    (process.env.K9_HOME ? join(resolve(expandHome(process.env.K9_HOME)), "config.toml") : CONFIG_PATH);
  if (!existsSync(path)) {
    return null;
  }
  try {
    const config = parseConfig(readFileSync(path, "utf8"));
    const repo = repoForCwd(config, repoRoot);
    if (!repo) {
      return null;
    }
    const project = findProject(config, repo.project_id);
    return {
      projectId: repo.project_id,
      policy: repoPolicy(config, project, repo),
    };
  } catch {
    return null;
  }
}

export async function runCloudTest(options: CloudTestOptions): Promise<CloudTestResult> {
  const startedAt = Date.now();
  const repoDir = resolve(expandHome(options.repo ?? process.cwd()));
  const model = options.model ?? DEFAULT_CLOUD_TEST_MODEL;
  const dirty = Boolean(options.dirty);
  const force = Boolean(options.force);
  const timeoutSec = options.timeoutSec ?? DEFAULT_CLOUD_TEST_TIMEOUT_SEC;
  const pollSec = options.pollSec ?? DEFAULT_CLOUD_TEST_POLL_SEC;
  const keepBranch = Boolean(options.keepBranch);
  const heartbeatMs = options.heartbeatMs ?? DEFAULT_CLOUD_TEST_HEARTBEAT_MS;
  const emitStderr = options.onStderr ?? ((line: string) => process.stderr.write(`${line}\n`));

  const gitState = await inspectGitRepo(repoDir);
  if (!gitState.ok) {
    return {
      ok: false,
      exitCode: 2,
      bcId: null,
      url: null,
      status: "REFUSED",
      durationMs: Date.now() - startedAt,
      branch: null,
      worktreeBranch: null,
      output: "",
      error: gitState.error,
    };
  }

  if (!force) {
    const configured = loadConfiguredCloudTestPolicy(gitState.repoRoot, options.configPath);
    if (configured && configured.policy.effective_cloud_test !== "cloud") {
      return {
        ok: false,
        exitCode: 2,
        bcId: null,
        url: null,
        status: "DISABLED",
        durationMs: Date.now() - startedAt,
        branch: gitState.branch,
        worktreeBranch: null,
        output: "",
        error: `Cloud tests are set to ${configured.policy.effective_cloud_test} for project "${configured.projectId}" (${configured.policy.cloud_test_source}). Run tests locally, enable with "k9 project cloud-test ${configured.projectId} cloud", or pass --force.`,
      };
    }
  }

  if ((gitState.dirty || gitState.unpushed) && !dirty) {
    const reasons: string[] = [];
    if (gitState.dirty) {
      reasons.push("working tree has uncommitted changes");
    }
    if (!gitState.hasOriginBranch) {
      reasons.push(`branch "${gitState.branch}" is not pushed to origin/${gitState.branch}`);
    } else if (gitState.aheadCount > 0) {
      reasons.push(`branch "${gitState.branch}" is ${gitState.aheadCount} commit(s) ahead of origin/${gitState.branch}`);
    }
    return {
      ok: false,
      exitCode: 2,
      bcId: null,
      url: null,
      status: "REFUSED",
      durationMs: Date.now() - startedAt,
      branch: gitState.branch,
      worktreeBranch: null,
      output: "",
      error: `Refusing to launch cloud test: ${reasons.join(" and ")}. Push first or pass --dirty.`,
    };
  }

  const grokBin = resolveGrokBin(options.grokBin);
  const prompt = buildCloudTestPrompt(options.cmd);
  const shouldPush = dirty && gitState.unpushed;
  const sendArgs = ["--trust", "cloud", "send", "--model", model, "--format", "json"];
  if (shouldPush) {
    sendArgs.push("--push");
  }
  sendArgs.push("-m", prompt);

  const sendRes = await runCommand([grokBin, ...sendArgs], {
    cwd: gitState.repoRoot,
    timeoutMs: 120_000,
  });
  if (sendRes.exitCode !== 0) {
    return {
      ok: false,
      exitCode: 1,
      bcId: null,
      url: null,
      status: "SEND_FAILED",
      durationMs: Date.now() - startedAt,
      branch: gitState.branch,
      worktreeBranch: null,
      output: "",
      error: `grok cloud send failed (exit ${sendRes.exitCode}): ${sendRes.stderr.trim() || sendRes.stdout.trim() || "unknown error"}`,
    };
  }

  const sent = parseSendResponse(sendRes.stdout);
  if (!sent) {
    return {
      ok: false,
      exitCode: 1,
      bcId: null,
      url: null,
      status: "SEND_FAILED",
      durationMs: Date.now() - startedAt,
      branch: gitState.branch,
      worktreeBranch: null,
      output: "",
      error: `Failed to parse grok cloud send JSON output: ${sendRes.stdout.trim().slice(0, 400)}`,
    };
  }

  const bcId = sent.bcId;
  const url = sent.url;
  const branch = sent.branch ?? gitState.branch;
  const worktreeBranch = sent.worktreeBranch;

  emitStderr(`[k9 cloud-test] Started ${bcId}${url ? ` (${url})` : ""}`);

  const timeoutMs = timeoutSec * 1000;
  const pollMs = pollSec * 1000;
  const deadline = startedAt + timeoutMs;
  let lastHeartbeatAt = startedAt;
  let currentStatus = "RUNNING";
  let consecutivePollErrors = 0;

  try {
    while (true) {
      if (options.signal?.aborted) {
        return {
          ok: false,
          exitCode: 130,
          bcId,
          url,
          status: "ABORTED",
          durationMs: Date.now() - startedAt,
          branch,
          worktreeBranch,
          output: "",
          error: `Cloud test ${bcId} interrupted`,
        };
      }

      const getRes = await runCommand([grokBin, "cloud", "get", bcId, "--format", "json"], {
        cwd: gitState.repoRoot,
        timeoutMs: 60_000,
      });

      if (getRes.exitCode !== 0) {
        consecutivePollErrors += 1;
        emitStderr(
          `[k9 cloud-test] Poll warning (${consecutivePollErrors}/3): ${getRes.stderr.trim() || getRes.stdout.trim() || `exit ${getRes.exitCode}`}`
        );
        if (consecutivePollErrors >= 3) {
          return {
            ok: false,
            exitCode: 1,
            bcId,
            url,
            status: "POLL_ERROR",
            durationMs: Date.now() - startedAt,
            branch,
            worktreeBranch,
            output: "",
            error: `grok cloud get ${bcId} failed 3 times consecutively: ${getRes.stderr.trim() || getRes.stdout.trim() || `exit ${getRes.exitCode}`}`,
          };
        }
      } else {
        const info = parseJsonObject(getRes.stdout);
        const rawStatus = typeof info?.status === "string" ? info.status.trim().toUpperCase() : "";
        if (!rawStatus) {
          consecutivePollErrors += 1;
          emitStderr(`[k9 cloud-test] Poll warning (${consecutivePollErrors}/3): missing status in response`);
          if (consecutivePollErrors >= 3) {
            return {
              ok: false,
              exitCode: 1,
              bcId,
              url,
              status: "POLL_ERROR",
              durationMs: Date.now() - startedAt,
              branch,
              worktreeBranch,
              output: "",
              error: `Failed to parse status from grok cloud get ${bcId}`,
            };
          }
        } else {
          consecutivePollErrors = 0;
          currentStatus = rawStatus;
          if (TERMINAL_STATUSES.has(currentStatus)) {
            break;
          }
        }
      }

      const now = Date.now();
      if (now >= deadline) {
        return {
          ok: false,
          exitCode: 124,
          bcId,
          url,
          status: "TIMEOUT",
          durationMs: now - startedAt,
          branch,
          worktreeBranch,
          output: "",
          error: `Timed out after ${timeoutSec}s waiting for ${bcId} (last status: ${currentStatus})`,
        };
      }

      const nextPollAt = Math.min(now + pollMs, deadline);
      while (Date.now() < nextPollAt && !options.signal?.aborted) {
        const tickNow = Date.now();
        if (tickNow - lastHeartbeatAt >= heartbeatMs) {
          const elapsedSec = Math.floor((tickNow - startedAt) / 1000);
          emitStderr(`[k9 cloud-test] ${bcId} status=${currentStatus} elapsed=${elapsedSec}s`);
          lastHeartbeatAt = tickNow;
        }
        const nextHeartbeatAt = lastHeartbeatAt + heartbeatMs;
        const sleepUntil = Math.min(nextPollAt, nextHeartbeatAt, deadline);
        await sleepAbortable(Math.max(1, sleepUntil - Date.now()), options.signal);
      }

      const postSleepNow = Date.now();
      if (postSleepNow - lastHeartbeatAt >= heartbeatMs && !options.signal?.aborted) {
        const elapsedSec = Math.floor((postSleepNow - startedAt) / 1000);
        emitStderr(`[k9 cloud-test] ${bcId} status=${currentStatus} elapsed=${elapsedSec}s`);
        lastHeartbeatAt = postSleepNow;
      }
    }

    const transcriptRes = await runCommand([grokBin, "cloud", "transcript", bcId, "--stdout"], {
      cwd: gitState.repoRoot,
      timeoutMs: 60_000,
    });
    if (transcriptRes.exitCode !== 0) {
      return {
        ok: false,
        exitCode: 1,
        bcId,
        url,
        status: currentStatus,
        durationMs: Date.now() - startedAt,
        branch,
        worktreeBranch,
        output: "",
        error: `Failed to fetch transcript for ${bcId}: ${transcriptRes.stderr.trim() || transcriptRes.stdout.trim() || `exit ${transcriptRes.exitCode}`}`,
      };
    }

    const parsed = parseCloudTranscript(transcriptRes.stdout);
    const durationMs = Date.now() - startedAt;

    if (currentStatus !== "FINISHED") {
      const exitCode = parsed.exitCode !== null && parsed.exitCode !== 0 ? parsed.exitCode : 1;
      return {
        ok: false,
        exitCode,
        bcId,
        url,
        status: currentStatus,
        durationMs,
        branch,
        worktreeBranch,
        output: parsed.output,
        error: `Cloud agent ${bcId} ended with status ${currentStatus}`,
      };
    }

    if (!parsed.found) {
      return {
        ok: false,
        exitCode: 1,
        bcId,
        url,
        status: currentStatus,
        durationMs,
        branch,
        worktreeBranch,
        output: "",
        error: `Cloud agent ${bcId} finished without a run_terminal_cmd result in transcript`,
      };
    }

    if (parsed.exitCode === null) {
      const reason = parsed.outputDropped
        ? `Cloud agent ${bcId} terminal output was dropped/empty and ${CLOUD_TEST_EXIT_SENTINEL} sentinel was missing`
        : `Cloud agent ${bcId} terminal result contained no exit code`;
      return {
        ok: false,
        exitCode: 1,
        bcId,
        url,
        status: currentStatus,
        durationMs,
        branch,
        worktreeBranch,
        output: parsed.output,
        error: reason,
      };
    }

    return {
      ok: parsed.exitCode === 0,
      exitCode: parsed.exitCode,
      bcId,
      url,
      status: currentStatus,
      durationMs,
      branch,
      worktreeBranch,
      output: parsed.output,
    };
  } finally {
    if (!keepBranch && worktreeBranch && worktreeBranch.startsWith(WORKTREE_BRANCH_PREFIX)) {
      await deleteTempBranch(gitState.repoRoot, worktreeBranch, emitStderr);
    }
  }
}
