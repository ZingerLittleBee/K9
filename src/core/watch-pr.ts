import { basename } from "node:path";
import { DEMO_MODE } from "./demo";
import { runCommand } from "./exec";
import type { CICheckItem, CIStatus, MergeableStatus } from "./types";
import { hasMergeCommits, requireBaseRef } from "./worktree";

export type BlockerTier =
  | "merge-conflicts"
  | "review-threads"
  | "failing-checks"
  | "merge-gate"
  | "ready";

export type MergeGateReason =
  | "closed-without-merge"
  | "draft-pr"
  | "changes-requested"
  | "workflow-approval-required"
  | "pending-checks";

export interface ReviewThreadSummary {
  id: string;
  path: string | null;
  line: number | null;
  author: string;
  isBot: boolean;
  isBugbot: boolean;
  body: string;
  url?: string | null;
  updatedAt?: string | null;
  isOutdated?: boolean;
  commentsCount?: number;
  isResolved?: boolean;
  commentId?: string | number | null;
}

export interface PRWatchSnapshot {
  number: number;
  title?: string;
  state?: string;
  isDraft?: boolean;
  headRefName?: string;
  baseRefName?: string;
  headRefOid?: string | null;
  mergeable?: MergeableStatus | string | null;
  mergeStateStatus?: string | null;
  reviewDecision?: string | null;
  localConflictFiles?: string[];
  unresolvedThreads?: ReviewThreadSummary[];
  unresolvedThreadsCount?: number;
  ciStatus?: CIStatus | null;
  checks?: CICheckItem[];
  hadPreviousPassingCi?: boolean;
}

export interface StackPRInput {
  number: number;
  headRefName: string;
  baseRefName: string;
  state?: string;
}

export interface StackNode {
  number: number;
  headRefName: string;
  baseRefName: string;
  state: string;
  stackId: string;
  parentPrNumber: number | null;
  childPrNumbers: number[];
  stackOrder: number;
  stackTotal: number;
}

export interface PerPRTierSummary {
  number: number;
  tier: BlockerTier;
  reason: string;
  gateReason?: MergeGateReason;
  pendingCheckNames: string[];
  failingCheckNames: string[];
  conflictFiles: string[];
  unresolvedThreadsCount: number;
}

export interface TierDecision {
  tier: BlockerTier;
  ready: boolean;
  blockingPrNumber: number | null;
  reason: string;
  gateReason?: MergeGateReason;
  pendingCheckNames: string[];
  failingCheckNames: string[];
  conflictFiles: string[];
  unresolvedThreadsCount: number;
  perPr: PerPRTierSummary[];
}

export type PreMergeRebaseRecommendation =
  | "skip_rebase"
  | "safe_rebase"
  | "lockfile_rebase"
  | "conflict_rebase"
  | "halt_max_rebases";

export interface PreMergeRebaseOptions {
  mergeMethod?: "merge" | "squash" | "rebase";
  pushFixes?: boolean;
  isCrossRepository?: boolean;
  remoteHeadSha?: string | null;
  knownMergeTreeClean?: boolean | null;
  worktreeBusy?: string | null;
}

export interface PreMergeRebaseAssessment {
  recommendation: PreMergeRebaseRecommendation;
  baseRef: string;
  rebaseAttempts: number;
  baseAdvanced: boolean;
  commitsBehind: number;
  mergeTreeClean: boolean;
  conflictFiles: string[];
  lockfileOnlyConflicts: boolean;
  overlappingFiles: string[];
  prChangedFiles: string[];
  baseChangedFiles: string[];
  reason: string;
}

const EXEMPT_GATE_PATTERNS: RegExp[] = [
  /\bcode\s*review\s*gate\b/i,
  /\breview\s*gate\b/i,
  /\bapproval\s*gate\b/i,
  /\bhuman\s*(review|approval)(\s*gate)?\b/i,
  /\bmanual\s*(review|approval)(\s*gate)?\b/i,
  /\bcodeowners?\s*(review|approval|gate)\b/i,
  /\brequired\s*reviewers?\b/i,
  /\bpr\s*approval\b/i,
];

const CI_FAIL_CONCLUSIONS = new Set([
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
]);

const CI_PASS_CONCLUSIONS = new Set(["SUCCESS", "NEUTRAL", "SKIPPED"]);

const LOCKFILE_BASENAMES = new Set([
  "Package.resolved",
  "package-lock.json",
  "bun.lock",
  "bun.lockb",
  "yarn.lock",
  "pnpm-lock.yaml",
]);

export function isExemptGateCheck(name: string): boolean {
  const normalized = name.trim();
  if (!normalized) {
    return false;
  }
  return EXEMPT_GATE_PATTERNS.some((pattern) => pattern.test(normalized));
}

function classifyChecks(checks?: CICheckItem[]): {
  failingCheckNames: string[];
  actionRequiredCheckNames: string[];
  pendingCheckNames: string[];
} {
  const failingCheckNames: string[] = [];
  const actionRequiredCheckNames: string[] = [];
  const pendingCheckNames: string[] = [];
  if (!Array.isArray(checks)) {
    return { failingCheckNames, actionRequiredCheckNames, pendingCheckNames };
  }

  for (const check of checks) {
    const checkName = (check.name || "").trim();
    if (isExemptGateCheck(checkName)) {
      continue;
    }
    const status = (check.status || "").trim().toUpperCase();
    const conclusion = (check.conclusion || "").trim().toUpperCase();

    if (conclusion && CI_FAIL_CONCLUSIONS.has(conclusion)) {
      failingCheckNames.push(checkName || "Unnamed check");
    } else if (
      CI_ACTION_REQUIRED_STATES.has(status) ||
      (conclusion && CI_ACTION_REQUIRED_STATES.has(conclusion))
    ) {
      actionRequiredCheckNames.push(checkName || "Unnamed check");
    } else if (
      CI_PENDING_STATES.has(status) ||
      !conclusion ||
      (!CI_PASS_CONCLUSIONS.has(conclusion) && !CI_FAIL_CONCLUSIONS.has(conclusion))
    ) {
      pendingCheckNames.push(checkName || "Unnamed check");
    }
  }

  return { failingCheckNames, actionRequiredCheckNames, pendingCheckNames };
}

function getUnresolvedThreadCount(pr: PRWatchSnapshot): number {
  if (Array.isArray(pr.unresolvedThreads)) {
    return pr.unresolvedThreads.filter((thread) => !thread.isResolved).length;
  }
  return typeof pr.unresolvedThreadsCount === "number" && pr.unresolvedThreadsCount > 0
    ? pr.unresolvedThreadsCount
    : 0;
}

function evaluateSinglePR(pr: PRWatchSnapshot): PerPRTierSummary {
  const conflictFiles = Array.isArray(pr.localConflictFiles)
    ? pr.localConflictFiles.filter((file) => file.trim().length > 0)
    : [];
  const mergeable = (pr.mergeable || "").trim().toUpperCase();
  const mergeState = (pr.mergeStateStatus || "").trim().toUpperCase();
  const state = (pr.state || "OPEN").trim().toUpperCase();
  const reviewDecision = (pr.reviewDecision || "").trim().toUpperCase();

  const unresolvedThreadsCount = getUnresolvedThreadCount(pr);
  const { failingCheckNames, actionRequiredCheckNames, pendingCheckNames } = classifyChecks(pr.checks);

  if (mergeable === "CONFLICTING" || mergeState === "DIRTY" || conflictFiles.length > 0) {
    const detail =
      conflictFiles.length > 0
        ? `PR #${pr.number} has merge conflicts (${conflictFiles.slice(0, 3).join(", ")}${
            conflictFiles.length > 3 ? ` +${conflictFiles.length - 3}` : ""
          })`
        : `PR #${pr.number} has merge conflicts`;
    return {
      number: pr.number,
      tier: "merge-conflicts",
      reason: detail,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  if (unresolvedThreadsCount > 0) {
    return {
      number: pr.number,
      tier: "review-threads",
      reason: `PR #${pr.number} has ${unresolvedThreadsCount} unresolved review thread${
        unresolvedThreadsCount === 1 ? "" : "s"
      }`,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  if (failingCheckNames.length > 0) {
    return {
      number: pr.number,
      tier: "failing-checks",
      reason: `PR #${pr.number} has failing CI checks: ${failingCheckNames.slice(0, 3).join(", ")}${
        failingCheckNames.length > 3 ? ` +${failingCheckNames.length - 3}` : ""
      }`,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  if (state === "CLOSED") {
    return {
      number: pr.number,
      tier: "merge-gate",
      gateReason: "closed-without-merge",
      reason: `PR #${pr.number} is closed without merge`,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  if (pr.isDraft) {
    return {
      number: pr.number,
      tier: "merge-gate",
      gateReason: "draft-pr",
      reason: `PR #${pr.number} is still a draft`,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  if (reviewDecision === "CHANGES_REQUESTED") {
    return {
      number: pr.number,
      tier: "merge-gate",
      gateReason: "changes-requested",
      reason: `PR #${pr.number} has changes requested`,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  if (pr.ciStatus === "action_required" || actionRequiredCheckNames.length > 0) {
    const detail =
      actionRequiredCheckNames.length > 0
        ? `PR #${pr.number} has GitHub Actions workflows awaiting approval: ${actionRequiredCheckNames
            .slice(0, 3)
            .join(", ")}${actionRequiredCheckNames.length > 3 ? ` +${actionRequiredCheckNames.length - 3}` : ""}`
        : `PR #${pr.number} has GitHub Actions workflows awaiting maintainer approval`;
    return {
      number: pr.number,
      tier: "merge-gate",
      gateReason: "workflow-approval-required",
      reason: detail,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  if (pendingCheckNames.length > 0) {
    return {
      number: pr.number,
      tier: "merge-gate",
      gateReason: "pending-checks",
      reason: `PR #${pr.number} is waiting on ${pendingCheckNames.length} pending CI check${
        pendingCheckNames.length === 1 ? "" : "s"
      }`,
      pendingCheckNames,
      failingCheckNames,
      conflictFiles,
      unresolvedThreadsCount,
    };
  }

  return {
    number: pr.number,
    tier: "ready",
    reason: `PR #${pr.number} is ready`,
    pendingCheckNames,
    failingCheckNames,
    conflictFiles,
    unresolvedThreadsCount,
  };
}

export function selectTierMajorDecision(prs: PRWatchSnapshot[]): TierDecision {
  if (prs.length === 0) {
    return {
      tier: "ready",
      ready: true,
      blockingPrNumber: null,
      reason: "No PRs to evaluate",
      pendingCheckNames: [],
      failingCheckNames: [],
      conflictFiles: [],
      unresolvedThreadsCount: 0,
      perPr: [],
    };
  }

  const perPr = prs.map((pr) => evaluateSinglePR(pr));

  const conflictPr = perPr.find((item) => item.tier === "merge-conflicts");
  if (conflictPr) {
    return {
      tier: "merge-conflicts",
      ready: false,
      blockingPrNumber: conflictPr.number,
      reason: conflictPr.reason,
      pendingCheckNames: conflictPr.pendingCheckNames,
      failingCheckNames: conflictPr.failingCheckNames,
      conflictFiles: conflictPr.conflictFiles,
      unresolvedThreadsCount: conflictPr.unresolvedThreadsCount,
      perPr,
    };
  }

  const threadsPr = perPr.find((item) => item.tier === "review-threads");
  if (threadsPr) {
    return {
      tier: "review-threads",
      ready: false,
      blockingPrNumber: threadsPr.number,
      reason: threadsPr.reason,
      pendingCheckNames: threadsPr.pendingCheckNames,
      failingCheckNames: threadsPr.failingCheckNames,
      conflictFiles: [],
      unresolvedThreadsCount: threadsPr.unresolvedThreadsCount,
      perPr,
    };
  }

  const failingPr = perPr.find((item) => item.tier === "failing-checks");
  if (failingPr) {
    return {
      tier: "failing-checks",
      ready: false,
      blockingPrNumber: failingPr.number,
      reason: failingPr.reason,
      pendingCheckNames: failingPr.pendingCheckNames,
      failingCheckNames: failingPr.failingCheckNames,
      conflictFiles: [],
      unresolvedThreadsCount: 0,
      perPr,
    };
  }

  const hardGatePr = perPr.find(
    (item) => item.tier === "merge-gate" && item.gateReason !== "pending-checks"
  );
  if (hardGatePr) {
    return {
      tier: "merge-gate",
      ready: false,
      blockingPrNumber: hardGatePr.number,
      reason: hardGatePr.reason,
      gateReason: hardGatePr.gateReason,
      pendingCheckNames: hardGatePr.pendingCheckNames,
      failingCheckNames: [],
      conflictFiles: [],
      unresolvedThreadsCount: 0,
      perPr,
    };
  }

  const pendingPr = perPr.find(
    (item) => item.tier === "merge-gate" && item.gateReason === "pending-checks"
  );
  if (pendingPr) {
    return {
      tier: "merge-gate",
      ready: false,
      blockingPrNumber: pendingPr.number,
      reason: pendingPr.reason,
      gateReason: "pending-checks",
      pendingCheckNames: pendingPr.pendingCheckNames,
      failingCheckNames: [],
      conflictFiles: [],
      unresolvedThreadsCount: 0,
      perPr,
    };
  }

  return {
    tier: "ready",
    ready: true,
    blockingPrNumber: null,
    reason:
      perPr.length === 1
        ? perPr[0].reason
        : `All ${perPr.length} PRs in stack are ready`,
    pendingCheckNames: [],
    failingCheckNames: [],
    conflictFiles: [],
    unresolvedThreadsCount: 0,
    perPr,
  };
}

export function orderStack(
  prs: StackPRInput[],
  defaultBranch: string
): StackNode[] {
  if (!defaultBranch) {
    throw new Error("orderStack requires the repository default branch");
  }
  if (prs.length === 0) {
    return [];
  }

  const sorted = [...prs].sort((a, b) => a.number - b.number);
  const byNumber = new Map<number, StackPRInput>();
  const byHeadRef = new Map<string, StackPRInput[]>();

  for (const pr of sorted) {
    byNumber.set(pr.number, pr);
    const head = pr.headRefName.trim();
    if (!head) {
      continue;
    }
    const existing = byHeadRef.get(head) ?? [];
    existing.push(pr);
    byHeadRef.set(head, existing);
  }

  const parentMap = new Map<number, number | null>();

  for (const pr of sorted) {
    const base = pr.baseRefName.trim();
    if (!base || base === defaultBranch) {
      parentMap.set(pr.number, null);
      continue;
    }
    const candidates = (byHeadRef.get(base) ?? []).filter(
      (candidate) => candidate.number !== pr.number
    );
    if (candidates.length === 0) {
      parentMap.set(pr.number, null);
      continue;
    }
    const openCandidate = candidates.find(
      (candidate) => (candidate.state || "OPEN").trim().toUpperCase() === "OPEN"
    );
    const parent = openCandidate ?? candidates[0];
    parentMap.set(pr.number, parent.number);
  }

  const globallyVisited = new Set<number>();
  for (const pr of sorted) {
    if (globallyVisited.has(pr.number)) {
      continue;
    }
    const path: number[] = [];
    const pathIndex = new Map<number, number>();
    let current: number | null = pr.number;

    while (current !== null && !globallyVisited.has(current)) {
      const cycleStart = pathIndex.get(current);
      if (cycleStart !== undefined) {
        const cycleNodes = path.slice(cycleStart);
        const minNode = Math.min(...cycleNodes);
        parentMap.set(minNode, null);
        break;
      }
      pathIndex.set(current, path.length);
      path.push(current);
      current = parentMap.get(current) ?? null;
    }

    for (const node of path) {
      globallyVisited.add(node);
    }
  }

  const childrenMap = new Map<number, number[]>();
  for (const pr of sorted) {
    childrenMap.set(pr.number, []);
  }
  for (const pr of sorted) {
    const parentNum = parentMap.get(pr.number) ?? null;
    if (parentNum !== null && childrenMap.has(parentNum)) {
      childrenMap.get(parentNum)!.push(pr.number);
    }
  }
  for (const children of childrenMap.values()) {
    children.sort((a, b) => a - b);
  }

  const roots = sorted
    .filter((pr) => (parentMap.get(pr.number) ?? null) === null)
    .map((pr) => pr.number);

  const result: StackNode[] = [];
  const emitted = new Set<number>();

  for (const rootNumber of roots) {
    const orderedComponent: number[] = [];
    const queue: number[] = [rootNumber];
    const seenInComponent = new Set<number>([rootNumber]);

    while (queue.length > 0) {
      const current = queue.shift()!;
      orderedComponent.push(current);
      const children = childrenMap.get(current) ?? [];
      for (const child of children) {
        if (!seenInComponent.has(child)) {
          seenInComponent.add(child);
          queue.push(child);
        }
      }
    }

    const stackId = `stack-${rootNumber}`;
    const stackTotal = orderedComponent.length;

    orderedComponent.forEach((prNum, index) => {
      const pr = byNumber.get(prNum)!;
      emitted.add(prNum);
      result.push({
        number: pr.number,
        headRefName: pr.headRefName,
        baseRefName: pr.baseRefName,
        state: (pr.state || "OPEN").trim().toUpperCase(),
        stackId,
        parentPrNumber: parentMap.get(prNum) ?? null,
        childPrNumbers: childrenMap.get(prNum) ?? [],
        stackOrder: index + 1,
        stackTotal,
      });
    });
  }

  for (const pr of sorted) {
    if (emitted.has(pr.number)) {
      continue;
    }
    result.push({
      number: pr.number,
      headRefName: pr.headRefName,
      baseRefName: pr.baseRefName,
      state: (pr.state || "OPEN").trim().toUpperCase(),
      stackId: `stack-${pr.number}`,
      parentPrNumber: null,
      childPrNumbers: [],
      stackOrder: 1,
      stackTotal: 1,
    });
  }

  return result;
}

export async function computePatchId(
  repoOrWorktreePath: string,
  baseRef: string,
  headRef = "HEAD"
): Promise<string | null> {
  if (DEMO_MODE) {
    return null;
  }
  try {
    const diffProc = Bun.spawn(
      ["git", "-C", repoOrWorktreePath, "diff", `${baseRef}...${headRef}`],
      {
        stdin: "ignore",
        stdout: "pipe",
        stderr: "ignore",
      }
    );

    const patchProc = Bun.spawn(["git", "patch-id", "--stable"], {
      cwd: repoOrWorktreePath,
      stdin: diffProc.stdout,
      stdout: "pipe",
      stderr: "ignore",
    });

    const [patchStdout, diffExit, patchExit] = await Promise.all([
      new Response(patchProc.stdout).text(),
      diffProc.exited,
      patchProc.exited,
    ]);

    if (diffExit !== 0 || patchExit !== 0) {
      return null;
    }

    const firstLine = patchStdout
      .split(/\r?\n/)
      .map((line) => line.trim())
      .find((line) => line.length > 0);
    if (!firstLine) {
      return null;
    }
    const patchId = firstLine.split(/\s+/)[0]?.trim() || "";
    return patchId.length > 0 ? patchId : null;
  } catch {
    return null;
  }
}

async function resolveBaseRef(worktreePath: string, baseRef: string): Promise<string> {
  const trimmed = requireBaseRef(baseRef, "resolveBaseRef");
  if (!trimmed.startsWith("origin/")) {
    const remoteCandidate = `origin/${trimmed}`;
    const remoteCheck = await runCommand(
      ["git", "-C", worktreePath, "rev-parse", "--verify", "--quiet", remoteCandidate],
      { timeoutMs: 10000 }
    );
    if (remoteCheck.exitCode === 0) {
      return remoteCandidate;
    }
  }
  return trimmed;
}

function parseMergeTreeConflicts(stdout: string): string[] {
  const lines = stdout.split(/\r?\n/);
  const files = new Set<string>();

  if (lines.length > 1) {
    for (let i = 1; i < lines.length; i++) {
      const line = lines[i];
      if (line.trim().length === 0) {
        break;
      }
      const tabIndex = line.indexOf("\t");
      if (tabIndex !== -1) {
        const candidate = line.slice(tabIndex + 1).trim();
        if (candidate) {
          files.add(candidate);
        }
      } else if (!line.startsWith("CONFLICT ") && !line.startsWith("Auto-merging ")) {
        files.add(line.trim());
      }
    }
  }

  for (const line of lines) {
    const match = line.match(/CONFLICT\s*\([^)]*\):\s+.*?\bin\s+(.+)$/);
    if (match && match[1]) {
      files.add(match[1].trim());
    }
  }

  return Array.from(files).sort();
}

function parseNameOnlyList(stdout: string): string[] {
  return stdout
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line.length > 0);
}

export async function evaluatePreMergeRebase(
  worktreePath: string,
  baseRef: string,
  rebaseAttempts: number,
  options: PreMergeRebaseOptions = {}
): Promise<PreMergeRebaseAssessment> {
  const requestedBaseRef = requireBaseRef(baseRef, "evaluatePreMergeRebase");
  const skipResult = (
    resolvedBaseRef: string,
    reason: string,
    details: { baseAdvanced?: boolean; commitsBehind?: number; mergeTreeClean?: boolean } = {}
  ): PreMergeRebaseAssessment => ({
    recommendation: "skip_rebase",
    baseRef: resolvedBaseRef,
    rebaseAttempts,
    baseAdvanced: details.baseAdvanced ?? false,
    commitsBehind: details.commitsBehind ?? 0,
    mergeTreeClean: details.mergeTreeClean ?? (options.knownMergeTreeClean ?? true),
    conflictFiles: [],
    lockfileOnlyConflicts: false,
    overlappingFiles: [],
    prChangedFiles: [],
    baseChangedFiles: [],
    reason,
  });

  if (options.mergeMethod && options.mergeMethod !== "rebase") {
    return skipResult(
      requestedBaseRef,
      `Merge method is ${options.mergeMethod}; skipping local pre-merge rebase`
    );
  }

  if (options.pushFixes === false) {
    return skipResult(
      requestedBaseRef,
      "Local fix push is disabled; skipping local pre-merge rebase"
    );
  }

  if (options.isCrossRepository) {
    return skipResult(
      requestedBaseRef,
      "PR originates from a fork repository; skipping local pre-merge rebase"
    );
  }

  if (options.worktreeBusy) {
    return skipResult(requestedBaseRef, `${options.worktreeBusy}; skipping local pre-merge rebase`);
  }

  const remoteHeadSha = options.remoteHeadSha?.trim() || null;
  if (remoteHeadSha) {
    const localHeadRes = await runCommand(["git", "-C", worktreePath, "rev-parse", "HEAD"], {
      timeoutMs: 10000,
    });
    const localHeadSha = localHeadRes.exitCode === 0 ? localHeadRes.stdout.trim() : "";
    if (localHeadSha && localHeadSha === remoteHeadSha) {
      return skipResult(
        requestedBaseRef,
        `Local HEAD matches remote PR head (${remoteHeadSha.slice(0, 7)}); no unpushed commits to rebase`
      );
    }
    const unpushedRes = await runCommand(
      ["git", "-C", worktreePath, "rev-list", "--count", "--first-parent", `${remoteHeadSha}..HEAD`],
      { timeoutMs: 15000 }
    );
    const unpushedCount =
      unpushedRes.exitCode === 0 ? Number.parseInt(unpushedRes.stdout.trim() || "0", 10) || 0 : 0;
    if (unpushedRes.exitCode !== 0 || unpushedCount <= 0) {
      return skipResult(
        requestedBaseRef,
        `Local HEAD has no unpushed commits ahead of remote PR head (${remoteHeadSha.slice(0, 7)}); skipping local pre-merge rebase`
      );
    }
    const containsRes = await runCommand(
      ["git", "-C", worktreePath, "merge-base", "--is-ancestor", remoteHeadSha, "HEAD"],
      { timeoutMs: 15000 }
    );
    if (containsRes.exitCode !== 0) {
      return skipResult(
        requestedBaseRef,
        `Local HEAD does not contain the PR head on GitHub (${remoteHeadSha.slice(0, 7)}); skipping local pre-merge rebase so a push cannot drop commits that are only on GitHub`
      );
    }
  }

  await runCommand(["git", "-C", worktreePath, "fetch", "origin"], {
    timeoutMs: 60000,
  });

  const resolvedBaseRef = await resolveBaseRef(worktreePath, baseRef);

  if (await hasMergeCommits(worktreePath, resolvedBaseRef)) {
    return skipResult(
      resolvedBaseRef,
      `Branch contains merge commits relative to ${resolvedBaseRef}; skipping linear pre-merge rebase`
    );
  }

  const mergeBaseRes = await runCommand(
    ["git", "-C", worktreePath, "merge-base", "HEAD", resolvedBaseRef],
    { timeoutMs: 15000 }
  );
  if (mergeBaseRes.exitCode !== 0 || !mergeBaseRes.stdout.trim()) {
    return {
      recommendation: rebaseAttempts >= 2 ? "halt_max_rebases" : "conflict_rebase",
      baseRef: resolvedBaseRef,
      rebaseAttempts,
      baseAdvanced: true,
      commitsBehind: 0,
      mergeTreeClean: false,
      conflictFiles: [],
      lockfileOnlyConflicts: false,
      overlappingFiles: [],
      prChangedFiles: [],
      baseChangedFiles: [],
      reason: `Could not compute merge-base against ${resolvedBaseRef}`,
    };
  }

  const mergeBase = mergeBaseRes.stdout.trim();
  const behindRes = await runCommand(
    ["git", "-C", worktreePath, "rev-list", "--count", `${mergeBase}..${resolvedBaseRef}`],
    { timeoutMs: 15000 }
  );
  const commitsBehind =
    behindRes.exitCode === 0 ? Number.parseInt(behindRes.stdout.trim() || "0", 10) || 0 : 0;
  const baseAdvanced = commitsBehind > 0;

  if (!baseAdvanced) {
    return {
      recommendation: "skip_rebase",
      baseRef: resolvedBaseRef,
      rebaseAttempts,
      baseAdvanced: false,
      commitsBehind: 0,
      mergeTreeClean: true,
      conflictFiles: [],
      lockfileOnlyConflicts: false,
      overlappingFiles: [],
      prChangedFiles: [],
      baseChangedFiles: [],
      reason: `${resolvedBaseRef} has not advanced past merge-base`,
    };
  }

  const [prFilesRes, baseFilesRes, mergeTreeRes] = await Promise.all([
    runCommand(["git", "-C", worktreePath, "diff", "--name-only", `${mergeBase}..HEAD`], {
      timeoutMs: 15000,
    }),
    runCommand(
      ["git", "-C", worktreePath, "diff", "--name-only", `${mergeBase}..${resolvedBaseRef}`],
      { timeoutMs: 15000 }
    ),
    runCommand(
      ["git", "-C", worktreePath, "merge-tree", "--write-tree", "--name-only", resolvedBaseRef, "HEAD"],
      { timeoutMs: 20000 }
    ),
  ]);

  const prChangedFiles = prFilesRes.exitCode === 0 ? parseNameOnlyList(prFilesRes.stdout) : [];
  const baseChangedFiles =
    baseFilesRes.exitCode === 0 ? parseNameOnlyList(baseFilesRes.stdout) : [];
  const baseChangedSet = new Set(baseChangedFiles);
  const overlappingFiles = prChangedFiles.filter((file) => baseChangedSet.has(file)).sort();

  const mergeTreeClean = mergeTreeRes.exitCode === 0;
  const conflictFiles = mergeTreeClean ? [] : parseMergeTreeConflicts(mergeTreeRes.stdout);
  const lockfileOnlyConflicts =
    conflictFiles.length > 0 &&
    conflictFiles.every((file) => LOCKFILE_BASENAMES.has(basename(file)));

  if (mergeTreeClean && overlappingFiles.length === 0) {
    return {
      recommendation: "skip_rebase",
      baseRef: resolvedBaseRef,
      rebaseAttempts,
      baseAdvanced: true,
      commitsBehind,
      mergeTreeClean: true,
      conflictFiles: [],
      lockfileOnlyConflicts: false,
      overlappingFiles: [],
      prChangedFiles,
      baseChangedFiles,
      reason: `${resolvedBaseRef} advanced by ${commitsBehind} commit(s) on unrelated files; merge-tree is clean`,
    };
  }

  if (rebaseAttempts >= 2) {
    return {
      recommendation: "halt_max_rebases",
      baseRef: resolvedBaseRef,
      rebaseAttempts,
      baseAdvanced: true,
      commitsBehind,
      mergeTreeClean,
      conflictFiles,
      lockfileOnlyConflicts,
      overlappingFiles,
      prChangedFiles,
      baseChangedFiles,
      reason: `Halting rebase after ${rebaseAttempts} attempt(s) to avoid churn`,
    };
  }

  if (!mergeTreeClean && lockfileOnlyConflicts) {
    return {
      recommendation: "lockfile_rebase",
      baseRef: resolvedBaseRef,
      rebaseAttempts,
      baseAdvanced: true,
      commitsBehind,
      mergeTreeClean: false,
      conflictFiles,
      lockfileOnlyConflicts: true,
      overlappingFiles,
      prChangedFiles,
      baseChangedFiles,
      reason: `Only lockfile conflict(s) detected: ${conflictFiles.join(", ")}`,
    };
  }

  if (!mergeTreeClean) {
    return {
      recommendation: "conflict_rebase",
      baseRef: resolvedBaseRef,
      rebaseAttempts,
      baseAdvanced: true,
      commitsBehind,
      mergeTreeClean: false,
      conflictFiles,
      lockfileOnlyConflicts: false,
      overlappingFiles,
      prChangedFiles,
      baseChangedFiles,
      reason:
        conflictFiles.length > 0
          ? `Merge conflicts detected in ${conflictFiles.length} file(s): ${conflictFiles.slice(0, 3).join(", ")}`
          : `Merge-tree detected conflicts against ${resolvedBaseRef}`,
    };
  }

  return {
    recommendation: "safe_rebase",
    baseRef: resolvedBaseRef,
    rebaseAttempts,
    baseAdvanced: true,
    commitsBehind,
    mergeTreeClean: true,
    conflictFiles: [],
    lockfileOnlyConflicts: false,
    overlappingFiles,
    prChangedFiles,
    baseChangedFiles,
    reason: `${resolvedBaseRef} touched ${overlappingFiles.length} overlapping file(s) with clean merge-tree`,
  };
}
