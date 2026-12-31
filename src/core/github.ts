import { unlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runCommand } from "./exec";
import { sameRepoSlug } from "./projects";
import type { CICheckItem, CIStatus, MergeableStatus, RelatedPRRecord } from "./types";

export interface GitHubStatusCheckEntry {
  __typename?: string;
  name?: string;
  workflowName?: string | null;
  status?: string | null;
  conclusion?: string | null;
  detailsUrl?: string | null;
  context?: string | null;
  state?: string | null;
  targetUrl?: string | null;
  startedAt?: string | null;
  completedAt?: string | null;
}

export type MergeMethod = "squash" | "merge" | "rebase";

export interface GitHubPRPushTarget {
  number: number;
  state: string;
  baseRefName: string;
  headRefName: string;
  headRefOid: string;
  isCrossRepository: boolean;
  maintainerCanModify: boolean;
  headRepository?: { name: string } | null;
  headRepositoryOwner?: { login: string } | null;
}

export interface GitHubPR {
  number: number;
  title: string;
  body: string;
  url: string;
  state: string;
  isDraft: boolean;
  author: { login: string };
  headRefOid: string;
  headRefName: string;
  baseRefName: string;
  isCrossRepository?: boolean;
  statusCheckRollup?: GitHubStatusCheckEntry[];
  mergeable?: MergeableStatus;
  mergeStateStatus?: string;
  reviewDecision?: string | null;
  additions?: number;
  deletions?: number;
  changedFiles?: number;
  comments?: GitHubComment[];
  commentsCount: number;
  createdAt?: string;
  closingIssuesReferences?: Array<{
    number: number;
    url?: string;
    repository?: { name?: string; owner?: { login?: string } } | null;
  }>;
}

export interface GitHubReviewThread {
  id: string;
  commentId: string | null;
  path: string;
  line: number | null;
  author: string;
  isBot: boolean;
  isBugbot: boolean;
  body: string;
  url: string;
  updatedAt: string;
  isOutdated: boolean;
  commentsCount: number;
}

export interface PRMergeReadBack {
  state: string;
  mergedAt: string | null;
  baseRefName: string;
  mergeStateStatus: string | null;
  headRefOid: string | null;
}

export interface PRBaseState {
  state: string;
  baseRefName: string;
  headRefOid: string | null;
  mergeCommit: string | null;
  isCrossRepository: boolean;
  updatedAt: string | null;
}

export interface GitHubActivityItem {
  id: string;
  kind: "comment" | "review" | "review_comment";
  author: string;
  isBot: boolean;
  viewerDidAuthor: boolean;
  isMinimized: boolean;
  body: string;
  createdAt: string;
  url: string | null;
  state: "APPROVED" | "CHANGES_REQUESTED" | "COMMENTED" | null;
  path: string | null;
}

export interface ExistingFixMatch {
  ref: string;
  kind: "open_pr" | "main_commit";
  title: string;
  url?: string;
}

export interface GitHubComment {
  id?: string;
  author?: { login?: string } | null;
  body?: string;
  createdAt?: string;
  isMinimized?: boolean;
  viewerDidAuthor?: boolean;
  isBot?: boolean;
}

export interface GitHubIssue {
  number: number;
  title: string;
  body: string;
  url: string;
  state: string;
  author: { login: string };
  labels: Array<{ name: string }>;
  comments?: GitHubComment[];
  commentsCount: number;
  createdAt?: string;
}

const ALLOWED_ISSUE_LABELS = new Set([
  "bug",
  "enhancement",
  "question",
  "duplicate",
  "reproduced",
  "needs-info",
  "needs-review",
]);

export async function listOpenPRs(repo: string, limit = 50): Promise<GitHubPR[]> {
  const res = await runCommand(
    [
      "gh",
      "pr",
      "list",
      "--repo",
      repo,
      "--state",
      "open",
      "--limit",
      String(limit),
      "--json",
      "number,title,body,url,state,isDraft,author,headRefOid,headRefName,baseRefName,isCrossRepository,statusCheckRollup,mergeable,mergeStateStatus,reviewDecision,additions,deletions,changedFiles,comments,closingIssuesReferences,createdAt",
    ],
    { timeoutMs: 25000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr list failed: ${res.stderr.trim()}`);
  }
  const items = JSON.parse(res.stdout || "[]") as Array<Omit<GitHubPR, "commentsCount">>;
  return items.map((item) => ({
    ...item,
    commentsCount: Array.isArray(item.comments) ? item.comments.length : 0,
  }));
}

export interface OpenPRHead {
  number: number;
  isCrossRepository: boolean;
  author: string;
}

export async function listOpenPRsWithHead(repo: string, branch: string): Promise<OpenPRHead[]> {
  const res = await runCommand(
    [
      "gh",
      "pr",
      "list",
      "--repo",
      repo,
      "--head",
      branch,
      "--state",
      "open",
      "--limit",
      "100",
      "--json",
      "number,isCrossRepository,author",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr list --head ${branch} failed: ${res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`}`);
  }
  const items = JSON.parse(res.stdout || "[]") as Array<{
    number?: number;
    isCrossRepository?: boolean | null;
    author?: { login?: string } | null;
  }>;
  return items
    .filter((item) => typeof item.number === "number")
    .map((item) => ({
      number: item.number as number,
      isCrossRepository: Boolean(item.isCrossRepository),
      author: item.author?.login || "",
    }));
}

export async function listOpenIssues(repo: string, limit = 50): Promise<GitHubIssue[]> {
  const res = await runCommand(
    [
      "gh",
      "issue",
      "list",
      "--repo",
      repo,
      "--state",
      "open",
      "--limit",
      String(limit),
      "--json",
      "number,title,body,url,state,author,labels,comments,createdAt",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh issue list failed: ${res.stderr.trim()}`);
  }
  const items = JSON.parse(res.stdout || "[]") as Array<Omit<GitHubIssue, "commentsCount">>;
  return items.map((item) => ({
    ...item,
    commentsCount: Array.isArray(item.comments) ? item.comments.length : 0,
  }));
}

export async function getPR(repo: string, number: number): Promise<GitHubPR> {
  const res = await runCommand(
    [
      "gh",
      "pr",
      "view",
      String(number),
      "--repo",
      repo,
      "--json",
      "number,title,body,url,state,isDraft,author,headRefOid,headRefName,baseRefName,isCrossRepository,statusCheckRollup,mergeable,mergeStateStatus,reviewDecision,additions,deletions,changedFiles,comments,closingIssuesReferences",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr view #${number} failed: ${res.stderr.trim()}`);
  }
  const item = JSON.parse(res.stdout) as Omit<GitHubPR, "commentsCount">;
  return {
    ...item,
    commentsCount: Array.isArray(item.comments) ? item.comments.length : 0,
  };
}

export async function getPRMergeInfo(
  repo: string,
  number: number
): Promise<{ mergeable: MergeableStatus; mergeStateStatus: string | null }> {
  const res = await runCommand(
    ["gh", "pr", "view", String(number), "--repo", repo, "--json", "mergeable,mergeStateStatus"],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr view #${number} mergeable failed: ${res.stderr.trim()}`);
  }
  const parsed = JSON.parse(res.stdout) as { mergeable?: string; mergeStateStatus?: string };
  const rawMergeable = (parsed.mergeable || "UNKNOWN").toUpperCase();
  const mergeable: MergeableStatus =
    rawMergeable === "MERGEABLE" || rawMergeable === "CONFLICTING" ? rawMergeable : "UNKNOWN";
  return {
    mergeable,
    mergeStateStatus: parsed.mergeStateStatus ? parsed.mergeStateStatus.toUpperCase() : null,
  };
}

const CI_FAIL_STATES = new Set([
  "FAILURE",
  "ERROR",
  "TIMED_OUT",
  "STARTUP_FAILURE",
  "CANCELLED",
]);

const CI_ACTION_REQUIRED_STATES = new Set(["ACTION_REQUIRED"]);

const CI_PENDING_STATES = new Set([
  "QUEUED",
  "IN_PROGRESS",
  "WAITING",
  "PENDING",
  "REQUESTED",
  "EXPECTED",
  "STALE",
]);

const CI_PASS_STATES = new Set(["SUCCESS", "NEUTRAL", "SKIPPED"]);

function isStatusContextEntry(entry: GitHubStatusCheckEntry): boolean {
  return entry.__typename === "StatusContext" || (!entry.name && Boolean(entry.context));
}

function checkRecency(entry: GitHubStatusCheckEntry): number {
  const status = (entry.status || "").trim().toUpperCase();
  if (!isStatusContextEntry(entry) && status !== "COMPLETED") {
    return Number.MAX_SAFE_INTEGER;
  }
  const times = [entry.startedAt, entry.completedAt]
    .map((value) => Date.parse(value || ""))
    .filter((value) => Number.isFinite(value));
  return times.length > 0 ? Math.max(...times) : 0;
}

function isSkippedCheck(entry: GitHubStatusCheckEntry): boolean {
  return !isStatusContextEntry(entry) && (entry.conclusion || "").trim().toUpperCase() === "SKIPPED";
}

function latestCheckEntries(rollup: GitHubStatusCheckEntry[]): GitHubStatusCheckEntry[] {
  const latest = new Map<string, GitHubStatusCheckEntry>();
  for (const entry of rollup) {
    const key = isStatusContextEntry(entry)
      ? `status:${(entry.context || "").trim()}`
      : `check:${(entry.workflowName || "").trim()}:${(entry.name || "").trim()}`;
    const current = latest.get(key);
    const skipped = isSkippedCheck(entry);
    const currentSkipped = current ? isSkippedCheck(current) : false;
    if (
      !current ||
      (currentSkipped && !skipped) ||
      (skipped === currentSkipped && checkRecency(entry) >= checkRecency(current))
    ) {
      latest.set(key, entry);
    }
  }
  return [...latest.values()];
}

function checkItemState(item: CICheckItem): "failing" | "action_required" | "pending" | "passing" {
  const status = (item.status || "").trim().toUpperCase();
  const conclusion = (item.conclusion || "").trim().toUpperCase();
  if (conclusion && CI_FAIL_STATES.has(conclusion)) {
    return "failing";
  }
  if (CI_ACTION_REQUIRED_STATES.has(status) || CI_ACTION_REQUIRED_STATES.has(conclusion)) {
    return "action_required";
  }
  if (CI_PENDING_STATES.has(status) || !conclusion || CI_PENDING_STATES.has(conclusion)) {
    return "pending";
  }
  return CI_PASS_STATES.has(conclusion) ? "passing" : "failing";
}

export function hasRunningCheck(checks: CICheckItem[]): boolean {
  return checks.some((item) => checkItemState(item) === "pending");
}

export function summarizePRChecks(
  rollup?: GitHubStatusCheckEntry[] | null
): { ciStatus: CIStatus; checks: CICheckItem[] } {
  if (!Array.isArray(rollup) || rollup.length === 0) {
    return { ciStatus: "none", checks: [] };
  }

  const checks: CICheckItem[] = [];
  let hasFailing = false;
  let hasActionRequired = false;
  let hasPending = false;

  for (const entry of latestCheckEntries(rollup)) {
    const isStatusContext = isStatusContextEntry(entry);
    let item: CICheckItem;

    if (isStatusContext) {
      const rawState = (entry.state || "").trim().toUpperCase();
      const pendingState = CI_PENDING_STATES.has(rawState) || !rawState;
      item = {
        name: (entry.context || "Status check").trim(),
        status: pendingState ? "IN_PROGRESS" : "COMPLETED",
        conclusion: pendingState ? null : rawState,
        url: entry.targetUrl || null,
        workflow: null,
      };
    } else {
      const rawStatus = (entry.status || "").trim().toUpperCase();
      const rawConclusion = (entry.conclusion || "").trim().toUpperCase();
      item = {
        name: (entry.name || "Check").trim(),
        status: rawStatus || (rawConclusion ? "COMPLETED" : "IN_PROGRESS"),
        conclusion: rawConclusion || null,
        url: entry.detailsUrl || null,
        workflow: entry.workflowName || null,
      };
    }

    checks.push(item);

    const state = checkItemState(item);
    if (state === "failing") {
      hasFailing = true;
    } else if (state === "action_required") {
      hasActionRequired = true;
    } else if (state === "pending") {
      hasPending = true;
    }
  }

  const ciStatus: CIStatus = hasFailing
    ? "failing"
    : hasActionRequired
      ? "action_required"
      : hasPending
        ? "pending"
        : "passing";
  return { ciStatus, checks };
}

export interface AwaitingApprovalWorkflowRun {
  id: number;
  name: string;
  status: string;
  conclusion: string | null;
  htmlUrl: string | null;
}

export async function getAwaitingApprovalWorkflowRuns(
  repo: string,
  headSha: string
): Promise<AwaitingApprovalWorkflowRun[]> {
  const trimmedSha = (headSha || "").trim();
  if (!trimmedSha) {
    return [];
  }
  try {
    const res = await runCommand(
      ["gh", "api", `repos/${repo}/actions/runs?head_sha=${encodeURIComponent(trimmedSha)}&per_page=100`],
      { timeoutMs: 20000 }
    );
    if (res.exitCode !== 0 || !res.stdout.trim()) {
      return [];
    }
    const parsed = JSON.parse(res.stdout) as {
      workflow_runs?: Array<{
        id?: number;
        name?: string | null;
        status?: string | null;
        conclusion?: string | null;
        html_url?: string | null;
      }>;
    };
    const runs = Array.isArray(parsed.workflow_runs) ? parsed.workflow_runs : [];
    const awaiting: AwaitingApprovalWorkflowRun[] = [];
    for (const run of runs) {
      if (typeof run.id !== "number") {
        continue;
      }
      const status = (run.status || "").trim().toLowerCase();
      const conclusion = (run.conclusion || "").trim().toLowerCase();
      if (conclusion === "action_required" || status === "action_required") {
        awaiting.push({
          id: run.id,
          name: (run.name || "").trim() || "GitHub Actions",
          status: status || "completed",
          conclusion: conclusion || null,
          htmlUrl: run.html_url || null,
        });
      }
    }
    return awaiting;
  } catch {
    return [];
  }
}

export async function approveWorkflowRun(repo: string, runId: number): Promise<void> {
  const res = await runCommand(
    ["gh", "api", "--method", "POST", `repos/${repo}/actions/runs/${runId}/approve`],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh api approve workflow run ${runId} failed: ${detail}`);
  }
}

export const MAX_RUNNERLESS_RUN_ATTEMPTS = 3;

export interface RunnerlessRetryEvent {
  kind: "rerun" | "exhausted" | "failed";
  runId: number;
  attempt: number;
  checks: string[];
  error: string | null;
}

interface CheckRunAnnotation {
  annotation_level?: string | null;
  title?: string | null;
  message?: string | null;
  path?: string | null;
  start_line?: number | null;
}

type InfraFailureClassification =
  | { kind: "infra"; retriable: boolean; messages: string[] }
  | { kind: "not_infra"; retriable: false; messages: string[] }
  | { kind: "unknown"; retriable: false; messages: string[] };

interface CachedValue<T> {
  value: T;
  expiresAt: number;
}

interface RerunRequestRecord {
  at: number;
  ok: boolean;
}

const RETRIABLE_INFRA_ANNOTATION_PATTERNS = [
  /was not acquired by runner/i,
  /received a shutdown signal/i,
  /lost communication with the server/i,
  /exceeded the maximum execution time/i,
];

const NON_RETRIABLE_INFRA_ANNOTATION_PATTERNS = [
  /canceling since a higher priority/i,
  /account payments have failed/i,
];

const RUNNERLESS_RERUN_RETRY_MS = 5 * 60_000;
const CHECK_RUN_CACHE_MAX_ENTRIES = 1000;
const CHECK_RUN_CACHE_TTL_MS = 60 * 60_000;
const CHECK_RUN_EMPTY_CACHE_TTL_MS = 60_000;
const REPORTED_EVENT_CACHE_TTL_MS = 24 * 60 * 60_000;

const REQUIRED_CHECKS_CACHE_TTL_MS = 10 * 60_000;
const REQUIRED_CHECKS_RETRY_MS = 60_000;

const checkRunAnnotationsCache = new Map<string, CachedValue<CheckRunAnnotation[]>>();
const runnerlessRerunRequests = new Map<string, CachedValue<RerunRequestRecord>>();
const reportedRunnerlessEvents = new Map<string, CachedValue<true>>();
const requiredCheckNamesCache = new Map<string, CachedValue<string[] | null>>();

function readCachedValue<T>(cache: Map<string, CachedValue<T>>, key: string, now = Date.now()): T | undefined {
  const entry = cache.get(key);
  if (!entry) {
    return undefined;
  }
  if (entry.expiresAt <= now) {
    cache.delete(key);
    return undefined;
  }
  return entry.value;
}

function writeCachedValue<T>(
  cache: Map<string, CachedValue<T>>,
  key: string,
  value: T,
  ttlMs: number,
  maxEntries = CHECK_RUN_CACHE_MAX_ENTRIES,
  now = Date.now()
): void {
  if (cache.has(key)) {
    cache.delete(key);
  }
  if (cache.size >= maxEntries) {
    for (const [existingKey, existing] of cache) {
      if (existing.expiresAt <= now) {
        cache.delete(existingKey);
      }
    }
    while (cache.size >= maxEntries) {
      const oldestKey = cache.keys().next().value;
      if (oldestKey === undefined) {
        break;
      }
      cache.delete(oldestKey);
    }
  }
  cache.set(key, { value, expiresAt: now + ttlMs });
}

function parseActionsJobUrl(url: string | null | undefined): { runId: number; jobId: number } | null {
  const match = /\/actions\/runs\/(\d+)\/job\/(\d+)/.exec(url || "");
  return match ? { runId: Number(match[1]), jobId: Number(match[2]) } : null;
}

function flattenCheckRunAnnotations(parsed: unknown): CheckRunAnnotation[] | null {
  if (!Array.isArray(parsed)) {
    return null;
  }
  const items: CheckRunAnnotation[] = [];
  for (const entry of parsed) {
    if (Array.isArray(entry)) {
      for (const nested of entry) {
        if (nested && typeof nested === "object") {
          items.push(nested as CheckRunAnnotation);
        }
      }
    } else if (entry && typeof entry === "object") {
      items.push(entry as CheckRunAnnotation);
    }
  }
  return items;
}

async function fetchCheckRunAnnotations(repo: string, jobId: number): Promise<CheckRunAnnotation[] | null> {
  const key = `${repo}#${jobId}`;
  const cached = readCachedValue(checkRunAnnotationsCache, key);
  if (cached !== undefined) {
    return cached;
  }
  const res = await runCommand(
    ["gh", "api", "--paginate", "--slurp", `repos/${repo}/check-runs/${jobId}/annotations?per_page=100`],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    return null;
  }
  let annotations: CheckRunAnnotation[] | null;
  try {
    const parsed: unknown = JSON.parse(res.stdout.trim() || "[]");
    annotations = flattenCheckRunAnnotations(parsed);
  } catch {
    return null;
  }
  if (annotations === null) {
    return null;
  }
  const ttlMs = annotations.length === 0 ? CHECK_RUN_EMPTY_CACHE_TTL_MS : CHECK_RUN_CACHE_TTL_MS;
  writeCachedValue(checkRunAnnotationsCache, key, annotations, ttlMs);
  return annotations;
}

function classifyInfraAnnotations(
  annotations: CheckRunAnnotation[]
): Exclude<InfraFailureClassification, { kind: "unknown" }> {
  let matchedRetriable = false;
  let matchedNonRetriable = false;
  const messages: string[] = [];
  for (const annotation of annotations) {
    const text = [annotation.title, annotation.message]
      .map((part) => (part || "").trim())
      .filter(Boolean)
      .join(": ");
    if (!text) {
      continue;
    }
    const isNonRetriable = NON_RETRIABLE_INFRA_ANNOTATION_PATTERNS.some((pattern) => pattern.test(text));
    const isRetriable = RETRIABLE_INFRA_ANNOTATION_PATTERNS.some((pattern) => pattern.test(text));
    if (isNonRetriable || isRetriable) {
      if (isNonRetriable) {
        matchedNonRetriable = true;
      }
      if (isRetriable) {
        matchedRetriable = true;
      }
      messages.push(text);
    }
  }
  if (matchedNonRetriable) {
    return { kind: "infra", retriable: false, messages };
  }
  if (matchedRetriable) {
    return { kind: "infra", retriable: true, messages };
  }
  return { kind: "not_infra", retriable: false, messages: [] };
}

async function classifyJobInfraFailure(repo: string, jobId: number): Promise<InfraFailureClassification> {
  const annotations = await fetchCheckRunAnnotations(repo, jobId);
  if (annotations === null) {
    return { kind: "unknown", retriable: false, messages: [] };
  }
  return classifyInfraAnnotations(annotations);
}

function formatCheckRunAnnotations(annotations: CheckRunAnnotation[], maxChars: number): string {
  if (maxChars <= 0 || annotations.length === 0) {
    return "";
  }
  const lines: string[] = [];
  const seen = new Set<string>();
  for (const annotation of annotations) {
    const title = (annotation.title || "").trim();
    const message = (annotation.message || "").trim();
    if (!title && !message) {
      continue;
    }
    const level = (annotation.annotation_level || "notice").trim().toLowerCase();
    const path = (annotation.path || "").trim();
    const location =
      path && path !== ".github"
        ? annotation.start_line && annotation.start_line > 0
          ? `${path}:${annotation.start_line}: `
          : `${path}: `
        : "";
    const body = title && message && !message.includes(title) ? `${title}: ${message}` : message || title;
    const line = `- [${level}] ${location}${body}`;
    if (seen.has(line)) {
      continue;
    }
    seen.add(line);
    lines.push(line);
  }
  if (lines.length === 0) {
    return "";
  }
  const joined = lines.join("\n");
  if (joined.length <= maxChars) {
    return joined;
  }
  const suffix = "\n...[truncated annotations]...";
  if (maxChars <= suffix.length) {
    return joined.slice(0, maxChars);
  }
  return `${joined.slice(0, maxChars - suffix.length)}${suffix}`;
}

async function readWorkflowRunAttempt(
  repo: string,
  runId: number
): Promise<{ completed: boolean; attempt: number } | null> {
  const res = await runCommand(["gh", "api", `repos/${repo}/actions/runs/${runId}`], { timeoutMs: 20000 });
  if (res.exitCode !== 0) {
    return null;
  }
  try {
    const parsed = JSON.parse(res.stdout) as { status?: string | null; run_attempt?: number | null };
    return {
      completed: (parsed.status || "").trim().toLowerCase() === "completed",
      attempt: Number(parsed.run_attempt) || 1,
    };
  } catch {
    return null;
  }
}

async function rerunFailedWorkflowJobs(
  repo: string,
  runId: number,
  jobIds?: Array<number | string>
): Promise<string | null> {
  const res = await runCommand(
    ["gh", "api", "--method", "POST", `repos/${repo}/actions/runs/${runId}/rerun-failed-jobs`],
    { timeoutMs: 20000 }
  );
  if (res.exitCode === 0) {
    return null;
  }
  const primaryError = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
  const uniqueJobIds = [...new Set((jobIds || []).map((id) => String(id).trim()).filter(Boolean))];
  if (uniqueJobIds.length === 0) {
    return primaryError;
  }
  let succeeded = false;
  const fallbackErrors: string[] = [];
  for (const jobId of uniqueJobIds) {
    const jobRes = await runCommand(
      ["gh", "api", "--method", "POST", `repos/${repo}/actions/jobs/${jobId}/rerun`],
      { timeoutMs: 20000 }
    );
    if (jobRes.exitCode === 0) {
      succeeded = true;
    } else {
      const detail = jobRes.stderr.trim() || jobRes.stdout.trim() || `exit ${jobRes.exitCode}`;
      fallbackErrors.push(`job ${jobId}: ${detail}`);
    }
  }
  if (succeeded) {
    return null;
  }
  return `${primaryError}; job rerun fallback failed (${fallbackErrors.join("; ")})`;
}

function pushRunnerlessEventOnce(events: RunnerlessRetryEvent[], repo: string, event: RunnerlessRetryEvent): void {
  const key = `${repo}#${event.runId}:${event.attempt}:${event.kind}:${event.error || ""}`;
  if (!readCachedValue(reportedRunnerlessEvents, key)) {
    writeCachedValue(reportedRunnerlessEvents, key, true, REPORTED_EVENT_CACHE_TTL_MS);
    events.push(event);
  }
}

async function retryRunnerlessChecks(
  repo: string,
  rollup: GitHubStatusCheckEntry[] | null | undefined
): Promise<{ rollup: GitHubStatusCheckEntry[] | null | undefined; events: RunnerlessRetryEvent[] }> {
  const events: RunnerlessRetryEvent[] = [];
  if (!Array.isArray(rollup) || rollup.length === 0) {
    return { rollup, events };
  }
  const retriableInfraByRun = new Map<number, Array<{ entry: GitHubStatusCheckEntry; jobId: number }>>();
  const cancelledNotInfraByRun = new Map<number, GitHubStatusCheckEntry[]>();
  const runsWithOtherFailures = new Set<number>();
  const runsWithNonRetriableInfra = new Set<number>();
  const waitingRuns = new Set<number>();
  const unknownRuns = new Set<number>();
  const waiting = new Set<GitHubStatusCheckEntry>();
  const actionRequired = new Set<GitHubStatusCheckEntry>();

  for (const entry of latestCheckEntries(rollup)) {
    if (isStatusContextEntry(entry)) {
      continue;
    }
    const conclusion = (entry.conclusion || "").trim().toUpperCase();
    const ids = CI_FAIL_STATES.has(conclusion) ? parseActionsJobUrl(entry.detailsUrl) : null;
    if (!ids) {
      continue;
    }
    const classification = await classifyJobInfraFailure(repo, ids.jobId);
    if (classification.kind === "unknown") {
      waiting.add(entry);
      unknownRuns.add(ids.runId);
      continue;
    }
    if (classification.kind === "infra") {
      if (classification.retriable) {
        const list = retriableInfraByRun.get(ids.runId) || [];
        list.push({ entry, jobId: ids.jobId });
        retriableInfraByRun.set(ids.runId, list);
      } else {
        runsWithNonRetriableInfra.add(ids.runId);
        actionRequired.add(entry);
      }
      continue;
    }
    if (conclusion === "CANCELLED") {
      const list = cancelledNotInfraByRun.get(ids.runId) || [];
      list.push(entry);
      cancelledNotInfraByRun.set(ids.runId, list);
    } else {
      runsWithOtherFailures.add(ids.runId);
    }
  }

  for (const [runId, items] of retriableInfraByRun) {
    if (runsWithOtherFailures.has(runId)) {
      continue;
    }
    const entries = items.map((item) => item.entry);
    if (runsWithNonRetriableInfra.has(runId)) {
      for (const entry of entries) {
        actionRequired.add(entry);
      }
      continue;
    }
    if (unknownRuns.has(runId)) {
      waitingRuns.add(runId);
      for (const entry of entries) {
        waiting.add(entry);
      }
      continue;
    }
    const run = await readWorkflowRunAttempt(repo, runId);
    if (!run || !run.completed) {
      waitingRuns.add(runId);
      for (const entry of entries) {
        waiting.add(entry);
      }
      continue;
    }
    const checks = entries.map((entry) => (entry.name || "Check").trim());
    if (run.attempt >= MAX_RUNNERLESS_RUN_ATTEMPTS) {
      pushRunnerlessEventOnce(events, repo, { kind: "exhausted", runId, attempt: run.attempt, checks, error: null });
      for (const entry of entries) {
        actionRequired.add(entry);
      }
      continue;
    }
    const requestKey = `${repo}#${runId}:${run.attempt}`;
    const now = Date.now();
    const lastRequest = readCachedValue(runnerlessRerunRequests, requestKey, now);
    if (lastRequest !== undefined && now - lastRequest.at < RUNNERLESS_RERUN_RETRY_MS) {
      if (lastRequest.ok) {
        waitingRuns.add(runId);
        for (const entry of entries) {
          waiting.add(entry);
        }
      } else {
        for (const entry of entries) {
          actionRequired.add(entry);
        }
      }
      continue;
    }
    const jobIds = items.map((item) => item.jobId);
    const error = await rerunFailedWorkflowJobs(repo, runId, jobIds);
    const recordedAt = Date.now();
    if (error) {
      writeCachedValue(runnerlessRerunRequests, requestKey, { at: recordedAt, ok: false }, RUNNERLESS_RERUN_RETRY_MS);
      pushRunnerlessEventOnce(events, repo, { kind: "failed", runId, attempt: run.attempt, checks, error });
      for (const entry of entries) {
        actionRequired.add(entry);
      }
      continue;
    }
    writeCachedValue(runnerlessRerunRequests, requestKey, { at: recordedAt, ok: true }, RUNNERLESS_RERUN_RETRY_MS);
    pushRunnerlessEventOnce(events, repo, { kind: "rerun", runId, attempt: run.attempt, checks, error: null });
    waitingRuns.add(runId);
    for (const entry of entries) {
      waiting.add(entry);
    }
  }

  for (const [runId, entries] of cancelledNotInfraByRun) {
    if (runsWithOtherFailures.has(runId)) {
      continue;
    }
    const target = waitingRuns.has(runId) || unknownRuns.has(runId) ? waiting : actionRequired;
    for (const entry of entries) {
      target.add(entry);
    }
  }

  if (waiting.size === 0 && actionRequired.size === 0) {
    return { rollup, events };
  }
  return {
    rollup: rollup.map((entry) => {
      if (waiting.has(entry)) {
        return { ...entry, status: "QUEUED", conclusion: null };
      }
      if (actionRequired.has(entry)) {
        return { ...entry, status: "COMPLETED", conclusion: "ACTION_REQUIRED" };
      }
      return entry;
    }),
    events,
  };
}

async function readRequiredCheckNames(repo: string, branch: string): Promise<string[] | null> {
  const ref = encodeURIComponent(branch);
  const [rulesRes, branchRes] = await Promise.all([
    runCommand(["gh", "api", `repos/${repo}/rules/branches/${ref}?per_page=100`], { timeoutMs: 20000 }),
    runCommand(["gh", "api", `repos/${repo}/branches/${ref}`], { timeoutMs: 20000 }),
  ]);
  if (rulesRes.exitCode !== 0 || branchRes.exitCode !== 0) {
    return null;
  }
  try {
    const rules = JSON.parse(rulesRes.stdout) as Array<{
      type?: string;
      parameters?: { required_status_checks?: Array<{ context?: string }> };
    }>;
    const protection = (
      JSON.parse(branchRes.stdout) as {
        protection?: { required_status_checks?: { enforcement_level?: string; contexts?: string[] } };
      }
    ).protection?.required_status_checks;
    const names = [
      ...rules
        .filter((rule) => rule.type === "required_status_checks")
        .flatMap((rule) => rule.parameters?.required_status_checks ?? [])
        .map((check) => check.context ?? ""),
      ...(protection?.enforcement_level !== "off" ? (protection?.contexts ?? []) : []),
    ];
    return [...new Set(names.map((name) => name.trim()).filter(Boolean))];
  } catch {
    return null;
  }
}

async function getRequiredCheckNames(repo: string, branch: string): Promise<string[] | null> {
  const key = `${repo}#${branch}`;
  const cached = readCachedValue(requiredCheckNamesCache, key);
  if (cached !== undefined) {
    return cached;
  }
  const names = await readRequiredCheckNames(repo, branch);
  writeCachedValue(
    requiredCheckNamesCache,
    key,
    names,
    names ? REQUIRED_CHECKS_CACHE_TTL_MS : REQUIRED_CHECKS_RETRY_MS
  );
  return names;
}

function summarizeRequiredChecks(checks: CICheckItem[], requiredNames: string[]): CIStatus {
  const states = requiredNames.flatMap((name) => {
    const reported = checks.filter((check) => check.name === name);
    return reported.length > 0 ? reported.map(checkItemState) : ["pending" as const];
  });
  return (["failing", "action_required", "pending"] as const).find((state) => states.includes(state)) ?? "passing";
}

export interface ResolvedPRCIStatus {
  ciStatus: CIStatus;
  requiredCiStatus: CIStatus | null;
  checks: CICheckItem[];
  runnerEvents: RunnerlessRetryEvent[];
}

export async function resolvePRCIStatus(
  repo: string,
  pr: Pick<
    GitHubPR,
    "statusCheckRollup" | "headRefOid" | "isCrossRepository" | "mergeStateStatus" | "baseRefName"
  >,
  options: { retryRunnerless?: boolean } = {}
): Promise<ResolvedPRCIStatus> {
  const [ci, requiredNames] = await Promise.all([
    resolveAllChecks(repo, pr, options),
    getRequiredCheckNames(repo, pr.baseRefName),
  ]);
  if (!requiredNames || requiredNames.length === 0) {
    return { ...ci, requiredCiStatus: null };
  }
  return {
    ...ci,
    requiredCiStatus: summarizeRequiredChecks(ci.checks, requiredNames),
    checks: ci.checks.map((check) => ({ ...check, required: requiredNames.includes(check.name) })),
  };
}

async function resolveAllChecks(
  repo: string,
  pr: Pick<GitHubPR, "statusCheckRollup" | "headRefOid" | "isCrossRepository" | "mergeStateStatus">,
  options: { retryRunnerless?: boolean }
): Promise<Omit<ResolvedPRCIStatus, "requiredCiStatus">> {
  const retried = options.retryRunnerless
    ? await retryRunnerlessChecks(repo, pr.statusCheckRollup)
    : { rollup: pr.statusCheckRollup, events: [] };
  const summarized = { ...summarizePRChecks(retried.rollup), runnerEvents: retried.events };
  const mergeState = (pr.mergeStateStatus || "").trim().toUpperCase();
  const shouldCheckWorkflowApproval =
    Boolean(pr.headRefOid) &&
    ((summarized.ciStatus === "none" && (Boolean(pr.isCrossRepository) || mergeState === "BLOCKED")) ||
      (Boolean(pr.isCrossRepository) &&
        mergeState === "BLOCKED" &&
        summarized.ciStatus !== "failing" &&
        summarized.ciStatus !== "action_required"));

  if (!shouldCheckWorkflowApproval || !pr.headRefOid) {
    return summarized;
  }

  const awaitingRuns = await getAwaitingApprovalWorkflowRuns(repo, pr.headRefOid);
  if (awaitingRuns.length === 0) {
    return summarized;
  }

  const existingKeys = new Set(
    summarized.checks.map((c) => `${(c.conclusion || "").toUpperCase()}|${c.url || ""}|${c.name}`)
  );
  const syntheticChecks: CICheckItem[] = [];
  for (const run of awaitingRuns) {
    const item: CICheckItem = {
      name: run.name || "GitHub Actions",
      status: "COMPLETED",
      conclusion: "ACTION_REQUIRED",
      url: run.htmlUrl || null,
      workflow: run.name || null,
    };
    const key = `ACTION_REQUIRED|${item.url || ""}|${item.name}`;
    if (!existingKeys.has(key)) {
      existingKeys.add(key);
      syntheticChecks.push(item);
    }
  }

  return {
    ciStatus: "action_required",
    checks: [...summarized.checks, ...syntheticChecks],
    runnerEvents: retried.events,
  };
}

export async function getIssue(repo: string, number: number): Promise<GitHubIssue> {
  const res = await runCommand(
    [
      "gh",
      "issue",
      "view",
      String(number),
      "--repo",
      repo,
      "--json",
      "number,title,body,url,state,author,labels,comments",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh issue view #${number} failed: ${res.stderr.trim()}`);
  }
  const item = JSON.parse(res.stdout) as Omit<GitHubIssue, "commentsCount">;
  return {
    ...item,
    commentsCount: Array.isArray(item.comments) ? item.comments.length : 0,
  };
}

export async function getPRFiles(repo: string, number: number): Promise<string[]> {
  const res = await runCommand(
    ["gh", "pr", "view", String(number), "--repo", repo, "--json", "files", "--jq", ".files[].path"],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr files #${number} failed: ${res.stderr.trim()}`);
  }
  return res.stdout
    .split("\n")
    .map((s) => s.trim())
    .filter(Boolean);
}

export async function readIssueState(
  repo: string,
  number: number
): Promise<{ state: string; updatedAt: string | null }> {
  const res = await runCommand(
    ["gh", "issue", "view", String(number), "--repo", repo, "--json", "state,updatedAt"],
    { timeoutMs: 15000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh issue view #${number} state failed: ${res.stderr.trim()}`);
  }
  const parsed = JSON.parse(res.stdout) as { state?: string; updatedAt?: string | null };
  return { state: (parsed.state || "").toUpperCase(), updatedAt: parsed.updatedAt || null };
}

export async function getCanonicalRepoSlug(repo: string): Promise<string> {
  const res = await runCommand(
    ["gh", "repo", "view", repo, "--json", "nameWithOwner", "--jq", ".nameWithOwner"],
    { timeoutMs: 15000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh repo view ${repo} failed: ${res.stderr.trim()}`);
  }
  const slug = res.stdout.trim();
  if (!slug) {
    throw new Error(`gh repo view ${repo} returned no repository name`);
  }
  return slug;
}

export async function addIssueLabels(repo: string, number: number, labels: string[]): Promise<void> {
  const filtered = labels.filter((l) => ALLOWED_ISSUE_LABELS.has(l));
  if (filtered.length === 0) {
    return;
  }
  const args = ["gh", "issue", "edit", String(number), "--repo", repo];
  for (const label of filtered) {
    args.push("--add-label", label);
  }
  await runCommand(args, { timeoutMs: 15000 });
}

export async function postComment(repo: string, type: "pr" | "issue", number: number, body: string): Promise<string | null> {
  const res = await runCommand(
    ["gh", type, "comment", String(number), "--repo", repo, "--body", body],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh ${type} comment #${number} failed: ${res.stderr.trim()}`);
  }
  return res.stdout.match(/https:\/\/\S+/)?.[0] ?? null;
}

export async function closeItem(repo: string, type: "pr" | "issue", number: number, comment?: string): Promise<void> {
  const args = ["gh", type, "close", String(number), "--repo", repo];
  if (comment && comment.trim()) {
    args.push("--comment", comment.trim());
  }
  const res = await runCommand(args, { timeoutMs: 20000 });
  if (res.exitCode !== 0) {
    throw new Error(`gh ${type} close #${number} failed: ${res.stderr.trim()}`);
  }
}

export async function getPRPushTarget(repo: string, number: number): Promise<GitHubPRPushTarget> {
  const res = await runCommand(
    [
      "gh",
      "pr",
      "view",
      String(number),
      "--repo",
      repo,
      "--json",
      "number,state,baseRefName,headRefName,headRefOid,isCrossRepository,maintainerCanModify,headRepository,headRepositoryOwner",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr view #${number} failed: ${res.stderr.trim()}`);
  }
  return JSON.parse(res.stdout) as GitHubPRPushTarget;
}

export async function mergePR(
  repo: string,
  number: number,
  method: MergeMethod,
  headSha: string | null
): Promise<void> {
  const flag = method === "squash" ? "--squash" : method === "rebase" ? "--rebase" : "--merge";
  const res = await runCommand(
    [
      "gh",
      "pr",
      "merge",
      String(number),
      "--repo",
      repo,
      flag,
      ...(headSha ? ["--match-head-commit", headSha] : []),
    ],
    { timeoutMs: 45000 }
  );
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh pr merge #${number} failed: ${detail}`);
  }
}

export async function updatePRBranch(
  repo: string,
  prNumber: number,
  rebase = false
): Promise<void> {
  const args = ["gh", "pr", "update-branch", String(prNumber), "--repo", repo];
  if (rebase) {
    args.push("--rebase");
  }
  const res = await runCommand(args, { timeoutMs: 45000 });
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh pr update-branch #${prNumber} failed: ${detail}`);
  }
}

export function isMergeBlockedByPolicyError(err: unknown): boolean {
  const message = err instanceof Error ? err.message : String(err ?? "");
  return /base branch policy prohibits the merge|required status checks? .*(expected|in progress|pending|not been (?:reported|run))/i.test(
    message
  );
}

export function isBranchBehindError(err: unknown): boolean {
  const message = err instanceof Error ? err.message : String(err ?? "");
  return /head branch is not up to date with the base branch|not up to date with the base branch|must be up to date before merging|branch is out[- ]of[- ]date|expected head branch to be up to date/i.test(
    message
  );
}

export async function createPullRequest(
  repo: string,
  input: {
    head: string;
    base: string;
    title: string;
    body: string;
    draft?: boolean;
  }
): Promise<{ number: number; url: string }> {
  if (!input.base) {
    throw new Error("createPullRequest requires a base branch");
  }
  const args = [
    "gh",
    "pr",
    "create",
    "--repo",
    repo,
    "--base",
    input.base,
    "--head",
    input.head,
    "--title",
    input.title,
    "--body",
    input.body,
  ];
  if (input.draft) {
    args.push("--draft");
  }
  const res = await runCommand(args, { timeoutMs: 30000 });
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh pr create failed: ${detail}`);
  }
  const output = `${res.stdout}\n${res.stderr}`.trim();
  const urlMatch = output.match(/https:\/\/github\.com\/[^\s]+\/pull\/(\d+)/);
  if (!urlMatch || !urlMatch[1]) {
    throw new Error(`gh pr create succeeded but could not parse PR URL from output: ${output}`);
  }
  return {
    number: Number(urlMatch[1]),
    url: urlMatch[0],
  };
}

export interface FailedCILogEntry {
  name: string;
  workflow: string | null;
  conclusion: string | null;
  url: string | null;
  logExcerpt: string;
}

function stripActionsLogPrefix(line: string): string {
  const tabParts = line.split("\t");
  const payload = tabParts.length >= 3 ? tabParts.slice(2).join("\t") : line;
  return payload.replace(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z\s+/, "");
}

function extractRelevantFailureLog(rawLog: string, maxChars: number): string {
  const lines = rawLog.replace(/\r/g, "").split("\n").map(stripActionsLogPrefix);

  let cutoff = lines.length;
  for (let i = lines.length - 1; i >= 0; i--) {
    if (lines[i].includes("##[error]") || lines[i].includes("Process completed with exit code")) {
      cutoff = Math.min(lines.length, i + 4);
      break;
    }
  }
  const activeLines = lines.slice(0, cutoff);

  const errorPattern =
    /(##\[error\]|✘ |recorded an issue|Expectation failed|Test Case .+ failed|BUILD FAILED|\*\* TEST FAILED \*\*|xcodebuild: error|fatal error:|Fatal error|Assertion failed|error:|Process completed with exit code|Traceback \(most recent call last\)|AssertionError|FAIL\b)/;

  const hitIndices: number[] = [];
  for (let i = 0; i < activeLines.length; i++) {
    const line = activeLines[i];
    if (line.startsWith("◇ Test ") || line.startsWith("✔ Test ")) {
      continue;
    }
    if (errorPattern.test(line)) {
      hitIndices.push(i);
    }
  }

  const sections: string[] = [];
  if (hitIndices.length > 0) {
    const picked = new Set<number>();
    const recentHits = hitIndices.slice(-40);
    for (const idx of recentHits) {
      const start = Math.max(0, idx - 2);
      const end = Math.min(activeLines.length - 1, idx + 2);
      for (let j = start; j <= end; j++) {
        picked.add(j);
      }
    }
    const sorted = Array.from(picked).sort((a, b) => a - b);
    const out: string[] = [];
    let prev = -2;
    for (const idx of sorted) {
      if (prev >= 0 && idx > prev + 1) {
        out.push("...");
      }
      out.push(activeLines[idx]);
      prev = idx;
    }
    sections.push(out.join("\n"));
  }

  const tailLines = activeLines.slice(-45).join("\n");
  if (sections.length === 0) {
    sections.push(tailLines);
  } else {
    const combined = `${sections.join("\n")}\n\n--- Tail before failure ---\n${tailLines}`;
    if (combined.length <= maxChars) {
      return combined.trim();
    }
    const errorBlock = sections.join("\n");
    if (errorBlock.length <= maxChars) {
      return errorBlock.trim();
    }
    return `...[truncated earlier error lines]...\n${errorBlock.slice(-maxChars)}`.trim();
  }

  const joined = sections.join("\n").trim();
  if (joined.length > maxChars) {
    return `...[truncated earlier log lines]...\n${joined.slice(-maxChars)}`;
  }
  return joined;
}

export async function fetchFailedCILogs(
  repo: string,
  checks: CICheckItem[],
  maxPerJobChars = 5500
): Promise<FailedCILogEntry[]> {
  const failing = checks
    .filter((c) => {
      const conclusion = (c.conclusion || "").trim().toUpperCase();
      if (!conclusion || CI_ACTION_REQUIRED_STATES.has(conclusion)) {
        return false;
      }
      return (
        CI_FAIL_STATES.has(conclusion) ||
        (!CI_PASS_STATES.has(conclusion) && !CI_PENDING_STATES.has(conclusion))
      );
    })
    .sort((a, b) => {
      const aCancelled = (a.conclusion || "").trim().toUpperCase() === "CANCELLED" ? 1 : 0;
      const bCancelled = (b.conclusion || "").trim().toUpperCase() === "CANCELLED" ? 1 : 0;
      return aCancelled - bCancelled;
    });

  const results: FailedCILogEntry[] = [];
  for (const check of failing.slice(0, 4)) {
    const conclusion = (check.conclusion || "").trim().toUpperCase();
    let rawLog = "";
    let annotations: CheckRunAnnotation[] | null = null;
    let infra: Exclude<InfraFailureClassification, { kind: "unknown" }> | null = null;
    const ids = parseActionsJobUrl(check.url);
    if (ids) {
      annotations = await fetchCheckRunAnnotations(repo, ids.jobId);
      if (annotations) {
        infra = classifyInfraAnnotations(annotations);
      }
      const skipLogDownload = conclusion === "CANCELLED" && infra?.kind === "infra";
      if (!skipLogDownload) {
        const runId = String(ids.runId);
        const jobId = String(ids.jobId);
        const runView = await runCommand(
          ["gh", "run", "view", runId, "--repo", repo, "--job", jobId, "--log-failed"],
          { timeoutMs: 25000 }
        );
        if (runView.exitCode === 0 && runView.stdout.trim()) {
          rawLog = runView.stdout.trim();
        } else {
          const apiLog = await runCommand(
            ["gh", "api", `repos/${repo}/actions/jobs/${jobId}/logs`],
            { timeoutMs: 25000 }
          );
          if (apiLog.exitCode === 0 && apiLog.stdout.trim()) {
            rawLog = apiLog.stdout.trim();
          }
        }
      }
    }

    const banner =
      infra?.kind === "infra"
        ? conclusion === "CANCELLED"
          ? "[Infra-cancelled job: GitHub check-run annotations indicate a runner/platform or cancellation failure, not a code failure.]"
          : "[Infrastructure/platform failure: GitHub check-run annotations indicate a runner/platform failure, likely not a code failure.]"
        : "";
    const annotationBudget = rawLog ? Math.min(1800, Math.floor(maxPerJobChars * 0.4)) : maxPerJobChars;
    const formattedAnnotations = annotations ? formatCheckRunAnnotations(annotations, annotationBudget) : "";
    const annotationBlock = formattedAnnotations ? `Check-run annotations:\n${formattedAnnotations}` : "";
    const overhead = (banner ? banner.length + 2 : 0) + (annotationBlock ? annotationBlock.length + 2 : 0);
    const logBudget = Math.max(200, maxPerJobChars - overhead);
    const excerpt = rawLog ? extractRelevantFailureLog(rawLog, logBudget) : "";
    const parts = [banner, annotationBlock, excerpt].filter(Boolean);

    results.push({
      name: check.name,
      workflow: check.workflow || null,
      conclusion: check.conclusion || null,
      url: check.url || null,
      logExcerpt:
        parts.length > 0
          ? parts.join("\n\n")
          : "(Could not download Actions log automatically; inspect the job URL or reproduce locally.)",
    });
  }

  return results;
}

function splitRepoOwnerName(repo: string): { owner: string; name: string } {
  const parts = repo.split("/");
  if (parts.length !== 2 || !parts[0] || !parts[1]) {
    throw new Error(`Invalid repository format: ${repo}`);
  }
  return { owner: parts[0], name: parts[1] };
}

async function runGhApiWithJsonInput(
  endpoint: string,
  payload: Record<string, unknown>,
  extraArgs: string[] = [],
  timeoutMs = 25000,
  allowPartialData = false
): Promise<string> {
  const tempPath = join(
    tmpdir(),
    `k9-gh-input-${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}.json`
  );
  writeFileSync(tempPath, JSON.stringify(payload), "utf8");
  try {
    const res = await runCommand(["gh", "api", endpoint, ...extraArgs, "--input", tempPath], {
      timeoutMs,
    });
    const hasPartialData = allowPartialData && res.stdout.trimStart().startsWith('{"data":{');
    if (res.exitCode !== 0 && !hasPartialData) {
      const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
      throw new Error(`gh api ${endpoint} failed: ${detail}`);
    }
    return res.stdout;
  } finally {
    try {
      unlinkSync(tempPath);
    } catch {}
  }
}

function detectBotIdentity(login: string, typename?: string | null): { isBot: boolean; isBugbot: boolean } {
  const lower = login.toLowerCase();
  const isBugbot =
    lower.includes("bugbot") ||
    lower.includes("cursor") ||
    lower.includes("coderabbit") ||
    lower.includes("copilot") ||
    lower.includes("greptile") ||
    lower.includes("sourcery");
  const isBot =
    isBugbot ||
    typename === "Bot" ||
    lower.endsWith("[bot]") ||
    lower.endsWith("-bot") ||
    lower === "github-actions";
  return { isBot, isBugbot };
}

type ActivityAuthor = { __typename?: string; login?: string } | null;

type ActivityCommentNode = {
  id?: string;
  body?: string;
  createdAt?: string;
  url?: string;
  isMinimized?: boolean;
  viewerDidAuthor?: boolean;
  author?: ActivityAuthor;
} | null;

type ActivityReviewNode = {
  id?: string;
  body?: string;
  state?: string;
  submittedAt?: string | null;
  createdAt?: string;
  url?: string;
  isMinimized?: boolean;
  viewerDidAuthor?: boolean;
  author?: ActivityAuthor;
  comments?: {
    nodes?: Array<{
      id?: string;
      body?: string;
      path?: string;
      url?: string;
      createdAt?: string;
      isMinimized?: boolean;
    } | null>;
  };
} | null;

function laterTime(a: string | null | undefined, b: string | null | undefined): string {
  const left = Date.parse(a || "");
  const right = Date.parse(b || "");
  if (!Number.isFinite(left)) {
    return b || a || "";
  }
  if (!Number.isFinite(right)) {
    return a || "";
  }
  return right > left ? b || "" : a || "";
}

export async function fetchItemActivity(
  repo: string,
  number: number
): Promise<{ updatedAt: string | null; items: GitHubActivityItem[] }> {
  const { owner, name } = splitRepoOwnerName(repo);
  const query = `
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        issueOrPullRequest(number: $number) {
          ... on Issue {
            updatedAt
            comments(last: 100) {
              nodes { ...ActivityComment }
            }
          }
          ... on PullRequest {
            updatedAt
            comments(last: 100) {
              nodes { ...ActivityComment }
            }
            reviews(last: 100, states: [APPROVED, CHANGES_REQUESTED, COMMENTED]) {
              nodes {
                id
                body
                state
                submittedAt
                createdAt
                url
                isMinimized
                viewerDidAuthor
                author {
                  __typename
                  login
                }
                comments(first: 100) {
                  nodes {
                    id
                    body
                    path
                    url
                    createdAt
                    isMinimized
                  }
                }
              }
            }
          }
        }
      }
    }
    fragment ActivityComment on IssueComment {
      id
      body
      createdAt
      url
      isMinimized
      viewerDidAuthor
      author {
        __typename
        login
      }
    }
  `;
  const stdout = await runGhApiWithJsonInput("graphql", { query, variables: { owner, name, number } }, [], 25000);
  const parsed = JSON.parse(stdout) as {
    data?: {
      repository?: {
        issueOrPullRequest?: {
          updatedAt?: string;
          comments?: { nodes?: ActivityCommentNode[] };
          reviews?: { nodes?: ActivityReviewNode[] };
        } | null;
      };
    };
  };
  const item = parsed.data?.repository?.issueOrPullRequest;
  if (!item || !Array.isArray(item.comments?.nodes)) {
    throw new Error(`No comments returned for #${number} in ${repo}`);
  }
  const items: GitHubActivityItem[] = [];
  for (const node of item.comments?.nodes || []) {
    if (!node?.id) {
      continue;
    }
    const login = node.author?.login || "ghost";
    items.push({
      id: node.id,
      kind: "comment",
      author: login,
      isBot: detectBotIdentity(login, node.author?.__typename).isBot,
      viewerDidAuthor: Boolean(node.viewerDidAuthor),
      isMinimized: Boolean(node.isMinimized),
      body: node.body || "",
      createdAt: node.createdAt || "",
      url: node.url || null,
      state: null,
      path: null,
    });
  }
  for (const review of item.reviews?.nodes || []) {
    if (!review?.id) {
      continue;
    }
    const login = review.author?.login || "ghost";
    const isBot = detectBotIdentity(login, review.author?.__typename).isBot;
    const submittedAt = review.submittedAt || review.createdAt || "";
    const state =
      review.state === "APPROVED" || review.state === "CHANGES_REQUESTED" || review.state === "COMMENTED"
        ? review.state
        : null;
    items.push({
      id: review.id,
      kind: "review",
      author: login,
      isBot,
      viewerDidAuthor: Boolean(review.viewerDidAuthor),
      isMinimized: Boolean(review.isMinimized),
      body: review.body || "",
      createdAt: submittedAt,
      url: review.url || null,
      state,
      path: null,
    });
    for (const comment of review.comments?.nodes || []) {
      if (!comment?.id) {
        continue;
      }
      items.push({
        id: comment.id,
        kind: "review_comment",
        author: login,
        isBot,
        viewerDidAuthor: Boolean(review.viewerDidAuthor),
        isMinimized: Boolean(review.isMinimized || comment.isMinimized),
        body: comment.body || "",
        createdAt: laterTime(comment.createdAt, submittedAt),
        url: comment.url || review.url || null,
        state: null,
        path: comment.path || null,
      });
    }
  }
  return { updatedAt: item.updatedAt || null, items };
}

export async function fetchItemComments(repo: string, number: number): Promise<GitHubComment[]> {
  const { owner, name } = splitRepoOwnerName(repo);
  const query = `
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        issueOrPullRequest(number: $number) {
          ... on Issue {
            comments(last: 100) {
              nodes { ...ItemComment }
            }
          }
          ... on PullRequest {
            comments(last: 100) {
              nodes { ...ItemComment }
            }
          }
        }
      }
    }
    fragment ItemComment on IssueComment {
      id
      body
      createdAt
      isMinimized
      viewerDidAuthor
      author {
        __typename
        login
      }
    }
  `;
  const stdout = await runGhApiWithJsonInput("graphql", { query, variables: { owner, name, number } }, [], 25000);
  const parsed = JSON.parse(stdout) as {
    data?: {
      repository?: {
        issueOrPullRequest?: {
          comments?: {
            nodes?: Array<{
              id?: string;
              body?: string;
              createdAt?: string;
              isMinimized?: boolean;
              viewerDidAuthor?: boolean;
              author?: { __typename?: string; login?: string } | null;
            } | null>;
          };
        } | null;
      };
    };
  };
  const nodes = parsed.data?.repository?.issueOrPullRequest?.comments?.nodes;
  if (!Array.isArray(nodes)) {
    throw new Error(`No comments returned for #${number} in ${repo}`);
  }
  return nodes
    .filter((node): node is NonNullable<typeof node> => Boolean(node))
    .map((node) => {
      const login = node.author?.login || "ghost";
      return {
        id: node.id,
        author: { login },
        body: node.body,
        createdAt: node.createdAt,
        isMinimized: node.isMinimized,
        viewerDidAuthor: node.viewerDidAuthor,
        isBot: detectBotIdentity(login, node.author?.__typename).isBot,
      };
    });
}

export async function fetchPRReviewThreads(
  repo: string,
  prNumber: number
): Promise<GitHubReviewThread[]> {
  const { owner, name } = splitRepoOwnerName(repo);
  const query = `
    query($owner: String!, $name: String!, $number: Int!, $cursor: String) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          reviewThreads(first: 50, after: $cursor) {
            pageInfo {
              hasNextPage
              endCursor
            }
            nodes {
              id
              isResolved
              isOutdated
              path
              line
              originalLine
              comments(first: 20) {
                totalCount
                nodes {
                  id
                  databaseId
                  body
                  url
                  updatedAt
                  author {
                    __typename
                    login
                  }
                }
              }
            }
          }
        }
      }
    }
  `;

  const threads: GitHubReviewThread[] = [];
  let cursor: string | null = null;
  for (let page = 0; page < 10; page++) {
    const variables: Record<string, unknown> = { owner, name, number: prNumber };
    if (cursor) {
      variables.cursor = cursor;
    }
    const stdout = await runGhApiWithJsonInput("graphql", { query, variables }, [], 25000);
    const parsed = JSON.parse(stdout) as {
      data?: {
        repository?: {
          pullRequest?: {
            reviewThreads?: {
              pageInfo?: { hasNextPage?: boolean; endCursor?: string | null };
              nodes?: Array<{
                id: string;
                isResolved?: boolean;
                isOutdated?: boolean;
                path?: string | null;
                line?: number | null;
                originalLine?: number | null;
                comments?: {
                  totalCount?: number;
                  nodes?: Array<{
                    id?: string;
                    databaseId?: number | null;
                    body?: string;
                    url?: string;
                    updatedAt?: string;
                    author?: { __typename?: string; login?: string } | null;
                  }>;
                };
              }>;
            };
          };
        };
      };
    };

    const conn = parsed.data?.repository?.pullRequest?.reviewThreads;
    const nodes = conn?.nodes || [];
    for (const node of nodes) {
      if (node.isResolved) {
        continue;
      }
      const commentNodes = node.comments?.nodes || [];
      const first = commentNodes[0];
      const latest = commentNodes[commentNodes.length - 1] || first;
      const author = first?.author?.login || "unknown";
      const botFlags = detectBotIdentity(author, first?.author?.__typename);
      threads.push({
        id: node.id,
        commentId: first?.databaseId ? String(first.databaseId) : first?.id || null,
        path: node.path || "",
        line: typeof node.line === "number" ? node.line : typeof node.originalLine === "number" ? node.originalLine : null,
        author,
        isBot: botFlags.isBot,
        isBugbot: botFlags.isBugbot,
        body: (first?.body || "").trim(),
        url: latest?.url || first?.url || "",
        updatedAt: latest?.updatedAt || first?.updatedAt || "",
        isOutdated: Boolean(node.isOutdated),
        commentsCount: Number(node.comments?.totalCount || commentNodes.length || 0),
      });
    }

    if (!conn?.pageInfo?.hasNextPage || !conn.pageInfo.endCursor) {
      break;
    }
    cursor = conn.pageInfo.endCursor;
  }

  return threads;
}

export async function replyToPRReviewThread(
  repo: string,
  prNumber: number,
  commentOrThreadId: string,
  body: string
): Promise<void> {
  const trimmedBody = body.trim();
  if (!trimmedBody) {
    throw new Error("Reply body cannot be empty");
  }
  const target = commentOrThreadId.trim();
  if (!target) {
    throw new Error("Review thread or comment ID is required");
  }

  if (/^\d+$/.test(target)) {
    const { owner, name } = splitRepoOwnerName(repo);
    await runGhApiWithJsonInput(
      `repos/${owner}/${name}/pulls/${prNumber}/comments/${target}/replies`,
      { body: trimmedBody },
      ["--method", "POST"],
      25000
    );
    return;
  }

  const mutation = `
    mutation($threadId: ID!, $body: String!) {
      addPullRequestReviewThreadReply(input: { pullRequestReviewThreadId: $threadId, body: $body }) {
        comment {
          id
          url
        }
      }
    }
  `;
  await runGhApiWithJsonInput(
    "graphql",
    {
      query: mutation,
      variables: { threadId: target, body: trimmedBody },
    },
    [],
    25000
  );
}

export async function resolvePRReviewThread(threadId: string): Promise<void> {
  const target = threadId.trim();
  if (!target) {
    throw new Error("Review thread ID is required");
  }
  const mutation = `
    mutation($threadId: ID!) {
      resolveReviewThread(input: { threadId: $threadId }) {
        thread {
          id
          isResolved
        }
      }
    }
  `;
  await runGhApiWithJsonInput(
    "graphql",
    {
      query: mutation,
      variables: { threadId: target },
    },
    [],
    25000
  );
}

export async function hasPRCommitWithChecks(repo: string, number: number): Promise<boolean> {
  const [owner, name] = repo.split("/");
  const query = `
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          commits(last: 100) {
            nodes {
              commit {
                statusCheckRollup {
                  state
                }
              }
            }
          }
        }
      }
    }
  `;
  const stdout = await runGhApiWithJsonInput("graphql", { query, variables: { owner, name, number } }, [], 25000);
  const parsed = JSON.parse(stdout) as {
    data?: {
      repository?: {
        pullRequest?: { commits?: { nodes?: Array<{ commit?: { statusCheckRollup?: { state?: string } | null } }> } };
      };
    };
  };
  const nodes = parsed.data?.repository?.pullRequest?.commits?.nodes;
  if (!Array.isArray(nodes)) {
    throw new Error(`No commits returned for PR #${number} in ${repo}`);
  }
  return nodes.some((node) => Boolean(node.commit?.statusCheckRollup));
}

export async function readBackPRMergeState(repo: string, prNumber: number): Promise<PRMergeReadBack> {
  const res = await runCommand(
    [
      "gh",
      "pr",
      "view",
      String(prNumber),
      "--repo",
      repo,
      "--json",
      "state,mergedAt,baseRefName,mergeStateStatus,headRefOid",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr view #${prNumber} merge state failed: ${res.stderr.trim()}`);
  }
  const parsed = JSON.parse(res.stdout) as {
    state?: string;
    mergedAt?: string | null;
    baseRefName?: string;
    mergeStateStatus?: string | null;
    headRefOid?: string | null;
  };
  return {
    state: (parsed.state || "OPEN").toUpperCase(),
    mergedAt: parsed.mergedAt || null,
    baseRefName: parsed.baseRefName || "",
    mergeStateStatus: parsed.mergeStateStatus ? parsed.mergeStateStatus.toUpperCase() : null,
    headRefOid: parsed.headRefOid || null,
  };
}

export async function readPRBaseState(repo: string, prNumber: number): Promise<PRBaseState> {
  const res = await runCommand(
    [
      "gh",
      "pr",
      "view",
      String(prNumber),
      "--repo",
      repo,
      "--json",
      "state,baseRefName,headRefOid,mergeCommit,isCrossRepository,updatedAt",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr view #${prNumber} failed: ${res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`}`);
  }
  const parsed = JSON.parse(res.stdout) as {
    state?: string;
    baseRefName?: string;
    headRefOid?: string | null;
    mergeCommit?: { oid?: string | null } | null;
    isCrossRepository?: boolean | null;
    updatedAt?: string | null;
  };
  return {
    state: (parsed.state || "").toUpperCase(),
    baseRefName: parsed.baseRefName || "",
    headRefOid: parsed.headRefOid || null,
    mergeCommit: parsed.mergeCommit?.oid || null,
    isCrossRepository: Boolean(parsed.isCrossRepository),
    updatedAt: parsed.updatedAt || null,
  };
}

export async function isBranchProtected(repo: string, branch: string): Promise<boolean> {
  const path = branch.split("/").map(encodeURIComponent).join("/");
  const res = await runCommand(["gh", "api", `repos/${repo}/branches/${path}`, "--jq", ".protected"], {
    timeoutMs: 20000,
  });
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    if (/HTTP 404/.test(detail)) {
      return false;
    }
    throw new Error(`gh api branches/${branch} failed: ${detail}`);
  }
  return res.stdout.trim() === "true";
}

export async function retargetPRBase(
  repo: string,
  prNumber: number,
  newBase: string
): Promise<void> {
  const res = await runCommand(
    ["gh", "pr", "edit", String(prNumber), "--repo", repo, "--base", newBase],
    { timeoutMs: 25000 }
  );
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh pr edit #${prNumber} --base ${newBase} failed: ${detail}`);
  }
}

const QUALIFIED_REF_PREFIX = /[A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)*$/;

export function issueRefIsLocal(text: string, hashIndex: number, repo: string, foreignNames: string[]): boolean {
  const qualified = QUALIFIED_REF_PREFIX.exec(text.slice(Math.max(0, hashIndex - 200), hashIndex));
  if (!qualified) {
    return true;
  }
  if (qualified[0].includes("/")) {
    return sameRepoSlug(qualified[0], repo);
  }
  return !foreignNames.includes(qualified[0].toLowerCase());
}

export function mentionsLocalIssue(
  text: string,
  issueNumber: number,
  repo: string,
  foreignNames: string[]
): boolean {
  for (const match of text.matchAll(new RegExp(`(^|[^0-9#])#${issueNumber}(?![0-9])`, "g"))) {
    if (issueRefIsLocal(text, (match.index ?? 0) + match[1].length, repo, foreignNames)) {
      return true;
    }
  }
  return false;
}

export function closingReferenceIsLocal(
  ref: NonNullable<GitHubPR["closingIssuesReferences"]>[number],
  repo: string
): boolean {
  const owner = ref.repository?.owner?.login;
  const name = ref.repository?.name;
  if (owner && name) {
    return sameRepoSlug(`${owner}/${name}`, repo);
  }
  const fromUrl = /^https?:\/\/[^/]+\/([^/]+\/[^/]+)\/(?:issues|pull)\/\d+/.exec(ref.url || "");
  return fromUrl ? sameRepoSlug(fromUrl[1], repo) : true;
}

export async function findExistingFixesForIssue(
  repo: string,
  issueNumber: number,
  repoPath?: string,
  baseBranch?: string,
  foreignNames: string[] = []
): Promise<ExistingFixMatch | null> {
  if (repoPath && !baseBranch) {
    throw new Error("findExistingFixesForIssue requires baseBranch together with repoPath");
  }
  try {
    const prRes = await runCommand(
      [
        "gh",
        "pr",
        "list",
        "--repo",
        repo,
        "--state",
        "open",
        "--limit",
        "50",
        "--json",
        "number,title,body,url,headRefName",
      ],
      { timeoutMs: 20000 }
    );
    if (prRes.exitCode === 0 && prRes.stdout.trim()) {
      const prs = JSON.parse(prRes.stdout) as Array<{
        number: number;
        title?: string;
        body?: string;
        url?: string;
        headRefName?: string;
      }>;
      for (const pr of prs) {
        const haystack = `${pr.title || ""}\n${pr.body || ""}\n${pr.headRefName || ""}`;
        const branchPattern = new RegExp(`issue[-_/]?${issueNumber}(?![0-9])`, "i");
        if (
          mentionsLocalIssue(haystack, issueNumber, repo, foreignNames) ||
          branchPattern.test(pr.headRefName || "")
        ) {
          return {
            ref: `PR #${pr.number}`,
            kind: "open_pr",
            title: pr.title || `PR #${pr.number}`,
            url: pr.url,
          };
        }
      }
    }
  } catch {}

  if (repoPath) {
    try {
      const logRes = await runCommand(
        ["git", "-C", repoPath, "log", `origin/${baseBranch}`, "-n", "60", "--pretty=format:%H\t%s"],
        { timeoutMs: 15000 }
      );
      if (logRes.exitCode === 0 && logRes.stdout.trim()) {
        for (const line of logRes.stdout.split("\n")) {
          const [sha, subject] = line.split("\t");
          if (sha && subject && mentionsLocalIssue(subject, issueNumber, repo, foreignNames)) {
            return {
              ref: `commit ${sha.slice(0, 8)}`,
              kind: "main_commit",
              title: subject.trim(),
            };
          }
        }
      }
    } catch {}
  }

  return null;
}

interface RawGraphQLRelatedPR {
  __typename?: string;
  number?: number;
  title?: string | null;
  url?: string | null;
  state?: string | null;
  isDraft?: boolean | null;
  mergedAt?: string | null;
  author?: { login?: string | null } | null;
  repository?: { nameWithOwner?: string | null } | null;
}

function relatedPRSortRank(pr: RelatedPRRecord): number {
  if (pr.state === "OPEN") {
    return pr.is_draft ? 1 : 0;
  }
  if (pr.state === "MERGED") {
    return 2;
  }
  return 3;
}

export function sortAndDedupeRelatedPRs(prs: RelatedPRRecord[]): RelatedPRRecord[] {
  const byNumber = new Map<number, RelatedPRRecord>();
  for (const pr of prs) {
    if (!Number.isInteger(pr.number) || pr.number <= 0) {
      continue;
    }
    if (!byNumber.has(pr.number)) {
      byNumber.set(pr.number, pr);
    }
  }
  return [...byNumber.values()].sort((a, b) => {
    const rankDiff = relatedPRSortRank(a) - relatedPRSortRank(b);
    if (rankDiff !== 0) {
      return rankDiff;
    }
    return b.number - a.number;
  });
}

function normalizeGraphQLRelatedPR(
  node: RawGraphQLRelatedPR | null | undefined,
  repo: string,
  owner: string,
  name: string
): RelatedPRRecord | null {
  if (!node || node.__typename !== "PullRequest") {
    return null;
  }
  if (typeof node.number !== "number" || !Number.isInteger(node.number) || node.number <= 0) {
    return null;
  }
  const repoSlug = typeof node.repository?.nameWithOwner === "string" ? node.repository.nameWithOwner.trim() : "";
  if (!repoSlug || !sameRepoSlug(repoSlug, repo)) {
    return null;
  }
  const rawState = (node.state || "").trim().toUpperCase();
  const state: RelatedPRRecord["state"] | null =
    rawState === "OPEN" || rawState === "MERGED" || rawState === "CLOSED"
      ? rawState
      : node.mergedAt
        ? "MERGED"
        : null;
  if (!state) {
    return null;
  }
  return {
    number: node.number,
    title: (node.title || "").trim() || `PR #${node.number}`,
    url: (node.url || "").trim() || `https://github.com/${owner}/${name}/pull/${node.number}`,
    state,
    is_draft: Boolean(node.isDraft),
    merged_at: typeof node.mergedAt === "string" && node.mergedAt.trim() ? node.mergedAt.trim() : null,
    author: typeof node.author?.login === "string" && node.author.login.trim() ? node.author.login.trim() : null,
  };
}

interface RawGraphQLIssueLinkedPRs {
  closedByPullRequestsReferences?: {
    nodes?: Array<RawGraphQLRelatedPR | null> | null;
  } | null;
  timelineItems?: {
    nodes?: Array<{
      __typename?: string;
      source?: RawGraphQLRelatedPR | null;
      subject?: RawGraphQLRelatedPR | null;
    } | null> | null;
  } | null;
}

const LINKED_PRS_BATCH_SIZE = 25;

export async function listLinkedPRsByIssue(
  repo: string,
  issueNumbers: number[]
): Promise<Map<number, RelatedPRRecord[]>> {
  const linked = new Map<number, RelatedPRRecord[]>();
  const numbers = [...new Set(issueNumbers)].filter((n) => Number.isInteger(n) && n > 0);
  const { owner, name } = splitRepoOwnerName(repo);
  for (let i = 0; i < numbers.length; i += LINKED_PRS_BATCH_SIZE) {
    const batch = numbers.slice(i, i + LINKED_PRS_BATCH_SIZE);
    const query = `
      fragment RelatedPRFields on PullRequest {
        __typename
        number
        title
        url
        state
        isDraft
        mergedAt
        author {
          login
        }
        repository {
          nameWithOwner
        }
      }
      fragment IssueLinkedPRs on Issue {
        closedByPullRequestsReferences(first: 20, includeClosedPrs: true) {
          nodes {
            ...RelatedPRFields
          }
        }
        timelineItems(last: 50, itemTypes: [CROSS_REFERENCED_EVENT, CONNECTED_EVENT]) {
          nodes {
            __typename
            ... on CrossReferencedEvent {
              source {
                ...RelatedPRFields
              }
            }
            ... on ConnectedEvent {
              source {
                ...RelatedPRFields
              }
              subject {
                ...RelatedPRFields
              }
            }
          }
        }
      }
      query($owner: String!, $name: String!) {
        repository(owner: $owner, name: $name) {
          ${batch.map((n) => `issue_${n}: issue(number: ${n}) { ...IssueLinkedPRs }`).join("\n          ")}
        }
      }
    `;
    const stdout = await runGhApiWithJsonInput("graphql", { query, variables: { owner, name } }, [], 25000, true);
    const parsed = JSON.parse(stdout) as {
      errors?: Array<{ message?: string }>;
      data?: { repository?: Record<string, RawGraphQLIssueLinkedPRs | null> | null } | null;
    };
    const repository = parsed.data?.repository;
    if (!repository) {
      const detail = (parsed.errors || []).map((e) => e.message || "unknown GraphQL error").join("; ");
      throw new Error(`gh api graphql related PRs in ${repo} failed: ${detail || "no repository data"}`);
    }
    for (const issueNumber of batch) {
      const issue = repository[`issue_${issueNumber}`];
      if (issue) {
        linked.set(issueNumber, collectLinkedPRs(issue, repo, owner, name));
      }
    }
  }
  return linked;
}

function collectLinkedPRs(
  issue: RawGraphQLIssueLinkedPRs,
  repo: string,
  owner: string,
  name: string
): RelatedPRRecord[] {
  const collected: RelatedPRRecord[] = [];
  const pushCandidate = (candidate: RawGraphQLRelatedPR | null | undefined) => {
    const normalized = normalizeGraphQLRelatedPR(candidate, repo, owner, name);
    if (normalized) {
      collected.push(normalized);
    }
  };

  for (const node of issue.closedByPullRequestsReferences?.nodes || []) {
    pushCandidate(node);
  }
  for (const item of issue.timelineItems?.nodes || []) {
    if (!item) {
      continue;
    }
    if (item.__typename === "CrossReferencedEvent") {
      pushCandidate(item.source);
    } else if (item.__typename === "ConnectedEvent") {
      pushCandidate(item.source);
      pushCandidate(item.subject);
    }
  }

  return sortAndDedupeRelatedPRs(collected);
}

export async function listIssueLinkedPRs(repo: string, issueNumber: number): Promise<RelatedPRRecord[]> {
  if (!Number.isInteger(issueNumber) || issueNumber <= 0) {
    return [];
  }
  const prs = (await listLinkedPRsByIssue(repo, [issueNumber])).get(issueNumber);
  if (!prs) {
    throw new Error(`issue #${issueNumber} could not be read in ${repo}`);
  }
  return prs;
}

export interface CreatedGitHubIssue {
  number: number;
  url: string;
  title: string;
}

export interface GitHubWorkflowRun {
  databaseId: number;
  name: string;
  workflowName: string;
  displayTitle: string;
  status: string;
  conclusion: string | null;
  event: string;
  headBranch: string;
  headSha: string;
  createdAt: string;
  updatedAt: string;
  startedAt: string | null;
  url: string;
  durationSeconds: number | null;
}

export interface ListWorkflowRunsOptions {
  workflow?: string;
  branch?: string;
  event?: string;
  status?: string;
  limit?: number;
}

export interface GitHubWorkflowStep {
  number: number;
  name: string;
  status: string;
  conclusion: string | null;
  startedAt: string | null;
  completedAt: string | null;
  durationSeconds: number | null;
}

export interface GitHubWorkflowJob {
  databaseId: number;
  name: string;
  status: string;
  conclusion: string | null;
  startedAt: string | null;
  completedAt: string | null;
  durationSeconds: number | null;
  url: string | null;
  steps: GitHubWorkflowStep[];
}

export interface GitHubWorkflowRunDetails extends GitHubWorkflowRun {
  jobs: GitHubWorkflowJob[];
  failedLogs?: string;
}

function computeDurationSeconds(
  startedAt?: string | null,
  endedAt?: string | null,
  status?: string | null
): number | null {
  const startMs = Date.parse(startedAt || "");
  if (!Number.isFinite(startMs)) {
    return null;
  }
  const endMs = Date.parse(endedAt || "");
  if (Number.isFinite(endMs) && endMs >= startMs) {
    return Math.round((endMs - startMs) / 1000);
  }
  const normalizedStatus = (status || "").trim().toLowerCase();
  if (normalizedStatus === "in_progress") {
    const nowMs = Date.now();
    return nowMs >= startMs ? Math.round((nowMs - startMs) / 1000) : 0;
  }
  return null;
}

interface RawWorkflowStep {
  number?: number;
  name?: string;
  status?: string;
  conclusion?: string | null;
  startedAt?: string | null;
  completedAt?: string | null;
}

interface RawWorkflowJob {
  databaseId?: number;
  name?: string;
  status?: string;
  conclusion?: string | null;
  startedAt?: string | null;
  completedAt?: string | null;
  url?: string | null;
  steps?: RawWorkflowStep[];
}

interface RawWorkflowRun {
  databaseId?: number;
  name?: string;
  workflowName?: string;
  displayTitle?: string;
  status?: string;
  conclusion?: string | null;
  event?: string;
  headBranch?: string;
  headSha?: string;
  createdAt?: string;
  updatedAt?: string;
  startedAt?: string | null;
  url?: string;
  jobs?: RawWorkflowJob[];
}

function normalizeWorkflowRun(raw: RawWorkflowRun, jobs?: GitHubWorkflowJob[]): GitHubWorkflowRun {
  const status = (raw.status || "").trim();
  const normalizedStatus = status.toLowerCase();
  const startedAt = raw.startedAt || null;
  const createdAt = raw.createdAt || "";
  const updatedAt = raw.updatedAt || "";
  let durationSeconds: number | null = null;

  if (jobs && jobs.length > 0 && normalizedStatus === "completed") {
    const jobStarts = jobs
      .map((j) => Date.parse(j.startedAt || ""))
      .filter((t) => Number.isFinite(t));
    const jobEnds = jobs
      .map((j) => Date.parse(j.completedAt || ""))
      .filter((t) => Number.isFinite(t));
    const runStartMs = Date.parse(startedAt || "");
    const effectiveStartMs = Number.isFinite(runStartMs)
      ? runStartMs
      : jobStarts.length > 0
        ? Math.min(...jobStarts)
        : Date.parse(createdAt);
    const effectiveEndMs = jobEnds.length > 0 ? Math.max(...jobEnds) : Date.parse(updatedAt);
    if (Number.isFinite(effectiveStartMs) && Number.isFinite(effectiveEndMs) && effectiveEndMs >= effectiveStartMs) {
      durationSeconds = Math.round((effectiveEndMs - effectiveStartMs) / 1000);
    }
  }

  if (durationSeconds === null) {
    if (normalizedStatus === "completed") {
      durationSeconds = computeDurationSeconds(startedAt || createdAt, updatedAt, status);
    } else if (normalizedStatus === "in_progress") {
      durationSeconds = computeDurationSeconds(startedAt || createdAt, null, status);
    }
  }

  return {
    databaseId: Number(raw.databaseId || 0),
    name: raw.name || raw.workflowName || "",
    workflowName: raw.workflowName || raw.name || "",
    displayTitle: raw.displayTitle || raw.name || "",
    status,
    conclusion: raw.conclusion ? String(raw.conclusion) : null,
    event: raw.event || "",
    headBranch: raw.headBranch || "",
    headSha: raw.headSha || "",
    createdAt,
    updatedAt,
    startedAt,
    url: raw.url || "",
    durationSeconds,
  };
}

export async function createIssue(
  repo: string,
  input: {
    title: string;
    body: string;
    labels?: string[];
  }
): Promise<CreatedGitHubIssue> {
  const title = (input.title || "").trim();
  if (!title) {
    throw new Error("Issue title is required");
  }
  const body = typeof input.body === "string" ? input.body : "";
  const args = ["gh", "issue", "create", "--repo", repo, "--title", title, "--body", body];
  const seenLabels = new Set<string>();
  for (const rawLabel of input.labels || []) {
    const label = typeof rawLabel === "string" ? rawLabel.trim() : "";
    if (!label || seenLabels.has(label)) {
      continue;
    }
    seenLabels.add(label);
    args.push("--label", label);
  }

  const res = await runCommand(args, { timeoutMs: 30000 });
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh issue create failed: ${detail}`);
  }

  const output = `${res.stdout}\n${res.stderr}`.trim();
  const urlMatch = output.match(/https:\/\/github\.com\/[^\s]+\/issues\/(\d+)/);
  if (!urlMatch || !urlMatch[1]) {
    throw new Error(`gh issue create succeeded but could not parse issue URL from output: ${output}`);
  }
  return {
    number: Number(urlMatch[1]),
    url: urlMatch[0],
    title,
  };
}

export async function listWorkflowRuns(
  repo: string,
  options: ListWorkflowRunsOptions = {}
): Promise<GitHubWorkflowRun[]> {
  const limit = Math.min(50, Math.max(1, Math.trunc(options.limit ?? 20)));
  const args = [
    "gh",
    "run",
    "list",
    "--repo",
    repo,
    "--json",
    "databaseId,name,workflowName,displayTitle,status,conclusion,event,headBranch,headSha,createdAt,updatedAt,startedAt,url",
    "--limit",
    String(limit),
  ];

  const workflow = (options.workflow || "").trim();
  if (workflow) {
    args.push("--workflow", workflow);
  }
  const branch = (options.branch || "").trim();
  if (branch) {
    args.push("--branch", branch);
  }
  const event = (options.event || "").trim();
  if (event) {
    args.push("--event", event);
  }
  const status = (options.status || "").trim();
  if (status) {
    args.push("--status", status);
  }

  const res = await runCommand(args, { timeoutMs: 25000 });
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh run list failed: ${detail}`);
  }

  const items = JSON.parse(res.stdout || "[]") as RawWorkflowRun[];
  return items.map((item) => normalizeWorkflowRun(item));
}

const MAX_FAILED_WORKFLOW_LOG_CHARS = 12000;

export async function getWorkflowRunDetails(
  repo: string,
  runId: number,
  includeFailedLogs = false
): Promise<GitHubWorkflowRunDetails> {
  if (!Number.isInteger(runId) || runId <= 0) {
    throw new Error(`Invalid workflow run ID: ${runId}`);
  }

  const res = await runCommand(
    [
      "gh",
      "run",
      "view",
      String(runId),
      "--repo",
      repo,
      "--json",
      "databaseId,name,workflowName,displayTitle,status,conclusion,event,headBranch,headSha,createdAt,updatedAt,startedAt,url,jobs",
    ],
    { timeoutMs: 25000 }
  );
  if (res.exitCode !== 0) {
    const detail = res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
    throw new Error(`gh run view ${runId} failed: ${detail}`);
  }

  const raw = JSON.parse(res.stdout) as RawWorkflowRun;
  const jobs: GitHubWorkflowJob[] = (Array.isArray(raw.jobs) ? raw.jobs : []).map((job) => {
    const steps: GitHubWorkflowStep[] = (Array.isArray(job.steps) ? job.steps : []).map((step) => ({
      number: Number(step.number || 0),
      name: step.name || "",
      status: step.status || "",
      conclusion: step.conclusion ? String(step.conclusion) : null,
      startedAt: step.startedAt || null,
      completedAt: step.completedAt || null,
      durationSeconds: computeDurationSeconds(step.startedAt, step.completedAt, step.status),
    }));
    return {
      databaseId: Number(job.databaseId || 0),
      name: job.name || "",
      status: job.status || "",
      conclusion: job.conclusion ? String(job.conclusion) : null,
      startedAt: job.startedAt || null,
      completedAt: job.completedAt || null,
      durationSeconds: computeDurationSeconds(job.startedAt, job.completedAt, job.status),
      url: job.url || null,
      steps,
    };
  });

  const base = normalizeWorkflowRun(raw, jobs);
  const details: GitHubWorkflowRunDetails = {
    ...base,
    jobs,
  };

  if (includeFailedLogs) {
    const logRes = await runCommand(
      ["gh", "run", "view", String(runId), "--repo", repo, "--log-failed"],
      { timeoutMs: 30000 }
    );
    if (logRes.exitCode === 0) {
      const cleaned = logRes.stdout.replace(/\r/g, "").trim();
      if (cleaned.length > MAX_FAILED_WORKFLOW_LOG_CHARS) {
        details.failedLogs = `...[truncated earlier failed log output]...\n${cleaned.slice(-MAX_FAILED_WORKFLOW_LOG_CHARS)}`;
      } else {
        details.failedLogs = cleaned;
      }
    } else {
      const detail = logRes.stderr.trim() || logRes.stdout.trim() || `exit ${logRes.exitCode}`;
      details.failedLogs = `(Failed to fetch failed run logs: ${detail.slice(0, 400)})`;
    }
  }

  return details;
}
