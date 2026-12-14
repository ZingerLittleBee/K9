import type { GitHubIssue, GitHubIssueComment } from "./github";

const COMMENT_CHAR_LIMIT = 3000;
const DISCUSSION_CHAR_LIMIT = 8000;

function commentTime(comment: GitHubIssueComment): number {
  const parsed = Date.parse(comment.createdAt || "");
  return Number.isFinite(parsed) ? parsed : 0;
}

export function commentAuthor(comment: GitHubIssueComment): string {
  return comment.author?.login?.trim() || "unknown";
}

export function visibleIssueComments(issue: Pick<GitHubIssue, "comments">): GitHubIssueComment[] {
  return (issue.comments || [])
    .filter((comment) => !comment.isMinimized && (comment.body || "").trim())
    .sort((a, b) => commentTime(a) - commentTime(b));
}

export function newIssueComments(
  issue: Pick<GitHubIssue, "comments">,
  since: string,
  selfAuthors: string[]
): GitHubIssueComment[] {
  const sinceTime = Date.parse(since);
  const self = new Set(selfAuthors.map((login) => login.toLowerCase()));
  return visibleIssueComments(issue).filter((comment) => {
    const login = commentAuthor(comment).toLowerCase();
    return (
      commentTime(comment) > (Number.isFinite(sinceTime) ? sinceTime : 0) &&
      !comment.viewerDidAuthor &&
      !self.has(login) &&
      !login.endsWith("[bot]")
    );
  });
}

export function latestCommentAt(comments: GitHubIssueComment[]): string | null {
  const latest = comments.reduce((max, comment) => Math.max(max, commentTime(comment)), 0);
  return latest > 0 ? new Date(latest).toISOString() : null;
}

function formatComment(comment: GitHubIssueComment): string {
  const body = (comment.body || "").trim();
  const clipped =
    body.length > COMMENT_CHAR_LIMIT ? `${body.slice(0, COMMENT_CHAR_LIMIT)}\n[comment truncated]` : body;
  return `**@${commentAuthor(comment)}** (${comment.createdAt || "unknown time"}):\n\n${clipped}`;
}

export function formatIssueComments(comments: GitHubIssueComment[], limit = DISCUSSION_CHAR_LIMIT): string {
  const blocks = comments.map(formatComment);
  const kept: string[] = [];
  let used = 0;
  for (let i = blocks.length - 1; i >= 0; i -= 1) {
    if (kept.length > 0 && used + blocks[i].length > limit) {
      break;
    }
    kept.unshift(blocks[i]);
    used += blocks[i].length;
  }
  const omitted = blocks.length - kept.length;
  return [omitted > 0 ? `(${omitted} earlier comment(s) omitted)` : "", ...kept]
    .filter(Boolean)
    .join("\n\n---\n\n");
}

export function issueDiscussionSection(issue: Pick<GitHubIssue, "comments">): string {
  const comments = visibleIssueComments(issue);
  if (comments.length === 0) {
    return "";
  }
  return `\n\n### Comments on the Issue (oldest first)\n\n${formatIssueComments(comments)}`;
}
