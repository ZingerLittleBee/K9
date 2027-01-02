import { randomUUID } from "node:crypto";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  realpathSync,
  renameSync,
  rmSync,
  statSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, join, resolve, sep } from "node:path";
import { CloudTestReport } from "./cloud-test-report";
import { parseConfig } from "./config";
import { runCommand } from "./exec";
import { hubAccess, hubText } from "./hub";
import { CONFIG_PATH, K9_HOME, expandHome } from "./paths";
import { findProject, findRepo, repoForCwd, repoPolicy } from "./projects";
import type { CloudTestSlotRunStatus, CloudTestSlotStatus, K9Config, RepoPolicy, TaskRecord } from "./types";

export const DEFAULT_CLOUD_TEST_MODEL = "grok-4.7";
export const DEFAULT_CLOUD_TEST_TIMEOUT_SEC = 1800;
const CLOUD_MACHINE_OVERHEAD_SEC = 240;
export const DEFAULT_CLOUD_TEST_POLL_SEC = 10;
export const DEFAULT_CLOUD_TEST_HEARTBEAT_MS = 60_000;
export const DEFAULT_CLOUD_TEST_MAX_CONCURRENCY = 2;
export const DEFAULT_CLOUD_TEST_SLOT_POLL_MS = 250;
export const WORKTREE_BRANCH_PREFIX = "cursor/cloud-agent-";
export const CLOUD_TEST_EXIT_SENTINEL = "K9_CLOUD_TEST_EXIT";
const CLOUD_TEST_SECTION = "--- K9_CLOUD_TEST_";

export const CLOUD_TEST_USAGE = `Usage: k9 cloud-test [options] [-- <shell-cmd...>]

Run a shell command in a Grok cloud agent and return its real exit code and output.

Options:
  --repo <dir>           Repository directory (default: current directory)
  --cmd <shell-cmd>      Shell command to execute remotely
  --model <name>         Cloud agent model (default: ${DEFAULT_CLOUD_TEST_MODEL})
  --dirty                Allow uncommitted changes or commits GitHub does not have (pushes temp branch)
  --force                Run even if cloud tests are disabled for this project
  --max-concurrency <n>  Max concurrent cloud test instances (default: ${DEFAULT_CLOUD_TEST_MAX_CONCURRENCY})
  --timeout <sec>        Maximum wait time in seconds (default: ${DEFAULT_CLOUD_TEST_TIMEOUT_SEC}); the command itself is
                         stopped up to ${CLOUD_MACHINE_OVERHEAD_SEC}s earlier, so its log still comes back
  --poll <sec>           Status polling interval in seconds (default: ${DEFAULT_CLOUD_TEST_POLL_SEC})
  --keep-branch          Keep temporary cursor/cloud-agent-* branch on origin after run
  --json                 Print structured JSON result to stdout
  -h, --help             Show this help message`;

export interface CloudTestCliOptions {
  help: boolean;
  repo: string;
  cmd: string;
  model: string;
  dirty: boolean;
  force: boolean;
  maxConcurrency?: number;
  timeoutSec: number;
  pollSec: number;
  keepBranch: boolean;
  json: boolean;
}

export interface CloudTestOptions {
  repo?: string;
  cmd: string;
  taskId?: string;
  model?: string;
  dirty?: boolean;
  force?: boolean;
  maxConcurrency?: number;
  configPath?: string;
  slotsDir?: string;
  slotPollMs?: number;
  timeoutSec?: number;
  pollSec?: number;
  keepBranch?: boolean;
  grokBin?: string;
  heartbeatMs?: number;
  signal?: AbortSignal;
  onStderr?: (line: string) => void;
}

export interface CloudTestSlotRecord {
  slot: number;
  pid: number;
  startedAt: string;
  repo: string;
  cmd: string;
  taskId: string | null;
  projectId: string | null;
  repoKey: string | null;
  bcId: string | null;
  url: string | null;
  status: CloudTestSlotRunStatus;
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

interface CloudTestReporting {
  report: CloudTestReport | null;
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

function parsePositiveInteger(raw: string, flag: string): number {
  const num = Number(raw);
  if (!Number.isInteger(num) || num < 1) {
    throw new Error(`${flag} must be a positive integer, got "${raw}"`);
  }
  return num;
}

export function parseCloudTestArgs(args: string[]): CloudTestCliOptions {
  let repo = process.cwd();
  let cmdFromFlag: string | null = null;
  let model = DEFAULT_CLOUD_TEST_MODEL;
  let dirty = false;
  let force = false;
  let maxConcurrency: number | undefined;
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
    if (
      token === "--repo" ||
      token === "--model" ||
      token === "--max-concurrency" ||
      token === "--timeout" ||
      token === "--poll" ||
      token === "--cmd"
    ) {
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
      } else if (token === "--max-concurrency") {
        maxConcurrency = parsePositiveInteger(next, "--max-concurrency");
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
      ...(maxConcurrency !== undefined ? { maxConcurrency } : {}),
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
    ...(maxConcurrency !== undefined ? { maxConcurrency } : {}),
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

export interface CloudTestCheckout {
  repoName: string;
  commit: string | null;
}

function cloudCheckoutLines(checkout: CloudTestCheckout): string[] {
  const named = shellQuoteToken(checkout.repoName);
  const lines = [
    `repo="$(git rev-parse --show-toplevel 2>/dev/null || ls -d "$HOME/agent/repos"/${named} /workspace 2>/dev/null | head -n 1)"`,
    '[ -n "$repo" ] && cd "$repo" || { echo "error: no checkout of the repository on the cloud machine"; exit 97; }',
  ];
  if (checkout.commit) {
    lines.push(
      `git fetch -q origin ${checkout.commit} && git checkout -q --detach ${checkout.commit} || { echo "error: could not check out ${checkout.commit} on the cloud machine"; exit 98; }`
    );
  }
  return lines;
}

function cloudCommandLimitSec(remainingSec: number): number {
  return Math.max(1, Math.floor(Math.max(remainingSec / 2, remainingSec - CLOUD_MACHINE_OVERHEAD_SEC)));
}

export function buildCloudTestPrompt(
  command: string,
  checkout: CloudTestCheckout | null = null,
  limitSec: number = cloudCommandLimitSec(DEFAULT_CLOUD_TEST_TIMEOUT_SEC)
): string {
  const delimiter = chooseHeredocDelimiter(command);
  const step1 = [
    `cat > /tmp/k9-cloud-test.sh <<'${delimiter}'`,
    "rm -f /tmp/k9-cloud-test.log /tmp/k9-cloud-test-result.txt",
    'process_tree() { echo "$1"; for child in $(pgrep -P "$1" 2>/dev/null); do process_tree "$child"; done; }',
    "(",
    ...(checkout ? cloudCheckoutLines(checkout) : []),
    command,
    ") < /dev/null > /tmp/k9-cloud-test.log 2>&1 &",
    "pid=$!",
    `end=$((SECONDS + ${limitSec}))`,
    'while kill -0 "$pid" 2>/dev/null && [ "$SECONDS" -lt "$end" ]; do sleep 1; done',
    'if kill -0 "$pid" 2>/dev/null; then',
    '  kill -KILL $(process_tree "$pid") 2>/dev/null',
    `  echo "error: stopped on the cloud machine after ${limitSec}s, the command was still running" >> /tmp/k9-cloud-test.log`,
    "  rc=124",
    "else",
    '  wait "$pid"',
    "  rc=$?",
    "fi",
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
    "bash /tmp/k9-cloud-test.sh",
  ].join("\n");

  const step2 = `cat /tmp/k9-cloud-test-result.txt || echo "${CLOUD_TEST_EXIT_SENTINEL}=1"`;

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
    "Step 2 (print captured result):",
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
  const header = text.split(CLOUD_TEST_SECTION, 1)[0];
  const anchored = new RegExp(`(?:^|\\r?\\n)${CLOUD_TEST_EXIT_SENTINEL}=(\\d+)\\b`, "g");
  let last: number | null = null;
  for (const match of header.matchAll(anchored)) {
    const parsed = Number(match[1]);
    if (Number.isInteger(parsed)) {
      last = parsed;
    }
  }
  if (last !== null) {
    return last;
  }
  const fallback = new RegExp(`${CLOUD_TEST_EXIT_SENTINEL}=(\\d+)`, "g");
  for (const match of header.matchAll(fallback)) {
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

function lastAgentMessage(jsonl: string): string {
  for (const line of jsonl.split(/\r?\n/).reverse()) {
    const entry = parseJsonObject(line);
    const content = entry?.role === "assistant" ? (entry.message as { content?: unknown } | undefined)?.content : null;
    const text = Array.isArray(content) ? content.map((item) => (typeof item?.text === "string" ? item.text : "")).join(" ") : "";
    if (text.trim()) {
      return text.replace(/\s+/g, " ").trim().slice(0, 400);
    }
  }
  return "";
}

export function parseCloudTranscript(jsonl: string): ParsedCloudTranscript {
  let lastResult: TranscriptCandidate | null = null;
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
          lastResult = contents.includes(CLOUD_TEST_SECTION) ? lastSentinel : lastResult;
        }
        continue;
      }

      const output = typeof value.output === "string" ? value.output : "";
      const outputRaw = typeof value.outputRaw === "string" ? value.outputRaw : "";
      const sentinelExitCode = extractSentinelExitCode(output) ?? extractSentinelExitCode(outputRaw);
      const isResult = output.includes(CLOUD_TEST_SECTION) || outputRaw.includes(CLOUD_TEST_SECTION);
      const toolExitCode =
        typeof value.exitCode === "number" && Number.isInteger(value.exitCode) && !isResult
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
        lastResult = isResult ? candidate : lastResult;
      }
    }
  }

  const chosen = lastResult ?? lastSentinel ?? lastTerminal;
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

interface RemoteCommit {
  sha: string;
  defaultBranch: string;
}

async function findHeadOnOrigin(repoRoot: string): Promise<RemoteCommit | null> {
  const [headRes, refsRes] = await Promise.all([
    runCommand(["git", "-C", repoRoot, "rev-parse", "HEAD"], { timeoutMs: 15_000 }),
    runCommand(["git", "-C", repoRoot, "ls-remote", "--symref", "origin"], { timeoutMs: 30_000 }),
  ]);
  const sha = headRes.stdout.trim();
  const defaultBranch = /^ref: refs\/heads\/(\S+)\tHEAD$/m.exec(refsRes.stdout)?.[1];
  if (headRes.exitCode !== 0 || refsRes.exitCode !== 0 || !sha || !defaultBranch) {
    return null;
  }
  const known = refsRes.stdout
    .split("\n")
    .some((line) => line.startsWith(`${sha}\trefs/heads/`) || (line.startsWith(`${sha}\trefs/pull/`) && line.endsWith("/head")));
  return known ? { sha, defaultBranch } : null;
}

async function originUrl(repoRoot: string): Promise<string> {
  const res = await runCommand(["git", "-C", repoRoot, "remote", "get-url", "origin"], { timeoutMs: 15_000 });
  return res.stdout.trim();
}

async function createDefaultBranchClone(repoRoot: string, origin: string, branch: string): Promise<string> {
  const dir = mkdtempSync(join(tmpdir(), "k9-cloud-send-"));
  const objects = await runCommand(
    ["git", "-C", repoRoot, "rev-parse", "--path-format=absolute", "--git-path", "objects"],
    { timeoutMs: 15_000 }
  );
  const steps = [
    ["init", "-q", "-b", branch],
    ["remote", "add", "origin", origin],
    ["fetch", "-q", "--no-tags", "origin", `+refs/heads/${branch}:refs/remotes/origin/${branch}`],
    ["sparse-checkout", "set", "--no-cone", "/.gitignore"],
    ["checkout", "-q", "-B", branch, "--track", `origin/${branch}`],
  ];
  for (const [index, step] of steps.entries()) {
    const res = await runCommand(["git", "-C", dir, ...step], { timeoutMs: 120_000 });
    if (res.exitCode !== 0) {
      rmSync(dir, { recursive: true, force: true });
      throw new Error(`git ${step[0]} failed: ${res.stderr.trim() || `exit ${res.exitCode}`}`);
    }
    if (index === 0 && objects.exitCode === 0) {
      writeFileSync(join(dir, ".git", "objects", "info", "alternates"), `${objects.stdout.trim()}\n`);
    }
  }
  return dir;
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

function resolveK9Home(): string {
  return process.env.K9_HOME ? resolve(expandHome(process.env.K9_HOME)) : K9_HOME;
}

export function cloudTestSlotsDir(k9Home?: string): string {
  const home = k9Home ? resolve(expandHome(k9Home)) : resolveK9Home();
  return join(home, "runtime", "cloud-test-slots");
}

function normalizeRealPath(inputPath: string): string {
  const resolved = resolve(expandHome(inputPath));
  try {
    return realpathSync(resolved);
  } catch {
    return resolved;
  }
}

function nonEmptyString(value: unknown): string | null {
  if (typeof value !== "string") {
    return null;
  }
  const trimmed = value.trim();
  return trimmed ? trimmed : null;
}

function loadBestEffortConfig(configPath?: string): K9Config | null {
  const path = configPath ?? (process.env.K9_HOME ? join(resolveK9Home(), "config.toml") : CONFIG_PATH);
  if (!existsSync(path)) {
    return null;
  }
  try {
    return parseConfig(readFileSync(path, "utf8"));
  } catch {
    return null;
  }
}

function configuredPolicyForRepo(
  config: K9Config | null,
  repoRoot: string
): { projectId: string; repoKey: string; policy: RepoPolicy } | null {
  if (!config) {
    return null;
  }
  const repo = repoForCwd(config, repoRoot);
  if (!repo) {
    return null;
  }
  const project = findProject(config, repo.project_id);
  return {
    projectId: repo.project_id,
    repoKey: repo.key,
    policy: repoPolicy(config, project, repo),
  };
}

export function resolveCloudTestMaxConcurrency(
  optionValue: number | undefined,
  config: K9Config | null
): number {
  if (optionValue !== undefined && Number.isInteger(optionValue) && optionValue >= 1) {
    return optionValue;
  }
  const envRaw = process.env.K9_CLOUD_TEST_MAX_CONCURRENCY?.trim();
  if (envRaw) {
    const parsed = Number(envRaw);
    if (Number.isInteger(parsed) && parsed >= 1) {
      return parsed;
    }
  }
  if (config?.cloud_test_max_concurrency !== undefined && config.cloud_test_max_concurrency >= 1) {
    return config.cloud_test_max_concurrency;
  }
  return DEFAULT_CLOUD_TEST_MAX_CONCURRENCY;
}

function isPidAlive(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) {
    return false;
  }
  try {
    process.kill(pid, 0);
    return true;
  } catch (err) {
    const code = (err as NodeJS.ErrnoException).code;
    return code === "EPERM";
  }
}

const SLOT_LOCK_FILENAME = /^slot-(\d+)\.lock$/;

export function listActiveCloudTests(k9Home?: string): CloudTestSlotRecord[] {
  const slotsDir = cloudTestSlotsDir(k9Home);
  if (!existsSync(slotsDir)) {
    return [];
  }
  let entries: string[];
  try {
    entries = readdirSync(slotsDir);
  } catch {
    return [];
  }

  const active: CloudTestSlotRecord[] = [];
  for (const name of entries) {
    const match = SLOT_LOCK_FILENAME.exec(name);
    if (!match) {
      continue;
    }
    const slotFromName = Number(match[1]);
    if (!Number.isInteger(slotFromName) || slotFromName < 1) {
      continue;
    }
    let raw: string;
    try {
      raw = readFileSync(join(slotsDir, name), "utf8");
    } catch {
      continue;
    }
    let parsed: Record<string, unknown> | null = null;
    try {
      const obj = JSON.parse(raw);
      if (obj && typeof obj === "object" && !Array.isArray(obj)) {
        parsed = obj as Record<string, unknown>;
      }
    } catch {
      continue;
    }
    if (!parsed) {
      continue;
    }
    const pid = parsed.pid;
    if (typeof pid !== "number" || !Number.isInteger(pid) || pid <= 0 || !isPidAlive(pid)) {
      continue;
    }
    const slot =
      typeof parsed.slot === "number" && Number.isInteger(parsed.slot) && parsed.slot >= 1
        ? parsed.slot
        : slotFromName;
    const startedAt = typeof parsed.startedAt === "string" ? parsed.startedAt : "";
    const repo = typeof parsed.repo === "string" ? parsed.repo : "";
    const cmd = typeof parsed.cmd === "string" ? parsed.cmd : "";
    const taskId = nonEmptyString(parsed.taskId);
    const projectId = nonEmptyString(parsed.projectId);
    const repoKey = nonEmptyString(parsed.repoKey);
    const bcId = nonEmptyString(parsed.bcId);
    const url = nonEmptyString(parsed.url);
    const status: CloudTestSlotRunStatus =
      parsed.status === "running" || parsed.status === "starting"
        ? parsed.status
        : bcId
          ? "running"
          : "starting";

    active.push({
      slot,
      pid,
      startedAt,
      repo,
      cmd,
      taskId,
      projectId,
      repoKey,
      bcId,
      url,
      status,
    });
  }

  active.sort((a, b) => a.slot - b.slot || a.pid - b.pid);
  return active;
}

type SnapshotCloudTask = Pick<TaskRecord, "id" | "status" | "worktree_path" | "repo_key" | "updated_at">;

function matchActiveTaskByWorktree(
  repoPath: string,
  activeTasks: ReadonlyArray<SnapshotCloudTask>
): SnapshotCloudTask | null {
  if (!repoPath) {
    return null;
  }
  const normalizedRepo = normalizeRealPath(repoPath);
  const candidates: Array<{ task: SnapshotCloudTask; pathLength: number; isRunning: boolean }> = [];
  for (const task of activeTasks) {
    if (!task.worktree_path) {
      continue;
    }
    const normalizedWorktree = normalizeRealPath(task.worktree_path);
    if (normalizedRepo === normalizedWorktree || normalizedRepo.startsWith(`${normalizedWorktree}${sep}`)) {
      candidates.push({
        task,
        pathLength: normalizedWorktree.length,
        isRunning: task.status === "running" || task.status === "awaiting_input",
      });
    }
  }
  if (candidates.length === 0) {
    return null;
  }
  candidates.sort((a, b) => {
    if (b.pathLength !== a.pathLength) {
      return b.pathLength - a.pathLength;
    }
    if (a.isRunning !== b.isRunning) {
      return a.isRunning ? -1 : 1;
    }
    return b.task.updated_at.localeCompare(a.task.updated_at);
  });
  return candidates[0].task;
}

export function buildCloudTestSnapshot(
  config: K9Config | null,
  tasks: ReadonlyArray<SnapshotCloudTask>,
  k9Home?: string
): { cloud_tests: CloudTestSlotStatus[]; cloud_test_limit: number } {
  const activeTasks = tasks.filter((task) => task.status !== "archived");
  const tasksById = new Map(activeTasks.map((task) => [task.id, task]));
  const slots = listActiveCloudTests(k9Home);
  const cloudTests: CloudTestSlotStatus[] = slots.map((record) => {
    let taskId = record.taskId;
    let matchedTask: SnapshotCloudTask | null = taskId ? (tasksById.get(taskId) ?? null) : null;
    if (!taskId) {
      matchedTask = matchActiveTaskByWorktree(record.repo, activeTasks);
      if (matchedTask) {
        taskId = matchedTask.id;
      }
    }
    let repoKey = record.repoKey ?? matchedTask?.repo_key ?? null;
    let projectId = record.projectId;
    if (config) {
      if (repoKey && !projectId) {
        projectId = findRepo(config, repoKey)?.project_id ?? null;
      }
      if ((!repoKey || !projectId) && record.repo) {
        const matchedRepo = repoForCwd(config, record.repo);
        if (matchedRepo) {
          repoKey = repoKey ?? matchedRepo.key;
          projectId = projectId ?? matchedRepo.project_id;
        }
      }
    }
    return {
      slot: record.slot,
      pid: record.pid,
      started_at: record.startedAt,
      repo: record.repo,
      cmd: record.cmd,
      task_id: taskId,
      project_id: projectId,
      repo_key: repoKey,
      bc_id: record.bcId,
      url: record.url,
      status: record.status,
    };
  });

  return {
    cloud_tests: cloudTests,
    cloud_test_limit: resolveCloudTestMaxConcurrency(undefined, config),
  };
}

export function formatCloudTestsStatusLine(
  cloudTests: ReadonlyArray<CloudTestSlotStatus>,
  limit: number
): string {
  if (cloudTests.length === 0) {
    return `Cloud tests: 0/${limit}`;
  }
  const items = cloudTests.map((entry) => {
    const label = entry.task_id || entry.repo_key || basename(entry.repo) || `slot ${entry.slot}`;
    const compactCmd = entry.cmd.replace(/\s+/g, " ").trim();
    const cmd = compactCmd.length > 60 ? `${compactCmd.slice(0, 59)}…` : compactCmd;
    return `${label}: ${cmd}`;
  });
  return `Cloud tests: ${cloudTests.length}/${limit} running (${items.join(", ")})`;
}

interface SlotLockHandle {
  slotPath: string;
  slotIndex: number;
  update: (patch: { bcId: string | null; url: string | null; status: CloudTestSlotRunStatus }) => void;
  release: () => void;
}

interface SlotAcquireOptions {
  slotsDir: string;
  maxConcurrency: number;
  repoRoot: string;
  cmd: string;
  taskId: string | null;
  projectId: string | null;
  repoKey: string | null;
  startedAt: number;
  deadline: number;
  heartbeatMs: number;
  slotPollMs: number;
  signal?: AbortSignal;
  emitStderr: (line: string) => void;
}

function tryAcquireSingleSlot(slotPath: string, payloadJson: string, token: string): boolean {
  const attemptWrite = (): boolean => {
    try {
      writeFileSync(slotPath, payloadJson, { encoding: "utf8", flag: "wx", mode: 0o600 });
      return true;
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === "EEXIST") {
        return false;
      }
      throw err;
    }
  };

  if (attemptWrite()) {
    return true;
  }

  let raw: string;
  let ageMs = 0;
  try {
    const stat = statSync(slotPath);
    ageMs = Date.now() - stat.mtimeMs;
    raw = readFileSync(slotPath, "utf8");
  } catch {
    return attemptWrite();
  }

  let parsed: Record<string, unknown> | null = null;
  try {
    const obj = JSON.parse(raw);
    if (obj && typeof obj === "object" && !Array.isArray(obj)) {
      parsed = obj as Record<string, unknown>;
    }
  } catch {}

  const staleByPid =
    parsed !== null && typeof parsed.pid === "number" && Number.isInteger(parsed.pid) && !isPidAlive(parsed.pid);
  const staleCorrupt = parsed === null && ageMs > 5_000;
  if (!staleByPid && !staleCorrupt) {
    return false;
  }

  try {
    const currentRaw = readFileSync(slotPath, "utf8");
    if (currentRaw !== raw) {
      return false;
    }
    unlinkSync(slotPath);
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "ENOENT") {
      return false;
    }
  }
  const acquired = attemptWrite();
  if (!acquired) {
    return false;
  }
  try {
    return readFileSync(slotPath, "utf8").includes(token);
  } catch {
    return false;
  }
}

async function acquireCloudTestSlot(
  opts: SlotAcquireOptions
): Promise<{ ok: true; handle: SlotLockHandle } | { ok: false; reason: "TIMEOUT" | "ABORTED" }> {
  mkdirSync(opts.slotsDir, { recursive: true });
  const token = randomUUID();

  const buildPayload = (
    slotIndex: number,
    slotStartedAt: string,
    state: { bcId: string | null; url: string | null; status: CloudTestSlotRunStatus }
  ): string =>
    JSON.stringify({
      slot: slotIndex,
      pid: process.pid,
      startedAt: slotStartedAt,
      repo: opts.repoRoot,
      cmd: opts.cmd,
      ...(opts.taskId ? { taskId: opts.taskId } : {}),
      ...(opts.projectId ? { projectId: opts.projectId } : {}),
      ...(opts.repoKey ? { repoKey: opts.repoKey } : {}),
      ...(state.bcId ? { bcId: state.bcId } : {}),
      ...(state.url ? { url: state.url } : {}),
      status: state.status,
      token,
    });

  const makeHandle = (slotPath: string, slotIndex: number, slotStartedAt: string): SlotLockHandle => {
    let released = false;
    const update = (patch: { bcId: string | null; url: string | null; status: CloudTestSlotRunStatus }) => {
      if (released) {
        return;
      }
      const tmpPath = join(opts.slotsDir, `.slot-${slotIndex}.${token}.tmp`);
      try {
        const current = readFileSync(slotPath, "utf8");
        if (!current.includes(token)) {
          return;
        }
        writeFileSync(tmpPath, buildPayload(slotIndex, slotStartedAt, patch), {
          encoding: "utf8",
          mode: 0o600,
        });
        renameSync(tmpPath, slotPath);
      } catch {
        try {
          unlinkSync(tmpPath);
        } catch {}
      }
    };
    const release = () => {
      if (released) {
        return;
      }
      released = true;
      process.off("exit", onExit);
      try {
        const current = readFileSync(slotPath, "utf8");
        if (current.includes(token)) {
          unlinkSync(slotPath);
        }
      } catch {}
    };
    const onExit = () => release();
    process.on("exit", onExit);
    return { slotPath, slotIndex, update, release };
  };

  let notifiedWaiting = false;
  let lastHeartbeatAt = opts.startedAt;

  while (true) {
    if (opts.signal?.aborted) {
      return { ok: false, reason: "ABORTED" };
    }

    for (let slotIndex = 1; slotIndex <= opts.maxConcurrency; slotIndex++) {
      const slotPath = join(opts.slotsDir, `slot-${slotIndex}.lock`);
      const slotStartedAt = new Date().toISOString();
      const payloadJson = buildPayload(slotIndex, slotStartedAt, {
        bcId: null,
        url: null,
        status: "starting",
      });
      if (tryAcquireSingleSlot(slotPath, payloadJson, token)) {
        return { ok: true, handle: makeHandle(slotPath, slotIndex, slotStartedAt) };
      }
    }

    const now = Date.now();
    if (now >= opts.deadline) {
      return { ok: false, reason: "TIMEOUT" };
    }

    if (!notifiedWaiting) {
      opts.emitStderr(`k9 cloud-test: all ${opts.maxConcurrency} cloud slot(s) busy; waiting...`);
      notifiedWaiting = true;
      lastHeartbeatAt = now;
    } else if (now - lastHeartbeatAt >= opts.heartbeatMs) {
      const elapsedSec = Math.floor((now - opts.startedAt) / 1000);
      opts.emitStderr(
        `k9 cloud-test: waiting for cloud slot (${opts.maxConcurrency}/${opts.maxConcurrency} busy, elapsed=${elapsedSec}s)...`
      );
      lastHeartbeatAt = now;
    }

    const nextHeartbeatAt = lastHeartbeatAt + opts.heartbeatMs;
    const sleepUntil = Math.min(now + opts.slotPollMs, nextHeartbeatAt, opts.deadline);
    await sleepAbortable(Math.max(1, sleepUntil - Date.now()), opts.signal);
  }
}

export async function runCloudTest(options: CloudTestOptions): Promise<CloudTestResult> {
  const reporting: CloudTestReporting = { report: null };
  const result = await executeCloudTest(options, reporting);
  await reporting.report?.finish(result, options.signal);
  return result;
}

async function executeCloudTest(options: CloudTestOptions, reporting: CloudTestReporting): Promise<CloudTestResult> {
  const startedAt = Date.now();
  const repoDir = resolve(expandHome(options.repo ?? process.cwd()));
  const model = options.model ?? DEFAULT_CLOUD_TEST_MODEL;
  const dirty = Boolean(options.dirty);
  const force = Boolean(options.force);
  const timeoutSec = options.timeoutSec ?? DEFAULT_CLOUD_TEST_TIMEOUT_SEC;
  const pollSec = options.pollSec ?? DEFAULT_CLOUD_TEST_POLL_SEC;
  const keepBranch = Boolean(options.keepBranch);
  const heartbeatMs = options.heartbeatMs ?? DEFAULT_CLOUD_TEST_HEARTBEAT_MS;
  const slotPollMs = options.slotPollMs ?? DEFAULT_CLOUD_TEST_SLOT_POLL_MS;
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

  const config = loadBestEffortConfig(options.configPath);
  const configured = configuredPolicyForRepo(config, gitState.repoRoot);
  if (!force && configured && configured.policy.effective_cloud_test !== "cloud") {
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

  const pinned = gitState.unpushed && !gitState.dirty ? await findHeadOnOrigin(gitState.repoRoot) : null;

  if ((gitState.dirty || gitState.unpushed) && !dirty && !pinned) {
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

  const maxConcurrency = resolveCloudTestMaxConcurrency(options.maxConcurrency, config);
  const slotsDir = options.slotsDir ?? cloudTestSlotsDir();
  const taskId = nonEmptyString(options.taskId ?? process.env.K9_TASK_ID);
  const timeoutMs = timeoutSec * 1000;
  const deadline = startedAt + timeoutMs;

  const slotResult = await acquireCloudTestSlot({
    slotsDir,
    maxConcurrency,
    repoRoot: gitState.repoRoot,
    cmd: options.cmd,
    taskId,
    projectId: configured?.projectId ?? null,
    repoKey: configured?.repoKey ?? null,
    startedAt,
    deadline,
    heartbeatMs,
    slotPollMs,
    signal: options.signal,
    emitStderr,
  });
  if (!slotResult.ok) {
    if (slotResult.reason === "ABORTED") {
      return {
        ok: false,
        exitCode: 130,
        bcId: null,
        url: null,
        status: "ABORTED",
        durationMs: Date.now() - startedAt,
        branch: gitState.branch,
        worktreeBranch: null,
        output: "",
        error: "Cloud test interrupted while waiting for a free cloud slot",
      };
    }
    return {
      ok: false,
      exitCode: 124,
      bcId: null,
      url: null,
      status: "TIMEOUT",
      durationMs: Date.now() - startedAt,
      branch: gitState.branch,
      worktreeBranch: null,
      output: "",
      error: `Timed out after ${timeoutSec}s waiting for a free cloud test slot (max concurrency: ${maxConcurrency})`,
    };
  }

  const slotHandle = slotResult.handle;
  let worktreeBranch: string | null = null;
  let sendRepo: string | null = null;

  try {
    const grokBin = resolveGrokBin(options.grokBin);
    const origin = await originUrl(gitState.repoRoot);
    if (pinned) {
      sendRepo = await createDefaultBranchClone(gitState.repoRoot, origin, pinned.defaultBranch);
      emitStderr(`[k9 cloud-test] Testing commit ${pinned.sha.slice(0, 9)} of ${gitState.branch}`);
    }
    const prompt = buildCloudTestPrompt(
      options.cmd,
      {
        repoName: basename(origin.replace(/\/+$/, "")).replace(/\.git$/i, ""),
        commit: pinned?.sha ?? null,
      },
      cloudCommandLimitSec((deadline - Date.now()) / 1000)
    );
    const shouldPush = dirty && gitState.unpushed && !pinned;
    const hub = hubAccess(config);
    if (hub) {
      const head = await runCommand(["git", "-C", gitState.repoRoot, "rev-parse", "HEAD"], { timeoutMs: 15_000 });
      reporting.report = new CloudTestReport(
        hub,
        {
          title: options.cmd,
          repo: configured?.repoKey ?? basename(gitState.repoRoot),
          task: taskId,
          kind: "Cloud Test",
          branch: gitState.branch,
          commit: pinned?.sha ?? (head.stdout.trim() || null),
        },
        (text) => hubText(config, text, [gitState.repoRoot]),
        (line) => emitStderr(`[k9 cloud-test] ${line}`)
      );
    }
    if (options.signal?.aborted) {
      return {
        ok: false,
        exitCode: 130,
        bcId: null,
        url: null,
        status: "ABORTED",
        durationMs: Date.now() - startedAt,
        branch: gitState.branch,
        worktreeBranch: null,
        output: "",
        error: "Cloud test interrupted before it started",
      };
    }
    const sendArgs = ["--trust", "cloud", "send", "--model", model, "--format", "json"];
    if (shouldPush) {
      sendArgs.push("--push");
    }
    sendArgs.push("-m", prompt);

    const sendRes = await runCommand([grokBin, ...sendArgs], {
      cwd: sendRepo ?? gitState.repoRoot,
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
    const branch = pinned ? gitState.branch : (sent.branch ?? gitState.branch);
    worktreeBranch = sent.worktreeBranch;

    slotHandle.update({ bcId, url, status: "running" });
    void reporting.report?.update({ step: "Running on a Grok cloud Mac" });

    emitStderr(`[k9 cloud-test] Started ${bcId}${url ? ` (${url})` : ""}`);

    const pollMs = pollSec * 1000;
    let lastHeartbeatAt = startedAt;
    let currentStatus = "RUNNING";
    let consecutivePollErrors = 0;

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
      const said = lastAgentMessage(transcriptRes.stdout);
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
        error: `Cloud agent ${bcId} finished without running the command${said ? `. It said: ${said}` : ""}`,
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
    if (sendRepo) {
      rmSync(sendRepo, { recursive: true, force: true });
    }
    try {
      if (!keepBranch && worktreeBranch && worktreeBranch.startsWith(WORKTREE_BRANCH_PREFIX)) {
        await deleteTempBranch(gitState.repoRoot, worktreeBranch, emitStderr);
      }
    } finally {
      slotHandle.release();
    }
  }
}
