import { existsSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { runCommand } from "./exec";
import type { K9Config } from "./types";

export interface WorktreeInfo {
  worktreePath: string;
  branchName: string;
}

export async function preparePRWorktree(config: K9Config, prNumber: number): Promise<WorktreeInfo> {
  mkdirSync(config.worktree_root, { recursive: true });
  const branchName = `k9/pr-${prNumber}`;
  const worktreePath = join(config.worktree_root, `pr-${prNumber}`);

  const fetchRes = await runCommand(
    ["git", "-C", config.repo_path, "fetch", "origin", `pull/${prNumber}/head:${branchName}`, "--force"],
    { timeoutMs: 60000 }
  );
  if (fetchRes.exitCode !== 0) {
    throw new Error(`Failed to fetch PR #${prNumber}: ${fetchRes.stderr.trim()}`);
  }

  if (existsSync(worktreePath)) {
    const resetRes = await runCommand(
      ["git", "-C", worktreePath, "checkout", "-B", branchName, "FETCH_HEAD"],
      { timeoutMs: 20000 }
    );
    if (resetRes.exitCode !== 0) {
      await removeWorktree(config.repo_path, worktreePath, null);
    } else {
      return { worktreePath, branchName };
    }
  }

  const addRes = await runCommand(
    ["git", "-C", config.repo_path, "worktree", "add", "--force", worktreePath, branchName],
    { timeoutMs: 30000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to create worktree ${worktreePath}: ${addRes.stderr.trim()}`);
  }

  return { worktreePath, branchName };
}

export async function prepareIssueWorktree(config: K9Config, issueNumber: number): Promise<WorktreeInfo> {
  mkdirSync(config.worktree_root, { recursive: true });
  const branchName = `k9/issue-${issueNumber}`;
  const worktreePath = join(config.worktree_root, `issue-${issueNumber}`);

  const fetchRes = await runCommand(["git", "-C", config.repo_path, "fetch", "origin", "main"], {
    timeoutMs: 60000,
  });
  if (fetchRes.exitCode !== 0) {
    throw new Error(`Failed to fetch origin/main: ${fetchRes.stderr.trim()}`);
  }

  if (existsSync(worktreePath)) {
    return { worktreePath, branchName };
  }

  const addRes = await runCommand(
    ["git", "-C", config.repo_path, "worktree", "add", "-B", branchName, worktreePath, "origin/main"],
    { timeoutMs: 30000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to create worktree ${worktreePath}: ${addRes.stderr.trim()}`);
  }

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
