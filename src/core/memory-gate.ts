import { resolveMainRef } from "./disk-audit";
import { runCommand } from "./exec";
import type { MemoryEpisode, MemoryLine } from "./memory-evidence";
import { GIT_TIMEOUT_MS, gitEnv, redactSecrets } from "./secret-guard";
import type { MemoryChange, MemoryEntry, MemoryEvidence, MemoryOp, ProjectConfig, RepoConfig } from "./types";

export type LineVerdict = "standing" | "once" | "case" | "documented";

export interface CuratorOp {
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
  reason: string;
}

export interface CuratorAnswer {
  verdicts: Map<string, LineVerdict>;
  ops: CuratorOp[];
}

export interface GateInput {
  project: ProjectConfig;
  now: string;
  entries: MemoryEntry[];
  undone: string[];
  episodes: MemoryEpisode[];
  lines: MemoryLine[];
}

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

export function parseCuratorAnswer(raw: string): CuratorAnswer {
  const start = raw.indexOf("{");
  const end = raw.lastIndexOf("}");
  const parsed = JSON.parse(start >= 0 && end > start ? raw.slice(start, end + 1) : raw) as Record<string, unknown>;
  if (!Array.isArray(parsed.ops)) {
    throw new Error('the answer has no "ops" list');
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
      (item): CuratorOp => ({
        op: item.op as MemoryOp,
        id: Number(String(item.id ?? "").match(/^m?(\d+)$/)?.[1] ?? 0) || null,
        topic: optionalText(item.topic),
        text: optionalText(item.text),
        detail: optionalText(item.detail),
        trap: optionalText(item.trap),
        how_to: typeof item.how_to === "boolean" ? item.how_to : null,
        repo: typeof item.repo === "string" || item.repo === null ? item.repo : undefined,
        episodes: strings(item.episodes),
        lines: strings(item.lines),
        dropped: strings(item.dropped),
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

function clip(text: string, max = EVIDENCE_TEXT_CHARS): string {
  return text.length > max ? `${text.slice(0, max - 1)}…` : text;
}

export class MemoryGate {
  private touched = new Set<number>();
  private refs = new Map<string, Promise<string | null>>();
  private files = new Map<string, Promise<string>>();
  private entries: Map<number, MemoryEntry>;

  constructor(
    private input: GateInput,
    private verdicts: Map<string, LineVerdict>
  ) {
    this.entries = new Map(input.entries.map((entry) => [entry.id, entry]));
  }

  async review(op: CuratorOp): Promise<MemoryChange> {
    const before = op.op === "add" ? null : (this.entries.get(op.id ?? 0) ?? null);
    const refuse = (reason: string): MemoryChange => ({
      op: op.op,
      memory_id: before?.id ?? null,
      refused: true,
      reason: op.text ? `${reason}: ${clip(op.text)}` : reason,
      before,
      after: null,
    });
    if (op.op !== "add" && !before) {
      return refuse(`there is no note m${op.id}`);
    }
    if (before && this.touched.has(before.id)) {
      return refuse(`m${before.id} was already changed in this batch`);
    }
    const cited = this.cite(op);
    if (cited.unknown) {
      return refuse(`${cited.unknown} is not part of this batch`);
    }
    if (before?.source === "maintainer" && op.op !== "seen" && cited.lines.length === 0) {
      return refuse(`only the maintainer's words can change m${before.id}`);
    }
    const result = await this.apply(op, before, cited);
    if (typeof result === "string") {
      return refuse(result);
    }
    if (before) {
      this.touched.add(before.id);
    }
    return { op: op.op, memory_id: before?.id ?? null, refused: false, reason: op.reason, before, after: result };
  }

  private async apply(op: CuratorOp, before: MemoryEntry | null, cited: Citation): Promise<MemoryEntry | string> {
    const { now } = this.input;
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
    const holds: string[] = [];
    if (!proves(evidence)) {
      holds.push(cited.episodes.length > 0 ? "seen in one task, and nothing worked afterwards" : "the maintainer said it once");
    }
    if (content.text.length > MEMORY_TEXT_MAX_CHARS) {
      holds.push(`the text has ${content.text.length} characters, the limit is ${MEMORY_TEXT_MAX_CHARS}`);
    }
    if (content.detail.length > MEMORY_DETAIL_MAX_CHARS) {
      holds.push(`the detail has ${content.detail.length} characters, the limit is ${MEMORY_DETAIL_MAX_CHARS}`);
    }
    const unknown = await this.unknownTokens(content, before, cited);
    if (unknown.length > 0) {
      holds.push(`not on the default branch: ${unknown.join(", ")}`);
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
    const heard = evidence.some((item) => item.kind === "line");
    return {
      id: before?.id ?? 0,
      project_id: this.input.project.id,
      ...content,
      status,
      source: before?.source === "maintainer" || standing || (heard && cited.episodes.length === 0) ? "maintainer" : "episode",
      hold: holds.join("; "),
      evidence,
      active_since: status === "active" ? (reworded ? now : before.active_since) : null,
      shown: reworded ? 0 : before.shown,
      recurred: reworded ? 0 : before.recurred,
      created_at: before?.created_at ?? now,
      updated_at: now,
    };
  }

  private content(
    op: CuratorOp,
    before: MemoryEntry | null,
    cited: Citation
  ): Pick<MemoryEntry, "text" | "detail" | "trap" | "topic" | "how_to" | "repo_key"> | string {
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
    if (before) {
      const kept = memoryTokens(both);
      const lost = [...memoryTokens(`${before.text}\n${before.detail}`)].filter(
        (token) => !kept.has(token) && !op.dropped.includes(token)
      );
      if (lost.length > 0) {
        return `it loses ${lost.join(", ")} without listing it in "dropped"`;
      }
    } else if (cited.lines.length === 0 && this.input.undone.some((old) => overlap(old, text) >= SAME_TEXT_OVERLAP)) {
      return "the maintainer removed this note";
    }
    const trap = (op.trap ?? before?.trap ?? "").slice(0, TRAP_MAX_CHARS);
    const trapSeen = trap === before?.trap || cited.episodes.some((episode) => episode.output.includes(trap));
    return {
      text,
      detail,
      trap: trap.length > 7 && trapSeen ? trap : "",
      topic: slug(op.topic) || before?.topic || DEFAULT_TOPIC,
      how_to: op.how_to ?? before?.how_to ?? false,
      repo_key: this.scope(op, before, cited),
    };
  }

  private scope(op: CuratorOp, before: MemoryEntry | null, cited: Citation): string | null {
    const keys = this.input.project.repos.map((repo) => repo.key);
    if (op.repo === null || (typeof op.repo === "string" && keys.includes(op.repo))) {
      return op.repo;
    }
    if (before) {
      return before.repo_key;
    }
    const seen = new Set(cited.episodes.map((episode) => episode.repo_key));
    return cited.lines.length === 0 && seen.size === 1 ? [...seen][0] : null;
  }

  private cite(op: CuratorOp): Citation {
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

  private async unknownTokens(
    content: Pick<MemoryEntry, "text" | "detail" | "repo_key">,
    before: MemoryEntry | null,
    cited: Citation
  ): Promise<string[]> {
    const heard = cited.lines.map((line) => line.text).join("\n");
    const kept = memoryTokens(before?.status === "active" ? `${before.text}\n${before.detail}` : "");
    const repos = this.input.project.repos.filter((repo) => content.repo_key === null || repo.key === content.repo_key);
    const missing: string[] = [];
    for (const token of memoryTokens(`${content.text}\n${content.detail}`)) {
      if (kept.has(token) || heard.includes(token) || flagInCommands(token, cited.episodes)) continue;
      const found = await Promise.all(repos.map((repo) => this.onDefaultBranch(repo, token)));
      if (!found.includes(true)) missing.push(token);
    }
    return missing;
  }

  private async onDefaultBranch(repo: RepoConfig, token: string): Promise<boolean> {
    const ref = await remember(this.refs, repo.key, () => resolveMainRef(repo.repo_path, repo.base_branch));
    if (!ref) {
      return false;
    }
    const git = (...args: string[]) =>
      runCommand(["git", "-C", repo.repo_path, ...args], { timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() });
    const found = await git("grep", "-qF", "-e", token, ref);
    if (found.exitCode === 0) {
      return true;
    }
    const files = await remember(this.files, repo.key, async () => (await git("ls-tree", "-r", "--name-only", ref)).stdout);
    const name = token.replace(/^(?:\.\/|\/)+/, "");
    return files.split("\n").some((file) => file === name || file.endsWith(`/${name}`));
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
