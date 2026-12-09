import { resolveSecret } from "./config";
import type { GitHubIssue, GitHubPR } from "./github";
import type { EffortLevel, K9Config, ProviderConfig } from "./types";

export interface IssueTriageDecision {
  kind: "bug" | "feature" | "question" | "duplicate";
  has_enough_info: boolean;
  missing_info: string[];
  summary: string;
  draft_followup: string;
}

export interface PRScreenDecision {
  decision: "proceed" | "close_recommended" | "security_blocked";
  touches_build_scripts: boolean;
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
    headers: {
      "content-type": "application/json",
      "x-api-key": apiKey,
      "anthropic-version": "2023-06-01",
    },
    body: JSON.stringify({
      model: provider.model,
      max_tokens: 1536,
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
  const data = (await res.json()) as { content?: Array<{ type: string; text?: string }> };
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
  const thinkingLevel = effort === "max" ? "HIGH" : effort.toUpperCase();
  const res = await fetch(endpoint, {
    method: "POST",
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

const TRIAGE_SYSTEM_PROMPT = `You are the metadata-only dispatcher for Heeler, a native iOS (SwiftUI) companion app for herdr, herdr-core, tmux, and Rex over SSH.
You ONLY classify and route GitHub issues from their title and body. You do NOT access local source code.
Return a single JSON object with exact keys:
{
  "kind": "bug" | "feature" | "question" | "duplicate",
  "has_enough_info": boolean,
  "missing_info": string[],
  "summary": string,
  "draft_followup": string
}
Rules:
- For "bug", set has_enough_info=false if the report lacks concrete reproduction steps, expected vs actual behavior, or basic environment context (iOS/app version or backend type when relevant).
- When has_enough_info=false, draft_followup should be a polite, concise English GitHub comment asking specifically for the missing_info items.
- For "feature" or "question", set has_enough_info=true and draft_followup="".
- Keep summary under 120 characters.`;

export async function triageIssueMetadata(
  config: K9Config,
  issue: GitHubIssue
): Promise<DispatchOutcome<IssueTriageDecision>> {
  const userPrompt = [
    `Issue #${issue.number}`,
    `Title: ${issue.title}`,
    `Author: ${issue.author?.login || "unknown"}`,
    `Existing labels: ${(issue.labels || []).map((l) => l.name).join(", ") || "none"}`,
    "",
    "Body:",
    (issue.body || "(empty)").slice(0, 6000),
  ].join("\n");

  return dispatchStructured<IssueTriageDecision>(config, TRIAGE_SYSTEM_PROMPT, userPrompt);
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

const PR_SCREEN_SYSTEM_PROMPT = `You are the pre-execution PR screener for Heeler, a native iOS (SwiftUI) app built locally on the maintainer's Mac.
Before K9 checks out a PR worktree or runs xcodebuild locally, screen the public PR diff for:
1. Build/script supply-chain security risks (hidden shell execution, exfiltration, suspicious curl/wget/env access, unauthorized remote package URLs, malicious build phases in Makefile, project.yml, Package.swift, scripts/, .github/, ci_scripts/).
2. Whether the PR has real engineering value (fixes a real bug, improves UX, or adds useful functionality). Note: minor missing changelog/localization/lint issues are STILL valuable ("proceed"), because our local agent will take over and fix them. Only use "close_recommended" for spam, empty/nonsense edits, or clearly harmful/off-scope changes.

Return a single JSON object with exact keys:
{
  "decision": "proceed" | "close_recommended" | "security_blocked",
  "touches_build_scripts": boolean,
  "summary": string,
  "security_findings": string[],
  "draft_comment": string
}
Rules:
- Use "security_blocked" if ANY suspicious or unsafe execution exists in build/script/config files, and list concrete findings in security_findings.
- Use "close_recommended" only if the PR clearly has no value, and provide a polite concise English draft_comment.
- Otherwise use "proceed" and set draft_comment="".
- Keep summary under 140 characters.`;

export async function screenPRDiff(
  config: K9Config,
  pr: GitHubPR,
  files: string[],
  diff: string
): Promise<DispatchOutcome<PRScreenDecision>> {
  const prioritized = prioritizeDiffForScreening(diff);
  const userPrompt = [
    `PR #${pr.number}`,
    `Title: ${pr.title}`,
    `Author: ${pr.author?.login || "unknown"}`,
    `Changed files (${files.length}): ${files.join(", ") || "unknown"}`,
    "",
    "Description:",
    (pr.body || "(empty)").slice(0, 2000),
    "",
    "Diff:",
    prioritized || "(empty diff)",
  ].join("\n");

  return dispatchStructured<PRScreenDecision>(config, PR_SCREEN_SYSTEM_PROMPT, userPrompt);
}
