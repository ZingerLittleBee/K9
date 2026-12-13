import { closeSync, existsSync, openSync, readdirSync, readSync, realpathSync, statSync, type Stats } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import type { K9Database } from "./db";
import { DEMO_AGENT_HOME, DEMO_MODE } from "./demo";
import { getFollowupHistory } from "./engine";
import { RUNS_DIR } from "./paths";
import { agentSessionKind } from "./rex";
import type { AgentSessionKind, AgentSessionRecord, K9Config, RunRecord, TaskRecord } from "./types";

export type TranscriptEngine = "agy" | "claude";

export type TranscriptToolKind =
  | "command"
  | "read"
  | "edit"
  | "write"
  | "search"
  | "listing"
  | "web"
  | "agent"
  | "todo"
  | "mcp"
  | "other";

export type TranscriptToolStatus = "running" | "done" | "failed" | "no_result";

export interface TranscriptRow {
  id: string;
  type: "user" | "text" | "thinking" | "tool";
  text?: string;
  kind?: TranscriptToolKind;
  name?: string;
  title?: string;
  detail?: string | null;
  status?: TranscriptToolStatus;
  exit_code?: number | null;
  output?: string | null;
  output_truncated?: boolean;
  at: string | null;
}

export interface RunTranscript {
  engine: TranscriptEngine;
  path: string;
  rows: TranscriptRow[];
}

export interface FollowupTranscript {
  task_id: string;
  message_id: string;
  run: Pick<RunRecord, "id" | "status" | "engine" | "started_at" | "finished_at"> | null;
  transcript: RunTranscript | null;
}

const AGENT_HOME = DEMO_MODE ? DEMO_AGENT_HOME : homedir();
const AGY_BRAIN_DIR = join(AGENT_HOME, ".gemini", "antigravity-cli", "brain");
const CLAUDE_PROJECTS_DIR = join(AGENT_HOME, ".claude", "projects");
const START_SLACK_MS = 15_000;
const START_WINDOW_MS = 5 * 60_000;
const HEAD_BYTES = 128 * 1024;
const OUTPUT_MAX_CHARS = 3000;
const OUTPUT_MAX_LINES = 60;
const THINKING_MAX_CHARS = 6000;
const ANSI_PATTERN = /\u001b\[[0-9;?]*[ -/]*[@-~]|\u001b\][^\u0007]*\u0007/g;

const FINGERPRINT_BYTES = 64;
const NEWLINE = 0x0a;
const SCAN_CHUNK_BYTES = 1024 * 1024;
const SESSION_ID_PATTERN = /^[A-Za-z0-9][A-Za-z0-9-]*$/;

interface TranscriptReducer {
  push(record: Record<string, unknown>): void;
  rows(): TranscriptRow[];
  clone(): TranscriptReducer;
}

interface ParsedTranscript {
  engine: TranscriptEngine;
  worktreePath: string | null;
  dev: number;
  ino: number;
  size: number;
  mtimeMs: number;
  limit: number;
  offset: number;
  fingerprint: Buffer;
  reducer: TranscriptReducer;
  rows: TranscriptRow[];
}

interface LocatedTranscript {
  engine: TranscriptEngine;
  path: string;
}

interface TranscriptSegment extends LocatedTranscript {
  start: number;
  end: number | null;
}

interface SegmentBound {
  path: string;
  anchor: string;
  offset: number;
}

const locatedByRunId = new Map<number, LocatedTranscript & { startedAt: string }>();
const segmentStartByRunId = new Map<number, SegmentBound>();
const segmentEndByRunId = new Map<number, SegmentBound>();
const scanProgressByKey = new Map<string, { path: string; ino: number; offset: number }>();
const parsedBySegment = new Map<string, ParsedTranscript>();

export function getFollowupTranscript(
  config: K9Config,
  db: K9Database,
  taskId: string,
  messageId: string
): FollowupTranscript {
  const empty: FollowupTranscript = { task_id: taskId, message_id: messageId, run: null, transcript: null };
  const task = db.getTask(taskId);
  if (!task) {
    return empty;
  }
  const run = runForMessage(db, taskId, messageId);
  if (!run) {
    return empty;
  }
  const runSummary = {
    id: run.id,
    status: run.status,
    engine: run.engine,
    started_at: run.started_at,
    finished_at: run.finished_at,
  };
  const located = locateRunTranscript(config, db, run);
  if (!located) {
    return { ...empty, run: runSummary };
  }
  const rows = readTranscriptRows(located, task);
  const settled = run.status !== "running" && run.status !== "pending";
  const finalRows = settled
    ? rows.map((row) => (row.type === "tool" && row.status === "running" ? { ...row, status: "no_result" as const } : row))
    : rows;
  return {
    ...empty,
    run: runSummary,
    transcript: { engine: located.engine, path: located.path, rows: finalRows },
  };
}

function runForMessage(db: K9Database, taskId: string, messageId: string): RunRecord | null {
  if (messageId.startsWith("run-")) {
    const runId = Number(messageId.match(/^run-(\d+)$/)?.[1]);
    const run = Number.isSafeInteger(runId) && runId > 0 ? db.getRun(runId) : null;
    return run && run.task_id === taskId ? run : null;
  }
  const runs = db.listRuns(taskId, { kind: "followup" });
  const direct = runs.find((run) => requestField(run, "assistant_message_id") === messageId);
  if (direct) {
    return direct;
  }
  const message = getFollowupHistory(taskId).find((item) => item.id === messageId);
  if (!message || message.role !== "assistant") {
    return null;
  }
  if (message.status === "running") {
    return runs.find((run) => run.status === "running" || run.status === "pending") || null;
  }
  const messageMs = Date.parse(message.createdAt);
  if (!Number.isFinite(messageMs)) {
    return null;
  }
  let best: { run: RunRecord; delta: number } | null = null;
  for (const run of runs) {
    if (!run.finished_at) continue;
    const delta = Math.abs(Date.parse(run.finished_at) - messageMs);
    if (delta <= 5000 && (!best || delta < best.delta)) {
      best = { run, delta };
    }
  }
  return best?.run || null;
}

function requestField(run: RunRecord, key: string): unknown {
  if (!run.request_json) return undefined;
  try {
    const parsed = JSON.parse(run.request_json) as Record<string, unknown>;
    return parsed[key];
  } catch {
    return undefined;
  }
}

export function runAgentSession(run: RunRecord): AgentSessionRecord | null {
  const value = requestField(run, "agent_session");
  if (!value || typeof value !== "object") {
    return null;
  }
  const record = value as Record<string, unknown>;
  if (typeof record.engine !== "string" || typeof record.cwd !== "string") {
    return null;
  }
  return {
    engine: record.engine,
    kind: record.kind === "claude" || record.kind === "agy" ? record.kind : null,
    id: typeof record.id === "string" && SESSION_ID_PATTERN.test(record.id) ? record.id : null,
    cwd: record.cwd,
    resumed: record.resumed === true,
    ...(typeof record.resumed_from_run_id === "string" ? { resumed_from_run_id: record.resumed_from_run_id } : {}),
  };
}

export function sameRealPath(left: string, right: string): boolean {
  return realPathOf(left) === realPathOf(right);
}

export function agentSessionExists(kind: AgentSessionKind, id: string, cwd: string): boolean {
  if (!SESSION_ID_PATTERN.test(id)) {
    return false;
  }
  if (kind === "agy") {
    return existsSync(join(AGY_BRAIN_DIR, id));
  }
  return claudeProjectDirNames(cwd).some((dirName) => existsSync(join(CLAUDE_PROJECTS_DIR, dirName, `${id}.jsonl`)));
}

export function resolveRunAgentSessionId(
  config: K9Config,
  db: K9Database,
  run: RunRecord,
  kind: AgentSessionKind,
  cwd: string
): string | null {
  const located = locateRunFile(config, db, run);
  if (!located || located.engine !== kind) {
    return null;
  }
  if (kind === "claude" && !claudeProjectDirNames(cwd).includes(basename(dirname(located.path)))) {
    return null;
  }
  if (!startsClosestToRun(db, run, located.path)) {
    return null;
  }
  return sessionIdFromPath(located);
}

function startsClosestToRun(db: K9Database, run: RunRecord, path: string): boolean {
  const startMs = run.started_at ? Date.parse(run.started_at) : Number.NaN;
  if (!run.started_at || !Number.isFinite(startMs)) {
    return false;
  }
  const at = matchTranscriptStart(path, startMs, runInstructions(db, run, run.started_at));
  if (at === null) {
    return false;
  }
  const distance = Math.abs(at - startMs);
  return db.listRuns(run.task_id).every((other) => {
    const otherMs = other.id !== run.id && other.started_at ? Date.parse(other.started_at) : Number.NaN;
    return !Number.isFinite(otherMs) || Math.abs(at - otherMs) >= distance;
  });
}

function runInstructions(db: K9Database, run: RunRecord, startedAt: string): string[] {
  return [run.task_id, ...db.listRunTaskIdsStartedAt(startedAt, run.kind, run.task_id)].map(promptInstruction);
}

function realPathOf(path: string): string {
  try {
    return realpathSync(path);
  } catch {
    return resolve(path);
  }
}

function claudeProjectDirNames(cwd: string): string[] {
  const encode = (path: string) => path.replace(/[^A-Za-z0-9]/g, "-");
  return Array.from(new Set([encode(resolve(cwd)), encode(realPathOf(cwd))]));
}

function agyTranscriptPath(id: string): string {
  return join(AGY_BRAIN_DIR, id, ".system_generated", "logs", "transcript_full.jsonl");
}

function sessionIdFromPath(located: LocatedTranscript): string | null {
  const id =
    located.engine === "claude"
      ? basename(located.path, ".jsonl")
      : basename(dirname(dirname(dirname(located.path))));
  return SESSION_ID_PATTERN.test(id) ? id : null;
}

function sessionTranscriptPath(kind: AgentSessionKind, id: string, cwd: string): string | null {
  if (kind === "agy") {
    const path = agyTranscriptPath(id);
    return existsSync(path) ? path : null;
  }
  const fileName = `${id}.jsonl`;
  for (const dirName of claudeProjectDirNames(cwd)) {
    const path = join(CLAUDE_PROJECTS_DIR, dirName, fileName);
    if (existsSync(path)) return path;
  }
  for (const dirName of safeReaddir(CLAUDE_PROJECTS_DIR)) {
    const path = join(CLAUDE_PROJECTS_DIR, dirName, fileName);
    if (existsSync(path)) return path;
  }
  return null;
}

function locateRunTranscript(config: K9Config, db: K9Database, run: RunRecord): TranscriptSegment | null {
  const located = locateRunFile(config, db, run);
  if (!located) {
    return null;
  }
  const start = runSegmentStart(config, db, run, located);
  if (start === null) {
    return null;
  }
  return { ...located, start, end: runSegmentEnd(config, db, run, located) };
}

function locateRunFile(config: K9Config, db: K9Database, run: RunRecord): LocatedTranscript | null {
  const cached = locatedByRunId.get(run.id);
  if (cached && cached.startedAt === run.started_at) {
    return { engine: cached.engine, path: cached.path };
  }
  locatedByRunId.delete(run.id);
  if (!run.started_at) {
    return null;
  }
  const session = runAgentSession(run);
  if (session?.kind && session.id) {
    const path = sessionTranscriptPath(session.kind, session.id, session.cwd);
    if (!path) {
      return null;
    }
    locatedByRunId.set(run.id, { engine: session.kind, path, startedAt: run.started_at });
    return { engine: session.kind, path };
  }
  if (session?.resumed) {
    return null;
  }
  const startMs = Date.parse(run.started_at);
  if (!Number.isFinite(startMs)) {
    return null;
  }
  const instructions = runInstructions(db, run, run.started_at);
  const preferred = agentSessionKind(run.engine ? config.executor.engines[run.engine]?.command : undefined);
  const engines: TranscriptEngine[] = preferred === "claude" ? ["claude", "agy"] : ["agy", "claude"];
  for (const engine of engines) {
    const path =
      engine === "agy" ? locateAgyTranscript(startMs, instructions) : locateClaudeTranscript(startMs, instructions);
    if (path) {
      locatedByRunId.set(run.id, { engine, path, startedAt: run.started_at });
      return { engine, path };
    }
  }
  return null;
}

function promptInstruction(taskId: string): string {
  return `Read ${join(RUNS_DIR, taskId, "PROMPT.md")} carefully`;
}

function runSegmentStart(
  config: K9Config,
  db: K9Database,
  run: RunRecord,
  located: LocatedTranscript
): number | null {
  const session = runAgentSession(run);
  if (!session?.resumed) {
    return 0;
  }
  const previousRunId = Number(session.resumed_from_run_id);
  const candidate = Number.isSafeInteger(previousRunId) && previousRunId > 0 ? db.getRun(previousRunId) : null;
  const previous = candidate && candidate.task_id === run.task_id && candidate.id !== run.id ? candidate : null;
  const previousLocated = previous ? locateRunFile(config, db, previous) : null;
  const previousStart =
    previous && previousLocated && previousLocated.path === located.path
      ? runSegmentStart(config, db, previous, previousLocated)
      : null;
  const previousFinishedMs = previous?.finished_at ? Date.parse(previous.finished_at) : Number.NaN;
  if (previousStart !== null && Number.isFinite(previousFinishedMs)) {
    const createdMs = Date.parse(run.created_at);
    const afterMs = Number.isFinite(createdMs) ? Math.max(previousFinishedMs, createdMs) : previousFinishedMs;
    return cachedInstructionLine(segmentStartByRunId, "start", run, {
      path: located.path,
      anchor: `${previousStart}>${afterMs}`,
      from: previousStart,
      after: previousStart,
      matches: (at) => at >= floorToSecond(afterMs),
    });
  }
  const startMs = run.started_at ? Date.parse(run.started_at) : Number.NaN;
  if (!Number.isFinite(startMs)) {
    return null;
  }
  return cachedInstructionLine(segmentStartByRunId, "start", run, {
    path: located.path,
    anchor: `${previousStart ?? 0}@${startMs}`,
    from: previousStart ?? 0,
    after: previousStart ?? -1,
    matches: (at) => at >= startMs - START_SLACK_MS && at <= startMs + START_WINDOW_MS,
  });
}

function runSegmentEnd(
  config: K9Config,
  db: K9Database,
  run: RunRecord,
  located: LocatedTranscript
): number | null {
  const finishedMs = run.finished_at ? Date.parse(run.finished_at) : Number.NaN;
  if (run.status === "running" || run.status === "pending" || !Number.isFinite(finishedMs)) {
    return null;
  }
  const start = runSegmentStart(config, db, run, located);
  if (start === null) {
    return null;
  }
  return cachedInstructionLine(segmentEndByRunId, "end", run, {
    path: located.path,
    anchor: `${start}>${finishedMs}`,
    from: start,
    after: start,
    matches: (at) => at >= floorToSecond(finishedMs),
  });
}

function floorToSecond(ms: number): number {
  return Math.floor(ms / 1000) * 1000;
}

function cachedInstructionLine(
  cache: Map<number, SegmentBound>,
  label: string,
  run: RunRecord,
  scan: { path: string; anchor: string; from: number; after: number; matches: (at: number) => boolean }
): number | null {
  const cached = cache.get(run.id);
  if (cached && cached.path === scan.path && cached.anchor === scan.anchor) {
    return cached.offset;
  }
  const progressKey = `${label}:${run.id}:${scan.anchor}`;
  const offset = findInstructionLine(
    progressKey,
    scan.path,
    scan.from,
    scan.after,
    scan.matches,
    promptInstruction(run.task_id)
  );
  if (offset !== null) {
    cache.set(run.id, { path: scan.path, anchor: scan.anchor, offset });
    scanProgressByKey.delete(progressKey);
  }
  return offset;
}

function findInstructionLine(
  progressKey: string,
  path: string,
  from: number,
  after: number,
  matches: (at: number) => boolean,
  instruction: string
): number | null {
  let stats: Stats;
  try {
    stats = statSync(path);
  } catch {
    return null;
  }
  const progress = scanProgressByKey.get(progressKey);
  let position =
    progress && progress.path === path && progress.ino === stats.ino && progress.offset >= from && progress.offset <= stats.size
      ? progress.offset
      : from;
  const needle = Buffer.from(instruction, "utf8");
  let fd: number | null = null;
  try {
    fd = openSync(path, "r");
    let carry: Buffer = Buffer.alloc(0);
    let carryStart = position;
    while (position < stats.size) {
      const chunk = Buffer.alloc(Math.min(SCAN_CHUNK_BYTES, stats.size - position));
      const bytes = readSync(fd, chunk, 0, chunk.length, position);
      if (bytes <= 0) break;
      position += bytes;
      const data = carry.length > 0 ? Buffer.concat([carry, chunk.subarray(0, bytes)]) : chunk.subarray(0, bytes);
      let lineStart = 0;
      let newline = data.indexOf(NEWLINE, lineStart);
      while (newline >= 0) {
        const lineOffset = carryStart + lineStart;
        const line = data.subarray(lineStart, newline);
        if (lineOffset > after && line.includes(needle) && matches(lineStamp(line.toString("utf8")))) {
          return lineOffset;
        }
        lineStart = newline + 1;
        newline = data.indexOf(NEWLINE, lineStart);
      }
      carry = Buffer.from(data.subarray(lineStart));
      carryStart += lineStart;
    }
    scanProgressByKey.set(progressKey, { path, ino: stats.ino, offset: carryStart });
    return null;
  } catch {
    return null;
  } finally {
    if (fd !== null) closeSync(fd);
  }
}

function lineStamp(line: string): number {
  const stamp = line.match(/"(?:created_at|timestamp)"\s*:\s*"([^"]+)"/)?.[1];
  return stamp ? Date.parse(stamp) : Number.NaN;
}

function locateAgyTranscript(startMs: number, instructions: string[]): string | null {
  let best: { path: string; at: number } | null = null;
  for (const id of safeReaddir(AGY_BRAIN_DIR)) {
    const path = agyTranscriptPath(id);
    const at = matchTranscriptStart(path, startMs, instructions);
    if (at !== null && (!best || at < best.at)) {
      best = { path, at };
    }
  }
  return best?.path || null;
}

function locateClaudeTranscript(startMs: number, instructions: string[]): string | null {
  let best: { path: string; at: number } | null = null;
  for (const dirName of safeReaddir(CLAUDE_PROJECTS_DIR)) {
    const dir = join(CLAUDE_PROJECTS_DIR, dirName);
    if (!modifiedSince(dir, startMs)) continue;
    for (const fileName of safeReaddir(dir)) {
      if (!fileName.endsWith(".jsonl")) continue;
      const path = join(dir, fileName);
      const at = matchTranscriptStart(path, startMs, instructions);
      if (at !== null && (!best || at < best.at)) {
        best = { path, at };
      }
    }
  }
  return best?.path || null;
}

function matchTranscriptStart(path: string, startMs: number, instructions: string[]): number | null {
  if (!modifiedSince(path, startMs)) {
    return null;
  }
  const head = readHead(path);
  if (!head) {
    return null;
  }
  for (const line of head.split("\n")) {
    if (!instructions.some((instruction) => line.includes(instruction))) continue;
    const stamp = line.match(/"(?:created_at|timestamp)"\s*:\s*"([^"]+)"/)?.[1];
    if (!stamp) continue;
    const at = Date.parse(stamp);
    return Number.isFinite(at) && at >= startMs - START_SLACK_MS && at <= startMs + START_WINDOW_MS ? at : null;
  }
  return null;
}

function modifiedSince(path: string, startMs: number): boolean {
  try {
    return statSync(path).mtimeMs >= startMs - START_SLACK_MS;
  } catch {
    return false;
  }
}

function safeReaddir(dir: string): string[] {
  try {
    return readdirSync(dir);
  } catch {
    return [];
  }
}

function readHead(path: string): string {
  let fd: number | null = null;
  try {
    fd = openSync(path, "r");
    const buffer = Buffer.alloc(HEAD_BYTES);
    const bytes = readSync(fd, buffer, 0, HEAD_BYTES, 0);
    return buffer.subarray(0, bytes).toString("utf8");
  } catch {
    return "";
  } finally {
    if (fd !== null) closeSync(fd);
  }
}

function readTranscriptRows(segment: TranscriptSegment, task: TaskRecord): TranscriptRow[] {
  const { engine, path } = segment;
  const key = `${path}#${segment.start}`;
  let stats: Stats;
  try {
    stats = statSync(path);
  } catch {
    return parsedBySegment.get(key)?.rows || [];
  }
  const cached = parsedBySegment.get(key);
  const limit = segment.end === null ? stats.size : Math.min(segment.end, stats.size);
  if (
    cached &&
    cached.dev === stats.dev &&
    cached.ino === stats.ino &&
    cached.limit === limit &&
    (limit < stats.size || (cached.size === stats.size && cached.mtimeMs === stats.mtimeMs))
  ) {
    return cached.rows;
  }
  const parsed =
    (cached && cached.engine === engine && cached.worktreePath === task.worktree_path
      ? parseAppended(path, cached, stats, limit)
      : null) ?? parseFull(engine, path, task.worktree_path, stats, segment.start, limit);
  if (!parsed) {
    return cached?.rows || [];
  }
  parsedBySegment.delete(key);
  parsedBySegment.set(key, parsed);
  if (parsedBySegment.size > 24) {
    const oldest = parsedBySegment.keys().next().value;
    if (oldest) parsedBySegment.delete(oldest);
  }
  return parsed.rows;
}

function parseFull(
  engine: TranscriptEngine,
  path: string,
  worktreePath: string | null,
  stats: Stats,
  start: number,
  limit: number
): ParsedTranscript | null {
  const data = readRange(path, start, limit - start);
  if (!data) {
    return null;
  }
  const display = pathDisplay(worktreePath);
  const reducer = engine === "agy" ? agyReducer(display) : claudeReducer(display);
  return consumeTranscript({ engine, worktreePath, stats, limit, reducer, data, base: start, offset: start });
}

function parseAppended(path: string, cached: ParsedTranscript, stats: Stats, limit: number): ParsedTranscript | null {
  if (cached.dev !== stats.dev || cached.ino !== stats.ino || limit < cached.offset) {
    return null;
  }
  const base = cached.offset - cached.fingerprint.length;
  const data = readRange(path, base, limit - base);
  if (!data || data.length < cached.fingerprint.length) {
    return null;
  }
  if (!data.subarray(0, cached.fingerprint.length).equals(cached.fingerprint)) {
    return null;
  }
  return consumeTranscript({
    engine: cached.engine,
    worktreePath: cached.worktreePath,
    stats,
    limit,
    reducer: cached.reducer,
    data,
    base,
    offset: cached.offset,
  });
}

function consumeTranscript(input: {
  engine: TranscriptEngine;
  worktreePath: string | null;
  stats: Stats;
  limit: number;
  reducer: TranscriptReducer;
  data: Buffer;
  base: number;
  offset: number;
}): ParsedTranscript {
  const { reducer, data, base, offset } = input;
  const chunk = data.subarray(offset - base);
  const complete = chunk.lastIndexOf(NEWLINE) + 1;
  for (const record of parseRecords(chunk.subarray(0, complete).toString("utf8"))) {
    reducer.push(record);
  }
  const tail = parseRecords(chunk.subarray(complete).toString("utf8"));
  let rows = reducer.rows();
  if (tail.length > 0) {
    const preview = reducer.clone();
    for (const record of tail) preview.push(record);
    rows = preview.rows();
  }
  const consumed = offset + complete;
  const fingerprintEnd = consumed - base;
  return {
    engine: input.engine,
    worktreePath: input.worktreePath,
    dev: input.stats.dev,
    ino: input.stats.ino,
    size: input.stats.size,
    mtimeMs: input.stats.mtimeMs,
    limit: input.limit,
    offset: consumed,
    fingerprint: Buffer.from(data.subarray(Math.max(0, fingerprintEnd - FINGERPRINT_BYTES), fingerprintEnd)),
    reducer,
    rows,
  };
}

function parseRecords(text: string): Record<string, unknown>[] {
  const records: Record<string, unknown>[] = [];
  for (const line of text.split("\n")) {
    if (!line.trim()) continue;
    try {
      const parsed = JSON.parse(line) as unknown;
      if (parsed && typeof parsed === "object") {
        records.push(parsed as Record<string, unknown>);
      }
    } catch {}
  }
  return records;
}

function readRange(path: string, position: number, length: number): Buffer | null {
  let fd: number | null = null;
  try {
    fd = openSync(path, "r");
    const buffer = Buffer.alloc(Math.max(0, length));
    let filled = 0;
    while (filled < buffer.length) {
      const bytes = readSync(fd, buffer, filled, buffer.length - filled, position + filled);
      if (bytes <= 0) break;
      filled += bytes;
    }
    return buffer.subarray(0, filled);
  } catch {
    return null;
  } finally {
    if (fd !== null) closeSync(fd);
  }
}

interface AgyReducerState {
  rows: TranscriptRow[];
  pending: number[];
  seenInstruction: boolean;
}

function agyReducer(
  display: (path: string) => string,
  state: AgyReducerState = { rows: [], pending: [], seenInstruction: false }
): TranscriptReducer {
  return {
    push: (record) => pushAgyRecord(state, record, display),
    rows: () => state.rows.slice(),
    clone: () =>
      agyReducer(display, { rows: state.rows.slice(), pending: state.pending.slice(), seenInstruction: state.seenInstruction }),
  };
}

function pushAgyRecord(state: AgyReducerState, record: Record<string, unknown>, display: (path: string) => string): void {
  const { rows } = state;
  const settlePending = () => {
    for (const index of state.pending) {
      if (rows[index].status === "running") rows[index] = { ...rows[index], status: "no_result" };
    }
    state.pending = [];
  };
  const type = str(record.type);
  const step = record.step_index ?? rows.length;
  const at = str(record.created_at);
  if (type === "USER_INPUT") {
    settlePending();
    if (!state.seenInstruction) {
      state.seenInstruction = true;
      return;
    }
    const request = agyUserRequest(str(record.content) || "");
    if (request) rows.push({ id: `agy:${step}:user`, type: "user", text: request, at });
    return;
  }
  if (type === "PLANNER_RESPONSE") {
    settlePending();
    const thinking = str(record.thinking)?.trim();
    if (thinking) {
      rows.push({ id: `agy:${step}:thinking`, type: "thinking", text: thinking.slice(0, THINKING_MAX_CHARS), at });
    }
    const content = str(record.content)?.trim();
    if (content) {
      rows.push({ id: `agy:${step}:text`, type: "text", text: content, at });
    }
    const calls = Array.isArray(record.tool_calls) ? record.tool_calls : [];
    calls.forEach((raw, position) => {
      const call = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
      const name = str(call.name) || "tool";
      const args = (call.args && typeof call.args === "object" ? call.args : {}) as Record<string, unknown>;
      state.pending.push(rows.length);
      rows.push({ id: `agy:${step}:tool:${position}`, type: "tool", ...agyToolTitles(name, args, display), name, status: "running", exit_code: null, output: null, output_truncated: false, at });
    });
    return;
  }
  if (type === "GENERIC") {
    const index = state.pending.shift();
    if (index === undefined) return;
    const exitCode = typeof record.exit_code === "number" ? record.exit_code : null;
    const failed = str(record.status) === "ERROR" || (exitCode !== null && exitCode !== 0);
    const preview = outputPreview(agyResultBody(str(record.content) || ""));
    rows[index] = { ...rows[index], status: failed ? "failed" : "done", exit_code: exitCode, ...preview };
  }
}

function agyUserRequest(content: string): string {
  const open = content.indexOf("<USER_REQUEST>");
  if (open < 0) return content.trim();
  const body = content.slice(open + "<USER_REQUEST>".length);
  const close = body.indexOf("</USER_REQUEST>");
  return (close < 0 ? body : body.slice(0, close)).trim();
}

function agyResultBody(content: string): string {
  let body = content.replace(/\r\n/g, "\n");
  while (body.startsWith("Created At: ") || body.startsWith("Completed At: ")) {
    const newline = body.indexOf("\n");
    body = newline < 0 ? "" : body.slice(newline + 1);
  }
  const marker = body.indexOf("Command output:\n");
  if (body.startsWith("Command exited with code") && marker >= 0) {
    body = body.slice(marker + "Command output:\n".length);
  }
  return body;
}

function agyToolTitles(
  name: string,
  args: Record<string, unknown>,
  display: (path: string) => string
): Pick<TranscriptRow, "kind" | "title" | "detail"> {
  const summary = str(args.toolSummary)?.trim() || null;
  const filePath = str(args.AbsolutePath) || str(args.Path) || str(args.TargetFile);
  switch (name) {
    case "run_command": {
      const command = str(args.CommandLine) || name;
      return { kind: "command", title: summary || command, detail: summary ? command : null };
    }
    case "view_file":
    case "read_file":
    case "view_file_outline":
    case "view_code_item":
      return { kind: "read", title: filePath ? display(filePath) : summary || name, detail: filePath ? summary : null };
    case "write_file":
    case "write_to_file":
      return { kind: "write", title: filePath ? display(filePath) : summary || name, detail: filePath ? summary : null };
    case "edit_file":
    case "replace_file_content":
    case "multi_replace_file_content":
      return { kind: "edit", title: filePath ? display(filePath) : summary || name, detail: filePath ? summary : null };
    case "grep_search":
    case "codebase_search": {
      const query = str(args.Query);
      const where = str(args.SearchPath);
      return { kind: "search", title: query || summary || name, detail: where ? display(where) : summary };
    }
    case "find_by_name": {
      const pattern = str(args.Pattern);
      const where = str(args.SearchDirectory);
      return { kind: "search", title: pattern || summary || name, detail: where ? display(where) : summary };
    }
    case "list_dir": {
      const where = str(args.DirectoryPath);
      return { kind: "listing", title: where ? display(where) : summary || name, detail: where ? summary : null };
    }
    case "search_web":
      return { kind: "web", title: str(args.query) || summary || name, detail: summary };
    case "read_url_content":
    case "read_url":
      return { kind: "web", title: str(args.Url) || str(args.url) || summary || name, detail: summary };
    case "invoke_subagent":
    case "manage_subagents":
    case "manage_task":
    case "send_message":
    case "browser_subagent":
    case "run_workflow":
      return {
        kind: "agent",
        title: summary || str(args.Role) || str(args.TypeName) || [str(args.Action), str(args.TaskId)].filter(Boolean).join(" ") || name,
        detail: null,
      };
    case "update_steps":
      return { kind: "todo", title: summary || name, detail: null };
    default:
      return { kind: "other", title: summary || (filePath ? display(filePath) : firstShortString(args)) || name, detail: null };
  }
}

interface ClaudeReducerState {
  rows: TranscriptRow[];
  toolIndexById: Map<string, number>;
  seenInstruction: boolean;
}

function claudeReducer(
  display: (path: string) => string,
  state: ClaudeReducerState = { rows: [], toolIndexById: new Map(), seenInstruction: false }
): TranscriptReducer {
  return {
    push: (record) => pushClaudeRecord(state, record, display),
    rows: () => state.rows.slice(),
    clone: () =>
      claudeReducer(display, {
        rows: state.rows.slice(),
        toolIndexById: new Map(state.toolIndexById),
        seenInstruction: state.seenInstruction,
      }),
  };
}

function pushClaudeRecord(
  state: ClaudeReducerState,
  record: Record<string, unknown>,
  display: (path: string) => string
): void {
  const { rows, toolIndexById } = state;
  const type = str(record.type);
  if (type !== "user" && type !== "assistant") return;
  if (
    record.isSidechain === true ||
    record.isMeta === true ||
    record.isCompactSummary === true ||
    record.isVisibleInTranscriptOnly === true
  ) {
    return;
  }
  const message = (record.message && typeof record.message === "object" ? record.message : {}) as Record<string, unknown>;
  const at = str(record.timestamp);
  const uuid = str(record.uuid) || String(rows.length);
  const blocks: Record<string, unknown>[] =
    typeof message.content === "string"
      ? [{ type: "text", text: message.content }]
      : Array.isArray(message.content)
        ? message.content.filter((block): block is Record<string, unknown> => Boolean(block) && typeof block === "object")
        : [];
  if (type === "assistant") {
    blocks.forEach((block, position) => {
      const blockType = str(block.type);
      if (blockType === "text") {
        const text = str(block.text)?.trim();
        if (text) rows.push({ id: `claude:${uuid}:${position}`, type: "text", text, at });
      } else if (blockType === "thinking") {
        const text = str(block.thinking)?.trim();
        if (text) rows.push({ id: `claude:${uuid}:${position}`, type: "thinking", text: text.slice(0, THINKING_MAX_CHARS), at });
      } else if (blockType === "tool_use") {
        const name = str(block.name) || "tool";
        const input = (block.input && typeof block.input === "object" ? block.input : {}) as Record<string, unknown>;
        const id = str(block.id) || `${uuid}:${position}`;
        toolIndexById.set(id, rows.length);
        rows.push({ id: `claude:${id}`, type: "tool", ...claudeToolTitles(name, input, display), name, status: "running", exit_code: null, output: null, output_truncated: false, at });
      }
    });
    return;
  }
  for (const block of blocks) {
    const blockType = str(block.type);
    if (blockType === "tool_result") {
      const index = toolIndexById.get(str(block.tool_use_id) || "");
      if (index === undefined) continue;
      const body = claudeResultText(block.content);
      const exitCode = Number(body.match(/^Exit code (\d+)/)?.[1] ?? Number.NaN);
      const failed = block.is_error === true;
      rows[index] = {
        ...rows[index],
        status: failed ? "failed" : "done",
        exit_code: Number.isFinite(exitCode) ? exitCode : null,
        ...outputPreview(body),
      };
    } else if (blockType === "text") {
      const text = str(block.text)?.trim();
      if (!text) continue;
      if (!state.seenInstruction) {
        state.seenInstruction = true;
        continue;
      }
      if (text.startsWith("<") || text.startsWith("[Request interrupted")) continue;
      rows.push({ id: `claude:${uuid}:user`, type: "user", text, at });
    }
  }
}

function claudeResultText(content: unknown): string {
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return "";
  const parts: string[] = [];
  let images = 0;
  for (const block of content) {
    if (!block || typeof block !== "object") continue;
    const item = block as Record<string, unknown>;
    if (item.type === "text" && typeof item.text === "string") parts.push(item.text);
    if (item.type === "image") images += 1;
  }
  if (parts.length === 0 && images > 0) return images === 1 ? "[image]" : `[${images} images]`;
  return parts.join("\n");
}

function claudeToolTitles(
  name: string,
  input: Record<string, unknown>,
  display: (path: string) => string
): Pick<TranscriptRow, "kind" | "title" | "detail"> {
  const filePath = str(input.file_path) || str(input.notebook_path);
  switch (name) {
    case "Bash": {
      const command = str(input.command) || name;
      const description = str(input.description)?.trim();
      return { kind: "command", title: description || command, detail: description ? command : null };
    }
    case "Read":
    case "NotebookRead":
      return { kind: "read", title: filePath ? display(filePath) : name, detail: null };
    case "Edit":
    case "MultiEdit":
    case "NotebookEdit":
      return { kind: "edit", title: filePath ? display(filePath) : name, detail: null };
    case "Write":
      return { kind: "write", title: filePath ? display(filePath) : name, detail: null };
    case "Grep":
    case "Glob": {
      const where = str(input.path);
      return { kind: "search", title: str(input.pattern) || name, detail: where ? display(where) : null };
    }
    case "LS":
      return { kind: "listing", title: str(input.path) ? display(str(input.path) || "") : name, detail: null };
    case "WebFetch":
      return { kind: "web", title: str(input.url) || name, detail: str(input.prompt) || null };
    case "WebSearch":
      return { kind: "web", title: str(input.query) || name, detail: null };
    case "Task":
    case "Agent":
      return { kind: "agent", title: str(input.description) || name, detail: str(input.subagent_type) || null };
    case "TodoWrite": {
      const todos = Array.isArray(input.todos) ? (input.todos as Record<string, unknown>[]) : [];
      const active = todos.find((todo) => todo && todo.status === "in_progress");
      return { kind: "todo", title: str(active?.activeForm) || str(active?.content) || name, detail: null };
    }
    default:
      if (name.startsWith("mcp__")) {
        return { kind: "mcp", title: firstShortString(input) || name, detail: name };
      }
      return { kind: "other", title: (filePath ? display(filePath) : firstShortString(input)) || name, detail: null };
  }
}

function outputPreview(raw: string): Pick<TranscriptRow, "output" | "output_truncated"> {
  const cleaned = raw.replace(/\r\n/g, "\n").replace(ANSI_PATTERN, "").replace(/\s+$/, "");
  if (!cleaned.trim()) {
    return { output: null, output_truncated: false };
  }
  let text = cleaned;
  let truncated = false;
  const lines = text.split("\n");
  if (lines.length > OUTPUT_MAX_LINES) {
    text = lines.slice(0, OUTPUT_MAX_LINES).join("\n");
    truncated = true;
  }
  if (text.length > OUTPUT_MAX_CHARS) {
    text = text.slice(0, OUTPUT_MAX_CHARS);
    truncated = true;
  }
  return { output: text, output_truncated: truncated };
}

function pathDisplay(worktreePath: string | null): (path: string) => string {
  const home = AGENT_HOME;
  return (path: string) => {
    if (worktreePath && path.startsWith(`${worktreePath}/`)) {
      return path.slice(worktreePath.length + 1);
    }
    if (path.startsWith(`${home}/`)) {
      return `~/${path.slice(home.length + 1)}`;
    }
    return path;
  };
}

function firstShortString(args: Record<string, unknown>): string | null {
  for (const key of Object.keys(args).sort()) {
    if (key === "toolAction" || key === "toolSummary") continue;
    const value = args[key];
    if (typeof value === "string" && value && !value.includes("\n") && value.length <= 200) {
      return value;
    }
  }
  return null;
}

function str(value: unknown): string | undefined {
  return typeof value === "string" ? value : undefined;
}
