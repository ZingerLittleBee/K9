import { runCommand } from "./exec";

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
}

export interface GitHubIssue {
  number: number;
  title: string;
  body: string;
  url: string;
  state: string;
  author: { login: string };
  labels: Array<{ name: string }>;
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

export async function listOpenPRs(repo: string, limit = 20): Promise<GitHubPR[]> {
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
      "number,title,body,url,state,isDraft,author,headRefOid,headRefName,baseRefName",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr list failed: ${res.stderr.trim()}`);
  }
  return JSON.parse(res.stdout || "[]") as GitHubPR[];
}

export async function listOpenIssues(repo: string, limit = 20): Promise<GitHubIssue[]> {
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
      "number,title,body,url,state,author,labels",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh issue list failed: ${res.stderr.trim()}`);
  }
  return JSON.parse(res.stdout || "[]") as GitHubIssue[];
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
      "number,title,body,url,state,isDraft,author,headRefOid,headRefName,baseRefName",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh pr view #${number} failed: ${res.stderr.trim()}`);
  }
  return JSON.parse(res.stdout) as GitHubPR;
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
      "number,title,body,url,state,author,labels",
    ],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh issue view #${number} failed: ${res.stderr.trim()}`);
  }
  return JSON.parse(res.stdout) as GitHubIssue;
}

export async function getPRDiff(repo: string, number: number): Promise<string> {
  const res = await runCommand(["gh", "pr", "diff", String(number), "--repo", repo], {
    timeoutMs: 25000,
  });
  if (res.exitCode !== 0) {
    throw new Error(`gh pr diff #${number} failed: ${res.stderr.trim()}`);
  }
  return res.stdout;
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

export async function getItemState(repo: string, type: "pr" | "issue", number: number): Promise<string> {
  const res = await runCommand(
    ["gh", type, "view", String(number), "--repo", repo, "--json", "state", "--jq", ".state"],
    { timeoutMs: 15000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh ${type} view #${number} state failed: ${res.stderr.trim()}`);
  }
  return res.stdout.trim();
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

export async function postComment(repo: string, type: "pr" | "issue", number: number, body: string): Promise<void> {
  const res = await runCommand(
    ["gh", type, "comment", String(number), "--repo", repo, "--body", body],
    { timeoutMs: 20000 }
  );
  if (res.exitCode !== 0) {
    throw new Error(`gh ${type} comment #${number} failed: ${res.stderr.trim()}`);
  }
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
