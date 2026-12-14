import type { GitHubComment } from "./github";

const COMMENT_CHAR_LIMIT = 3000;
const DISCUSSION_CHAR_LIMIT = 8000;

type Commented = { comments?: GitHubComment[] };

function commentTime(comment: GitHubComment): number {
  const parsed = Date.parse(comment.createdAt || "");
  return Number.isFinite(parsed) ? parsed : 0;
}

export function commentAuthor(comment: GitHubComment): string {
  return comment.author?.login?.trim() || "unknown";
}

export function visibleComments(item: Commented): GitHubComment[] {
  return (item.comments || [])
    .filter((comment) => !comment.isMinimized && (comment.body || "").trim())
    .sort((a, b) => commentTime(a) - commentTime(b));
}

export function newComments(item: Commented, since: string, selfAuthors: string[]): GitHubComment[] {
  const sinceTime = Date.parse(since);
  const self = new Set(selfAuthors.map((login) => login.toLowerCase()));
  return visibleComments(item).filter((comment) => {
    const login = commentAuthor(comment).toLowerCase();
    return (
      commentTime(comment) > (Number.isFinite(sinceTime) ? sinceTime : 0) &&
      !comment.viewerDidAuthor &&
      !comment.isBot &&
      !self.has(login) &&
      !login.endsWith("[bot]")
    );
  });
}

export function latestCommentAt(comments: GitHubComment[]): string | null {
  const latest = comments.reduce((max, comment) => Math.max(max, commentTime(comment)), 0);
  return latest > 0 ? new Date(latest).toISOString() : null;
}

function formatComment(comment: GitHubComment): string {
  const body = (comment.body || "").trim();
  const clipped =
    body.length > COMMENT_CHAR_LIMIT ? `${body.slice(0, COMMENT_CHAR_LIMIT)}\n[comment truncated]` : body;
  return `**@${commentAuthor(comment)}** (${comment.createdAt || "unknown time"}):\n\n${clipped}`;
}

export function formatComments(comments: GitHubComment[], limit = DISCUSSION_CHAR_LIMIT): string {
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

export function discussionSection(item: Commented, subject: "Issue" | "Pull Request"): string {
  const comments = visibleComments(item);
  if (comments.length === 0) {
    return "";
  }
  return `\n\n### Comments on the ${subject} (oldest first)\n\n${formatComments(comments)}`;
}
