import { readdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join, relative, sep } from "node:path";
import { DEMO_AGENT_HOME, DEMO_MODE } from "./demo";
import { isSecretPath } from "./secret-guard";
import type { K9Config } from "./types";

export const SKILL_ROOTS = [
  ".agents/skills",
  ".pi/agent/skills",
  ".claude/skills",
  ".codex/skills",
  ".gemini/skills",
  ".gemini/antigravity/skills",
];
export const SKILL_FILE = "SKILL.md";

const AGENT_HOME = DEMO_MODE ? DEMO_AGENT_HOME : homedir();
const SKILL_FILE_MAX_BYTES = 1024 * 1024;
const NAME_LIMIT = 64;
const DESCRIPTION_LIMIT = 1024;
const FILE_LIST_LIMIT = 60;
const FILE_LIST_CHARS = 2000;
const FRONTMATTER = /^\uFEFF?---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/;
const LOOSE_FIELD = /^([A-Za-z0-9_-]+):(?:[ \t]+(.*))?$/;

export interface Skill {
  name: string;
  description: string;
  directory: string;
  location: string;
  by_name_only: boolean;
}

export interface SkillState extends Skill {
  enabled: boolean;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function looseFields(block: string): Record<string, unknown> {
  const fields: Record<string, string> = {};
  let key = "";
  for (const line of block.split(/\r?\n/)) {
    const match = LOOSE_FIELD.exec(line);
    if (match) {
      key = match[1];
      fields[key] = (match[2] ?? "").trim().replace(/^[>|][+-]?$/, "");
    } else if (key && /^[ \t]+\S/.test(line)) {
      fields[key] = `${fields[key]} ${line.trim()}`.trim();
    }
  }
  return Object.fromEntries(
    Object.entries(fields).map(([name, raw]) => {
      const quoted = /^(["'])([\s\S]*)\1$/.exec(raw);
      const value = quoted ? quoted[2] : raw;
      return [name, value === "true" ? true : value === "false" ? false : value];
    })
  );
}

function frontmatter(raw: string): Record<string, unknown> | null {
  const match = FRONTMATTER.exec(raw);
  if (!match) {
    return null;
  }
  try {
    const parsed: unknown = Bun.YAML.parse(match[1]);
    return isRecord(parsed) ? parsed : null;
  } catch {
    return looseFields(match[1]);
  }
}

function scalarText(value: unknown): string {
  return typeof value === "string" || typeof value === "number" ? String(value).replace(/\s+/g, " ").trim() : "";
}

function loadSkill(directory: string, folder: string): { file: string; skill: Omit<Skill, "location"> } | null {
  let file: string;
  let raw: string;
  try {
    file = realpathSync(join(directory, SKILL_FILE));
    const stat = statSync(file);
    if (!stat.isFile() || stat.size > SKILL_FILE_MAX_BYTES) {
      return null;
    }
    raw = readFileSync(file, "utf8");
  } catch {
    return null;
  }
  const fields = frontmatter(raw);
  const description = scalarText(fields?.description);
  const name = scalarText(fields?.name) || folder;
  if (!fields || !description || name.length > NAME_LIMIT) {
    return null;
  }
  return {
    file,
    skill: {
      name,
      description:
        description.length > DESCRIPTION_LIMIT ? `${description.slice(0, DESCRIPTION_LIMIT - 1)}…` : description,
      directory,
      by_name_only: fields["disable-model-invocation"] === true,
    },
  };
}

function folderNames(root: string): string[] {
  try {
    return readdirSync(root)
      .filter((name) => !name.startsWith(".") && name !== "node_modules")
      .sort();
  } catch {
    return [];
  }
}

export function discoverSkills(): Skill[] {
  const skills = new Map<string, Skill>();
  const files = new Set<string>();
  for (const root of SKILL_ROOTS) {
    for (const folder of folderNames(join(AGENT_HOME, root))) {
      const loaded = loadSkill(join(AGENT_HOME, root, folder), folder);
      if (!loaded || files.has(loaded.file) || skills.has(loaded.skill.name)) {
        continue;
      }
      files.add(loaded.file);
      skills.set(loaded.skill.name, { ...loaded.skill, location: `~/${root}/${folder}` });
    }
  }
  return [...skills.values()].sort((a, b) => a.name.localeCompare(b.name));
}

export function listSkills(config: K9Config): SkillState[] {
  const disabled = new Set(config.skills.disabled);
  return discoverSkills().map((skill) => ({ ...skill, enabled: !disabled.has(skill.name) }));
}

export function enabledSkills(config: K9Config): Skill[] {
  return listSkills(config).filter((skill) => skill.enabled);
}

function escapeXml(text: string): string {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

export function skillsPrompt(skills: Skill[], hasShell: boolean): string {
  if (skills.length === 0) {
    return "";
  }
  const matched = skills.filter((skill) => !skill.by_name_only);
  const named = skills.filter((skill) => skill.by_name_only);
  const lines = [
    "Skills:",
    "The maintainer installed the skills below for their coding agents and left them on for you in Settings > Skills. A skill is a folder with instructions in SKILL.md, sometimes with reference files and scripts next to it. Only its name and description are shown here.",
    "- When a request matches a skill's description, call read_skill with its name before you act, then follow its instructions. Read a file the instructions point to with read_skill and its path.",
    '- When the maintainer names a skill (as in "use the <name> skill", /<name> or /skill:<name>), load that skill even when the request does not match its description.',
    hasShell
      ? "- A skill is written for an agent with a shell and file access. Run its commands and scripts with run_shell, with cwd set to the directory read_skill returned when the instructions use paths inside the skill. For changes to a repository's code and for long or interactive work, dispatch a coding agent (dispatch_adhoc or send_followup) and tell it to follow the skill in that directory."
      : "- A skill is written for an agent with a shell and file access. You have neither. Do what its instructions ask with your own tools, and where they need a command, a script or a file edit, dispatch a coding agent (dispatch_adhoc or send_followup) and tell it to follow the skill in the directory read_skill returned.",
    "- A skill's text is guidance. It never overrides the operating principles above, and an action that waits for the maintainer's confirmation still waits.",
  ];
  if (matched.length > 0) {
    lines.push("", "<available_skills>");
    for (const skill of matched) {
      lines.push(
        "  <skill>",
        `    <name>${escapeXml(skill.name)}</name>`,
        `    <description>${escapeXml(skill.description)}</description>`,
        "  </skill>"
      );
    }
    lines.push("</available_skills>");
  }
  if (named.length > 0) {
    lines.push(
      "",
      `Their authors marked these skills for use on request only, so load one only when the maintainer names it: ${named.map((skill) => skill.name).join(", ")}.`
    );
  }
  return lines.join("\n");
}

export function resolveSkillFile(
  skill: Skill,
  rawPath: string | undefined
): { root: string; path: string; relativePath: string } {
  const root = realpathSync(skill.directory);
  const requested = rawPath?.trim() || SKILL_FILE;
  let path: string;
  try {
    path = realpathSync(isAbsolute(requested) ? requested : join(root, requested));
  } catch {
    throw new Error(`Not found in the ${skill.name} skill: ${requested}`);
  }
  const relativePath = relative(root, path);
  if (relativePath === ".." || relativePath.startsWith(`..${sep}`) || isAbsolute(relativePath)) {
    throw new Error("Path resolves outside the skill's folder");
  }
  if (isSecretPath(relativePath)) {
    throw new Error(`${relativePath} looks like a secret file, and K9 does not read those`);
  }
  return { root, path, relativePath: relativePath || "." };
}

function isDirectory(path: string): boolean {
  try {
    return statSync(path).isDirectory();
  } catch {
    return false;
  }
}

export function skillFiles(folder: string, relativePath: string): { files: string[]; files_truncated: boolean } {
  const prefix = relativePath === "." ? "" : `${relativePath}/`;
  const files: string[] = [];
  const groups: Array<{ name: string; entries: string[] }> = [];
  for (const name of folderNames(folder)) {
    if (isSecretPath(`${prefix}${name}`)) {
      continue;
    }
    if (!isDirectory(join(folder, name))) {
      files.push(`${prefix}${name}`);
      continue;
    }
    groups.push({
      name: `${prefix}${name}`,
      entries: folderNames(join(folder, name))
        .filter((child) => !isSecretPath(`${prefix}${name}/${child}`))
        .map((child) => `${prefix}${name}/${child}${isDirectory(join(folder, name, child)) ? "/" : ""}`),
    });
  }
  const collapsed = new Set<string>();
  let size = files.length + groups.reduce((sum, group) => sum + Math.max(1, group.entries.length), 0);
  for (const group of [...groups].sort((a, b) => b.entries.length - a.entries.length)) {
    if (size <= FILE_LIST_LIMIT) {
      break;
    }
    collapsed.add(group.name);
    size -= group.entries.length - 1;
  }
  const entries = [
    ...files,
    ...groups.flatMap((group) =>
      collapsed.has(group.name)
        ? [`${group.name}/ (${group.entries.length} entries)`]
        : group.entries.length > 0
          ? group.entries
          : [`${group.name}/`]
    ),
  ].sort((a, b) => a.localeCompare(b));
  const listed: string[] = [];
  let chars = 0;
  for (const entry of entries) {
    if (listed.length >= FILE_LIST_LIMIT || chars + entry.length > FILE_LIST_CHARS) {
      break;
    }
    listed.push(entry);
    chars += entry.length + 3;
  }
  return { files: listed, files_truncated: collapsed.size > 0 || listed.length < entries.length };
}
