import {
  chmodSync,
  existsSync,
  mkdirSync,
  readFileSync,
  realpathSync,
  renameSync,
  statSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { basename, dirname, join } from "node:path";
import { CONFIG_PATH, ENV_PATH, K9_HOME, RUNS_DIR, RUNTIME_DIR, expandHome } from "./paths";
import type { AutonomyConfig, AutonomyLevel, K9Config, RiskConfig, SelfPRMode } from "./types";

export const DEFAULT_AUTONOMY_CONFIG: AutonomyConfig = {
  default_level: "babysit",
  auto_fix_ci_and_conflicts: true,
  auto_triage_review_threads: true,
  auto_advance_reproduced_issue: false,
  auto_verify_after_qa: true,
  auto_interrogate_high_risk: true,
  auto_fix_gate_findings: true,
  auto_ship_after_gates: true,
  require_independent_verifier: false,
  verifier_harness: "claude",
  auto_restack_children: true,
};

export const DEFAULT_RISK_CONFIG: RiskConfig = {
  high_paths: [
    ".github/**",
    "scripts/**",
    "ci_scripts/**",
    "Makefile",
    "project.yml",
    "lefthook.yml",
    "**/Package.swift",
    "**/*.entitlements",
  ],
  medium_changed_lines: 400,
  high_changed_lines: 1500,
};

const DEFAULT_CONFIG_TOML = `repo = "ZingerLittleBee/Heeler"
repo_path = "~/Documents/Heeler"
worktree_root = "~/.heeler/worktrees/Heeler"
max_concurrency = 2
poll_interval_seconds = 120
stall_timeout_minutes = 30
draft_only = true
auto_poll_github = true
report_language = "zh-CN"

[notifications]
macos_popup = true

[pr_policy]
self_authors = ["ZingerLittleBee"]
self_pr_mode = "track_only"

[autonomy]
default_level = "babysit"
auto_fix_ci_and_conflicts = true
auto_triage_review_threads = true
auto_advance_reproduced_issue = false
auto_verify_after_qa = true
auto_interrogate_high_risk = true
auto_fix_gate_findings = true
auto_ship_after_gates = true
require_independent_verifier = false
verifier_harness = "claude"
auto_restack_children = true

[risk]
high_paths = [${DEFAULT_RISK_CONFIG.high_paths.map((path) => `"${path}"`).join(", ")}]
medium_changed_lines = ${DEFAULT_RISK_CONFIG.medium_changed_lines}
high_changed_lines = ${DEFAULT_RISK_CONFIG.high_changed_lines}

[dispatcher]
active_provider = "claude"
fallback_providers = ["gemini"]
effort = "medium"

[dispatcher.providers.claude]
type = "anthropic"
model = "claude-opus-5-5"
api_key_env = "ANTHROPIC_API_KEY"

[dispatcher.providers.gemini]
type = "gemini"
model = "gemini-4-neon"
api_key_env = "GEMINI_API_KEY"

[executor]
active_engine = "agy"
fallback_engines = ["claude"]
effort = "high"

[executor.engines.agy]
command = "agy"
args = ["--dangerously-skip-permissions"]
prompt_mode = "flag_i"

[executor.engines.claude]
command = "claude"
args = ["--dangerously-skip-permissions"]
prompt_mode = "positional"

[simulators]
names = ["Heeler-QA-1", "Heeler-QA-2"]
udids = []

[build_cache]
enabled = true
root = "~/.k9/cache"
device_derived_path = ""
enable_cas = true
`;

const DEFAULT_ENV_TEMPLATE = `ANTHROPIC_API_KEY=
GEMINI_API_KEY=
`;

export function ensureK9Home(): void {
  mkdirSync(K9_HOME, { recursive: true });
  mkdirSync(RUNTIME_DIR, { recursive: true });
  mkdirSync(RUNS_DIR, { recursive: true });

  if (!existsSync(CONFIG_PATH)) {
    writeFileSync(CONFIG_PATH, DEFAULT_CONFIG_TOML, "utf8");
  }

  if (!existsSync(ENV_PATH)) {
    writeFileSync(ENV_PATH, DEFAULT_ENV_TEMPLATE, { encoding: "utf8", mode: 0o600 });
    try {
      chmodSync(ENV_PATH, 0o600);
    } catch {}
  }
}

export function loadConfig(): K9Config {
  ensureK9Home();
  const raw = readFileSync(CONFIG_PATH, "utf8");
  const parsed = Bun.TOML.parse(raw) as unknown as K9Config;

  const cacheRoot = expandHome(parsed.build_cache?.root || "~/.k9/cache");
  const rawDeviceDerived =
    typeof parsed.build_cache?.device_derived_path === "string"
      ? parsed.build_cache.device_derived_path.trim()
      : "";
  const deviceDerivedPath = rawDeviceDerived ? expandHome(rawDeviceDerived) : "";

  const repoOwner = (parsed.repo || "").split("/")[0]?.trim() || "";
  const rawSelfAuthors = Array.isArray(parsed.pr_policy?.self_authors)
    ? parsed.pr_policy.self_authors
        .map((author) => (typeof author === "string" ? author.trim() : ""))
        .filter(Boolean)
    : repoOwner
      ? [repoOwner]
      : [];
  const rawSelfPRMode = parsed.pr_policy?.self_pr_mode;
  const selfPRMode: SelfPRMode =
    rawSelfPRMode === "ignore" || rawSelfPRMode === "auto" || rawSelfPRMode === "track_only"
      ? rawSelfPRMode
      : "track_only";

  const rawDefaultLevel = parsed.autonomy?.default_level;
  const defaultAutonomyLevel: AutonomyLevel =
    rawDefaultLevel === "manual" || rawDefaultLevel === "babysit" || rawDefaultLevel === "autopilot"
      ? rawDefaultLevel
      : DEFAULT_AUTONOMY_CONFIG.default_level;
  const autonomy: AutonomyConfig = {
    default_level: defaultAutonomyLevel,
    auto_fix_ci_and_conflicts:
      parsed.autonomy?.auto_fix_ci_and_conflicts !== undefined
        ? parsed.autonomy.auto_fix_ci_and_conflicts === true
        : DEFAULT_AUTONOMY_CONFIG.auto_fix_ci_and_conflicts,
    auto_triage_review_threads:
      parsed.autonomy?.auto_triage_review_threads !== undefined
        ? parsed.autonomy.auto_triage_review_threads === true
        : DEFAULT_AUTONOMY_CONFIG.auto_triage_review_threads,
    auto_advance_reproduced_issue:
      parsed.autonomy?.auto_advance_reproduced_issue !== undefined
        ? parsed.autonomy.auto_advance_reproduced_issue === true
        : DEFAULT_AUTONOMY_CONFIG.auto_advance_reproduced_issue,
    auto_verify_after_qa:
      parsed.autonomy?.auto_verify_after_qa !== undefined
        ? parsed.autonomy.auto_verify_after_qa === true
        : DEFAULT_AUTONOMY_CONFIG.auto_verify_after_qa,
    auto_interrogate_high_risk:
      parsed.autonomy?.auto_interrogate_high_risk !== undefined
        ? parsed.autonomy.auto_interrogate_high_risk === true
        : DEFAULT_AUTONOMY_CONFIG.auto_interrogate_high_risk,
    auto_fix_gate_findings:
      parsed.autonomy?.auto_fix_gate_findings !== undefined
        ? parsed.autonomy.auto_fix_gate_findings === true
        : DEFAULT_AUTONOMY_CONFIG.auto_fix_gate_findings,
    auto_ship_after_gates:
      parsed.autonomy?.auto_ship_after_gates !== undefined
        ? parsed.autonomy.auto_ship_after_gates === true
        : DEFAULT_AUTONOMY_CONFIG.auto_ship_after_gates,
    require_independent_verifier:
      parsed.autonomy?.require_independent_verifier !== undefined
        ? parsed.autonomy.require_independent_verifier === true
        : DEFAULT_AUTONOMY_CONFIG.require_independent_verifier,
    verifier_harness:
      typeof parsed.autonomy?.verifier_harness === "string" && parsed.autonomy.verifier_harness.trim()
        ? parsed.autonomy.verifier_harness.trim()
        : DEFAULT_AUTONOMY_CONFIG.verifier_harness,
    auto_restack_children:
      parsed.autonomy?.auto_restack_children !== undefined
        ? parsed.autonomy.auto_restack_children === true
        : DEFAULT_AUTONOMY_CONFIG.auto_restack_children,
  };

  return {
    ...parsed,
    repo_path: expandHome(parsed.repo_path),
    worktree_root: expandHome(parsed.worktree_root),
    max_concurrency: Math.max(1, Number(parsed.max_concurrency || 2)),
    poll_interval_seconds: Math.max(15, Number(parsed.poll_interval_seconds || 120)),
    stall_timeout_minutes: Math.max(5, Number(parsed.stall_timeout_minutes || 30)),
    draft_only: parsed.draft_only !== false,
    auto_poll_github: parsed.auto_poll_github !== false,
    report_language:
      typeof parsed.report_language === "string" && parsed.report_language.trim()
        ? parsed.report_language.trim()
        : "zh-CN",
    notifications: {
      macos_popup: parsed.notifications?.macos_popup !== false,
    },
    pr_policy: {
      self_authors: rawSelfAuthors,
      self_pr_mode: selfPRMode,
    },
    autonomy,
    risk: {
      high_paths: Array.isArray(parsed.risk?.high_paths)
        ? parsed.risk.high_paths.filter((path: unknown): path is string => typeof path === "string")
        : DEFAULT_RISK_CONFIG.high_paths,
      medium_changed_lines: Math.max(
        1,
        Number(parsed.risk?.medium_changed_lines || DEFAULT_RISK_CONFIG.medium_changed_lines)
      ),
      high_changed_lines: Math.max(
        1,
        Number(parsed.risk?.high_changed_lines || DEFAULT_RISK_CONFIG.high_changed_lines)
      ),
    },
    dispatcher: {
      active_provider: parsed.dispatcher?.active_provider || "claude",
      fallback_providers: parsed.dispatcher?.fallback_providers || [],
      effort: parsed.dispatcher?.effort || "medium",
      providers: parsed.dispatcher?.providers || {},
    },
    executor: {
      active_engine: parsed.executor?.active_engine || "agy",
      fallback_engines: parsed.executor?.fallback_engines || [],
      effort: parsed.executor?.effort || "high",
      engines: parsed.executor?.engines || {},
    },
    simulators: {
      names: parsed.simulators?.names || [],
      udids: parsed.simulators?.udids || [],
    },
    build_cache: {
      enabled: parsed.build_cache?.enabled !== false,
      root: cacheRoot,
      device_derived_path: deviceDerivedPath,
      enable_cas: parsed.build_cache?.enable_cas !== false,
    },
  };
}

export function resolveDeviceDerivedPath(config: K9Config): string {
  const dir = config.build_cache.device_derived_path || join(config.build_cache.root, "derived-device");
  if (config.build_cache.enabled) {
    mkdirSync(dir, { recursive: true });
  }
  return dir;
}

export function resolveSimDerivedPath(config: K9Config, udid: string): string {
  const safeUdid = udid.trim() || "default";
  const dir = join(config.build_cache.root, `derived-sim-${safeUdid}`);
  if (config.build_cache.enabled) {
    mkdirSync(dir, { recursive: true });
  }
  return dir;
}

export function resolveXcodeCasPath(config: K9Config): string {
  const dir = join(config.build_cache.root, "xcode-cas");
  if (config.build_cache.enabled && config.build_cache.enable_cas) {
    mkdirSync(dir, { recursive: true });
  }
  return dir;
}

export function resolveSimBuildFlags(config: K9Config): string {
  if (!config.build_cache.enabled || !config.build_cache.enable_cas) {
    return "";
  }
  const casPath = resolveXcodeCasPath(config);
  return `COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH=${casPath}`;
}

export type TomlScalar = string | number | boolean;
export type TomlValue = TomlScalar | TomlScalar[];

export interface ConfigEdit {
  section: string;
  key: string;
  value: TomlValue | null;
}

interface TomlTable {
  name: string;
  line: number;
  isArray: boolean;
}

interface TomlEntry {
  section: string;
  key: string;
  start: number;
  end: number;
  indent: string;
  comment: string;
}

interface TomlLayout {
  tables: TomlTable[];
  entries: TomlEntry[];
}

const BARE_TOML_NAME = /^[A-Za-z0-9_-]+$/;
const TOML_KEY_PART = String.raw`(?:[A-Za-z0-9_-]+|"(?:[^"\\]|\\.)*"|'[^']*')`;
const TOML_DOTTED_KEY = String.raw`${TOML_KEY_PART}(?:\s*\.\s*${TOML_KEY_PART})*`;
const TOML_TABLE_LINE = new RegExp(String.raw`^\s*(\[\[?)\s*(${TOML_DOTTED_KEY})\s*(\]\]?)\s*(?:#.*)?$`);
const TOML_KEY_LINE = new RegExp(String.raw`^(\s*)(${TOML_DOTTED_KEY})\s*=(.*)$`);

function normalizeTomlName(raw: string): string {
  const parts: string[] = [];
  let current = "";
  let quote: string | null = null;
  for (const ch of raw) {
    if (quote) {
      if (ch === quote) {
        quote = null;
      } else {
        current += ch;
      }
      continue;
    }
    if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === ".") {
      parts.push(current.trim());
      current = "";
    } else {
      current += ch;
    }
  }
  parts.push(current.trim());
  return parts.join(".");
}

function scanTomlValue(lines: string[], start: number, rest: string): { end: number; comment: string } {
  let depth = 0;
  let mode: "" | '"' | "'" | '"""' | "'''" = "";
  let index = start;
  let text = rest;
  for (;;) {
    let comment = "";
    for (let j = 0; j < text.length; j++) {
      const ch = text[j];
      if (mode === '"' || mode === '"""') {
        if (ch === "\\") {
          j++;
        } else if (mode === '"' && ch === '"') {
          mode = "";
        } else if (mode === '"""' && text.startsWith('"""', j)) {
          mode = "";
          j += 2;
        }
        continue;
      }
      if (mode === "'" || mode === "'''") {
        if (mode === "'" && ch === "'") {
          mode = "";
        } else if (mode === "'''" && text.startsWith("'''", j)) {
          mode = "";
          j += 2;
        }
        continue;
      }
      if (ch === "#") {
        comment = text.slice(j).trimEnd();
        break;
      }
      if (text.startsWith('"""', j) || text.startsWith("'''", j)) {
        mode = text.slice(j, j + 3) as '"""' | "'''";
        j += 2;
      } else if (ch === '"' || ch === "'") {
        mode = ch;
      } else if (ch === "[" || ch === "{") {
        depth++;
      } else if (ch === "]" || ch === "}") {
        depth--;
      }
    }
    if (mode === '"' || mode === "'") {
      mode = "";
    }
    const closed = depth <= 0 && mode === "";
    if (closed || index + 1 >= lines.length) {
      return { end: index, comment: closed ? comment : "" };
    }
    index++;
    text = lines[index];
  }
}

function scanTomlLayout(lines: string[]): TomlLayout {
  const tables: TomlTable[] = [];
  const entries: TomlEntry[] = [];
  let section = "";
  for (let i = 0; i < lines.length; i++) {
    const table = TOML_TABLE_LINE.exec(lines[i]);
    if (table && table[1].length === table[3].length) {
      const name = normalizeTomlName(table[2]);
      const isArray = table[1].length === 2;
      tables.push({ name, line: i, isArray });
      section = isArray ? `[[${name}]]` : name;
      continue;
    }
    const entry = TOML_KEY_LINE.exec(lines[i]);
    if (entry) {
      const { end, comment } = scanTomlValue(lines, i, entry[3]);
      entries.push({ section, key: normalizeTomlName(entry[2]), start: i, end, indent: entry[1], comment });
      i = end;
    }
  }
  return { tables, entries };
}

function tomlString(value: string): string {
  let out = "";
  for (const ch of value) {
    const code = ch.codePointAt(0) ?? 0;
    if (ch === "\\") {
      out += "\\\\";
    } else if (ch === '"') {
      out += '\\"';
    } else if (ch === "\n") {
      out += "\\n";
    } else if (ch === "\r") {
      out += "\\r";
    } else if (ch === "\t") {
      out += "\\t";
    } else if (code < 0x20 || code === 0x7f) {
      out += `\\u${code.toString(16).toUpperCase().padStart(4, "0")}`;
    } else {
      out += ch;
    }
  }
  return `"${out}"`;
}

function tomlScalar(value: TomlScalar): string {
  if (typeof value === "string") {
    return tomlString(value);
  }
  if (typeof value === "boolean") {
    return value ? "true" : "false";
  }
  if (!Number.isFinite(value)) {
    throw new Error(`Cannot write ${value} to config.toml`);
  }
  return String(value);
}

function tomlValue(value: TomlValue): string {
  return Array.isArray(value) ? `[${value.map(tomlScalar).join(", ")}]` : tomlScalar(value);
}

function assertTomlName(name: string, allowEmpty: boolean): void {
  if (name === "" && allowEmpty) {
    return;
  }
  if (!name.split(".").every((part) => BARE_TOML_NAME.test(part))) {
    throw new Error(`Invalid config.toml name: ${name || "(empty)"}`);
  }
}

function trimTrailingBlankLines(lines: string[]): void {
  while (lines.length > 0 && lines[lines.length - 1].trim() === "") {
    lines.pop();
  }
}

function newTableIndex(layout: TomlLayout, section: string): number | null {
  const parts = section.split(".");
  for (let n = parts.length - 1; n >= 1; n--) {
    const prefix = parts.slice(0, n).join(".");
    const family = layout.tables.filter(
      (table) => !table.isArray && (table.name === prefix || table.name.startsWith(`${prefix}.`))
    );
    const last = family[family.length - 1];
    if (last) {
      const lastEntry = layout.entries.filter((entry) => entry.section === last.name).pop();
      return (lastEntry ? lastEntry.end : last.line) + 1;
    }
  }
  return null;
}

function applyConfigEdit(lines: string[], edit: ConfigEdit): void {
  const layout = scanTomlLayout(lines);
  const existing = layout.entries.find((entry) => entry.section === edit.section && entry.key === edit.key);
  if (edit.value === null) {
    if (existing) {
      lines.splice(existing.start, existing.end - existing.start + 1);
    }
    return;
  }

  const text = `${edit.key} = ${tomlValue(edit.value)}`;
  if (existing) {
    const comment = existing.comment ? ` ${existing.comment}` : "";
    lines.splice(existing.start, existing.end - existing.start + 1, `${existing.indent}${text}${comment}`);
    return;
  }

  const lastEntry = layout.entries.filter((entry) => entry.section === edit.section).pop();
  if (lastEntry) {
    lines.splice(lastEntry.end + 1, 0, `${lastEntry.indent}${text}`);
    return;
  }

  if (edit.section === "") {
    const firstTable = layout.tables[0];
    if (!firstTable) {
      trimTrailingBlankLines(lines);
      lines.push(text);
      return;
    }
    let at = firstTable.line;
    while (at > 0 && lines[at - 1].trim().startsWith("#")) {
      at--;
    }
    lines.splice(at, 0, text, "");
    return;
  }

  const table = layout.tables.find((candidate) => !candidate.isArray && candidate.name === edit.section);
  if (table) {
    lines.splice(table.line + 1, 0, text);
    return;
  }

  const at = newTableIndex(layout, edit.section);
  if (at !== null) {
    lines.splice(at, 0, "", `[${edit.section}]`, text);
    return;
  }
  trimTrailingBlankLines(lines);
  if (lines.length > 0) {
    lines.push("");
  }
  lines.push(`[${edit.section}]`, text);
}

function removeTomlTable(lines: string[], section: string): void {
  const layout = scanTomlLayout(lines);
  const targets = layout.tables
    .map((table, index) => ({ table, next: layout.tables[index + 1] }))
    .filter(({ table }) => table.name === section || table.name.startsWith(`${section}.`))
    .reverse();
  for (const { table, next } of targets) {
    let end = next ? next.line : lines.length;
    for (let at = end; next && at > table.line + 1 && /^\s*(#.*)?$/.test(lines[at - 1]); at--) {
      if (lines[at - 1].trim()) {
        end = at - 1;
      }
    }
    lines.splice(table.line, end - table.line);
  }
}

function readTomlPath(root: unknown, path: string[]): unknown {
  let node = root;
  for (const part of path) {
    if (!node || typeof node !== "object" || Array.isArray(node)) {
      return undefined;
    }
    node = (node as Record<string, unknown>)[part];
  }
  return node;
}

function sameTomlValue(actual: unknown, expected: TomlValue | null): boolean {
  if (expected === null) {
    return actual === undefined;
  }
  if (Array.isArray(expected)) {
    return (
      Array.isArray(actual) &&
      actual.length === expected.length &&
      expected.every((item, index) => actual[index] === item)
    );
  }
  return actual === expected;
}

export function writeConfigEdits(edits: ConfigEdit[], removeTables: string[] = []): void {
  ensureK9Home();
  for (const section of removeTables) {
    assertTomlName(section, false);
  }
  for (const edit of edits) {
    assertTomlName(edit.section, true);
    assertTomlName(edit.key, false);
  }

  const target = realpathSync(CONFIG_PATH);
  const raw = readFileSync(target, "utf8");
  const eol = raw.includes("\r\n") ? "\r\n" : "\n";
  const lines = raw.split(/\r?\n/);
  for (const section of removeTables) {
    removeTomlTable(lines, section);
  }
  for (const edit of edits) {
    applyConfigEdit(lines, edit);
  }
  trimTrailingBlankLines(lines);
  const next = `${lines.join(eol)}${eol}`;

  let parsed: unknown;
  try {
    parsed = Bun.TOML.parse(next);
  } catch (err) {
    throw new Error(
      `Refusing to write config.toml: the result would not parse (${err instanceof Error ? err.message : String(err)})`
    );
  }
  for (const section of removeTables) {
    const recreated = edits.some((edit) => edit.section === section || edit.section.startsWith(`${section}.`));
    if (!recreated && readTomlPath(parsed, section.split(".")) !== undefined) {
      throw new Error(`Refusing to write config.toml: [${section}] is still defined after removal`);
    }
  }
  const expected = new Map<string, ConfigEdit>();
  for (const edit of edits) {
    expected.set(`${edit.section}\u0000${edit.key}`, edit);
  }
  for (const edit of expected.values()) {
    const path = [...(edit.section ? edit.section.split(".") : []), edit.key];
    if (!sameTomlValue(readTomlPath(parsed, path), edit.value)) {
      throw new Error(`Refusing to write config.toml: ${path.join(".")} did not read back as written`);
    }
  }

  if (next === raw) {
    return;
  }
  const tempPath = join(dirname(target), `.${basename(target)}.${process.pid}.${Date.now()}.tmp`);
  try {
    writeFileSync(tempPath, next, { encoding: "utf8", mode: statSync(target).mode & 0o777 });
    renameSync(tempPath, target);
  } catch (err) {
    try {
      unlinkSync(tempPath);
    } catch {}
    throw err;
  }
}

export function loadSecrets(): Record<string, string> {
  ensureK9Home();
  const secrets: Record<string, string> = {};
  if (!existsSync(ENV_PATH)) {
    return secrets;
  }
  const content = readFileSync(ENV_PATH, "utf8");
  for (const line of content.split("\n")) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) {
      continue;
    }
    const idx = trimmed.indexOf("=");
    if (idx <= 0) {
      continue;
    }
    const k = trimmed.slice(0, idx).trim();
    let v = trimmed.slice(idx + 1).trim();
    if ((v.startsWith('"') && v.endsWith('"')) || (v.startsWith("'") && v.endsWith("'"))) {
      v = v.slice(1, -1);
    }
    if (v) {
      secrets[k] = v;
    }
  }
  return secrets;
}

export function resolveSecret(envName: string): string | null {
  const fromFile = loadSecrets()[envName];
  if (fromFile) {
    return fromFile;
  }
  const fromEnv = process.env[envName];
  return fromEnv && fromEnv.trim() ? fromEnv.trim() : null;
}
