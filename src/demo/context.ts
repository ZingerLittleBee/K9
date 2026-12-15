import { Database } from "bun:sqlite";
import { copyFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { loadConfig } from "../core/config";
import { K9Database } from "../core/db";
import { appendDecisionEntry } from "../core/decision-log";
import {
  DEMO_AGENT_HOME,
  DEMO_REX_DIR,
  DEMO_SIMULATOR_DIR,
  DEMO_STATE_PATH,
  type DemoState,
} from "../core/demo";
import { refreshDecisionBriefs, reconcileTaskScreenshotCounts } from "../core/engine";
import { DB_PATH, K9_HOME, LOG_PATH, PROJECTS_DIR, RUNS_DIR, WORKBENCH_IMAGES_DIR } from "../core/paths";
import { getRunDir, getRunHistoryDir } from "../core/prompts";
import { renderHtmlReport } from "../core/report";
import type {
  AgentSessionKind,
  ApiUsagePurpose,
  CommentActivityEntry,
  DraftKind,
  FollowupMessage,
  RexSessionInfo,
  RunKind,
  RunRequester,
  RunResult,
  RunStatus,
  TaskKind,
  TaskRecord,
  TaskStatus,
  VerifierVerdict,
  WorkbenchActivity,
  WorkbenchImage,
  WorkbenchMessage,
} from "../core/types";
import { usageCost } from "../core/usage";
import {
  DEMO_LOGIN,
  IOS_RUNTIME,
  REX_DEV_SESSION,
  REX_K9_SESSION,
  SIMULATORS,
  projectOfRepo,
  providerByName,
  repoByKey,
  type ScreenAsset,
} from "./world";

export const ASSETS_DIR = join(import.meta.dir, "assets");

export type Ago = string;

const AGO_PATTERN = /(\d+(?:\.\d+)?)([dhms])/g;
const UNIT_MS: Record<string, number> = { d: 86_400_000, h: 3_600_000, m: 60_000, s: 1000 };

export type TaskFields = Partial<
  Omit<TaskRecord, "id" | "repo_key" | "kind" | "number" | "title" | "url" | "author" | "status" | "created_at" | "updated_at" | "started_at" | "finished_at">
>;

export interface CommentSeed {
  id: string;
  kind: CommentActivityEntry["kind"];
  author: string;
  at: Ago;
  url: string;
  body: string;
  state?: CommentActivityEntry["state"];
  path?: string;
}

export interface TaskSeed {
  id: string;
  repo: string;
  kind: TaskKind;
  number: number;
  title: string;
  author: string;
  status: TaskStatus;
  created: Ago;
  updated: Ago;
  started?: Ago;
  finished?: Ago;
  lastActivity?: Ago;
  url?: string;
  baseBranch?: string;
  fields?: TaskFields;
}

export interface RunSeed {
  task: string;
  kind: RunKind;
  status: RunStatus;
  requestedBy: RunRequester;
  engine: string;
  created: Ago;
  started?: Ago;
  finished?: Ago;
  request?: Record<string, unknown>;
  result?: RunResult & Record<string, unknown>;
  headSha?: string;
  patchId?: string;
  verdict?: VerifierVerdict;
  transcript?: AgentTranscript;
}

export interface DecisionSeed {
  at: Ago;
  phase: string;
  decision: string;
  why: string;
  evidence?: string;
  result?: string;
}

export interface FollowupSeed {
  role: "user" | "assistant";
  at: Ago;
  content: string;
  attachments?: string[];
  status?: "queued" | "running" | "done" | "failed";
  commitSha?: string | null;
  newScreenshots?: string[];
  engine?: string | null;
  source?: RunRequester;
  runId?: number;
  runKind?: string;
}

export interface DraftSeed {
  task: string;
  targetType: "pr" | "issue";
  targetNumber: number;
  kind: DraftKind;
  body: string;
  created: Ago;
}

export interface RexWindowSeed {
  session: "k9" | "dev";
  windowId: string;
  blockId: string;
  label: string;
  ansi: string;
  task?: string;
  focused?: boolean;
}

export interface SimulatorLeaseSeed {
  udid: string;
  task?: string;
  leasedAt?: Ago;
  screen?: ScreenAsset;
}

export type WorkbenchMessageSeed = Omit<WorkbenchMessage, "id" | "created_at"> & { at: Ago };

export interface WorkbenchSeed {
  id: string;
  title: string;
  project: string | null;
  status: "active" | "archived";
  created: Ago;
  updated: Ago;
  messages: WorkbenchMessageSeed[];
  activity?: {
    phase: WorkbenchActivity["phase"];
    toolName?: string;
    detail?: string;
    step: number;
    started: Ago;
    turnStarted: Ago;
  };
}

export interface UsageSeed {
  at: Ago;
  provider: string;
  purpose: ApiUsagePurpose;
  input: number;
  output: number;
  cacheRead?: number;
  cacheWrite?: number;
  reasoning?: number;
  task?: string | null;
  session?: string | null;
  project?: string | null;
  ok?: boolean;
}

interface TranscriptLine {
  atMs: number;
  record: Record<string, unknown>;
}

export abstract class AgentTranscript {
  readonly lines: TranscriptLine[] = [];
  constructor(
    readonly kind: AgentSessionKind,
    readonly sessionId: string,
    readonly cwd: string,
    readonly startMs: number
  ) {}
  protected at(offsetSec: number): number {
    return this.startMs + Math.round(offsetSec * 1000);
  }
  abstract relativePath(): string;
  toJsonl(): string {
    return this.lines
      .slice()
      .sort((a, b) => a.atMs - b.atMs)
      .map((line) => JSON.stringify(line.record))
      .join("\n")
      .concat("\n");
  }
}

export interface ToolOutcome {
  output: string;
  error?: boolean;
  after?: number;
}

export class ClaudeTranscript extends AgentTranscript {
  private counter = 0;
  private toolCounter = 0;
  constructor(sessionId: string, cwd: string, startMs: number) {
    super("claude", sessionId, cwd, startMs);
  }
  relativePath(): string {
    return join(".claude", "projects", this.cwd.replace(/[^A-Za-z0-9]/g, "-"), `${this.sessionId}.jsonl`);
  }
  private uuid(): string {
    this.counter += 1;
    const hex = hashHex(`${this.sessionId}:${this.counter}`, 32);
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-a${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
  }
  private push(type: "user" | "assistant", offsetSec: number, content: unknown): void {
    const atMs = this.at(offsetSec);
    this.lines.push({
      atMs,
      record: {
        type,
        uuid: this.uuid(),
        timestamp: new Date(atMs).toISOString(),
        sessionId: this.sessionId,
        cwd: this.cwd,
        isSidechain: false,
        message: { role: type, content },
      },
    });
  }
  instruction(text: string, offsetSec = 0): this {
    this.push("user", offsetSec, text);
    return this;
  }
  user(text: string, offsetSec: number): this {
    this.push("user", offsetSec, [{ type: "text", text }]);
    return this;
  }
  thinking(text: string, offsetSec: number): this {
    this.push("assistant", offsetSec, [{ type: "thinking", thinking: text }]);
    return this;
  }
  say(text: string, offsetSec: number): this {
    this.push("assistant", offsetSec, [{ type: "text", text }]);
    return this;
  }
  tool(name: string, input: Record<string, unknown>, offsetSec: number, outcome?: ToolOutcome): this {
    this.toolCounter += 1;
    const id = `toolu_${hashHex(`${this.sessionId}:tool:${this.toolCounter}`, 24)}`;
    this.push("assistant", offsetSec, [{ type: "tool_use", id, name, input }]);
    if (outcome) {
      this.push("user", offsetSec + (outcome.after ?? 1.5), [
        { type: "tool_result", tool_use_id: id, content: outcome.output, is_error: outcome.error === true },
      ]);
    }
    return this;
  }
}

export class AgyTranscript extends AgentTranscript {
  private step = 0;
  constructor(sessionId: string, cwd: string, startMs: number) {
    super("agy", sessionId, cwd, startMs);
  }
  relativePath(): string {
    return join(".gemini", "antigravity-cli", "brain", this.sessionId, ".system_generated", "logs", "transcript_full.jsonl");
  }
  private push(type: string, offsetSec: number, fields: Record<string, unknown>): void {
    const atMs = this.at(offsetSec);
    this.lines.push({
      atMs,
      record: { type, step_index: this.step++, created_at: new Date(atMs).toISOString(), ...fields },
    });
  }
  instruction(text: string, offsetSec = 0): this {
    this.push("USER_INPUT", offsetSec, { content: text });
    return this;
  }
  user(text: string, offsetSec: number): this {
    this.push("USER_INPUT", offsetSec, { content: `<USER_REQUEST>${text}</USER_REQUEST>` });
    return this;
  }
  respond(
    offsetSec: number,
    response: { thinking?: string; content?: string; tools?: Array<{ name: string; args: Record<string, unknown> }> }
  ): this {
    this.push("PLANNER_RESPONSE", offsetSec, {
      thinking: response.thinking ?? "",
      content: response.content ?? "",
      tool_calls: response.tools ?? [],
    });
    return this;
  }
  result(offsetSec: number, output: string, options?: { exitCode?: number; error?: boolean; command?: boolean }): this {
    const exitCode = options?.exitCode;
    const startedAt = new Date(this.at(offsetSec) - 1500).toISOString();
    const completedAt = new Date(this.at(offsetSec)).toISOString();
    const body =
      options?.command || exitCode !== undefined
        ? `Command exited with code ${exitCode ?? 0}\nCommand output:\n${output}`
        : output;
    this.push("GENERIC", offsetSec, {
      content: `Created At: ${startedAt}\nCompleted At: ${completedAt}\n${body}`,
      status: options?.error ? "ERROR" : "DONE",
      ...(exitCode !== undefined ? { exit_code: exitCode } : {}),
    });
    return this;
  }
}

export interface TaskTimes {
  created: string;
  updated: string;
}

export function hashHex(input: string, length: number): string {
  let out = "";
  let seed = 0;
  while (out.length < length) {
    out += new Bun.CryptoHasher("sha256").update(`${seed}:${input}`).digest("hex");
    seed += 1;
  }
  return out.slice(0, length);
}

export function stripAnsi(text: string): string {
  return text.replace(/\u001b\[[0-9;?]*[ -/]*[@-~]|\u001b\][^\u0007]*\u0007/g, "").replace(/\r/g, "");
}

export function sha(label: string): string {
  return hashHex(`sha:${label}`, 40);
}

export function pngSize(path: string): { width: number; height: number } {
  const bytes = readFileSync(path);
  return { width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20) };
}

export class SeedContext {
  readonly now = Date.now();
  readonly home = K9_HOME;
  readonly runsDir = RUNS_DIR;
  readonly db: K9Database;
  private readonly raw: Database;
  private readonly taskTimes = new Map<string, TaskTimes>();
  private readonly reportTasks = new Set<string>();
  private readonly draftTimes: Array<{ id: number; created: string }> = [];
  private readonly workbenchTimes = new Map<string, TaskTimes>();
  private readonly activities: Record<string, WorkbenchActivity> = {};
  private readonly rexWindows: RexWindowSeed[] = [];
  private readonly logLines: Array<{ atMs: number; message: string }> = [];
  private idCounter = 0;
  serverStartedAgo: Ago = "2d5h";
  lastTickAgo: Ago = "48s";

  constructor() {
    this.db = new K9Database();
    this.raw = new Database(DB_PATH);
    this.raw.exec("PRAGMA busy_timeout = 5000");
  }

  ms(ago: Ago): number {
    if (ago === "now") return this.now;
    let total = 0;
    let matched = false;
    for (const match of ago.matchAll(AGO_PATTERN)) {
      total += Number(match[1]) * UNIT_MS[match[2]];
      matched = true;
    }
    if (!matched) throw new Error(`Bad relative time "${ago}"`);
    return this.now - Math.round(total);
  }

  iso(ago: Ago): string {
    return new Date(this.ms(ago)).toISOString();
  }

  commentActivity(readAt: Ago, comments: CommentSeed[]): TaskFields {
    const entries: CommentActivityEntry[] = comments
      .map((comment) => ({
        id: comment.id,
        kind: comment.kind,
        author: comment.author,
        created_at: this.iso(comment.at),
        url: comment.url,
        body: comment.body,
        state: comment.state ?? null,
        path: comment.path ?? null,
        source: null,
      }))
      .sort((a, b) => Date.parse(b.created_at) - Date.parse(a.created_at));
    const cursor = this.ms(readAt);
    return {
      comments_read_at: this.iso(readAt),
      comments_scanned_at: entries[0]?.created_at ?? null,
      latest_comment_at: entries[0]?.created_at ?? null,
      latest_comment_author: entries[0]?.author ?? null,
      unread_comment_count: entries.filter((entry) => Date.parse(entry.created_at) > cursor).length,
      comment_activity_json: entries.length > 0 ? JSON.stringify(entries) : null,
    };
  }

  worktree(repoKey: string, name: string): string {
    return join(this.home, "worktrees", repoKey, name);
  }

  repoPath(repoKey: string): string {
    return join(this.home, "repos", repoKey);
  }

  githubUrl(repoKey: string, kind: "pull" | "issues", number: number): string {
    return `https://github.com/${repoByKey(repoKey).slug}/${kind}/${number}`;
  }

  followupId(role: "user" | "assistant", ago: Ago): string {
    this.idCounter += 1;
    const rand = hashHex(`followup:${this.idCounter}`, 6);
    return `${role === "user" ? "u" : "a"}-${this.ms(ago)}-${rand}`;
  }

  task(seed: TaskSeed): TaskRecord {
    const repo = repoByKey(seed.repo);
    const url =
      seed.url ??
      (seed.kind === "local" || seed.number <= 0
        ? `file://${seed.fields?.worktree_path ?? this.worktree(seed.repo, seed.id)}`
        : this.githubUrl(seed.repo, seed.kind === "pr" ? "pull" : "issues", seed.number));
    this.db.upsertTask({
      id: seed.id,
      repo_key: seed.repo,
      base_branch: seed.baseBranch ?? repo.baseBranch,
      kind: seed.kind,
      number: seed.number,
      title: seed.title,
      url,
      author: seed.author,
      head_sha: seed.fields?.head_sha ?? null,
      status: seed.status,
      engine: seed.fields?.engine ?? null,
      summary: seed.fields?.summary ?? null,
    });
    const patch: Record<string, unknown> = { ...(seed.fields ?? {}) };
    if (seed.started) patch.started_at = this.iso(seed.started);
    if (seed.finished) patch.finished_at = this.iso(seed.finished);
    if (seed.lastActivity) patch.last_activity_at = this.iso(seed.lastActivity);
    if (Object.keys(patch).length > 0) {
      this.db.updateTask(seed.id, patch as TaskFields);
    }
    this.taskTimes.set(seed.id, { created: this.iso(seed.created), updated: this.iso(seed.updated) });
    return this.db.getTask(seed.id)!;
  }

  run(seed: RunSeed): number {
    const task = this.db.getTask(seed.task);
    if (!task) throw new Error(`Run for unknown task ${seed.task}`);
    const request: Record<string, unknown> = { ...(seed.request ?? {}) };
    const cwd = task.worktree_path ?? this.repoPath(task.repo_key ?? "");
    if (seed.transcript) {
      request.agent_session = {
        engine: seed.engine,
        kind: seed.transcript.kind,
        id: seed.transcript.sessionId,
        cwd: seed.transcript.cwd,
        resumed: false,
      };
      this.writeAgentFile(seed.transcript.relativePath(), seed.transcript.toJsonl());
    } else if (!request.agent_session) {
      request.agent_session = { engine: seed.engine, kind: null, id: null, cwd, resumed: true };
    }
    const row = this.db.createRun({
      task_id: seed.task,
      kind: seed.kind,
      requested_by: seed.requestedBy,
      engine: seed.engine,
      request,
    });
    this.db.updateRun(row.id, {
      status: seed.status,
      result_json: seed.result ? JSON.stringify(seed.result) : null,
      head_sha: seed.headSha ?? null,
      patch_id: seed.patchId ?? null,
      verdict: seed.verdict ?? null,
      started_at: seed.started ? this.iso(seed.started) : null,
      finished_at: seed.finished ? this.iso(seed.finished) : null,
    });
    this.raw.query("UPDATE runs SET created_at = ? WHERE id = ?").run(this.iso(seed.created), row.id);
    return row.id;
  }

  claudeTranscript(sessionId: string, cwd: string, start: Ago): ClaudeTranscript {
    return new ClaudeTranscript(sessionId, cwd, this.ms(start));
  }

  agyTranscript(sessionId: string, cwd: string, start: Ago): AgyTranscript {
    return new AgyTranscript(sessionId, cwd, this.ms(start));
  }

  writeAgentFile(relativePath: string, content: string): void {
    const path = join(DEMO_AGENT_HOME, relativePath);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, content, "utf8");
  }

  runFile(taskId: string, relativePath: string, content: string | Uint8Array): string {
    const path = join(getRunDir(taskId), relativePath);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, content);
    return path;
  }

  result(taskId: string, result: RunResult & Record<string, unknown>, fileName = "result.json"): void {
    this.runFile(taskId, fileName, `${JSON.stringify(result, null, 2)}\n`);
  }

  historyResult(taskId: string, runId: number, runKind: string, result: RunResult & Record<string, unknown>): string {
    const dir = getRunHistoryDir(taskId, runId, runKind);
    writeFileSync(join(dir, "result.json"), `${JSON.stringify(result, null, 2)}\n`);
    return dir;
  }

  assetPath(asset: ScreenAsset): string {
    const path = join(ASSETS_DIR, asset);
    if (!existsSync(path)) throw new Error(`Missing demo asset ${asset}`);
    return path;
  }

  screenshot(taskId: string, fileName: string, asset: ScreenAsset, historyDir?: string): void {
    const dir = historyDir ?? getRunDir(taskId);
    copyFileSync(this.assetPath(asset), join(dir, fileName));
  }

  attachment(taskId: string, fileName: string, asset: ScreenAsset): string {
    const dir = join(getRunDir(taskId), "attachments");
    mkdirSync(dir, { recursive: true });
    copyFileSync(this.assetPath(asset), join(dir, fileName));
    return `attachments/${fileName}`;
  }

  decisions(taskId: string, entries: DecisionSeed[]): void {
    const runDir = getRunDir(taskId);
    for (const entry of entries.slice().sort((a, b) => this.ms(a.at) - this.ms(b.at))) {
      appendDecisionEntry(runDir, {
        ts: this.iso(entry.at),
        phase: entry.phase,
        decision: entry.decision,
        why: entry.why,
        evidence: entry.evidence ?? "",
        result: entry.result ?? "",
      });
    }
  }

  followups(taskId: string, messages: FollowupSeed[]): FollowupMessage[] {
    const built: FollowupMessage[] = messages.map((message) => {
      const out: FollowupMessage = {
        id: this.followupId(message.role, message.at),
        role: message.role,
        content: message.content,
        attachments: message.attachments ?? [],
        createdAt: this.iso(message.at),
      };
      if (message.status) out.status = message.status;
      if (message.commitSha !== undefined) out.commitSha = message.commitSha;
      if (message.newScreenshots) out.newScreenshots = message.newScreenshots;
      if (message.engine !== undefined) out.engine = message.engine;
      if (message.source) out.source = message.source;
      if (message.runId !== undefined) out.runId = message.runId;
      if (message.runKind) out.runKind = message.runKind;
      return out;
    });
    this.runFile(taskId, "followup-history.json", `${JSON.stringify(built, null, 2)}\n`);
    this.raw
      .query("UPDATE tasks SET followup_messages_json = ? WHERE id = ?")
      .run(JSON.stringify(built.slice(-40)), taskId);
    return built;
  }

  adhocSpec(taskId: string, spec: { title: string; instructions: string; baseBranch: string; needSimulator: boolean }): void {
    this.runFile(taskId, "adhoc-spec.json", `${JSON.stringify(spec, null, 2)}\n`);
  }

  report(taskId: string): void {
    this.reportTasks.add(taskId);
  }

  draft(seed: DraftSeed): number {
    const row = this.db.createDraft({
      task_id: seed.task,
      target_type: seed.targetType,
      target_number: seed.targetNumber,
      kind: seed.kind,
      body: seed.body,
    });
    this.draftTimes.push({ id: row.id, created: this.iso(seed.created) });
    return row.id;
  }

  rexWindow(seed: RexWindowSeed): void {
    this.rexWindows.push(seed);
    mkdirSync(DEMO_REX_DIR, { recursive: true });
    writeFileSync(join(DEMO_REX_DIR, `${seed.windowId}.ansi`), seed.ansi);
    if (seed.task) {
      this.runFile(seed.task, "rex-final.log", `${stripAnsi(seed.ansi).trimEnd()}\n`);
    }
  }

  simulator(seed: SimulatorLeaseSeed): void {
    const sim = SIMULATORS.find((s) => s.udid === seed.udid);
    if (!sim) throw new Error(`Unknown demo simulator ${seed.udid}`);
    this.raw
      .query(
        "INSERT OR REPLACE INTO simulator_leases (udid, name, family, task_id, leased_at) VALUES (?, ?, ?, ?, ?)"
      )
      .run(sim.udid, sim.name, sim.family, seed.task ?? null, seed.task && seed.leasedAt ? this.iso(seed.leasedAt) : null);
    if (seed.screen) {
      mkdirSync(DEMO_SIMULATOR_DIR, { recursive: true });
      copyFileSync(this.assetPath(seed.screen), join(DEMO_SIMULATOR_DIR, `${sim.udid}.png`));
    }
  }

  workbenchImage(sessionId: string, fileName: string, asset: ScreenAsset): WorkbenchImage {
    const dir = join(WORKBENCH_IMAGES_DIR, sessionId);
    mkdirSync(dir, { recursive: true });
    const path = join(dir, fileName);
    copyFileSync(this.assetPath(asset), path);
    const { width, height } = pngSize(path);
    return { path, name: basename(fileName), width, height };
  }

  workbench(seed: WorkbenchSeed): void {
    this.db.createWorkbenchSession(seed.id, seed.title, seed.project);
    let counter = 0;
    const messages: WorkbenchMessage[] = seed.messages.map((message) => {
      counter += 1;
      const { at, ...rest } = message;
      return { ...rest, id: `${this.ms(at).toString(36)}-${counter}`, created_at: this.iso(at) } as WorkbenchMessage;
    });
    const lastAssistant = [...messages].reverse().find((m) => m.role === "assistant" && m.text.trim());
    const preview = lastAssistant
      ? lastAssistant.text
          .split("\n")
          .map((line) => line.replace(/[#*_`>]/g, "").trim())
          .find(Boolean)
          ?.slice(0, 120) ?? null
      : null;
    this.db.saveWorkbenchSession(seed.id, {
      messages_json: JSON.stringify(messages),
      history_json: "[]",
      preview,
      message_count: messages.length,
    });
    if (seed.status === "archived") {
      this.db.setWorkbenchSessionStatus(seed.id, "archived");
    }
    this.workbenchTimes.set(seed.id, { created: this.iso(seed.created), updated: this.iso(seed.updated) });
    if (seed.activity) {
      this.activities[seed.id] = {
        phase: seed.activity.phase,
        ...(seed.activity.toolName ? { tool_name: seed.activity.toolName } : {}),
        ...(seed.activity.detail ? { detail: seed.activity.detail } : {}),
        step: seed.activity.step,
        started_at: this.iso(seed.activity.started),
        turn_started_at: this.iso(seed.activity.turnStarted),
      };
    }
  }

  usage(seed: UsageSeed): void {
    const provider = providerByName(seed.provider);
    const tokens = {
      input: seed.input,
      output: seed.output,
      cacheRead: seed.cacheRead ?? 0,
      cacheWrite: seed.cacheWrite ?? 0,
      reasoning: seed.reasoning ?? 0,
    };
    const priced = usageCost(provider, tokens);
    const task = seed.task ? this.db.getTask(seed.task) : null;
    const project = seed.project !== undefined ? seed.project : task?.repo_key ? projectOfRepo(task.repo_key).id : null;
    this.db.insertApiUsage({
      created_at: this.iso(seed.at),
      provider: provider.name,
      provider_type: provider.type,
      model: provider.model,
      purpose: seed.purpose,
      project_id: project,
      task_id: seed.task ?? null,
      session_id: seed.session ?? null,
      input_tokens: tokens.input,
      output_tokens: tokens.output,
      cache_read_tokens: tokens.cacheRead,
      cache_write_tokens: tokens.cacheWrite,
      reasoning_tokens: tokens.reasoning,
      cost_usd: priced.cost_usd,
      price_source: priced.source,
      ok: seed.ok ?? true,
    });
  }

  taskTimesOf(id: string): TaskTimes | undefined {
    return this.taskTimes.get(id);
  }

  draftCreatedTimes(): ReadonlyArray<{ id: number; created: string }> {
    return this.draftTimes;
  }

  log(at: Ago, message: string): void {
    this.logLines.push({ atMs: this.ms(at), message });
  }

  projectDocument(projectId: string, markdown: string): void {
    const path = join(PROJECTS_DIR, projectId, "PROJECT.md");
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, markdown.endsWith("\n") ? markdown : `${markdown}\n`, "utf8");
  }

  meta(key: string, value: string): void {
    this.db.setMeta(key, value);
  }

  private rexSessions(): RexSessionInfo[] {
    const sessions: RexSessionInfo[] = [];
    const groups: Array<{ id: string; label: string; key: RexWindowSeed["session"] }> = [
      { id: REX_K9_SESSION, label: "k9", key: "k9" },
      { id: REX_DEV_SESSION, label: "sprout-dev", key: "dev" },
    ];
    for (const group of groups) {
      const windows = this.rexWindows.filter((w) => w.session === group.key);
      if (windows.length === 0) continue;
      const active = windows.find((w) => w.focused) ?? windows[0];
      sessions.push({
        session_id: group.id,
        label: group.label,
        active_window_id: active.windowId,
        windows: windows.map((w) => ({ window_id: w.windowId, label: w.label, focused_block_id: w.blockId })),
      });
    }
    return sessions;
  }

  finalize(): void {
    reconcileTaskScreenshotCounts(this.db);
    const config = loadConfig();
    refreshDecisionBriefs(config, this.db, true);
    for (const taskId of this.reportTasks) {
      const task = this.db.getTask(taskId);
      const resultPath = join(getRunDir(taskId), "result.json");
      if (!task || !existsSync(resultPath)) {
        throw new Error(`Report requested for ${taskId} without result.json`);
      }
      const result = JSON.parse(readFileSync(resultPath, "utf8")) as RunResult;
      const reportPath = renderHtmlReport(task, result);
      this.raw.query("UPDATE tasks SET report_path = ? WHERE id = ?").run(reportPath, taskId);
    }
    for (const [id, times] of this.taskTimes) {
      this.raw.query("UPDATE tasks SET created_at = ?, updated_at = ? WHERE id = ?").run(times.created, times.updated, id);
    }
    for (const draft of this.draftTimes) {
      this.raw.query("UPDATE drafts SET created_at = ? WHERE id = ?").run(draft.created, draft.id);
    }
    for (const [id, times] of this.workbenchTimes) {
      this.raw
        .query("UPDATE workbench_sessions SET created_at = ?, updated_at = ? WHERE id = ?")
        .run(times.created, times.updated, id);
    }
    this.db.setMeta("last_tick_at", this.iso(this.lastTickAgo));

    const lastAt = new Map<string, number>();
    const lines = this.logLines
      .slice()
      .sort((a, b) => a.atMs - b.atMs)
      .filter((line) => {
        const previous = lastAt.get(line.message);
        lastAt.set(line.message, line.atMs);
        return previous === undefined || line.atMs - previous >= 5_000;
      })
      .map((line) => `[${new Date(line.atMs).toISOString()}] ${line.message}`);
    mkdirSync(dirname(LOG_PATH), { recursive: true });
    writeFileSync(LOG_PATH, lines.length ? `${lines.join("\n")}\n` : "", "utf8");

    const state: DemoState = {
      version: 1,
      seeded_at: new Date(this.now).toISOString(),
      server_started_at: this.iso(this.serverStartedAgo),
      github_login: DEMO_LOGIN,
      rex_sessions: this.rexSessions(),
      simulator_catalog: {
        devices: SIMULATORS.map((sim) => ({
          udid: sim.udid,
          name: sim.name,
          state: "Booted",
          isAvailable: true,
          deviceTypeIdentifier: sim.deviceType,
          runtime: IOS_RUNTIME.identifier,
        })),
        deviceTypes: SIMULATORS.map((sim) => ({
          identifier: sim.deviceType,
          name: sim.name,
          productFamily: sim.family === "ipad" ? "iPad" : "iPhone",
        })),
        runtimes: [
          {
            identifier: IOS_RUNTIME.identifier,
            name: IOS_RUNTIME.name,
            version: IOS_RUNTIME.version,
            platform: "iOS",
            isAvailable: true,
            supportedDeviceTypes: SIMULATORS.map((sim) => ({
              identifier: sim.deviceType,
              name: sim.name,
              productFamily: sim.family === "ipad" ? "iPad" : "iPhone",
            })),
          },
        ],
      },
      workbench_activity: this.activities,
    };
    writeFileSync(DEMO_STATE_PATH, `${JSON.stringify(state, null, 2)}\n`, "utf8");
    this.raw.close();
    this.db.close();
  }
}

export function rexId(prefix: "window" | "block", label: string): string {
  const hex = hashHex(`${prefix}:${label}`, 32);
  return `${prefix}:01a28b4c-${hex.slice(0, 4)}-7${hex.slice(5, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 24)}`;
}
