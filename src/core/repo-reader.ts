import { existsSync, readFileSync, realpathSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, relative } from "node:path";
import {
  Agent,
  type AgentEvent,
  type AgentMessage,
  type AgentTool,
  type AgentToolResult,
  type ThinkingLevel,
} from "@earendil-works/pi-agent-core";
import type { AssistantMessage } from "@earendil-works/pi-ai";
import { meteredAgentStream, type AgentModelChoice } from "./agent-model";
import { runCommand } from "./exec";
import { isLocalClone } from "./projects";
import type { K9Config, ProjectConfig, RepoScopedConfig } from "./types";
import type { UsageContext } from "./usage";
import {
  REPO_PROPERTY,
  TOOL_OUTPUT_LIMIT,
  assistantText,
  convertToLlm,
  describeInput,
  encodeToolOutput,
  errorText,
  hasToolCalls,
  readRepoFile,
  repoToolSpec,
  resolveRepoPath,
  runGitRead,
  searchRepo,
  toolRepo,
  type RepoToolContext,
} from "./workbench";

export type RepoReaderToolName = "list_repo_files" | "read_repo_file" | "search_repo" | "run_git_read";

export interface RepoReaderLimits {
  maxTurns: number;
  maxToolCalls: number;
  maxToolCallsPerTurn: number;
  maxToolOutputChars: number;
  softDeadlineMs: number;
  researchMaxOutputTokens: number;
  finalMaxOutputTokens: number;
  requestTimeoutMs: number;
  maxRetries: number;
}

export interface RepoReaderActivity {
  phase: "thinking" | "tool" | "writing";
  toolName?: string;
  detail?: string;
  step: number;
  toolCalls: number;
}

export interface RepoReaderRequest {
  config: K9Config;
  project: ProjectConfig;
  choice: AgentModelChoice;
  usageContext: UsageContext;
  runId: string;
  systemPrompt: string;
  prompt: string;
  finalPrompt: string;
  nudgePrompt: string;
  tools: readonly RepoReaderToolName[];
  limits: RepoReaderLimits;
  signal: AbortSignal;
  onActivity: (activity: RepoReaderActivity) => void;
}

export interface RepoReaderUsage {
  inputTokens: number;
  cachedInputTokens: number;
  outputTokens: number;
}

export interface RepoReaderResult {
  text: string;
  stopReason: "stop" | "length";
  budgetReached: boolean;
  steps: number;
  toolCalls: number;
  usage: RepoReaderUsage;
}

export type RepoReaderErrorCode = "budget" | "refused" | "provider";

export class RepoReaderAborted extends Error {}

export class RepoReaderError extends Error {
  code: RepoReaderErrorCode;

  constructor(code: RepoReaderErrorCode, message: string) {
    super(message);
    this.code = code;
  }
}

interface ReaderState {
  steps: number;
  toolCalls: number;
  toolOutputChars: number;
  inflight: number;
  budgetRefused: boolean;
  forceFinal: boolean;
  finalPrepared: boolean;
  finalInjected: boolean;
  budgetReached: boolean;
  nudged: boolean;
  writingChars: number;
  last: AssistantMessage | undefined;
  usage: RepoReaderUsage;
}

interface ReaderRun {
  request: RepoReaderRequest;
  state: ReaderState;
  scrub: (text: string) => string;
}

type ReaderToolRunner = (ctx: RepoToolContext, input: Record<string, unknown>) => Promise<unknown>;

const BUDGET_SPENT_MESSAGE = "K9: the tool budget for this draft is spent. Write the document now.";
const GIT_TIMEOUT_MS = 15000;
const LIST_MAX_ENTRIES = 300;
const LIST_CHAR_LIMIT = 12000;
const MATCH_LINE = /^(.*?):(\d+):/;
const FILE_MATCH_LINE = /^(\d+):/;
const READ_LINE = /^(\d+): /;
const UNCHECKABLE_PATH = /^:|["\\\x00-\x1f\x7f]/;
const THINKING_ORDER: ThinkingLevel[] = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];

const SECRET_SEGMENTS = new Set([".git", ".ssh", ".aws", ".gnupg", ".docker", ".kube"]);
const SECRET_BASENAMES: RegExp[] = [
  /^\.env$/i,
  /^\.env\.(?!(?:example|sample|template|dist|defaults)$).+$/i,
  /^(?!.*(?:^|[._-])(?:example|sample|template|dist|defaults?)[._-]).+\.env$/i,
  /\.(?:pem|key|p12|pfx|p8|jks|keystore|ppk|gpg)$/i,
  /^id_(?:rsa|dsa|ecdsa|ed25519)/i,
  /^\.(?:npmrc|netrc|pypirc|pgpass|htpasswd)$/i,
  /^service[-_]?account.*\.json$/i,
  /firebase-adminsdk.*\.json$/i,
  /^(?:.*[-_.])?key\.json$/i,
  /^googleservice-info\.plist$/i,
  /^google-services\.json$/i,
  /\.tfstate(?:\.backup)?$/i,
  /^\.envrc$/i,
  /^\.dev\.vars$/i,
  /\.tfvars(?:\.json)?$/i,
  /^\.git-credentials$/i,
  /^local\.properties$/i,
  /\.keychain(?:-db)?$/i,
];
const SECRET_PREFIXED_BASENAME = /^(?:credentials|secrets?.*\.)/i;
const SECRET_EXACT_STEM = /^(?:credentials|secrets?)(?:\.|$)/i;
const SOURCE_EXTENSION =
  /\.(?:swift|m|mm|h|hpp|c|cc|cpp|cs|go|rs|java|kt|kts|scala|dart|ts|tsx|mts|cts|js|jsx|mjs|cjs|vue|svelte|py|rb|php|ex|exs|tf|md|mdx)$/i;

const REDACTED = "[REDACTED]";
const PRIVATE_KEY_BEGIN = /-----BEGIN [A-Z ]*PRIVATE KEY-----/g;
const PRIVATE_KEY_END = /-----END [A-Z ]*PRIVATE KEY-----/g;
const SECRET_TOKEN_PATTERNS: RegExp[] = [
  /-----BEGIN [A-Z ]*PRIVATE KEY-----(?:[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----|(?:\\+[nr]|\r?\n|[A-Za-z0-9+\/=])*)/g,
  /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g,
  /\bsk-ant-[A-Za-z0-9_-]{20,}/g,
  /\bsk-(?:proj-)?[A-Za-z0-9_-]{20,}/g,
  /\bAKIA[0-9A-Z]{16}\b/g,
  /\bgh[pousr]_[A-Za-z0-9]{30,}\b/g,
  /\bgithub_pat_[A-Za-z0-9_]{30,}\b/g,
  /\bxox[abposr]-[A-Za-z0-9-]{10,}/g,
  /\bAIza[0-9A-Za-z_-]{35}\b/g,
  /\b[rs]k_(?:live|test)_[A-Za-z0-9]{16,}/g,
];
const URL_CREDENTIAL_PATTERNS: RegExp[] = [
  /\b((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|amqps?):\/\/)[^\s:@\/]*:[^\s@\/]+@/g,
  /\b(https?:\/\/)[^\s:@\/]+:[^\s@\/]+@/g,
];
const SECRET_ASSIGNMENT_PATTERN =
  /\b([\w-]*?(?:password|passwd|secret|token|api[_-]?key|private[_-]?key|access[_-]?key)[\w-]*)((?:\\?["'])?\s*(?::=|=>|[:=])\s*(?:\\?["'])?)([^\s"'<>\\`(),;]{8,})/gi;
const ENV_SECRET_NAME = /PASSWORD|PASSWD|SECRET|TOKEN|API[_-]?KEY|PRIVATE[_-]?KEY|ACCESS[_-]?KEY/;
const SECRET_NAME_WORDS = new Set(["password", "passwd", "secret", "token", "apikey"]);
const SECRET_NAME_PAIRS = new Set(["api key", "private key", "secret key", "access key"]);
const IDENTIFIER_PATH = /^[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)+$/;
const URL_VALUE = /^[A-Za-z][A-Za-z0-9+.-]*:\/\//;
const NUMERIC_VALUE = /^[\d_.,]+$/;
const SECRET_LIKE_CHAR = /[\d!#$%&*+=?@^~]/;
const SECRET_REFERENCE_PATTERNS: RegExp[] = [
  /^\[REDACTED\]/,
  /^\$\{/,
  /^\$[A-Za-z_]/,
  /^\{\{/,
  /^process\.env\b/,
  /^ENV\[/,
  /^import\.meta\.env\b/,
  /^os\.(?:environ|getenv)\b/,
  /^[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+$/,
];

const DRAFT_GIT_SUBCOMMANDS = new Set(["log", "branch", "status", "rev-parse"]);
const DRAFT_GIT_LOG_FLAGS = new Set([
  "--oneline",
  "--decorate",
  "--tags",
  "--all",
  "--branches",
  "--first-parent",
  "--no-merges",
  "--merges",
  "--name-only",
  "--name-status",
  "--stat",
  "--shortstat",
  "--reverse",
  "--graph",
]);
const DRAFT_GIT_LOG_VALUE_PREFIXES = [
  "--since=",
  "--until=",
  "--after=",
  "--before=",
  "--author=",
  "--grep=",
  "--decorate=",
  "--format=",
  "--pretty=",
  "--date=",
];
const DRAFT_GIT_STATUS_FLAGS = new Set(["-s", "--short", "-b", "--branch", "--porcelain", "--porcelain=v1", "--porcelain=v2"]);
const DRAFT_GIT_REV_PARSE_FLAGS = new Set(["--abbrev-ref", "--short", "--verify", "--symbolic-full-name"]);
const DRAFT_GIT_BRANCH_VERBOSITY = new Map([
  ["-v", 1],
  ["--verbose", 1],
  ["-vv", 2],
]);

const LIST_REPO_FILES_SPEC = {
  description:
    "List the files of one repository's main checkout that git tracks or would track (ignored files are left out), as a tree cut at the given depth. Deeper folders are summarized with their file count. Use it first to see a repository's layout.",
  parameters: {
    type: "object",
    properties: {
      path: { type: "string", description: "Optional relative subdirectory, default the repository root" },
      depth: {
        type: "integer",
        minimum: 1,
        maximum: 6,
        description: "Directory levels to expand below path (default 2)",
      },
      repo: REPO_PROPERTY,
    },
    additionalProperties: false,
  } as Record<string, unknown>,
};

const DRAFT_GIT_DESCRIPTION =
  "Run read-only git inspection in the main checkout of one repository. While drafting, only the subcommands log, status, branch and rev-parse are available, without patches, diffs or file contents.";

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function stringInput(input: Record<string, unknown>, key: string): string | undefined {
  const value = input[key];
  return typeof value === "string" && value.trim() ? value.trim() : undefined;
}

function gitEnv(): Record<string, string | undefined> {
  return { ...process.env, GIT_TERMINAL_PROMPT: "0", GIT_PAGER: "cat", GIT_EXTERNAL_DIFF: "" };
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

export function isSecretPath(relativePath: string): boolean {
  const segments = relativePath.split(/[\\/]+/).filter(Boolean);
  if (segments.some((segment) => SECRET_SEGMENTS.has(segment.toLowerCase()))) {
    return true;
  }
  const name = segments[segments.length - 1] ?? "";
  if (SECRET_BASENAMES.some((pattern) => pattern.test(name))) {
    return true;
  }
  return SECRET_PREFIXED_BASENAME.test(name) && (SECRET_EXACT_STEM.test(name) || !SOURCE_EXTENSION.test(name));
}

function isSecretReference(value: string): boolean {
  return SECRET_REFERENCE_PATTERNS.some((pattern) => pattern.test(value));
}

function secretNameKind(name: string): "env" | "field" | null {
  if (!/[a-z]/.test(name)) {
    return ENV_SECRET_NAME.test(name) ? "env" : null;
  }
  const words = name
    .split(/[_-]+|(?<=[a-z0-9])(?=[A-Z])/)
    .filter(Boolean)
    .map((word) => word.toLowerCase());
  const last = words[words.length - 1] ?? "";
  const pair = words.length > 1 ? `${words[words.length - 2]} ${last}` : "";
  return SECRET_NAME_WORDS.has(last) || SECRET_NAME_PAIRS.has(pair) ? "field" : null;
}

function isSecretAssignment(name: string, separator: string, value: string): boolean {
  const kind = secretNameKind(name);
  if (!kind || isSecretReference(value) || URL_VALUE.test(value)) {
    return false;
  }
  if (kind === "env" || /["']$/.test(separator)) {
    return true;
  }
  return !IDENTIFIER_PATH.test(value) && !NUMERIC_VALUE.test(value) && SECRET_LIKE_CHAR.test(value);
}

function redactAssignments(text: string): { text: string; count: number } {
  const pattern = new RegExp(SECRET_ASSIGNMENT_PATTERN.source, SECRET_ASSIGNMENT_PATTERN.flags);
  let out = "";
  let copied = 0;
  let count = 0;
  for (let match = pattern.exec(text); match; match = pattern.exec(text)) {
    const [, name, separator, value] = match;
    const valueStart = match.index + name.length + separator.length;
    if (isSecretAssignment(name, separator, value)) {
      out += `${text.slice(copied, valueStart)}${REDACTED}`;
      copied = valueStart + value.length;
      count += 1;
    } else {
      pattern.lastIndex = valueStart;
    }
  }
  return { text: `${out}${text.slice(copied)}`, count };
}

export function redactSecrets(text: string): { text: string; count: number } {
  let count = 0;
  let out = text;
  for (const pattern of SECRET_TOKEN_PATTERNS) {
    out = out.replace(pattern, () => {
      count += 1;
      return REDACTED;
    });
  }
  for (const pattern of URL_CREDENTIAL_PATTERNS) {
    out = out.replace(pattern, (_match, scheme: string) => {
      count += 1;
      return `${scheme}${REDACTED}@`;
    });
  }
  const assignments = redactAssignments(out);
  return { text: assignments.text, count: count + assignments.count };
}

function lastMatchIndex(pattern: RegExp, line: string): number {
  let index = -1;
  for (const match of line.matchAll(pattern)) {
    index = match.index ?? index;
  }
  return index;
}

function privateKeyLines(path: string): Set<number> {
  const lines = new Set<number>();
  let text: string;
  try {
    text = readFileSync(path, "utf8");
  } catch {
    return lines;
  }
  if (!text.includes("PRIVATE KEY-----")) {
    return lines;
  }
  let inside = false;
  text.split(/\r?\n/).forEach((line, index) => {
    const begin = lastMatchIndex(PRIVATE_KEY_BEGIN, line);
    const end = lastMatchIndex(PRIVATE_KEY_END, line);
    if (inside || begin >= 0) {
      lines.add(index + 1);
    }
    if (begin >= 0 || end >= 0) {
      inside = begin > end;
    }
  });
  return lines;
}

function redactReadKeyLines(result: unknown, path: string): unknown {
  if (!isRecord(result) || typeof result.content !== "string" || !result.content) {
    return result;
  }
  const keyLines = privateKeyLines(path);
  if (keyLines.size === 0) {
    return result;
  }
  const content = result.content
    .split("\n")
    .map((line) => {
      const match = READ_LINE.exec(line);
      return match && keyLines.has(Number(match[1])) ? `${match[0]}${REDACTED}` : line;
    })
    .join("\n");
  return { ...result, content };
}

function repoRoots(project: ProjectConfig): string[] {
  const roots = new Set<string>();
  for (const repo of project.repos) {
    const configured = repo.repo_path.replace(/\/+$/, "");
    if (configured.length > 1) {
      roots.add(configured);
    }
    try {
      const real = realpathSync(repo.repo_path);
      if (real.length > 1) {
        roots.add(real);
      }
    } catch {}
  }
  return [...roots].sort((a, b) => b.length - a.length);
}

function scrubOutput(text: string, roots: string[]): string {
  let out = text;
  for (const root of roots) {
    out = out.replace(new RegExp(`${escapeRegExp(root)}(?![\\w.-])`, "g"), ".");
  }
  const home = homedir();
  if (home.length > 1) {
    out = out.replace(new RegExp(`${escapeRegExp(home)}(?![\\w.-])`, "g"), "~");
  }
  return redactSecrets(out).text;
}

function enclosingRepoRoots(repoRoot: string, absolutePath: string, cache: Map<string, boolean>): string[] {
  const nested: string[] = [];
  let dir = dirname(absolutePath);
  while (dir.length > repoRoot.length && dir.startsWith(`${repoRoot}/`)) {
    let isRoot = cache.get(dir);
    if (isRoot === undefined) {
      isRoot = existsSync(join(dir, ".git"));
      cache.set(dir, isRoot);
    }
    if (isRoot) {
      nested.unshift(dir);
    }
    dir = dirname(dir);
  }
  return [repoRoot, ...nested];
}

async function gitIgnoredIn(root: string, paths: string[]): Promise<Set<string> | null> {
  const res = await runCommand(
    ["git", "--no-pager", "--no-optional-locks", "-c", "core.quotepath=off", "check-ignore", "--", ...paths],
    { cwd: root, timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() }
  );
  if (res.exitCode === 1) {
    return new Set();
  }
  if (res.exitCode !== 0) {
    return null;
  }
  return new Set(res.stdout.split("\n").filter(Boolean));
}

async function visiblePaths(repoRoot: string, relativePaths: string[]): Promise<Set<string>> {
  const rootCache = new Map<string, boolean>();
  const queries = new Map<string, Set<string>>();
  const plans: Array<{ path: string; checks: Array<[string, string]> }> = [];
  for (const path of new Set(relativePaths)) {
    const absolute = join(repoRoot, path);
    const roots = enclosingRepoRoots(repoRoot, absolute, rootCache);
    const checks = roots.map((root, index): [string, string] => [root, relative(root, roots[index + 1] ?? absolute)]);
    if (checks.some(([, rel]) => UNCHECKABLE_PATH.test(rel))) continue;
    for (const [root, rel] of checks) {
      const pending = queries.get(root) ?? new Set<string>();
      pending.add(rel);
      queries.set(root, pending);
    }
    plans.push({ path, checks });
  }
  const ignored = new Map<string, Set<string> | null>();
  await Promise.all(
    [...queries].map(async ([root, rels]) => {
      ignored.set(root, await gitIgnoredIn(root, [...rels]));
    })
  );
  const visible = new Set<string>();
  for (const { path, checks } of plans) {
    if (checks.every(([root, rel]) => ignored.get(root)?.has(rel) === false)) {
      visible.add(path);
    }
  }
  return visible;
}

async function refuseHiddenFile(repoRoot: string, relativePath: string): Promise<void> {
  if (isSecretPath(relativePath) || !(await visiblePaths(repoRoot, [relativePath])).has(relativePath)) {
    throw new Error(`K9 does not read secret or git-ignored files while drafting: ${relativePath}`);
  }
}

function readableRepo(ctx: RepoToolContext, input: Record<string, unknown>): RepoScopedConfig {
  const scoped = toolRepo(ctx, input);
  if (!isLocalClone(scoped.repo_path)) {
    throw new Error(`Repository ${scoped.repo_key} has no local clone, so K9 cannot read it while drafting`);
  }
  return scoped;
}

async function listRepoFiles(ctx: RepoToolContext, input: Record<string, unknown>): Promise<unknown> {
  const scoped = readableRepo(ctx, input);
  const { repoRoot, targetPath, relativePath } = resolveRepoPath(scoped.repo_path, stringInput(input, "path") ?? ".");
  if (!statSync(targetPath).isDirectory()) {
    throw new Error(`Not a directory: ${relativePath}`);
  }
  const depth = Math.min(6, Math.max(1, Math.floor(Number(input.depth) || 2)));
  const res = await runCommand(
    [
      "git",
      "--no-pager",
      "--no-optional-locks",
      "-c",
      "core.quotepath=off",
      "ls-files",
      "-z",
      "--cached",
      "--others",
      "--exclude-standard",
      "--",
      relativePath,
    ],
    { cwd: repoRoot, timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() }
  );
  if (res.exitCode !== 0) {
    throw new Error(res.stderr.trim() || `git ls-files failed with exit code ${res.exitCode}`);
  }
  const files = [...new Set(res.stdout.split("\0").filter(Boolean))].filter((file) => !isSecretPath(file));
  const prefix = relativePath === "." ? "" : `${relativePath}/`;
  const listed: string[] = [];
  const folders = new Map<string, number>();
  for (const file of files) {
    const rel = prefix && file.startsWith(prefix) ? file.slice(prefix.length) : file;
    const parts = rel.split("/");
    if (parts.length <= depth) {
      listed.push(rel);
    } else {
      const folder = parts.slice(0, depth).join("/");
      folders.set(folder, (folders.get(folder) ?? 0) + 1);
    }
  }
  const all = [
    ...listed,
    ...[...folders].map(([folder, count]) => `${folder}/ (${count} ${count === 1 ? "file" : "files"})`),
  ].sort((a, b) => a.localeCompare(b));
  const entries: string[] = [];
  let chars = 0;
  let truncated = false;
  for (const entry of all) {
    if (entries.length >= LIST_MAX_ENTRIES || chars + entry.length + 1 > LIST_CHAR_LIMIT) {
      truncated = true;
      break;
    }
    entries.push(entry);
    chars += entry.length + 1;
  }
  return { repo: scoped.repo_key, path: relativePath, depth, entries, total_files: files.length, truncated };
}

async function guardedReadRepoFile(ctx: RepoToolContext, input: Record<string, unknown>): Promise<unknown> {
  const scoped = readableRepo(ctx, input);
  const rawPath = stringInput(input, "path");
  if (!rawPath) {
    return readRepoFile(ctx, input);
  }
  const { repoRoot, targetPath, relativePath } = resolveRepoPath(scoped.repo_path, rawPath);
  await refuseHiddenFile(repoRoot, relativePath);
  return redactReadKeyLines(readRepoFile(ctx, input), targetPath);
}

async function guardedSearchRepo(ctx: RepoToolContext, input: Record<string, unknown>): Promise<unknown> {
  const scoped = readableRepo(ctx, input);
  const { repoRoot, targetPath, relativePath } = resolveRepoPath(scoped.repo_path, stringInput(input, "path") ?? ".");
  const singleFile = statSync(targetPath).isFile();
  if (singleFile) {
    await refuseHiddenFile(repoRoot, relativePath);
  }
  const result = await searchRepo(ctx, input);
  if (!isRecord(result) || !Array.isArray(result.matches)) {
    return result;
  }
  const candidates: Array<{ line: string; path: string; prefix: string; lineNumber: number }> = [];
  for (const raw of result.matches) {
    const line = String(raw);
    const match = (singleFile ? FILE_MATCH_LINE : MATCH_LINE).exec(line);
    if (!match) continue;
    const path = singleFile ? relativePath : match[1].replace(/^(?:\.\/)+/, "");
    if (!path || isSecretPath(path)) continue;
    candidates.push({ line, path, prefix: match[0], lineNumber: Number(singleFile ? match[1] : match[2]) });
  }
  const visible = singleFile
    ? new Set([relativePath])
    : await visiblePaths(repoRoot, candidates.map((entry) => entry.path));
  const keyLines = new Map<string, Set<number>>();
  const matches = candidates
    .filter((entry) => visible.has(entry.path))
    .map((entry) => {
      let lines = keyLines.get(entry.path);
      if (!lines) {
        lines = privateKeyLines(join(repoRoot, entry.path));
        keyLines.set(entry.path, lines);
      }
      return lines.has(entry.lineNumber) ? `${entry.prefix}${REDACTED}` : entry.line;
    });
  return { ...result, matches, total_shown: matches.length };
}

function refuseGit(reason: string): never {
  throw new Error(`This git command is not available while drafting: ${reason}`);
}

function draftGitFlagAllowed(subcommand: string, flag: string): boolean {
  switch (subcommand) {
    case "log":
      return (
        DRAFT_GIT_LOG_FLAGS.has(flag) ||
        DRAFT_GIT_LOG_VALUE_PREFIXES.some((prefix) => flag.startsWith(prefix)) ||
        /^-n\d+$/.test(flag) ||
        /^-\d+$/.test(flag) ||
        /^--max-count=\d+$/.test(flag)
      );
    case "status":
      return DRAFT_GIT_STATUS_FLAGS.has(flag);
    case "rev-parse":
      return DRAFT_GIT_REV_PARSE_FLAGS.has(flag) || /^--short=\d+$/.test(flag);
    default:
      return true;
  }
}

function validateDraftBranchArgs(args: string[]): void {
  let verbosity = 0;
  for (const arg of args) {
    if (/worktreepath/i.test(arg)) {
      refuseGit("worktree paths are not available");
    }
    verbosity += DRAFT_GIT_BRANCH_VERBOSITY.get(arg) ?? 0;
  }
  if (verbosity > 1) {
    refuseGit("-vv prints local worktree paths. Use -v");
  }
}

function validateDraftGitArgs(subcommand: string, rawArgs: unknown): void {
  if (!DRAFT_GIT_SUBCOMMANDS.has(subcommand)) {
    refuseGit(`git ${subcommand} is not allowed. Use log, branch, status or rev-parse`);
  }
  if (!Array.isArray(rawArgs)) {
    return;
  }
  if (subcommand === "branch") {
    validateDraftBranchArgs(rawArgs.filter((arg): arg is string => typeof arg === "string"));
  }
  let pathspecs = false;
  let expectCount = false;
  for (const arg of rawArgs) {
    if (typeof arg !== "string") {
      return;
    }
    if (expectCount) {
      if (!/^\d+$/.test(arg)) {
        refuseGit(`-n needs a number, got "${arg}"`);
      }
      expectCount = false;
      continue;
    }
    if (!pathspecs && arg === "--") {
      pathspecs = true;
      continue;
    }
    if (!pathspecs && arg.startsWith("-")) {
      if (subcommand === "log" && arg === "-n") {
        expectCount = true;
        continue;
      }
      if (!draftGitFlagAllowed(subcommand, arg)) {
        refuseGit(`the flag "${arg}" is not allowed for git ${subcommand}`);
      }
      continue;
    }
    if (/[:*?\[]/.test(arg) || arg.startsWith(":(")) {
      refuseGit(`the argument "${arg}" is not allowed`);
    }
    if (isSecretPath(arg)) {
      refuseGit(`"${arg}" is a secret path`);
    }
  }
  if (expectCount) {
    refuseGit("-n needs a number");
  }
}

async function guardedRunGitRead(ctx: RepoToolContext, input: Record<string, unknown>): Promise<unknown> {
  readableRepo(ctx, input);
  const subcommand = stringInput(input, "subcommand");
  if (subcommand) {
    validateDraftGitArgs(subcommand, input.args);
  }
  return runGitRead(ctx, input);
}

const READER_TOOL_RUNNERS: Record<RepoReaderToolName, ReaderToolRunner> = {
  list_repo_files: listRepoFiles,
  read_repo_file: guardedReadRepoFile,
  search_repo: guardedSearchRepo,
  run_git_read: guardedRunGitRead,
};

function readerToolSpec(name: RepoReaderToolName): { description: string; parameters: Record<string, unknown> } {
  if (name === "list_repo_files") {
    return LIST_REPO_FILES_SPEC;
  }
  const spec = repoToolSpec(name);
  return name === "run_git_read" ? { ...spec, description: DRAFT_GIT_DESCRIPTION } : spec;
}

function toolResult(text: string, isError: boolean): AgentToolResult<{ chars: number }> {
  return {
    content: [{ type: "text", text }],
    details: { chars: text.length },
    ...(isError ? { isError: true } : {}),
  };
}

async function runReaderTool(
  ctx: RepoToolContext,
  name: RepoReaderToolName,
  input: Record<string, unknown>,
  run: ReaderRun
): Promise<AgentToolResult<{ chars: number }>> {
  const { state, request } = run;
  const { limits } = request;
  if (
    state.toolCalls >= limits.maxToolCalls ||
    state.toolOutputChars + state.inflight * TOOL_OUTPUT_LIMIT >= limits.maxToolOutputChars
  ) {
    state.budgetRefused = true;
    return toolResult(BUDGET_SPENT_MESSAGE, true);
  }
  state.toolCalls += 1;
  state.inflight += 1;
  request.onActivity({
    phase: "tool",
    toolName: name,
    detail: describeInput(name, input) || undefined,
    step: state.steps,
    toolCalls: state.toolCalls,
  });
  let text: string;
  let isError = false;
  try {
    text = run.scrub(encodeToolOutput(await READER_TOOL_RUNNERS[name](ctx, input)));
  } catch (err) {
    text = run.scrub(errorText(err));
    isError = true;
  } finally {
    state.inflight -= 1;
  }
  state.toolOutputChars += text.length;
  return toolResult(text, isError);
}

function readerTools(ctx: RepoToolContext, run: ReaderRun): AgentTool<any>[] {
  return run.request.tools.map((name): AgentTool<any> => {
    const spec = readerToolSpec(name);
    return {
      name,
      label: name,
      description: spec.description,
      parameters: spec.parameters,
      executionMode: "parallel",
      execute: (_toolCallId, params) => runReaderTool(ctx, name, isRecord(params) ? params : {}, run),
    };
  });
}

function capThinking(level: ThinkingLevel, cap: ThinkingLevel): ThinkingLevel {
  return THINKING_ORDER.indexOf(level) > THINKING_ORDER.indexOf(cap) ? cap : level;
}

function textChars(message: AssistantMessage): number {
  let chars = 0;
  for (const block of message.content) {
    if (block.type === "text") {
      chars += block.text.length;
    }
  }
  return chars;
}

function toolCallPosition(message: AssistantMessage, toolCallId: string): number {
  let position = 0;
  for (const block of message.content) {
    if (block.type !== "toolCall") continue;
    if (block.id === toolCallId) return position;
    position += 1;
  }
  return position;
}

export async function runRepoReaderAgent(request: RepoReaderRequest): Promise<RepoReaderResult> {
  if (request.signal.aborted) {
    throw new RepoReaderAborted("The draft was stopped");
  }
  const { limits } = request;
  const startedMs = Date.now();
  const roots = repoRoots(request.project);
  const state: ReaderState = {
    steps: 0,
    toolCalls: 0,
    toolOutputChars: 0,
    inflight: 0,
    budgetRefused: false,
    forceFinal: false,
    finalPrepared: false,
    finalInjected: false,
    budgetReached: false,
    nudged: false,
    writingChars: 0,
    last: undefined,
    usage: { inputTokens: 0, cachedInputTokens: 0, outputTokens: 0 },
  };
  const run: ReaderRun = { request, state, scrub: (text) => scrubOutput(text, roots) };
  const ctx: RepoToolContext = { config: request.config, project: request.project };
  const researchThinking = capThinking(request.choice.thinkingLevel, "medium");
  const finalThinking = capThinking(researchThinking, "low");
  const report = (phase: RepoReaderActivity["phase"], detail?: string) => {
    request.onActivity({ phase, ...(detail ? { detail } : {}), step: state.steps, toolCalls: state.toolCalls });
  };

  const stream = meteredAgentStream(request.config, request.choice, request.usageContext);
  const agent: Agent = new Agent({
    initialState: {
      systemPrompt: request.systemPrompt,
      model: request.choice.model,
      thinkingLevel: researchThinking,
      tools: readerTools(ctx, run),
      messages: [],
    },
    convertToLlm,
    streamFn: (model, context, options) =>
      stream(model, context, {
        ...options,
        maxTokens: state.forceFinal ? limits.finalMaxOutputTokens : limits.researchMaxOutputTokens,
        maxRetries: limits.maxRetries,
        timeoutMs: limits.requestTimeoutMs,
        ...(state.forceFinal ? { toolChoice: "none" as const } : {}),
      }),
    getApiKey: () => request.choice.apiKey,
    sessionId: request.runId,
    followUpMode: "all",
    identity: { attribution: null },
    beforeToolCall: async ({ assistantMessage, toolCall }) => {
      if (toolCallPosition(assistantMessage, toolCall.id) >= limits.maxToolCallsPerTurn) {
        return { block: true, reason: `K9: at most ${limits.maxToolCallsPerTurn} tool calls per turn` };
      }
      return undefined;
    },
    finishTurn: ({ message }) => {
      if (message.stopReason === "error" || message.stopReason === "aborted") {
        return undefined;
      }
      if (hasToolCalls(message)) {
        if (state.finalInjected) {
          return { action: "end" };
        }
        if (
          state.budgetRefused ||
          state.steps >= limits.maxTurns - 1 ||
          state.toolCalls >= limits.maxToolCalls ||
          state.toolOutputChars >= limits.maxToolOutputChars ||
          Date.now() >= startedMs + limits.softDeadlineMs
        ) {
          state.forceFinal = true;
          state.budgetReached = true;
        }
        return undefined;
      }
      if (
        !assistantText(message) &&
        !state.nudged &&
        (message.stopReason === "stop" || message.stopReason === "length")
      ) {
        state.nudged = true;
        state.forceFinal = true;
        state.finalInjected = true;
        agent.followUp({ role: "user", content: request.nudgePrompt, timestamp: Date.now() });
      }
      return undefined;
    },
    prepareNextTurn: () => {
      if (!state.forceFinal || state.finalPrepared) {
        return undefined;
      }
      state.finalPrepared = true;
      const messages: AgentMessage[] = state.finalInjected
        ? []
        : [{ role: "user", content: request.finalPrompt, timestamp: Date.now() }];
      state.finalInjected = true;
      return { messages, thinkingLevel: finalThinking };
    },
  });

  agent.subscribe((event: AgentEvent) => {
    switch (event.type) {
      case "turn_start":
        state.steps += 1;
        state.writingChars = 0;
        report(state.finalInjected ? "writing" : "thinking");
        break;
      case "message_update":
        if (event.message.role === "assistant" && !hasToolCalls(event.message)) {
          const chars = textChars(event.message);
          if (chars > 0 && chars !== state.writingChars) {
            state.writingChars = chars;
            report("writing", String(chars));
          }
        }
        break;
      case "message_end":
        if (event.message.role === "assistant") {
          const usage = event.message.usage;
          state.usage.inputTokens += (usage?.input ?? 0) + (usage?.cacheRead ?? 0) + (usage?.cacheWrite ?? 0);
          state.usage.cachedInputTokens += usage?.cacheRead ?? 0;
          state.usage.outputTokens += usage?.output ?? 0;
          state.last = event.message;
        }
        break;
      default:
        break;
    }
  });

  const onAbort = () => agent.abort();
  request.signal.addEventListener("abort", onAbort, { once: true });
  try {
    await agent.prompt(request.prompt);
  } finally {
    request.signal.removeEventListener("abort", onAbort);
  }

  const last = state.last;
  if (!last || request.signal.aborted || last.stopReason === "aborted") {
    throw new RepoReaderAborted("The draft was stopped");
  }
  if (last.stopReason === "error") {
    if (last.rawStopReason === "refusal") {
      throw new RepoReaderError("refused", "The model declined to draft this document");
    }
    throw new RepoReaderError("provider", last.errorMessage || "The model request failed");
  }
  if (hasToolCalls(last)) {
    throw new RepoReaderError("budget", "The agent did not finish the document within its budget");
  }
  return {
    text: assistantText(last),
    stopReason: last.stopReason === "length" ? "length" : "stop",
    budgetReached: state.budgetReached,
    steps: state.steps,
    toolCalls: state.toolCalls,
    usage: { ...state.usage },
  };
}
