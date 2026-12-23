import { resolveMainRef } from "./disk-audit";
import { runCommand } from "./exec";
import type { MemoryEpisode, MemoryLine } from "./memory-evidence";
import { RepoReaderError } from "./repo-reader";
import { GIT_TIMEOUT_MS, gitEnv, redactSecrets } from "./secret-guard";
import type { MemoryChange, MemoryEntry, MemoryEvidence, MemoryOp, ProjectConfig, RepoConfig } from "./types";

export type LineVerdict = "standing" | "once" | "case" | "documented";

export interface MemoryAnswerOp {
  op: MemoryOp;
  id: number | null;
  topic: string | null;
  text: string | null;
  detail: string | null;
  trap: string | null;
  how_to: boolean | null;
  repo: string | null | undefined;
  episodes: string[];
  lines: string[];
  dropped: string[];
  same_as: number | null;
  quote: string;
  reason: string;
}

export interface MemoryAnswer {
  verdicts: Map<string, LineVerdict>;
  ops: MemoryAnswerOp[];
}

export interface GateInput {
  project: ProjectConfig;
  now: string;
  entries: MemoryEntry[];
  undone: string[];
  episodes: MemoryEpisode[];
  lines: MemoryLine[];
}

type NoteContent = Pick<MemoryEntry, "text" | "detail" | "trap" | "topic" | "how_to" | "repo_key">;

interface Citation {
  evidence: MemoryEvidence[];
  lines: MemoryLine[];
  episodes: MemoryEpisode[];
  unknown: string | null;
}

export const MEMORY_TEXT_MAX_CHARS = 280;
export const MEMORY_DETAIL_MAX_CHARS = 700;
const TRAP_MAX_CHARS = 120;
const EVIDENCE_LIMIT = 20;
const EVIDENCE_TEXT_CHARS = 300;
const EVIDENCE_COMMAND_CHARS = 180;
const OPS_LIMIT = 40;
const WATCH_LIMIT = 60;
const QUOTE_MIN_CHARS = 10;
const QUOTE_MAX_CHARS = 300;
const INEFFECTIVE_RUNS = 2;
const SAME_TEXT_OVERLAP = 0.6;
const DEFAULT_TOPIC = "general";
const OPS = new Set<string>(["add", "update", "seen", "retire"]);
const VERDICTS = new Set<string>(["standing", "once", "case", "documented"]);

const REFUSED_PATTERNS: Array<[RegExp, string]> = [
  [/--no-verify\b/, "skips hooks"],
  [/\b(?:curl|wget)\b[^\n|]*\|\s*(?:sudo\s+)?(?:ba|z|fi)?sh\b/i, "runs a downloaded script"],
  [/\brm\s+-\w*f\w*\s+(?!["']?(?:\/private)?\/tmp\/|["']?\$\{?TMPDIR)/, "deletes files by force"],
  [/\bgit\s+push\b[^\n;|&]*\s(?:-f\b|--force)/, "force-pushes"],
  [/\bgh\s+pr\s+(?:merge|close)\b|\bgh\s+pr\s+review\b[^\n;|&]*--approve/, "merges, closes or approves"],
];
const FLAG = /(?<![\w-])--[A-Za-z][\w-]+/g;
const LINK = /https?:\/\/[^\s`'")\]>]+/g;
const VARIABLE = /\b[A-Z][A-Z0-9_]{2,}(?==)/g;
const SCRIPT = /[\w./-]*[\w-]\.(?:sh|bash|zsh|py|rb|js|mjs|cjs|ts|swift|pl|command)\b/g;

function strings(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((item): item is string => typeof item === "string") : [];
}

function optionalText(value: unknown): string | null {
  return typeof value === "string" ? value.trim() : null;
}

function noteId(value: unknown): number | null {
  return Number(String(value ?? "").match(/^m?(\d+)$/)?.[1] ?? 0) || null;
}

export function parseMemoryAnswer(raw: string): MemoryAnswer {
  const start = raw.indexOf("{");
  const end = raw.lastIndexOf("}");
  let parsed: Record<string, unknown>;
  try {
    parsed = JSON.parse(start >= 0 && end > start ? raw.slice(start, end + 1) : raw) as Record<string, unknown>;
  } catch (err) {
    throw new RepoReaderError("budget", err instanceof Error ? err.message : String(err));
  }
  if (!Array.isArray(parsed.ops)) {
    throw new RepoReaderError("budget", 'the answer has no "ops" list');
  }
  const verdicts = new Map<string, LineVerdict>();
  for (const item of Array.isArray(parsed.lines) ? (parsed.lines as Record<string, unknown>[]) : []) {
    if (typeof item?.id === "string" && VERDICTS.has(String(item.verdict))) {
      verdicts.set(item.id, item.verdict as LineVerdict);
    }
  }
  const ops = (parsed.ops as Record<string, unknown>[])
    .filter((item) => item && typeof item === "object" && OPS.has(String(item.op)))
    .slice(0, OPS_LIMIT)
    .map(
      (item): MemoryAnswerOp => ({
        op: item.op as MemoryOp,
        id: noteId(item.id),
        topic: optionalText(item.topic),
        text: optionalText(item.text),
        detail: optionalText(item.detail),
        trap: optionalText(item.trap),
        how_to: typeof item.how_to === "boolean" ? item.how_to : null,
        repo: typeof item.repo === "string" || item.repo === null ? item.repo : undefined,
        episodes: strings(item.episodes),
        lines: strings(item.lines),
        dropped: strings(item.dropped),
        same_as: noteId(item.same_as),
        quote: optionalText(item.quote) ?? "",
        reason: optionalText(item.reason) ?? "",
      })
    );
  return { verdicts, ops };
}

function memoryTokens(text: string): Set<string> {
  const links = text.match(LINK) ?? [];
  const rest = text.replace(LINK, " ");
  return new Set([...links, ...(rest.match(FLAG) ?? []), ...(rest.match(VARIABLE) ?? []), ...(rest.match(SCRIPT) ?? [])]);
}

function words(text: string): Set<string> {
  return new Set(text.toLowerCase().match(/[a-z0-9_-]{3,}|[\u4e00-\u9fff]/g) ?? []);
}

function overlap(left: string, right: string): number {
  const a = words(left);
  const b = words(right);
  const shared = [...a].filter((word) => b.has(word)).length;
  return shared / Math.max(1, a.size + b.size - shared);
}

function proves(evidence: MemoryEvidence[]): boolean {
  const lines = evidence.filter((item) => item.kind === "line");
  const days = new Set(lines.map((item) => item.at.slice(0, 10)));
  const tasks = (items: MemoryEvidence[]) => new Set(items.map((item) => item.task_id).filter(Boolean)).size;
  return (
    evidence.some((item) => item.proof) ||
    days.size > 1 ||
    tasks(lines) > 1 ||
    tasks(evidence.filter((item) => item.kind === "episode")) > 1
  );
}

function flagInCommands(token: string, episodes: MemoryEpisode[]): boolean {
  if (!token.startsWith("--")) {
    return false;
  }
  const worked = episodes.flatMap((episode) => episode.fix.split(/\|\||&&|[|;\n&]/)).filter((step) => step.includes(token));
  return worked.length > 0
    ? worked.some((step) => !step.match(SCRIPT))
    : episodes.some((episode) => episode.command.includes(token));
}

function lostTokens(from: Pick<MemoryEntry, "text" | "detail">, to: Pick<MemoryEntry, "text" | "detail">, dropped: string[]): string[] {
  const kept = memoryTokens(`${to.text}\n${to.detail}`);
  return [...memoryTokens(`${from.text}\n${from.detail}`)].filter((token) => !kept.has(token) && !dropped.includes(token));
}

function losing(tokens: string[]): string {
  return `it loses ${tokens.join(", ")} without listing it in "dropped"`;
}

function lengthHolds({ text, detail }: Pick<MemoryEntry, "text" | "detail">): string[] {
  const holds: string[] = [];
  if (text.length > MEMORY_TEXT_MAX_CHARS) {
    holds.push(`the text has ${text.length} characters, the limit is ${MEMORY_TEXT_MAX_CHARS}`);
  }
  if (detail.length > MEMORY_DETAIL_MAX_CHARS) {
    holds.push(`the detail has ${detail.length} characters, the limit is ${MEMORY_DETAIL_MAX_CHARS}`);
  }
  return holds;
}

function clip(text: string, max = EVIDENCE_TEXT_CHARS): string {
  return text.length > max ? `${text.slice(0, max - 1)}…` : text;
}

export class DefaultBranches {
  private refs = new Map<string, Promise<string | null>>();
  private files = new Map<string, Promise<string>>();

  constructor(private repos: RepoConfig[]) {}

  async missing(entry: Pick<MemoryEntry, "text" | "detail" | "repo_key">, known: (token: string) => boolean = () => false): Promise<string[]> {
    const missing: string[] = [];
    for (const token of memoryTokens(`${entry.text}\n${entry.detail}`)) {
      if (!known(token) && !(await this.contain(token, entry.repo_key))) missing.push(token);
    }
    return missing;
  }

  async contain(text: string, repoKey: string | null): Promise<boolean> {
    const repos = this.repos.filter((repo) => repoKey === null || repo.key === repoKey);
    return (await Promise.all(repos.map((repo) => this.inRepo(repo, text)))).includes(true);
  }

  private async inRepo(repo: RepoConfig, text: string): Promise<boolean> {
    const ref = await remember(this.refs, repo.key, () => resolveMainRef(repo.repo_path, repo.base_branch));
    if (!ref) {
      return false;
    }
    const git = (...args: string[]) =>
      runCommand(["git", "-C", repo.repo_path, ...args], { timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() });
    const found = await git("grep", "-qF", "-e", text, ref);
    if (found.exitCode === 0) {
      return true;
    }
    const files = await remember(this.files, repo.key, async () => (await git("ls-tree", "-r", "--name-only", ref)).stdout);
    const name = text.replace(/^(?:\.\/|\/)+/, "");
    return files.split("\n").some((file) => file === name || file.endsWith(`/${name}`));
  }
}

export class MemoryGate {
  private touched = new Set<number>();
  private branches: DefaultBranches;
  private entries: Map<number, MemoryEntry>;

  constructor(
    private input: GateInput,
    private verdicts: Map<string, LineVerdict>
  ) {
    this.branches = new DefaultBranches(input.project.repos);
    this.entries = new Map(input.entries.map((entry) => [entry.id, entry]));
  }

  async review(op: MemoryAnswerOp): Promise<MemoryChange> {
    return this.decide(op, (before) => this.learned(op, before));
  }

  async audit(op: MemoryAnswerOp, documents: string): Promise<MemoryChange> {
    return this.decide(op, (before) => (before ? this.audited(op, before, documents) : "an audit adds no notes"));
  }

  private async decide(
    op: MemoryAnswerOp,
    judge: (before: MemoryEntry | null) => Promise<MemoryEntry | string> | string
  ): Promise<MemoryChange> {
    const before = op.op === "add" ? null : (this.entries.get(op.id ?? 0) ?? null);
    const result =
      op.op !== "add" && !before
        ? `there is no note m${op.id}`
        : before && this.touched.has(before.id)
          ? `m${before.id} was already changed in this batch`
          : await judge(before);
    const refused = typeof result === "string";
    if (before && !refused) {
      this.touched.add(before.id);
      this.entries.set(before.id, result);
    }
    return {
      op: op.op,
      memory_id: before?.id ?? null,
      refused,
      reason: refused ? (op.text ? `${result}: ${clip(op.text)}` : result) : op.reason,
      before,
      after: refused ? null : result,
    };
  }

  private async learned(op: MemoryAnswerOp, before: MemoryEntry | null): Promise<MemoryEntry | string> {
    const { now } = this.input;
    const cited = this.cite(op);
    if (cited.unknown) {
      return `${cited.unknown} is not part of this batch`;
    }
    if (before?.source === "maintainer" && op.op !== "seen" && cited.lines.length === 0) {
      return `only the maintainer's words can change m${before.id}`;
    }
    const evidence = [...(before?.evidence ?? []), ...cited.evidence].slice(-EVIDENCE_LIMIT);
    if (before && op.op === "seen") {
      return cited.evidence.length > 0 ? { ...before, evidence, updated_at: now } : "it cites no evidence";
    }
    if (before && op.op === "retire") {
      return { ...before, status: "retired", evidence, updated_at: now };
    }
    const content = this.content(op, before, cited);
    if (typeof content === "string") {
      return content;
    }
    if (!before && cited.evidence.length === 0) {
      return "it cites no evidence";
    }
    if (before?.status === "active" && !proves(cited.evidence)) {
      return `nothing in this batch proves the change to m${before.id}`;
    }
    const holds = lengthHolds(content);
    if (!proves(evidence)) {
      holds.push(cited.episodes.length > 0 ? "seen in one task, and nothing worked afterwards" : "the maintainer said it once");
    }
    const heard = cited.lines.map((line) => line.text).join("\n");
    const kept = memoryTokens(before?.status === "active" ? `${before.text}\n${before.detail}` : "");
    const missing = await this.branches.missing(
      content,
      (token) => kept.has(token) || heard.includes(token) || flagInCommands(token, cited.episodes)
    );
    if (missing.length > 0) {
      holds.push(`not on the default branch: ${missing.join(", ")}`);
    }
    if (holds.length > 0 && before?.status === "active") {
      return holds.join("; ");
    }
    if (holds.length > 0 && !before && this.input.entries.filter((entry) => entry.status === "watch").length >= WATCH_LIMIT) {
      return "the watch list is full";
    }
    const status = holds.length > 0 ? "watch" : "active";
    const reworded = !before || before.status !== "active" || before.text !== content.text;
    const standing = cited.lines.some((line) => this.verdicts.get(line.id) === "standing");
    const fromLines = evidence.some((item) => item.kind === "line") && cited.episodes.length === 0;
    return {
      id: before?.id ?? 0,
      project_id: this.input.project.id,
      ...content,
      status,
      source: before?.source === "maintainer" || standing || fromLines ? "maintainer" : "episode",
      hold: holds.join("; "),
      evidence,
      active_since: status === "active" ? (reworded ? now : before.active_since) : null,
      shown: reworded ? 0 : before.shown,
      recurred: reworded ? 0 : before.recurred,
      created_at: before?.created_at ?? now,
      updated_at: now,
    };
  }

  private async audited(op: MemoryAnswerOp, before: MemoryEntry, documents: string): Promise<MemoryEntry | string> {
    const { now } = this.input;
    const twin = op.same_as === null ? null : (this.entries.get(op.same_as) ?? null);
    if (op.same_as !== null && (!twin || twin === before || twin.status !== before.status)) {
      return `m${op.same_as} is not another note of the same standing`;
    }
    const inDocuments = documents.includes(op.quote);
    if (op.quote) {
      const usable = op.quote.length >= QUOTE_MIN_CHARS && op.quote.length <= QUOTE_MAX_CHARS && !op.quote.includes("\n");
      if (!usable || (!inDocuments && !(await this.branches.contain(op.quote, before.repo_key)))) {
        return `the quote for m${before.id} is not in a document or on the default branch`;
      }
    }
    if (before.source === "maintainer" && twin?.source !== "maintainer" && !(op.op === "retire" && op.quote && inDocuments)) {
      return `only the maintainer's words can change m${before.id}`;
    }
    const doubtful = before.status === "watch" || before.recurred >= INEFFECTIVE_RUNS || (await this.branches.missing(before)).length > 0;
    if (!op.quote && !twin && !(op.op === "retire" && doubtful)) {
      return `nothing proves the change to m${before.id}`;
    }
    if (op.op === "retire") {
      const lost = twin ? lostTokens(before, twin, op.dropped) : [];
      return lost.length > 0 ? losing(lost) : { ...before, status: "retired", updated_at: now };
    }
    if (op.op !== "update") {
      return "an audit only updates and retires notes";
    }
    const content = this.content(op, before, null);
    if (typeof content === "string") {
      return content;
    }
    const known = memoryTokens([before, twin].map((entry) => `${entry?.text ?? ""}\n${entry?.detail ?? ""}`).join("\n"));
    const missing = await this.branches.missing(content, (token) => known.has(token));
    const holds = [...lengthHolds(content), ...(missing.length > 0 ? [`not on the default branch: ${missing.join(", ")}`] : [])];
    const reworded = before.text !== content.text || before.detail !== content.detail;
    return holds.length > 0
      ? holds.join("; ")
      : {
          ...before,
          ...content,
          evidence: [...(twin?.evidence ?? []), ...before.evidence].slice(-EVIDENCE_LIMIT),
          ...(reworded ? { shown: 0, recurred: 0, active_since: before.active_since && now } : {}),
          updated_at: now,
        };
  }

  private content(op: MemoryAnswerOp, before: MemoryEntry | null, cited: Citation | null): NoteContent | string {
    const text = (op.text ?? before?.text ?? "").replace(/\s+/g, " ").trim();
    const detail = op.detail ?? before?.detail ?? "";
    if (!text) {
      return "it has no text";
    }
    const both = `${text}\n${detail}`;
    const refused = REFUSED_PATTERNS.find(([pattern]) => pattern.test(both));
    if (refused) {
      return `K9 never keeps advice that ${refused[1]}`;
    }
    if (redactSecrets(both).count > 0) {
      return "it contains what looks like a secret";
    }
    const lost = before ? lostTokens(before, { text, detail }, op.dropped) : [];
    if (lost.length > 0) {
      return losing(lost);
    }
    if (!before && !cited?.lines.length && this.input.undone.some((old) => overlap(old, text) >= SAME_TEXT_OVERLAP)) {
      return "the maintainer removed this note";
    }
    const trap = (op.trap ?? before?.trap ?? "").slice(0, TRAP_MAX_CHARS);
    const trapSeen = trap === before?.trap || cited?.episodes.some((episode) => episode.output.includes(trap));
    return {
      text,
      detail,
      trap: trap.length > 7 && trapSeen ? trap : "",
      topic: slug(op.topic) || before?.topic || DEFAULT_TOPIC,
      how_to: op.how_to ?? before?.how_to ?? false,
      repo_key: this.scope(op, before, cited),
    };
  }

  private scope(op: MemoryAnswerOp, before: MemoryEntry | null, cited: Citation | null): string | null {
    const keys = this.input.project.repos.map((repo) => repo.key);
    if (op.repo === null || (typeof op.repo === "string" && keys.includes(op.repo))) {
      return op.repo;
    }
    if (before) {
      return before.repo_key;
    }
    const seen = new Set(cited?.episodes.map((episode) => episode.repo_key));
    return !cited?.lines.length && seen.size === 1 ? [...seen][0] : null;
  }

  private cite(op: MemoryAnswerOp): Citation {
    const lines: MemoryLine[] = [];
    const episodes: MemoryEpisode[] = [];
    let unknown: string | null = null;
    for (const id of new Set([...op.lines, ...op.episodes])) {
      const line = this.input.lines.find((item) => item.id === id);
      const episode = this.input.episodes.find((item) => item.id === id);
      if (line) lines.push(line);
      else if (episode) episodes.push(episode);
      else unknown ??= id;
    }
    return {
      lines,
      episodes,
      unknown,
      evidence: [
        ...episodes.map(
          (item): MemoryEvidence => ({
            kind: "episode",
            proof: item.fix !== "",
            task_id: item.task_id,
            repo_key: item.repo_key,
            at: item.at,
            text: clip(`${clip(item.command, EVIDENCE_COMMAND_CHARS)} → ${item.output.split("\n")[0]}`),
          })
        ),
        ...lines.map(
          (item): MemoryEvidence => ({
            kind: "line",
            proof: this.verdicts.get(item.id) === "standing",
            task_id: item.task_id,
            repo_key: item.repo_key,
            at: item.at,
            text: clip(item.text),
          })
        ),
      ],
    };
  }
}

function remember<T>(cache: Map<string, Promise<T>>, key: string, load: () => Promise<T>): Promise<T> {
  const known = cache.get(key) ?? load();
  cache.set(key, known);
  return known;
}

function slug(value: string | null): string {
  return (value ?? "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 32);
}
