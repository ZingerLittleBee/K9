import type { AgentMessage } from "@earendil-works/pi-agent-core";
import {
  getCurrentSystemMessage,
  getCurrentTools,
  isContextOverflow,
  isRecoverableLength,
  type Api,
  type AssistantMessage,
  type Message,
  type Model,
  type SystemMessage,
  type ToolResultMessage,
  type Usage,
  type UserMessage,
} from "@earendil-works/pi-ai";
import { estimateContextTokens, estimateMessageTokens } from "@earendil-works/pi-ai/utils/estimate";
import { currentConfig, type AgentModelChoice } from "./agent-model";
import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import { models } from "./pi-models";
import { redactSecrets } from "./secret-guard";
import type { K9Config, WorkbenchAction, WorkbenchContextUsage } from "./types";
import { budgetBlockReason, recordApiUsage, tokenUsageFromPi, type UsageContext } from "./usage";

export interface WorkbenchCompactionMessage {
  role: "k9_compaction";
  summary: string;
  compacted_count: number;
  timestamp: number;
}

declare module "@earendil-works/pi-agent-core" {
  interface CustomAgentMessages {
    k9_compaction: WorkbenchCompactionMessage;
  }
}

export const MAX_TRIGGER_TOKENS = 400_000;
export const COMPACT_MAX_OUTPUT_TOKENS = 3072;
export const MANUAL_KEEP_RECENT_TOKENS = 8_000;
export const OLD_TOOL_RESULT_MAX_CHARS = 2000;
export const FALLBACK_HISTORY_LIMIT = 80;
export const COMPACTED_NOTICE_TEXT = "Earlier messages were summarized to keep the conversation going.";

const DEFAULT_MAX_OUTPUT_TOKENS = 32_000;
const STAGE1_RATIO = 0.85;
const MIN_EMPIRICAL_CEILING = 16_000;
const MANUAL_FOCUS_MAX_CHARS = 1000;
const FALLBACK_SUMMARIZER_SYSTEM =
  "You summarize earlier turns of a K9 Workbench conversation into a concise, accurate handoff checkpoint. Never invent facts, IDs, file paths, or decisions.";
const ZERO_USAGE: Usage = {
  input: 0,
  output: 0,
  cacheRead: 0,
  cacheWrite: 0,
  totalTokens: 0,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
};

const empiricalCeilings = new Map<string, number>();

export interface CompactionThresholds {
  contextWindow: number;
  reserveTokens: number;
  triggerTokens: number;
  foldTokens: number;
  keepRecentTokens: number;
}

interface SummaryParams {
  sessionId: string;
  projectId: string | null;
  config: K9Config;
  choice: AgentModelChoice;
  threadState: string;
  pendingActions: WorkbenchAction[];
  convertToLlm: (messages: AgentMessage[]) => Message[];
  log: (message: string) => void;
  signal?: AbortSignal;
  focus?: string;
}

export interface CompactionParams extends SummaryParams {
  maxOutputTokens: number;
  contextMessages: AgentMessage[];
  protectedStartIndex: number;
  onStartCompacting: () => void;
}

export interface ManualCompactionParams extends SummaryParams {
  contextMessages: AgentMessage[];
  onStartCompacting: () => void;
}

export type ManualCompactionResult =
  | { kind: "skipped" }
  | { kind: "aborted" }
  | { kind: "failed"; error: string }
  | { kind: "compacted"; messages: AgentMessage[]; nonSystem: AgentMessage[]; compactedCount: number };

export interface ProactiveCompactionParams extends CompactionParams {
  proactiveCompactionsThisTurn: number;
}

export type ProactiveCompactionResult =
  | { kind: "none" }
  | { kind: "aborted" }
  | { kind: "folded"; messages: AgentMessage[]; nonSystem: AgentMessage[] }
  | { kind: "compacted"; messages: AgentMessage[]; nonSystem: AgentMessage[]; compactedCount: number }
  | { kind: "pruned"; messages: AgentMessage[]; nonSystem: AgentMessage[] };

export interface ReactiveCompactionParams extends CompactionParams {
  allowLlm: boolean;
  allowPrune: boolean;
}

export type ReactiveCompactionResult =
  | { kind: "none"; usedLlm: boolean; usedPrune: boolean }
  | { kind: "aborted"; usedLlm: boolean; usedPrune: boolean }
  | { kind: "folded"; usedLlm: boolean; usedPrune: boolean; messages: AgentMessage[]; nonSystem: AgentMessage[] }
  | {
      kind: "compacted";
      usedLlm: boolean;
      usedPrune: boolean;
      messages: AgentMessage[];
      nonSystem: AgentMessage[];
      compactedCount: number;
    }
  | { kind: "pruned"; usedLlm: boolean; usedPrune: boolean; messages: AgentMessage[]; nonSystem: AgentMessage[] };

export function recordEmpiricalCeiling(sessionId: string, modelContextWindow: number, failedInputTokens: number): void {
  if (!Number.isFinite(failedInputTokens) || failedInputTokens <= 0) {
    return;
  }
  if (modelContextWindow > 0 && failedInputTokens >= modelContextWindow) {
    return;
  }
  const ceiling = Math.max(MIN_EMPIRICAL_CEILING, Math.floor(failedInputTokens * 0.9));
  const previous = empiricalCeilings.get(sessionId);
  empiricalCeilings.set(sessionId, previous === undefined ? ceiling : Math.min(previous, ceiling));
}

export function clearEmpiricalCeiling(sessionId: string): void {
  empiricalCeilings.delete(sessionId);
}

export function effectiveContextWindow(sessionId: string, modelContextWindow: number): number {
  const empirical = empiricalCeilings.get(sessionId);
  if (modelContextWindow > 0 && empirical !== undefined) {
    return Math.min(modelContextWindow, empirical);
  }
  if (modelContextWindow > 0) {
    return modelContextWindow;
  }
  return empirical ?? 0;
}

export function compactionThresholds(contextWindow: number, maxOutputTokens: number): CompactionThresholds | null {
  if (!Number.isFinite(contextWindow) || contextWindow <= 0) {
    return null;
  }
  const reserveTokens = Math.max(maxOutputTokens, Math.floor(contextWindow * 0.15));
  const triggerTokens = Math.min(contextWindow - reserveTokens, MAX_TRIGGER_TOKENS);
  if (triggerTokens <= 0) {
    return null;
  }
  const foldTokens = Math.floor(triggerTokens * STAGE1_RATIO);
  const keepRecentTokens = Math.min(24_000, Math.floor(Math.min(contextWindow, MAX_TRIGGER_TOKENS) * 0.25));
  return { contextWindow, reserveTokens, triggerTokens, foldTokens, keepRecentTokens };
}

export function measureWorkbenchContext(
  history: AgentMessage[],
  baselineSystem: SystemMessage | null,
  model: Model<Api>,
  sessionId: string,
  convertToLlm: (messages: AgentMessage[]) => Message[],
  maxOutputTokens = DEFAULT_MAX_OUTPUT_TOKENS
): WorkbenchContextUsage | null {
  const windowTokens = effectiveContextWindow(sessionId, model.contextWindow);
  const thresholds = compactionThresholds(windowTokens, maxOutputTokens);
  if (!thresholds || windowTokens <= 0 || thresholds.triggerTokens <= 0) {
    return null;
  }
  const roundedWindow = Math.round(windowTokens);
  const roundedTrigger = Math.round(thresholds.triggerTokens);
  const nonSystem = history.filter((message) => message.role !== "system");
  if (nonSystem.length === 0) {
    return {
      tokens: 0,
      trigger_tokens: roundedTrigger,
      window_tokens: roundedWindow,
    };
  }
  const effectiveBaseline = baselineSystem ?? getCurrentSystemMessage(history);
  const estimated = estimateTranscriptTokens(effectiveBaseline, nonSystem, convertToLlm);
  const tokens = Number.isFinite(estimated) ? Math.max(0, Math.round(estimated)) : 0;
  return {
    tokens,
    trigger_tokens: roundedTrigger,
    window_tokens: roundedWindow,
  };
}

export function isRetryableOverflowMessage(
  sessionId: string,
  model: Model<Api>,
  message: AssistantMessage,
  maxOutputTokens: number,
  estimatedTokens: number
): boolean {
  const contextWindow = effectiveContextWindow(sessionId, model.contextWindow);
  if (isContextOverflow(message, contextWindow > 0 ? contextWindow : undefined)) {
    return true;
  }
  const desiredMaxOutput = model.maxTokens > 0 ? Math.min(maxOutputTokens, model.maxTokens) : maxOutputTokens;
  if (!isRecoverableLength(message, desiredMaxOutput)) {
    return false;
  }
  if (message.usage.output === 0) {
    return true;
  }
  if (contextWindow <= 0) {
    return false;
  }
  const reserveTokens = Math.max(desiredMaxOutput, Math.floor(contextWindow * 0.15));
  const usageInput = message.usage.input + message.usage.cacheRead + message.usage.cacheWrite;
  return Math.max(estimatedTokens, usageInput) >= contextWindow - reserveTokens * 2;
}

export function trimHistoryBounded(history: AgentMessage[], maxMessages: number): AgentMessage[] {
  if (history.length <= maxMessages) {
    return history;
  }
  const hasCheckpoint = history[0]?.role === "k9_compaction";
  if (hasCheckpoint && maxMessages > 1) {
    const startFrom = Math.max(1, history.length - (maxMessages - 1));
    for (let start = startFrom; start < history.length; start += 1) {
      if (isTurnStartRole(history[start].role)) {
        return [history[0], ...history.slice(start)];
      }
    }
  }
  for (let start = history.length - maxMessages; start < history.length; start += 1) {
    const role = history[start].role;
    if (isTurnStartRole(role) || role === "k9_compaction") {
      return history.slice(start);
    }
  }
  return history;
}

function isTurnStartRole(role: string): boolean {
  return role === "user" || role === "k9_user" || role === "k9_event";
}

function withBaseline(baseline: SystemMessage | undefined, nonSystem: AgentMessage[]): AgentMessage[] {
  return baseline ? [baseline, ...nonSystem] : nonSystem.slice();
}

function estimateTranscriptTokens(
  baseline: SystemMessage | undefined,
  nonSystem: AgentMessage[],
  convertToLlm: (messages: AgentMessage[]) => Message[]
): number {
  return estimateContextTokens(convertToLlm(withBaseline(baseline, nonSystem))).tokens;
}

function estimateSingleMessageTokens(
  message: AgentMessage,
  convertToLlm: (messages: AgentMessage[]) => Message[]
): number {
  const converted = convertToLlm([message]);
  let total = 0;
  for (const item of converted) {
    total += estimateMessageTokens(item);
  }
  return Math.max(1, total);
}

function toolResultTextLength(message: ToolResultMessage): number {
  let chars = 0;
  for (const block of message.content) {
    if (block.type === "text") {
      chars += block.text.length;
    }
  }
  return chars;
}

function foldToolResult(message: ToolResultMessage, now: number): ToolResultMessage | null {
  const chars = toolResultTextLength(message);
  if (chars <= OLD_TOOL_RESULT_MAX_CHARS) {
    return null;
  }
  const status = message.isError ? "error, " : "";
  return {
    ...message,
    content: [
      {
        type: "text",
        text: `[Earlier ${message.toolName} result (${status}${chars} chars) omitted to save context.]`,
      },
    ],
    timestamp: now,
  };
}

function freshTimestampAfter(messages: AgentMessage[]): number {
  let latest = 0;
  for (const message of messages) {
    if (typeof message.timestamp === "number" && message.timestamp > latest) {
      latest = message.timestamp;
    }
  }
  return Math.max(Date.now(), latest + 1);
}

function invalidatePrePruneUsage(messages: AgentMessage[]): AgentMessage[] {
  if (messages.length === 0) {
    return messages;
  }
  const fresh = freshTimestampAfter(messages);
  if (messages[0].role !== "assistant") {
    return [{ ...messages[0], timestamp: fresh }, ...messages.slice(1)];
  }
  return messages.map((message) => (message.role === "assistant" ? { ...message, usage: ZERO_USAGE } : message));
}

function foldOldToolResults(
  nonSystem: AgentMessage[],
  splitIndex: number
): { messages: AgentMessage[]; folded: boolean } {
  let folded = false;
  const now = freshTimestampAfter(nonSystem);
  const next = nonSystem.map((message, index) => {
    if (index >= splitIndex || message.role !== "toolResult") {
      return message;
    }
    const replacement = foldToolResult(message, now);
    if (!replacement) {
      return message;
    }
    folded = true;
    return replacement;
  });
  return { messages: folded ? next : nonSystem, folded };
}

function hasCompactableContent(prefix: AgentMessage[]): boolean {
  if (prefix.length === 0) {
    return false;
  }
  if (prefix.length === 1 && prefix[0].role === "k9_compaction") {
    return false;
  }
  return true;
}

function pickSplitFromCandidates(
  nonSystem: AgentMessage[],
  candidates: number[],
  keepRecentTokens: number,
  convertToLlm: (messages: AgentMessage[]) => Message[]
): number | null {
  if (candidates.length === 0) {
    return null;
  }
  let chosen = candidates[candidates.length - 1];
  let keptTokens = 0;
  let upper = nonSystem.length;
  for (let idx = candidates.length - 1; idx >= 0; idx -= 1) {
    const boundary = candidates[idx];
    let sliceTokens = 0;
    for (let i = boundary; i < upper; i += 1) {
      sliceTokens += estimateSingleMessageTokens(nonSystem[i], convertToLlm);
    }
    if (keptTokens + sliceTokens > keepRecentTokens) {
      break;
    }
    keptTokens += sliceTokens;
    chosen = boundary;
    upper = boundary;
  }
  return hasCompactableContent(nonSystem.slice(0, chosen)) ? chosen : null;
}

function findSplitIndex(
  nonSystem: AgentMessage[],
  keepRecentTokens: number,
  protectedStartIndex: number,
  allowMidTurnSplit: boolean,
  convertToLlm: (messages: AgentMessage[]) => Message[]
): number | null {
  const minSplit = nonSystem[0]?.role === "k9_compaction" ? 2 : 1;
  const maxSplit = allowMidTurnSplit
    ? nonSystem.length - 1
    : Math.min(Math.max(0, protectedStartIndex), nonSystem.length - 1);
  if (maxSplit < minSplit) {
    return null;
  }
  const turnCandidates: number[] = [];
  for (let i = minSplit; i <= maxSplit; i += 1) {
    if (isTurnStartRole(nonSystem[i].role)) {
      turnCandidates.push(i);
    }
  }
  const turnSplit = pickSplitFromCandidates(nonSystem, turnCandidates, keepRecentTokens, convertToLlm);
  if (turnSplit !== null || !allowMidTurnSplit) {
    return turnSplit;
  }
  const assistantCandidates: number[] = [];
  for (let i = minSplit; i <= maxSplit; i += 1) {
    if (nonSystem[i].role === "assistant") {
      assistantCandidates.push(i);
    }
  }
  return pickSplitFromCandidates(nonSystem, assistantCandidates, keepRecentTokens, convertToLlm);
}

function extractText(message: AssistantMessage): string {
  return message.content
    .filter((block) => block.type === "text")
    .map((block) => block.text)
    .join("\n")
    .trim();
}

function formatPendingActions(actions: WorkbenchAction[]): string {
  const pending = actions.filter((action) => action.state === "pending");
  if (pending.length === 0) {
    return "";
  }
  return `[Pending confirmation actions] ${JSON.stringify(
    pending.map(({ id, tool_call_id, tool, task_id, summary, expires_at }) => ({
      id,
      tool_call_id,
      tool,
      ...(task_id ? { task_id } : {}),
      summary,
      expires_at,
    }))
  )}`;
}

function normalizeFocus(focus?: string): string {
  if (!focus) {
    return "";
  }
  const trimmed = focus.trim();
  if (!trimmed) {
    return "";
  }
  return trimmed.length > MANUAL_FOCUS_MAX_CHARS ? trimmed.slice(0, MANUAL_FOCUS_MAX_CHARS).trim() : trimmed;
}

function buildSummaryInstruction(
  hasPriorSummary: boolean,
  threadState: string,
  pendingActions: WorkbenchAction[],
  focus?: string
): string {
  const pendingBlock = formatPendingActions(pendingActions);
  const normalizedFocus = normalizeFocus(focus);
  const focusBlock = normalizedFocus
    ? `Focus instructions from the maintainer (prioritize preserving these details): ${normalizedFocus}`
    : "";
  return [
    hasPriorSummary
      ? "Update and merge the earlier [Conversation summary] with all subsequent messages above into one concise replacement summary so this conversation can continue cleanly without losing essential context. Drop details that were superseded."
      : "Summarize all messages above into one concise checkpoint so this conversation can continue cleanly without losing essential context.",
    "Do not call any tools. Reply with only the summary using these exact headings:",
    "## Goal & Constraints",
    "## Decisions & Verified Facts",
    "## Active Tasks / PRs / Files / IDs",
    "## Pending Actions & Open Questions",
    "Keep exact task IDs, PR/issue numbers, branch names, file paths, commit SHAs, pending confirmation action IDs/tool_call_ids, and open question IDs. Omit raw logs, long tool dumps, and resolved chatter.",
    focusBlock,
    threadState,
    pendingBlock,
  ]
    .filter(Boolean)
    .join("\n\n");
}

function truncateText(text: string, limit: number): string {
  return text.length > limit ? `${text.slice(0, limit)}… (truncated)` : text;
}

function serializeMessageForChunk(message: AgentMessage, convertToLlm: (messages: AgentMessage[]) => Message[]): string {
  if (message.role === "k9_compaction") {
    return `[Earlier summary]\n${message.summary}`;
  }
  const converted = convertToLlm([message]);
  const parts: string[] = [];
  for (const item of converted) {
    if (item.role === "user") {
      const body =
        typeof item.content === "string"
          ? item.content
          : item.content
              .map((block) => (block.type === "text" ? block.text : "[image omitted]"))
              .join("\n");
      parts.push(`USER: ${truncateText(body, 6000)}`);
    } else if (item.role === "assistant") {
      const blocks: string[] = [];
      for (const block of item.content) {
        if (block.type === "text" && block.text.trim()) {
          blocks.push(truncateText(block.text.trim(), 4000));
        } else if (block.type === "toolCall") {
          blocks.push(`[tool_call ${block.name}(${truncateText(JSON.stringify(block.arguments), 400)})]`);
        }
      }
      if (blocks.length > 0) {
        parts.push(`ASSISTANT: ${blocks.join("\n")}`);
      }
    } else if (item.role === "toolResult") {
      const text = item.content
        .map((block) => (block.type === "text" ? block.text : "[image omitted]"))
        .join("\n");
      parts.push(
        `TOOL(${item.toolName}${item.isError ? ", error" : ""}): ${truncateText(text, OLD_TOOL_RESULT_MAX_CHARS)}`
      );
    }
  }
  return parts.join("\n");
}

async function callSummarizer(
  config: K9Config,
  choice: AgentModelChoice,
  usageContext: UsageContext,
  messages: Message[],
  log: (message: string) => void,
  signal?: AbortSignal
): Promise<{ text: string | null; overflow: boolean; aborted: boolean; error?: string }> {
  if (DEMO_MODE) {
    return { text: null, overflow: false, aborted: false, error: demoUnavailableMessage("compaction") };
  }
  if (signal?.aborted) {
    return { text: null, overflow: false, aborted: true };
  }
  const liveConfig = currentConfig(config);
  const current = liveConfig.dispatcher.providers[choice.name];
  if (!current) {
    return { text: null, overflow: false, aborted: false, error: `${choice.name} is no longer an API provider.` };
  }
  const blocked = budgetBlockReason(liveConfig, choice.name);
  if (blocked) {
    log(`Workbench compaction skipped (${choice.name}: ${blocked})`);
    return { text: null, overflow: false, aborted: false, error: `${choice.name}: ${blocked}` };
  }
  const provider = { ...current, type: choice.provider.type, auth: choice.provider.auth, model: choice.provider.model };
  const hasTools = getCurrentTools(messages).length > 0;
  try {
    const response = await models.completeSimple(
      choice.model,
      { messages },
      {
        apiKey: choice.apiKey,
        maxTokens: COMPACT_MAX_OUTPUT_TOKENS,
        identity: { attribution: null },
        ...(hasTools ? { toolChoice: "none" as const } : {}),
        signal,
      }
    );
    const ok = response.stopReason !== "error" && response.stopReason !== "aborted";
    recordApiUsage(liveConfig, choice.name, provider, tokenUsageFromPi(response.usage), usageContext, ok);
    if (response.stopReason === "aborted" || signal?.aborted) {
      return { text: null, overflow: false, aborted: true };
    }
    if (response.stopReason === "error") {
      const overflow = isContextOverflow(response, choice.model.contextWindow > 0 ? choice.model.contextWindow : undefined);
      const error = response.errorMessage || "summarizer error";
      if (!overflow) {
        log(`Workbench compaction failed: ${error}`);
      }
      return { text: null, overflow, aborted: false, error };
    }
    const text = extractText(response);
    if (!text) {
      log("Workbench compaction returned empty summary");
      return { text: null, overflow: false, aborted: false, error: "The model returned an empty summary." };
    }
    return { text: redactSecrets(text).text, overflow: false, aborted: false };
  } catch (err) {
    if (signal?.aborted) {
      return { text: null, overflow: false, aborted: true };
    }
    const error = err instanceof Error ? err.message : String(err);
    log(`Workbench compaction failed: ${error}`);
    return { text: null, overflow: false, aborted: false, error };
  }
}

async function summarizeChunked(
  params: SummaryParams,
  toCompact: AgentMessage[],
  contextWindow: number,
  usageContext: UsageContext
): Promise<{ summary: string | null; aborted: boolean; error?: string }> {
  const safeWindow = contextWindow > 0 ? contextWindow : 128_000;
  const chunkTokenBudget = Math.max(12_000, Math.floor((safeWindow - COMPACT_MAX_OUTPUT_TOKENS * 2) * 0.6));
  const chunkCharLimit = chunkTokenBudget * 3;
  let runningSummary = toCompact[0]?.role === "k9_compaction" ? toCompact[0].summary : "";
  const bodyMessages = toCompact[0]?.role === "k9_compaction" ? toCompact.slice(1) : toCompact;
  const serialized = bodyMessages
    .map((message) => serializeMessageForChunk(message, params.convertToLlm))
    .filter(Boolean);
  if (serialized.length === 0) {
    return { summary: runningSummary || null, aborted: false };
  }

  const chunks: string[] = [];
  let currentChunk = "";
  for (const entry of serialized) {
    const clipped = truncateText(entry, Math.max(4000, Math.floor(chunkCharLimit * 0.8)));
    if (currentChunk && currentChunk.length + clipped.length + 2 > chunkCharLimit) {
      chunks.push(currentChunk);
      currentChunk = clipped;
    } else {
      currentChunk = currentChunk ? `${currentChunk}\n\n${clipped}` : clipped;
    }
  }
  if (currentChunk) {
    chunks.push(currentChunk);
  }

  const systemMessage: SystemMessage = {
    role: "system",
    content: FALLBACK_SUMMARIZER_SYSTEM,
    timestamp: 0,
  };
  for (const chunk of chunks) {
    const instruction = buildSummaryInstruction(
      Boolean(runningSummary),
      params.threadState,
      params.pendingActions,
      params.focus
    );
    const promptText = [
      runningSummary ? `[Conversation summary]\n${runningSummary}` : "",
      `<messages>\n${chunk}\n</messages>`,
      instruction,
    ]
      .filter(Boolean)
      .join("\n\n");
    const userMessage: UserMessage = {
      role: "user",
      content: promptText,
      timestamp: Date.now(),
    };
    const outcome = await callSummarizer(
      params.config,
      params.choice,
      usageContext,
      [systemMessage, userMessage],
      params.log,
      params.signal
    );
    if (outcome.aborted) {
      return { summary: null, aborted: true };
    }
    if (!outcome.text) {
      return { summary: null, aborted: false, error: outcome.error };
    }
    runningSummary = outcome.text;
  }
  return { summary: runningSummary || null, aborted: false };
}

async function summarizePrefix(
  params: SummaryParams,
  baselineSystem: SystemMessage | undefined,
  toCompact: AgentMessage[],
  contextWindow: number
): Promise<{ summary: string | null; aborted: boolean; error?: string }> {
  const usageContext: UsageContext = {
    purpose: "k9_agent",
    projectId: params.projectId,
    sessionId: params.sessionId,
  };
  const hasPriorSummary = toCompact[0]?.role === "k9_compaction";
  const instruction: UserMessage = {
    role: "user",
    content: buildSummaryInstruction(hasPriorSummary, params.threadState, params.pendingActions, params.focus),
    timestamp: Date.now(),
  };
  const fastPrefix = params.convertToLlm(toCompact);
  const fastMessages: Message[] = baselineSystem
    ? [baselineSystem, ...fastPrefix, instruction]
    : [...fastPrefix, instruction];
  const summarizerInputBudget =
    contextWindow > 0
      ? Math.max(16_000, contextWindow - Math.max(COMPACT_MAX_OUTPUT_TOKENS * 2, Math.floor(contextWindow * 0.15)))
      : 120_000;

  if (estimateContextTokens(fastMessages).tokens <= summarizerInputBudget) {
    const fast = await callSummarizer(
      params.config,
      params.choice,
      usageContext,
      fastMessages,
      params.log,
      params.signal
    );
    if (fast.aborted) {
      return { summary: null, aborted: true };
    }
    if (fast.text) {
      return { summary: fast.text, aborted: false };
    }
    if (!fast.overflow) {
      return { summary: null, aborted: false, error: fast.error };
    }
  }
  return summarizeChunked(params, toCompact, contextWindow, usageContext);
}

function buildCompactedResult(
  baselineSystem: SystemMessage | undefined,
  toCompact: AgentMessage[],
  keptTail: AgentMessage[],
  summary: string
): { messages: AgentMessage[]; nonSystem: AgentMessage[]; compactedCount: number } {
  const prior = toCompact[0]?.role === "k9_compaction" ? toCompact[0] : null;
  const compactedCount = prior ? prior.compacted_count + (toCompact.length - 1) : toCompact.length;
  const checkpoint: WorkbenchCompactionMessage = {
    role: "k9_compaction",
    summary,
    compacted_count: compactedCount,
    timestamp: freshTimestampAfter([...toCompact, ...keptTail]),
  };
  const nonSystem: AgentMessage[] = [checkpoint, ...keptTail];
  return {
    messages: withBaseline(baselineSystem, nonSystem),
    nonSystem,
    compactedCount,
  };
}

function pruneOldestTurns(
  baselineSystem: SystemMessage | undefined,
  nonSystem: AgentMessage[],
  targetTokens: number,
  protectedStartIndex: number,
  allowMidTurnSplit: boolean,
  convertToLlm: (messages: AgentMessage[]) => Message[]
): { messages: AgentMessage[]; nonSystem: AgentMessage[]; pruned: boolean } {
  const beforeTokens = estimateTranscriptTokens(baselineSystem, nonSystem, convertToLlm);
  const beforeCount = nonSystem.length;
  const maxDrop = allowMidTurnSplit
    ? nonSystem.length - 1
    : Math.min(Math.max(0, protectedStartIndex), nonSystem.length - 1);
  if (maxDrop <= 0) {
    return { messages: withBaseline(baselineSystem, nonSystem), nonSystem, pruned: false };
  }

  const candidateStarts: number[] = [];
  for (let i = 1; i <= maxDrop; i += 1) {
    if (isTurnStartRole(nonSystem[i].role)) {
      candidateStarts.push(i);
    }
  }
  if (candidateStarts.length === 0 && allowMidTurnSplit) {
    for (let i = 1; i <= maxDrop; i += 1) {
      if (nonSystem[i].role === "assistant") {
        candidateStarts.push(i);
      }
    }
  }
  if (candidateStarts.length === 0) {
    return { messages: withBaseline(baselineSystem, nonSystem), nonSystem, pruned: false };
  }

  const checkpoint = nonSystem[0]?.role === "k9_compaction" ? nonSystem[0] : null;
  let best: AgentMessage[] | null = null;
  for (const start of candidateStarts) {
    const candidate = invalidatePrePruneUsage(
      checkpoint && start > 1 ? [checkpoint, ...nonSystem.slice(start)] : nonSystem.slice(start)
    );
    const est = estimateTranscriptTokens(baselineSystem, candidate, convertToLlm);
    best = candidate;
    if (est <= targetTokens) {
      break;
    }
  }

  if (best && checkpoint && estimateTranscriptTokens(baselineSystem, best, convertToLlm) > targetTokens) {
    const lastStart = candidateStarts[candidateStarts.length - 1];
    const withoutCheckpoint = invalidatePrePruneUsage(nonSystem.slice(lastStart));
    if (withoutCheckpoint.length > 0) {
      best = withoutCheckpoint;
    }
  }

  if (!best) {
    return { messages: withBaseline(baselineSystem, nonSystem), nonSystem, pruned: false };
  }
  const afterTokens = estimateTranscriptTokens(baselineSystem, best, convertToLlm);
  const pruned = best.length < beforeCount || afterTokens < beforeTokens;
  return {
    messages: withBaseline(baselineSystem, pruned ? best : nonSystem),
    nonSystem: pruned ? best : nonSystem,
    pruned,
  };
}

export async function compactProactively(params: ProactiveCompactionParams): Promise<ProactiveCompactionResult> {
  const baselineSystem = getCurrentSystemMessage(params.contextMessages);
  const originalNonSystem = params.contextMessages.filter((message) => message.role !== "system");
  const contextWindow = effectiveContextWindow(params.sessionId, params.choice.model.contextWindow);
  const thresholds = compactionThresholds(contextWindow, params.maxOutputTokens);

  if (!thresholds) {
    if (originalNonSystem.length <= FALLBACK_HISTORY_LIMIT) {
      return { kind: "none" };
    }
    const trimmed = trimHistoryBounded(originalNonSystem, FALLBACK_HISTORY_LIMIT);
    if (trimmed.length >= originalNonSystem.length) {
      return { kind: "none" };
    }
    return { kind: "pruned", messages: withBaseline(baselineSystem, trimmed), nonSystem: trimmed };
  }

  let nonSystem = originalNonSystem;
  let estimated = estimateTranscriptTokens(baselineSystem, nonSystem, params.convertToLlm);
  if (estimated < thresholds.foldTokens) {
    return { kind: "none" };
  }

  const splitIndex = findSplitIndex(
    nonSystem,
    thresholds.keepRecentTokens,
    params.protectedStartIndex,
    false,
    params.convertToLlm
  );
  if (splitIndex === null) {
    return { kind: "none" };
  }

  const stage1 = foldOldToolResults(nonSystem, splitIndex);
  if (stage1.folded) {
    nonSystem = stage1.messages;
    estimated = estimateTranscriptTokens(baselineSystem, nonSystem, params.convertToLlm);
    if (estimated < thresholds.triggerTokens) {
      return { kind: "folded", messages: withBaseline(baselineSystem, nonSystem), nonSystem };
    }
  }

  if (estimated < thresholds.triggerTokens || params.proactiveCompactionsThisTurn >= 1) {
    return stage1.folded
      ? { kind: "folded", messages: withBaseline(baselineSystem, nonSystem), nonSystem }
      : { kind: "none" };
  }

  const toCompact = nonSystem.slice(0, splitIndex);
  const keptTail = nonSystem.slice(splitIndex);
  if (!hasCompactableContent(toCompact)) {
    return stage1.folded
      ? { kind: "folded", messages: withBaseline(baselineSystem, nonSystem), nonSystem }
      : { kind: "none" };
  }

  params.onStartCompacting();
  const { summary, aborted } = await summarizePrefix(params, baselineSystem, toCompact, thresholds.contextWindow);
  if (aborted) {
    return { kind: "aborted" };
  }
  if (summary) {
    const compacted = buildCompactedResult(baselineSystem, toCompact, keptTail, summary);
    params.log(
      `Workbench agent compacted ${compacted.compactedCount} earlier message(s) in session ${params.sessionId}`
    );
    return { kind: "compacted", ...compacted };
  }

  if (estimated >= thresholds.contextWindow - thresholds.reserveTokens) {
    const pruned = pruneOldestTurns(
      baselineSystem,
      nonSystem,
      Math.floor(thresholds.triggerTokens * 0.75),
      params.protectedStartIndex,
      false,
      params.convertToLlm
    );
    if (pruned.pruned) {
      params.log(`Workbench agent pruned earlier turns after summarizer fallback in session ${params.sessionId}`);
      return { kind: "pruned", messages: pruned.messages, nonSystem: pruned.nonSystem };
    }
  }

  return stage1.folded
    ? { kind: "folded", messages: withBaseline(baselineSystem, nonSystem), nonSystem }
    : { kind: "none" };
}

export async function compactReactively(params: ReactiveCompactionParams): Promise<ReactiveCompactionResult> {
  const baselineSystem = getCurrentSystemMessage(params.contextMessages);
  const originalNonSystem = params.contextMessages.filter((message) => message.role !== "system");
  const beforeTokens = estimateTranscriptTokens(baselineSystem, originalNonSystem, params.convertToLlm);
  const beforeCount = originalNonSystem.length;
  const contextWindow = effectiveContextWindow(params.sessionId, params.choice.model.contextWindow);
  const thresholds = compactionThresholds(contextWindow, params.maxOutputTokens);
  const keepRecentTokens = thresholds ? Math.min(thresholds.keepRecentTokens, Math.floor(beforeTokens * 0.35)) : 12_000;
  const targetTokens = thresholds
    ? Math.min(Math.floor(thresholds.triggerTokens * 0.75), Math.floor(beforeTokens * 0.65))
    : Math.floor(beforeTokens * 0.65);

  let nonSystem = originalNonSystem;
  let usedLlm = false;
  let usedPrune = false;

  const splitIndex = findSplitIndex(
    nonSystem,
    keepRecentTokens,
    nonSystem.length,
    true,
    params.convertToLlm
  );

  let foldedAny = false;
  if (splitIndex !== null) {
    const stage1 = foldOldToolResults(nonSystem, splitIndex);
    if (stage1.folded) {
      nonSystem = stage1.messages;
      foldedAny = true;
    }
  }

  if (params.allowLlm && splitIndex !== null) {
    const toCompact = nonSystem.slice(0, splitIndex);
    const keptTail = nonSystem.slice(splitIndex);
    if (hasCompactableContent(toCompact)) {
      usedLlm = true;
      params.onStartCompacting();
      const { summary, aborted } = await summarizePrefix(params, baselineSystem, toCompact, contextWindow);
      if (aborted) {
        return { kind: "aborted", usedLlm, usedPrune };
      }
      if (summary) {
        const compacted = buildCompactedResult(baselineSystem, toCompact, keptTail, summary);
        const afterTokens = estimateTranscriptTokens(baselineSystem, compacted.nonSystem, params.convertToLlm);
        if (afterTokens < beforeTokens || compacted.nonSystem.length < beforeCount) {
          params.log(
            `Workbench agent recovered from context limit by compacting ${compacted.compactedCount} message(s) in session ${params.sessionId}`
          );
          return { kind: "compacted", usedLlm, usedPrune, ...compacted };
        }
      }
    }
  }

  if (params.allowPrune) {
    usedPrune = true;
    const pruned = pruneOldestTurns(
      baselineSystem,
      nonSystem,
      targetTokens,
      nonSystem.length,
      true,
      params.convertToLlm
    );
    if (pruned.pruned) {
      const afterTokens = estimateTranscriptTokens(baselineSystem, pruned.nonSystem, params.convertToLlm);
      if (afterTokens < beforeTokens || pruned.nonSystem.length < beforeCount) {
        params.log(`Workbench agent recovered from context limit by pruning earlier turns in session ${params.sessionId}`);
        return { kind: "pruned", usedLlm, usedPrune, messages: pruned.messages, nonSystem: pruned.nonSystem };
      }
    }
  }

  if (foldedAny) {
    const afterTokens = estimateTranscriptTokens(baselineSystem, nonSystem, params.convertToLlm);
    if (afterTokens < beforeTokens) {
      return { kind: "folded", usedLlm, usedPrune, messages: withBaseline(baselineSystem, nonSystem), nonSystem };
    }
  }

  return { kind: "none", usedLlm, usedPrune };
}

function isCompletedAssistantMessage(message: AgentMessage): boolean {
  return message.role === "assistant" && message.stopReason !== "error" && message.stopReason !== "aborted";
}

export function canCompactManually(messages: AgentMessage[]): boolean {
  const nonSystem = messages.filter((message) => message.role !== "system");
  if (nonSystem.length === 0) {
    return false;
  }
  if (nonSystem[0].role === "k9_compaction") {
    const after = nonSystem.slice(1);
    return after.some(isCompletedAssistantMessage);
  }
  return nonSystem.some(isCompletedAssistantMessage);
}

function estimateMessagesTokens(
  messages: AgentMessage[],
  convertToLlm: (messages: AgentMessage[]) => Message[]
): number {
  let total = 0;
  for (const message of messages) {
    total += estimateSingleMessageTokens(message, convertToLlm);
  }
  return total;
}

function findManualSplit(
  nonSystem: AgentMessage[],
  convertToLlm: (messages: AgentMessage[]) => Message[]
): { toCompact: AgentMessage[]; keptTail: AgentMessage[] } {
  const totalTokens = estimateMessagesTokens(nonSystem, convertToLlm);
  if (totalTokens > MANUAL_KEEP_RECENT_TOKENS) {
    const splitIndex = findSplitIndex(
      nonSystem,
      MANUAL_KEEP_RECENT_TOKENS,
      nonSystem.length,
      false,
      convertToLlm
    );
    if (splitIndex !== null) {
      return {
        toCompact: nonSystem.slice(0, splitIndex),
        keptTail: nonSystem.slice(splitIndex),
      };
    }
  }
  return { toCompact: nonSystem, keptTail: [] };
}

export async function compactManually(params: ManualCompactionParams): Promise<ManualCompactionResult> {
  const baselineSystem = getCurrentSystemMessage(params.contextMessages);
  const nonSystem = params.contextMessages.filter((message) => message.role !== "system");
  if (!canCompactManually(nonSystem)) {
    return { kind: "skipped" };
  }
  const { toCompact, keptTail } = findManualSplit(nonSystem, params.convertToLlm);
  if (!hasCompactableContent(toCompact)) {
    return { kind: "skipped" };
  }
  const contextWindow = effectiveContextWindow(params.sessionId, params.choice.model.contextWindow);
  params.onStartCompacting();
  const { summary, aborted, error } = await summarizePrefix(params, baselineSystem, toCompact, contextWindow);
  if (aborted) {
    return { kind: "aborted" };
  }
  if (!summary) {
    return { kind: "failed", error: error || "Couldn't summarize earlier messages." };
  }
  const compacted = buildCompactedResult(baselineSystem, toCompact, keptTail, summary);
  params.log(
    `Workbench agent manually compacted ${compacted.compactedCount} message(s) in session ${params.sessionId}`
  );
  return { kind: "compacted", ...compacted };
}
