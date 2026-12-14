import { existsSync, mkdirSync, realpathSync, symlinkSync } from "node:fs";
import { join, resolve, sep } from "node:path";
import { runCommand } from "./exec";
import type { RepoScopedConfig } from "./types";

export interface WorktreeInfo {
  worktreePath: string;
  branchName: string;
}

function linkSourcePackagesCache(repoPath: string, worktreePath: string): void {
  const sourceCache = join(repoPath, ".ci", "source-packages");
  if (!existsSync(sourceCache)) {
    return;
  }
  const targetCiDir = join(worktreePath, ".ci");
  const targetCache = join(targetCiDir, "source-packages");
  if (existsSync(targetCache)) {
    return;
  }
  try {
    mkdirSync(targetCiDir, { recursive: true });
    symlinkSync(sourceCache, targetCache);
  } catch {}
}

export function isPathInsideWorktreeRoot(worktreeRoot: string, targetPath: string): boolean {
  const root = resolve(worktreeRoot);
  const resolved = resolve(targetPath);
  return resolved.startsWith(`${root}${sep}`);
}

export function isCommitSha(value: string): boolean {
  return /^[0-9a-f]{40}([0-9a-f]{24})?$/.test(value);
}

export async function fetchOriginCommit(
  repoPath: string,
  sha: string,
  timeoutMs = 60000
): Promise<{ ok: boolean; error: string }> {
  if (!isCommitSha(sha)) {
    return { ok: false, error: `"${sha}" is not a full commit SHA` };
  }
  const res = await runCommand(
    ["git", "-C", repoPath, "fetch", "--no-tags", "--no-write-fetch-head", "origin", sha],
    { timeoutMs }
  );
  return { ok: res.exitCode === 0, error: res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}` };
}

export async function fetchOriginHead(
  repoPath: string,
  branchName: string
): Promise<{ ok: true; sha: string } | { ok: false; error: string }> {
  const trackingRef = `refs/remotes/origin/${branchName}`;
  const fetchRes = await runCommand(
    [
      "git",
      "-C",
      repoPath,
      "fetch",
      "--no-tags",
      "--no-write-fetch-head",
      "origin",
      `+refs/heads/${branchName}:${trackingRef}`,
    ],
    { timeoutMs: 60000 }
  );
  if (fetchRes.exitCode !== 0) {
    return { ok: false, error: fetchRes.stderr.trim() || fetchRes.stdout.trim() || `exit ${fetchRes.exitCode}` };
  }
  const revRes = await runCommand(
    ["git", "-C", repoPath, "rev-parse", "--verify", "--quiet", `${trackingRef}^{commit}`],
    { timeoutMs: 10000 }
  );
  const sha = revRes.stdout.trim();
  if (revRes.exitCode !== 0 || !isCommitSha(sha)) {
    return { ok: false, error: `${trackingRef} is not a commit after the fetch` };
  }
  return { ok: true, sha };
}

function syncedRef(branchName: string): string {
  return `refs/k9/synced/${branchName}`;
}

export async function markWorktreeSynced(gitPath: string, branchName: string, commit: string): Promise<void> {
  await runCommand(["git", "-C", gitPath, "update-ref", syncedRef(branchName), commit], { timeoutMs: 10000 });
}

export async function preparePRWorktree(
  config: RepoScopedConfig,
  prNumber: number,
  headSha: string
): Promise<WorktreeInfo> {
  const sha = headSha.trim();
  if (!isCommitSha(sha)) {
    throw new Error(`PR #${prNumber} needs an exact commit to check out, got "${headSha}"`);
  }
  mkdirSync(config.worktree_root, { recursive: true });
  const branchName = `k9/pr-${prNumber}`;
  const worktreePath = join(config.worktree_root, `pr-${prNumber}`);

  const fetched = await fetchOriginCommit(config.repo_path, sha);
  if (!fetched.ok) {
    throw new Error(`Failed to fetch commit ${sha.slice(0, 7)} of PR #${prNumber}: ${fetched.error}`);
  }

  if (existsSync(worktreePath) && existsSync(join(worktreePath, ".git"))) {
    const resetRes = await runCommand(
      ["git", "-C", worktreePath, "checkout", "-B", branchName, sha],
      { timeoutMs: 20000 }
    );
    if (resetRes.exitCode === 0) {
      await markWorktreeSynced(config.repo_path, branchName, sha);
      linkSourcePackagesCache(config.repo_path, worktreePath);
      return { worktreePath, branchName };
    }
    await removeWorktree(config.repo_path, worktreePath, null);
  } else if (existsSync(worktreePath)) {
    await removeWorktree(config.repo_path, worktreePath, null);
  }

  const addRes = await runCommand(
    ["git", "-C", config.repo_path, "worktree", "add", "--force", "-B", branchName, worktreePath, sha],
    { timeoutMs: 30000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to create worktree ${worktreePath}: ${addRes.stderr.trim()}`);
  }

  await markWorktreeSynced(config.repo_path, branchName, sha);
  linkSourcePackagesCache(config.repo_path, worktreePath);
  return { worktreePath, branchName };
}

export async function prepareIssueWorktree(
  config: RepoScopedConfig,
  issueNumber: number,
  options: { resetIfClean?: boolean; baseRef?: string } = {}
): Promise<WorktreeInfo> {
  mkdirSync(config.worktree_root, { recursive: true });
  const branchName = `k9/issue-${issueNumber}`;
  const worktreePath = join(config.worktree_root, `issue-${issueNumber}`);
  const baseRef = options.baseRef || `origin/${config.base_branch}`;
  const remoteBranch = baseRef.startsWith("origin/") ? baseRef.slice("origin/".length) : baseRef;

  const fetchRes = await runCommand(["git", "-C", config.repo_path, "fetch", "origin", remoteBranch], {
    timeoutMs: 60000,
  });
  if (fetchRes.exitCode !== 0) {
    throw new Error(`Failed to fetch ${baseRef}: ${fetchRes.stderr.trim()}`);
  }

  if (existsSync(worktreePath) && existsSync(join(worktreePath, ".git"))) {
    if (options.resetIfClean) {
      const [aheadRes, statusRes] = await Promise.all([
        runCommand(["git", "-C", worktreePath, "rev-list", "--count", `${baseRef}..HEAD`], {
          timeoutMs: 15000,
        }),
        runCommand(["git", "-C", worktreePath, "status", "--porcelain"], {
          timeoutMs: 15000,
        }),
      ]);
      const aheadCount = aheadRes.exitCode === 0 ? Number(aheadRes.stdout.trim() || "0") : 1;
      const isClean = statusRes.exitCode === 0 && statusRes.stdout.trim().length === 0;
      if (aheadCount === 0 && isClean) {
        await runCommand(["git", "-C", worktreePath, "checkout", "-B", branchName, baseRef], {
          timeoutMs: 20000,
        });
      }
    }
    linkSourcePackagesCache(config.repo_path, worktreePath);
    return { worktreePath, branchName };
  }
  if (existsSync(worktreePath)) {
    await removeWorktree(config.repo_path, worktreePath, null);
  }

  const addRes = await runCommand(
    ["git", "-C", config.repo_path, "worktree", "add", "--force", "-B", branchName, worktreePath, baseRef],
    { timeoutMs: 30000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to create worktree ${worktreePath}: ${addRes.stderr.trim()}`);
  }

  linkSourcePackagesCache(config.repo_path, worktreePath);
  return { worktreePath, branchName };
}

export async function prepareScratchWorktree(
  config: RepoScopedConfig,
  name: string,
  commit: string
): Promise<string> {
  mkdirSync(config.worktree_root, { recursive: true });
  const worktreePath = join(config.worktree_root, name);
  await removeWorktree(config.repo_path, worktreePath, null);
  const addRes = await runCommand(
    ["git", "-C", config.repo_path, "worktree", "add", "--force", "--detach", worktreePath, commit],
    { timeoutMs: 60000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to create scratch worktree ${worktreePath}: ${addRes.stderr.trim()}`);
  }
  linkSourcePackagesCache(config.repo_path, worktreePath);
  return worktreePath;
}

export async function removeWorktree(
  repoPath: string,
  worktreePath: string | null,
  branchName: string | null
): Promise<void> {
  if (worktreePath && existsSync(worktreePath)) {
    await runCommand(["git", "-C", repoPath, "worktree", "remove", "--force", worktreePath], {
      timeoutMs: 30000,
    });
  }
  await runCommand(["git", "-C", repoPath, "worktree", "prune"], { timeoutMs: 15000 });
  if (branchName) {
    await runCommand(["git", "-C", repoPath, "update-ref", "-d", syncedRef(branchName)], { timeoutMs: 10000 });
  }
  if (branchName && branchName.startsWith("k9/")) {
    await runCommand(["git", "-C", repoPath, "branch", "-D", branchName], { timeoutMs: 15000 });
  }
}

export async function fetchOriginBranch(repoPath: string, branchName: string): Promise<boolean> {
  const cleanBranch = branchName.startsWith("origin/") ? branchName.slice("origin/".length) : branchName;
  const res = await runCommand(["git", "-C", repoPath, "fetch", "origin", cleanBranch], {
    timeoutMs: 45000,
  });
  return res.exitCode === 0;
}

export function requireBaseRef(baseRef: string, where: string): string {
  const trimmed = typeof baseRef === "string" ? baseRef.trim() : "";
  if (!trimmed) {
    throw new Error(`${where} requires a base ref`);
  }
  return trimmed;
}

export async function checkWorktreeMergeability(
  worktreePath: string,
  baseRef: string
): Promise<{ clean: boolean; conflictFiles: string[] }> {
  const base = requireBaseRef(baseRef, "checkWorktreeMergeability");
  const res = await runCommand(
    ["git", "-C", worktreePath, "merge-tree", "--write-tree", base, "HEAD"],
    { timeoutMs: 20000 }
  );
  if (res.exitCode === 0) {
    return { clean: true, conflictFiles: [] };
  }
  if (res.exitCode === 1) {
    const seen = new Set<string>();
    const conflictFiles: string[] = [];
    const lines = `${res.stdout}\n${res.stderr}`.split("\n");
    for (const line of lines) {
      const stageMatch = line.match(/^\d{6}\s+[0-9a-f]+\s+[123]\t(.+)$/);
      if (stageMatch && stageMatch[1]) {
        const filePath = stageMatch[1].trim();
        if (filePath && !seen.has(filePath)) {
          seen.add(filePath);
          conflictFiles.push(filePath);
        }
        continue;
      }
      const conflictMatch = line.match(/^CONFLICT\s+\([^)]+\):\s+Merge conflict in\s+(.+)$/);
      if (conflictMatch && conflictMatch[1]) {
        const filePath = conflictMatch[1].trim();
        if (filePath && !seen.has(filePath)) {
          seen.add(filePath);
          conflictFiles.push(filePath);
        }
      }
    }
    return { clean: false, conflictFiles };
  }
  throw new Error(
    `git merge-tree failed in ${worktreePath} (exit ${res.exitCode}): ${res.stderr.trim() || res.stdout.trim()}`
  );
}

export async function hasMergeCommits(
  worktreePath: string,
  baseRef: string
): Promise<boolean> {
  const base = requireBaseRef(baseRef, "hasMergeCommits");
  const res = await runCommand(
    ["git", "-C", worktreePath, "rev-list", "--merges", "--count", `${base}..HEAD`],
    { timeoutMs: 15000 }
  );
  if (res.exitCode !== 0) {
    return false;
  }
  return (Number.parseInt(res.stdout.trim() || "0", 10) || 0) > 0;
}

export async function readRemoteBranchTip(
  repoPath: string,
  branchName: string
): Promise<{ ok: true; sha: string | null } | { ok: false; error: string }> {
  const ref = `refs/heads/${branchName}`;
  const res = await runCommand(["git", "-C", repoPath, "ls-remote", "--exit-code", "origin", ref], {
    timeoutMs: 30000,
  });
  if (res.exitCode === 2) {
    return { ok: true, sha: null };
  }
  if (res.exitCode !== 0) {
    return { ok: false, error: res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}` };
  }
  const line = res.stdout
    .split("\n")
    .map((entry) => entry.trim().split(/\s+/))
    .find((parts) => parts[1] === ref);
  if (!line) {
    return { ok: true, sha: null };
  }
  if (!isCommitSha(line[0])) {
    return { ok: false, error: `git ls-remote returned "${line[0]}" for ${ref}` };
  }
  return { ok: true, sha: line[0] };
}

export async function isAncestorCommit(gitPath: string, ancestor: string, descendant: string): Promise<boolean | null> {
  const res = await runCommand(["git", "-C", gitPath, "merge-base", "--is-ancestor", ancestor, descendant], {
    timeoutMs: 15000,
  });
  return res.exitCode === 0 ? true : res.exitCode === 1 ? false : null;
}

export async function hasCommitObject(gitPath: string, sha: string): Promise<boolean> {
  const res = await runCommand(["git", "-C", gitPath, "cat-file", "-e", `${sha}^{commit}`], { timeoutMs: 10000 });
  return res.exitCode === 0;
}

async function rebaseDropBoundary(worktreePath: string, base: string, dropUpTo: string): Promise<string | null> {
  if (!(await hasCommitObject(worktreePath, dropUpTo))) {
    await fetchOriginCommit(worktreePath, dropUpTo);
    if (!(await hasCommitObject(worktreePath, dropUpTo))) {
      return null;
    }
  }
  const mergeBaseRes = await runCommand(["git", "-C", worktreePath, "merge-base", "HEAD", base], {
    timeoutMs: 15000,
  });
  const mergeBase = mergeBaseRes.stdout.trim();
  if (mergeBaseRes.exitCode !== 0 || !mergeBase) {
    return null;
  }
  return (await isAncestorCommit(worktreePath, mergeBase, dropUpTo)) === true ? dropUpTo : null;
}

export async function rebaseWorktreeOnto(
  worktreePath: string,
  baseRef: string,
  dropUpTo: string | null = null
): Promise<{ ok: boolean; conflicting: boolean; headSha: string | null; dropped: string | null; error?: string }> {
  const base = requireBaseRef(baseRef, "rebaseWorktreeOnto");
  const remoteBranch = base.startsWith("origin/") ? base.slice("origin/".length) : base;
  await fetchOriginBranch(worktreePath, remoteBranch);

  const dropped = dropUpTo ? await rebaseDropBoundary(worktreePath, base, dropUpTo) : null;
  const rebaseRes = await runCommand(
    dropped
      ? ["git", "-C", worktreePath, "rebase", "--onto", base, dropped]
      : ["git", "-C", worktreePath, "rebase", base],
    { timeoutMs: 60000 }
  );
  if (rebaseRes.exitCode !== 0) {
    await runCommand(["git", "-C", worktreePath, "rebase", "--abort"], { timeoutMs: 15000 });
    const detail = rebaseRes.stderr.trim() || rebaseRes.stdout.trim() || `exit ${rebaseRes.exitCode}`;
    const conflicting = /CONFLICT|could not apply|merge conflict/i.test(detail);
    return { ok: false, conflicting, headSha: null, dropped, error: detail };
  }

  const shaRes = await runCommand(["git", "-C", worktreePath, "rev-parse", "HEAD"], { timeoutMs: 10000 });
  const headSha = shaRes.exitCode === 0 ? shaRes.stdout.trim() : null;
  return { ok: true, conflicting: false, headSha, dropped };
}

type MoveWorktreeResult =
  | { ok: true }
  | {
      ok: false;
      reason: "missing_head" | "dirty" | "local_commits" | "checkout_failed";
      localCommits: number;
      error: string;
    };

async function wasGitHubHead(gitPath: string, remoteBranch: string, sha: string): Promise<boolean> {
  const res = await runCommand(
    ["git", "-C", gitPath, "reflog", "show", "--format=%H", `refs/remotes/origin/${remoteBranch}`, "--"],
    { timeoutMs: 15000 }
  );
  return res.exitCode === 0 && res.stdout.split("\n").some((line) => line.trim() === sha);
}

export async function moveWorktreeToHead(
  worktreePath: string,
  branchName: string,
  headSha: string,
  github: { remoteBranch: string; knownHeads: Array<string | null> }
): Promise<MoveWorktreeResult> {
  const detailOf = (res: { exitCode: number; stdout: string; stderr: string }): string =>
    res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`;
  const objectRes = await runCommand(["git", "-C", worktreePath, "cat-file", "-e", `${headSha}^{commit}`], {
    timeoutMs: 10000,
  });
  if (objectRes.exitCode !== 0) {
    return { ok: false, reason: "missing_head", localCommits: 0, error: detailOf(objectRes) };
  }
  const statusRes = await runCommand(["git", "-C", worktreePath, "status", "--porcelain", "--untracked-files=no"], {
    timeoutMs: 15000,
  });
  if (statusRes.exitCode !== 0 || statusRes.stdout.trim()) {
    return { ok: false, reason: "dirty", localCommits: 0, error: detailOf(statusRes) };
  }
  const markerRes = await runCommand(
    ["git", "-C", worktreePath, "rev-parse", "--verify", "--quiet", `${syncedRef(branchName)}^{commit}`],
    { timeoutMs: 10000 }
  );
  let marker = markerRes.exitCode === 0 ? markerRes.stdout.trim() : "";
  if (!marker) {
    const headRes = await runCommand(["git", "-C", worktreePath, "rev-parse", "HEAD"], { timeoutMs: 10000 });
    const worktreeHead = headRes.exitCode === 0 ? headRes.stdout.trim() : "";
    const syncedAtHead =
      isCommitSha(worktreeHead) &&
      (github.knownHeads.includes(worktreeHead) ||
        (await wasGitHubHead(worktreePath, github.remoteBranch, worktreeHead)));
    if (syncedAtHead) {
      await markWorktreeSynced(worktreePath, branchName, worktreeHead);
      marker = worktreeHead;
    }
  }
  const countRes = await runCommand(
    marker
      ? ["git", "-C", worktreePath, "rev-list", "--count", "HEAD", "--not", headSha, marker]
      : ["git", "-C", worktreePath, "rev-list", "--count", "--right-only", "--cherry-pick", `${headSha}...HEAD`],
    { timeoutMs: 20000 }
  );
  const localCommits = countRes.exitCode === 0 ? Number.parseInt(countRes.stdout.trim() || "0", 10) || 0 : 0;
  if (countRes.exitCode !== 0 || localCommits > 0) {
    return { ok: false, reason: "local_commits", localCommits, error: detailOf(countRes) };
  }
  const checkoutRes = await runCommand(["git", "-C", worktreePath, "checkout", "-B", branchName, headSha], {
    timeoutMs: 20000,
  });
  if (checkoutRes.exitCode !== 0) {
    return { ok: false, reason: "checkout_failed", localCommits: 0, error: detailOf(checkoutRes) };
  }
  await markWorktreeSynced(worktreePath, branchName, headSha);
  return { ok: true };
}

export async function pushWorktreeWithLease(
  worktreePath: string,
  remoteBranch: string,
  expectedSha: string
): Promise<{ ok: boolean; headSha: string | null; error?: string }> {
  const pushRes = await runCommand(
    [
      "git",
      "-C",
      worktreePath,
      "push",
      `--force-with-lease=refs/heads/${remoteBranch}:${expectedSha}`,
      "origin",
      `HEAD:refs/heads/${remoteBranch}`,
    ],
    { timeoutMs: 45000 }
  );
  if (pushRes.exitCode !== 0) {
    const detail = pushRes.stderr.trim() || pushRes.stdout.trim() || `exit ${pushRes.exitCode}`;
    return { ok: false, headSha: null, error: detail };
  }
  const shaRes = await runCommand(["git", "-C", worktreePath, "rev-parse", "HEAD"], { timeoutMs: 10000 });
  const headSha = shaRes.exitCode === 0 ? shaRes.stdout.trim() : null;
  return { ok: true, headSha };
}

export interface LocalBranchInspection {
  branchName: string;
  worktreePath: string;
  attachedExisting: boolean;
  headSha: string | null;
  aheadCount: number;
  subject: string;
}

function sameFilePath(a: string, b: string): boolean {
  const canonical = (path: string): string => {
    try {
      return realpathSync(path);
    } catch {
      return resolve(path);
    }
  };
  return canonical(a) === canonical(b);
}

export function slugifyBranchName(branchName: string): string {
  return branchName
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 48) || "branch";
}

export async function inspectLocalBranch(
  config: RepoScopedConfig,
  branchName: string
): Promise<LocalBranchInspection> {
  const cleanBranch = branchName.trim();
  if (!cleanBranch) {
    throw new Error("Local branch name is required");
  }

  const verifyRes = await runCommand(
    ["git", "-C", config.repo_path, "rev-parse", "--verify", `refs/heads/${cleanBranch}`],
    { timeoutMs: 15000 }
  );
  if (verifyRes.exitCode !== 0) {
    throw new Error(`Local branch "${cleanBranch}" does not exist in ${config.repo_path}`);
  }
  const headSha = verifyRes.stdout.trim() || null;

  const slug = slugifyBranchName(cleanBranch);
  const defaultWorktreePath = join(config.worktree_root, `local-${slug}`);
  const listRes = await runCommand(["git", "-C", config.repo_path, "worktree", "list", "--porcelain"], {
    timeoutMs: 15000,
  });
  let existingWorktreePath: string | null = null;
  let defaultPathOccupant: string | null = null;
  if (listRes.exitCode === 0) {
    const blocks = listRes.stdout.split("\n\n");
    for (const block of blocks) {
      let wtPath = "";
      let wtBranch = "";
      for (const line of block.split("\n")) {
        if (line.startsWith("worktree ")) {
          wtPath = line.slice("worktree ".length).trim();
        } else if (line.startsWith("branch refs/heads/")) {
          wtBranch = line.slice("branch refs/heads/".length).trim();
        }
      }
      if (wtPath && wtBranch === cleanBranch && !existingWorktreePath) {
        existingWorktreePath = wtPath;
      }
      if (wtPath && sameFilePath(wtPath, defaultWorktreePath)) {
        defaultPathOccupant = wtBranch || "a detached HEAD";
      }
    }
  }

  let worktreePath = existingWorktreePath || defaultWorktreePath;
  let attachedExisting = Boolean(existingWorktreePath);

  if (!existingWorktreePath) {
    if (defaultPathOccupant) {
      throw new Error(`Worktree ${defaultWorktreePath} holds ${defaultPathOccupant}, not ${cleanBranch}`);
    }
    mkdirSync(config.worktree_root, { recursive: true });
    if (existsSync(worktreePath)) {
      await removeWorktree(config.repo_path, worktreePath, null);
    }
    const addRes = await runCommand(
      ["git", "-C", config.repo_path, "worktree", "add", worktreePath, cleanBranch],
      { timeoutMs: 30000 }
    );
    if (addRes.exitCode !== 0) {
      throw new Error(`Failed to attach worktree for branch ${cleanBranch}: ${addRes.stderr.trim()}`);
    }
    linkSourcePackagesCache(config.repo_path, worktreePath);
  } else {
    linkSourcePackagesCache(config.repo_path, worktreePath);
  }

  await fetchOriginBranch(config.repo_path, config.base_branch);
  const [aheadRes, subjectRes] = await Promise.all([
    runCommand(["git", "-C", worktreePath, "rev-list", "--count", `origin/${config.base_branch}..HEAD`], { timeoutMs: 15000 }),
    runCommand(["git", "-C", worktreePath, "log", "-1", "--pretty=format:%s"], { timeoutMs: 10000 }),
  ]);
  const aheadCount = aheadRes.exitCode === 0 ? Number(aheadRes.stdout.trim() || "0") : 0;
  const subject = subjectRes.exitCode === 0 && subjectRes.stdout.trim() ? subjectRes.stdout.trim() : cleanBranch;

  return {
    branchName: cleanBranch,
    worktreePath,
    attachedExisting,
    headSha,
    aheadCount,
    subject,
  };
}
