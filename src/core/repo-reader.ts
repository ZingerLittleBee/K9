import { realpathSync } from "node:fs";
import { homedir } from "node:os";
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
import { isSecretPath, redactSecrets } from "./secret-guard";
import type { K9Config, ProjectConfig } from "./types";
import type { UsageContext } from "./usage";
import {
  TOOL_OUTPUT_LIMIT,
  assistantText,
  convertToLlm,
  describeInput,
  encodeToolOutput,
  errorText,
  hasToolCalls,
  listRepoFiles,
  readRepoFile,
  repoToolSpec,
  runGitRead,
  searchRepo,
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

const CONTENT_BLOCK = /refusal|sensitive|content_filter|guardrail|RECITATION|SAFETY|BLOCKLIST|PROHIBITED_CONTENT|SPII/;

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

const BUDGET_SPENT_MESSAGE = "K9: the tool budget is spent. Give your final answer now.";
const THINKING_ORDER: ThinkingLevel[] = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];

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

const DRAFT_GIT_DESCRIPTION =
  "Run read-only git inspection in the main checkout of one repository. While drafting, only the subcommands log, status, branch and rev-parse are available, without patches, diffs or file contents.";

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function stringInput(input: Record<string, unknown>, key: string): string | undefined {
  const value = input[key];
  return typeof value === "string" && value.trim() ? value.trim() : undefined;
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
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

export function scrubOutput(text: string, roots: string[]): string {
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
  const subcommand = stringInput(input, "subcommand");
  if (subcommand) {
    validateDraftGitArgs(subcommand, input.args);
  }
  return runGitRead(ctx, input);
}

const READER_TOOL_RUNNERS: Record<RepoReaderToolName, ReaderToolRunner> = {
  list_repo_files: listRepoFiles,
  read_repo_file: readRepoFile,
  search_repo: searchRepo,
  run_git_read: guardedRunGitRead,
};

function readerToolSpec(name: RepoReaderToolName): { description: string; parameters: Record<string, unknown> } {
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
    if (CONTENT_BLOCK.test(last.rawStopReason ?? "") || last.errorMessage?.includes("prompt blocked")) {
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
