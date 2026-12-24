import type { ProviderConfig, ProviderType, SimulatorFamily } from "../core/types";

export const DEMO_LOGIN = "jmoreau";

export interface DemoRepo {
  key: string;
  slug: string;
  role: string;
  description: string;
  platform: "ios" | "generic";
  legacy: boolean;
  baseBranch: string;
  deviceInstallCommand?: string;
}

export interface DemoProject {
  id: string;
  name: string;
  description: string;
  repos: DemoRepo[];
}

export const PROJECTS: DemoProject[] = [
  {
    id: "sprout",
    name: "Sprout",
    description: "Plant care app for iPhone and iPad",
    repos: [
      {
        key: "sprout-ios",
        slug: "fernleaf/sprout-ios",
        role: "iOS app",
        description: "SwiftUI client for iPhone, iPad and widgets",
        platform: "ios",
        legacy: true,
        baseBranch: "main",
        deviceInstallCommand: "make install DERIVED={{DEVICE_DERIVED_PATH}}",
      },
      {
        key: "sprout-api",
        slug: "fernleaf/sprout-api",
        role: "Backend",
        description: "Go service for sync, reminders and push delivery",
        platform: "generic",
        legacy: false,
        baseBranch: "main",
      },
    ],
  },
  {
    id: "fernleaf-web",
    name: "Fernleaf Web",
    description: "Marketing site and help center",
    repos: [
      {
        key: "fernleaf-web",
        slug: "fernleaf/fernleaf-web",
        role: "Website",
        description: "Next.js marketing site and help center",
        platform: "generic",
        legacy: false,
        baseBranch: "main",
      },
    ],
  },
];

export interface DemoProvider extends ProviderConfig {
  name: string;
  api_key_env: string;
}

export const PROVIDERS: DemoProvider[] = [
  {
    name: "claude",
    type: "anthropic",
    model: "claude-opus-5-5",
    api_key_env: "ANTHROPIC_API_KEY",
    monthly_budget_usd: 60,
  },
  {
    name: "gemini",
    type: "gemini",
    model: "gemini-4-neon",
    api_key_env: "GEMINI_API_KEY",
    monthly_budget_usd: 25,
  },
  {
    name: "relay",
    type: "openai",
    model: "relay-large",
    api_key_env: "RELAY_API_KEY",
    base_url: "https://llm.fernleaf.dev/v1",
    monthly_budget_usd: 15,
    input_usd_per_mtok: 0.8,
    output_usd_per_mtok: 3.2,
    cache_read_usd_per_mtok: 0.08,
  },
];

export const ACTIVE_PROVIDER = "claude";
export const FALLBACK_PROVIDERS = ["gemini", "relay"];

export const ENGINES = [
  { name: "claude", command: "claude", args: ["--dangerously-skip-permissions"], promptMode: "positional" },
  { name: "agy", command: "agy", args: ["--dangerously-skip-permissions"], promptMode: "flag_i" },
] as const;

export const ACTIVE_ENGINE = "claude";
export const FALLBACK_ENGINES = ["agy"];

export interface DemoSimulator {
  udid: string;
  name: string;
  family: SimulatorFamily;
  deviceType: string;
}

export const IOS_RUNTIME = {
  identifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
  name: "iOS 27.2",
  version: "27.2",
};

export const SIMULATORS: DemoSimulator[] = [
  {
    udid: "8F3C2A1E-5B7D-4E9A-A6C1-2D4F6B8E0A13",
    name: "iPhone 17 Pro",
    family: "iphone",
    deviceType: "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
  },
  {
    udid: "1C9E7B42-3A6F-4D58-9E21-7B0C5D3F8A64",
    name: "iPhone 17",
    family: "iphone",
    deviceType: "com.apple.CoreSimulator.SimDeviceType.iPhone-17",
  },
  {
    udid: "D2B6E9F1-7C34-4A85-8F12-60E4A9C3B7D8",
    name: "iPhone Air",
    family: "iphone",
    deviceType: "com.apple.CoreSimulator.SimDeviceType.iPhone-Air",
  },
  {
    udid: "4A7D1F83-9C2B-4E6A-B5D0-E3F81C92A7B5",
    name: "iPad Pro 13-inch (M5)",
    family: "ipad",
    deviceType: "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB",
  },
];

export const SIM_IPHONE_17_PRO = SIMULATORS[0].udid;
export const SIM_IPHONE_17 = SIMULATORS[1].udid;
export const SIM_IPHONE_AIR = SIMULATORS[2].udid;
export const SIM_IPAD_PRO = SIMULATORS[3].udid;

export const REX_K9_SESSION = "session:01a28b4c-2e71-7d93-a4f0-6c1e8d2b57a9";
export const REX_DEV_SESSION = "session:01a27f19-8b3d-7c40-9e62-1d5a0f7c3e84";

export const SCREEN_ASSETS = [
  "reminders-duplicate.png",
  "reminders-fixed.png",
  "plant-detail-before.png",
  "plant-detail-after.png",
  "photo-grid.png",
  "notification-prompt.png",
  "import-stuck.png",
  "streak-before.png",
  "streak-after.png",
  "home.png",
  "rooms-filter.png",
  "settings.png",
  "ipad-home.png",
] as const;

export type ScreenAsset = (typeof SCREEN_ASSETS)[number];

export function repoByKey(key: string): DemoRepo {
  for (const project of PROJECTS) {
    for (const repo of project.repos) {
      if (repo.key === key) return repo;
    }
  }
  throw new Error(`Unknown demo repository ${key}`);
}

export function projectOfRepo(key: string): DemoProject {
  const project = PROJECTS.find((p) => p.repos.some((r) => r.key === key));
  if (!project) throw new Error(`Unknown demo repository ${key}`);
  return project;
}

export function providerByName(name: string): DemoProvider {
  const provider = PROVIDERS.find((p) => p.name === name);
  if (!provider) throw new Error(`Unknown demo provider ${name}`);
  return provider;
}

export function providerType(name: string): ProviderType {
  return providerByName(name).type;
}

function tomlString(value: string): string {
  return JSON.stringify(value);
}

function tomlList(values: readonly string[]): string {
  return `[${values.map(tomlString).join(", ")}]`;
}

export function demoConfigToml(home: string): string {
  const lines: string[] = [
    "max_concurrency = 3",
    "poll_interval_seconds = 120",
    "stall_timeout_minutes = 30",
    "draft_only = true",
    "auto_poll_github = true",
    'report_language = "en"',
    "",
    "[notifications]",
    "macos_popup = true",
    "",
    "[pr_policy]",
    `self_authors = ${tomlList([DEMO_LOGIN])}`,
    'self_pr_mode = "track_only"',
    "",
    "[autonomy]",
    'default_level = "babysit"',
    "auto_fix_ci_and_conflicts = true",
    "auto_triage_review_threads = true",
    "auto_advance_reproduced_issue = false",
    "auto_followup_new_comments = true",
    "auto_verify_after_qa = true",
    "auto_interrogate_high_risk = true",
    "comment_gate = true",
    "auto_fix_gate_findings = true",
    "auto_ship_after_gates = false",
    "require_independent_verifier = false",
    'verifier_harness = "claude"',
    "auto_restack_children = true",
    "",
    "[skills]",
    'disabled = ["screenshot-pass"]',
    "",
    "[dispatcher]",
    `active_provider = ${tomlString(ACTIVE_PROVIDER)}`,
    `fallback_providers = ${tomlList(FALLBACK_PROVIDERS)}`,
    'effort = "medium"',
  ];
  for (const provider of PROVIDERS) {
    lines.push("", `[dispatcher.providers.${provider.name}]`);
    lines.push(`type = ${tomlString(provider.type)}`);
    lines.push(`model = ${tomlString(provider.model)}`);
    lines.push(`api_key_env = ${tomlString(provider.api_key_env)}`);
    if (provider.base_url) lines.push(`base_url = ${tomlString(provider.base_url)}`);
    if (provider.monthly_budget_usd !== undefined) lines.push(`monthly_budget_usd = ${provider.monthly_budget_usd}`);
    if (provider.input_usd_per_mtok !== undefined) lines.push(`input_usd_per_mtok = ${provider.input_usd_per_mtok}`);
    if (provider.output_usd_per_mtok !== undefined) lines.push(`output_usd_per_mtok = ${provider.output_usd_per_mtok}`);
    if (provider.cache_read_usd_per_mtok !== undefined) {
      lines.push(`cache_read_usd_per_mtok = ${provider.cache_read_usd_per_mtok}`);
    }
  }
  lines.push(
    "",
    "[executor]",
    `active_engine = ${tomlString(ACTIVE_ENGINE)}`,
    `fallback_engines = ${tomlList(FALLBACK_ENGINES)}`,
    'effort = "high"'
  );
  for (const engine of ENGINES) {
    lines.push("", `[executor.engines.${engine.name}]`);
    lines.push(`command = ${tomlString(engine.command)}`);
    lines.push(`args = ${tomlList(engine.args)}`);
    lines.push(`prompt_mode = ${tomlString(engine.promptMode)}`);
  }
  lines.push(
    "",
    "[simulators]",
    `names = ${tomlList(SIMULATORS.map((s) => s.name))}`,
    "udids = []",
    "",
    "[build_cache]",
    "enabled = true",
    `root = ${tomlString(`${home}/cache`)}`,
    "enable_cas = true"
  );
  for (const project of PROJECTS) {
    lines.push("", `[projects.${project.id}]`);
    lines.push(`name = ${tomlString(project.name)}`);
    lines.push(`description = ${tomlString(project.description)}`);
    for (const repo of project.repos) {
      lines.push("", `[projects.${project.id}.repos.${repo.key}]`);
      lines.push(`repo = ${tomlString(repo.slug)}`);
      lines.push(`repo_path = ${tomlString(`${home}/repos/${repo.key}`)}`);
      lines.push(`worktree_root = ${tomlString(`${home}/worktrees/${repo.key}`)}`);
      lines.push(`base_branch = ${tomlString(repo.baseBranch)}`);
      lines.push(`role = ${tomlString(repo.role)}`);
      lines.push(`description = ${tomlString(repo.description)}`);
      lines.push(`platform = ${tomlString(repo.platform)}`);
      if (repo.legacy) lines.push("legacy_task_ids = true");
      if (repo.deviceInstallCommand) lines.push(`device_install_command = ${tomlString(repo.deviceInstallCommand)}`);
    }
  }
  return `${lines.join("\n")}\n`;
}

export function demoEnvFile(): string {
  return [
    "ANTHROPIC_API_KEY=demo-anthropic-key-000000000000000000",
    "GEMINI_API_KEY=demo-gemini-key-000000000000000000",
    "RELAY_API_KEY=demo-relay-key-000000000000000000",
    "",
  ].join("\n");
}
