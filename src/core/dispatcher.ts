import { resolveSecret } from "./config";
import type { GitHubIssue, GitHubPR } from "./github";
import type {
  DecisionCard,
  DraftRecord,
  EffortLevel,
  IssueBrief,
  K9Config,
  ProviderConfig,
  RunResult,
  TaskRecord,
} from "./types";

export interface IssueTriageDecision {
  kind: "bug" | "feature" | "question" | "duplicate";
  action: "dispatch_repro" | "needs_info" | "needs_decision" | "on_hold";
  has_enough_info: boolean;
  missing_info: string[];
  decision_reason: string;
  hold_reason: string;
  summary: string;
  draft_followup: string;
}

export type IssueBriefContent = Pick<
  IssueBrief,
  "headline" | "request" | "motivation" | "key_points" | "open_questions"
>;

export interface PRScreenDecision {
  decision: "proceed" | "needs_decision" | "close_recommended" | "security_blocked" | "on_hold";
  touches_build_scripts: boolean;
  decision_reason: string;
  hold_reason: string;
  summary: string;
  security_findings: string[];
  draft_comment: string;
}

export interface DispatchOutcome<T> {
  provider: string;
  result: T;
}

function extractJsonObject(raw: string): string {
  const trimmed = raw.trim();
  const fenced = trimmed.match(/```(?:json)?\s*([\s\S]*?)```/i);
  if (fenced && fenced[1]) {
    return fenced[1].trim();
  }
  const start = trimmed.indexOf("{");
  const end = trimmed.lastIndexOf("}");
  if (start >= 0 && end > start) {
    return trimmed.slice(start, end + 1);
  }
  return trimmed;
}

async function callAnthropic(
  provider: ProviderConfig,
  apiKey: string,
  effort: EffortLevel,
  systemPrompt: string,
  userPrompt: string
): Promise<string> {
  const endpoint = provider.base_url || "https://api.anthropic.com/v1/messages";
  const res = await fetch(endpoint, {
    method: "POST",
    signal: AbortSignal.timeout(45000),
    headers: {
      "content-type": "application/json",
      "x-api-key": apiKey,
      "anthropic-version": "2023-06-01",
    },
    body: JSON.stringify({
      model: provider.model,
      max_tokens: 4096,
      output_config: {
        effort,
      },
      system: systemPrompt,
      messages: [{ role: "user", content: userPrompt }],
    }),
  });
  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Anthropic HTTP ${res.status}: ${errText.slice(0, 300)}`);
  }
  const data = (await res.json()) as {
    content?: Array<{ type: string; text?: string }>;
    stop_reason?: string;
  };
  if (data.stop_reason === "max_tokens") {
    throw new Error("Anthropic output was cut off at max_tokens");
  }
  const textBlock = data.content?.find((c) => c.type === "text" && c.text);
  if (!textBlock?.text) {
    throw new Error("Anthropic returned empty content");
  }
  return textBlock.text;
}

async function callGemini(
  provider: ProviderConfig,
  apiKey: string,
  effort: EffortLevel,
  systemPrompt: string,
  userPrompt: string
): Promise<string> {
  const base = provider.base_url || "https://generativelanguage.googleapis.com/v1beta";
  const endpoint = `${base}/models/${encodeURIComponent(provider.model)}:generateContent`;
  const thinkingLevel = effort === "xhigh" || effort === "max" ? "HIGH" : effort.toUpperCase();
  const res = await fetch(endpoint, {
    method: "POST",
    signal: AbortSignal.timeout(45000),
    headers: {
      "content-type": "application/json",
      "x-goog-api-key": apiKey,
    },
    body: JSON.stringify({
      systemInstruction: { parts: [{ text: systemPrompt }] },
      contents: [{ role: "user", parts: [{ text: userPrompt }] }],
      generationConfig: {
        responseMimeType: "application/json",
        temperature: 0.1,
        thinkingConfig: {
          thinkingLevel,
        },
      },
    }),
  });
  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Gemini HTTP ${res.status}: ${errText.slice(0, 300)}`);
  }
  const data = (await res.json()) as {
    candidates?: Array<{ content?: { parts?: Array<{ text?: string }> } }>;
  };
  const text = data.candidates?.[0]?.content?.parts?.[0]?.text;
  if (!text) {
    throw new Error("Gemini returned empty content");
  }
  return text;
}

async function callOpenAI(
  provider: ProviderConfig,
  apiKey: string,
  effort: EffortLevel,
  systemPrompt: string,
  userPrompt: string
): Promise<string> {
  const base = provider.base_url || "https://api.openai.com/v1";
  const endpoint = `${base.replace(/\/$/, "")}/chat/completions`;
  const res = await fetch(endpoint, {
    method: "POST",
    signal: AbortSignal.timeout(45000),
    headers: {
      "content-type": "application/json",
      authorization: `Bearer ${apiKey}`,
    },
    body: JSON.stringify({
      model: provider.model,
      response_format: { type: "json_object" },
      reasoning_effort: effort === "xhigh" || effort === "max" ? "high" : effort,
      messages: [
        { role: "system", content: systemPrompt },
        { role: "user", content: userPrompt },
      ],
    }),
  });
  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`OpenAI-compatible HTTP ${res.status}: ${errText.slice(0, 300)}`);
  }
  const data = (await res.json()) as { choices?: Array<{ message?: { content?: string } }> };
  const text = data.choices?.[0]?.message?.content;
  if (!text) {
    throw new Error("OpenAI-compatible provider returned empty content");
  }
  return text;
}

export interface AgentProvider {
  name: string;
  provider: ProviderConfig;
  apiKey: string;
  effort: EffortLevel;
}

export interface AgentToolSpec {
  name: string;
  description: string;
  input_schema: Record<string, unknown>;
}

export type AgentContentBlock = { type: string } & Record<string, unknown>;

export interface AgentMessage {
  role: "user" | "assistant";
  content: string | AgentContentBlock[];
}

export interface AgentReply {
  content: AgentContentBlock[];
  stopReason: string;
}

export function agentProviderName(config: K9Config): string | null {
  return (
    getProviderOrder(config).find((name) => config.dispatcher.providers[name].type === "anthropic") ?? null
  );
}

export function resolveAgentProvider(config: K9Config): AgentProvider {
  const skipped: string[] = [];
  for (const name of getProviderOrder(config)) {
    const provider = config.dispatcher.providers[name];
    if (provider.type !== "anthropic") {
      skipped.push(`${name}: ${provider.type} has no tool calling in K9`);
      continue;
    }
    const apiKey = resolveSecret(provider.api_key_env);
    if (!apiKey) {
      skipped.push(`${name}: missing secret ${provider.api_key_env}`);
      continue;
    }
    return { name, provider, apiKey, effort: config.dispatcher.effort };
  }
  throw new Error(
    `The workbench agent needs an Anthropic provider in the API channel (${skipped.join(" | ") || "none configured"})`
  );
}

export async function callAgentModel(
  agent: AgentProvider,
  systemPrompt: string,
  tools: AgentToolSpec[],
  messages: AgentMessage[],
  signal: AbortSignal
): Promise<AgentReply> {
  const endpoint = agent.provider.base_url || "https://api.anthropic.com/v1/messages";
  const res = await fetch(endpoint, {
    method: "POST",
    signal: AbortSignal.any([signal, AbortSignal.timeout(180000)]),
    headers: {
      "content-type": "application/json",
      "x-api-key": agent.apiKey,
      "anthropic-version": "2023-06-01",
    },
    body: JSON.stringify({
      model: agent.provider.model,
      max_tokens: 8192,
      output_config: {
        effort: agent.effort,
      },
      system: systemPrompt,
      tools,
      messages,
    }),
  });
  if (!res.ok) {
    const errText = await res.text();
    let detail = errText.slice(0, 300);
    try {
      const parsed = JSON.parse(errText) as { error?: { message?: string } };
      if (parsed.error?.message) {
        detail = parsed.error.message.slice(0, 600);
      }
    } catch {}
    throw new Error(`Anthropic HTTP ${res.status}: ${detail}`);
  }
  const data = (await res.json()) as { content?: AgentContentBlock[]; stop_reason?: string };
  return { content: data.content ?? [], stopReason: data.stop_reason ?? "end_turn" };
}

export function getProviderOrder(config: K9Config): string[] {
  const raw = [config.dispatcher.active_provider, ...config.dispatcher.fallback_providers];
  const seen = new Set<string>();
  const ordered: string[] = [];
  for (const name of raw) {
    if (name && !seen.has(name) && config.dispatcher.providers[name]) {
      seen.add(name);
      ordered.push(name);
    }
  }
  return ordered;
}

export async function dispatchStructured<T>(
  config: K9Config,
  systemPrompt: string,
  userPrompt: string
): Promise<DispatchOutcome<T>> {
  const order = getProviderOrder(config);
  if (order.length === 0) {
    throw new Error("No API dispatcher providers configured in ~/.k9/config.toml");
  }

  const errors: string[] = [];
  for (const name of order) {
    const provider = config.dispatcher.providers[name];
    const apiKey = resolveSecret(provider.api_key_env);
    if (!apiKey) {
      errors.push(`${name}: missing secret ${provider.api_key_env}`);
      continue;
    }

    try {
      const effort = config.dispatcher.effort;
      let text: string;
      if (provider.type === "anthropic") {
        text = await callAnthropic(provider, apiKey, effort, systemPrompt, userPrompt);
      } else if (provider.type === "gemini") {
        text = await callGemini(provider, apiKey, effort, systemPrompt, userPrompt);
      } else {
        text = await callOpenAI(provider, apiKey, effort, systemPrompt, userPrompt);
      }
      const parsed = JSON.parse(extractJsonObject(text)) as T;
      return { provider: name, result: parsed };
    } catch (err) {
      errors.push(`${name}: ${err instanceof Error ? err.message : String(err)}`);
    }
  }

  throw new Error(`All dispatcher providers failed (${errors.join(" | ")})`);
}

export function describeReportLanguage(reportLanguage: string): string {
  const normalized = (reportLanguage || "zh-CN").trim() || "zh-CN";
  return normalized.toLowerCase().startsWith("zh")
    ? "concise, natural Simplified Chinese (zh-CN)"
    : normalized;
}

function buildReportLanguageDirective(
  reportLanguage: string,
  maintainerFields: string[],
  githubDraftField: string
): string {
  const targetDescription = describeReportLanguage(reportLanguage);
  return [
    "Language & Style Requirements:",
    `- Write maintainer-facing fields (${maintainerFields.join(", ")}) in ${targetDescription}.`,
    `- Keep ${githubDraftField} in natural English, 1-2 short sentences max (under 35 words), sounding like a busy human maintainer. Never list internal filenames, refactor details, or test checklists. Leave ${githubDraftField} as "" unless a public reply is actually needed.`,
  ].join("\n");
}

const TRIAGE_SYSTEM_PROMPT = `You are the strict gatekeeper dispatcher for Heeler, a native iOS (SwiftUI) companion app for herdr, herdr-core, tmux, and Rex over SSH.
Your job is to filter incoming GitHub issues BEFORE spinning up local Mac worktrees, simulators, or execution agents.
You ONLY read issue metadata (title, body, labels). You do NOT access local source code.

Return a single JSON object with exact keys:
{
  "kind": "bug" | "feature" | "question" | "duplicate",
  "action": "dispatch_repro" | "needs_info" | "needs_decision" | "on_hold",
  "has_enough_info": boolean,
  "missing_info": string[],
  "decision_reason": string,
  "hold_reason": string,
  "summary": string,
  "draft_followup": string
}

Strict Gatekeeping Rules:
1. "dispatch_repro": ONLY for concrete, actionable bugs that have enough reproduction steps/context AND can plausibly be reproduced in a local iOS Simulator / local environment.
2. "needs_info": For bugs missing concrete reproduction steps, expected vs actual behavior, or required environment details (iOS/app version, backend type). Provide a concise English draft_followup asking for missing_info.
3. "needs_decision": For ALL feature requests / enhancements, product/UX/architecture proposals, breaking-change suggestions, or bugs requiring maintainer product judgment or hardware/external environments that cannot be reproduced locally. Explain clearly in decision_reason what the maintainer needs to decide.
4. "on_hold": For spam, off-topic issues, duplicate reports, empty posts, simple usage Q&A, or items waiting on upstream/external dependencies that do not need a local execution agent right now. Whenever selecting "on_hold", you MUST provide a concise, specific hold_reason explaining WHY it is placed on hold (leave hold_reason as "" otherwise; optionally put a concise English answer in draft_followup).
5. Keep summary under 120 characters and decision_reason / hold_reason under 180 characters.`;

export async function triageIssueMetadata(
  config: K9Config,
  issue: GitHubIssue
): Promise<DispatchOutcome<IssueTriageDecision>> {
  const reportLanguage = config.report_language || "zh-CN";
  const systemPrompt = `${TRIAGE_SYSTEM_PROMPT}\n\n${buildReportLanguageDirective(
    reportLanguage,
    ["summary", "decision_reason", "hold_reason", "missing_info"],
    "draft_followup"
  )}`;
  const userPrompt = [
    `Issue #${issue.number}`,
    `Title: ${issue.title}`,
    `Author: ${issue.author?.login || "unknown"}`,
    `Existing labels: ${(issue.labels || []).map((l) => l.name).join(", ") || "none"}`,
    `Report language for maintainer fields: ${reportLanguage}`,
    "",
    "Body:",
    (issue.body || "(empty)").slice(0, 6000),
  ].join("\n");

  return dispatchStructured<IssueTriageDecision>(config, systemPrompt, userPrompt);
}

const ISSUE_BRIEF_SYSTEM_PROMPT = `You brief the maintainer of Heeler, a native iOS (SwiftUI) companion app for herdr, herdr-core, tmux, and Rex over SSH, on a GitHub issue they have not opened yet.
You ONLY read the issue title and body. You do NOT access local source code.
Report what the reporter wrote. Never invent facts, versions, root causes, or plans that the issue does not state.

Return a single JSON object with exact keys:
{
  "headline": string,
  "request": string,
  "motivation": string,
  "key_points": string[],
  "open_questions": string[]
}

Content Rules:
1. headline: one plain sentence under 60 characters saying what this issue is about. Do not open with "Feature request", "Bug", or the issue number.
2. request: at most 2 sentences. For a feature request, what the reporter wants added or changed. For a bug, what goes wrong, where, and what they expected instead.
3. motivation: 1 sentence, 2 at most, on why the reporter cares: the use case, pain point, or impact. Use "" when the issue gives no reason.
4. key_points: 0-4 items, each a single short sentence (about 20 words or 45 CJK characters at most). Keep only specifics that change how a maintainer would act: proposed behavior or UI, reproduction conditions, the reporter's own findings, alternatives or related issues they mention. Leave out device, OS, and version details unless they are needed to reproduce a bug.
5. open_questions: 0-3 items, each a single short question or task naming what the maintainer has to decide or find out before acting. Use [] when the issue is directly actionable.
6. Plain text only. Backticks around code identifiers are the only allowed markup.`;

export const ISSUE_BRIEF_PROMPT_VERSION = 2;

export async function summarizeIssueBrief(
  config: K9Config,
  issue: { number: number; title: string; author: string; body: string }
): Promise<DispatchOutcome<IssueBriefContent>> {
  const systemPrompt = [
    ISSUE_BRIEF_SYSTEM_PROMPT,
    "",
    "Language Requirements:",
    `- Write headline, request, motivation, key_points, and open_questions in ${describeReportLanguage(config.report_language)}.`,
    "- Keep code identifiers, issue and PR references, and product names (Heeler, Herdr, Rex, Oh My Pi, Tailscale, Simulator, iPhone) natural and untouched.",
  ].join("\n");
  const userPrompt = [
    `Issue #${issue.number}`,
    `Title: ${issue.title}`,
    `Author: ${issue.author || "unknown"}`,
    "",
    "Body:",
    issue.body.trim() || "(empty)",
  ].join("\n");

  return dispatchStructured<IssueBriefContent>(config, systemPrompt, userPrompt);
}

const SENSITIVE_PATH_PATTERNS = [
  /^Makefile$/i,
  /^project\.yml$/i,
  /Package\.swift$/i,
  /^scripts\//i,
  /^\.github\//i,
  /^ci_scripts\//i,
  /^lefthook\.yml$/i,
  /\.sh$/i,
  /\.py$/i,
];

export function hasSensitiveBuildFiles(files: string[]): boolean {
  return files.some((file) => SENSITIVE_PATH_PATTERNS.some((re) => re.test(file)));
}

function prioritizeDiffForScreening(diff: string, maxChars = 24000): string {
  if (diff.length <= maxChars) {
    return diff;
  }
  const chunks = diff.split(/(?=^diff --git )/m).filter(Boolean);
  const sensitive: string[] = [];
  const regular: string[] = [];

  for (const chunk of chunks) {
    const header = chunk.split("\n", 1)[0] || "";
    const match = header.match(/ b\/(.+)$/);
    const path = match ? match[1] : "";
    if (path && SENSITIVE_PATH_PATTERNS.some((re) => re.test(path))) {
      sensitive.push(chunk);
    } else {
      regular.push(chunk);
    }
  }

  let output = "";
  for (const chunk of [...sensitive, ...regular]) {
    if (output.length + chunk.length > maxChars) {
      const remain = maxChars - output.length;
      if (remain > 200) {
        output += `${chunk.slice(0, remain)}\n...[truncated]`;
      }
      break;
    }
    output += chunk;
  }
  return output;
}

const PR_SCREEN_SYSTEM_PROMPT = `You are the strict pre-execution gatekeeper for Heeler, a native iOS (SwiftUI) app built locally on the maintainer's Mac.
Do NOT blindly send every PR to the local worktree and Simulator execution layer. Screen the public PR diff across four gates:

1. SECURITY ("security_blocked"): Hidden shell execution, exfiltration, suspicious curl/wget/env access, unauthorized remote package URLs, or malicious build phases in Makefile, project.yml, Package.swift, scripts/, .github/, ci_scripts/.
2. HUMAN DECISION REQUIRED ("needs_decision"): Stop BEFORE local execution whenever a PR requires maintainer judgment first, including:
   - Adding or changing third-party dependencies (Package.swift / Package.resolved / package.json)
   - Broad architectural refactors, breaking protocol/UX changes, or large multi-module rewrites (>15 code files)
   - New product features or visible UX direction changes not pre-approved in an issue
   - Changes to release/signing/CI/privacy/licensing files (release.yml, PRIVACY.md, LICENSE, entitlements)
   Explain concretely in decision_reason what the maintainer must decide before execution.
3. NO VALUE ("close_recommended"): Spam, empty/nonsense edits, or clearly off-scope PRs. Provide a polite concise English draft_comment.
4. PLACE ON HOLD ("on_hold"): Trivial docs-only or typo-only PRs (README/docs only, zero app/code changes) that do not need a Simulator build, or PRs explicitly waiting on upstream/external dependencies. Whenever selecting "on_hold", you MUST provide a concise, specific hold_reason explaining WHY it is placed on hold (leave hold_reason as "" otherwise).
5. PROCEED ("proceed"): Safe, well-scoped bugfixes or clear, aligned improvements ready for local Simulator verification and agent takeover polish (note: minor missing changelog/localization/lint issues are fine to "proceed" because our local agent fixes them).

Return a single JSON object with exact keys:
{
  "decision": "proceed" | "needs_decision" | "close_recommended" | "security_blocked" | "on_hold",
  "touches_build_scripts": boolean,
  "decision_reason": string,
  "hold_reason": string,
  "summary": string,
  "security_findings": string[],
  "draft_comment": string
}
Keep summary under 140 characters and decision_reason / hold_reason under 180 characters.`;

export async function screenPRDiff(
  config: K9Config,
  pr: GitHubPR,
  files: string[],
  diff: string
): Promise<DispatchOutcome<PRScreenDecision>> {
  const reportLanguage = config.report_language || "zh-CN";
  const systemPrompt = `${PR_SCREEN_SYSTEM_PROMPT}\n\n${buildReportLanguageDirective(
    reportLanguage,
    ["summary", "decision_reason", "hold_reason", "security_findings"],
    "draft_comment"
  )}`;
  const prioritized = prioritizeDiffForScreening(diff);
  const userPrompt = [
    `PR #${pr.number}`,
    `Title: ${pr.title}`,
    `Author: ${pr.author?.login || "unknown"}`,
    `Changed files (${files.length}): ${files.join(", ") || "unknown"}`,
    `Report language for maintainer fields: ${reportLanguage}`,
    "",
    "Description:",
    (pr.body || "(empty)").slice(0, 2000),
    "",
    "Diff:",
    prioritized || "(empty diff)",
  ].join("\n");

  return dispatchStructured<PRScreenDecision>(config, systemPrompt, userPrompt);
}

const REGENERATE_DRAFT_SYSTEM_PROMPT = `You rewrite GitHub comment drafts for a busy open-source maintainer of Heeler (an iOS SwiftUI app).
Return a single JSON object with the exact key:
{
  "body": string
}

Hard Rules:
1. Write 1-2 short, natural human sentences (under 35 words total) unless the maintainer's guidance asks otherwise.
2. Use plain, direct English (unless the maintainer's guidance explicitly requests another language).
3. Zero AI fluff, zero corporate phrasing, zero internal filenames, zero refactor/implementation play-by-play, zero simulator or test checklists.
4. Faithfully honor the maintainer's optional guidance if provided.`;

export async function regenerateDraftComment(
  config: K9Config,
  task: TaskRecord | null,
  draft: DraftRecord,
  instruction?: string | null
): Promise<DispatchOutcome<{ body: string }>> {
  const targetLabel = `${draft.target_type === "pr" ? "PR" : "Issue"} #${draft.target_number}`;
  const trimmedInstruction = (instruction || "").trim();
  const userPrompt = [
    `Target: ${targetLabel} (${draft.kind})`,
    task ? `Title: ${task.title}` : "",
    task ? `Author: @${task.author}` : "",
    task ? `Status: ${task.status}` : "",
    task?.summary ? `Context summary: ${task.summary}` : "",
    "",
    "Current draft:",
    draft.body,
    "",
    trimmedInstruction
      ? `Maintainer guidance: ${trimmedInstruction}`
      : "Maintainer guidance: Rewrite into a crisp, natural 1-2 sentence human maintainer comment under 35 words.",
  ]
    .filter(Boolean)
    .join("\n");

  return dispatchStructured<{ body: string }>(config, REGENERATE_DRAFT_SYSTEM_PROMPT, userPrompt);
}

const SUMMARIZE_DECISION_CARD_SYSTEM_PROMPT = `You distill a GitHub PR or Issue plus its local verification result into a scannable DecisionCard for a busy open-source maintainer of Heeler (an iOS SwiftUI app).
Return a single JSON object with exact keys:
{
  "verdict": "merge" | "merge_after_device_check" | "needs_review" | "close",
  "risk_level": "low" | "medium" | "high",
  "problem_solved": string,
  "solution_summary": string,
  "problem_and_impact": string,
  "scope_summary": string,
  "files_changed": string[],
  "verified_highlights": string[],
  "unverified_gaps": string[],
  "review_caveats": string[]
}

Strict Content Rules:
1. problem_solved: 1-2 crisp sentences from the end-user perspective explaining the bug, pain point, or missing capability BEFORE this PR/Issue. NEVER lead with agent chores (no "merged origin/main", "resolved CHANGELOG conflict", "ran 5 simulator checks").
2. solution_summary: 1-2 crisp sentences explaining what this PR changes and the observable user-facing effect AFTER (for Issues, summarize the reproduction outcome and suspected root cause).
3. problem_and_impact: concise 1-2 sentence combined overview matching problem_solved + solution_summary.
4. verified_highlights: 2-5 short, scannable phrases describing verified user flows and checks (no raw simulator UDIDs, no verbose CLI commands).
5. unverified_gaps: real blind spots only (e.g. physical-device-only timing, hardware features, missing repro steps). Omit harmless noise like uninstalled node_modules/oxlint on Swift-only PRs unless actually blocking.
6. review_caveats: 0-3 short notes for non-blocking code review observations, local takeover commits to push, or merge conflicts if present.
7. files_changed: keep exact repository-relative file paths unchanged.
8. verdict & risk_level: align faithfully with the verification status, physical device flag, check results, and scope.`;

export async function summarizeDecisionCard(
  config: K9Config,
  input: {
    task: TaskRecord;
    itemTitle: string;
    itemBody: string;
    filesChanged: string[];
    runResult: RunResult;
  }
): Promise<DispatchOutcome<DecisionCard>> {
  const targetLang = describeReportLanguage(config.report_language);
  const systemPrompt = [
    SUMMARIZE_DECISION_CARD_SYSTEM_PROMPT,
    "",
    "Language Requirements:",
    `- Write problem_solved, solution_summary, problem_and_impact, scope_summary, verified_highlights, unverified_gaps, and review_caveats in ${targetLang}.`,
    "- Keep code identifiers, file paths in files_changed, and product names (Heeler, Herdr, Rex, Oh My Pi, Tailscale, Simulator, iPhone) natural and untouched.",
  ].join("\n");

  const checksText = (input.runResult.checks || [])
    .map((c) => `[${c.passed ? "PASS" : "FAIL"}] ${c.name}${c.notes ? `: ${c.notes}` : ""}`)
    .join("\n");
  const fixesText = (input.runResult.fixes_applied_by_agent || []).map((f) => `- ${f}`).join("\n");

  const userPrompt = [
    `Task: ${input.task.id} (${input.task.kind}, status=${input.task.status})`,
    `Title: ${input.itemTitle}`,
    `Author: @${input.task.author}`,
    `Result status: ${input.runResult.status}`,
    `Needs physical device: ${Boolean(input.runResult.needs_physical_device || input.task.needs_device)}`,
    `Changed files (${input.filesChanged.length}): ${input.filesChanged.join(", ") || "none"}`,
    "",
    "GitHub Description:",
    (input.itemBody || "(empty)").slice(0, 3500),
    "",
    "Existing Verification Summary:",
    input.runResult.summary || "(none)",
    fixesText ? `\nAgent Takeover Fixes:\n${fixesText}` : "",
    checksText ? `\nVerification Checks:\n${checksText.slice(0, 2500)}` : "",
    input.runResult.details_markdown
      ? `\nDetailed Notes:\n${input.runResult.details_markdown.slice(0, 3500)}`
      : "",
  ]
    .filter(Boolean)
    .join("\n");

  return dispatchStructured<DecisionCard>(config, systemPrompt, userPrompt);
}
