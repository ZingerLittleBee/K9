import { resolveAgentModel } from "./agent-model";
import type { K9Database } from "./db";
import { resolveMainRef } from "./disk-audit";
import { runCommand } from "./exec";
import { guardInstanceConfig, renderProjectBrief } from "./projects";
import {
  RepoReaderAborted,
  RepoReaderError,
  runRepoReaderAgent,
  type RepoReaderLimits,
  type RepoReaderToolName,
} from "./repo-reader";
import { GIT_TIMEOUT_MS, gitEnv } from "./secret-guard";
import type { K9Config, MemoryEntry, ProjectConfig, RepoConfig } from "./types";
import { dayStart, formatUsd } from "./usage";

export interface ProjectDocuments {
  brief: string;
  guides: Map<string, string>;
}

export interface MemoryHost {
  log: (message: string) => void;
  enabled: () => boolean;
  signal: AbortSignal;
}

const HARD_DEADLINE_MS = 10 * 60_000;
const DAILY_LIMIT_USD = 3;
const UNPRICED_CALL_USD = 0.1;
const GUIDE_MAX_CHARS = 16_000;
const TOOLS: readonly RepoReaderToolName[] = ["list_repo_files", "read_repo_file", "search_repo"];
const LIMITS: RepoReaderLimits = {
  maxTurns: 8,
  maxToolCalls: 24,
  maxToolCallsPerTurn: 8,
  maxToolOutputChars: 80_000,
  softDeadlineMs: 4 * 60_000,
  researchMaxOutputTokens: 32_000,
  finalMaxOutputTokens: 32_000,
  requestTimeoutMs: 3 * 60_000,
  maxRetries: 2,
};
const FINAL_PROMPT = "K9: stop reading now. Reply with only the JSON object, and nothing else.";
const NUDGE_PROMPT = "K9: your last reply was empty. Reply with only the JSON object.";
const LINK_TARGET = /^\S+\.md$/;
const TAKEN_BACK = "the maintainer took back an earlier change to this note, so only their newer words change it";

export function overMemoryBudget(db: K9Database): boolean {
  const { cost_usd, unpriced_calls } = db.apiUsageTotals("purpose = 'memory' AND created_at >= ?", dayStart().toISOString());
  return cost_usd + unpriced_calls * UNPRICED_CALL_USD >= DAILY_LIMIT_USD;
}

export function iso(ms: number): string {
  return new Date(ms).toISOString();
}

export function section(title: string, body: string): string {
  return `# ${title}\n${body.trim() || "(none)"}`;
}

export function noteLine(entry: MemoryEntry, settled: string[], missing: string[] = []): string {
  const tasks = [...new Set(entry.evidence.map((item) => item.task_id).filter(Boolean))];
  const facts = [
    entry.topic,
    entry.repo_key ?? "all repositories",
    entry.how_to ? "how-to" : "",
    entry.source === "maintainer" ? "from the maintainer" : "from runs",
    `${entry.evidence.length} sightings${tasks.length > 0 ? ` in ${tasks.join(", ")}` : ""}`,
    entry.active_since ? `in use since ${entry.active_since.slice(0, 10)}, given to ${entry.shown} runs on own code` : "",
    entry.trap ? `trap "${entry.trap}" came back in ${entry.recurred} of them` : "",
    entry.hold ? `held back: ${entry.hold}` : "",
    missing.length > 0 ? `not found on the default branch: ${missing.join(", ")}` : "",
    settled.includes(entry.text) ? TAKEN_BACK : "",
  ].filter(Boolean);
  const heard = entry.evidence
    .filter((item) => item.kind === "line")
    .map((item) => `\n  the maintainer said (${item.at.slice(0, 16)}): ${item.text}`);
  return `m${entry.id} [${facts.join("; ")}]\n  ${entry.text}${entry.detail ? `\n  detail: ${entry.detail}` : ""}${heard.join("")}`;
}

async function repoGuide(repo: RepoConfig): Promise<string | null> {
  const git = (...args: string[]) =>
    runCommand(["git", "-C", repo.repo_path, ...args], { timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() });
  const ref = await resolveMainRef(repo.repo_path, repo.base_branch);
  if (!ref) {
    return null;
  }
  const [ahead, behind] = (await git("rev-list", "--left-right", "--count", `HEAD...${ref}`)).stdout.trim().split(/\s+/);
  const lines = [`The tools read the maintainer's checkout, which is ${ahead || "?"} commits ahead of the default branch and ${behind || "?"} behind it.`];
  for (const name of ["AGENTS.md", "CLAUDE.md"]) {
    const shown = await git("show", `${ref}:${name}`);
    if (shown.exitCode === 0 && shown.stdout.trim() && !LINK_TARGET.test(shown.stdout.trim())) {
      lines.push(`${name}:`, shown.stdout.slice(0, GUIDE_MAX_CHARS));
      break;
    }
  }
  return section(`Repository ${repo.key}`, lines.join("\n"));
}

export async function projectDocuments(project: ProjectConfig): Promise<ProjectDocuments> {
  const guides = new Map<string, string>();
  for (const repo of project.repos) {
    const guide = await repoGuide(repo);
    if (guide !== null) guides.set(repo.key, guide);
  }
  if (guides.size === 0) {
    throw new Error(`No default branch of ${project.name} could be read`);
  }
  return { brief: section("Project", renderProjectBrief(project)), guides };
}

export function settledTexts(db: K9Database, project: ProjectConfig): string[] {
  const changes = db.listUndoneMemoryBatches(project.id).flatMap((batch) => batch.changes);
  return changes.flatMap(({ op, before, refused }) => (before && op !== "seen" && !refused ? [before.text] : []));
}

export async function askMemoryAgent(
  config: K9Config,
  db: K9Database,
  project: ProjectConfig,
  sessionId: string,
  systemPrompt: string,
  prompt: string,
  signal: AbortSignal
): Promise<string> {
  const overBudget = new AbortController();
  const result = await runRepoReaderAgent({
    config: guardInstanceConfig({ ...config, projects: [project] }),
    project,
    choice: resolveAgentModel(config),
    usageContext: { purpose: "memory", projectId: project.id, sessionId },
    runId: sessionId,
    systemPrompt,
    prompt,
    finalPrompt: FINAL_PROMPT,
    nudgePrompt: NUDGE_PROMPT,
    tools: TOOLS,
    limits: LIMITS,
    signal: AbortSignal.any([signal, overBudget.signal, AbortSignal.timeout(HARD_DEADLINE_MS)]),
    onActivity: (activity) => {
      if (activity.phase === "thinking" && overMemoryBudget(db)) {
        overBudget.abort();
      }
    },
  }).catch((err) => {
    if (!(err instanceof RepoReaderAborted) || signal.aborted) {
      throw err;
    }
    throw overBudget.signal.aborted
      ? new Error(`stopped at the daily limit of ${formatUsd(DAILY_LIMIT_USD)}`)
      : new RepoReaderError("budget", `no answer within ${HARD_DEADLINE_MS / 60_000} minutes`);
  });
  if (result.stopReason === "length") {
    throw new RepoReaderError("budget", "the answer was cut off");
  }
  return result.text;
}
