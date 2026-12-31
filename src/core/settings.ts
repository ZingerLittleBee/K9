import { copyFileSync, existsSync, mkdirSync, readFileSync, statSync } from "node:fs";
import { basename, isAbsolute, join, resolve } from "node:path";
import { agentBudgetBlocked, agentModelProblem, agentProviderLabel } from "./agent-model";
import {
  deviceInstallCommandProblem,
  previewCommandProblem,
  GITHUB_LANGUAGES,
  loadConfig,
  writeConfigEdits,
  writeSecret,
  type ConfigEdit,
  type TomlValue,
} from "./config";
import { credentialStore, credentialSummarySync } from "./credentials";
import type { K9Database } from "./db";
import { DEMO_MODE, readDemoState } from "./demo";
import { getProviderOrder } from "./dispatcher";
import type { LogFn } from "./engine";
import { runCommand } from "./exec";
import { getCanonicalRepoSlug } from "./github";
import { memoryHold } from "./memory-hold";
import { collapseHome, CONFIG_PATH, ENV_PATH, expandHome, K9_HOME, PROJECTS_DIR, WORKTREES_DIR } from "./paths";
import {
  BRANCH_NAME_PATTERN,
  PROJECT_DOCUMENT_INLINE_LIMIT,
  REPO_SLUG_PATTERN,
  SLUG_PATTERN,
  ensureProjectInstructions,
  findProject,
  findRepo,
  hasAnyGitHubSyncRepo,
  idFormProblems,
  isGitHubSyncEnabled,
  isLocalClone,
  isPathInside,
  legacyRepo,
  listRepos,
  pathsOverlap,
  readProjectInstructions,
  sameRepoSlug,
  summarizeProjects,
  taskUrlSlug,
} from "./projects";
import { forgetPause, notePauseStart, projectPausedSince } from "./project-pause";
import { shellQuote } from "./prompts";
import {
  detectGitBaseBranch,
  detectGitOrigin,
  discoverGitRepos,
  inferRepositoryPlatform,
  isGitHubOriginUrl,
  listImmediateChildGitRepos,
  uniqueRepositoryKey,
} from "./repo-discovery";
import {
  familyOf,
  listAvailableSimulators,
  selectPoolSimulators,
  type PoolReason,
  type SimDevice,
} from "./sim-pool";
import { listSkills } from "./skills";
import {
  SUBSCRIPTIONS,
  channelReadiness,
  channelSubscription,
  requireSubscription,
  subscriptionForType,
  type SubscriptionLoginResult,
} from "./subscriptions";
import type {
  ApiUsageReport,
  AutonomyConfig,
  ConfigLayout,
  EffortLevel,
  K9Config,
  MemoryHold,
  ProjectSummary,
  PromptMode,
  ProviderAuth,
  ProviderConfig,
  ProviderType,
  RepoPlatform,
  RepoSummary,
  SelfPRMode,
  SetupEnvironment,
} from "./types";
import { buildApiUsageReport, renameApiUsageChannel } from "./usage";

export type SettingsDeviceFamily = "iphone" | "ipad" | "other";

export interface SettingsValues {
  repo: string;
  repo_path: string;
  worktree_root: string;
  max_concurrency: number;
  poll_interval_seconds: number;
  stall_timeout_minutes: number;
  finished_tab_close_minutes: number;
  draft_only: boolean;
  auto_poll_github: boolean;
  report_language: string;
  github_language: string;
  macos_popup: boolean;
  memory_enabled: boolean;
  memory_daily_limit_usd: number;
  skills_disabled: string[];
  k9_agent_shell: boolean;
  self_authors: string[];
  self_pr_mode: SelfPRMode;
  autonomy: AutonomyConfig;
  active_provider: string;
  fallback_providers: string[];
  provider_effort: EffortLevel;
  active_engine: string;
  fallback_engines: string[];
  engine_effort: EffortLevel;
  simulator_names: string[];
  simulator_udids: string[];
  simulator_max_in_use: number;
  build_cache_enabled: boolean;
  build_cache_root: string;
  device_derived_path: string;
  enable_cas: boolean;
  cas_path: string;
}

export interface SettingsProvider {
  name: string;
  type: string;
  auth: ProviderAuth;
  subscription: string | null;
  model: string;
  api_key_env: string;
  base_url: string | null;
  key_configured: boolean;
  monthly_budget_usd: number | null;
  input_usd_per_mtok: number | null;
  output_usd_per_mtok: number | null;
  cache_read_usd_per_mtok: number | null;
  cache_write_usd_per_mtok: number | null;
}

export interface SettingsEngine {
  name: string;
  command: string;
  args: string[];
  prompt_mode: PromptMode;
  installed: boolean;
  command_path: string | null;
}

export interface SettingsServerInfo {
  pid: number;
  started_at: string;
  poll_interval_effective_seconds: number;
  paused: boolean;
  last_tick_at: string | null;
}

export interface SettingsSimulator {
  udid: string;
  name: string;
  model: string;
  runtime: string;
  family: SettingsDeviceFamily;
  state: string;
  in_pool: boolean;
  pool_reason: PoolReason | null;
  leased_task_id: string | null;
}

export interface SettingsDeviceType {
  identifier: string;
  name: string;
  family: SettingsDeviceFamily;
}

export interface SettingsRuntime {
  identifier: string;
  name: string;
  supported_device_types: string[];
}

export interface SettingsRepo extends RepoSummary {
  open_task_count: number;
  repo_path_ok: boolean;
}

export interface SettingsProject extends Omit<ProjectSummary, "repos"> {
  repos: SettingsRepo[];
  instructions_exists: boolean;
  instructions_chars: number;
  instructions_error: string | null;
}

export interface SettingsSubscription {
  id: string;
  label: string;
  plan: string;
  provider_type: string;
  default_model: string;
  signed_in: boolean;
  account: string | null;
  expires_at: string | null;
  problem: string | null;
  channels: string[];
}

export interface SettingsSkill {
  name: string;
  description: string;
  location: string;
  by_name_only: boolean;
  enabled: boolean;
}

export interface SettingsPayload {
  config_path: string;
  k9_home: string;
  env_path: string;
  values: SettingsValues;
  providers: SettingsProvider[];
  subscriptions: SettingsSubscription[];
  engines: SettingsEngine[];
  agent_model: string | null;
  agent_model_budget_blocked: boolean;
  agent_model_problem: string | null;
  memory_waiting: MemoryHold["reason"] | null;
  skills: SettingsSkill[];
  github_login: string | null;
  server: SettingsServerInfo;
  simulators: SettingsSimulator[];
  simulator_device_types: SettingsDeviceType[];
  simulator_runtimes: SettingsRuntime[];
  projects: SettingsProject[];
  config_layout: ConfigLayout;
  config_problems: string[];
  origin_update: OriginUpdate | null;
  document_inline_limit: number;
  api_usage: ApiUsageReport;
  environment: SetupEnvironment | null;
}

export interface BatchAddedRepo {
  key: string;
  repo: string;
  repo_path: string;
  platform: RepoPlatform;
  github_sync: boolean;
  base_branch: string;
  worktree_root: string;
}

export interface BatchSkippedRepo {
  repo_path: string;
  key?: string;
  repo?: string;
  reason: string;
}

export interface BatchErrorRepo {
  repo_path: string;
  key?: string;
  error: string;
}

export interface BatchAddReposResult {
  project_id: string;
  added: BatchAddedRepo[];
  skipped: BatchSkippedRepo[];
  errors: BatchErrorRepo[];
}

export interface OriginUpdate {
  repo_path: string;
  origin: string;
  repo: string;
  command: string;
}

export interface SettingsEffects {
  decisionBriefs: boolean;
  simulatorPool: boolean;
  tick: boolean;
  originUpdate?: OriginUpdate;
}

export interface BuildSettingsOptions {
  awaitSimulatorCatalog?: boolean;
  awaitProbes?: boolean;
  probeGitHub?: boolean;
  originUpdate?: OriginUpdate;
  onProbeUpdated?: () => void;
}

export type SettingsMutation =
  | "settings_set"
  | "settings_upsert_provider"
  | "settings_remove_provider"
  | "settings_upsert_engine"
  | "settings_remove_engine"
  | "settings_create_simulator"
  | "settings_upsert_project"
  | "settings_remove_project"
  | "settings_upsert_repo"
  | "settings_remove_repo"
  | "settings_set_secret"
  | "subscription_logout";

type Payload = Record<string, unknown> | undefined;
type SettingParser = (value: unknown, config: K9Config, key: string) => TomlValue;

interface SettingRule {
  parse: SettingParser;
  resettable: boolean;
}

interface SimctlDeviceType {
  identifier: string;
  name: string;
  productFamily?: string;
}

interface SimctlRuntime {
  identifier: string;
  name: string;
  version?: string;
  platform?: string;
  isAvailable?: boolean;
  supportedDeviceTypes?: SimctlDeviceType[];
}

interface SimulatorCatalog {
  devices: SimDevice[];
  deviceTypes: SimctlDeviceType[];
  runtimes: SimctlRuntime[];
}

const GITHUB_LOGIN_TTL_MS = 10 * 60 * 1000;
const GITHUB_LOGIN_FAILURE_TTL_MS = 60 * 1000;
const SIMULATOR_CATALOG_TTL_MS = 30 * 1000;
const EFFORT_LEVELS: EffortLevel[] = ["low", "medium", "high", "xhigh", "max"];
const PROVIDER_TYPES: ProviderType[] = ["anthropic", "gemini", "openai"];
const PROVIDER_BILLING_FIELDS = [
  "monthly_budget_usd",
  "input_usd_per_mtok",
  "output_usd_per_mtok",
  "cache_read_usd_per_mtok",
  "cache_write_usd_per_mtok",
] as const;
type ProviderBillingField = (typeof PROVIDER_BILLING_FIELDS)[number];
const PROMPT_MODES: PromptMode[] = ["flag_i", "positional"];
const AUTONOMY_FLAGS = [
  "auto_fix_ci_and_conflicts",
  "auto_triage_review_threads",
  "auto_advance_reproduced_issue",
  "auto_followup_new_comments",
  "auto_verify_after_qa",
  "auto_interrogate_high_risk",
  "comment_gate",
  "auto_fix_gate_findings",
  "auto_ship_after_gates",
  "require_independent_verifier",
  "auto_restack_children",
] as const;
const ENTRY_NAME_PATTERN = /^[a-z0-9_-]{1,32}$/;
const ENV_NAME_PATTERN = /^[A-Z_][A-Z0-9_]*$/;
const GITHUB_LOGIN_PATTERN = /^[A-Za-z0-9-]{1,39}$/;
const NO_EFFECTS: SettingsEffects = { decisionBriefs: false, simulatorPool: false, tick: false };
const EMPTY_SIMULATOR_CATALOG: SimulatorCatalog = { devices: [], deviceTypes: [], runtimes: [] };

function simulatorCatalogKey(catalog: SimulatorCatalog): string {
  return JSON.stringify({
    devices: [...catalog.devices]
      .sort((a, b) => a.udid.localeCompare(b.udid))
      .map((device) => ({
        udid: device.udid,
        name: device.name,
        state: device.state,
        isAvailable: device.isAvailable,
        deviceTypeIdentifier: device.deviceTypeIdentifier ?? null,
        runtime: device.runtime,
      })),
    deviceTypes: [...catalog.deviceTypes]
      .sort((a, b) => a.identifier.localeCompare(b.identifier))
      .map((type) => ({
        identifier: type.identifier,
        name: type.name,
        productFamily: type.productFamily ?? null,
      })),
    runtimes: [...catalog.runtimes]
      .sort((a, b) => a.identifier.localeCompare(b.identifier))
      .map((runtime) => ({
        identifier: runtime.identifier,
        name: runtime.name,
        version: runtime.version ?? null,
        platform: runtime.platform ?? null,
        isAvailable: runtime.isAvailable ?? true,
        supportedDeviceTypes: (runtime.supportedDeviceTypes || []).map((type) => ({
          identifier: type.identifier,
          name: type.name,
        })),
      })),
  });
}

const EMPTY_SIMULATOR_CATALOG_KEY = simulatorCatalogKey(EMPTY_SIMULATOR_CATALOG);

let lastSetupEnvironment: SetupEnvironment | null = null;
let githubLoginCache: { value: string | null; at: number } | null = null;
let githubLoginPending: Promise<string | null> | null = null;
const githubLoginListeners = new Set<() => void>();
let simulatorCatalogCache: { catalog: SimulatorCatalog; at: number; key: string } | null = null;
let simulatorCatalogPending: Promise<SimulatorCatalog> | null = null;
const simulatorCatalogListeners = new Set<() => void>();

function notifyListeners(listeners: Set<() => void>): void {
  const callbacks = [...listeners];
  listeners.clear();
  for (const callback of callbacks) {
    try {
      callback();
    } catch {}
  }
}

function isGitHubLoginFresh(): boolean {
  if (!githubLoginCache) return false;
  const ttl = githubLoginCache.value ? GITHUB_LOGIN_TTL_MS : GITHUB_LOGIN_FAILURE_TTL_MS;
  return Date.now() - githubLoginCache.at < ttl;
}

export function rememberSetupEnvironment(environment: SetupEnvironment): void {
  lastSetupEnvironment = environment;
}

export function refreshGitHubLogin(onUpdated?: () => void): Promise<string | null> {
  if (isGitHubLoginFresh()) {
    return Promise.resolve(githubLoginCache!.value);
  }
  if (onUpdated) {
    githubLoginListeners.add(onUpdated);
  }
  if (!githubLoginPending) {
    const pending: Promise<string | null> = runCommand(["gh", "api", "user", "--jq", ".login"], { timeoutMs: 5000 })
      .then((res) => (res.exitCode === 0 ? res.stdout.trim() || null : null))
      .catch(() => null)
      .then((value) => {
        if (githubLoginPending === pending) {
          const previous = githubLoginCache ? githubLoginCache.value : null;
          githubLoginCache = { value, at: Date.now() };
          githubLoginPending = null;
          if (value !== previous) {
            notifyListeners(githubLoginListeners);
          } else {
            githubLoginListeners.clear();
          }
        }
        return value;
      });
    githubLoginPending = pending;
  }
  return githubLoginPending;
}

function currentGitHubLogin(options?: {
  awaitProbe?: boolean;
  onUpdated?: () => void;
  probe?: boolean;
}): Promise<string | null> {
  if (DEMO_MODE) {
    return Promise.resolve(readDemoState()?.github_login ?? null);
  }
  if (isGitHubLoginFresh()) {
    return Promise.resolve(githubLoginCache!.value);
  }
  if (options?.probe === false) {
    return Promise.resolve(githubLoginCache ? githubLoginCache.value : null);
  }
  const pending = refreshGitHubLogin(options?.onUpdated);
  if (options?.awaitProbe) {
    return pending;
  }
  return Promise.resolve(githubLoginCache ? githubLoginCache.value : null);
}

async function listSimctl<T>(kind: "devicetypes" | "runtimes"): Promise<T[]> {
  try {
    const res = await runCommand(["xcrun", "simctl", "list", kind, "-j"], { timeoutMs: 15000 });
    if (res.exitCode !== 0) {
      return [];
    }
    const parsed = JSON.parse(res.stdout || "{}") as Record<string, unknown>;
    return Array.isArray(parsed[kind]) ? (parsed[kind] as T[]) : [];
  } catch {
    return [];
  }
}

function isSimulatorCatalogFresh(): boolean {
  return Boolean(simulatorCatalogCache && Date.now() - simulatorCatalogCache.at < SIMULATOR_CATALOG_TTL_MS);
}

function refreshSimulatorCatalog(onUpdated?: () => void): Promise<SimulatorCatalog> {
  if (isSimulatorCatalogFresh()) {
    return Promise.resolve(simulatorCatalogCache!.catalog);
  }
  if (onUpdated) {
    simulatorCatalogListeners.add(onUpdated);
  }
  if (!simulatorCatalogPending) {
    const pending: Promise<SimulatorCatalog> = Promise.all([
      listAvailableSimulators().catch((): SimDevice[] => []),
      listSimctl<SimctlDeviceType>("devicetypes"),
      listSimctl<SimctlRuntime>("runtimes"),
    ]).then(([devices, deviceTypes, runtimes]) => {
      const catalog = { devices, deviceTypes, runtimes };
      if (simulatorCatalogPending === pending) {
        const previousKey = simulatorCatalogCache ? simulatorCatalogCache.key : EMPTY_SIMULATOR_CATALOG_KEY;
        const nextKey = simulatorCatalogKey(catalog);
        simulatorCatalogCache = { catalog, at: Date.now(), key: nextKey };
        simulatorCatalogPending = null;
        if (nextKey !== previousKey) {
          notifyListeners(simulatorCatalogListeners);
        } else {
          simulatorCatalogListeners.clear();
        }
      }
      return catalog;
    });
    simulatorCatalogPending = pending;
  }
  return simulatorCatalogPending;
}

function loadSimulatorCatalog(options?: {
  awaitProbe?: boolean;
  onUpdated?: () => void;
}): Promise<SimulatorCatalog> {
  if (DEMO_MODE) {
    return Promise.resolve(readDemoState()?.simulator_catalog ?? EMPTY_SIMULATOR_CATALOG);
  }
  if (isSimulatorCatalogFresh()) {
    return Promise.resolve(simulatorCatalogCache!.catalog);
  }
  const pending = refreshSimulatorCatalog(options?.onUpdated);
  if (options?.awaitProbe) {
    return pending;
  }
  return Promise.resolve(simulatorCatalogCache ? simulatorCatalogCache.catalog : EMPTY_SIMULATOR_CATALOG);
}

export function warmSettingsCaches(
  onUpdated?: () => void,
  options?: { includeGitHub?: boolean }
): void {
  if (options?.includeGitHub !== false) {
    void refreshGitHubLogin(onUpdated);
  }
  void refreshSimulatorCatalog(onUpdated);
}

function invalidateSimulatorCatalog(): void {
  if (simulatorCatalogCache) {
    simulatorCatalogCache.at = 0;
  }
  simulatorCatalogPending = null;
  simulatorCatalogListeners.clear();
}

function productFamily(value: string | undefined): SettingsDeviceFamily | null {
  if (value === "iPhone") return "iphone";
  if (value === "iPad") return "ipad";
  return value ? "other" : null;
}

function isIOSRuntime(runtime: SimctlRuntime): boolean {
  return runtime.platform === "iOS" || runtime.identifier.includes(".iOS-");
}

function compareVersionsDescending(a: string | undefined, b: string | undefined): number {
  const left = (a || "").split(".").map(Number);
  const right = (b || "").split(".").map(Number);
  for (let i = 0; i < Math.max(left.length, right.length); i++) {
    const diff = (right[i] || 0) - (left[i] || 0);
    if (diff !== 0) return diff;
  }
  return 0;
}

function runtimeLabels(runtimes: SimctlRuntime[]): Map<string, string> {
  const counts = new Map<string, number>();
  for (const runtime of runtimes) {
    counts.set(runtime.name, (counts.get(runtime.name) || 0) + 1);
  }
  return new Map(
    runtimes.map((runtime) => {
      const types = runtime.supportedDeviceTypes || [];
      const ambiguous = (counts.get(runtime.name) || 0) > 1 && types.length > 0 && types.length <= 3;
      const label = ambiguous ? `${runtime.name} (${types.map((type) => type.name).join(", ")})` : runtime.name;
      return [runtime.identifier, label];
    })
  );
}

function runtimeFallbackLabel(identifier: string): string {
  const tail = identifier.replace(/^com\.apple\.CoreSimulator\.SimRuntime\./, "");
  const match = /^([A-Za-z]+)-(\d+)-(\d+)/.exec(tail);
  return match ? `${match[1]} ${match[2]}.${match[3]}` : tail;
}

function deviceTypeFallbackLabel(identifier: string | undefined): string {
  return (identifier || "").replace(/^com\.apple\.CoreSimulator\.SimDeviceType\./, "").replace(/-/g, " ");
}

function simulatorSettings(
  config: K9Config,
  db: K9Database,
  catalog: SimulatorCatalog
): Pick<SettingsPayload, "simulators" | "simulator_device_types" | "simulator_runtimes"> {
  const runtimes = catalog.runtimes.filter((runtime) => runtime.isAvailable !== false && isIOSRuntime(runtime));
  const labels = runtimeLabels(runtimes);
  const versions = new Map(runtimes.map((runtime) => [runtime.identifier, runtime.version]));
  const deviceTypes = new Map(catalog.deviceTypes.map((type) => [type.identifier, type]));
  const pool = new Map(
    selectPoolSimulators(config, catalog.devices).map((entry, index) => [entry.udid, { index, reason: entry.reason }])
  );
  const leases = new Map(db.listSimulators().map((lease) => [lease.udid, lease.task_id]));

  const ordered = [...catalog.devices].sort((a, b) => {
    const poolA = pool.get(a.udid);
    const poolB = pool.get(b.udid);
    if (poolA && poolB) return poolA.index - poolB.index;
    if (poolA || poolB) return poolA ? -1 : 1;
    return (
      a.name.localeCompare(b.name, undefined, { numeric: true }) ||
      compareVersionsDescending(versions.get(a.runtime), versions.get(b.runtime))
    );
  });

  const simulators = ordered.map((device): SettingsSimulator => {
    const type = device.deviceTypeIdentifier ? deviceTypes.get(device.deviceTypeIdentifier) : undefined;
    const member = pool.get(device.udid);
    return {
      udid: device.udid,
      name: device.name,
      model: type?.name || deviceTypeFallbackLabel(device.deviceTypeIdentifier),
      runtime: labels.get(device.runtime) || runtimeFallbackLabel(device.runtime),
      family: productFamily(type?.productFamily) || familyOf(device),
      state: device.state,
      in_pool: Boolean(member),
      pool_reason: member?.reason || null,
      leased_task_id: leases.get(device.udid) || null,
    };
  });

  const supported = new Set(
    runtimes.flatMap((runtime) => (runtime.supportedDeviceTypes || []).map((type) => type.identifier))
  );
  const simulatorDeviceTypes = catalog.deviceTypes.flatMap((type): SettingsDeviceType[] => {
    const family = productFamily(type.productFamily);
    if (family !== "iphone" && family !== "ipad") return [];
    if (supported.size > 0 && !supported.has(type.identifier)) return [];
    return [{ identifier: type.identifier, name: type.name, family }];
  });

  const simulatorRuntimes = [...runtimes]
    .sort((a, b) => compareVersionsDescending(a.version, b.version))
    .map((runtime) => ({
      identifier: runtime.identifier,
      name: labels.get(runtime.identifier) || runtime.name,
      supported_device_types: (runtime.supportedDeviceTypes || []).map((type) => type.identifier),
    }));

  return {
    simulators,
    simulator_device_types: simulatorDeviceTypes,
    simulator_runtimes: simulatorRuntimes,
  };
}

function settingsValues(config: K9Config): SettingsValues {
  const first = legacyRepo(config) ?? listRepos(config)[0];
  return {
    repo: first?.repo ?? "",
    repo_path: first ? collapseHome(first.repo_path) : "",
    worktree_root: first ? collapseHome(first.worktree_root) : "",
    max_concurrency: config.max_concurrency,
    poll_interval_seconds: config.poll_interval_seconds,
    stall_timeout_minutes: config.stall_timeout_minutes,
    finished_tab_close_minutes: config.finished_tab_close_minutes,
    draft_only: config.draft_only,
    auto_poll_github: config.auto_poll_github,
    report_language: config.report_language,
    github_language: config.github_language,
    macos_popup: config.notifications.macos_popup,
    memory_enabled: config.memory.enabled,
    memory_daily_limit_usd: config.memory.daily_limit_usd,
    skills_disabled: config.skills.disabled,
    k9_agent_shell: config.k9_agent.shell,
    self_authors: config.pr_policy.self_authors,
    self_pr_mode: config.pr_policy.self_pr_mode,
    autonomy: config.autonomy,
    active_provider: config.dispatcher.active_provider,
    fallback_providers: config.dispatcher.fallback_providers,
    provider_effort: config.dispatcher.effort,
    active_engine: config.executor.active_engine,
    fallback_engines: config.executor.fallback_engines,
    engine_effort: config.executor.effort,
    simulator_names: config.simulators.names,
    simulator_udids: config.simulators.udids,
    simulator_max_in_use: config.simulators.max_in_use,
    build_cache_enabled: config.build_cache.enabled,
    build_cache_root: collapseHome(config.build_cache.root),
    device_derived_path: collapseHome(config.build_cache.device_derived_path),
    enable_cas: config.build_cache.enable_cas,
    cas_path: collapseHome(config.build_cache.cas_path || ""),
  };
}

function finiteNumber(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function providerSettings(config: K9Config): SettingsProvider[] {
  return Object.entries(config.dispatcher.providers).map(([name, provider]) => {
    const subscription = provider.auth === "subscription";
    const apiKeyEnv = !subscription && typeof provider.api_key_env === "string" ? provider.api_key_env : "";
    const baseUrl = typeof provider.base_url === "string" ? provider.base_url.trim() : "";
    return {
      name,
      type: typeof provider.type === "string" ? provider.type : "",
      auth: subscription ? "subscription" : "api_key",
      subscription: channelSubscription(provider)?.id ?? null,
      model: typeof provider.model === "string" ? provider.model : "",
      api_key_env: apiKeyEnv,
      base_url: baseUrl || null,
      key_configured: channelReadiness(provider).ready,
      monthly_budget_usd: finiteNumber(provider.monthly_budget_usd),
      input_usd_per_mtok: finiteNumber(provider.input_usd_per_mtok),
      output_usd_per_mtok: finiteNumber(provider.output_usd_per_mtok),
      cache_read_usd_per_mtok: finiteNumber(provider.cache_read_usd_per_mtok),
      cache_write_usd_per_mtok: finiteNumber(provider.cache_write_usd_per_mtok),
    };
  });
}

function engineSettings(config: K9Config): SettingsEngine[] {
  return Object.entries(config.executor.engines).map(([name, engine]) => {
    const command = typeof engine.command === "string" ? engine.command : "";
    const commandPath = command ? Bun.which(command, { PATH: process.env.PATH || "" }) : null;
    return {
      name,
      command,
      args: Array.isArray(engine.args) ? engine.args.map(String) : [],
      prompt_mode: engine.prompt_mode === "flag_i" ? "flag_i" : "positional",
      installed: Boolean(commandPath),
      command_path: commandPath || null,
    };
  });
}

function subscriptionSettings(config: K9Config): SettingsSubscription[] {
  return Object.values(SUBSCRIPTIONS).map((def) => {
    const summary = credentialSummarySync(def.pi_provider);
    return {
      id: def.id,
      label: def.label,
      plan: def.plan,
      provider_type: def.provider_type,
      default_model: def.default_model,
      signed_in: summary.signed_in,
      account: summary.account,
      expires_at: summary.expires_at,
      problem: summary.problem,
      channels: Object.entries(config.dispatcher.providers)
        .filter(([, provider]) => channelSubscription(provider)?.id === def.id)
        .map(([name]) => name),
    };
  });
}

function projectSettings(config: K9Config, db: K9Database): SettingsProject[] {
  const open = db.openTaskCountsByRepo();
  return summarizeProjects(config, (projectId) => projectPausedSince(db, projectId)).map((summary) => {
    const project = findProject(config, summary.id)!;
    let exists = false;
    let chars = 0;
    let error: string | null = null;
    try {
      const doc = readProjectInstructions(project);
      exists = doc.exists;
      chars = doc.total_chars;
    } catch (err) {
      error = err instanceof Error ? err.message : String(err);
    }
    return {
      ...summary,
      instructions_exists: exists,
      instructions_chars: chars,
      instructions_error: error,
      repos: summary.repos.map((repo) => {
        const expanded = expandHome(repo.repo_path);
        return {
          ...repo,
          open_task_count: Object.hasOwn(open, repo.key) ? open[repo.key] : 0,
          repo_path_ok: isLocalClone(expanded),
        };
      }),
    };
  });
}

export async function buildSettingsPayload(
  db: K9Database,
  server: SettingsServerInfo,
  options?: BuildSettingsOptions
): Promise<SettingsPayload> {
  const config = loadConfig();
  const hasGitHubSync = hasAnyGitHubSyncRepo(config);
  const awaitGitHub = options?.awaitProbes === true;
  const probeGitHub = options?.probeGitHub ?? (hasGitHubSync && (awaitGitHub || listRepos(config).length > 0));
  const awaitSimulators = options?.awaitProbes === true || options?.awaitSimulatorCatalog === true;
  const [githubLogin, catalog] = await Promise.all([
    currentGitHubLogin({
      awaitProbe: awaitGitHub,
      onUpdated: options?.onProbeUpdated,
      probe: probeGitHub,
    }),
    loadSimulatorCatalog({ awaitProbe: awaitSimulators, onUpdated: options?.onProbeUpdated }),
  ]);
  return {
    config_path: CONFIG_PATH,
    k9_home: K9_HOME,
    env_path: ENV_PATH,
    values: settingsValues(config),
    providers: providerSettings(config),
    subscriptions: subscriptionSettings(config),
    engines: engineSettings(config),
    agent_model: agentProviderLabel(config),
    agent_model_budget_blocked: agentBudgetBlocked(config),
    agent_model_problem: agentModelProblem(config),
    memory_waiting: config.memory.enabled ? (memoryHold(config, db, server.paused)?.reason ?? null) : null,
    skills: listSkills(config).map(({ name, description, location, by_name_only, enabled }) => ({
      name,
      description,
      location,
      by_name_only,
      enabled,
    })),
    github_login: githubLogin,
    server,
    ...simulatorSettings(config, db, catalog),
    projects: projectSettings(config, db),
    config_layout: config.config_layout,
    config_problems: [
      ...config.config_problems,
      ...idFormProblems(config, db.idFormsByRepo(), db.unassignedOpenTaskUrls()).map((problem) => problem.message),
    ],
    origin_update: options?.originUpdate ?? null,
    document_inline_limit: PROJECT_DOCUMENT_INLINE_LIMIT,
    api_usage: buildApiUsageReport(db, config),
    environment: lastSetupEnvironment,
  };
}

function wholeNumber(min: number, max?: number): SettingParser {
  return (value, _config, key) => {
    if (
      typeof value !== "number" ||
      !Number.isSafeInteger(value) ||
      value < min ||
      (max !== undefined && value > max)
    ) {
      throw new Error(
        max === undefined
          ? `${key} must be a whole number of at least ${min}`
          : `${key} must be a whole number from ${min} to ${max}`
      );
    }
    return value;
  };
}

const flag: SettingParser = (value, _config, key) => {
  if (typeof value !== "boolean") {
    throw new Error(`${key} must be true or false`);
  }
  return value;
};

function oneOf(options: readonly string[]): SettingParser {
  return (value, _config, key) => {
    if (typeof value !== "string" || !options.includes(value)) {
      throw new Error(`${key} must be one of ${options.join(", ")}`);
    }
    return value;
  };
}

function directoryPath(allowEmpty: boolean): SettingParser {
  return (value, _config, key) => {
    if (typeof value !== "string") {
      throw new Error(`${key} must be a path`);
    }
    const path = value.trim();
    if (!path) {
      if (allowEmpty) return "";
      throw new Error(`${key} cannot be empty`);
    }
    const expanded = expandHome(path);
    if (!isAbsolute(expanded)) {
      throw new Error(`${key} must be an absolute path or start with ~/`);
    }
    return collapseHome(expanded);
  };
}

function isDirectory(path: string): boolean {
  try {
    return statSync(path).isDirectory();
  } catch {
    return false;
  }
}

const repositoryPath: SettingParser = (value, config, key) => {
  const path = directoryPath(false)(value, config, key) as string;
  const expanded = expandHome(path);
  if (!isDirectory(expanded)) {
    throw new Error(`${path} is not a folder`);
  }
  if (!existsSync(join(expanded, ".git"))) {
    const childRepos = listImmediateChildGitRepos(expanded);
    if (childRepos.length > 0) {
      const sample = childRepos.slice(0, 5).join(", ");
      const extra = childRepos.length > 5 ? ` and ${childRepos.length - 5} more` : "";
      throw new Error(
        `${path} is not a Git repository, but it contains ${childRepos.length} Git repository folder(s) (${sample}${extra}). Use discover_git_repos on ${path} to inspect them, or add_repositories to add them in batch.`
      );
    }
    throw new Error(`${path} is not a Git repository`);
  }
  return path;
};

function stringList(): SettingParser {
  return (value, _config, key) => {
    if (!Array.isArray(value)) {
      throw new Error(`${key} must be a list`);
    }
    const items: string[] = [];
    for (const raw of value) {
      if (typeof raw !== "string" || !raw.trim()) {
        throw new Error(`${key} cannot contain empty entries`);
      }
      if (!items.includes(raw)) {
        items.push(raw);
      }
    }
    return items;
  };
}

const githubLogins: SettingParser = (value, _config, key) => {
  if (!Array.isArray(value)) {
    throw new Error(`${key} must be a list`);
  }
  const seen = new Set<string>();
  const logins: string[] = [];
  for (const raw of value) {
    const login = typeof raw === "string" ? raw.trim() : "";
    if (!GITHUB_LOGIN_PATTERN.test(login)) {
      throw new Error(`"${String(raw)}" is not a valid GitHub login`);
    }
    if (!seen.has(login.toLowerCase())) {
      seen.add(login.toLowerCase());
      logins.push(login);
    }
  }
  if (logins.length === 0) {
    throw new Error(`${key} needs at least one GitHub login`);
  }
  return logins;
};

function knownNames(config: K9Config, kind: "provider" | "engine"): Record<string, unknown> {
  return kind === "provider" ? config.dispatcher.providers : config.executor.engines;
}

function kindLabel(kind: "provider" | "engine"): string {
  return kind === "provider" ? "API provider" : "Rex engine";
}

const autonomyLevel = oneOf(["manual", "babysit", "autopilot"]);
const cloudTestSetting = oneOf(["cloud", "local"]);

function memberName(kind: "provider" | "engine"): SettingParser {
  return (value, config) => {
    if (typeof value !== "string" || !Object.hasOwn(knownNames(config, kind), value)) {
      throw new Error(`Unknown ${kindLabel(kind)}: ${String(value) || "(empty)"}`);
    }
    return value;
  };
}

function memberList(kind: "provider" | "engine"): SettingParser {
  return (value, config, key) => {
    if (!Array.isArray(value)) {
      throw new Error(`${key} must be a list`);
    }
    const names: string[] = [];
    for (const item of value) {
      if (typeof item !== "string" || !Object.hasOwn(knownNames(config, kind), item)) {
        throw new Error(`Unknown ${kindLabel(kind)}: ${String(item) || "(empty)"}`);
      }
      if (names.includes(item)) {
        throw new Error(`${key} lists ${item} more than once`);
      }
      names.push(item);
    }
    return names;
  };
}

function rule(parse: SettingParser, resettable = true): SettingRule {
  return { parse, resettable };
}

const SETTING_RULES: Record<string, SettingRule> = {
  repo_path: rule(repositoryPath, false),
  worktree_root: rule(directoryPath(false), false),
  max_concurrency: rule(wholeNumber(1, 32)),
  poll_interval_seconds: rule(wholeNumber(15, 86400)),
  stall_timeout_minutes: rule(wholeNumber(5, 1440)),
  finished_tab_close_minutes: rule(wholeNumber(5, 1440)),
  draft_only: rule(flag),
  auto_poll_github: rule(flag),
  report_language: rule(oneOf(["zh-CN", "en"])),
  github_language: rule(oneOf(Object.keys(GITHUB_LANGUAGES))),
  "notifications.macos_popup": rule(flag),
  "memory.enabled": rule(flag),
  "memory.daily_limit_usd": rule(wholeNumber(1, 100)),
  "skills.disabled": rule(stringList()),
  "k9_agent.shell": rule(flag),
  "pr_policy.self_authors": rule(githubLogins),
  "pr_policy.self_pr_mode": rule(oneOf(["track_only", "ignore", "auto"])),
  "autonomy.default_level": rule(autonomyLevel),
  ...Object.fromEntries(AUTONOMY_FLAGS.map((name) => [`autonomy.${name}`, rule(flag)])),
  "autonomy.verifier_harness": rule(memberName("engine")),
  "dispatcher.active_provider": rule(memberName("provider"), false),
  "dispatcher.fallback_providers": rule(memberList("provider")),
  "dispatcher.effort": rule(oneOf(EFFORT_LEVELS)),
  "executor.active_engine": rule(memberName("engine"), false),
  "executor.fallback_engines": rule(memberList("engine")),
  "executor.effort": rule(oneOf(EFFORT_LEVELS)),
  "simulators.names": rule(stringList()),
  "simulators.udids": rule(stringList()),
  "simulators.max_in_use": rule(wholeNumber(1, 32)),
  "build_cache.enabled": rule(flag),
  "build_cache.enable_cas": rule(flag),
  "build_cache.cas_path": rule(directoryPath(true)),
  "build_cache.root": rule(directoryPath(false)),
  "build_cache.device_derived_path": rule(directoryPath(true)),
};

function configEdit(path: string, value: TomlValue | null): ConfigEdit {
  const dot = path.lastIndexOf(".");
  return dot < 0
    ? { section: "", key: path, value }
    : { section: path.slice(0, dot), key: path.slice(dot + 1), value };
}

function logEdits(edits: ConfigEdit[], removedTables: string[], log: LogFn): void {
  for (const section of removedTables) {
    log(`Settings: [${section}] removed`);
  }
  for (const edit of edits) {
    const key = edit.section ? `${edit.section}.${edit.key}` : edit.key;
    log(`Settings: ${key} = ${edit.value === null ? "(unset)" : JSON.stringify(edit.value)}`);
  }
}

function reconcileFallbacks(
  next: Map<string, TomlValue | null>,
  activeKey: string,
  fallbackKey: string,
  currentActive: string,
  currentFallbacks: string[],
  known: Record<string, unknown>
): void {
  const active = next.has(activeKey) ? String(next.get(activeKey)) : currentActive;
  if (next.has(fallbackKey)) {
    const fallbacks = (next.get(fallbackKey) as string[] | null) || [];
    if (fallbacks.includes(active)) {
      throw new Error(`${fallbackKey} cannot include the active ${active}`);
    }
    return;
  }
  if (active === currentActive || !currentFallbacks.includes(active)) {
    return;
  }
  const swapped = currentFallbacks
    .map((name) => (name === active ? currentActive : name))
    .filter((name, index, all) => Object.hasOwn(known, name) && all.indexOf(name) === index);
  next.set(fallbackKey, swapped);
}

function assertRepoSettingKey(config: K9Config, key: string): void {
  if ((key === "repo_path" || key === "worktree_root") && config.config_layout !== "legacy") {
    throw new Error(`${key} is set per repository. Edit the repository in Settings > Projects`);
  }
}

function applySettingsChanges(rawChanges: unknown, log: LogFn): SettingsEffects {
  if (!Array.isArray(rawChanges) || rawChanges.length === 0) {
    throw new Error("No settings to change");
  }
  const config = loadConfig();
  const next = new Map<string, TomlValue | null>();
  for (const raw of rawChanges) {
    const change = (raw && typeof raw === "object" ? raw : {}) as { key?: unknown; value?: unknown };
    const key = typeof change.key === "string" ? change.key : "";
    if (key === "repo") {
      throw new Error("repo is read-only");
    }
    assertRepoSettingKey(config, key);
    if (!Object.hasOwn(SETTING_RULES, key)) {
      throw new Error(`Unknown setting: ${key || "(empty)"}`);
    }
    if (next.has(key)) {
      throw new Error(`${key} is changed more than once`);
    }
    const settingRule = SETTING_RULES[key];
    if (change.value === undefined) {
      throw new Error(`${key} needs a value`);
    }
    if (change.value === null) {
      if (!settingRule.resettable) {
        throw new Error(`${key} cannot be reset`);
      }
      next.set(key, null);
    } else {
      next.set(key, settingRule.parse(change.value, config, key));
    }
  }

  reconcileFallbacks(
    next,
    "dispatcher.active_provider",
    "dispatcher.fallback_providers",
    config.dispatcher.active_provider,
    config.dispatcher.fallback_providers,
    config.dispatcher.providers
  );
  reconcileFallbacks(
    next,
    "executor.active_engine",
    "executor.fallback_engines",
    config.executor.active_engine,
    config.executor.fallback_engines,
    config.executor.engines
  );

  const worktreeRoot = next.get("worktree_root");
  if (typeof worktreeRoot === "string") {
    mkdirSync(expandHome(worktreeRoot), { recursive: true });
  }

  const edits = [...next].map(([key, value]) => configEdit(key, value));
  writeConfigEdits(edits);
  logEdits(edits, [], log);
  const keys = [...next.keys()];
  return {
    decisionBriefs: keys.some(
      (key) => key === "report_language" || key.startsWith("autonomy.")
    ),
    simulatorPool: keys.some((key) => key === "max_concurrency" || key.startsWith("simulators.")),
    tick: false,
  };
}

function payloadText(payload: Payload, field: string): string {
  const value = payload?.[field];
  return typeof value === "string" ? value.trim() : "";
}

function entryNames(
  payload: Payload,
  known: Record<string, unknown>,
  kind: "provider" | "engine"
): { name: string; original: string | null } {
  const label = kindLabel(kind);
  const original = payloadText(payload, "original_name") || null;
  if (original && !Object.hasOwn(known, original)) {
    throw new Error(`Unknown ${label}: ${original}`);
  }
  const name = payloadText(payload, "name");
  if (!ENTRY_NAME_PATTERN.test(name)) {
    throw new Error(`${label} names use 1 to 32 lowercase letters, digits, "-" or "_"`);
  }
  if (name !== original && Object.hasOwn(known, name)) {
    throw new Error(`${label} ${name} already exists`);
  }
  return { name, original };
}

function providerBillingValue(payload: Payload, field: ProviderBillingField): number | null | undefined {
  const raw = payload?.[field];
  if (raw === undefined) return undefined;
  if (raw === null || (typeof raw === "string" && !raw.trim())) return null;
  const value = typeof raw === "number" ? raw : typeof raw === "string" ? Number(raw.trim()) : Number.NaN;
  if (field === "monthly_budget_usd") {
    if (!Number.isFinite(value) || value <= 0) {
      throw new Error(`${field} must be a number greater than 0`);
    }
  } else if (!Number.isFinite(value) || value < 0) {
    throw new Error(`${field} must be a number of at least 0`);
  }
  return value;
}

function providerAuthValue(payload: Payload, current: ProviderConfig | null): ProviderAuth {
  const auth = payloadText(payload, "auth") || (current?.auth === "subscription" ? "subscription" : "api_key");
  if (auth !== "api_key" && auth !== "subscription") {
    throw new Error('Authentication must be "api_key" or "subscription"');
  }
  return auth;
}

function subscriptionChannelEdits(
  payload: Payload,
  section: string,
  type: string,
  model: string,
  existing: ProviderConfig | null
): ConfigEdit[] {
  const def = subscriptionForType(type);
  if (!def) {
    const types = Object.values(SUBSCRIPTIONS).map((entry) => entry.provider_type);
    throw new Error(`Sign-in is only available for API providers of type ${types.join(", ")}`);
  }
  const signIn = `API providers that use Sign in with ${def.label}`;
  if (payloadText(payload, "api_key_env")) {
    throw new Error(`${signIn} have no API key variable`);
  }
  if (payloadText(payload, "base_url")) {
    throw new Error(`${signIn} have no base URL`);
  }
  for (const field of PROVIDER_BILLING_FIELDS) {
    const raw = payload?.[field];
    if (raw !== undefined && raw !== null && !(typeof raw === "string" && !raw.trim())) {
      throw new Error(`${signIn} have no monthly budget or prices: calls draw on the ${def.label} plan`);
    }
  }
  const edits: ConfigEdit[] = [
    { section, key: "type", value: type },
    { section, key: "auth", value: "subscription" },
    { section, key: "model", value: model },
  ];
  for (const field of ["api_key_env", "base_url", ...PROVIDER_BILLING_FIELDS] as const) {
    if (existing && existing[field] !== undefined) {
      edits.push({ section, key: field, value: null });
    }
  }
  return edits;
}

function upsertProvider(payload: Payload, log: LogFn, db: K9Database): SettingsEffects {
  const config = loadConfig();
  const { name, original } = entryNames(payload, config.dispatcher.providers, "provider");
  const type = payloadText(payload, "type");
  if (!PROVIDER_TYPES.includes(type as ProviderType)) {
    throw new Error(`Provider type must be one of ${PROVIDER_TYPES.join(", ")}`);
  }
  const model = payloadText(payload, "model");
  if (!model) {
    throw new Error("Model cannot be empty");
  }
  const renamedFrom = original !== null && original !== name ? original : null;
  const section = `dispatcher.providers.${name}`;
  const existing =
    renamedFrom === null && Object.hasOwn(config.dispatcher.providers, name) ? config.dispatcher.providers[name] : null;
  const previous = renamedFrom !== null ? config.dispatcher.providers[renamedFrom] : null;
  const auth = providerAuthValue(payload, existing ?? previous);

  let edits: ConfigEdit[];
  if (auth === "subscription") {
    edits = subscriptionChannelEdits(payload, section, type, model, existing);
  } else {
    const apiKeyEnv = payloadText(payload, "api_key_env");
    if (!ENV_NAME_PATTERN.test(apiKeyEnv)) {
      throw new Error("API key variable names use uppercase letters, digits and _, and cannot start with a digit");
    }
    const baseUrl = payloadText(payload, "base_url");
    if (baseUrl && !/^https?:\/\/\S+$/i.test(baseUrl)) {
      throw new Error("Base URL must start with http:// or https://");
    }
    edits = [
      { section, key: "type", value: type },
      { section, key: "model", value: model },
      { section, key: "api_key_env", value: apiKeyEnv },
      { section, key: "base_url", value: baseUrl || null },
    ];
    if (existing?.auth !== undefined) {
      edits.push({ section, key: "auth", value: null });
    }
    for (const field of PROVIDER_BILLING_FIELDS) {
      const value = providerBillingValue(payload, field);
      if (value !== undefined) {
        edits.push({ section, key: field, value });
      } else if (previous && previous.auth !== "subscription") {
        const current = finiteNumber(previous[field]);
        if (current !== null) {
          edits.push({ section, key: field, value: current });
        }
      }
    }
  }
  const removedTables: string[] = [];
  if (renamedFrom !== null) {
    removedTables.push(`dispatcher.providers.${renamedFrom}`);
    if (config.dispatcher.active_provider === renamedFrom) {
      edits.push({ section: "dispatcher", key: "active_provider", value: name });
    }
    if (config.dispatcher.fallback_providers.includes(renamedFrom)) {
      edits.push({
        section: "dispatcher",
        key: "fallback_providers",
        value: config.dispatcher.fallback_providers.map((entry) => (entry === renamedFrom ? name : entry)),
      });
    }
  }
  writeConfigEdits(edits, removedTables);
  logEdits(edits, removedTables, log);
  if (renamedFrom !== null) {
    try {
      const moved = renameApiUsageChannel(db, renamedFrom, name);
      log(`Settings: moved ${moved} API usage ${moved === 1 ? "record" : "records"} from ${renamedFrom} to ${name}`);
    } catch (err) {
      log(
        `Settings: could not move API usage records from ${renamedFrom} to ${name}: ${err instanceof Error ? err.message : String(err)}`
      );
    }
  }
  return NO_EFFECTS;
}

function removeProvider(payload: Payload, log: LogFn): SettingsEffects {
  const config = loadConfig();
  const name = payloadText(payload, "name");
  if (!Object.hasOwn(config.dispatcher.providers, name)) {
    throw new Error(`Unknown API provider: ${name || "(empty)"}`);
  }
  if (config.dispatcher.active_provider === name) {
    throw new Error("Switch to another API provider first");
  }
  const edits: ConfigEdit[] = [];
  if (config.dispatcher.fallback_providers.includes(name)) {
    edits.push({
      section: "dispatcher",
      key: "fallback_providers",
      value: config.dispatcher.fallback_providers.filter((entry) => entry !== name),
    });
  }
  const removedTables = [`dispatcher.providers.${name}`];
  writeConfigEdits(edits, removedTables);
  logEdits(edits, removedTables, log);
  return NO_EFFECTS;
}

function activateProvider(name: string, log: LogFn): void {
  const config = loadConfig();
  const previous = config.dispatcher.active_provider;
  if (previous === name) {
    return;
  }
  const changes: Array<{ key: string; value: TomlValue }> = [{ key: "dispatcher.active_provider", value: name }];
  const fallbacks = config.dispatcher.fallback_providers;
  if (!fallbacks.includes(name) && Object.hasOwn(config.dispatcher.providers, previous)) {
    changes.push({
      key: "dispatcher.fallback_providers",
      value: [
        previous,
        ...fallbacks.filter(
          (entry, index) =>
            entry !== previous &&
            entry !== name &&
            Object.hasOwn(config.dispatcher.providers, entry) &&
            fallbacks.indexOf(entry) === index
        ),
      ],
    });
  }
  applySettingsChanges(changes, log);
}

function activeChannelReady(config: K9Config): boolean {
  const name = config.dispatcher.active_provider;
  return Object.hasOwn(config.dispatcher.providers, name) && channelReadiness(config.dispatcher.providers[name]).ready;
}

function secretValue(payload: Payload, name: string): string {
  const raw = payload?.value;
  if (typeof raw !== "string") {
    throw new Error("The API key must be text");
  }
  const value = raw.trim();
  if (/[\r\n\0]/.test(value)) {
    throw new Error("The API key must be a single line");
  }
  if (value.startsWith("=") || new RegExp(`^(?:export\\s+)?${name}\\s*=`).test(value)) {
    throw new Error(`Paste only the key, without "${name}="`);
  }
  return value;
}

function setSecret(payload: Payload, log: LogFn): SettingsEffects {
  const name = payloadText(payload, "name");
  if (!ENV_NAME_PATTERN.test(name)) {
    throw new Error("API key variable names use uppercase letters, digits and _, and cannot start with a digit");
  }
  const before = loadConfig();
  const channels = Object.entries(before.dispatcher.providers).filter(
    ([, provider]) => provider.auth !== "subscription" && provider.api_key_env === name
  );
  if (channels.length === 0) {
    throw new Error(`${name} is not the API key variable of an API provider`);
  }
  const value = secretValue(payload, name);
  const readyBefore = new Set(channels.filter(([, provider]) => channelReadiness(provider).ready).map(([key]) => key));
  writeSecret(name, value);
  log(value ? `Settings: saved API key ${name}` : `Settings: removed API key ${name}`);
  if (!value) {
    return NO_EFFECTS;
  }
  const config = loadConfig();
  if (activeChannelReady(config)) {
    return NO_EFFECTS;
  }
  const order = getProviderOrder(config);
  const candidates = Object.keys(config.dispatcher.providers)
    .filter((key) => {
      const provider = config.dispatcher.providers[key];
      return (
        provider.auth !== "subscription" &&
        provider.api_key_env === name &&
        !readyBefore.has(key) &&
        channelReadiness(provider).ready
      );
    })
    .sort((a, b) => {
      const rank = (key: string) => (order.includes(key) ? order.indexOf(key) : order.length);
      return rank(a) - rank(b);
    });
  if (candidates.length > 0) {
    activateProvider(candidates[0], log);
  }
  return NO_EFFECTS;
}

export function activateSubscriptionChannel(id: string, log: LogFn): SubscriptionLoginResult {
  const def = requireSubscription(id);
  const summary = credentialSummarySync(def.pi_provider);
  if (summary.problem) {
    throw new Error(summary.problem);
  }
  if (!summary.signed_in) {
    throw new Error(`Not signed in to ${def.label}. Sign in first`);
  }
  return ensureSubscriptionChannel(def.id, { activate: true, log });
}

async function signOutSubscription(payload: Payload, log: LogFn): Promise<SettingsEffects> {
  const def = requireSubscription(payloadText(payload, "subscription"));
  await credentialStore.delete(def.pi_provider);
  log(`Subscription: signed out of ${def.label}`);
  return NO_EFFECTS;
}

export function ensureSubscriptionChannel(
  id: string,
  options: { activate: boolean; log: LogFn }
): SubscriptionLoginResult {
  const def = requireSubscription(id);
  const before = loadConfig();
  const providers = before.dispatcher.providers;
  let channel = Object.keys(providers).find((name) => channelSubscription(providers[name])?.id === def.id) ?? null;
  if (channel === null) {
    channel = def.default_channel;
    for (let n = 2; Object.hasOwn(providers, channel); n++) {
      channel = `${def.default_channel}-${n}`;
    }
    const section = `dispatcher.providers.${channel}`;
    const edits: ConfigEdit[] = [
      { section, key: "type", value: def.provider_type },
      { section, key: "auth", value: "subscription" },
      { section, key: "model", value: def.default_model },
    ];
    writeConfigEdits(edits);
    logEdits(edits, [], options.log);
  }
  const config = loadConfig();
  if (config.dispatcher.active_provider !== channel && (options.activate || !activeChannelReady(config))) {
    activateProvider(channel, options.log);
  }
  return { channel, active: loadConfig().dispatcher.active_provider === channel };
}

function engineOverrides(config: K9Config, engine: string): Array<{ section: string; label: string }> {
  return config.projects.flatMap((project) => [
    ...(project.engine === engine ? [{ section: `projects.${project.id}`, label: `project ${project.id}` }] : []),
    ...project.repos
      .filter((repo) => repo.engine === engine)
      .map((repo) => ({ section: `projects.${project.id}.repos.${repo.key}`, label: `repository ${repo.key}` })),
  ]);
}

function upsertEngine(payload: Payload, log: LogFn): SettingsEffects {
  const config = loadConfig();
  const { name, original } = entryNames(payload, config.executor.engines, "engine");
  const command = payloadText(payload, "command");
  if (!command) {
    throw new Error("Command cannot be empty");
  }
  const rawArgs = payload?.args ?? [];
  if (!Array.isArray(rawArgs) || rawArgs.some((arg) => typeof arg !== "string")) {
    throw new Error("args must be a list of strings");
  }
  const args = (rawArgs as string[]).map((arg) => arg.trim()).filter(Boolean);
  const promptMode = payloadText(payload, "prompt_mode");
  if (!PROMPT_MODES.includes(promptMode as PromptMode)) {
    throw new Error(`Prompt mode must be one of ${PROMPT_MODES.join(", ")}`);
  }

  const section = `executor.engines.${name}`;
  const edits: ConfigEdit[] = [
    { section, key: "command", value: command },
    { section, key: "args", value: args },
    { section, key: "prompt_mode", value: promptMode },
  ];
  const removedTables: string[] = [];
  let decisionBriefs = false;
  if (original && original !== name) {
    removedTables.push(`executor.engines.${original}`);
    if (config.executor.active_engine === original) {
      edits.push({ section: "executor", key: "active_engine", value: name });
    }
    if (config.executor.fallback_engines.includes(original)) {
      edits.push({
        section: "executor",
        key: "fallback_engines",
        value: config.executor.fallback_engines.map((entry) => (entry === original ? name : entry)),
      });
    }
    if (config.autonomy.verifier_harness === original) {
      edits.push({ section: "autonomy", key: "verifier_harness", value: name });
      decisionBriefs = true;
    }
    edits.push(...engineOverrides(config, original).map(({ section }) => ({ section, key: "engine", value: name })));
  }
  writeConfigEdits(edits, removedTables);
  logEdits(edits, removedTables, log);
  return { decisionBriefs, simulatorPool: false, tick: false };
}

function removeEngine(payload: Payload, log: LogFn): SettingsEffects {
  const config = loadConfig();
  const name = payloadText(payload, "name");
  if (!Object.hasOwn(config.executor.engines, name)) {
    throw new Error(`Unknown Rex engine: ${name || "(empty)"}`);
  }
  if (config.executor.active_engine === name) {
    throw new Error("Switch to another Rex engine first");
  }
  const overrides = engineOverrides(config, name);
  if (overrides.length > 0) {
    throw new Error(
      `Rex engine ${name} is set on ${overrides.map(({ label }) => label).join(", ")}. Change their engine first`
    );
  }
  const edits: ConfigEdit[] = [];
  if (config.executor.fallback_engines.includes(name)) {
    edits.push({
      section: "executor",
      key: "fallback_engines",
      value: config.executor.fallback_engines.filter((entry) => entry !== name),
    });
  }
  const verifierChanged = config.autonomy.verifier_harness === name;
  if (verifierChanged) {
    edits.push({ section: "autonomy", key: "verifier_harness", value: config.executor.active_engine });
  }
  const removedTables = [`executor.engines.${name}`];
  writeConfigEdits(edits, removedTables);
  logEdits(edits, removedTables, log);
  return { decisionBriefs: verifierChanged, simulatorPool: false, tick: false };
}

async function createSimulator(payload: Payload, log: LogFn): Promise<SettingsEffects> {
  const name = payloadText(payload, "name");
  const deviceType = payloadText(payload, "device_type");
  const runtime = payloadText(payload, "runtime");
  if (!name) {
    throw new Error("Simulator name cannot be empty");
  }
  if (!deviceType || !runtime) {
    throw new Error("Choose a device type and a runtime");
  }
  const res = await runCommand(["xcrun", "simctl", "create", name, deviceType, runtime], { timeoutMs: 60000 });
  invalidateSimulatorCatalog();
  const udid = res.stdout.trim();
  if (res.exitCode !== 0 || !udid) {
    throw new Error(`Could not create the simulator: ${res.stderr.trim() || res.stdout.trim() || `exit ${res.exitCode}`}`);
  }
  log(`Settings: created simulator ${name} (${udid})`);
  if (payload?.add_to_pool !== true) {
    return NO_EFFECTS;
  }

  const config = loadConfig();
  const devices = await listAvailableSimulators().catch((): SimDevice[] => []);
  const names = [...config.simulators.names];
  const udids = [...config.simulators.udids];
  const include = (device: { udid: string; name: string }) => {
    const nameTaken = devices.some((other) => other.name === device.name && other.udid !== device.udid);
    const [list, value] = nameTaken ? [udids, device.udid] : [names, device.name];
    if (!list.includes(value)) {
      list.push(value);
    }
  };
  const before = selectPoolSimulators(config, devices.filter((device) => device.udid !== udid));
  if (!before.some((entry) => entry.reason === "name" || entry.reason === "udid")) {
    for (const entry of before) {
      if (entry.reason === "auto" && entry.family !== "ipad") {
        include(entry);
      }
    }
  }
  include({ udid, name });
  const edits: ConfigEdit[] = [];
  if (names.length !== config.simulators.names.length) {
    edits.push({ section: "simulators", key: "names", value: names });
  }
  if (udids.length !== config.simulators.udids.length) {
    edits.push({ section: "simulators", key: "udids", value: udids });
  }
  writeConfigEdits(edits);
  logEdits(edits, [], log);
  return { decisionBriefs: false, simulatorPool: true, tick: false };
}

const PROJECT_POLICY_FIELDS: Record<string, SettingParser> = {
  autonomy_level: autonomyLevel,
  auto_ship_after_gates: flag,
  engine: memberName("engine"),
  cloud_test: cloudTestSetting,
};
const REPO_POLICY_FIELDS: Record<string, SettingParser> = {
  autonomy_level: autonomyLevel,
  engine: memberName("engine"),
  cloud_test: cloudTestSetting,
};

function policyEdits(
  payload: Payload,
  config: K9Config,
  section: string,
  fields: Record<string, SettingParser>
): ConfigEdit[] {
  return Object.entries(fields).flatMap(([key, parse]): ConfigEdit[] => {
    const value = payload?.[key];
    if (value === undefined) {
      return [];
    }
    return [{ section, key, value: value === null || value === "" ? null : parse(value, config, key) }];
  });
}

const NAME_LIMIT = 60;
const ROLE_LIMIT = 60;
const DESCRIPTION_LIMIT = 300;
const COMMAND_LIMIT = 500;

function slugField(payload: Payload, field: string, label: string): string {
  const value = payloadText(payload, field);
  if (!SLUG_PATTERN.test(value)) {
    throw new Error(`${label} use 1 to 32 lowercase letters, digits or "-", starting with a letter or digit`);
  }
  return value;
}

function lineField(payload: Payload, field: string, limit: number, label: string): string {
  const value = payloadText(payload, field).replace(/\s+/g, " ");
  if (value.length > limit) {
    throw new Error(`${label} can be at most ${limit} characters`);
  }
  return value;
}

function deviceInstallCommandField(payload: Payload): string {
  const value = payloadText(payload, "device_install_command");
  if (value.length > COMMAND_LIMIT) {
    throw new Error(`Device install command can be at most ${COMMAND_LIMIT} characters`);
  }
  const problem = deviceInstallCommandProblem(value);
  if (problem) {
    throw new Error(problem);
  }
  return value;
}

function previewCommandField(payload: Payload): string {
  const value = payloadText(payload, "preview_command");
  if (value.length > COMMAND_LIMIT) {
    throw new Error(`Preview command can be at most ${COMMAND_LIMIT} characters`);
  }
  const problem = previewCommandProblem(value);
  if (problem) {
    throw new Error(problem);
  }
  return value;
}

function rootRepoKeyRemovals(): ConfigEdit[] {
  const root = Bun.TOML.parse(readFileSync(CONFIG_PATH, "utf8")) as Record<string, unknown>;
  return ["repo", "repo_path", "worktree_root", "base_branch"]
    .filter((key) => Object.hasOwn(root, key))
    .map((key) => ({ section: "", key, value: null }));
}

function legacyMaterializationEdits(config: K9Config): ConfigEdit[] {
  if (config.config_layout !== "legacy") {
    return rootRepoKeyRemovals();
  }
  if (config.projects.length !== 1 || config.projects[0].repos.length !== 1) {
    throw new Error(
      `config.toml has root repository keys that could not be loaded (${config.config_problems.join("; ")}). Fix them before editing projects`
    );
  }
  const project = config.projects[0];
  const repo = project.repos[0];
  const projectSection = `projects.${project.id}`;
  const repoSection = `${projectSection}.repos.${repo.key}`;
  return [
    ...rootRepoKeyRemovals(),
    { section: projectSection, key: "name", value: project.name },
    { section: projectSection, key: "description", value: project.description },
    { section: repoSection, key: "repo", value: repo.repo },
    { section: repoSection, key: "repo_path", value: collapseHome(repo.repo_path) },
    { section: repoSection, key: "worktree_root", value: collapseHome(repo.worktree_root) },
    { section: repoSection, key: "base_branch", value: repo.base_branch },
    { section: repoSection, key: "role", value: repo.role },
    { section: repoSection, key: "description", value: repo.description },
    { section: repoSection, key: "platform", value: "ios" },
    { section: repoSection, key: "legacy_task_ids", value: true },
  ];
}

function projectEdits(prefix: ConfigEdit[], own: ConfigEdit[], removedTables: string[]): ConfigEdit[] {
  const under = (edit: ConfigEdit) =>
    removedTables.some((table) => edit.section === table || edit.section.startsWith(`${table}.`));
  const overridden = (edit: ConfigEdit) =>
    own.some((other) => other.section === edit.section && other.key === edit.key);
  return [...prefix.filter((edit) => !under(edit) && !overridden(edit)), ...own];
}

function backupLegacyConfig(config: K9Config): void {
  if (config.config_layout !== "legacy") {
    return;
  }
  copyFileSync(CONFIG_PATH, `${CONFIG_PATH}.pre-projects`);
}

function upsertProject(payload: Payload, log: LogFn, db: K9Database): SettingsEffects {
  if (!db) {
    throw new Error("Settings mutation needs the database");
  }
  const has = (field: string) => Object.hasOwn(payload ?? {}, field);
  const config = loadConfig();
  const id = slugField(payload, "id", "Project ids");
  const create = payload?.create === true;
  const exists = findProject(config, id) !== null;
  if (create && exists) {
    throw new Error(`Project ${id} already exists`);
  }
  if (!create && !exists) {
    throw new Error(`Unknown project: ${id}`);
  }

  const section = `projects.${id}`;
  const own: ConfigEdit[] = [];
  if (create || has("name")) {
    const name = lineField(payload, "name", NAME_LIMIT, "Project name");
    if (!name) {
      throw new Error("Project name cannot be empty");
    }
    own.push({ section, key: "name", value: name });
  }
  if (create || has("description")) {
    own.push({
      section,
      key: "description",
      value: lineField(payload, "description", DESCRIPTION_LIMIT, "Project description"),
    });
  }
  own.push(...policyEdits(payload, config, section, PROJECT_POLICY_FIELDS));
  const wasPaused = findProject(config, id)?.paused === true;
  const paused = has("paused") ? (flag(payload?.paused, config, "paused") as boolean) : wasPaused;
  const skipBacklog = has("skip_backlog") && (flag(payload?.skip_backlog, config, "skip_backlog") as boolean);
  if (has("paused")) {
    own.push({ section, key: "paused", value: paused ? true : null });
  }
  const resumes = wasPaused && !paused;
  if (skipBacklog && !resumes) {
    throw new Error(`skip_backlog applies when a paused project is resumed; project ${id} ${paused ? "stays" : "is not"} paused`);
  }

  const removedTables: string[] = [];
  const prefix = legacyMaterializationEdits(config);
  const edits = projectEdits(prefix, own, removedTables);
  backupLegacyConfig(config);
  db.transaction(() => {
    if (paused) {
      notePauseStart(db, id);
    }
    if (skipBacklog) {
      const at = new Date().toISOString();
      for (const repo of findProject(config, id)?.repos.filter(isGitHubSyncEnabled) ?? []) {
        db.skipRepoBacklog(repo.key, at);
      }
    }
    writeConfigEdits(edits, removedTables);
  });
  logEdits(edits, removedTables, log);
  if (create) {
    try {
      ensureProjectInstructions(findProject(loadConfig(), id)!);
    } catch (err) {
      log(`Settings: could not create the project document: ${err instanceof Error ? err.message : String(err)}`);
    }
  }
  return resumes ? { ...NO_EFFECTS, tick: true } : NO_EFFECTS;
}

function removeProject(payload: Payload, log: LogFn, db: K9Database): SettingsEffects {
  if (!db) {
    throw new Error("Settings mutation needs the database");
  }
  const config = loadConfig();
  const id = payloadText(payload, "id");
  const project = findProject(config, id);
  if (!project) {
    throw new Error(`Unknown project: ${id || "(empty)"}`);
  }
  for (const repo of project.repos) {
    const open = db.countOpenTasksForRepo(repo.key);
    if (open > 0) {
      throw new Error(
        `Repository ${repo.key} still has ${open} open task(s). Archive them before removing the project`
      );
    }
  }

  const removedTables = [`projects.${project.id}`];
  const prefix = legacyMaterializationEdits(config);
  const edits = projectEdits(prefix, [], removedTables);
  backupLegacyConfig(config);
  writeConfigEdits(edits, removedTables);
  forgetPause(db, project.id);
  logEdits(edits, removedTables, log);
  return NO_EFFECTS;
}

async function renameProblem(from: string, to: string): Promise<string | null> {
  try {
    const host = from.split("/").slice(0, -2).join("/");
    const name = await getCanonicalRepoSlug(from);
    const current = host ? `${host}/${name}` : name;
    return sameRepoSlug(current, to) ? null : `GitHub knows ${from} as ${current}, not as ${to}`;
  } catch (err) {
    return `K9 could not check on GitHub whether ${from} is now ${to}: ${err instanceof Error ? err.message : String(err)}`;
  }
}

function originUpdateFor(repoPath: string, originUrl: string, origin: string, repo: string): OriginUpdate {
  const path = origin.split("/").slice(-2).join("/");
  const at = originUrl.toLowerCase().lastIndexOf(path.toLowerCase());
  const url =
    at < 0
      ? "<new URL>"
      : `${originUrl.slice(0, at)}${repo.split("/").slice(-2).join("/")}${originUrl.slice(at + path.length)}`;
  const command = `git -C ${shellQuote(expandHome(repoPath))} remote set-url origin ${shellQuote(url)}`;
  return { repo_path: repoPath, origin, repo, command };
}

async function upsertRepo(payload: Payload, log: LogFn, db: K9Database): Promise<SettingsEffects> {
  if (!db) {
    throw new Error("Settings mutation needs the database");
  }
  const has = (field: string) => Object.hasOwn(payload ?? {}, field);
  const projectId = payloadText(payload, "project_id");
  const create = payload?.create === true;
  const before = loadConfig();

  const repoText = payloadText(payload, "repo");
  const repoPath =
    create || has("repo_path") ? (repositoryPath(payload?.repo_path, before, "repo_path") as string) : null;
  const rawPlatform = payloadText(payload, "platform");
  let platform: string | null = null;
  if (rawPlatform) {
    platform = oneOf(["ios", "web", "generic"])(rawPlatform, before, "platform") as string;
  } else if (create && repoPath) {
    platform = inferRepositoryPlatform(expandHome(repoPath));
  } else if (has("platform")) {
    platform = oneOf(["ios", "web", "generic"])(payload?.platform, before, "platform") as string;
  }

  let githubSync: boolean | null = null;
  if (has("github_sync") && payload?.github_sync !== undefined) {
    if (typeof payload.github_sync !== "boolean") {
      throw new Error("github_sync must be true or false");
    }
    githubSync = payload.github_sync;
  }

  const rawKey = payloadText(payload, "key");
  const explicitKey = !create || rawKey ? slugField(payload, "key", "Repository keys") : null;
  const current = !create && explicitKey ? findRepo(before, explicitKey) : null;
  const probePath = repoPath ?? (repoText && current ? collapseHome(current.repo_path) : null);
  const detectedOrigin = probePath ? await detectGitOrigin(expandHome(probePath)) : null;
  const originSlug = detectedOrigin?.repo ?? null;
  if (create && githubSync === null) {
    githubSync = detectedOrigin?.origin_url ? isGitHubOriginUrl(detectedOrigin.origin_url) : true;
  }
  const baseText = payloadText(payload, "base_branch").replace(/^origin\//, "");
  if (!create && has("base_branch") && !baseText) {
    throw new Error("base_branch cannot be empty");
  }
  const detectedBase = probePath && create && !baseText ? await detectGitBaseBranch(expandHome(probePath)) : null;
  const wantedSlug = repoText || current?.repo || "";
  const syncs = githubSync ?? current?.github_sync ?? true;
  const renames = current !== null && !sameRepoSlug(current.repo, wantedSlug);
  const originLags = originSlug !== null && wantedSlug !== "" && !sameRepoSlug(originSlug, wantedSlug);
  const [renameError, originError] = await Promise.all([
    renames && syncs ? renameProblem(current.repo, wantedSlug) : null,
    originLags
      ? syncs
        ? renameProblem(originSlug, wantedSlug)
        : `Update its origin first, or enter ${originSlug}`
      : null,
  ]);

  const config = loadConfig();
  if (!findProject(config, projectId)) {
    throw new Error(`Unknown project: ${projectId || "(empty)"}`);
  }

  if (probePath && !originSlug) {
    throw new Error(
      detectedOrigin?.origin_url
        ? `${probePath} origin remote (${detectedOrigin.origin_url}) does not contain a valid repository slug`
        : `${probePath} has no origin remote`
    );
  }

  const slugForKeyCheck = repoText || originSlug || "";
  const key =
    explicitKey ??
    uniqueRepositoryKey(
      basename(expandHome(repoPath!)),
      new Set(listRepos(config).map((repo) => repo.key)),
      (candidate) => {
        const usage = db.repoKeyUsage(candidate);
        const previous = usage.total > 0 ? taskUrlSlug(usage.sample_url) : null;
        return Boolean(previous && slugForKeyCheck && !sameRepoSlug(previous, slugForKeyCheck));
      }
    );

  const worktreeText = payloadText(payload, "worktree_root");
  let worktreeRoot: string | null = null;
  if (create && !worktreeText) {
    worktreeRoot = collapseHome(join(WORKTREES_DIR, key));
  } else if (create || has("worktree_root")) {
    worktreeRoot = directoryPath(false)(worktreeText, before, "worktree_root") as string;
  }
  const role = create || has("role") ? lineField(payload, "role", ROLE_LIMIT, "Role") : null;
  const description =
    create || has("description")
      ? lineField(payload, "description", DESCRIPTION_LIMIT, "Repository description")
      : null;
  const installCommand = has("device_install_command") ? deviceInstallCommandField(payload) : null;
  const previewCommand = has("preview_command") ? previewCommandField(payload) : null;

  const found = findRepo(config, key);
  if (create && found) {
    throw new Error(`Repository key ${key} is already used in project ${found.project_id}`);
  }
  if (!create && found?.project_id !== projectId) {
    throw new Error(`Unknown repository: ${key} in project ${projectId}`);
  }
  const existing = create ? null : found;
  const slug = repoText || (existing ? existing.repo : originSlug) || "";
  if (!REPO_SLUG_PATTERN.test(slug)) {
    throw new Error("Enter the repository as owner/name or host/group/name");
  }
  if (existing && existing.repo !== current?.repo) {
    throw new Error(`Repository ${key} changed while K9 checked the new values. Try again`);
  }
  if (originError) {
    throw new Error(`${probePath} tracks ${originSlug}, not ${slug}. ${originError}`);
  }
  const others = listRepos(config).filter((repo) => repo.key !== key);
  const sameSlug = others.find((repo) => sameRepoSlug(repo.repo, slug));
  if (sameSlug) {
    throw new Error(`${slug} is already configured as ${sameSlug.key}`);
  }
  const usage = db.repoKeyUsage(key);
  if (existing && renameError && usage.total > 0) {
    throw new Error(
      `${key} has ${usage.total} task(s) of ${existing.repo}. ${renameError}. If ${slug} is a different repository, add it under a new key`
    );
  }
  const previousSlug = create && usage.total > 0 ? taskUrlSlug(usage.sample_url) : null;
  if (previousSlug && !sameRepoSlug(previousSlug, slug)) {
    throw new Error(
      `Repository key ${key} was used before by ${previousSlug} and still has ${usage.total} task(s). Choose another key`
    );
  }
  const folders = [
    { field: "repo_path", path: repoPath ? resolve(expandHome(repoPath)) : existing?.repo_path },
    { field: "worktree_root", path: worktreeRoot ? resolve(expandHome(worktreeRoot)) : existing?.worktree_root },
  ];
  for (const { field, path } of folders) {
    if (!path) {
      continue;
    }
    const other = others.find((repo) => pathsOverlap(path, repo.repo_path) || pathsOverlap(path, repo.worktree_root));
    if (other) {
      throw new Error(`${field} overlaps a folder of ${other.key}. Choose another folder`);
    }
    if (isPathInside(path, PROJECTS_DIR)) {
      throw new Error(`${field} cannot be inside ${collapseHome(PROJECTS_DIR)}`);
    }
  }
  const baseBranch = create ? baseText || detectedBase || "main" : baseText || null;
  if (baseBranch !== null && !BRANCH_NAME_PATTERN.test(baseBranch)) {
    throw new Error("base_branch is not a valid branch name");
  }

  const section = `projects.${projectId}.repos.${key}`;
  const fields: Array<[string, TomlValue | null]> = [
    ["repo", create || repoText ? slug : null],
    ["repo_path", repoPath],
    ["worktree_root", worktreeRoot],
    ["base_branch", baseBranch],
    ["role", role],
    ["description", description],
    ["platform", platform],
    ["legacy_task_ids", create && usage.unsuffixed > 0 && legacyRepo(config) === null ? true : null],
  ];
  const own = fields.flatMap(([field, value]): ConfigEdit[] =>
    value === null ? [] : [{ section, key: field, value }]
  );
  if (githubSync !== null) {
    if (!githubSync) {
      own.push({ section, key: "github_sync", value: false });
    } else if (!create) {
      own.push({ section, key: "github_sync", value: null });
    }
  }
  if (installCommand !== null && (installCommand || !create)) {
    own.push({ section, key: "device_install_command", value: installCommand || null });
  }
  if (previewCommand !== null && (previewCommand || !create)) {
    own.push({ section, key: "preview_command", value: previewCommand || null });
  }
  own.push(...policyEdits(payload, config, section, REPO_POLICY_FIELDS));

  const removedTables: string[] = [];
  const prefix = legacyMaterializationEdits(config);
  const edits = projectEdits(prefix, own, removedTables);
  if (worktreeRoot !== null) {
    mkdirSync(expandHome(worktreeRoot), { recursive: true });
  }
  backupLegacyConfig(config);
  const movedTasks = db.transaction(() => {
    const moved = existing && renames && !renameError ? db.renameRepo(key, existing.repo, slug) : 0;
    writeConfigEdits(edits, removedTables);
    return moved;
  });
  logEdits(edits, removedTables, log);
  if (movedTasks > 0) {
    log(`Settings: moved ${movedTasks} task(s) of ${key} from ${existing?.repo} to ${slug}`);
  }
  const originUpdate =
    originLags && probePath && detectedOrigin?.origin_url
      ? originUpdateFor(probePath, detectedOrigin.origin_url, originSlug, slug)
      : undefined;
  if (originUpdate) {
    log(`Settings: the origin of ${probePath} is still ${originSlug}. To update it, run: ${originUpdate.command}`);
  }
  const shouldTick = syncs && (existing === null || renames || !existing.github_sync);
  return { ...NO_EFFECTS, tick: shouldTick, originUpdate };
}

export async function addReposBatch(
  payload: Payload,
  log: LogFn,
  db: K9Database
): Promise<{ effects: SettingsEffects; result: BatchAddReposResult }> {
  if (!db) {
    throw new Error("Settings mutation needs the database");
  }
  const config = loadConfig();
  const projectId = payloadText(payload, "project_id");
  if (!findProject(config, projectId)) {
    throw new Error(`Unknown project: ${projectId || "(empty)"}`);
  }

  const added: BatchAddedRepo[] = [];
  const skipped: BatchSkippedRepo[] = [];
  const errors: BatchErrorRepo[] = [];

  const rawItems = Array.isArray(payload?.repositories) ? payload.repositories : [];
  const parentPath = payloadText(payload, "parent_path");
  const candidates: Array<Record<string, unknown>> = [];

  if (rawItems.length > 0) {
    for (const item of rawItems) {
      if (item && typeof item === "object" && !Array.isArray(item)) {
        candidates.push(item as Record<string, unknown>);
      } else if (typeof item === "string" && item.trim()) {
        candidates.push({ repo_path: item.trim() });
      }
    }
  } else if (parentPath) {
    const maxDepth =
      typeof payload?.max_depth === "number" && Number.isFinite(payload.max_depth) ? payload.max_depth : undefined;
    const discovered = await discoverGitRepos(parentPath, config, { maxDepth });
    for (const entry of discovered.repositories) {
      if (entry.already_configured) {
        skipped.push({
          repo_path: collapseHome(entry.path),
          key: entry.configured_key ?? undefined,
          repo: entry.repo ?? undefined,
          reason: entry.skip_reason ?? "Already configured",
        });
        continue;
      }
      candidates.push({
        repo_path: entry.path,
        platform: entry.platform,
        github_sync: entry.github_sync,
        ...(entry.repo ? { repo: entry.repo } : {}),
        base_branch: entry.base_branch,
      });
    }
  } else {
    throw new Error("Provide repositories or parent_path");
  }

  const existingRepos = listRepos(config);
  const usedKeys = new Set(existingRepos.map((repo) => repo.key));
  const tracked: Array<{ key: string; project_id: string; repo: string; repo_path: string; worktree_root: string }> =
    existingRepos.map((repo) => ({
      key: repo.key,
      project_id: repo.project_id,
      repo: repo.repo,
      repo_path: resolve(expandHome(repo.repo_path)),
      worktree_root: resolve(expandHome(repo.worktree_root)),
    }));
  let hasLegacy = legacyRepo(config) !== null;
  const ownEdits: ConfigEdit[] = [];
  const worktreeDirs: string[] = [];

  for (const item of candidates) {
    const rawPathInput =
      typeof item.repo_path === "string" && item.repo_path.trim()
        ? item.repo_path
        : typeof item.path === "string"
          ? item.path
          : "";
    const labelPath = rawPathInput.trim() || "(empty)";
    const rawKey = payloadText(item, "key");
    try {
      const repoPath = repositoryPath(rawPathInput, config, "repo_path") as string;
      const expandedPath = expandHome(repoPath);
      const resolvedPath = resolve(expandedPath);

      const pathOverlap = tracked.find(
        (other) => pathsOverlap(resolvedPath, other.repo_path) || pathsOverlap(resolvedPath, other.worktree_root)
      );
      if (pathOverlap) {
        skipped.push({
          repo_path: repoPath,
          key: pathOverlap.key,
          repo: pathOverlap.repo,
          reason: `Already configured as ${pathOverlap.key} in project ${pathOverlap.project_id}`,
        });
        continue;
      }
      if (isPathInside(resolvedPath, PROJECTS_DIR)) {
        errors.push({
          repo_path: repoPath,
          ...(rawKey ? { key: rawKey } : {}),
          error: `repo_path cannot be inside ${collapseHome(PROJECTS_DIR)}`,
        });
        continue;
      }

      const detectedOrigin = await detectGitOrigin(expandedPath);
      const originSlug = detectedOrigin.repo;
      const repoText = payloadText(item, "repo");
      if (!originSlug && !repoText) {
        errors.push({
          repo_path: repoPath,
          ...(rawKey ? { key: rawKey } : {}),
          error: detectedOrigin.origin_url
            ? `${repoPath} origin remote (${detectedOrigin.origin_url}) does not contain a valid repository slug`
            : `${repoPath} has no origin remote`,
        });
        continue;
      }
      const slug = repoText || originSlug || "";
      if (!REPO_SLUG_PATTERN.test(slug)) {
        errors.push({
          repo_path: repoPath,
          ...(rawKey ? { key: rawKey } : {}),
          error: `Invalid repository slug "${slug}" (expected owner/name or host/group/name)`,
        });
        continue;
      }
      if (originSlug && !sameRepoSlug(originSlug, slug)) {
        errors.push({
          repo_path: repoPath,
          ...(rawKey ? { key: rawKey } : {}),
          error: `${repoPath} tracks ${originSlug}, not ${slug}`,
        });
        continue;
      }

      const sameSlug = tracked.find((other) => sameRepoSlug(other.repo, slug));
      if (sameSlug) {
        skipped.push({
          repo_path: repoPath,
          key: sameSlug.key,
          repo: slug,
          reason: `${slug} is already configured as ${sameSlug.key} in project ${sameSlug.project_id}`,
        });
        continue;
      }

      const key = rawKey
        ? slugField(item, "key", "Repository keys")
        : uniqueRepositoryKey(basename(expandedPath), usedKeys, (candidate) => {
            const usage = db.repoKeyUsage(candidate);
            const previous = usage.total > 0 ? taskUrlSlug(usage.sample_url) : null;
            return Boolean(previous && !sameRepoSlug(previous, slug));
          });
      if (usedKeys.has(key)) {
        errors.push({
          repo_path: repoPath,
          key,
          error: `Repository key ${key} is already used`,
        });
        continue;
      }
      const usage = db.repoKeyUsage(key);
      const previousSlug = usage.total > 0 ? taskUrlSlug(usage.sample_url) : null;
      if (previousSlug && !sameRepoSlug(previousSlug, slug)) {
        errors.push({
          repo_path: repoPath,
          key,
          error: `Repository key ${key} was used before by ${previousSlug} and still has ${usage.total} task(s). Choose another key`,
        });
        continue;
      }

      const rawPlatform = payloadText(item, "platform");
      const platform = (
        rawPlatform ? oneOf(["ios", "web", "generic"])(rawPlatform, config, "platform") : inferRepositoryPlatform(expandedPath)
      ) as RepoPlatform;

      let githubSync: boolean;
      if (Object.hasOwn(item, "github_sync") && item.github_sync !== undefined) {
        if (typeof item.github_sync !== "boolean") {
          errors.push({
            repo_path: repoPath,
            key,
            error: "github_sync must be true or false",
          });
          continue;
        }
        githubSync = item.github_sync;
      } else {
        githubSync = detectedOrigin.origin_url ? isGitHubOriginUrl(detectedOrigin.origin_url) : true;
      }

      const worktreeText = payloadText(item, "worktree_root");
      const worktreeRoot = worktreeText
        ? (directoryPath(false)(worktreeText, config, "worktree_root") as string)
        : collapseHome(join(WORKTREES_DIR, key));
      const resolvedWorktree = resolve(expandHome(worktreeRoot));
      const worktreeOverlap = tracked.find(
        (other) => pathsOverlap(resolvedWorktree, other.repo_path) || pathsOverlap(resolvedWorktree, other.worktree_root)
      );
      if (worktreeOverlap) {
        errors.push({
          repo_path: repoPath,
          key,
          error: `worktree_root overlaps a folder of ${worktreeOverlap.key}. Choose another folder`,
        });
        continue;
      }
      if (isPathInside(resolvedWorktree, PROJECTS_DIR)) {
        errors.push({
          repo_path: repoPath,
          key,
          error: `worktree_root cannot be inside ${collapseHome(PROJECTS_DIR)}`,
        });
        continue;
      }

      const baseText = payloadText(item, "base_branch").replace(/^origin\//, "");
      const baseBranch = baseText || (await detectGitBaseBranch(expandedPath)) || "main";
      if (!BRANCH_NAME_PATTERN.test(baseBranch)) {
        errors.push({
          repo_path: repoPath,
          key,
          error: `base_branch "${baseBranch}" is not a valid branch name`,
        });
        continue;
      }

      const role = lineField(item, "role", ROLE_LIMIT, "Role");
      const description = lineField(item, "description", DESCRIPTION_LIMIT, "Repository description");
      const installCommand = Object.hasOwn(item, "device_install_command") ? deviceInstallCommandField(item) : null;
      const previewCommand = Object.hasOwn(item, "preview_command") ? previewCommandField(item) : null;

      const legacyFlag = usage.unsuffixed > 0 && !hasLegacy;
      if (legacyFlag) {
        hasLegacy = true;
      }

      const section = `projects.${projectId}.repos.${key}`;
      const fields: Array<[string, TomlValue | null]> = [
        ["repo", slug],
        ["repo_path", repoPath],
        ["worktree_root", worktreeRoot],
        ["base_branch", baseBranch],
        ["role", role],
        ["description", description],
        ["platform", platform],
        ["legacy_task_ids", legacyFlag ? true : null],
      ];
      for (const [field, value] of fields) {
        if (value !== null) {
          ownEdits.push({ section, key: field, value });
        }
      }
      if (!githubSync) {
        ownEdits.push({ section, key: "github_sync", value: false });
      }
      if (installCommand) {
        ownEdits.push({ section, key: "device_install_command", value: installCommand });
      }
      if (previewCommand) {
        ownEdits.push({ section, key: "preview_command", value: previewCommand });
      }

      usedKeys.add(key);
      tracked.push({
        key,
        project_id: projectId,
        repo: slug,
        repo_path: resolvedPath,
        worktree_root: resolvedWorktree,
      });
      worktreeDirs.push(expandHome(worktreeRoot));
      added.push({
        key,
        repo: slug,
        repo_path: repoPath,
        platform,
        github_sync: githubSync,
        base_branch: baseBranch,
        worktree_root: worktreeRoot,
      });
    } catch (err) {
      errors.push({
        repo_path: labelPath,
        ...(rawKey ? { key: rawKey } : {}),
        error: err instanceof Error ? err.message : String(err),
      });
    }
  }

  if (added.length > 0) {
    const removedTables: string[] = [];
    const prefix = legacyMaterializationEdits(config);
    const edits = projectEdits(prefix, ownEdits, removedTables);
    for (const dir of worktreeDirs) {
      mkdirSync(dir, { recursive: true });
    }
    backupLegacyConfig(config);
    writeConfigEdits(edits, removedTables);
    logEdits(edits, removedTables, log);
  }

  return {
    effects: { ...NO_EFFECTS, tick: added.some((repo) => repo.github_sync) },
    result: { project_id: projectId, added, skipped, errors },
  };
}

function removeRepo(payload: Payload, log: LogFn, db: K9Database): SettingsEffects {
  if (!db) {
    throw new Error("Settings mutation needs the database");
  }
  const config = loadConfig();
  const key = payloadText(payload, "key");
  const repo = findRepo(config, key);
  if (!repo) {
    throw new Error(`Unknown repository: ${key || "(empty)"}`);
  }
  const open = db.countOpenTasksForRepo(repo.key);
  if (open > 0) {
    throw new Error(`Repository ${repo.key} still has ${open} open task(s). Archive them first`);
  }

  const removedTables = [`projects.${repo.project_id}.repos.${repo.key}`];
  const prefix = legacyMaterializationEdits(config);
  const edits = projectEdits(prefix, [], removedTables);
  backupLegacyConfig(config);
  writeConfigEdits(edits, removedTables);
  logEdits(edits, removedTables, log);
  return NO_EFFECTS;
}

export async function applySettingsMutation(
  action: SettingsMutation,
  payload: Payload,
  log: LogFn,
  db: K9Database
): Promise<SettingsEffects> {
  switch (action) {
    case "settings_set":
      return applySettingsChanges(payload?.changes, log);
    case "settings_upsert_provider":
      return upsertProvider(payload, log, db);
    case "settings_remove_provider":
      return removeProvider(payload, log);
    case "settings_upsert_engine":
      return upsertEngine(payload, log);
    case "settings_remove_engine":
      return removeEngine(payload, log);
    case "settings_create_simulator":
      return createSimulator(payload, log);
    case "settings_upsert_project":
      return upsertProject(payload, log, db);
    case "settings_remove_project":
      return removeProject(payload, log, db);
    case "settings_upsert_repo":
      return upsertRepo(payload, log, db);
    case "settings_remove_repo":
      return removeRepo(payload, log, db);
    case "settings_set_secret":
      return setSecret(payload, log);
    case "subscription_logout":
      return signOutSubscription(payload, log);
  }
}
