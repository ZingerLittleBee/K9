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

export function noteLine(entry: MemoryEntry, remarks: string[] = []): string {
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
    ...remarks,
  ].filter(Boolean);
  const heard = entry.evidence
    .filter((item) => item.kind === "line")
    .map((item) => `\n  the maintainer said (${item.at.slice(0, 16)}): ${item.text}`);
  return `m${entry.id} [${facts.join("; ")}]\n  ${entry.text}${entry.detail ? `\n  detail: ${entry.detail}` : ""}${heard.join("")}`;
}

export async function defaultBranch(repo: RepoConfig): Promise<string> {
  const ref = await resolveMainRef(repo.repo_path, repo.base_branch);
  if (!ref) {
    throw new Error(`The default branch ${repo.base_branch} of ${repo.key} could not be read`);
  }
  return ref;
}

async function repoGuide(repo: RepoConfig): Promise<string> {
  const git = (...args: string[]) =>
    runCommand(["git", "-C", repo.repo_path, ...args], { timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() });
  const ref = await defaultBranch(repo);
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
  const guides = await Promise.all(project.repos.map(async (repo): Promise<[string, string]> => [repo.key, await repoGuide(repo)]));
  return { brief: section("Project", renderProjectBrief(project)), guides: new Map(guides) };
}

export function settledTexts(db: K9Database, project: ProjectConfig): string[] {
  const changes = db.listUndoneAudits(project.id).flatMap((batch) => batch.changes);
  return changes.flatMap((change) => (change.before && !change.refused ? [change.before.text] : []));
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
  let answeredAt = Date.now();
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
      answeredAt = Date.now();
      if (activity.phase === "thinking" && overMemoryBudget(db)) {
        overBudget.abort();
      }
    },
  }).catch((err) => {
    if (!(err instanceof RepoReaderAborted) || signal.aborted) {
      throw err;
    }
    if (overBudget.signal.aborted) {
      throw new Error(`stopped at the daily limit of ${formatUsd(DAILY_LIMIT_USD)}`);
    }
    const stalled = Date.now() - answeredAt > LIMITS.requestTimeoutMs;
    throw new RepoReaderError(stalled ? "provider" : "budget", `no answer within ${HARD_DEADLINE_MS / 60_000} minutes`);
  });
  if (result.stopReason === "length") {
    throw new RepoReaderError("budget", "the answer was cut off");
  }
  return result.text;
}
