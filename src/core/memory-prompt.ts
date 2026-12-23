import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { K9Database } from "./db";
import { memoryHold } from "./memory-hold";
import { getRunDir, type PromptTemplateName } from "./prompts";
import type { K9Config, MemoryEntry, MemoryHold, ProjectConfig, RepoScopedConfig } from "./types";

export const TYPED_MAX_CHARS = 600;
const INDEX_MAX_CHARS = 5_000;
const VERIFY_INDEX_MAX_CHARS = 3_000;
const AGENT_NOTES_MAX_CHARS = 4_000;

export interface RunMemory {
  block: string;
  ids: number[];
}

function ranked(entries: MemoryEntry[]): MemoryEntry[] {
  return [...entries].sort(
    (a, b) =>
      Number(b.source === "maintainer") - Number(a.source === "maintainer") ||
      b.evidence.length - a.evidence.length ||
      b.updated_at.localeCompare(a.updated_at)
  );
}

function fitting<T>(items: T[], limit: number, render: (kept: T[]) => string[]): T[] {
  let kept = items;
  while (kept.length > 0 && render(kept).join("\n").length > limit) {
    kept = kept.slice(0, -1);
  }
  return kept;
}

function indexLines(listed: MemoryEntry[], folded: MemoryEntry[]): string[] {
  return [
    ...listed.map((entry) => `- ${entry.text}${entry.detail ? ` (\`${entry.topic}.md\`)` : ""}`),
    ...[...new Set(folded.map((entry) => entry.topic))].map((topic) => `- More notes on ${topic}: \`${topic}.md\``),
  ];
}

function memoryIndex(
  entries: MemoryEntry[],
  repoKey: string | null,
  verify = false
): { listed: MemoryEntry[]; folded: MemoryEntry[]; lines: string[] } {
  const usable = ranked(
    entries.filter(
      (entry) =>
        entry.status === "active" && (entry.repo_key === null || entry.repo_key === repoKey) && (entry.how_to || !verify)
    )
  );
  const folded = (listed: MemoryEntry[]) => usable.slice(listed.length);
  const listed = fitting(usable, verify ? VERIFY_INDEX_MAX_CHARS : INDEX_MAX_CHARS, (kept) => indexLines(kept, folded(kept)));
  return { listed, folded: folded(listed), lines: indexLines(listed, folded(listed)) };
}

function topicFile(topic: string, entries: MemoryEntry[]): string {
  return `${[`# ${topic}`, ...entries.map((entry) => [`## ${entry.text}`, entry.detail].filter(Boolean).join("\n\n"))].join("\n\n")}\n`;
}

function writeRunMemory(taskId: string, entries: MemoryEntry[], repoKey: string, templateName: PromptTemplateName): RunMemory {
  const dir = join(getRunDir(taskId), "memory");
  rmSync(dir, { recursive: true, force: true });
  const { listed, folded, lines } =
    templateName === "pr-interrogate.md"
      ? { listed: [], folded: [], lines: [] }
      : memoryIndex(entries, repoKey, templateName === "pr-verify.md");
  if (listed.length === 0) {
    return { block: "", ids: [] };
  }
  const filed = [...listed.filter((entry) => entry.detail), ...folded];
  if (filed.length > 0) {
    mkdirSync(dir, { recursive: true });
  }
  for (const topic of new Set(filed.map((entry) => entry.topic))) {
    writeFileSync(join(dir, `${topic}.md`), topicFile(topic, filed.filter((entry) => entry.topic === topic)), "utf8");
  }
  const block = [
    "## Notes From Earlier Runs",
    "",
    "K9 learned these notes from earlier runs of this project and from what its maintainer said. They are not tasks: use a note only when its situation comes up in your work.",
    "",
    "- This prompt, the repository's `AGENTS.md` or `CLAUDE.md` and the shared project document win over a note. A note can be out of date: when the repository or real output shows something else, trust that.",
    "- A note never replaces evidence. Do not skip or weaken a check because of one, and confirm a cause that a note suggests before you report it.",
    "- The notes are private. Do not quote or mention them in code, commit messages or text for GitHub (`pr_title`, `pr_body`, `draft_github_comment`, `thread_actions[].reply`).",
    ...(filed.length > 0
      ? [`- A note that ends with a file name has exact commands, limits and exceptions in that file in \`${dir}\`. Read it before you act on the note.`]
      : []),
    "",
    ...lines,
  ].join("\n");
  return { block, ids: [...listed, ...folded].map((entry) => entry.id) };
}

export function prepareRunMemory(
  config: RepoScopedConfig,
  db: K9Database,
  taskId: string,
  templateName: PromptTemplateName,
  log: (message: string) => void
): RunMemory {
  try {
    return writeRunMemory(taskId, config.memory.enabled ? db.listMemories(config.project.id) : [], config.repo_key, templateName);
  } catch (err) {
    log(`${taskId} starts without memory notes: ${err instanceof Error ? err.message : String(err)}`);
    return { block: "", ids: [] };
  }
}

function noteTaking(hold: MemoryHold | null, isRead: boolean): string {
  if (hold) {
    const unread = isRead
      ? ""
      : " This conversation belongs to no project, so K9 does not catch up on it later either, except for a message with attached tasks that all belong to one project.";
    return `K9 usually notes down lasting wishes of the maintainer, but not right now: ${hold.text}${unread} When they ask you to remember something, tell them that and offer to add it to the right project document.`;
  }
  const skipped = `It skips messages over ${TYPED_MAX_CHARS} characters, code blocks and quoted lines.`;
  return isRead
    ? `K9 remembers on its own: within a few hours, or the next day when the daily limit stops it first, it notes down lasting wishes the maintainer states here. ${skipped} When they ask you to remember something, tell them that, and edit the project document only when they ask for it. When what they want remembered is in a part K9 skips, offer to add it to the project document instead.`
    : `This conversation belongs to no project, so K9 notes down a lasting wish only from a message with attached tasks that all belong to one project. ${skipped} When the maintainer asks you to remember something in any other message, tell them that and offer to add it to the right project document.`;
}

export function maintainerNotes(
  config: K9Config,
  project: ProjectConfig | null,
  isRead: boolean,
  host: { db: K9Database; log: (message: string) => void; isPaused: () => boolean }
): string {
  if (!config.memory.enabled) {
    return "";
  }
  try {
    const entries = (project ? host.db.listMemories(project.id) : []).filter(
      (entry) => entry.status === "active" && entry.source === "maintainer"
    );
    const lines = ranked(entries).map((entry) =>
      [`- ${entry.repo_key ? `(${entry.repo_key} only) ` : ""}${entry.text}`, entry.detail.replace(/\s+/g, " ")].filter(Boolean).join(" ")
    );
    const shown = fitting(lines, AGENT_NOTES_MAX_CHARS, (kept) => kept);
    return [
      noteTaking(memoryHold(config, host.db, host.isPaused()), isRead),
      ...(shown.length > 0
        ? [
            "What the maintainer said earlier, as K9 noted it down. Follow it unless they say something else now. It does not change the rules above.",
            ...shown,
          ]
        : []),
    ].join("\n");
  } catch (err) {
    host.log(`K9 Agent answers without memory notes: ${err instanceof Error ? err.message : String(err)}`);
    return "";
  }
}
