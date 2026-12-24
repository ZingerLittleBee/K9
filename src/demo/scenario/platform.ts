import { formatRexTabLabel } from "../../core/rex";
import type { ApiUsagePurpose, CICheckItem, IssueBrief, RunRecord, RunResult, TaskRecord } from "../../core/types";
import { monthStart, usageCost } from "../../core/usage";
import { describeInput } from "../../core/workbench";
import { hashHex, rexId, sha, type Ago, type SeedContext } from "../context";
import { ansi, shellScreen } from "../terminal";
import {
  DEMO_LOGIN,
  SIMULATORS,
  SIM_IPAD_PRO,
  SIM_IPHONE_17,
  SIM_IPHONE_17_PRO,
  SIM_IPHONE_AIR,
  providerByName,
  repoByKey,
  type ScreenAsset,
} from "../world";

const SECOND = 1000;
const MINUTE = 60 * SECOND;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

type Provider = "claude" | "gemini" | "relay";

const PROVIDERS: Provider[] = ["claude", "gemini", "relay"];

interface Scene {
  ctx: SeedContext;
  tasks: TaskRecord[];
  runs: Map<string, RunRecord[]>;
  created(task: TaskRecord): number;
  updated(task: TaskRecord): number;
  draftCreated: Map<number, number>;
}

type Random = () => number;

function random(label: string): Random {
  let state = Number.parseInt(hashHex(`platform:${label}`, 8), 16) >>> 0;
  return () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function between(rand: Random, low: number, high: number): number {
  return low + Math.floor(rand() * (high - low + 1));
}

function weighted<T>(rand: Random, entries: ReadonlyArray<readonly [T, number]>): T {
  const total = entries.reduce((sum, [, weight]) => sum + weight, 0);
  let roll = rand() * total;
  for (const [value, weight] of entries) {
    roll -= weight;
    if (roll <= 0) return value;
  }
  return entries[entries.length - 1][0];
}

function parseMs(value: string | null | undefined): number | null {
  if (!value) return null;
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? ms : null;
}

function parseJson<T>(value: string | null | undefined): T | null {
  if (!value) return null;
  try {
    return JSON.parse(value) as T;
  } catch {
    return null;
  }
}

function agoOf(ctx: SeedContext, ms: number): Ago {
  return `${(Math.max(0, ctx.now - ms) / SECOND).toFixed(3)}s`;
}

function isProvider(value: unknown): value is Provider {
  return value === "claude" || value === "gemini" || value === "relay";
}

function buildScene(ctx: SeedContext): Scene {
  const tasks = ctx.db.listTasks(true);
  const runs = new Map<string, RunRecord[]>();
  for (const task of tasks) {
    runs.set(task.id, ctx.db.listRuns(task.id).slice().reverse());
  }
  const draftCreated = new Map<number, number>();
  for (const draft of ctx.draftCreatedTimes()) {
    const ms = parseMs(draft.created);
    if (ms !== null) draftCreated.set(draft.id, ms);
  }
  const created = (task: TaskRecord): number =>
    parseMs(ctx.taskTimesOf(task.id)?.created) ?? parseMs(task.started_at) ?? ctx.now - DAY;
  const updated = (task: TaskRecord): number =>
    parseMs(ctx.taskTimesOf(task.id)?.updated) ?? parseMs(task.finished_at) ?? created(task);
  return { ctx, tasks, runs, created, updated, draftCreated };
}

export function seedPlatform(ctx: SeedContext): void {
  const scene = buildScene(ctx);
  seedSimulators(scene);
  seedDevSession(scene);
  const ledger = seedUsage(scene);
  seedServerLog(scene, ledger);
  ctx.projectDocument("sprout", SPROUT_DOCUMENT.join("\n"));
  ctx.projectDocument("fernleaf-web", FERNLEAF_WEB_DOCUMENT.join("\n"));
  seedSkills(ctx);
}

interface SkillSeed {
  name: string;
  description: string;
  onRequestOnly?: boolean;
  steps: string[];
}

const SKILLS: SkillSeed[] = [
  {
    name: "api-contract",
    description:
      "Check that a change to the Go API keeps the OpenAPI contract and the iOS client in step. Use when a pull request changes a handler, a model or a route.",
    steps: [
      "Diff `api/openapi.yaml` against the handlers the change touches.",
      "List every field the iOS client decodes that the change renames, removes or makes optional.",
      "Report each mismatch with the file and line on both sides.",
    ],
  },
  {
    name: "incident-notes",
    description: "Turn a production incident into a timeline, a cause and follow-up tasks.",
    onRequestOnly: true,
    steps: [
      "Collect the alerts, deploys and reverts of the incident window in order.",
      "State the cause in one sentence and what would have caught it earlier.",
      "Open one follow-up task per gap.",
    ],
  },
  {
    name: "localization-check",
    description:
      "Find user-facing strings that are missing from the string catalog and translations that overflow their layout. Use before a release or after copy changes.",
    steps: [
      "Search the change for string literals shown to people.",
      "Compare them with `Localizable.xcstrings` for every supported language.",
      "Run the app in the longest language and capture any clipped label.",
    ],
  },
  {
    name: "release-notes",
    description:
      "Write release notes for a Sprout build from the pull requests merged since the last tag. Use when cutting a TestFlight or App Store release.",
    steps: [
      "List the pull requests merged since the last tag.",
      "Keep what a person using the app notices, and drop refactors and tooling.",
      "Write one line per change, the fix or feature first.",
    ],
  },
  {
    name: "screenshot-pass",
    description:
      "Capture the App Store screenshot set on the Simulators in every supported language. Use when the marketing screens change.",
    steps: [
      "Boot the Simulators the listing needs.",
      "Load the demo garden and walk the five listing screens.",
      "Save one PNG per screen and language under `fastlane/screenshots`.",
    ],
  },
  {
    name: "swiftui-review",
    description:
      "Review SwiftUI changes for state ownership, accessibility labels and Dynamic Type. Use on pull requests that touch views.",
    steps: [
      "Check that each piece of state has one owner.",
      "Check that every control has an accessibility label and scales with Dynamic Type.",
      "Flag view bodies that do work on every render.",
    ],
  },
];

function seedSkills(ctx: SeedContext): void {
  for (const skill of SKILLS) {
    const frontmatter = [
      "---",
      `name: ${skill.name}`,
      `description: ${JSON.stringify(skill.description)}`,
      ...(skill.onRequestOnly ? ["disable-model-invocation: true"] : []),
      "---",
    ];
    const body = ["", `# ${skill.name}`, "", ...skill.steps.map((step, index) => `${index + 1}. ${step}`), ""];
    ctx.writeAgentFile(`.agents/skills/${skill.name}/SKILL.md`, [...frontmatter, ...body].join("\n"));
  }
}

const SIMULATOR_SCREENS: Record<string, ScreenAsset> = {
  [SIM_IPHONE_17_PRO]: "reminders-fixed.png",
  [SIM_IPHONE_AIR]: "home.png",
  [SIM_IPHONE_17]: "home.png",
  [SIM_IPAD_PRO]: "ipad-home.png",
};

const SIMULATOR_TASKS: Record<string, string> = {
  [SIM_IPHONE_17_PRO]: "pr-486",
  [SIM_IPHONE_AIR]: "pr-485",
  [SIM_IPHONE_17]: "pr-470",
};

function leaseStart(scene: Scene, task: TaskRecord): number | null {
  const active = (scene.runs.get(task.id) ?? []).filter((run) => run.status === "running").pop();
  return parseMs(active?.started_at) ?? parseMs(task.started_at);
}

function seedSimulators(scene: Scene): void {
  const { ctx } = scene;
  for (const simulator of SIMULATORS) {
    const holder =
      scene.tasks.find(
        (task) =>
          task.simulator_udid === simulator.udid && (task.status === "running" || task.status === "awaiting_input")
      ) ?? scene.tasks.find((task) => task.id === SIMULATOR_TASKS[simulator.udid] && task.status !== "archived");
    const leased = holder ? leaseStart(scene, holder) : null;
    ctx.simulator({
      udid: simulator.udid,
      task: holder?.id,
      leasedAt: leased !== null ? agoOf(ctx, leased) : undefined,
      screen: SIMULATOR_SCREENS[simulator.udid],
    });
  }
}

const { RESET, BOLD, GREEN, RED, GREY, YELLOW, CYAN, PURPLE } = ansi;

function clockTime(ms: number): string {
  const date = new Date(ms);
  const pad = (value: number, width = 2) => String(value).padStart(width, "0");
  return `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}.${pad(date.getMilliseconds(), 3)}`;
}

function gitLogLine(hash: string, refs: string[], subject: string): string {
  const decoration = refs.length > 0 ? ` ${YELLOW}(${RESET}${refs.join(`${YELLOW}, ${RESET}`)}${YELLOW})${RESET}` : "";
  return `${YELLOW}${hash}${RESET}${decoration} ${subject}`;
}

function headRef(branch: string): string {
  return `${CYAN}${BOLD}HEAD -> ${RESET}${GREEN}${BOLD}${branch}${RESET}`;
}

function localRef(branch: string): string {
  return `${GREEN}${BOLD}${branch}${RESET}`;
}

function remoteRef(branch: string): string {
  return `${RED}${BOLD}${branch}${RESET}`;
}

function runningShell(cwd: string, branch: string, command: string, output: string[]): string {
  const prompt = `${CYAN}${cwd}${RESET} ${PURPLE}${branch}${RESET}\r\n${GREEN}❯${RESET} `;
  return `\u001b[2J\u001b[H${[`${prompt}${command}`, ...output].join("\r\n")}`;
}

type LogLevel = "INF" | "WRN" | "ERR";

const API_LOG: Array<[number, LogLevel, string, Array<[string, string]>]> = [
  [0, "INF", "sproutd starting", [["version", "dev"], ["addr", ":8080"], ["env", "local"]]],
  [0.019, "INF", "postgres connected", [["db", "sprout_dev"], ["max_conns", "10"]]],
  [0.034, "INF", "migrations up to date", [["version", "0042"]]],
  [0.041, "INF", "reminder worker started", [["every", "30s"], ["batch", "200"]]],
  [0.043, "INF", "apns client ready", [["env", "sandbox"], ["topic", "com.fernleaf.sprout"]]],
  [30.052, "INF", "reminder sweep", [["due", "3"], ["enqueued", "3"], ["deduped", "0"], ["took", "6.8ms"]]],
  [212.418, "INF", "POST /v2/auth/apple", [["status", "200"], ["took", "84.2ms"]]],
  [212.907, "INF", "GET /v2/sync", [["status", "200"], ["changes", "27"], ["took", "21.7ms"]]],
  [251.336, "INF", "GET /v2/plants/plt_01JF3Q8T2N/care-log", [["status", "200"], ["entries", "14"], ["took", "12.4ms"]]],
  [268.702, "INF", "GET /v2/plants/plt_01JF3Q8T2N/care-log", [["status", "200"], ["entries", "50"], ["took", "15.1ms"]]],
  [301.044, "WRN", "GET /v2/plants/plt_01JF3Q8T2N/care-log", [["status", "400"], ["err", "\"bad cursor\""]]],
  [630.118, "INF", "reminder sweep", [["due", "5"], ["enqueued", "4"], ["deduped", "1"], ["took", "9.4ms"]]],
  [1012.731, "INF", "PUT /v2/plants/plt_01JF3Q8T2N", [["status", "200"], ["took", "9.1ms"]]],
  [1013.126, "INF", "POST /v2/sync", [["status", "200"], ["applied", "3"], ["conflicts", "0"], ["took", "17.9ms"]]],
  [1530.207, "INF", "reminder sweep", [["due", "2"], ["enqueued", "2"], ["deduped", "0"], ["took", "5.2ms"]]],
  [1730.611, "WRN", "apns token rejected", [["reason", "Unregistered"], ["device", "dev_9QK2"], ["action", "pruned"]]],
  [1950.402, "INF", "DELETE /v2/auth/session", [["status", "204"], ["took", "5.2ms"]]],
  [2100.064, "INF", "reminder sweep", [["due", "4"], ["enqueued", "4"], ["deduped", "0"], ["took", "7.1ms"]]],
  [2241.917, "INF", "GET /v2/plants/plt_01JF3Q8T2N/care-log", [["status", "401"], ["took", "0.6ms"]]],
];

function apiLogLine(ms: number, level: LogLevel, message: string, attrs: Array<[string, string]>): string {
  const color = level === "WRN" ? YELLOW : level === "ERR" ? RED : GREEN;
  const fields = attrs.map(([key, value]) => ` ${GREY}${key}=${RESET}${value}`).join("");
  return `${GREY}${clockTime(ms)}${RESET} ${color}${level}${RESET} ${message}${fields}`;
}

function seedDevSession(scene: Scene): void {
  const { ctx } = scene;
  const selfPr = scene.tasks.find((task) => task.id === "pr-476");
  const branch = selfPr?.head_ref_name || "jules/observation";
  const short = (label: string) => sha(label).slice(0, 7);
  const pushed = (selfPr?.head_sha || sha("sprout-ios:pr-476:head")).slice(0, 7);
  const zsh = shellScreen({
    cwd: "~/Code/sprout-ios",
    branch,
    lines: [
      {
        command: "git status -sb",
        output: [
          `## ${GREEN}${branch}${RESET}...${RED}origin/${branch}${RESET} [ahead ${GREEN}1${RESET}]`,
          ` ${RED}M${RESET} Sprout/Features/Home/GardenView.swift`,
          ` ${RED}M${RESET} SproutKit/Sources/SproutKit/Store/PlantStore.swift`,
          `${RED}??${RESET} SproutKit/Tests/SproutKitTests/PlantStoreObservationTests.swift`,
        ],
      },
      {
        command: "git log --oneline -5",
        output: [
          gitLogLine(short("sprout-ios:pr-476:local"), [headRef(branch)], "Derive Garden sections from plantsByRoom"),
          gitLogLine(pushed, [remoteRef(`origin/${branch}`)], "Replace ObservableObject with @Observable in PlantStore"),
          gitLogLine(short("sprout-ios:pr-476:base"), [], "Move room filtering from PlantStore into GardenModel"),
          gitLogLine(
            short("sprout-ios:main:468"),
            [remoteRef("origin/main"), remoteRef("origin/HEAD"), localRef("main")],
            "Fix Undo restoring a deleted plant twice (#468)"
          ),
          gitLogLine(short("sprout-ios:main:466"), [], "Localize care tips into German (#466)"),
        ],
      },
      {
        command: "make test",
        output: [
          `${GREY}▸${RESET} Building Sprout [Debug] for iPhone 17 Pro Max (iOS 27.2)`,
          `${GREY}[SproutKit]${RESET} Compiling PlantStore.swift`,
          `${GREY}[Sprout]${RESET} Compiling GardenView.swift`,
          `${GREY}[Sprout]${RESET} Linking Sprout`,
          `${GREY}▸${RESET} Testing SproutKitTests`,
          `${GREEN}✔${RESET} Suite "PlantStoreObservationTests" passed after 0.214 seconds`,
          `${GREEN}✔${RESET} Suite "WateringScheduleTests" passed after 0.987 seconds`,
          `${GREEN}✔${RESET} Suite "ReminderSchedulerTests" passed after 0.642 seconds`,
          `${GREEN}✔${RESET} Suite "PhotoStoreTests" passed after 1.318 seconds`,
          `${GREEN}✔${RESET} Test run with 241 tests in 32 suites passed after 4.906 seconds`,
          `${GREY}▸${RESET} Testing SproutUITests`,
          `    ${GREEN}✔${RESET} testAddPlantFromGarden (6.412 seconds)`,
          `    ${GREEN}✔${RESET} testFilterGardenByRoom (4.087 seconds)`,
          `    ${GREEN}✔${RESET} testCompleteWateringFromToday (5.203 seconds)`,
          "Executed 27 tests, with 0 failures (0 unexpected) in 118.640 (119.212) seconds",
          `${GREEN}${BOLD}** TEST SUCCEEDED **${RESET} [196.4 sec]`,
        ],
      },
    ],
  });
  ctx.rexWindow({
    session: "dev",
    windowId: rexId("window", "sprout-dev:zsh"),
    blockId: rexId("block", "sprout-dev:zsh"),
    label: "zsh",
    ansi: zsh,
    focused: true,
  });

  const apiBranch = scene.tasks.find((task) => task.id === "pr-129@sprout-api")?.head_ref_name || "lena/care-log";
  const started = ctx.now - 38 * MINUTE - 17 * SECOND;
  const api = runningShell(
    "~/Code/sprout-api",
    apiBranch,
    "go run ./cmd/sproutd",
    API_LOG.map(([offset, level, message, attrs]) =>
      apiLogLine(started + Math.round(offset * SECOND), level, message, attrs)
    )
  );
  ctx.rexWindow({
    session: "dev",
    windowId: rexId("window", "sprout-dev:api"),
    blockId: rexId("block", "sprout-dev:api"),
    label: "api",
    ansi: api,
  });
}

interface Tokens {
  input: number;
  output: number;
  cacheRead: number;
  cacheWrite: number;
  reasoning: number;
}

interface Call {
  atMs: number;
  provider: Provider;
  purpose: ApiUsagePurpose;
  tokens: Tokens;
  task: string | null;
  project?: string | null;
  session: string | null;
  ok: boolean;
  origin: "tied" | "background" | "job" | "failure";
  cost: number;
}

interface Ledger {
  screens: Map<string, Call>;
  triages: Map<string, Call>;
  briefs: Map<string, Call>;
  summaries: Map<string, Call>;
  drafts: Map<number, Call>;
}

interface Calendar {
  now: number;
  monthStart: number;
  dayStart(daysAgo: number): number;
  relay: [number, number];
  gemini: [number, number];
  primaryAt(ms: number): Provider;
}

interface UsageDay {
  daysAgo: number;
  start: number;
  end: number;
  weekday: boolean;
  weight: number;
}

const MTD_TARGETS: Record<Provider, number> = { claude: 31, gemini: 7, relay: 3 };
const MTD_TOLERANCE: Record<Provider, number> = { claude: 0.25, gemini: 0.15, relay: 0.1 };
const MTD_ADD_CAP: Record<Provider, number> = { claude: 400, gemini: 30, relay: 20 };
const CALLS_PER_WEEKDAY = 26;

const PURPOSE_MIX: ReadonlyArray<readonly [ApiUsagePurpose, number]> = [
  ["pr_screen", 0.44],
  ["issue_brief", 0.18],
  ["issue_triage", 0.15],
  ["decision_summary", 0.13],
  ["draft_comment", 0.1],
];

const PROJECT_MIX: ReadonlyArray<readonly [string, number]> = [
  ["sprout", 0.78],
  ["fernleaf-web", 0.22],
];

const SUMMARY_TASKS = ["pr-483", "pr-479", "pr-56@fernleaf-web", "pr-131@sprout-api"];

function buildCalendar(now: number): Calendar {
  const today = new Date(now);
  const dayStart = (daysAgo: number) =>
    new Date(today.getFullYear(), today.getMonth(), today.getDate() - daysAgo).getTime();
  const relay: [number, number] = [dayStart(13) + 13 * HOUR, dayStart(10)];
  const gemini: [number, number] = [dayStart(7) + 9.5 * HOUR, dayStart(5) + 11 * HOUR];
  return {
    now,
    monthStart: monthStart(today).getTime(),
    dayStart,
    relay,
    gemini,
    primaryAt(ms: number): Provider {
      if (ms >= relay[0] && ms < relay[1]) return "relay";
      if (ms >= gemini[0] && ms < gemini[1]) return "gemini";
      return "claude";
    },
  };
}

function buildDays(calendar: Calendar, rand: Random): UsageDay[] {
  const days: UsageDay[] = [];
  for (let daysAgo = 29; daysAgo >= 0; daysAgo -= 1) {
    const start = calendar.dayStart(daysAgo);
    const end = daysAgo === 0 ? calendar.now : calendar.dayStart(daysAgo - 1);
    const dow = new Date(start).getDay();
    const rhythm = dow === 0 ? 0.22 : dow === 6 ? 0.3 : 1;
    const fraction = Math.min(1, Math.max(0, (end - start) / DAY));
    days.push({
      daysAgo,
      start,
      end,
      weekday: dow !== 0 && dow !== 6,
      weight: rhythm * (0.8 + rand() * 0.4) * fraction,
    });
  }
  return days;
}

function sampleTime(rand: Random, day: UsageDay, latest: number): number | null {
  const ceiling = Math.min(day.end, latest);
  if (ceiling <= day.start) return null;
  for (let attempt = 0; attempt < 8; attempt += 1) {
    const hour = rand() < 0.8 ? 8 + rand() * 13.5 : rand() * 24;
    const ms = day.start + Math.floor(hour * HOUR);
    if (ms < ceiling) return ms;
  }
  return day.start + Math.floor(rand() * (ceiling - day.start));
}

function baseTokens(rand: Random, purpose: ApiUsagePurpose): { input: number; output: number } {
  switch (purpose) {
    case "pr_screen":
      return { input: between(rand, 16000, 60000), output: between(rand, 900, 2600) };
    case "decision_summary":
      return { input: between(rand, 14000, 34000), output: between(rand, 1100, 2600) };
    case "issue_triage":
      return { input: between(rand, 4000, 10000), output: between(rand, 300, 800) };
    case "issue_brief":
      return { input: between(rand, 3000, 9000), output: between(rand, 350, 900) };
    case "draft_comment":
      return { input: between(rand, 1600, 3600), output: between(rand, 80, 240) };
    default:
      return { input: between(rand, 3000, 9000), output: between(rand, 300, 900) };
  }
}

function tokensFor(rand: Random, purpose: ApiUsagePurpose, provider: Provider): Tokens {
  const base = baseTokens(rand, purpose);
  if (provider === "gemini") {
    const thoughts = Math.round(base.output * (0.5 + rand() * 0.9));
    const cached = rand() < 0.35 ? Math.min(base.input - 500, between(rand, 2048, 8192)) : 0;
    return {
      input: base.input - cached,
      output: Math.round(base.output * 0.7) + thoughts,
      cacheRead: cached,
      cacheWrite: 0,
      reasoning: thoughts,
    };
  }
  if (provider === "relay") {
    const prompt = Math.round(base.input * 1.06);
    const cached = rand() < 0.4 ? 1024 * between(rand, 1, 6) : 0;
    const output = Math.round(base.output * 1.1);
    return {
      input: prompt - cached,
      output,
      cacheRead: cached,
      cacheWrite: 0,
      reasoning: Math.round(output * (0.2 + rand() * 0.35)),
    };
  }
  return { input: base.input, output: base.output, cacheRead: 0, cacheWrite: 0, reasoning: 0 };
}

function costOf(provider: Provider, tokens: Tokens): number {
  return usageCost(providerByName(provider), tokens).cost_usd ?? 0;
}

function providerFromSummary(summary: string | null): Provider | null {
  const match = /^\[(claude|gemini|relay)\]/.exec(summary ?? "");
  return match && isProvider(match[1]) ? match[1] : null;
}

function isDraftHold(task: TaskRecord): boolean {
  return task.status === "on_hold" && task.hold_by === "ai" && /draft/i.test(task.hold_reason ?? "");
}

function isGithubIssue(task: TaskRecord): boolean {
  return (task.kind.startsWith("issue_") || task.kind === "feature_eval") && task.number > 0;
}

function seedUsage(scene: Scene): Ledger {
  const { ctx } = scene;
  const rand = random("usage");
  const calendar = buildCalendar(ctx.now);
  const latest = ctx.now - 45 * SECOND;
  const horizon = calendar.dayStart(29);
  const calls: Call[] = [];
  const ledger: Ledger = {
    screens: new Map(),
    triages: new Map(),
    briefs: new Map(),
    summaries: new Map(),
    drafts: new Map(),
  };
  const push = (call: Omit<Call, "cost">): Call => {
    const atMs = Math.min(call.atMs, ctx.now - SECOND);
    const full: Call = { ...call, atMs, cost: costOf(call.provider, call.tokens) };
    calls.push(full);
    return full;
  };
  const tied = (atMs: number, provider: Provider, purpose: ApiUsagePurpose, task: string): Call =>
    push({ atMs, provider, purpose, tokens: tokensFor(rand, purpose, provider), task, session: null, ok: true, origin: "tied" });

  for (const task of scene.tasks) {
    const created = scene.created(task);
    if (created < horizon) continue;
    const named = providerFromSummary(task.summary);
    if (task.kind === "pr" && task.author !== DEMO_LOGIN && !isDraftHold(task)) {
      const at = Math.max(horizon, created - between(rand, 6, 24) * SECOND);
      ledger.screens.set(task.id, tied(at, named ?? calendar.primaryAt(at), "pr_screen", task.id));
    }
    if (isGithubIssue(task)) {
      const at = Math.max(horizon, created - between(rand, 4, 15) * SECOND);
      ledger.triages.set(task.id, tied(at, named ?? calendar.primaryAt(at), "issue_triage", task.id));
      const brief = parseJson<IssueBrief>(task.issue_brief_json);
      if (brief) {
        const generated = parseMs(brief.generated_at) ?? created + between(rand, 60, 150) * SECOND;
        const briefAt = Math.min(latest, Math.max(created + 20 * SECOND, generated));
        const provider = isProvider(brief.provider) ? brief.provider : calendar.primaryAt(briefAt);
        ledger.briefs.set(task.id, tied(briefAt, provider, "issue_brief", task.id));
      }
    }
  }

  for (const taskId of SUMMARY_TASKS) {
    const task = scene.tasks.find((candidate) => candidate.id === taskId);
    const finished = parseMs(task?.finished_at);
    if (!task || finished === null) continue;
    const at = finished + between(rand, 6, 32) * MINUTE;
    if (at > latest) continue;
    ledger.summaries.set(task.id, tied(at, calendar.primaryAt(at), "decision_summary", task.id));
  }

  for (const draft of scene.ctx.db.listDrafts()) {
    const created = scene.draftCreated.get(draft.id) ?? parseMs(draft.created_at);
    if (created === null) continue;
    const at = created + between(rand, 2, 12) * MINUTE;
    if (at > latest) continue;
    ledger.drafts.set(draft.id, tied(at, calendar.primaryAt(at), "draft_comment", draft.task_id));
  }

  const draftJob = (provider: Provider, projectId: string, startMs: number, turns: number, revise: boolean) => {
    if (startMs > latest) return;
    const session = `pd-${startMs.toString(36)}${hashHex(`draft:${projectId}:${startMs}`, 4)}`;
    let at = startMs;
    let context = revise ? between(rand, 13000, 16000) : between(rand, 9000, 11000);
    for (let turn = 0; turn < turns; turn += 1) {
      const last = turn === turns - 1;
      const fresh = turn === 0 ? context : between(rand, 2500, 9000);
      const output = last ? between(rand, 2400, 3600) : between(rand, 180, 950);
      let tokens: Tokens;
      if (provider === "gemini") {
        const prompt = turn === 0 ? context : context + fresh;
        const cached = turn < 2 ? 0 : Math.round(context * 0.7);
        const thoughts = between(rand, 200, 1100);
        tokens = { input: prompt - cached, output: output + thoughts, cacheRead: cached, cacheWrite: 0, reasoning: thoughts };
      } else {
        tokens = {
          input: between(rand, 120, 900),
          output,
          cacheRead: turn === 0 ? 0 : context,
          cacheWrite: fresh,
          reasoning: 0,
        };
      }
      if (turn > 0) context += fresh + output;
      push({ atMs: at, provider, purpose: "project_draft", tokens, task: null, project: projectId, session, ok: true, origin: "job" });
      at += between(rand, 7, 24) * SECOND;
    }
  };
  draftJob("claude", "sprout", calendar.dayStart(9) + 15 * HOUR + 10 * MINUTE, 16, false);
  draftJob("gemini", "fernleaf-web", calendar.dayStart(6) + 10 * HOUR + 40 * MINUTE, 10, false);
  draftJob("claude", "sprout", calendar.dayStart(2) + 17 * HOUR + 25 * MINUTE, 7, true);

  const cutOff = calendar.dayStart(4) + 14 * HOUR + 22 * MINUTE;
  if (cutOff < latest && calendar.primaryAt(cutOff) === "claude") {
    push({
      atMs: cutOff,
      provider: "claude",
      purpose: "pr_screen",
      tokens: { input: 46218, output: 4096, cacheRead: 0, cacheWrite: 0, reasoning: 0 },
      task: null,
      project: "sprout",
      session: null,
      ok: false,
      origin: "failure",
    });
    push({
      atMs: cutOff + 37 * SECOND,
      provider: "gemini",
      purpose: "pr_screen",
      tokens: tokensFor(rand, "pr_screen", "gemini"),
      task: null,
      project: "sprout",
      session: null,
      ok: true,
      origin: "failure",
    });
  }
  const badJson = calendar.dayStart(12) + 11 * HOUR + 8 * MINUTE;
  if (badJson < latest && calendar.primaryAt(badJson) === "relay") {
    push({
      atMs: badJson,
      provider: "relay",
      purpose: "decision_summary",
      tokens: { input: 22841, output: 1873, cacheRead: 0, cacheWrite: 0, reasoning: 412 },
      task: null,
      project: "sprout",
      session: null,
      ok: false,
      origin: "failure",
    });
    push({
      atMs: badJson + 29 * SECOND,
      provider: "gemini",
      purpose: "decision_summary",
      tokens: tokensFor(rand, "decision_summary", "gemini"),
      task: null,
      project: "sprout",
      session: null,
      ok: true,
      origin: "failure",
    });
  }

  const days = buildDays(calendar, rand);
  const background = (atMs: number, provider: Provider) => {
    const purpose = weighted(rand, PURPOSE_MIX);
    push({
      atMs,
      provider,
      purpose,
      tokens: tokensFor(rand, purpose, provider),
      task: null,
      project: weighted(rand, PROJECT_MIX),
      session: null,
      ok: true,
      origin: "background",
    });
  };
  for (const day of days) {
    let count = Math.round(CALLS_PER_WEEKDAY * day.weight);
    if (day.daysAgo === 0) count = Math.max(count, ctx.now - day.start > 2 * HOUR ? 5 : 2);
    for (let index = 0; index < count; index += 1) {
      const at = sampleTime(rand, day, latest);
      if (at !== null) background(at, calendar.primaryAt(at));
    }
    if (day.daysAgo > 0 && day.weekday && rand() < 0.3) {
      const at = sampleTime(rand, day, latest);
      if (at !== null && calendar.primaryAt(at) === "claude") background(at, "gemini");
    }
  }

  const monthDays = days.filter((day) => day.start >= calendar.monthStart && day.weight > 0);
  const monthTime = (accept: (ms: number) => boolean): number | null => {
    if (monthDays.length === 0) return null;
    for (let attempt = 0; attempt < 40; attempt += 1) {
      const day = weighted(rand, monthDays.map((d) => [d, d.weight] as const));
      const at = sampleTime(rand, day, latest);
      if (at !== null && accept(at)) return at;
    }
    return null;
  };
  const windowTime = (range: [number, number]): number | null => {
    const low = Math.max(range[0], calendar.monthStart);
    const high = Math.min(range[1], latest);
    if (high - low < 30 * MINUTE) return null;
    return low + Math.floor(rand() * (high - low));
  };
  const elapsedDays = (ctx.now - calendar.monthStart) / DAY;
  const factor = Math.min(1.6, Math.max(0.12, elapsedDays / 13.6));
  const todayStart = calendar.dayStart(0);
  for (const provider of PROVIDERS) {
    const budget = providerByName(provider).monthly_budget_usd ?? MTD_TARGETS[provider] * 4;
    const target = Math.min(MTD_TARGETS[provider] * factor, budget * 0.8);
    const existing = ctx.db.apiUsageCostSince(provider, new Date(calendar.monthStart).toISOString());
    const tolerance = MTD_TOLERANCE[provider];
    const spent = () =>
      existing +
      calls.reduce((sum, call) => (call.provider === provider && call.atMs >= calendar.monthStart ? sum + call.cost : sum), 0);
    const removable = () =>
      calls.filter(
        (call) =>
          call.provider === provider &&
          call.origin === "background" &&
          call.atMs >= calendar.monthStart &&
          call.atMs < todayStart
      );
    const maxRemovals = Math.floor(removable().length * 0.6);
    let removed = 0;
    while (spent() > target + tolerance && removed < maxRemovals) {
      const pool = removable();
      if (pool.length === 0) break;
      calls.splice(calls.indexOf(pool[Math.floor(rand() * pool.length)]), 1);
      removed += 1;
    }
    const range = provider === "relay" ? calendar.relay : provider === "gemini" ? calendar.gemini : null;
    let added = 0;
    let fallbacks = 0;
    const fallbackCap = provider === "gemini" ? 10 : 5;
    while (spent() < target - tolerance && added < MTD_ADD_CAP[provider]) {
      let at: number | null = null;
      if (provider === "claude") {
        at = monthTime((ms) => calendar.primaryAt(ms) === "claude");
      } else if (range) {
        at = windowTime(range);
        if (at === null && fallbacks < fallbackCap) {
          at = monthTime((ms) => calendar.primaryAt(ms) === "claude");
          fallbacks += 1;
        }
      }
      if (at === null) break;
      background(at, provider);
      added += 1;
    }
  }

  calls.sort((a, b) => a.atMs - b.atMs);
  for (const call of calls) {
    ctx.usage({
      at: agoOf(ctx, call.atMs),
      provider: call.provider,
      purpose: call.purpose,
      input: call.tokens.input,
      output: call.tokens.output,
      cacheRead: call.tokens.cacheRead,
      cacheWrite: call.tokens.cacheWrite,
      reasoning: call.tokens.reasoning,
      task: call.task,
      session: call.session,
      project: call.project,
      ok: call.ok,
    });
  }
  return ledger;
}

interface LogEvent {
  atMs: number;
  message: string;
}

const ENGINE_STEP = /^(Launched in Rex|CI auto-fix|Auto-retrying|Ad-hoc task in Rex|Pushed CI fix|Finished \(|Waiting for|Running in Rex|Queued)/;

function simulatorName(task: TaskRecord): string {
  return SIMULATORS.find((simulator) => simulator.udid === task.simulator_udid)?.name ?? "iPhone 17 Pro";
}

function repoPlatform(task: TaskRecord): { ios: boolean; key: string | null } {
  if (!task.repo_key) return { ios: false, key: null };
  try {
    const repo = repoByKey(task.repo_key);
    return { ios: repo.platform === "ios", key: repo.key };
  } catch {
    return { ios: false, key: task.repo_key };
  }
}

function labelSuffix(task: TaskRecord): string {
  if (!task.repo_key) return "";
  try {
    return repoByKey(task.repo_key).legacy ? "" : ` @${task.repo_key}`;
  } catch {
    return "";
  }
}

function progressPlan(task: TaskRecord, run: RunRecord): Array<[number, string]> {
  const { ios, key } = repoPlatform(task);
  const simulator = simulatorName(task);
  switch (run.kind) {
    case "fix_ci":
      return [];
    case "verify":
      return [
        [20, "Re-reading the diff without the QA notes"],
        [55, ios ? `Re-running the QA checks on ${simulator}` : "Re-running the test suite"],
        [90, "Writing verifier verdict"],
      ];
    case "interrogate":
      return [
        [25, "Listing failure modes for the changed code"],
        [70, "Probing edge cases against the diff"],
      ];
    case "followup":
      return [
        [20, "Applying maintainer follow-up"],
        [70, ios ? `Re-checking on ${simulator}` : "Re-running tests"],
      ];
    case "implement":
      return [
        [15, "Planning the fix from the reproduction"],
        [50, "Implementing the fix and adding tests"],
        [80, ios ? `Verifying the fix on ${simulator}` : "Running the test suite"],
      ];
    default:
      break;
  }
  if (task.kind === "pr") {
    if (ios) {
      return [
        [10, "Reviewing PR diff"],
        [30, `Building Sprout for ${simulator}`],
        [55, `Capturing before/after screenshots on ${simulator}`],
        [85, "Writing QA report"],
      ];
    }
    if (key === "fernleaf-web") {
      return [
        [10, "Reviewing PR diff"],
        [35, "Running pnpm build"],
        [60, "Running Playwright e2e"],
        [85, "Writing QA report"],
      ];
    }
    return [
      [10, "Reviewing PR diff"],
      [35, "Running go test -race ./..."],
      [60, "Running integration tests against Postgres"],
      [85, "Writing QA report"],
    ];
  }
  if (task.kind.startsWith("issue_")) {
    return ios
      ? [
          [15, "Reading the issue and locating the code path"],
          [40, `Building Sprout for ${simulator}`],
          [65, `Reproducing on ${simulator}`],
          [88, "Writing reproduction report"],
        ]
      : [
          [15, "Reading the issue and locating the code path"],
          [50, "Writing a failing test"],
          [85, "Writing reproduction report"],
        ];
  }
  if (task.kind === "local") {
    return [
      [15, "Reviewing branch diff"],
      [45, ios ? `Building Sprout for ${simulator}` : "Running tests"],
      [80, "Writing QA report"],
    ];
  }
  if (task.kind === "feature_eval") {
    return [
      [20, "Surveying the existing code"],
      [60, "Sketching implementation options"],
      [85, "Writing evaluation"],
    ];
  }
  return [];
}

function tabLabel(task: TaskRecord, run: RunRecord, current: boolean): string {
  if (current && task.rex_session_label) return task.rex_session_label.replace(/^⚠\s*/, "");
  const base = formatRexTabLabel(task.kind, task.number, false, task.branch_name, labelSuffix(task));
  if (run.kind === "verify") return `${base} · Verify`;
  if (run.kind === "interrogate") return `${base} · Interrogate`;
  if (run.kind === "eval_test") return `${base} · Test`;
  return base;
}

function failingJobs(task: TaskRecord): number {
  const checks = parseJson<CICheckItem[]>(task.ci_checks_json) ?? [];
  return Math.max(1, checks.filter((check) => check.conclusion === "FAILURE").length);
}

function screenDecision(scene: Scene, task: TaskRecord): string {
  if ((scene.runs.get(task.id) ?? []).length > 0) return "proceed";
  if (task.status === "needs_decision" || task.status === "security_blocked" || task.status === "close_recommended") {
    return task.status;
  }
  return "proceed";
}

function triageWords(task: TaskRecord): [string, string] {
  if (task.kind === "feature_eval") return ["feature", "evaluate_feature"];
  if (task.kind === "issue_question") return ["question", task.status === "needs_info" ? "needs_info" : "needs_decision"];
  if (task.kind === "issue_feature") return ["feature", "dispatch_repro"];
  return ["bug", "dispatch_repro"];
}

function attachmentCount(run: RunRecord): number {
  const request = parseJson<Record<string, unknown>>(run.request_json) ?? {};
  for (const key of ["attachments", "screenshots", "image_paths"]) {
    const value = request[key];
    if (Array.isArray(value)) return value.length;
  }
  return 0;
}

function completedStatus(run: RunRecord, task: TaskRecord, latest: boolean): string | null {
  const result = parseJson<RunResult>(run.result_json);
  let status: string | null = result?.status ?? (latest && task.status !== "archived" ? task.status : null);
  if (run.kind === "verify" && run.verdict === "FAIL" && status === "ready_to_merge") status = "needs_review";
  return status;
}

function workbenchTool(task: TaskRecord, run: RunRecord, engine: string, adhoc: boolean): string {
  if (adhoc) {
    return `dispatch_adhoc ${describeInput("dispatch_adhoc", { repo: task.repo_key ?? undefined, agent_cli: engine, title: task.title })}`;
  }
  const tool =
    run.kind === "fix_ci"
      ? "fix_pr_ci"
      : run.kind === "verify"
        ? "run_verify"
        : run.kind === "interrogate"
          ? "run_interrogate"
          : run.kind === "followup"
            ? "send_followup"
            : run.kind === "implement"
              ? "implement_issue"
              : run.kind === "eval_test"
                ? "test_evaluation"
                : "start_task";
  return `${tool} ${describeInput(tool, { task_id: task.id })}`;
}

function runEvents(scene: Scene, task: TaskRecord, runs: RunRecord[], index: number, add: (atMs: number, message: string) => void): void {
  const { ctx } = scene;
  const run = runs[index];
  const started = parseMs(run.started_at);
  if (started === null) return;
  const finished = parseMs(run.finished_at);
  const previous = index > 0 ? runs[index - 1] : null;
  const previousFinished = parseMs(previous?.finished_at);
  const requested = parseMs(run.created_at) ?? started - 20 * SECOND;
  const queuedAt = Math.min(started - 1500, Math.max(requested, (previousFinished ?? 0) + 1800));
  const engine = run.engine || task.engine || "claude";
  const latestRun = index === runs.length - 1;
  const current = latestRun && (run.status === "running" || task.status === "running" || task.status === "awaiting_input");
  const adhoc = task.kind === "local" && task.id.startsWith("local-adhoc-") && index === 0;
  const level = task.autonomy_level || "babysit";

  if (run.requested_by === "k9_agent") {
    add(queuedAt - 2600, `Workbench agent: ${workbenchTool(task, run, engine, adhoc)}`);
  }
  switch (run.kind) {
    case "verify":
      if (run.requested_by === "autonomy" && previous) {
        add(queuedAt - 900, `Auto-triggering independent verification for ${task.id} after ${previous.kind} run`);
      }
      add(queuedAt, `Queued independent verification for ${task.id} using ${engine}`);
      break;
    case "interrogate":
      if (run.requested_by === "autonomy" && previous) {
        add(
          queuedAt - 900,
          `Auto-triggering adversarial interrogation for ${task.id} after ${previous.kind} run (risk=medium)`
        );
      }
      add(queuedAt, `Queued adversarial interrogation for ${task.id} using ${engine}`);
      break;
    case "fix_ci": {
      const fixRuns = runs.filter((candidate) => candidate.kind === "fix_ci");
      const position = fixRuns.indexOf(run);
      const maxAttempts = task.ci_fix_max_attempts || 5;
      const attempt = Math.max(1, (task.ci_fix_attempt || fixRuns.length) - (fixRuns.length - 1 - position));
      const failing = failingJobs(task);
      if (attempt === 1 && run.requested_by === "autonomy") {
        add(queuedAt - 900, `Auto-babysit ${task.id}: tier=failing-checks -> dispatching fix_ci (level=${level})`);
      } else if (attempt > 1 && run.requested_by === "autonomy") {
        add(
          queuedAt - 900,
          `CI still failing for ${task.id} (${failing} job(s)); auto-starting fix round ${attempt}/${maxAttempts}...`
        );
      }
      add(
        queuedAt,
        `Queued CI fix round ${attempt}/${maxAttempts} for ${task.id} (${failing} failing job(s), engine=${engine})`
      );
      break;
    }
    case "followup":
      add(queuedAt, `Queued follow-up for ${task.id} (${attachmentCount(run)} attachment(s), engine=${engine})`);
      break;
    case "threads":
      if (run.requested_by === "autonomy") {
        add(
          queuedAt - 900,
          `Auto-babysit ${task.id}: tier=review-threads (${task.unresolved_threads_count || 1} unresolved) -> dispatching triage (level=${level})`
        );
      }
      add(queuedAt, `Queued review thread triage for ${task.id} (${task.unresolved_threads_count || 1} thread(s))`);
      break;
    case "implement":
      add(queuedAt, `Queued ${task.id} for implementation & PR preparation (${engine})`);
      break;
    case "eval_test":
      add(queuedAt, `Queued manual hands-on evaluation test for ${task.id} (${engine})`);
      break;
    default:
      if (previous && run.requested_by === "operator") {
        add(queuedAt, `Re-running ${task.id} with engine ${engine}`);
      }
      break;
  }

  const windowId =
    current && task.rex_window_id ? task.rex_window_id : rexId("window", `${task.id}:run-${run.id}`);
  const label = tabLabel(task, run, current);
  add(
    started,
    adhoc
      ? `Launched ad-hoc task ${task.id} in Rex tab "${label}" (${windowId}) using ${engine}`
      : `Launched ${task.id} in Rex tab "${label}" (${windowId}) using ${engine}`
  );

  const plan = progressPlan(task, run);
  if (run.status === "running" && current) {
    const reported = Math.min(
      ctx.now - 10 * SECOND,
      Math.max(started + MINUTE, parseMs(task.last_activity_at) ?? ctx.now - 90 * SECOND)
    );
    const percent = task.progress_percent ?? 0;
    const step = task.progress_step ?? "";
    const reportsProgress = step !== "" && !ENGINE_STEP.test(step);
    const steps = plan.filter(([pct]) => pct < percent);
    const span = Math.max(MINUTE, reported - started);
    steps.forEach(([pct, text], position) => {
      const fraction = (position + 1) / (steps.length + 1);
      add(started + 20 * SECOND + Math.floor(span * fraction * 0.9), `Progress ${task.id}: ${pct}% - ${text}`);
    });
    if (reportsProgress) add(reported, `Progress ${task.id}: ${percent}% - ${step}`);
    if (task.status === "awaiting_input") {
      const waiting = step.startsWith("Waiting for") ? step : "Waiting for confirmation prompt in Rex";
      add(Math.min(ctx.now - 5 * SECOND, reported + 25 * SECOND), `${task.id} awaiting input: ${waiting}`);
    }
    return;
  }

  if (finished === null || run.status !== "done") return;
  const span = Math.max(MINUTE, finished - started);
  plan.slice(1, 3).forEach(([pct, text]) => {
    add(started + 20 * SECOND + Math.floor(span * (pct / 100) * 0.92), `Progress ${task.id}: ${pct}% - ${text}`);
  });
  if (run.kind === "fix_ci") {
    const branch = task.head_ref_name || task.branch_name || `k9/pr-${task.number}`;
    add(finished - 5200, `Pushing 1 local fix commit(s) for ${task.id} to ${branch}...`);
    add(finished - 1800, `Pushed 1 local fix commit(s) for ${task.id}`);
  }
  const status = completedStatus(run, task, latestRun);
  if (status) add(finished, `Completed ${task.id} -> ${status}`);
}

function taskEvents(scene: Scene, ledger: Ledger, task: TaskRecord, add: (atMs: number, message: string) => void): void {
  const created = scene.created(task);
  if (task.kind === "pr") {
    if (task.author === DEMO_LOGIN) {
      add(created, `Tracking self-authored ${task.id} (display only)`);
    } else if (isDraftHold(task)) {
      add(created, `Placed ${task.id} on hold (Draft PR)`);
    } else {
      const decision = screenDecision(scene, task);
      const provider = ledger.screens.get(task.id)?.provider ?? "claude";
      add(created - 1500, `Screened ${task.id} -> ${decision} via ${provider}`);
      if (decision === "proceed") add(created, `Queued ${task.id} (${task.title})`);
    }
  } else if (isGithubIssue(task)) {
    if (task.existing_fix_ref) {
      add(created - 2400, `Detected existing fix candidate for ${task.id}: ${task.existing_fix_ref}`);
    }
    const [kindWord, action] = triageWords(task);
    const provider = ledger.triages.get(task.id)?.provider ?? "claude";
    add(created - 1200, `Triaged ${task.id} -> ${kindWord} / ${action} via ${provider}`);
    if (action === "dispatch_repro" || action === "evaluate_feature") add(created, `Queued ${task.id} (${task.kind})`);
    const brief = ledger.briefs.get(task.id);
    if (brief) add(brief.atMs + 700, "Summarized 1 issue(s) for the inspector");
  } else if (task.kind === "feature_eval") {
    add(created, `Created feature evaluation ${task.id}: ${task.title}`);
  } else if (task.kind === "local" && !task.id.startsWith("local-adhoc-")) {
    add(created, `Enqueued local branch ${task.branch_name || task.head_ref_name || task.id} as ${task.id}`);
  }

  const runs = scene.runs.get(task.id) ?? [];
  runs.forEach((_, index) => runEvents(scene, task, runs, index, add));

  const updated = scene.updated(task);
  if (task.auto_merge_method && task.status !== "archived") {
    const lastDone = runs.filter((run) => run.status === "done").pop();
    const armed = (parseMs(lastDone?.finished_at) ?? updated - 2 * MINUTE) + 47 * SECOND;
    add(Math.min(armed, updated), `Armed CI auto-merge for ${task.id} (${task.auto_merge_method})`);
  }
  if (task.status === "archived") {
    if (task.archive_reason === "merged_k9") {
      add(updated - 6200, `Merging PR #${task.number} via squash...`);
      add(updated, `Archived ${task.id}: ${task.summary ?? "Merged by K9"}`);
    } else if (task.archive_reason === "external_merged") {
      add(updated, `GC archived ${task.id} (MERGED)`);
    } else if (task.archive_reason === "closed_k9") {
      add(updated - 4100, `Closing ${task.kind === "pr" ? "pr" : "issue"} #${task.number} on GitHub...`);
      add(updated, `Archived ${task.id}: ${task.summary ?? "Closed by K9"}`);
    }
  }
}

function seedServerLog(scene: Scene, ledger: Ledger): void {
  const { ctx } = scene;
  const events: LogEvent[] = [];
  const add = (atMs: number, message: string) => {
    if (Number.isFinite(atMs)) events.push({ atMs, message });
  };
  for (const task of scene.tasks) {
    taskEvents(scene, ledger, task, add);
  }
  for (const [draftId, call] of ledger.drafts) {
    add(call.atMs + 900, `Regenerated draft #${draftId} via ${call.provider}`);
  }
  for (const [taskId, call] of ledger.summaries) {
    add(call.atMs + 1100, `Refreshed decision summary for ${taskId} via ${call.provider}`);
  }
  const ordered = events
    .filter((event) => event.atMs <= ctx.now - SECOND)
    .map((event, order) => ({ ...event, order }))
    .sort((a, b) => a.atMs - b.atMs || a.order - b.order);
  const recent = ordered.filter((event) => event.atMs >= ctx.now - 6 * HOUR);
  let chosen = recent.length >= 40 ? recent : ordered.slice(-40);
  if (chosen.length > 60) chosen = chosen.slice(-60);
  for (const event of chosen) {
    ctx.log(agoOf(ctx, event.atMs), event.message);
  }
}

const SPROUT_DOCUMENT = [
  "## What the product is",
  "",
  "Sprout is Fernleaf's plant care app for iPhone and iPad. People add the plants they own, group them by room, and Sprout tells them when to water, mist, feed and repot each one. It is offline first: plants, reminders, journal entries and photos live on the device in SwiftData and sync through `sprout-api` once the user signs in with Apple.",
  "",
  "- Tabs: **Garden** (plants grouped by room), **Today** (care due today and overdue), **Journal** (photo timeline and notes), **Settings**.",
  "- Plant Detail shows the care schedule, light and humidity needs, and the plant's photo history.",
  "- Watering reminders are the core feature. Most support email is about reminders that fire twice, fire late or never fire, usually after a DST change, a time zone change or a restore from backup.",
  "- Widgets show the next plants to water: Home Screen today, Lock Screen planned (sprout-ios PR #485).",
  "- Sprout Plus (StoreKit 2 auto-renewing subscription) unlocks unlimited plants, rooms and full-resolution photo history. Prices live in App Store Connect, not in code.",
  "- Users are hobbyists with 5 to 40 plants. Peak use is 18:00 to 22:00 local time, and about a third of users live outside Europe and North America, so time zone edge cases (UTC+13, UTC-10, half-hour offsets) matter.",
  "",
  "## Repositories and how they relate",
  "",
  "### `sprout-ios`",
  "",
  "- SwiftUI app, iOS 18+, built with Xcode 26. Targets: `Sprout`, `SproutWidgets` (WidgetKit extension), `SproutTests`, `SproutUITests`. Scheme `Sprout`.",
  "- Feature code lives in `Sprout/Features/{Home,Today,Reminders,PlantDetail,Photos,Journal,Settings,Rooms}`; app entry and dependency wiring in `Sprout/App`.",
  "- `SproutKit/` is a local Swift package shared by the app and the widget: models, SwiftData persistence, `PlantStore`, `ReminderScheduler`, `PhotoStore`, and `SyncClient`, the only code that talks to the API.",
  "- The widget reads plants from the App Group container `group.com.fernleaf.sprout` and never touches the network.",
  "",
  "### `sprout-api`",
  "",
  "- `sproutd`, a Go 1.24 service on Postgres 16. Entry point `cmd/sproutd`; packages `internal/plants`, `internal/reminders` (due-job scheduler), `internal/sync` (delta sync), `internal/push` (APNs) and `internal/auth` (Sign in with Apple, session tokens).",
  "- Runs on Fly.io: `sproutd-staging` deploys on every merge to `main`, `sproutd-prod` deploys from `api-v*` tags. Migrations in `migrations/` run before traffic switches.",
  "",
  "### Outside this project",
  "",
  "- Help center articles that describe app behaviour live in `fernleaf-web` (project Fernleaf Web) under `content/help/`. When a change alters sync, reminders, export or subscriptions, name the affected article in the PR description.",
  "",
  "## Cross-repository contracts",
  "",
  "### HTTP API",
  "",
  "- The app reads its base URL from the `SPROUT_API_BASE_URL` build setting in `Sprout/Config/{Debug,Release}.xcconfig`: `https://api.sprout.fernleaf.app` in Release, `https://api-staging.sprout.fernleaf.app` in Debug. The `SproutLocalAPI` scheme points at `http://localhost:8080`.",
  "- Every route is under `/v2`. The app calls `POST /v2/auth/apple`, `POST /v2/auth/refresh`, `DELETE /v2/auth/session`, `GET /v2/sync?since=<cursor>`, `POST /v2/sync`, `GET|PUT|DELETE /v2/plants/{id}`, `POST /v2/devices` and `DELETE /v2/devices/{token}`.",
  "- `GET /v2/plants/{id}/care-log` is planned (sprout-api PR #129); the app does not call it yet.",
  "- IDs are ULIDs with a type prefix (`plt_`, `rem_`, `usr_`, `jrn_`). The app mints them offline in `SproutKit/Sources/SproutKit/Model/ID.swift`; the server accepts client IDs and answers 409 on duplicates.",
  "- Sync conflicts: last writer wins per field by `updated_at` in UTC milliseconds, and deletes win over edits. Users read the same rules in `content/help/sync-conflicts.mdx` in `fernleaf-web`; keep both in step.",
  "",
  "### Reminders",
  "",
  "- A due date is a local wall-clock time plus an IANA zone (`due_local`, `tz`), never a UTC instant, so DST does not move it.",
  "- `ReminderScheduler` (Swift) and `internal/reminders` (Go) must compute the next due date the same way. Both test suites read `schedule-cases.json`, copied into `SproutKit/Tests/SproutKitTests/Fixtures/` and `internal/reminders/testdata/`. Change both copies in the same pair of PRs.",
  "- The server keeps one reminder job per `(plant_id, due_date)`; the app schedules one local notification per identifier `reminder.<plant_id>.<yyyy-MM-dd>`. Either side producing two for the same day is a bug.",
  "",
  "### Push",
  "",
  "- APNs token auth with topic `com.fernleaf.sprout`. `sproutd` reads `APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_KEY_P8`.",
  "- The app registers its token with `POST /v2/devices` after sign-in and must call `DELETE /v2/devices/{token}` on sign-out (open bug: sprout-api issue #127).",
  "- The widget extension does not receive push.",
  "",
  "### Ship order",
  "",
  "- Additive API changes reach production before the app build that uses them.",
  "- To remove or rename a field, first ship an app release that stops reading it, then raise `MIN_APP_BUILD` in the `sproutd` environment.",
  "",
  "## Conventions",
  "",
  "- Both repositories squash-merge into `main`. The PR title becomes the commit subject: imperative, sentence case, no trailing period.",
  "- Branch names: `fix/…`, `feature/…`, or a personal prefix such as `lena/…`.",
  "- Each repository has an `AGENTS.md` with its build, test and lint rules. The short version:",
  "  - `sprout-ios`: `make test` runs unit and UI tests on the iPhone 17 simulator, `make lint` runs SwiftLint in strict mode. The \"iOS CI\" workflow runs `Build`, `Unit Tests`, `UI Tests (iPhone 17)` and `SwiftLint`.",
  "  - `sprout-api`: `make test` (`go test -race ./...`), `make lint` (`golangci-lint run`), `make integration` (needs Docker for Postgres). CI runs `go test`, `golangci-lint` and `integration (postgres)`.",
  "- User-facing strings go through `Localizable.xcstrings`. English and German ship; German is maintained by volunteers, so leave new German entries empty instead of machine-translating them.",
  "- UI changes need before and after screenshots on iPhone, and on iPad when the layout differs (Garden and Plant Detail use a split view on iPad).",
  "- Every interactive control needs a VoiceOver label, and plant names must not truncate at Dynamic Type sizes up to AX3.",
  "- SwiftPM only, no CocoaPods. Kingfisher handles remote images. Patch-level Dependabot and Renovate PRs may merge once CI is green.",
  "- Never edit a merged migration in `sprout-api`; add a new numbered one.",
  "",
  "### Releases",
  "",
  "- iOS ships every second Thursday from `main`. Tagging `v<major>.<minor>.<patch>` runs `.github/workflows/release.yml`, which calls `fastlane release` to upload to TestFlight. Release engineering (`rkapoor`) promotes the build to the App Store after a 48-hour TestFlight soak.",
  "- Changes to `.github/workflows/release.yml`, `fastlane/` or signing settings need review from `rkapoor` and are never merged by automation.",
  "- The API deploys to staging on every merge and to production by tagging `api-v<yyyy.mm.dd>.<n>`. A rollback redeploys the previous tag.",
];

const FERNLEAF_WEB_DOCUMENT = [
  "## What the product is",
  "",
  "Fernleaf Web is the public website at `fernleaf.app`: the marketing pages for Sprout, the Sprout Plus pricing page, the press kit, and the Sprout help center at `fernleaf.app/help`. Visitors are people deciding whether to install Sprout and existing users looking up how a feature works. Sprout links to the help center from Settings > Help.",
  "",
  "## Repositories and how they relate",
  "",
  "- `fernleaf-web` is a Next.js 15 app (App Router, TypeScript, React 19) deployed on Vercel. It has no backend of its own.",
  "- `app/(marketing)/` holds the home, features, pricing and press pages. The root layout and the analytics snippet live in `app/layout.tsx`.",
  "- `app/help/[...slug]/page.tsx` renders the MDX articles in `content/help/*.mdx`; sidebar order comes from `content/help/_meta.json`.",
  "- `components/` holds shared UI (`Hero`, `PlantCarousel`, `PricingTable`). Images live in `public/` and always go through `next/image`.",
  "- `e2e/` holds the Playwright specs; `playwright.config.ts` runs Chromium and mobile Safari (WebKit with the iPhone 15 profile).",
  "- Help articles describe the Sprout app (project Sprout: `sprout-ios` and `sprout-api`). Shipped app versions link to articles by path, so never rename an article file without adding a redirect in `next.config.ts`.",
  "",
  "## Cross-repository contracts",
  "",
  "- Vercel builds a preview deployment for every PR and deploys production on merge to `main`. Environment variables are set in the Vercel project, never committed.",
  "- Analytics: Plausible only, loaded from `https://plausible.io/js/script.js` with `data-domain` from `NEXT_PUBLIC_PLAUSIBLE_DOMAIN`. No cookies and no other trackers; the privacy page promises this, so any change to analytics or third-party scripts is a maintainer decision.",
  "- Help search: Algolia DocSearch, index `fernleaf_help`, configured by `NEXT_PUBLIC_ALGOLIA_APP_ID` and `NEXT_PUBLIC_ALGOLIA_SEARCH_KEY`. The crawler runs nightly; nothing in the build pushes to Algolia.",
  "- App Store badges link to `NEXT_PUBLIC_APP_STORE_URL`. Pricing copy must match the Sprout Plus prices in App Store Connect; ask before changing numbers.",
  "- `content/help/sync-conflicts.mdx`, `content/help/reminders.mdx` and `content/help/export-care-log.mdx` restate app behaviour owned by `sprout-ios` and `sprout-api`. Update them when that behaviour changes.",
  "",
  "## Conventions",
  "",
  "- `pnpm` only: `pnpm dev`, `pnpm lint` (ESLint and `tsc --noEmit`), `pnpm build`, `pnpm test:e2e`. CI runs `build`, `lint` and `e2e (playwright)`.",
  "- Help articles need front matter `title`, `description`, `updated` (YYYY-MM-DD) and `appVersion`, the Sprout version the article was checked against.",
  "- Copy is US English, sentence case headings, second person, no exclamation marks.",
  "- Article screenshots are exported at 2x from the current Sprout release, stay under 300 KB, and live in `public/help/<article-slug>/`.",
  "- Layout must not shift on load: every image gets explicit `width` and `height`, or `fill` inside a sized parent. Check mobile Safari in the Playwright run.",
  "- First-time contributors are welcome on content and styling. Changes to `app/layout.tsx`, the headers in `next.config.ts`, or anything that loads a third-party script go to the maintainer first.",
];
