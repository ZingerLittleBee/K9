import type { K9Database } from "./db";
import { fetchItemActivity, readIssueState, type GitHubActivityItem } from "./github";
import type {
  CommentActivityEntry,
  CommentFeedEntry,
  CommentFeedResponse,
  CommentK9Reason,
  CommentK9State,
  CommentPending,
  RunRecord,
  TaskCommentsResponse,
  TaskRecord,
} from "./types";

const BODY_CHAR_LIMIT = 1500;
const STORED_ENTRY_LIMIT = 30;

type LogFn = (message: string) => void;

type ActivitySource = {
  task: TaskRecord;
  number: number;
  label: string | null;
  updatedAt: string | null;
};

const failingTasks = new Set<string>();

function timeOf(value: string | null | undefined): number {
  const parsed = Date.parse(value || "");
  return Number.isFinite(parsed) ? parsed : 0;
}

function normalizedTime(value: string | null | undefined): string | null {
  const time = timeOf(value);
  return time > 0 ? new Date(time).toISOString() : null;
}

function clipBody(body: string): string {
  const trimmed = body.trim();
  return trimmed.length > BODY_CHAR_LIMIT ? `${trimmed.slice(0, BODY_CHAR_LIMIT).trimEnd()}…` : trimmed;
}

export function commentReadCursor(task: Pick<TaskRecord, "comments_read_at" | "created_at">): string {
  return normalizedTime(task.comments_read_at) || normalizedTime(task.created_at) || new Date(0).toISOString();
}

export function activityEntries(
  items: GitHubActivityItem[],
  selfAuthors: string[],
  source: string | null
): CommentActivityEntry[] {
  const self = new Set(selfAuthors.map((login) => login.toLowerCase()));
  const entries: CommentActivityEntry[] = [];
  for (const item of items) {
    const login = item.author.toLowerCase();
    const createdAt = normalizedTime(item.createdAt);
    if (!createdAt || item.isBot || item.isMinimized || !item.body.trim() || login.endsWith("[bot]")) {
      continue;
    }
    const mine = item.viewerDidAuthor || self.has(login);
    entries.push({
      id: item.id,
      kind: item.kind,
      author: item.author,
      created_at: createdAt,
      url: item.url,
      body: clipBody(item.body),
      state: item.state,
      path: item.path,
      source,
      ...(mine ? { mine: true } : {}),
    });
  }
  return entries;
}

function newestFirst(entries: CommentActivityEntry[]): CommentActivityEntry[] {
  return [...entries].sort((a, b) => timeOf(b.created_at) - timeOf(a.created_at) || a.id.localeCompare(b.id));
}

function readsComments(run: RunRecord): boolean {
  if (run.kind === "default") {
    return true;
  }
  if (run.kind !== "followup") {
    return false;
  }
  try {
    return JSON.parse(run.request_json || "{}").reads_comments === true;
  } catch {
    return false;
  }
}

function k9CommentReads(db: K9Database, taskId: string): { read: number; reading: number } {
  let read = 0;
  let reading = 0;
  for (const run of db.listRuns(taskId)) {
    if (!run.started_at || !readsComments(run)) {
      continue;
    }
    const startedAt = timeOf(run.started_at);
    if (run.status === "done") {
      read = Math.max(read, startedAt);
    } else if (run.status === "running") {
      reading = Math.max(reading, startedAt);
    }
  }
  return { read, reading };
}

function isUnread(entry: CommentActivityEntry, cursorTime: number, k9ReadTime: number): boolean {
  const createdAt = timeOf(entry.created_at);
  return !entry.mine && createdAt > cursorTime && createdAt > k9ReadTime;
}

function countUnread(entries: CommentActivityEntry[], cursor: string, k9ReadTime: number): number {
  const cursorTime = timeOf(cursor);
  return entries.filter((entry) => isUnread(entry, cursorTime, k9ReadTime)).length;
}

function k9ReadTime(db: K9Database, taskId: string): number {
  const reads = k9CommentReads(db, taskId);
  return Math.max(reads.read, reads.reading);
}

function k9CommentState(
  entry: CommentActivityEntry,
  reads: { read: number; reading: number },
  pending: CommentPending | null
): { k9_state?: CommentK9State; k9_reason?: CommentK9Reason } {
  if (entry.mine || entry.kind !== "comment" || entry.source) {
    return {};
  }
  const createdAt = timeOf(entry.created_at);
  if (createdAt <= reads.read) {
    return { k9_state: "read" };
  }
  if (createdAt <= reads.reading) {
    return { k9_state: "reading" };
  }
  return pending ? { k9_state: pending.state, k9_reason: pending.reason } : {};
}

export function storedCommentActivity(task: Pick<TaskRecord, "comment_activity_json">): CommentActivityEntry[] {
  if (!task.comment_activity_json) {
    return [];
  }
  try {
    const parsed = JSON.parse(task.comment_activity_json);
    return Array.isArray(parsed) ? (parsed as CommentActivityEntry[]) : [];
  } catch {
    return [];
  }
}

export function taskCommentsResponse(
  db: K9Database,
  task: TaskRecord,
  pending: CommentPending | null = null
): TaskCommentsResponse {
  const cursor = commentReadCursor(task);
  const cursorTime = timeOf(cursor);
  const archived = task.status === "archived";
  const reads = k9CommentReads(db, task.id);
  const readTime = Math.max(reads.read, reads.reading);
  return {
    task_id: task.id,
    read_at: cursor,
    latest_comment_at: task.latest_comment_at,
    unread_count: archived ? 0 : task.unread_comment_count,
    comments: storedCommentActivity(task).map((entry) => ({
      ...entry,
      unread: !archived && isUnread(entry, cursorTime, readTime),
      ...(archived ? {} : k9CommentState(entry, reads, pending)),
    })),
  };
}

function feedRank(task: TaskRecord, entry: CommentActivityEntry): number {
  return (task.status === "archived" ? 2 : 0) + (entry.source ? 1 : 0);
}

export function commentFeed(
  db: K9Database,
  pendingFor: (task: TaskRecord) => CommentPending | null,
  limit: number
): CommentFeedResponse {
  const best = new Map<string, { rank: number; entry: CommentFeedEntry }>();
  for (const task of db.listTasks(true)) {
    if (!storedCommentActivity(task).some((entry) => !entry.mine)) {
      continue;
    }
    const response = taskCommentsResponse(db, task, task.status === "archived" ? null : pendingFor(task));
    for (const comment of response.comments) {
      if (comment.mine) {
        continue;
      }
      const rank = feedRank(task, comment);
      const current = best.get(comment.id);
      if (!current || rank < current.rank) {
        best.set(comment.id, { rank, entry: { ...comment, task_id: task.id } });
      }
    }
  }
  const entries = newestFirst([...best.values()].map((item) => item.entry)) as CommentFeedEntry[];
  return { entries: entries.slice(0, limit) };
}

export function recountUnreadComments(db: K9Database, taskId: string): boolean {
  const task = db.getTask(taskId);
  if (!task || task.status === "archived") {
    return false;
  }
  const unread = countUnread(storedCommentActivity(task), commentReadCursor(task), k9ReadTime(db, task.id));
  return db.setUnreadCommentCount(task.id, unread);
}

export function markCommentsRead(db: K9Database, taskId: string, through: string | null | undefined): boolean {
  const task = db.getTask(taskId);
  if (!task) {
    throw new Error(`Task ${taskId} not found`);
  }
  const target = normalizedTime(through) || normalizedTime(task.latest_comment_at);
  if (!target) {
    return false;
  }
  const current = commentReadCursor(task);
  const cursor = timeOf(target) > timeOf(current) ? target : current;
  const unread = Math.min(
    task.unread_comment_count,
    countUnread(storedCommentActivity(task), cursor, k9ReadTime(db, task.id))
  );
  return db.setCommentsRead(task.id, cursor, unread);
}

export function handedIssuesByPR(tasks: TaskRecord[]): Map<string, TaskRecord[]> {
  const byPR = new Map<string, TaskRecord[]>();
  for (const task of tasks) {
    if (
      task.status !== "archived" ||
      task.archive_reason !== "handed_to_pr" ||
      task.kind === "pr" ||
      task.kind === "local" ||
      task.number <= 0 ||
      !task.linked_pr_number
    ) {
      continue;
    }
    const key = `${task.repo_key ?? ""}#${task.linked_pr_number}`;
    byPR.set(key, [...(byPR.get(key) || []), task]);
  }
  return byPR;
}

export function handedIssueKey(task: Pick<TaskRecord, "repo_key" | "number">): string {
  return `${task.repo_key ?? ""}#${task.number}`;
}

function movedSince(updatedAt: string | null, scannedAt: string | null): boolean {
  if (!scannedAt) {
    return true;
  }
  return updatedAt !== null && timeOf(updatedAt) > timeOf(scannedAt);
}

function writeActivity(db: K9Database, taskId: string, entries: CommentActivityEntry[]): boolean {
  const task = db.getTask(taskId);
  if (!task) {
    return false;
  }
  const sorted = newestFirst(entries);
  const latest = sorted.find((entry) => !entry.mine);
  return db.setCommentActivity(task.id, {
    latest_comment_at: latest?.created_at ?? null,
    latest_comment_author: latest?.author ?? null,
    unread_comment_count: countUnread(sorted, commentReadCursor(task), k9ReadTime(db, task.id)),
    comment_activity_json: sorted.length > 0 ? JSON.stringify(sorted.slice(0, STORED_ENTRY_LIMIT)) : null,
  });
}

function noteFailure(taskId: string, err: unknown, log: LogFn): void {
  if (!failingTasks.has(taskId)) {
    failingTasks.add(taskId);
    log(`Could not read comments on ${taskId}: ${err instanceof Error ? err.message : String(err)}`);
  }
}

export async function refreshCommentActivity(
  db: K9Database,
  repo: string,
  selfAuthors: string[],
  taskId: string,
  updatedAt: string | null,
  handedIssues: TaskRecord[],
  log: LogFn
): Promise<boolean> {
  const task = db.getTask(taskId);
  if (!task || task.status === "archived") {
    return false;
  }
  const handed: ActivitySource[] = [];
  if (task.kind === "pr") {
    for (const issue of handedIssues) {
      try {
        const state = await readIssueState(repo, issue.number);
        handed.push({ task: issue, number: issue.number, label: `issue #${issue.number}`, updatedAt: state.updatedAt });
      } catch {}
    }
  }
  const own: ActivitySource = { task, number: task.number, label: null, updatedAt };
  if (![own, ...handed].some((source) => movedSince(source.updatedAt, source.task.comments_scanned_at))) {
    return false;
  }
  let fetched: Awaited<ReturnType<typeof fetchItemActivity>>;
  try {
    fetched = await fetchItemActivity(repo, task.number);
  } catch (err) {
    noteFailure(task.id, err, log);
    return false;
  }
  failingTasks.delete(task.id);
  const entries = activityEntries(fetched.items, selfAuthors, null);
  const scanned: Array<{ taskId: string; at: string | null }> = [
    { taskId: task.id, at: normalizedTime(fetched.updatedAt || updatedAt) },
  ];
  const stored = storedCommentActivity(task);
  for (const issue of handedIssues) {
    const label = `issue #${issue.number}`;
    const source = handed.find((candidate) => candidate.task.id === issue.id);
    if (!source) {
      entries.push(...stored.filter((entry) => entry.source === label));
      continue;
    }
    try {
      const issueActivity = await fetchItemActivity(repo, issue.number);
      entries.push(...activityEntries(issueActivity.items, selfAuthors, label));
      writeActivity(db, issue.id, activityEntries(issueActivity.items, selfAuthors, null));
      scanned.push({ taskId: issue.id, at: normalizedTime(issueActivity.updatedAt || source.updatedAt) });
      failingTasks.delete(issue.id);
    } catch (err) {
      noteFailure(issue.id, err, log);
      entries.push(...stored.filter((entry) => entry.source === label));
    }
  }
  const latest = db.getTask(task.id);
  if (!latest || latest.status === "archived") {
    return false;
  }
  const changed = writeActivity(db, latest.id, entries);
  for (const { taskId: scannedId, at } of scanned) {
    if (at) {
      db.setCommentsScannedAt(scannedId, at);
    }
  }
  return changed;
}
