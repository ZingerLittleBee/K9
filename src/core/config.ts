import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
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

export function updateConfigKey(section: "dispatcher" | "executor", key: string, value: string): void {
  ensureK9Home();
  const raw = readFileSync(CONFIG_PATH, "utf8");
  const lines = raw.split("\n");
  let inSection = false;
  let updated = false;

  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed.startsWith("[")) {
      inSection = trimmed === `[${section}]`;
      continue;
    }
    if (inSection && new RegExp(`^${key}\\s*=`).test(trimmed)) {
      lines[i] = `${key} = "${value}"`;
      updated = true;
      break;
    }
  }

  if (updated) {
    writeFileSync(CONFIG_PATH, lines.join("\n"), "utf8");
  }
}

export function updateRootConfigKey(key: string, value: string): void {
  ensureK9Home();
  const raw = readFileSync(CONFIG_PATH, "utf8");
  const lines = raw.split("\n");
  const escaped = value.replace(/\\/g, "\\\\").replace(/"/g, '\\"');
  let updated = false;
  let firstSectionIdx = lines.length;

  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed.startsWith("[")) {
      firstSectionIdx = i;
      break;
    }
    if (new RegExp(`^${key}\\s*=`).test(trimmed)) {
      lines[i] = `${key} = "${escaped}"`;
      updated = true;
      break;
    }
  }

  if (!updated) {
    lines.splice(firstSectionIdx, 0, `${key} = "${escaped}"`);
  }
  writeFileSync(CONFIG_PATH, lines.join("\n"), "utf8");
}

export function updateAutonomyConfig(patch: Partial<AutonomyConfig>): AutonomyConfig {
  ensureK9Home();
  const current = loadConfig().autonomy;
  const next: AutonomyConfig = {
    default_level:
      patch.default_level === "manual" ||
      patch.default_level === "babysit" ||
      patch.default_level === "autopilot"
        ? patch.default_level
        : current.default_level,
    auto_fix_ci_and_conflicts:
      typeof patch.auto_fix_ci_and_conflicts === "boolean"
        ? patch.auto_fix_ci_and_conflicts
        : current.auto_fix_ci_and_conflicts,
    auto_triage_review_threads:
      typeof patch.auto_triage_review_threads === "boolean"
        ? patch.auto_triage_review_threads
        : current.auto_triage_review_threads,
    auto_advance_reproduced_issue:
      typeof patch.auto_advance_reproduced_issue === "boolean"
        ? patch.auto_advance_reproduced_issue
        : current.auto_advance_reproduced_issue,
    auto_verify_after_qa:
      typeof patch.auto_verify_after_qa === "boolean"
        ? patch.auto_verify_after_qa
        : current.auto_verify_after_qa,
    auto_interrogate_high_risk:
      typeof patch.auto_interrogate_high_risk === "boolean"
        ? patch.auto_interrogate_high_risk
        : current.auto_interrogate_high_risk,
    auto_fix_gate_findings:
      typeof patch.auto_fix_gate_findings === "boolean"
        ? patch.auto_fix_gate_findings
        : current.auto_fix_gate_findings,
    auto_ship_after_gates:
      typeof patch.auto_ship_after_gates === "boolean"
        ? patch.auto_ship_after_gates
        : current.auto_ship_after_gates,
    require_independent_verifier:
      typeof patch.require_independent_verifier === "boolean"
        ? patch.require_independent_verifier
        : current.require_independent_verifier,
    verifier_harness:
      typeof patch.verifier_harness === "string" && patch.verifier_harness.trim()
        ? patch.verifier_harness.trim()
        : current.verifier_harness,
    auto_restack_children:
      typeof patch.auto_restack_children === "boolean"
        ? patch.auto_restack_children
        : current.auto_restack_children,
  };

  const raw = readFileSync(CONFIG_PATH, "utf8");
  const lines = raw.split("\n");
  const entries: Array<[keyof AutonomyConfig, string]> = [
    ["default_level", `"${next.default_level}"`],
    ["auto_fix_ci_and_conflicts", String(next.auto_fix_ci_and_conflicts)],
    ["auto_triage_review_threads", String(next.auto_triage_review_threads)],
    ["auto_advance_reproduced_issue", String(next.auto_advance_reproduced_issue)],
    ["auto_verify_after_qa", String(next.auto_verify_after_qa)],
    ["auto_interrogate_high_risk", String(next.auto_interrogate_high_risk)],
    ["auto_fix_gate_findings", String(next.auto_fix_gate_findings)],
    ["auto_ship_after_gates", String(next.auto_ship_after_gates)],
    ["require_independent_verifier", String(next.require_independent_verifier)],
    ["verifier_harness", `"${next.verifier_harness.replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`],
    ["auto_restack_children", String(next.auto_restack_children)],
  ];

  let sectionStart = -1;
  let sectionEnd = lines.length;
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed === "[autonomy]") {
      sectionStart = i;
      continue;
    }
    if (sectionStart >= 0 && trimmed.startsWith("[")) {
      sectionEnd = i;
      break;
    }
  }

  const blockLines = ["[autonomy]", ...entries.map(([k, v]) => `${k} = ${v}`), ""];
  if (sectionStart >= 0) {
    lines.splice(sectionStart, sectionEnd - sectionStart, ...blockLines);
  } else {
    if (lines.length > 0 && lines[lines.length - 1].trim() !== "") {
      lines.push("");
    }
    lines.push(...blockLines);
  }

  writeFileSync(CONFIG_PATH, lines.join("\n"), "utf8");
  return next;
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
