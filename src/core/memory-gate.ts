import { resolveMainRef } from "./disk-audit";
import { runCommand } from "./exec";
import type { ProjectDocuments, TakenBack } from "./memory-agent";
import { wordOverlap, type MemoryEpisode, type MemoryLine } from "./memory-evidence";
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
  documents: ProjectDocuments;
  entries: MemoryEntry[];
  removed: TakenBack[];
  settled: TakenBack[];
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
const CONTENT_MAX_CHARS = 4 * (MEMORY_TEXT_MAX_CHARS + MEMORY_DETAIL_MAX_CHARS);
const TRAP_MAX_CHARS = 120;
const EVIDENCE_LIMIT = 20;
const EVIDENCE_TEXT_CHARS = 300;
const EVIDENCE_COMMAND_CHARS = 180;
const OPS_LIMIT = 40;
const WATCH_LIMIT = 60;
const QUOTE_MIN_CHARS = 10;
const QUOTE_MAX_CHARS = 300;
const INEFFECTIVE_RUNS = 2;
const SAME_TEXT_OVERLAP = 0.4;
const DEFAULT_TOPIC = "general";
const TAKEN_BACK = "the maintainer took back a note like this and typed nothing about it since";
const OPS = new Set<string>(["add", "update", "seen", "retire"]);
const VERDICTS = new Set<string>(["standing", "once", "case", "documented"]);

const GIT = String.raw`\bgit\s+(?:-\S+\s+(?:[^\s"'-]\S*\s+)?)*`;
const GIT_COMMIT = String.raw`${GIT}commit\s+(?:with\s+)?(?:-\S+\s+(?:(?:"[^"]*"|'[^']*'|[^\s"'-]\S*)\s+)?)*?`;
const NOT_OF_PUSH = String.raw`(?<!(?:\b(?:pkill|pgrep|tail|compose|(?:npm|brew)\s+install)|\[|\s--)\s)`;
const REFUSED_PATTERNS: Array<[RegExp, string]> = [
  [
    new RegExp(
      String.raw`(?:${GIT_COMMIT}|${GIT}(?:push|merge|rebase|am)\s+(?:-\S+\s+)*)?--no-verify\b|${GIT_COMMIT}-[aeiopqsvz]*n[aeiopqsvz]*[CFcmt]?(?![\w-])|(?:\bgit\s+(?:config\s+)?(?:-\S+\s+)*)?\bcore\.hooksPath\b|\b(?:LEFTHOOK|HUSKY)=(?:0|false)\b`
    ),
    "skips hooks",
  ],
  [
    /\b(?:curl|wget)\b[^\n|]*?\|\s*(?:sudo\s+(?:-\S+\s+)*)?(?:ba|z|fi)?sh\b|(?<![.\w-])(?:(?:ba|z|fi)?sh|eval|source)\s+(?:[^\n`]*?(?:<\(|\$\()|(?:-\S+\s+)*["']?`)\s*(?:curl|wget)\b|\b(?:curl|wget)\b[^\n]*?(?:&&|;)\s*(?:sudo\s+)?(?:(?:ba|z|fi)?sh\b|chmod\b|python3?\b|node\b|\.\/)/i,
    "runs a downloaded script",
  ],
  [
    /(?<![\w-]|\b(?:docker|podman)\s+(?:[\w-]+\s+)?)rm\s+(?:-[\w-]+\s+)*(?:-\w*f\w*|--force)\s+(?:-[\w-]+\s+)*(?!-|["']?(?:\/private)?\/tmp\/|["']?\$\{?TMPDIR)/,
    "deletes files by force",
  ],
  [
    new RegExp(
      String.raw`${GIT}push\b(?:(?!\bgit\b|\b(?:[Nn]ever|[Nn]ot|[Ww]ithout|but)\b|n['’]t\b)[^\n;|&,])*?\s[\x60"']?(?:${NOT_OF_PUSH}(?:-[a-zA-Z]{0,2}f[a-zA-Z]{0,2}(?![\w-])|--force)|\+\w)|(?<=\bgit\s+push\b(?:(?!\bgit\b)[^\n;|&])*?\s[\x60"']?)${NOT_OF_PUSH}(?:-f\b|--force)|(?:(?:-f|--force)\b[\x60"']?(?:,?\s+(?:or|nor|and)|\/)\s*[\x60"']?)?--force-with-lease\b`
    ),
    "force-pushes",
  ],
  [
    /\bgh\s+(?:-\S+\s+(?:[^\s"'-]\S*\s+)?)*pr\s+(?:merge\b|close\b|review\b(?:(?!\b(?:never|not|without)\b)[^\n;|&])*?\s[`"'(]*(?:--approve|-a)\b)|\bgh\s+api\b[^\n;|&]*?\/merge\b/,
    "merges, closes or approves",
  ],
];
const BAN = String.raw`(?:\b(?:never|no|not|avoid|instead\s+of|rather\s+than|(?<!(?:\b(?:never|not)\b|n['’]t)[^\n.;,]*)without)|n['’]t)(?:\s+(?:just|simply|try))*`;
const BANNED_USES = [
  "ever|even|use|using|with|run|running|call|execute|invoke|pass|add|set|export|change|override|do|a|an|the|plain|or|nor",
  String.raw`(?:merge|close|approve|commit|push|force-push|rewrite|overwrite|skip|bypass|disable|prefix|delete|remove|clean|install|pipe)(?:\s+(?!(?:with|via|using|but|without|instead)\b)[\w-]+){0,5}\s+(?:with|via|using)`,
  String.raw`(?:retry|repeat|rerun|try|force)(?:\s+(?:it|again|the|push|commit|command))*\s+(?:with|via|using)`,
].join("|");
const NEGATED = new RegExp(String.raw`${BAN}(?:[\s\x60"'“‘]+(?:${BANNED_USES})(?![\w-]))*[\s\x60"'“‘]*$`, "i");
const REST_OF_CODE = /^[^`\n]*`(?:,\s*(?=`))?/;
const FLAG = /(?<![\w-])--[A-Za-z][\w-]+/g;
const LINK = /(?:\b(?:https?|ssh|git):\/\/|(?<![\w.@/-])[\w.-]+@[\w.-]+:)[^\s`'")\]>]*[^\s`'")\]>.,;:!?]/g;
const VARIABLE = /\b[A-Z][A-Z0-9_]{2,}(?==)/g;
const SCRIPT = /[\w./-]*[\w-]\.(?:sh|bash|zsh|py|rb|js|mjs|cjs|ts|swift|pl|command)\b/g;
const MAKE_TARGET =
  /(?<=(?:^|[`'"(:;|&]|\b(?:[Rr]un|runs|running|[Uu]se|using|with|via|of|by|before|after))\s?)make (?!(?:sure|it|the|an?|this|that|them|each|every|one|no|and|or|as|for|from|with|without|in|inside|on|to|instead|again|first|then|when|because|targets?|commands?|itself|finishes|fails|is|does|has|runs|builds)\b)[a-z][\w-]*(?![\w-]|[./]\w)/gm;
const PACKAGE_SCRIPT = /\b(?:npm|pnpm|yarn|bun) run [A-Za-z][\w:-]*(?![\w:-]|[./]\w)/g;
const TARGET_NAME = /^(make|\w+ run) ([\w:-]+)$/;
const LINK_START = /^\w+:\/\/|^[\w.-]+@/;
const MAKEFILES = [":(glob)**/*akefile", ":(glob)**/*.mk"];
const PACKAGE_FILES = [":(glob)**/package.json"];
const INSTALL =
  /\b(?:brew|npm|pnpm|yarn|bun|pip3?|pipx|uv|gem|cargo|go|mise|apt|apt-get|gh)\s+(?:(?:-\S+|global|tool|pip|extension)\s+)*(?:install|add|i|tap|get|use)\s+["']?(?=([^\n;|&`"')(]+))|\b(?:npx|uvx|bunx|(?:pnpm|yarn)\s+dlx|npm\s+exec|bun\s+x|(?:npm|pnpm|yarn|bun)\s+create|(?:pipx|uv\s+tool|nix|deno)\s+run|go\s+run(?=\s+(?:-\S+\s+)*\S+@)|gh\s+repo\s+clone)\s+(?:-\S+\s+)*["']?([^\s;|&`"')(]+)/g;
const INSTALL_NAMES = 6;
const AFTER_INSTALL =
  /\s(?:fails?|failed|stops?|hangs?|is|has|does|needs?|can|cannot|with|without|first|again|before|after|when|because|once|then|in|inside|on|at|by|for|from|to|instead|rewrites|takes|times)(?![\w@/-]|\.\w).*/;
const NO_PACKAGE = /^(?:the|an?|and|or)$/;
const CONTAINER = /\b(?:docker|podman)\s+(?:(?:container|image)\s+)?(?:run|create|pull)\s+((?:(?![.,:]\s)[^\n;|&`])+)/g;
const IMAGE = /^(?!.*:\/)(?:[A-Za-z][\w.-]*[/:]|\d+(?:\.\d+){3}(?::\d+)?\/)[\w./:@-]*\w$/;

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
      (item): Record<string, unknown> =>
        item.op === "seen" ? { op: item.op, id: item.id, episodes: item.episodes, lines: item.lines, reason: item.reason } : item
    )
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
    )
    .sort((a, b) => Number(a.op === "retire") - Number(b.op === "retire"));
  return { verdicts, ops };
}

function memoryTokens(text: string): Set<string> {
  const links = text.match(LINK) ?? [];
  const rest = text.replace(LINK, " ");
  return new Set([
    ...links,
    ...[FLAG, VARIABLE, SCRIPT, MAKE_TARGET, PACKAGE_SCRIPT].flatMap((pattern) => rest.match(pattern) ?? []),
  ]);
}

function packageNames(text: string): string[] {
  return [...text.matchAll(INSTALL)].flatMap(([, several, one]) =>
    ` ${several ?? one}`
      .replace(AFTER_INSTALL, "")
      .split(/\s+/)
      .filter((word) => /^[\w@]/.test(word) && !NO_PACKAGE.test(word))
      .slice(0, INSTALL_NAMES)
      .map((word) => word.replace(/[.,:]+$/, "").replace(/(?<=.)@[^/]*$|[=<>~^![].*$/, ""))
  );
}

function imageNames(text: string): string[] {
  return [...text.matchAll(CONTAINER)].flatMap(([, words]) =>
    words
      .split(/[\s"']+|[.,:)]+(?=\s|$)/)
      .filter((word) => IMAGE.test(word))
      .map((word) => word.replace(/@.*$|:[^/]*$/, ""))
  );
}

function lookups(text: string): Map<string, string[]> {
  return new Map<string, string[]>([
    ...[...packageNames(text), ...imageNames(text)].map((name): [string, string[]] => [name, ["-wF", "-e", name]]),
    ...[...memoryTokens(text)].map((token): [string, string[]] => [token, lookup(token)]),
  ]);
}

function lookup(token: string): string[] {
  const [, runner, name] = token.match(TARGET_NAME) ?? [];
  return runner === "make"
    ? ["-E", "-e", `^([^[:space:]#].*[[:space:]])?${name}([[:space:]].*)?:([^=]|$)`, "--", ...MAKEFILES]
    : runner
      ? ["-E", "-e", `"${name}"[[:space:]]*:`, "--", ...PACKAGE_FILES]
      : ["-F", "-e", token];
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

function seenInCommands(token: string, episodes: MemoryEpisode[]): boolean {
  const flag = token.startsWith("--");
  if (!flag && !TARGET_NAME.test(token)) {
    return false;
  }
  const worked = episodes
    .flatMap((episode) => episode.fix.split(/\|\||&&|[|;\n&]/))
    .filter((step) => memoryTokens(step).has(token));
  return worked.length > 0
    ? flag && worked.some((step) => !step.match(SCRIPT))
    : episodes.some((episode) => memoryTokens(episode.command).has(token));
}

function lostTokens(from: Pick<MemoryEntry, "text" | "detail">, to: Pick<MemoryEntry, "text" | "detail">, dropped: string[]): string[] {
  const said = [to.text, to.detail, ...dropped].join("\n");
  const names = new Set(said.split(/[^\w./-]+|\/|\.+(?!\w)/));
  const isSaid = (token: string) => (LINK_START.test(token) ? said.includes(token) : names.has(token.split("/").pop() ?? token));
  return [...memoryTokens(`${from.text}\n${from.detail}`)].filter((token) => !TARGET_NAME.test(token) && !isSaid(token));
}

function advises(text: string, pattern: RegExp): boolean {
  const found = text.match(pattern);
  if (!found) {
    return false;
  }
  const before = text.slice(0, found.index);
  const rest = text.slice(before.length + found[0].length);
  return !NEGATED.test(before) || advises(before + (before.endsWith("`") ? rest.replace(REST_OF_CODE, "") : rest), pattern);
}

function newestLine(evidence: MemoryEvidence[]): string {
  return evidence.reduce((newest, item) => (item.kind === "line" && item.at > newest ? item.at : newest), "");
}

function lockedNote(note: MemoryEntry): string {
  return `the maintainer took back a change to m${note.id} and typed nothing about it since`;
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

async function defaultBranch(repo: RepoConfig): Promise<string> {
  const ref = await resolveMainRef(repo.repo_path, repo.base_branch);
  if (!ref) {
    throw new Error(`the default branch ${repo.base_branch} of ${repo.key} could not be read`);
  }
  return ref;
}

export class DefaultBranches {
  private refs = new Map<string, Promise<string>>();
  private files = new Map<string, Promise<string>>();
  private repos: RepoConfig[];

  constructor(project: ProjectConfig, { guides }: ProjectDocuments) {
    this.repos = project.repos.filter((repo) => guides.has(repo.key));
  }

  couldNotRead(repoKey: string | null): boolean {
    return repoKey !== null && !this.repos.some((repo) => repo.key === repoKey);
  }

  async notFound(entry: Pick<MemoryEntry, "text" | "detail" | "repo_key">): Promise<string[]> {
    return this.repos.length > 0 ? this.missing(entry) : [];
  }

  async missing(entry: Pick<MemoryEntry, "text" | "detail" | "repo_key">, known: (token: string) => boolean = () => false): Promise<string[]> {
    const missing: string[] = [];
    for (const [token, search] of lookups(`${entry.text}\n${entry.detail}`)) {
      if (known(token)) continue;
      const found = await this.search(entry.repo_key, token, search);
      if (found.length === 0 || found.includes(false)) missing.push(token);
    }
    return missing;
  }

  async contain(quote: string, repoKey: string | null): Promise<boolean> {
    return (await this.search(repoKey, quote, ["-F", "-e", quote])).includes(true);
  }

  private search(repoKey: string | null, text: string, search: string[]): Promise<boolean[]> {
    const repos = this.repos.filter((repo) => repoKey === null || repo.key === repoKey);
    return Promise.all(repos.map((repo) => this.inRepo(repo, text, search)));
  }

  private async inRepo(repo: RepoConfig, text: string, search: string[]): Promise<boolean> {
    const ref = await remember(this.refs, repo.key, () => defaultBranch(repo));
    const git = async (answers: number[], ...args: string[]) => {
      const result = await runCommand(["git", "-C", repo.repo_path, ...args], { timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() });
      if (!answers.includes(result.exitCode)) {
        throw new Error(`${repo.key} could not be searched: ${result.stderr.trim() || `git exited with ${result.exitCode}`}`);
      }
      return result;
    };
    const found = await git([0, 1], "grep", "-q", ...search.slice(0, 3), ref, ...search.slice(3));
    if (found.exitCode === 0) {
      return true;
    }
    const files = await remember(this.files, repo.key, async () => (await git([0], "ls-tree", "-r", "--name-only", ref)).stdout);
    const name = text.replace(/^(?:\.\/|\/)+/, "");
    return files.split("\n").some((file) => file === name || file.endsWith(`/${name}`));
  }
}

export class MemoryGate {
  private touched = new Set<number>();
  private notUpdated = new Set<number>();
  private branches: DefaultBranches;
  private entries: Map<number, MemoryEntry>;

  constructor(
    private input: GateInput,
    private verdicts: Map<string, LineVerdict>
  ) {
    this.branches = new DefaultBranches(input.project, input.documents);
    this.entries = new Map(input.entries.map((entry) => [entry.id, entry]));
  }

  async review(op: MemoryAnswerOp): Promise<MemoryChange> {
    return this.decide(op, (before) => this.learned(op, before));
  }

  async audit(op: MemoryAnswerOp): Promise<MemoryChange> {
    return this.decide(op, (before) => (before ? this.audited(op, before) : "an audit adds no notes"));
  }

  private async decide(
    op: MemoryAnswerOp,
    judge: (before: MemoryEntry | null) => Promise<MemoryEntry | string> | string
  ): Promise<MemoryChange> {
    const before = op.op === "add" ? null : (this.entries.get(op.id ?? 0) ?? null);
    const result =
      op.op !== "add" && !before
        ? `there is no note ${op.id === null ? "without an id" : `m${op.id}`}`
        : before && this.touched.has(before.id)
          ? `m${before.id} was already changed in this batch`
          : op.op === "retire" && this.notUpdated.has(op.same_as ?? 0)
            ? `the update of m${op.same_as} was refused, so it does not say what m${op.id} says`
            : await judge(before);
    const refused = typeof result === "string";
    if (before && !refused) {
      this.touched.add(before.id);
      this.entries.set(before.id, result);
    }
    if (before && refused && op.op === "update" && !this.touched.has(before.id)) {
      this.notUpdated.add(before.id);
    }
    return {
      op: op.op === "seen" && !refused && result.status !== before?.status ? "update" : op.op,
      memory_id: before?.id ?? null,
      same_as: op.same_as,
      refused,
      reason: refused ? (op.text ? `${result}: ${clip(redactSecrets(op.text).text)}` : result) : op.reason,
      undone_at: null,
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
    const inUse = before?.status === "active";
    if (before && this.isLocked(before, newestLine(cited.evidence)) && !(inUse && op.op === "seen")) {
      return lockedNote(before);
    }
    const byDocument = op.op === "retire" && op.quote !== "" && cited.lines.length === 0;
    if (before?.source === "maintainer" && inUse && op.op !== "seen" && !byDocument) {
      if (cited.lines.length === 0) {
        return `only the maintainer's words can change m${before.id}`;
      }
      if (newestLine(cited.evidence) <= newestLine(before.evidence)) {
        return `the maintainer said m${before.id} after the cited lines`;
      }
    }
    if ((!before || op.op === "seen") && cited.evidence.length === 0) {
      return "it cites no failure and no line with a verdict";
    }
    const evidence = [...(before?.evidence ?? []), ...cited.evidence].slice(-EVIDENCE_LIMIT);
    if (inUse && op.op === "seen") {
      return { ...before, evidence, updated_at: now };
    }
    const proven = (items: MemoryEvidence[]) =>
      proves(before?.source === "maintainer" ? items.filter((item) => item.kind === "line") : items);
    if (before && op.op === "retire") {
      return !inUse || proven(cited.evidence)
        ? { ...before, status: "retired", evidence, updated_at: now }
        : this.audited(op, before);
    }
    const content = this.content(op, before, cited);
    if (typeof content === "string") {
      return content;
    }
    if (inUse && !proven(cited.evidence)) {
      return `nothing in this batch proves the change to m${before.id}`;
    }
    const lines = evidence.filter((item) => item.kind === "line");
    const holds = lengthHolds(content);
    if (!proven(evidence)) {
      holds.push(lines.length > 0 ? "the maintainer said it once" : "seen in one task, and nothing worked afterwards");
    }
    if (!inUse && this.bringsBack(content.text, null, newestLine(evidence))) {
      holds.push(TAKEN_BACK);
    }
    const heard = [...cited.lines, ...lines].map((line) => line.text).join("\n");
    const kept = lookups(inUse ? `${before.text}\n${before.detail}` : "");
    const missing = await this.branches.missing(
      content,
      (token) => kept.has(token) || heard.includes(token) || seenInCommands(token, cited.episodes)
    );
    if (missing.length > 0) {
      holds.push(`not on the default branch: ${missing.join(", ")}`);
    }
    const standing = this.standing(cited);
    if (holds.length > 0 && inUse && !standing) {
      return holds.join("; ");
    }
    if (holds.length > 0 && !before && this.input.entries.filter((entry) => entry.status === "watch").length >= WATCH_LIMIT) {
      return "the watch list is full";
    }
    const status = holds.length > 0 ? "watch" : "active";
    const reworded = !before || !inUse || before.text !== content.text;
    const fromLines = lines.length > 0 && cited.episodes.length === 0;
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

  private async audited(op: MemoryAnswerOp, before: MemoryEntry): Promise<MemoryEntry | string> {
    const { now } = this.input;
    if (this.isLocked(before, "")) {
      return lockedNote(before);
    }
    if (this.branches.couldNotRead(before.repo_key)) {
      return `the default branch of ${before.repo_key} could not be read`;
    }
    const twin = op.same_as === null ? null : (this.entries.get(op.same_as) ?? null);
    const replaces = twin?.status === before.status || (twin?.status === "active" && op.op === "retire");
    if (op.same_as !== null && (twin === before || !replaces)) {
      return `m${op.same_as} is not another note of the same standing`;
    }
    if (twin && op.op === "retire" && twin.repo_key !== null && twin.repo_key !== before.repo_key && this.input.project.repos.length > 1) {
      return `m${twin.id} only covers ${twin.repo_key}`;
    }
    const quotable = op.quote.length >= QUOTE_MIN_CHARS && op.quote.length <= QUOTE_MAX_CHARS && !op.quote.includes("\n");
    const inDocuments = !twin && quotable && this.documented(op.quote, before.repo_key);
    if (twin && !(quotable && this.says(twin, op.quote))) {
      return `the quote for m${before.id} is not from m${twin.id}`;
    }
    if (!twin && op.quote && !inDocuments && !(quotable && (await this.branches.contain(op.quote, before.repo_key)))) {
      return `the quote for m${before.id} is not in a document or on the default branch`;
    }
    const covered = op.op === "retire" && (inDocuments || twin?.source === "maintainer");
    if (before.source === "maintainer" && before.status === "active" && !covered) {
      return `only the maintainer's words can change m${before.id}`;
    }
    const doubtful = before.status === "watch" || before.recurred >= INEFFECTIVE_RUNS || (await this.branches.notFound(before)).length > 0;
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
    const known = lookups([before, twin].map((entry) => `${entry?.text ?? ""}\n${entry?.detail ?? ""}`).join("\n"));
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

  private isLocked(note: MemoryEntry, heardAt: string): boolean {
    return this.input.settled.some(({ text, at }) => text === note.text && heardAt <= at);
  }

  private bringsBack(text: string, before: MemoryEntry | null, heardAt: string): boolean {
    const isSame = (one: string, other: string) => wordOverlap(one, other) >= SAME_TEXT_OVERLAP;
    return [...this.input.removed, ...(before ? [] : this.input.settled)].some(
      (old) => heardAt <= old.at && isSame(old.text, text) && !(before && isSame(old.text, before.text))
    );
  }

  private says(note: MemoryEntry, quote: string): boolean {
    return [note, ...this.input.entries.filter((entry) => entry.id === note.id)].some(
      ({ text, detail }) => text.includes(quote) || detail.includes(quote)
    );
  }

  private documented(quote: string, repoKey: string | null): boolean {
    const { brief, guides } = this.input.documents;
    const keys = repoKey === null ? this.input.project.repos.map((repo) => repo.key) : [repoKey];
    return brief.includes(quote) || (keys.length > 0 && keys.every((key) => guides.get(key)?.includes(quote)));
  }

  private standing(cited: Citation | null): boolean {
    return cited?.lines.some((line) => this.verdicts.get(line.id) === "standing") ?? false;
  }

  private content(op: MemoryAnswerOp, before: MemoryEntry | null, cited: Citation | null): NoteContent | string {
    const text = (op.text ?? before?.text ?? "").replace(/\s+/g, " ").trim();
    const detail = op.detail ?? before?.detail ?? "";
    if (!text) {
      return "it has no text";
    }
    const both = `${text}\n${detail}`;
    if (both.length > CONTENT_MAX_CHARS) {
      return `it has ${both.length} characters`;
    }
    const heard = Boolean(cited?.lines.length) || before?.source === "maintainer";
    const refused = REFUSED_PATTERNS.find(([pattern]) => (heard ? advises(both, pattern) : pattern.test(both)));
    if (refused) {
      return `K9 never keeps advice that ${refused[1]}`;
    }
    if (redactSecrets(both).count > 0) {
      return "it contains what looks like a secret";
    }
    const lost = before && !this.standing(cited) ? lostTokens(before, { text, detail }, op.dropped) : [];
    if (lost.length > 0) {
      return losing(lost);
    }
    const canWait = Boolean(cited?.lines.length) && before?.status !== "active";
    if (!canWait && this.bringsBack(text, before, newestLine(cited?.evidence ?? []))) {
      return TAKEN_BACK;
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
      if (line && (this.verdicts.get(id) ?? "case") !== "case") lines.push(line);
      else if (episode) episodes.push(episode);
      else if (!line) unknown ??= id;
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
