import { homedir } from "node:os";
import { withoutSideChatContext } from "./conversation";
import type { FinishedRunRow, K9Database } from "./db";
import { getFollowupHistory, isSelfAuthoredPR } from "./engine";
import { TYPED_MAX_CHARS } from "./memory-prompt";
import { tryScopeConfigForTask } from "./projects";
import { parseRelatedPRs } from "./prompts";
import { scrubOutput } from "./repo-reader";
import { RETRY_INSTRUCTION } from "./rex";
import { readRunTranscript, type TranscriptRow } from "./transcript";
import type { K9Config, ProjectConfig, RepoScopedConfig, TaskRecord, WorkbenchMessage } from "./types";
import { typedAnswer } from "./workbench-thread";

export interface MemoryEpisode {
  id: string;
  run_id: number;
  task_id: string;
  repo_key: string;
  run: string;
  at: string;
  command: string;
  exit_code: number;
  output: string;
  remark: string;
  fix: string;
  count: number;
}

export interface MemoryLine {
  id: string;
  task_id: string | null;
  repo_key: string | null;
  at: string;
  where: "terminal" | "app" | "workbench";
  text: string;
  context: string;
}

export interface OwnRun {
  id: number;
  repo_key: string;
  started_at: string;
  memory_ids: number[];
}

export interface MemoryWindow {
  episodes: MemoryEpisode[];
  lines: MemoryLine[];
  runs: OwnRun[];
  readUntil: string;
}

interface RunSource {
  run: FinishedRunRow;
  task: TaskRecord;
  config: RepoScopedConfig;
}

type Scrub = (text: string) => string;

const LATE_LINE_MS = 4 * 24 * 60 * 60_000;
const WINDOW_MAX_CHARS = 120_000;
const FIX_WINDOW = 12;
const SAME_SCRIPT_OVERLAP = 0.3;
const EPISODES_PER_RUN = 12;
const COMMAND_CHARS = 400;
const OUTPUT_CHARS = 700;
const OUTPUT_LINE_CHARS = 220;
const REMARK_CHARS = 260;
const CONTEXT_CHARS = 300;

const MASKED_EXIT = /[|;\n]/;
const MASKED_ERROR = /^(?:fatal|error): |^[^"'(\n]{0,60}: (?:command not found|unknown command)|^\S+: error: /m;
const SCRIPT_ERROR = /^Traceback \(most recent call last\)|^(?:\w+\.)*[A-Z]\w*Error: |^unknown (?:option|command)\b/m;
const ERROR_LINE =
  /error|fatal|unknown (?:command|option)|not found|no such file|usage:|refus|denied|failed|cannot|unable|traceback|timed out|timeout|invalid|exists/i;
const HEREDOC = /<<-?\s*(['"]?)(\w+)\1[\s\S]*?(?:\n\2\b|$)/g;
const QUOTED = /'[^']*'|"(?:\\[\s\S]|[^"\\])*"/g;
const RUNNER = /^(?:python[\d.]*|bash|sh|zsh|node|bun|ruby|uv)$/;
const HELP = /(?:^|\s)(?:--help|-h)(?:\s|$)/;
const NOT_RUN = /^(?:#.*|done|fi|esac|[})]+)?$/;
const PASSES_ON_EXIT = /^(?:exit|return|wait)\b/;
const STOPS_ON_ERROR = /\bset -\w*e/;
const COMMAND_LINE = /^(?:!|\/[\w:-]+(?:\s|$))/;
const CLAUDE_BACKGROUND = /running in background with ID|moved to the background \(ID/;
const CLAUDE_SCRATCH = /(?:\/private)?\/tmp\/claude-\d+\/[^\s/'"]+\/[0-9a-f]{8}-[0-9a-f-]{27}/g;
const OUTSIDE_PROGRAMS = new Set(["gh", "curl", "wget"]);
const GIT_READS = new Set(["status", "diff", "log", "show", "branch", "rev-parse", "grep", "blame"]);
const PREFIXES = new Set(
  "sudo env time nohup exec command xcrun npx bunx uvx then do else if while until ! { (".split(" ")
);
const QUIET_PROGRAMS = new Set(
  "cd echo printf cat ls grep rg head tail sed awk test [ [[ true false sleep export set unset wc sort uniq find tee tr cut pwd which mkdir cp mv rm touch chmod ln stat for done fi esac case wait kill xargs local source . read basename dirname date file diff k9 exit return trap shift eval ps lsof pgrep pkill seq".split(
    " "
  )
);

function wordSet(text: string): Set<string> {
  return new Set(text.toLowerCase().match(/[a-z0-9_-]{3,}|[\u4e00-\u9fff]/g) ?? []);
}

export function wordOverlap(left: string, right: string): number {
  const a = wordSet(left);
  const b = wordSet(right);
  const shared = [...a].filter((word) => b.has(word)).length;
  return shared / Math.max(1, a.size + b.size - shared);
}

function squash(value: string): string {
  return value.replace(/\s+/g, " ").trim();
}

function clip(value: string, max: number): string {
  return value.length > max ? `${value.slice(0, max - 1)}…` : value;
}

function bareCommand(command: string): string {
  return command
    .replace(HEREDOC, "\n")
    .replace(QUOTED, (part) => (/^["'][\w./~-]+["']$/.test(part) ? part.slice(1, -1) : "_"));
}

function simpleCommands(command: string): Array<{ name: string; rest: string[] }> {
  return bareCommand(command)
    .split(/\|\||&&|[|;\n&()`]/)
    .flatMap((part) => {
      let words = part.trim().split(/\s+/).filter(Boolean);
      while (words.length > 0 && (/^\w+=/.test(words[0]) || PREFIXES.has(words[0]))) words = words.slice(1);
      if (words[0] === "timeout") {
        words = words.slice(words.findIndex((word, index) => index > 0 && !/^[-\d]/.test(word)));
      }
      const name = words[0]?.split("/").pop();
      return name ? [{ name, rest: words.slice(1) }] : [];
    });
}

function onlyQuietPartFailed(command: string): boolean {
  if (STOPS_ON_ERROR.test(command)) {
    return false;
  }
  const last = bareCommand(command.replace(/\\\n/g, " "))
    .replace(/(&&|\|)\s*\n/g, "$1 ")
    .split(/[;\n]/)
    .map((part) => part.trim())
    .findLast((part) => !NOT_RUN.test(part));
  if (!last || PASSES_ON_EXIT.test(last)) {
    return false;
  }
  const exiting = last.split(/&&|\|\|/).map((step) => (command.includes("pipefail") ? step : (step.split("|").pop() ?? "")));
  return exiting.flatMap(simpleCommands).every(({ name }) => QUIET_PROGRAMS.has(name));
}

function commandPrograms(command: string): Set<string> {
  const programs = new Set<string>();
  for (let { name, rest } of simpleCommands(command)) {
    if (!/^[A-Za-z][\w.+-]*$/.test(name) || QUIET_PROGRAMS.has(name)) continue;
    if (RUNNER.test(name)) {
      const script = rest.findIndex((word) => /^[^-].*\.\w{2,4}$/.test(word));
      if (script >= 0) {
        name = rest[script].split("/").pop() ?? name;
        rest = rest.slice(script + 1);
      }
    }
    if (name === "git" && rest[0] === "-C") rest = rest.slice(2);
    if (name === "git" && GIT_READS.has(rest[0] ?? "")) continue;
    const verb = rest.find((word) => !word.startsWith("-"));
    programs.add(verb && /^[a-z][\w:-]{1,30}$/.test(verb) ? `${name} ${verb}` : name);
  }
  return programs;
}

function errorExcerpt(output: string): string {
  const lines = output.split("\n").map(squash).filter(Boolean);
  const hits = lines.filter((line) => ERROR_LINE.test(line));
  const picked = hits.length > 0 ? [...hits.slice(0, 2), ...hits.slice(-1), ...lines.slice(-1)] : lines.slice(-3);
  return clip([...new Set(picked)].map((line) => clip(line, OUTPUT_LINE_CHARS)).join("\n"), OUTPUT_CHARS);
}

function commandOf(row: TranscriptRow): string {
  return row.detail || row.title || "";
}

function failureCode(row: TranscriptRow): number | null {
  const command = commandOf(row);
  const output = row.output ?? "";
  if (row.status === "failed") {
    const real = !onlyQuietPartFailed(command) || MASKED_ERROR.test(output) || SCRIPT_ERROR.test(output);
    return (real && row.exit_code) || null;
  }
  return row.status === "done" && MASKED_EXIT.test(command) && MASKED_ERROR.test(output) ? 0 : null;
}

function sharesProgram(row: TranscriptRow, failed: string, programs: Set<string>): boolean {
  const command = commandOf(row);
  const shared = [...commandPrograms(command)].filter((name) => programs.has(name));
  return shared.some((name) => !RUNNER.test(name)) || (shared.length > 0 && wordOverlap(command, failed) >= SAME_SCRIPT_OVERLAP);
}

function findFix(rows: TranscriptRow[], index: number, programs: Set<string>): string {
  const failed = squash(commandOf(rows[index]));
  const next = rows
    .slice(index + 1)
    .filter((row) => row.kind === "command")
    .slice(0, FIX_WINDOW);
  const fix = next.find(
    (row) =>
      row.status === "done" &&
      failureCode(row) === null &&
      !HELP.test(commandOf(row)) &&
      !CLAUDE_BACKGROUND.test(row.output ?? "") &&
      squash(commandOf(row)) !== failed &&
      sharesProgram(row, failed, programs)
  );
  return fix ? commandOf(fix) : "";
}

function runEpisodes(source: RunSource, rows: TranscriptRow[], scrub: Scrub): Omit<MemoryEpisode, "id">[] {
  const { run, task, config } = source;
  const episodes = new Map<string, Omit<MemoryEpisode, "id">>();
  rows.forEach((row, index) => {
    const exitCode = row.kind === "command" ? failureCode(row) : null;
    if (exitCode === null) return;
    const command = commandOf(row);
    const programs = commandPrograms(command);
    if (programs.size === 0 || [...programs].some((name) => OUTSIDE_PROGRAMS.has(name.split(" ")[0]))) return;
    const output = errorExcerpt(scrub(row.output ?? ""));
    const key = `${[...programs].sort().join()}|${output.replace(/[0-9a-f-]{8,}|\d+|\/\S+/gi, "#").slice(0, 120)}`;
    const known = episodes.get(key);
    if (known) {
      known.count += 1;
      return;
    }
    const remark = rows.slice(index + 1).find((next) => next.type === "text" || next.kind === "command");
    episodes.set(key, {
      run_id: run.id,
      task_id: task.id,
      repo_key: config.repo_key,
      run: `${run.kind}, ${run.engine ?? "agent"}`,
      at: row.at ?? run.finished_at,
      command: clip(squash(scrub(command)), COMMAND_CHARS),
      exit_code: exitCode,
      output,
      remark: remark?.type === "text" ? clip(squash(scrub(remark.text ?? "")), REMARK_CHARS) : "",
      fix: clip(squash(scrub(findFix(rows, index, programs))), COMMAND_CHARS),
      count: 1,
    });
  });
  return [...episodes.values()].slice(0, EPISODES_PER_RUN);
}

function typedText(raw: string): string | null {
  const own = withoutSideChatContext(raw);
  if (own === RETRY_INSTRUCTION || /PROMPT\.md carefully/.test(own)) {
    return null;
  }
  const text = own
    .replace(/```[\s\S]*?(?:```|$)/g, " ")
    .replace(/^>.*$/gm, " ")
    .replace(/\[(?:Pasted text|Image|Attached file)[^\]]*\]/g, " ")
    .trim();
  return !text || text.length > TYPED_MAX_CHARS || COMMAND_LINE.test(text) ? null : text;
}

function typedRows(source: RunSource, rows: TranscriptRow[], scrub: Scrub): Omit<MemoryLine, "id">[] {
  const lines: Omit<MemoryLine, "id">[] = [];
  let said = "";
  for (const row of rows) {
    if (row.type === "text") said = row.text ?? "";
    const text = row.type === "user" && row.at ? typedText(row.text ?? "") : null;
    if (text === null) continue;
    lines.push({
      task_id: source.task.id,
      repo_key: source.config.repo_key,
      at: row.at!,
      where: "terminal",
      text: scrub(text),
      context: lastWords(said, scrub),
    });
  }
  return lines;
}

function lastWords(text: string, scrub: Scrub): string {
  const clean = squash(scrub(text));
  return clean.length > CONTEXT_CHARS ? `…${clean.slice(-CONTEXT_CHARS)}` : clean;
}

function scrubber(roots: string[]): Scrub {
  const ordered = [...new Set(roots.filter((root) => root.length > 1))].sort((a, b) => b.length - a.length);
  const encodedHome = homedir().replace(/[^A-Za-z0-9]/g, "-");
  return (text) =>
    scrubOutput(text.replace(CLAUDE_SCRATCH, "<scratch>").replaceAll(encodedHome, "-home"), ordered);
}

function runScrubber({ task, config }: RunSource): Scrub {
  return scrubber([task.worktree_path ?? "", config.repo_path]);
}

async function runRows(config: K9Config, db: K9Database, { run, task }: RunSource, changedSinceMs: number): Promise<TranscriptRow[]> {
  return (await readRunTranscript(config, db, task, run.id, changedSinceMs))?.rows ?? [];
}

function runsOwnCode(db: K9Database, { run, task, config }: RunSource): boolean {
  if (task.kind === "pr") {
    return isSelfAuthoredPR(config, task.author);
  }
  const triesFixes = task.kind === "issue_bug" || run.kind === "implement";
  const offered = parseRelatedPRs(task.related_prs_json).some((pr) => pr.state !== "MERGED" && !isSelfAuthoredPR(config, pr.author));
  if (task.existing_fix_ref || (triesFixes && offered)) {
    return false;
  }
  if (!task.base_branch || task.base_branch === config.base_branch) {
    return true;
  }
  const parent = db
    .listTasks(true)
    .find((other) => other.kind === "pr" && other.repo_key === task.repo_key && other.head_ref_name === task.base_branch);
  return parent !== undefined && isSelfAuthoredPR(config, parent.author);
}

function finishedRuns(config: K9Config, db: K9Database, project: ProjectConfig, since: string, until: string): RunSource[] {
  const seen = new Map<string, number>();
  const rows = db.listFinishedRuns(since, until);
  for (const run of rows) {
    const key = `${run.kind}|${run.started_at}`;
    seen.set(key, Math.min(seen.get(key) ?? run.id, run.id));
  }
  return rows.flatMap((run) => {
    const task = seen.get(`${run.kind}|${run.started_at}`) === run.id ? db.getTask(run.task_id) : null;
    const scope = task ? tryScopeConfigForTask(config, task) : null;
    return task && scope?.project.id === project.id ? [{ run, task, config: scope }] : [];
  });
}

function appLines(config: K9Config, db: K9Database, project: ProjectConfig, since: string, until: string): Omit<MemoryLine, "id">[] {
  const lines: Omit<MemoryLine, "id">[] = [];
  for (const taskId of db.listTaskIdsWithFollowups(since)) {
    const task = db.getTask(taskId);
    const scope = task ? tryScopeConfigForTask(config, task) : null;
    if (!task || scope?.project.id !== project.id) continue;
    const scrub = scrubber([task.worktree_path ?? "", scope.repo_path]);
    let said = "";
    for (const message of getFollowupHistory(taskId)) {
      if (message.role === "assistant") said = message.content || said;
      if (!message.typed || message.createdAt <= since || message.createdAt > until) continue;
      const text = typedText(message.content);
      if (text === null) continue;
      lines.push({
        task_id: task.id,
        repo_key: scope.repo_key,
        at: message.createdAt,
        where: "app",
        text: scrub(text),
        context: lastWords(said, scrub),
      });
    }
  }
  return lines;
}

function workbenchLines(config: K9Config, db: K9Database, project: ProjectConfig, since: string, until: string): Omit<MemoryLine, "id">[] {
  const lines: Omit<MemoryLine, "id">[] = [];
  const scrub = scrubber(project.repos.map((repo) => repo.repo_path));
  for (const session of db.listWorkbenchSessionsUpdatedSince(since)) {
    let said = "";
    const messages = JSON.parse(session.messages_json) as WorkbenchMessage[];
    for (const message of messages) {
      if (message.role === "assistant") said = message.text || said;
      if (message.role !== "user" || message.created_at <= since || message.created_at > until) continue;
      const attached = (message.task_ids ?? []).flatMap((id) => {
        const task = db.getTask(id);
        const scope = task ? tryScopeConfigForTask(config, task) : null;
        return task && scope ? [{ task, scope }] : [];
      });
      const only = attached.length === 1 ? attached[0] : null;
      const shared = new Set(attached.map(({ scope }) => scope.project.id)).size === 1 ? attached[0].scope.project.id : null;
      const projectId = shared ?? session.project_id ?? (config.projects.length === 1 ? config.projects[0].id : null);
      const typed = message.answers ? typedAnswer(messages, message) : message.text;
      const text = projectId === project.id ? typedText(typed) : null;
      if (text === null) continue;
      lines.push({
        task_id: only?.task.id ?? null,
        repo_key: only?.scope.repo_key ?? null,
        at: message.created_at,
        where: "workbench",
        text: scrub(text),
        context: lastWords(said, scrub),
      });
    }
  }
  return lines;
}

function numbered(lines: Omit<MemoryLine, "id">[]): MemoryLine[] {
  const seen = new Set<string>();
  return lines
    .sort((a, b) => a.at.localeCompare(b.at))
    .filter((line) => {
      const key = `${line.at}|${line.text}`;
      return !seen.has(key) && Boolean(seen.add(key));
    })
    .map((line, index) => ({ ...line, id: `L${index + 1}` }));
}

function earlier(iso: string, ms: number): string {
  return new Date(Date.parse(iso) - ms).toISOString();
}

export async function collectTypedLines(
  config: K9Config,
  db: K9Database,
  project: ProjectConfig,
  since: string,
  until: string
): Promise<MemoryLine[]> {
  const lines = [...appLines(config, db, project, since, until), ...workbenchLines(config, db, project, since, until)];
  for (const source of finishedRuns(config, db, project, earlier(since, LATE_LINE_MS), until)) {
    const inWindow = source.run.finished_at > since;
    const rows = await runRows(config, db, source, inWindow ? 0 : Date.parse(since));
    const typed = typedRows(source, rows, runScrubber(source));
    lines.push(...typed.filter((line) => line.at <= until && (inWindow || line.at > since)));
  }
  return numbered(lines);
}

export async function collectMemoryWindow(
  config: K9Config,
  db: K9Database,
  project: ProjectConfig,
  since: string,
  until: string
): Promise<MemoryWindow> {
  const episodes: MemoryEpisode[] = [];
  const runs: OwnRun[] = [];
  let readUntil = until;
  let chars = 0;
  let previous = since;
  for (const source of finishedRuns(config, db, project, since, until)) {
    const { run, task } = source;
    if (chars > WINDOW_MAX_CHARS && run.finished_at !== previous) {
      readUntil = previous;
      break;
    }
    previous = run.finished_at;
    if (!runsOwnCode(db, source)) continue;
    runs.push({
      id: run.id,
      repo_key: source.config.repo_key,
      started_at: run.started_at,
      memory_ids: JSON.parse(run.memory_ids ?? "[]") as number[],
    });
    for (const episode of runEpisodes(source, await runRows(config, db, source, 0), runScrubber(source))) {
      episodes.push({ ...episode, id: `E${episodes.length + 1}` });
      chars += episode.command.length + episode.output.length + episode.remark.length + episode.fix.length + 80;
    }
  }
  return { episodes, runs, readUntil, lines: await collectTypedLines(config, db, project, since, readUntil) };
}
