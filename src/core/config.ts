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
import { basename, dirname, isAbsolute, join, resolve } from "node:path";
import {
  CONFIG_PATH,
  ENV_PATH,
  K9_HOME,
  PROJECTS_DIR,
  RUNS_DIR,
  RUNTIME_DIR,
  WORKTREES_DIR,
  expandHome,
  projectDocumentPath,
} from "./paths";
import {
  BRANCH_NAME_PATTERN,
  REPO_SLUG_PATTERN,
  SCOPED_ONLY_KEYS,
  SLUG_PATTERN,
  guardInstanceConfig,
  isPathInside,
  pathsOverlap,
  repoNameOf,
  repoOwnerOf,
  sameRepoSlug,
  slugify,
} from "./projects";
import type {
  AutonomyConfig,
  AutonomyLevel,
  CloudTestSetting,
  ConfigLayout,
  HubConfig,
  K9Config,
  ProjectConfig,
  RepoConfig,
  RepoPlatform,
  SelfPRMode,
  WebConsoleConfig,
} from "./types";

export const DEFAULT_AUTONOMY_CONFIG: AutonomyConfig = {
  default_level: "babysit",
  auto_fix_ci_and_conflicts: true,
  auto_triage_review_threads: true,
  auto_advance_reproduced_issue: false,
  auto_followup_new_comments: true,
  auto_verify_after_qa: true,
  auto_interrogate_high_risk: true,
  comment_gate: false,
  auto_fix_gate_findings: true,
  auto_ship_after_gates: true,
  require_independent_verifier: false,
  verifier_harness: "claude",
  auto_restack_children: true,
};

export const DEFAULT_REPORT_LANGUAGE = "en";

export const GITHUB_LANGUAGES: Record<string, string> = {
  en: "English",
  "zh-CN": "Simplified Chinese",
  "zh-TW": "Traditional Chinese",
  ja: "Japanese",
  ko: "Korean",
  es: "Spanish",
  fr: "French",
  de: "German",
  "pt-BR": "Brazilian Portuguese",
  ru: "Russian",
};

export const DEFAULT_GITHUB_LANGUAGE = "en";

export function githubLanguageCode(value: unknown): string {
  return typeof value === "string" && Object.hasOwn(GITHUB_LANGUAGES, value.trim()) ? value.trim() : DEFAULT_GITHUB_LANGUAGE;
}

export const DEFAULT_WEB_CONFIG: WebConsoleConfig = {
  enabled: false,
  host: "127.0.0.1",
  port: 9099,
};

const DEFAULT_MEMORY_LIMIT_USD = 3;

const DEFAULT_CONFIG_TOML = `max_concurrency = 2
poll_interval_seconds = 120
stall_timeout_minutes = 30
finished_tab_close_minutes = 30
draft_only = true
auto_poll_github = true
report_language = "${DEFAULT_REPORT_LANGUAGE}"

[notifications]
macos_popup = true

[pr_policy]
self_pr_mode = "track_only"

[autonomy]
default_level = "babysit"
auto_fix_ci_and_conflicts = true
auto_triage_review_threads = true
auto_advance_reproduced_issue = false
auto_followup_new_comments = true
auto_verify_after_qa = true
auto_interrogate_high_risk = true
comment_gate = false
auto_fix_gate_findings = true
auto_ship_after_gates = true
require_independent_verifier = false
verifier_harness = "claude"
auto_restack_children = true

[memory]
enabled = true
daily_limit_usd = 3

[skills]
disabled = []

[k9_agent]
shell = true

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
names = []
udids = []

[build_cache]
enabled = true
root = "~/.k9/cache"
device_derived_path = ""
enable_cas = true

[web]
enabled = false
host = "127.0.0.1"
port = 9099
`;

const DEFAULT_ENV_TEMPLATE = `ANTHROPIC_API_KEY=
GEMINI_API_KEY=
`;

export function ensureK9Home(): void {
  mkdirSync(K9_HOME, { recursive: true });
  mkdirSync(RUNTIME_DIR, { recursive: true });
  mkdirSync(RUNS_DIR, { recursive: true });
  mkdirSync(PROJECTS_DIR, { recursive: true });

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

type RawTable = Record<string, unknown>;

const REPO_FIELD_KEYS = ["repo", "repo_path", "worktree_root", "base_branch"] as const;

export const DEVICE_DERIVED_PATH_TOKEN = "{{DEVICE_DERIVED_PATH}}";

export const PREVIEW_PORT_TOKEN = "{{PORT}}";

export function previewCommandProblem(command: string): string | null {
  if (/[\r\n]/.test(command)) {
    return "preview_command must be a single line";
  }
  const unknown = command.match(/\{\{[^{}]*\}\}/g)?.find((token) => token !== PREVIEW_PORT_TOKEN);
  return unknown ? `preview_command supports only the ${PREVIEW_PORT_TOKEN} placeholder, not ${unknown}` : null;
}

export function deviceInstallCommandProblem(command: string): string | null {
  if (/[\r\n]/.test(command)) {
    return "device_install_command must be a single line";
  }
  const unknown = command.match(/\{\{[^{}]*\}\}/g)?.find((token) => token !== DEVICE_DERIVED_PATH_TOKEN);
  return unknown
    ? `device_install_command supports only the ${DEVICE_DERIVED_PATH_TOKEN} placeholder, not ${unknown}`
    : null;
}

function isTable(value: unknown): value is RawTable {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function rawText(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

function absolutePath(value: string): string | null {
  const expanded = expandHome(value);
  return isAbsolute(expanded) ? resolve(expanded) : null;
}

function strictAutonomyLevel(value: unknown, where: string, problems: string[]): AutonomyLevel | undefined {
  if (value === undefined || value === "manual" || value === "babysit" || value === "autopilot") {
    return value;
  }
  problems.push(`${where}: autonomy_level must be "manual", "babysit" or "autopilot"; using manual`);
  return "manual";
}

function parseHub(value: unknown, problems: string[]): HubConfig | undefined {
  if (value === undefined) {
    return undefined;
  }
  const raw = value && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
  const address = typeof raw.url === "string" ? raw.url.trim().replace(/\/+$/, "") : "";
  const url = /^(https:\/\/[^/?#\s]+|http:\/\/(localhost|127\.0\.0\.1)(:\d+)?)$/.test(address) ? address : "";
  if (!url) {
    problems.push("[hub]: url must be the https address of your hub, without a path; nothing is reported until it is");
  }
  for (const key of ["runs", "screenshots"] as const) {
    if (raw[key] !== undefined && typeof raw[key] !== "boolean") {
      problems.push(`[hub]: ${key} must be true or false; using false`);
    }
  }
  const machine = typeof raw.machine === "string" ? raw.machine.trim() : "";
  if (raw.machine !== undefined && !/^[a-z0-9][a-z0-9-]{0,39}$/.test(machine)) {
    problems.push("[hub]: machine uses lowercase letters, digits and dashes; using the name of this Mac");
  }
  return {
    url,
    ...(/^[a-z0-9][a-z0-9-]{0,39}$/.test(machine) ? { machine } : {}),
    runs: raw.runs === true,
    screenshots: raw.screenshots === true,
  };
}

function strictCloudTest(value: unknown, where: string, problems: string[]): CloudTestSetting | undefined {
  if (value === undefined || value === "cloud" || value === "local") {
    return value;
  }
  problems.push(`${where}: cloud_test must be "cloud" or "local"; ignored`);
  return undefined;
}

function strictFlag(
  value: unknown,
  strict: boolean,
  key: string,
  where: string,
  problems: string[]
): boolean | undefined {
  if (value === undefined || typeof value === "boolean") {
    return value;
  }
  problems.push(`${where}: ${key} must be true or false; using ${strict}`);
  return strict;
}

function configuredEngine(
  value: unknown,
  engines: ReadonlySet<string>,
  where: string,
  problems: string[]
): string | undefined {
  if (value === undefined) {
    return undefined;
  }
  const name = rawText(value);
  if (engines.has(name)) {
    return name;
  }
  problems.push(`${where}: engine ${JSON.stringify(value)} is not defined in [executor.engines]; ignored`);
  return undefined;
}

function normalizeRepo(
  projectId: string,
  key: string,
  raw: unknown,
  legacyLayout: boolean,
  engines: ReadonlySet<string>,
  where: string,
  problems: string[]
): RepoConfig | null {
  if (!isTable(raw)) {
    problems.push(`${where} is not a table; ignored`);
    return null;
  }
  const repo = rawText(raw.repo);
  if (!REPO_SLUG_PATTERN.test(repo)) {
    problems.push(`${where}: repo must look like owner/name or host/group/name; repository ignored`);
    return null;
  }
  const repoPath = absolutePath(rawText(raw.repo_path));
  if (!repoPath) {
    problems.push(`${where}: repo_path must be an absolute path or start with ~/; repository ignored`);
    return null;
  }
  const rawWorktreeRoot = rawText(raw.worktree_root);
  const worktreeRoot = rawWorktreeRoot ? absolutePath(rawWorktreeRoot) : join(WORKTREES_DIR, key);
  if (!worktreeRoot) {
    problems.push(`${where}: worktree_root must be an absolute path or start with ~/; repository ignored`);
    return null;
  }
  let baseBranch = rawText(raw.base_branch).replace(/^origin\//, "") || "main";
  if (!BRANCH_NAME_PATTERN.test(baseBranch)) {
    problems.push(`${where}: base_branch "${baseBranch}" is not a valid branch name; using main`);
    baseBranch = "main";
  }
  const fallbackPlatform: RepoPlatform = legacyLayout ? "ios" : "generic";
  let platform = fallbackPlatform;
  if (raw.platform === "ios" || raw.platform === "generic" || raw.platform === "web") {
    platform = raw.platform;
  } else if (raw.platform !== undefined) {
    problems.push(`${where}: platform must be "ios", "web" or "generic"; using ${fallbackPlatform}`);
  }
  let githubSync = true;
  if (!legacyLayout) {
    if (typeof raw.github_sync === "boolean") {
      githubSync = raw.github_sync;
    } else if (raw.github_sync !== undefined) {
      problems.push(`${where}: github_sync must be true or false; using true`);
    }
  }
  for (const key of ["paused", "auto_ship_after_gates"]) {
    if (raw[key] !== undefined) {
      problems.push(`${where}: ${key} is set per project, not per repository; ignored`);
    }
  }
  let deviceInstallCommand = rawText(raw.device_install_command);
  const commandProblem =
    raw.device_install_command !== undefined && typeof raw.device_install_command !== "string"
      ? "device_install_command must be a string"
      : deviceInstallCommandProblem(deviceInstallCommand);
  if (commandProblem) {
    problems.push(`${where}: ${commandProblem}; device install turned off`);
    deviceInstallCommand = "";
  }
  let previewCommand = rawText(raw.preview_command);
  const previewProblem =
    raw.preview_command !== undefined && typeof raw.preview_command !== "string"
      ? "preview_command must be a string"
      : previewCommandProblem(previewCommand);
  if (previewProblem) {
    problems.push(`${where}: ${previewProblem}; preview turned off`);
    previewCommand = "";
  }
  return {
    key,
    project_id: projectId,
    repo,
    repo_path: repoPath,
    worktree_root: worktreeRoot,
    base_branch: baseBranch,
    role: rawText(raw.role),
    description: rawText(raw.description),
    platform,
    github_sync: githubSync,
    legacy_task_ids: legacyLayout || raw.legacy_task_ids === true,
    device_install_command: deviceInstallCommand,
    preview_command: previewCommand,
    autonomy_level: strictAutonomyLevel(raw.autonomy_level, where, problems),
    engine: configuredEngine(raw.engine, engines, where, problems),
    cloud_test: strictCloudTest(raw.cloud_test, where, problems),
  };
}

function dropConflictingRepos(projects: ProjectConfig[], problems: string[]): void {
  const all = projects.flatMap((project) => project.repos);
  const dropped = new Set<RepoConfig>();

  const byKey = new Map<string, RepoConfig[]>();
  for (const repo of all) {
    byKey.set(repo.key, [...(byKey.get(repo.key) ?? []), repo]);
  }
  for (const [key, group] of byKey) {
    if (group.length > 1) {
      for (const repo of group) {
        dropped.add(repo);
      }
      problems.push(
        `Repository key "${key}" is defined in projects ${group.map((repo) => repo.project_id).join(", ")}; none of them is loaded`
      );
    }
  }

  const flagged = all.filter((repo) => repo.legacy_task_ids && !dropped.has(repo));
  if (flagged.length > 1) {
    for (const repo of flagged) {
      dropped.add(repo);
    }
    problems.push(
      `legacy_task_ids is set on ${flagged.map((repo) => repo.key).join(", ")}; only one repository may set it, so none of them is loaded`
    );
  }

  const kept: RepoConfig[] = [];
  for (const repo of all) {
    if (dropped.has(repo)) {
      continue;
    }
    const mine = [repo.repo_path, repo.worktree_root];
    const sameSlug = kept.find((other) => sameRepoSlug(other.repo, repo.repo));
    const overlapping = kept.find((other) =>
      [other.repo_path, other.worktree_root].some((theirs) => mine.some((path) => pathsOverlap(theirs, path)))
    );
    const clash = sameSlug
      ? `${repo.repo} is already configured as "${sameSlug.key}"`
      : overlapping
        ? `its repo_path or worktree_root overlaps a path of "${overlapping.key}"`
        : mine.some((path) => isPathInside(path, PROJECTS_DIR))
          ? `its repo_path or worktree_root is inside ${PROJECTS_DIR}`
          : null;
    if (clash) {
      dropped.add(repo);
      problems.push(`[projects.${repo.project_id}.repos.${repo.key}]: ${clash}; repository ignored`);
      continue;
    }
    kept.push(repo);
  }

  for (const project of projects) {
    project.repos = project.repos.filter((repo) => !dropped.has(repo));
  }
}

function normalizeProjects(root: RawTable): {
  projects: ProjectConfig[];
  layout: ConfigLayout;
  problems: string[];
} {
  const problems: string[] = [];
  const projects: ProjectConfig[] = [];
  const engines = new Set(
    isTable(root.executor) && isTable(root.executor.engines) ? Object.keys(root.executor.engines) : []
  );
  let layout: ConfigLayout = "empty";

  if (root.projects !== undefined) {
    layout = "projects";
    if (REPO_FIELD_KEYS.some((key) => root[key] !== undefined)) {
      problems.push(
        "Root keys repo, repo_path, worktree_root and base_branch are ignored because [projects] is defined"
      );
    }
    if (!isTable(root.projects)) {
      problems.push("projects must be written as [projects.<id>] tables; ignored");
    }
    for (const [id, rawProject] of Object.entries(isTable(root.projects) ? root.projects : {})) {
      const where = `[projects.${id}]`;
      if (!SLUG_PATTERN.test(id)) {
        problems.push(`${where}: project ids use 1 to 32 lowercase letters, digits or "-"; project ignored`);
        continue;
      }
      if (!isTable(rawProject)) {
        problems.push(`${where} is not a table; ignored`);
        continue;
      }
      if (rawProject.instructions !== undefined) {
        problems.push(`${where}: instructions is not supported; the shared document is ${projectDocumentPath(id)}`);
      }
      const project: ProjectConfig = {
        id,
        name: rawText(rawProject.name) || id,
        description: rawText(rawProject.description),
        paused: strictFlag(rawProject.paused, true, "paused", where, problems) ?? false,
        autonomy_level: strictAutonomyLevel(rawProject.autonomy_level, where, problems),
        auto_ship_after_gates: strictFlag(
          rawProject.auto_ship_after_gates,
          false,
          "auto_ship_after_gates",
          where,
          problems
        ),
        engine: configuredEngine(rawProject.engine, engines, where, problems),
        cloud_test: strictCloudTest(rawProject.cloud_test, where, problems),
        instructions_path: projectDocumentPath(id),
        repos: [],
      };
      if (rawProject.repos !== undefined && !isTable(rawProject.repos)) {
        problems.push(`${where}.repos must be written as [projects.${id}.repos.<key>] tables; ignored`);
      }
      for (const [key, rawRepo] of Object.entries(isTable(rawProject.repos) ? rawProject.repos : {})) {
        const repoWhere = `[projects.${id}.repos.${key}]`;
        if (!SLUG_PATTERN.test(key)) {
          problems.push(`${repoWhere}: repository keys use 1 to 32 lowercase letters, digits or "-"; repository ignored`);
          continue;
        }
        const repo = normalizeRepo(id, key, rawRepo, false, engines, repoWhere, problems);
        if (repo) {
          project.repos.push(repo);
        }
      }
      projects.push(project);
    }
  } else if (rawText(root.repo)) {
    layout = "legacy";
    const name = repoNameOf(rawText(root.repo));
    const key = slugify(name) || "repo";
    const repo = normalizeRepo(
      key,
      key,
      {
        repo: root.repo,
        repo_path: root.repo_path,
        worktree_root: root.worktree_root,
        base_branch: root.base_branch,
      },
      true,
      engines,
      "config.toml root keys",
      problems
    );
    if (repo) {
      projects.push({
        id: key,
        name: name || key,
        description: "",
        paused: false,
        instructions_path: projectDocumentPath(key),
        repos: [repo],
      });
    }
  }

  dropConflictingRepos(projects, problems);
  return { projects, layout, problems };
}

export function loadConfig(): K9Config {
  ensureK9Home();
  return parseConfig(readFileSync(CONFIG_PATH, "utf8"));
}

export function defaultConfig(): K9Config {
  return parseConfig(DEFAULT_CONFIG_TOML);
}

export function parseConfig(raw: string): K9Config {
  const parsed = Bun.TOML.parse(raw) as unknown as K9Config;
  const root = parsed as unknown as RawTable;
  const { projects, layout, problems } = normalizeProjects(root);
  const rest: RawTable = { ...root };
  for (const key of [...SCOPED_ONLY_KEYS, "current_repo"]) {
    delete rest[key];
  }

  const cacheRoot = expandHome(parsed.build_cache?.root || "~/.k9/cache");
  const rawDeviceDerived =
    typeof parsed.build_cache?.device_derived_path === "string"
      ? parsed.build_cache.device_derived_path.trim()
      : "";
  const deviceDerivedPath = rawDeviceDerived ? expandHome(rawDeviceDerived) : "";
  const rawCasPath =
    typeof parsed.build_cache?.cas_path === "string"
      ? parsed.build_cache.cas_path.trim()
      : "";
  const casPath = rawCasPath ? expandHome(rawCasPath) : "";

  const repoOwners: string[] = [];
  for (const repo of projects.flatMap((project) => project.repos)) {
    if (!repo.github_sync) {
      continue;
    }
    const owner = repoOwnerOf(repo.repo);
    if (owner && !repoOwners.some((seen) => seen.toLowerCase() === owner.toLowerCase())) {
      repoOwners.push(owner);
    }
  }
  const rawSelfAuthors = Array.isArray(parsed.pr_policy?.self_authors)
    ? parsed.pr_policy.self_authors
        .map((author) => (typeof author === "string" ? author.trim() : ""))
        .filter(Boolean)
    : repoOwners;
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
    auto_followup_new_comments:
      parsed.autonomy?.auto_followup_new_comments !== undefined
        ? parsed.autonomy.auto_followup_new_comments === true
        : DEFAULT_AUTONOMY_CONFIG.auto_followup_new_comments,
    auto_verify_after_qa:
      parsed.autonomy?.auto_verify_after_qa !== undefined
        ? parsed.autonomy.auto_verify_after_qa === true
        : DEFAULT_AUTONOMY_CONFIG.auto_verify_after_qa,
    auto_interrogate_high_risk:
      parsed.autonomy?.auto_interrogate_high_risk !== undefined
        ? parsed.autonomy.auto_interrogate_high_risk === true
        : DEFAULT_AUTONOMY_CONFIG.auto_interrogate_high_risk,
    comment_gate:
      parsed.autonomy?.comment_gate !== undefined
        ? parsed.autonomy.comment_gate === true
        : DEFAULT_AUTONOMY_CONFIG.comment_gate,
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

  const rawWebHost = typeof parsed.web?.host === "string" ? parsed.web.host.trim() : "";
  const webHost = rawWebHost || DEFAULT_WEB_CONFIG.host;
  const rawWebPort = parsed.web?.port;
  let webPort = DEFAULT_WEB_CONFIG.port;
  if (rawWebPort !== undefined) {
    const parsedPort = Number(rawWebPort);
    if (Number.isInteger(parsedPort) && parsedPort >= 1 && parsedPort <= 65535) {
      webPort = parsedPort;
    } else {
      problems.push(`[web]: port must be an integer between 1 and 65535; using ${DEFAULT_WEB_CONFIG.port}`);
    }
  }

  const rawMemoryLimit: unknown = parsed.memory?.daily_limit_usd ?? DEFAULT_MEMORY_LIMIT_USD;
  const memoryLimit =
    typeof rawMemoryLimit === "number" && !Number.isNaN(rawMemoryLimit)
      ? Math.min(100, Math.max(1, Math.floor(rawMemoryLimit)))
      : DEFAULT_MEMORY_LIMIT_USD;
  if (memoryLimit !== rawMemoryLimit) {
    problems.push(`[memory]: daily_limit_usd must be a whole number from 1 to 100; using ${memoryLimit}`);
  }

  const rawDisabledSkills: unknown = parsed.skills?.disabled ?? [];
  const listedSkills: unknown[] = Array.isArray(rawDisabledSkills) ? rawDisabledSkills : [];
  const disabledSkills = [
    ...new Set(listedSkills.filter((name): name is string => typeof name === "string" && name.trim() !== "")),
  ];
  if (!Array.isArray(rawDisabledSkills) || listedSkills.some((name) => typeof name !== "string")) {
    problems.push("[skills]: disabled must be a list of skill names; other values are ignored");
  }

  const hub = parseHub(root.hub, problems);
  const maxConcurrency = Math.max(1, Number(parsed.max_concurrency || 2));
  let cloudTestMaxConcurrency: number | undefined;
  if (root.cloud_test_max_concurrency !== undefined) {
    const rawCloudMax = Number(root.cloud_test_max_concurrency);
    if (Number.isInteger(rawCloudMax) && rawCloudMax >= 1) {
      cloudTestMaxConcurrency = rawCloudMax;
    } else {
      problems.push("cloud_test_max_concurrency must be a positive integer; ignored");
    }
  }

  return guardInstanceConfig({
    ...(rest as unknown as K9Config),
    projects,
    config_layout: layout,
    config_problems: problems,
    max_concurrency: maxConcurrency,
    ...(cloudTestMaxConcurrency !== undefined ? { cloud_test_max_concurrency: cloudTestMaxConcurrency } : {}),
    poll_interval_seconds: Math.max(15, Number(parsed.poll_interval_seconds || 120)),
    stall_timeout_minutes: Math.max(5, Number(parsed.stall_timeout_minutes || 30)),
    finished_tab_close_minutes: Math.min(1440, Math.max(5, Number(parsed.finished_tab_close_minutes || 30))),
    draft_only: parsed.draft_only !== false,
    auto_poll_github: parsed.auto_poll_github !== false,
    report_language:
      typeof parsed.report_language === "string" && parsed.report_language.trim()
        ? parsed.report_language.trim()
        : DEFAULT_REPORT_LANGUAGE,
    github_language: githubLanguageCode(parsed.github_language),
    notifications: {
      macos_popup: parsed.notifications?.macos_popup !== false,
    },
    pr_policy: {
      self_authors: rawSelfAuthors,
      self_pr_mode: selfPRMode,
    },
    autonomy,
    memory: {
      enabled: parsed.memory?.enabled !== false,
      daily_limit_usd: memoryLimit,
    },
    skills: {
      disabled: disabledSkills,
    },
    k9_agent: {
      shell: parsed.k9_agent?.shell !== false,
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
      max_in_use: Math.max(1, Number(parsed.simulators?.max_in_use || maxConcurrency)),
    },
    build_cache: {
      enabled: parsed.build_cache?.enabled !== false,
      root: cacheRoot,
      device_derived_path: deviceDerivedPath,
      enable_cas: parsed.build_cache?.enable_cas !== false,
      ...(casPath ? { cas_path: casPath } : {}),
    },
    web: {
      enabled: parsed.web?.enabled === true,
      host: webHost,
      port: webPort,
    },
    hub,
  });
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
  const raw = typeof config.build_cache.cas_path === "string" ? config.build_cache.cas_path.trim() : "";
  if (!raw) {
    return "";
  }
  const dir = expandHome(raw);
  if (config.build_cache.enabled && config.build_cache.enable_cas) {
    mkdirSync(dir, { recursive: true });
  }
  return dir;
}

const FAST_SIM_BUILD_FLAGS = [
  "SWIFT_EMIT_LOC_STRINGS=NO",
  "ENABLE_PREVIEWS=NO",
  "ENABLE_DEBUG_DYLIB=NO",
];

export function resolveSimBuildFlags(config: K9Config): string {
  const flags: string[] = [];
  if (config.build_cache.enabled && config.build_cache.enable_cas) {
    flags.push("COMPILATION_CACHE_ENABLE_CACHING=YES");
    const casPath = resolveXcodeCasPath(config);
    if (casPath) {
      flags.push(`COMPILATION_CACHE_CAS_PATH=${casPath}`);
    }
  }
  flags.push(...FAST_SIM_BUILD_FLAGS);
  return flags.join(" ");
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
    if (!node || typeof node !== "object" || Array.isArray(node) || !Object.hasOwn(node, part)) {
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

export function writeSecret(name: string, value: string): void {
  if (!/^[A-Z_][A-Z0-9_]*$/.test(name)) {
    throw new Error("API key variable names use uppercase letters, digits and _, and cannot start with a digit");
  }
  ensureK9Home();
  const target = existsSync(ENV_PATH) ? realpathSync(ENV_PATH) : ENV_PATH;
  const raw = existsSync(target) ? readFileSync(target, "utf8") : "";
  const eol = raw.includes("\r\n") ? "\r\n" : "\n";
  const lines = raw ? raw.split(/\r?\n/) : [];
  if (lines.length > 0 && lines[lines.length - 1] === "") {
    lines.pop();
  }
  const assignment = new RegExp(`^\\s*(?:export\\s+)?${name}\\s*=`);
  const next: string[] = [];
  let placed = false;
  for (const line of lines) {
    if (!assignment.test(line)) {
      next.push(line);
      continue;
    }
    if (!placed && value) {
      next.push(`${name}=${value}`);
    }
    placed = true;
  }
  if (!placed && value) {
    next.push(`${name}=${value}`);
  }
  const text = next.length > 0 ? `${next.join(eol)}${eol}` : "";
  const tempPath = join(dirname(target), `.${basename(target)}.${process.pid}.${Date.now()}.tmp`);
  try {
    writeFileSync(tempPath, text, { encoding: "utf8", mode: 0o600, flag: "wx" });
    chmodSync(tempPath, 0o600);
    renameSync(tempPath, target);
  } catch (err) {
    try {
      unlinkSync(tempPath);
    } catch {}
    throw err;
  }
}

export function resolveSecret(envName: string): string | null {
  const fromFile = loadSecrets()[envName];
  if (fromFile) {
    return fromFile;
  }
  const fromEnv = process.env[envName];
  return fromEnv && fromEnv.trim() ? fromEnv.trim() : null;
}
