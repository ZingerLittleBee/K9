import { currentConfig, resolveAgentModel } from "./agent-model";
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
import { GIT_TIMEOUT_MS, gitEnv, redactSecrets } from "./secret-guard";
import type { K9Config, MemoryBatch, MemoryBatchKind, MemoryEntry, ProjectConfig, RepoConfig } from "./types";
import { formatUsd, memoryLimitReached } from "./usage";

export interface ProjectDocuments {
  brief: string;
  guides: Map<string, string>;
}

export interface TakenBack {
  text: string;
  at: string;
}

export interface MemoryHost {
  log: (message: string) => void;
  enabled: () => boolean;
  signal: AbortSignal;
}

const HARD_DEADLINE_MS = 10 * 60_000;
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
const LIMIT_STOP = "stopped at the daily limit";

export function stoppedAtLimit({ error }: Pick<MemoryBatch, "error">): boolean {
  return error?.startsWith(LIMIT_STOP) ?? false;
}

export function lastBatchNotStopped(db: K9Database, projectId: string, kind: MemoryBatchKind): MemoryBatch | null {
  let last = db.lastMemoryBatch(projectId, kind);
  while (last && stoppedAtLimit(last)) {
    last = db.lastMemoryBatch(projectId, kind, last.id);
  }
  return last;
}

export function iso(ms: number): string {
  return new Date(ms).toISOString();
}

export function section(title: string, body: string): string {
  return `# ${title}\n${redactSecrets(body).text.trim() || "(none)"}`;
}

export function noteLine(entry: MemoryEntry, settled: TakenBack[], doubt = ""): string {
  const tasks = [...new Set(entry.evidence.map((item) => item.task_id).filter(Boolean))];
  const takenBackAt = settled.reduce((newest, { text, at }) => (text === entry.text && at > newest ? at : newest), "");
  const facts = [
    entry.topic,
    entry.repo_key ?? "all repositories",
    entry.how_to ? "how-to" : "",
    entry.source === "maintainer" ? "from the maintainer" : "from runs",
    `${entry.evidence.length} sightings${tasks.length > 0 ? ` in ${tasks.join(", ")}` : ""}`,
    entry.active_since ? `in use since ${entry.active_since.slice(0, 10)}, given to ${entry.shown} runs on own code` : "",
    entry.trap ? `trap "${entry.trap}" came back in ${entry.recurred} of them` : "",
    entry.hold ? `held back: ${entry.hold}` : "",
    doubt,
    takenBackAt ? `the maintainer took back a change to it at ${takenBackAt.slice(0, 16)}, so only what they typed later changes it` : "",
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
  if (guides.size === 0 && project.repos.length > 0) {
    throw new Error(`No default branch of ${project.name} could be read`);
  }
  return { brief: section("Project", renderProjectBrief(project)), guides };
}

export function refusedLast(last: MemoryBatch | null): string {
  const refused = (last?.changes ?? []).filter((change) => change.refused);
  const lines = refused.map(({ op, memory_id, reason }) => `- ${op}${memory_id === null ? "" : ` m${memory_id}`}: ${reason}`);
  return lines.length > 0 ? section("What K9 refused last time", lines.join("\n")) : "";
}

export function takenBack(db: K9Database, project: ProjectConfig): { settled: TakenBack[]; removed: TakenBack[] } {
  const settled: TakenBack[] = [];
  const removed: TakenBack[] = [];
  for (const { op, before, after, undone_at: at } of db.listUndoneMemoryBatches(project.id).flatMap((batch) => batch.changes)) {
    if (!at || op === "seen") continue;
    if (before) settled.push({ text: before.text, at });
    if (after && after.text !== before?.text) removed.push({ text: after.text, at });
  }
  return { settled, removed };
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
  const overLimit = new AbortController();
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
    signal: AbortSignal.any([signal, overLimit.signal, AbortSignal.timeout(HARD_DEADLINE_MS)]),
    onActivity: (activity) => {
      if (activity.phase === "thinking" && memoryLimitReached(currentConfig(config), db)) {
        overLimit.abort();
      }
    },
  }).catch((err) => {
    if (!(err instanceof RepoReaderAborted) || signal.aborted) {
      throw err;
    }
    throw overLimit.signal.aborted
      ? new Error(`${LIMIT_STOP} of ${formatUsd(currentConfig(config).memory.daily_limit_usd)}`)
      : new RepoReaderError("budget", `no answer within ${HARD_DEADLINE_MS / 60_000} minutes`);
  });
  if (result.stopReason === "length") {
    throw new RepoReaderError("budget", "the answer was cut off");
  }
  return result.text;
}
