import { existsSync, mkdirSync, symlinkSync } from "node:fs";
import { join, resolve, sep } from "node:path";
import { runCommand } from "./exec";
import type { K9Config } from "./types";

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

export async function preparePRWorktree(config: K9Config, prNumber: number): Promise<WorktreeInfo> {
  mkdirSync(config.worktree_root, { recursive: true });
  const branchName = `k9/pr-${prNumber}`;
  const worktreePath = join(config.worktree_root, `pr-${prNumber}`);

  const fetchRes = await runCommand(
    ["git", "-C", config.repo_path, "fetch", "origin", `pull/${prNumber}/head`],
    { timeoutMs: 60000 }
  );
  if (fetchRes.exitCode !== 0) {
    throw new Error(`Failed to fetch PR #${prNumber}: ${fetchRes.stderr.trim()}`);
  }

  if (existsSync(worktreePath) && existsSync(join(worktreePath, ".git"))) {
    const resetRes = await runCommand(
      ["git", "-C", worktreePath, "checkout", "-B", branchName, "FETCH_HEAD"],
      { timeoutMs: 20000 }
    );
    if (resetRes.exitCode === 0) {
      linkSourcePackagesCache(config.repo_path, worktreePath);
      return { worktreePath, branchName };
    }
    await removeWorktree(config.repo_path, worktreePath, null);
  } else if (existsSync(worktreePath)) {
    await removeWorktree(config.repo_path, worktreePath, null);
  }

  const addRes = await runCommand(
    ["git", "-C", config.repo_path, "worktree", "add", "--force", "-B", branchName, worktreePath, "FETCH_HEAD"],
    { timeoutMs: 30000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to create worktree ${worktreePath}: ${addRes.stderr.trim()}`);
  }

  linkSourcePackagesCache(config.repo_path, worktreePath);
  return { worktreePath, branchName };
}

export async function prepareIssueWorktree(
  config: K9Config,
  issueNumber: number,
  options: { resetIfClean?: boolean } = {}
): Promise<WorktreeInfo> {
  mkdirSync(config.worktree_root, { recursive: true });
  const branchName = `k9/issue-${issueNumber}`;
  const worktreePath = join(config.worktree_root, `issue-${issueNumber}`);

  const fetchRes = await runCommand(["git", "-C", config.repo_path, "fetch", "origin", "main"], {
    timeoutMs: 60000,
  });
  if (fetchRes.exitCode !== 0) {
    throw new Error(`Failed to fetch origin/main: ${fetchRes.stderr.trim()}`);
  }

  if (existsSync(worktreePath) && existsSync(join(worktreePath, ".git"))) {
    if (options.resetIfClean) {
      const [aheadRes, statusRes] = await Promise.all([
        runCommand(["git", "-C", worktreePath, "rev-list", "--count", "origin/main..HEAD"], {
          timeoutMs: 15000,
        }),
        runCommand(["git", "-C", worktreePath, "status", "--porcelain"], {
          timeoutMs: 15000,
        }),
      ]);
      const aheadCount = aheadRes.exitCode === 0 ? Number(aheadRes.stdout.trim() || "0") : 1;
      const isClean = statusRes.exitCode === 0 && statusRes.stdout.trim().length === 0;
      if (aheadCount === 0 && isClean) {
        await runCommand(["git", "-C", worktreePath, "checkout", "-B", branchName, "origin/main"], {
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
    ["git", "-C", config.repo_path, "worktree", "add", "--force", "-B", branchName, worktreePath, "origin/main"],
    { timeoutMs: 30000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to create worktree ${worktreePath}: ${addRes.stderr.trim()}`);
  }

  linkSourcePackagesCache(config.repo_path, worktreePath);
  return { worktreePath, branchName };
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
  if (branchName && branchName.startsWith("k9/")) {
    await runCommand(["git", "-C", repoPath, "branch", "-D", branchName], { timeoutMs: 15000 });
  }
}

export async function fetchOriginMain(repoPath: string): Promise<boolean> {
  const res = await runCommand(["git", "-C", repoPath, "fetch", "origin", "main"], {
    timeoutMs: 45000,
  });
  return res.exitCode === 0;
}

export async function checkWorktreeMergeability(
  worktreePath: string
): Promise<{ clean: boolean; conflictFiles: string[] }> {
  const res = await runCommand(
    ["git", "-C", worktreePath, "merge-tree", "--write-tree", "origin/main", "HEAD"],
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
