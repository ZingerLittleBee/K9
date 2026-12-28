import { join } from "node:path";
import type { CICheckItem, RunResult } from "../../core/types";
import {
  type AgyTranscript,
  type ClaudeTranscript,
  type DecisionSeed,
  type SeedContext,
  type TaskFields,
  hashHex,
  rexId,
  sha,
  stripAnsi,
} from "../context";
import { type AgyStep, agyScreen } from "../terminal";
import { REX_K9_SESSION, SIM_IPAD_PRO, SIM_IPHONE_17, SIM_IPHONE_17_PRO, SIM_IPHONE_AIR } from "../world";

const REPO = "sprout-ios";
const SLUG = "fernleaf/sprout-ios";
const BUNDLE_ID = "com.fernleaf.sprout";
const AGY_MODEL = "Gemini 4 Neon";
const UI_SEED = "-SproutUITestSeed garden-7";
const TODOS_SAVED =
  "Todos have been modified successfully. Ensure that you continue to use the todo list to track your progress. Please proceed with the current tasks if applicable";
const DRAFT_HOLD_REASON = "Draft PR (not yet Ready for Review); will auto-wake when ready.";
const SELF_TRACKING_SUMMARY = "Self-authored PR; tracking CI and conflicts only without automatic execution.";

type Result = RunResult & Record<string, unknown>;
type CheckState = "pass" | "fail" | "running" | "queued";
type TodoState = "done" | "active" | "pending";
type AgyTool = { name: string; args: Record<string, unknown> };

interface TestCase {
  name: string;
  seconds: number;
  failure?: string;
}

function short(value: string): string {
  return value.slice(0, 7);
}

function sessionUuid(label: string): string {
  const hex = hashHex(`agent-session:${label}`, 32);
  const variant = "89ab"[Number.parseInt(hex[16], 16) % 4];
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-${variant}${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
}

function patchIdFor(label: string): string {
  return hashHex(`patch-id:${label}`, 40);
}

function runPath(ctx: SeedContext, taskId: string, file: string): string {
  return join(ctx.runsDir, taskId, file);
}

function instruction(ctx: SeedContext, taskId: string): string {
  const resultPath = runPath(ctx, taskId, "result.json");
  return `Read ${runPath(ctx, taskId, "PROMPT.md")} carefully and complete every step. Leave the Rex session as it is: do not rename it or create new sessions, because other K9 tasks share it. When finished, atomically write your structured JSON result to ${resultPath}.tmp and rename it to ${resultPath}.`;
}

function numbered(lines: string[], start = 1): string {
  return lines.map((line, index) => `${String(start + index).padStart(6, " ")}\t${line}`).join("\n");
}

function derivedPath(ctx: SeedContext, udid: string): string {
  return join(ctx.home, "cache", `derived-sim-${udid}`);
}

function simBuild(ctx: SeedContext, udid: string): string {
  const cas = join(ctx.home, "cache", "xcode-cas");
  return `make sim-id SIMULATOR_UDID=${udid} SIM_DESTINATION="platform=iOS Simulator,id=${udid}" DERIVED="${derivedPath(ctx, udid)}" BUILD_FLAGS="COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH=${cas}"`;
}

function xcTest(ctx: SeedContext, udid: string, only: string[], extra = ""): string {
  const filters = only.map((name) => ` -only-testing:${name}`).join("");
  return `xcodebuild test -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath "${derivedPath(ctx, udid)}"${filters}${extra}`;
}

function pid(label: string): number {
  return 41000 + (Number.parseInt(hashHex(`pid:${label}`, 4), 16) % 24000);
}

function buildOutput(ctx: SeedContext, udid: string, label: string, seconds: number, cached: number): string {
  const derived = derivedPath(ctx, udid);
  return [
    `xcodebuild -scheme Sprout -configuration Debug -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath "${derived}" COMPILATION_CACHE_ENABLE_CACHING=YES build`,
    "Resolve Package Graph",
    "Resolved source packages:",
    "  Kingfisher: https://github.com/onevcat/Kingfisher.git @ 8.1.0",
    "  swift-collections: https://github.com/apple/swift-collections.git @ 1.2.1",
    `note: Using compilation cache (${cached} of ${cached + 11} compile tasks were cache hits)`,
    "CompileSwiftSources normal arm64 com.apple.xcode.tools.swift.compiler (in target 'SproutKit' from project 'SproutKit')",
    "CompileSwiftSources normal arm64 com.apple.xcode.tools.swift.compiler (in target 'Sprout' from project 'Sprout')",
    "Ld Sprout.app/Sprout normal (in target 'Sprout' from project 'Sprout')",
    "CodeSign Sprout.app (in target 'Sprout' from project 'Sprout')",
    `** BUILD SUCCEEDED ** [${seconds.toFixed(1)} sec]`,
    `xcrun simctl install ${udid} "${derived}/Build/Products/Debug-iphonesimulator/Sprout.app"`,
    `xcrun simctl launch ${udid} ${BUNDLE_ID}`,
    `${BUNDLE_ID}: ${pid(label)}`,
  ].join("\n");
}

function makeTestOutput(kit: number, app: number, kitSeconds: number, appSeconds: number): string {
  return [
    "Test Suite 'SproutKitTests.xctest' passed.",
    `\t Executed ${kit} tests, with 0 failures (0 unexpected) in ${kitSeconds.toFixed(3)} (${(kitSeconds + 0.283).toFixed(3)}) seconds`,
    "Test Suite 'SproutTests.xctest' passed.",
    `\t Executed ${app} tests, with 0 failures (0 unexpected) in ${appSeconds.toFixed(3)} (${(appSeconds + 0.076).toFixed(3)}) seconds`,
    "** TEST SUCCEEDED **",
  ].join("\n");
}

function testRun(target: string, suite: string, cases: TestCase[]): string {
  const lines = [`Test Suite '${suite}' started.`];
  let total = 0;
  let failures = 0;
  for (const test of cases) {
    total += test.seconds;
    if (test.failure) {
      failures += 1;
      lines.push(test.failure);
    }
    lines.push(
      `Test Case '-[${target}.${suite} ${test.name}]' ${test.failure ? "failed" : "passed"} (${test.seconds.toFixed(3)} seconds).`
    );
  }
  lines.push(`Test Suite '${suite}' ${failures ? "failed" : "passed"}.`);
  lines.push(
    `\t Executed ${cases.length} test${cases.length === 1 ? "" : "s"}, with ${failures} failure${failures === 1 ? "" : "s"} (${failures} unexpected) in ${total.toFixed(3)} (${(total + 0.512).toFixed(3)}) seconds`
  );
  lines.push(failures ? "** TEST FAILED **" : "** TEST SUCCEEDED **");
  return lines.join("\n");
}

function ciUrl(label: string): string {
  const run = 13400000000 + (Number.parseInt(hashHex(`ci-run:${label}`, 6), 16) % 90000000);
  return `https://github.com/${SLUG}/actions/runs/${run}`;
}

function iosChecks(label: string, states: Partial<Record<string, CheckState>> = {}): CICheckItem[] {
  const base = ciUrl(label);
  return ["Build", "Unit Tests", "UI Tests (iPhone 17)", "SwiftLint"].map((name, index) => {
    const state = states[name] ?? "pass";
    const job = 37700000000 + (Number.parseInt(hashHex(`ci-job:${label}:${name}`, 6), 16) % 90000000) + index;
    return {
      name,
      status: state === "running" ? "IN_PROGRESS" : state === "queued" ? "QUEUED" : "COMPLETED",
      conclusion: state === "pass" ? "SUCCESS" : state === "fail" ? "FAILURE" : null,
      url: `${base}/job/${job}`,
      workflow: "iOS CI",
      required: name === "Build" || name === "SwiftLint",
    };
  });
}

function ciJson(label: string, states: Partial<Record<string, CheckState>> = {}): string {
  return JSON.stringify(iosChecks(label, states));
}

function cleanSlop(ctx: SeedContext, files: number, at: string, baseRef = "origin/main"): string {
  return JSON.stringify({
    baseRef,
    scannedFiles: files,
    mustKillCount: 0,
    totalFindings: 0,
    passed: true,
    findings: [],
    scannedAt: ctx.iso(at),
  });
}

function rexFields(taskId: string, runId: number, label: string): TaskFields {
  return {
    rex_session_id: REX_K9_SESSION,
    rex_window_id: rexId("window", `${taskId}:run-${runId}`),
    rex_session_label: label,
  };
}

function todoInput(items: Array<[string, string, TodoState]>): Record<string, unknown> {
  return {
    todos: items.map(([content, activeForm, state]) => ({
      content,
      status: state === "done" ? "completed" : state === "active" ? "in_progress" : "pending",
      activeForm,
    })),
  };
}

function todos(t: ClaudeTranscript, items: Array<[string, string, TodoState]>, at: number): ClaudeTranscript {
  return t.tool("TodoWrite", todoInput(items), at, { output: TODOS_SAVED, after: 0.2 });
}

function progress(t: ClaudeTranscript, taskId: string, percent: number, step: string, at: number): ClaudeTranscript {
  return t.tool("Bash", { command: `k9 progress ${taskId} ${percent} "${step}"`, description: "Report progress to K9" }, at, {
    output: `Progress updated: ${taskId} ${percent}% (${step})`,
    after: 0.6,
  });
}

function writeResult(ctx: SeedContext, t: ClaudeTranscript, taskId: string, result: Result, at: number): ClaudeTranscript {
  const path = runPath(ctx, taskId, "result.json");
  return t.tool(
    "Bash",
    {
      command: `cat > ${path}.tmp <<'JSON'\n${JSON.stringify(result, null, 2)}\nJSON\nmv ${path}.tmp ${path}`,
      description: "Write result atomically",
    },
    at,
    { output: "", after: 0.3 }
  );
}

function qaPrompt(ctx: SeedContext, taskId: string, number: number, title: string, author: string, udid: string): string {
  return numbered([
    "# K9 PR Verification & Takeover Task",
    "",
    `You are verifying Pull Request #${number} for \`${SLUG}\` in an isolated worktree.`,
    "",
    `- **Title:** ${title}`,
    `- **Author:** ${author}`,
    `- **URL:** https://github.com/${SLUG}/pull/${number}`,
    `- **Worktree:** \`${ctx.worktree(REPO, taskId)}\``,
    `- **Dedicated Simulator UDID:** \`${udid}\``,
    `- **Run Artifact Directory:** \`${join(ctx.runsDir, taskId)}\``,
  ]);
}

function verifyPrompt(number: number): string {
  return `# K9 Independent Verification Task (Author != Verifier)\n\nYou are acting as an **independent verifier** with a fresh context for PR #${number} in \`${SLUG}\`. You did NOT author this change. Your sole job is to independently verify the real built artifact on Simulator and issue a strict, evidence-backed verdict: \`PASS\`, \`PASS+NOTES\`, or \`FAIL\`.`;
}

function screenshotCommand(ctx: SeedContext, udid: string, taskId: string, file: string): string {
  return `xcrun simctl io ${udid} screenshot ${runPath(ctx, taskId, file)}`;
}

function screenshotOutput(ctx: SeedContext, taskId: string, file: string): string {
  return `Detected file type 'PNG' from extension\nWrote screenshot to: ${runPath(ctx, taskId, file)}`;
}

function cmd(command: string, cwd: string, summary?: string): AgyTool {
  return { name: "run_command", args: { CommandLine: command, Cwd: cwd, ...(summary ? { toolSummary: summary } : {}) } };
}

function view(path: string, summary?: string): AgyTool {
  return { name: "view_file", args: { AbsolutePath: path, ...(summary ? { toolSummary: summary } : {}) } };
}

function grep(query: string, path: string): AgyTool {
  return { name: "grep_search", args: { Query: query, SearchPath: path, MatchPerLine: true } };
}

function writeTo(path: string, content: string, summary: string): AgyTool {
  return { name: "write_to_file", args: { TargetFile: path, CodeContent: content, Overwrite: true, toolSummary: summary } };
}

function agyResultWrite(ctx: SeedContext, t: AgyTranscript, taskId: string, cwd: string, result: Result, at: number, note: string): AgyTranscript {
  const path = runPath(ctx, taskId, "result.json");
  return t
    .respond(at, { content: note, tools: [writeTo(`${path}.tmp`, JSON.stringify(result, null, 2), "Write verification result")] })
    .result(at + 1, `Created file ${path}.tmp`)
    .respond(at + 4, { tools: [cmd(`mv ${path}.tmp ${path}`, cwd)] })
    .result(at + 5, "", { exitCode: 0 });
}

function finalAgyLog(ctx: SeedContext, taskId: string, cwd: string, steps: AgyStep[]): void {
  ctx.runFile(taskId, "rex-final.log", `${stripAnsi(agyScreen({ workspace: cwd, model: AGY_MODEL, steps })).trimEnd()}\n`);
}

function triage(at: string, why: string, headSha: string, base = "main"): DecisionSeed {
  return { at, phase: "triage", decision: "queued", why, evidence: `base=${base} sha=${short(headSha)}`, result: "queued" };
}

function setManual(at: string, taskId: string): DecisionSeed {
  return {
    at,
    phase: "autonomy",
    decision: "set-level:manual",
    why: "Maintainer updated per-task autonomy level",
    evidence: `task=${taskId}`,
    result: "manual",
  };
}

function started(
  at: string,
  runId: number,
  kind: "default" | "verify",
  requester: string,
  engine: string,
  tab: string,
  base = "main"
): DecisionSeed {
  return {
    at,
    phase: "start",
    decision: kind === "verify" ? "dispatch:pr-verify.md" : "dispatch:pr-qa.md",
    why: kind === "verify" ? `Independent verification (${engine})` : `Launched in Rex (${engine})`,
    evidence: `run=${runId}:${kind} by=${requester} engine=${engine} tab=${tab} base=origin/${base}`,
    result: "running",
  };
}

function completed(at: string, result: Result, shots: number): DecisionSeed {
  return {
    at,
    phase: "complete",
    decision: result.status,
    why: result.summary,
    evidence: `run=default kind=${result.kind} shots=${shots}`,
    result: result.status,
  };
}

function autoVerify(at: string, headSha: string): DecisionSeed {
  return {
    at,
    phase: "autonomy",
    decision: "auto-verify-after-qa",
    why: "Triggered independent verification after default run",
    evidence: `autonomy=babysit head=${short(headSha)}`,
    result: "queued",
  };
}

function queueVerifier(at: string, requester: string): DecisionSeed {
  return {
    at,
    phase: "verify",
    decision: "queue-verifier:agy",
    why: "independent verification requested (author=claude)",
    evidence: `reviewer=agy by=${requester}`,
    result: "queued",
  };
}

function verdict(at: string, value: string, summary: string, headSha: string, patchId: string): DecisionSeed {
  return {
    at,
    phase: "verify",
    decision: `verifier:${value}`,
    why: summary,
    evidence: `engine=agy head=${short(headSha)} patchId=${patchId.slice(0, 12)}`,
    result: value,
  };
}

function slopClean(at: string, files: number, baseRef = "origin/main"): DecisionSeed {
  return {
    at,
    phase: "quality-gate",
    decision: "comment-slop:clean",
    why: "Zero newly added comments or lint suppressions",
    evidence: `files=${files} base=${baseRef}`,
    result: "pass",
  };
}

function babysit(at: string, tier: string, reason: string, action: string): DecisionSeed {
  return { at, phase: "babysit", decision: tier, why: reason, evidence: `action=${action}`, result: tier };
}

function mergedDecision(ctx: SeedContext, at: string): DecisionSeed {
  return {
    at,
    phase: "merge",
    decision: "merged:squash",
    why: `Confirmed MERGED at ${ctx.iso(at).replace(/\.\d{3}Z$/, "Z")}`,
    evidence: "base=main mergeState=CLEAN",
    result: "MERGED",
  };
}

function logStamp(ms: number): string {
  const date = new Date(ms);
  const two = (value: number) => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${two(date.getMonth() + 1)}-${two(date.getDate())} ${two(date.getHours())}:${two(date.getMinutes())}:${two(date.getSeconds())}.${String(date.getMilliseconds()).padStart(3, "0")}`;
}

function executedLine(output: string): string {
  return (output.split("\n").find((line) => line.includes("Executed")) ?? "").trim();
}

const PR479_FILES = [
  "Sprout/App/DeepLinkRouter.swift",
  "Sprout/Features/Settings/AboutView.swift",
  "Sprout/Features/Settings/AppearanceSettingsView.swift",
  "Sprout/Features/Settings/BackupSettingsView.swift",
  "Sprout/Features/Settings/NotificationSettingsView.swift",
  "Sprout/Features/Settings/SettingsRoute.swift",
  "Sprout/Features/Settings/SettingsView.swift",
  "SproutTests/DeepLinkRouterTests.swift",
  "SproutUITests/SettingsNavigationUITests.swift",
];

const SETTINGS_UI_CASES: TestCase[] = [
  { name: "testOpenEachSettingsRow", seconds: 21.884 },
  { name: "testBackButtonReturnsToSettings", seconds: 9.412 },
  { name: "testSwipeBackFromNotificationsReturnsToSettings", seconds: 8.206 },
  { name: "testDeepLinkOpensNotifications", seconds: 7.951 },
  { name: "testDeepLinkOpensBackupWithSettingsBeneath", seconds: 8.117 },
  { name: "testAppearanceChangeAppliesWithoutPop", seconds: 10.338 },
];

function seedPr479(ctx: SeedContext): void {
  const id = "pr-479";
  const number = 479;
  const title = "Migrate settings screen to NavigationStack";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-479:head");
  const patchId = patchIdFor("sprout-ios:pr-479");
  const label = "PR #479";
  const qaSim = SIM_IPHONE_17;
  const ipad = SIM_IPAD_PRO;

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "ready_to_merge",
    simulator_udid: qaSim,
    summary:
      "Settings now pushes typed SettingsRoute values on a NavigationStack path instead of six NavigationLink(isActive:) flags; push, pop and sprout://settings deep links work on iPhone 17, and make test (165) plus the 6 new SettingsNavigationUITests pass.",
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      {
        name: "Diff review",
        passed: true,
        notes:
          "NavigationView and six NavigationLink(isActive:) bindings replaced by NavigationStack(path:) over SettingsRoute; presentationMode dismissals moved to @Environment(\\.dismiss)",
      },
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations in 216 files" },
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 244.6 s on iPhone 17" },
      { name: "make test", passed: true, notes: "165 tests, 0 failures, including 11 new DeepLinkRouterTests" },
      { name: "SettingsNavigationUITests", passed: true, notes: "6 tests, 0 failures on iPhone 17" },
      { name: "Full UI test suite (SproutUITests)", passed: true, notes: "39 tests, 0 failures on iPhone 17" },
      {
        name: "Settings push and pop on iPhone 17",
        passed: true,
        screenshot: "after-1.png",
        phase: "after",
        notes: "Every row pushes its screen and pops one level with both the Back button and the edge swipe",
      },
      {
        name: "Deep links",
        passed: true,
        notes:
          "sprout://settings/notifications and sprout://settings/backup open the sub-screen with Settings beneath it; the navigation log shows path [backup]",
      },
    ],
    screenshots: ["after-1.png"],
    screenshot_pairs: [],
    needs_physical_device: false,
    risk: "medium",
    decision_card: {
      verdict: "merge",
      risk_level: "medium",
      problem_solved:
        "Settings still used the deprecated NavigationView with one isActive flag per row, so a deep link into a sub-screen could open the wrong page or none at all.",
      solution_summary:
        "Settings pushes typed SettingsRoute values on a NavigationStack path, and DeepLinkRouter builds that path directly for sprout://settings/... links.",
      problem_and_impact:
        "Every Settings screen, plus the notification and widget actions that deep-link into Settings. No data or persistence changes.",
      scope_summary:
        "9 files, +391/-96: the Settings views, a new SettingsRoute enum, DeepLinkRouter, 11 router unit tests and 6 UI tests.",
      files_changed: PR479_FILES,
      verified_highlights: [
        "make test: 165 tests, 0 failures",
        "SettingsNavigationUITests 6/6 and the full UI suite 39/39 on iPhone 17",
        "sprout://settings/notifications opens Notifications with Settings beneath it",
      ],
      unverified_gaps: [
        "Not exercised on iPad, where RootView hosts Settings inside the split view's detail NavigationStack",
      ],
      review_caveats: ["Navigation rewrite of 487 changed lines; the iPad split view is the least covered path"],
    },
  };

  const ipadUiRun = testRun("SproutUITests", "SettingsNavigationUITests", [
    { name: "testOpenEachSettingsRow", seconds: 24.106 },
    { name: "testBackButtonReturnsToSettings", seconds: 10.274 },
    {
      name: "testSwipeBackFromNotificationsReturnsToSettings",
      seconds: 8.904,
      failure: `${cwd}/SproutUITests/SettingsNavigationUITests.swift:58: error: -[SproutUITests.SettingsNavigationUITests testSwipeBackFromNotificationsReturnsToSettings] : XCTAssertTrue failed - Settings navigation bar should be visible after swiping back from Notifications`,
    },
    { name: "testDeepLinkOpensNotifications", seconds: 8.633 },
    { name: "testDeepLinkOpensBackupWithSettingsBeneath", seconds: 8.871 },
    { name: "testAppearanceChangeAppliesWithoutPop", seconds: 11.52 },
  ]);

  const verifySummary =
    "FAIL on iPad: swiping back from Settings > Notifications pops two levels and lands on Garden (5 of 5 attempts) because SettingsView's new NavigationStack is nested inside RootView's detail stack. iPhone push, pop and deep links behave correctly.";

  const comment = [
    "Thanks for this, Priya. The typed SettingsRoute path reads much better than the isActive flags, and on iPhone everything checks out: push and pop through every row, the sprout://settings deep links, and the new SettingsNavigationUITests.",
    "",
    "One blocker on iPad: in the split view, swiping back from Settings > Notifications pops two levels and lands on Garden instead of the Settings list (5 of 5 attempts on the iPad Pro 13-inch simulator, iOS 27.2; `testSwipeBackFromNotificationsReturnsToSettings` fails there as well). On iPad, RootView pushes `AppRoute.settings` onto `router.detailPath`, and SettingsView now creates its own `NavigationStack(path:)`, so the two stacks are nested and the interactive pop goes to the outer one.",
    "",
    "Could SettingsView create its own NavigationStack only in the compact layout, and on iPad register `navigationDestination(for: SettingsRoute.self)` on the existing detail stack? Running SettingsNavigationUITests on an iPad destination too would catch this next time.",
  ].join("\n");

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "needs_review",
    verifier_verdict: "FAIL",
    simulator_udid: ipad,
    summary: verifySummary,
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      {
        name: "iPad: edge swipe back from Notifications",
        passed: false,
        screenshot: "verify-1.png",
        phase: "after",
        notes: "Lands on Garden instead of the Settings list in 5 of 5 attempts on iPad Pro 13-inch (M5), iOS 27.2",
      },
      {
        name: "SettingsNavigationUITests on iPad Pro 13-inch (M5)",
        passed: false,
        notes:
          "5 of 6 pass; testSwipeBackFromNotificationsReturnsToSettings fails because Garden is showing instead of Settings",
      },
      {
        name: "Full UI test suite on iPad",
        passed: false,
        notes: "39 tests, 1 failure: the same swipe-back test; nothing else regressed",
      },
      {
        name: "iPad: Back button from Notifications, Appearance and Backup & Sync",
        passed: true,
        notes: "The toolbar Back button returns to the Settings list each time",
      },
      { name: "Deep link sprout://settings/notifications on iPad", passed: true, notes: "Opens Notifications with Settings beneath it" },
      { name: "make test", passed: true, notes: "165 tests, 0 failures" },
    ],
    needs_physical_device: false,
    screenshots: ["verify-1.png"],
    screenshot_pairs: [],
    risk: "medium",
    draft_github_comment: comment,
    decision_card: {
      verdict: "needs_review",
      risk_level: "medium",
      problem_solved:
        "Settings still used the deprecated NavigationView with one isActive flag per row, so a deep link into a sub-screen could open the wrong page or none at all.",
      solution_summary:
        "Push, the Back button and deep links work on iPhone and iPad, but on iPad the interactive back swipe from a Settings sub-screen leaves Settings entirely.",
      problem_and_impact:
        "iPad users who swipe back from Notifications, Appearance or Backup & Sync land on Garden and lose their place in Settings. iPhone is unaffected.",
      scope_summary:
        "9 files, +391/-96: the Settings views, a new SettingsRoute enum, DeepLinkRouter, 11 router unit tests and 6 UI tests.",
      files_changed: PR479_FILES,
      verified_highlights: [
        "make test: 165 tests, 0 failures",
        "Deep link sprout://settings/notifications is correct on iPad",
        "The toolbar Back button pops one level on iPad",
      ],
      unverified_gaps: ["CI runs SettingsNavigationUITests only on iPhone 17, so the iPad layout has no automated coverage"],
      review_caveats: [
        "iPad: edge swipe back from Notifications pops to Garden (5/5, verify-1.png)",
        "The fix likely belongs in RootView's regular-width layout, which this PR does not touch",
      ],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number,
    title,
    author: "priya-n",
    status: "needs_review",
    created: "6h12m",
    updated: "3h52m",
    started: "4h19m",
    finished: "3h52m",
    lastActivity: "3h52m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-479",
      head_ref_name: "priya/settings-navigation-stack",
      base_branch: "main",
      simulator_udid: null,
      summary: verify.decision_card?.problem_solved,
      needs_device: 0,
      progress_percent: 100,
      progress_step: "Finished (needs_review)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciJson("pr-479:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "REVIEW_REQUIRED",
      unresolved_threads_count: 0,
      blocker_tier: "ready",
      autonomy_level: "manual",
      comment_slop_json: cleanSlop(ctx, 9, "3h52m"),
      verifier_verdict: "FAIL",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const qaStart = ctx.ms("6h5m");
  const t = ctx.claudeTranscript(sessionUuid(id), cwd, "6h5m");
  t.instruction(instruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 3, { output: qaPrompt(ctx, id, number, title, "priya-n", qaSim), after: 0.4 });
  todos(t, [
    ["Review the diff and the navigation model", "Reviewing the diff", "active"],
    ["Lint, build and run unit and UI tests", "Running lint, build and tests", "pending"],
    ["Exercise Settings and deep links on iPhone 17", "Exercising Settings on iPhone 17", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 7);
  progress(t, id, 10, "Reviewing diff", 9)
    .tool("Bash", { command: "git log --oneline origin/main..HEAD", description: "List the PR commits" }, 12, {
      output: [
        `${short(head)} Run SettingsNavigationUITests in the UI test plan`,
        `${short(sha("sprout-ios:pr-479:c3"))} Route sprout://settings links through SettingsRoute`,
        `${short(sha("sprout-ios:pr-479:c2"))} Replace presentationMode dismissals with dismiss`,
        `${short(sha("sprout-ios:pr-479:c1"))} Move Settings to NavigationStack with a SettingsRoute path`,
      ].join("\n"),
      after: 0.4,
    })
    .tool("Bash", { command: "git diff --stat origin/main...HEAD", description: "Summarize the diff" }, 16, {
      output: [
        " Sprout/App/DeepLinkRouter.swift                         |  58 ++++---",
        " Sprout/Features/Settings/AboutView.swift                |   9 +-",
        " Sprout/Features/Settings/AppearanceSettingsView.swift   |  12 +-",
        " Sprout/Features/Settings/BackupSettingsView.swift       |  14 +-",
        " Sprout/Features/Settings/NotificationSettingsView.swift |  21 ++-",
        " Sprout/Features/Settings/SettingsRoute.swift            |  34 +++++",
        " Sprout/Features/Settings/SettingsView.swift             | 121 ++++++------",
        " SproutTests/DeepLinkRouterTests.swift                   | 112 +++++++++++",
        " SproutUITests/SettingsNavigationUITests.swift           | 106 +++++++++++",
        " 9 files changed, 391 insertions(+), 96 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: join(cwd, "Sprout/Features/Settings/SettingsView.swift"), offset: 12, limit: 34 }, 22, {
      output: numbered(
        [
          "struct SettingsView: View {",
          "    @Environment(SettingsModel.self) private var model",
          "    @Bindable var router: DeepLinkRouter",
          "",
          "    var body: some View {",
          "        NavigationStack(path: $router.settingsPath) {",
          "            List {",
          "                Section {",
          "                    AccountRow(account: model.account)",
          "                }",
          "                Section {",
          "                    NavigationLink(value: SettingsRoute.notifications) {",
          "                        SettingsRow(\"Notifications\", systemImage: \"bell.badge\", detail: model.notificationsSummary)",
          "                    }",
          "                    NavigationLink(value: SettingsRoute.appearance) {",
          "                        SettingsRow(\"Appearance\", systemImage: \"circle.lefthalf.filled\", detail: model.appearance.title)",
          "                    }",
          "                    NavigationLink(value: SettingsRoute.rooms) {",
          "                        SettingsRow(\"Rooms\", systemImage: \"square.split.2x2\", detail: \"\\(model.roomCount)\")",
          "                    }",
          "                    NavigationLink(value: SettingsRoute.backup) {",
          "                        SettingsRow(\"Backup & Sync\", systemImage: \"icloud\", detail: model.backupSummary)",
          "                    }",
          "                }",
          "            }",
          "            .navigationTitle(\"Settings\")",
          "            .navigationDestination(for: SettingsRoute.self) { route in",
          "                route.destination",
          "            }",
          "        }",
          "    }",
          "}",
        ],
        12
      ),
      after: 0.3,
    })
    .tool("Grep", { pattern: "NavigationView|NavigationLink\\(isActive|presentationMode", path: join(cwd, "Sprout"), output_mode: "files_with_matches" }, 30, {
      output: "No files found",
      after: 0.4,
    })
    .tool("Read", { file_path: join(cwd, "Sprout/App/DeepLinkRouter.swift"), offset: 30, limit: 20 }, 34, {
      output: numbered(
        [
          "    func handle(_ url: URL) {",
          "        guard url.scheme == \"sprout\", let host = url.host() else { return }",
          "        switch host {",
          "        case \"settings\":",
          "            let route = url.pathComponents.dropFirst().first.flatMap(SettingsRoute.init(pathComponent:))",
          "            selection = .settings",
          "            settingsPath = route.map { [$0] } ?? []",
          "            logger.debug(\"DeepLinkRouter handled \\(url.absoluteString) -> selection=settings path=\\(self.settingsPath.map(\\.pathComponent))\")",
          "        case \"plant\":",
          "            guard let id = url.pathComponents.dropFirst().first else { return }",
          "            selection = .garden",
          "            detailPath = [.plant(id)]",
          "        default:",
          "            logger.error(\"Unhandled deep link \\(url.absoluteString)\")",
          "        }",
          "    }",
        ],
        30
      ),
      after: 0.3,
    })
    .thinking(
      "The migration is mechanical: each isActive flag became a SettingsRoute case and the router writes settingsPath instead of toggling flags. Risky parts: deep links that set the path before the view appears, and the dismiss changes in the sub-screens. Lint, build and run the unit and UI tests, then drive the flows on the iPhone 17 simulator.",
      42
    );
  todos(t, [
    ["Review the diff and the navigation model", "Reviewing the diff", "done"],
    ["Lint, build and run unit and UI tests", "Running lint, build and tests", "active"],
    ["Exercise Settings and deep links on iPhone 17", "Exercising Settings on iPhone 17", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 46);
  progress(t, id, 30, "Lint and simulator build", 48)
    .tool("Bash", { command: `make lint && ${simBuild(ctx, qaSim)}`, description: "Lint, then build and install", timeout: 900000 }, 51, {
      output: `swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 216 files.\n${buildOutput(ctx, qaSim, "pr-479:qa", 244.6, 1018)}`,
      after: 266,
    });
  progress(t, id, 45, "Unit and UI tests", 322)
    .tool("Bash", { command: "make test", description: "Run unit tests", timeout: 900000 }, 325, {
      output: makeTestOutput(127, 38, 6.402, 2.918),
      after: 92,
    })
    .tool("Bash", { command: xcTest(ctx, qaSim, ["SproutUITests/SettingsNavigationUITests"]), description: "Run the new Settings UI tests", timeout: 900000 }, 421, {
      output: testRun("SproutUITests", "SettingsNavigationUITests", SETTINGS_UI_CASES),
      after: 148,
    })
    .tool("Bash", { command: xcTest(ctx, qaSim, ["SproutUITests"]), description: "Run the full UI test suite", timeout: 1200000 }, 575, {
      output: [
        "Test Suite 'SproutUITests.xctest' passed.",
        "\t Executed 39 tests, with 0 failures (0 unexpected) in 902.716 (905.330) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 918,
    });
  todos(t, [
    ["Review the diff and the navigation model", "Reviewing the diff", "done"],
    ["Lint, build and run unit and UI tests", "Running lint, build and tests", "done"],
    ["Exercise Settings and deep links on iPhone 17", "Exercising Settings on iPhone 17", "active"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 1500);
  progress(t, id, 70, "Exercising Settings on iPhone 17", 1502)
    .tool(
      "Bash",
      {
        command: `xcrun simctl launch --terminate-running-process ${qaSim} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && xcrun simctl openurl ${qaSim} sprout://settings && sleep 2 && ${screenshotCommand(ctx, qaSim, id, "after-1.png")}`,
        description: "Open Settings and capture it",
      },
      1506,
      { output: `${BUNDLE_ID}: ${pid("pr-479:qa:launch")}\n${screenshotOutput(ctx, id, "after-1.png")}`, after: 7 }
    )
    .tool(
      "Bash",
      {
        command: `xcrun simctl openurl ${qaSim} sprout://settings/backup && sleep 2 && xcrun simctl spawn ${qaSim} log show --last 30s --style compact --predicate 'subsystem == "${BUNDLE_ID}" AND category == "navigation"'`,
        description: "Follow a Settings deep link and read the navigation log",
      },
      1520,
      {
        output: [
          "Timestamp               Ty Process[PID:TID]",
          `${logStamp(qaStart + 1521_200)} Db Sprout[${pid("pr-479:qa:launch")}:2c41a] [${BUNDLE_ID}:navigation] DeepLinkRouter handled sprout://settings/backup -> selection=settings path=["backup"]`,
          `${logStamp(qaStart + 1521_460)} Db Sprout[${pid("pr-479:qa:launch")}:2c41a] [${BUNDLE_ID}:navigation] SettingsView path [] -> ["backup"]`,
        ].join("\n"),
        after: 4,
      }
    )
    .thinking(
      "Deep links build the expected path and the screen shows Backup & Sync with Settings beneath it. Edge swipe and Back button on iPhone are covered by the UI tests. RootView's regular-width layout hosts Settings differently, and this run only has an iPhone simulator, so the iPad split view stays an unverified gap rather than a pass.",
      1540
    );
  todos(t, [
    ["Review the diff and the navigation model", "Reviewing the diff", "done"],
    ["Lint, build and run unit and UI tests", "Running lint, build and tests", "done"],
    ["Exercise Settings and deep links on iPhone 17", "Exercising Settings on iPhone 17", "done"],
    ["Write result.json", "Writing result.json", "active"],
  ], 1548);
  progress(t, id, 90, "Writing result", 1550);
  writeResult(ctx, t, id, qa, 1655).say(
    "PR #479 is ready to merge on iPhone: lint, 165 unit tests, the 6 new SettingsNavigationUITests and the full 39-test UI suite pass, and deep links into Settings build the right path. Medium risk because of the size of the navigation rewrite; the iPad split view was not exercised and is listed as a gap.",
    1668
  );

  const v = ctx.agyTranscript(sessionUuid(`${id}:verify`), cwd, "4h19m");
  const navBar = `idb ui describe-all --udid ${ipad} | jq -r '.[] | select(.type == "NavigationBar") | .AXLabel'`;
  v.instruction(instruction(ctx, id))
    .respond(5, { thinking: "Independent verification of PR #479. Read the prompt first.", tools: [view(runPath(ctx, id, "PROMPT.md"), "Read the verification prompt")] })
    .result(6, verifyPrompt(number))
    .respond(12, { tools: [cmd('k9 progress pr-479 10 "Independent diff review"', cwd)] })
    .result(13, "Progress updated: pr-479 10% (Independent diff review)", { exitCode: 0 })
    .respond(18, { tools: [cmd("git diff origin/main...HEAD --stat", cwd)] })
    .result(19, " 9 files changed, 391 insertions(+), 96 deletions(-)", { exitCode: 0 })
    .respond(26, {
      thinking: "SettingsView now owns a NavigationStack. The author tested on iPhone only. Check every place that hosts SettingsView.",
      tools: [grep("SettingsView(router:", join(cwd, "Sprout/App"))],
    })
    .result(
      27,
      "RootView.swift:23:                            case .settings: SettingsView(router: router)\nCompactRootView.swift:28:            Tab(\"Settings\", systemImage: \"gearshape\") { SettingsView(router: router) }"
    )
    .respond(33, { tools: [view(join(cwd, "Sprout/App/RootView.swift"), "Read the regular-width layout")] })
    .result(
      34,
      [
        "struct RootView: View {",
        "    @Environment(\\.horizontalSizeClass) private var sizeClass",
        "    @Bindable var router: DeepLinkRouter",
        "",
        "    var body: some View {",
        "        if sizeClass == .compact {",
        "            CompactRootView(router: router)",
        "        } else {",
        "            NavigationSplitView {",
        "                SidebarView(selection: $router.selection)",
        "            } detail: {",
        "                NavigationStack(path: $router.detailPath) {",
        "                    GardenView()",
        "                        .navigationDestination(for: AppRoute.self) { route in",
        "                            switch route {",
        "                            case .today: TodayView()",
        "                            case .journal: JournalView()",
        "                            case .room(let id): RoomView(roomID: id)",
        "                            case .plant(let id): PlantDetailView(plantID: id)",
        "                            case .settings: SettingsView(router: router)",
        "                            }",
        "                        }",
        "                }",
        "            }",
        "        }",
        "    }",
        "}",
      ].join("\n")
    )
    .respond(44, {
      thinking:
        "In regular width, Settings is pushed as AppRoute.settings onto the detail NavigationStack, and SettingsView now creates a second NavigationStack inside that destination. With nested stacks the interactive pop can be claimed by the outer one. This needs the iPad simulator, which is assigned to this run.",
      tools: [cmd('k9 progress pr-479 25 "Building for iPad Pro 13-inch (M5)"', cwd)],
    })
    .result(45, "Progress updated: pr-479 25% (Building for iPad Pro 13-inch (M5))", { exitCode: 0 })
    .respond(48, { tools: [cmd(simBuild(ctx, ipad), cwd, "Build and install on the iPad simulator")] })
    .result(322, buildOutput(ctx, ipad, "pr-479:verify", 271.4, 986), { exitCode: 0 })
    .respond(330, { tools: [cmd("make test", cwd, "Run unit tests")] })
    .result(421, makeTestOutput(127, 38, 6.611, 3.004), { exitCode: 0 })
    .respond(428, { tools: [cmd(xcTest(ctx, ipad, ["SproutUITests/SettingsNavigationUITests"]), cwd, "Run the new UI tests on iPad")] })
    .result(611, ipadUiRun, { exitCode: 65 })
    .respond(620, {
      thinking: "The swipe-back test fails on iPad only. Reproduce by hand to rule out flakiness.",
      tools: [cmd(`xcrun simctl launch --terminate-running-process ${ipad} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && xcrun simctl openurl ${ipad} sprout://settings/notifications && sleep 2 && ${navBar}`, cwd)],
    })
    .result(628, `${BUNDLE_ID}: ${pid("pr-479:verify:launch")}\nNotifications`, { exitCode: 0 })
    .respond(636, {
      tools: [cmd(`idb ui swipe --udid ${ipad} 4 700 640 700 --duration 0.3 && sleep 1 && ${navBar}`, cwd, "Edge swipe back from Notifications")],
    })
    .result(640, "Garden", { exitCode: 0 })
    .respond(648, {
      thinking: "One swipe from Notifications skipped the Settings list and landed on Garden. Repeat five times from a fresh deep link.",
      tools: [
        cmd(
          `for i in 1 2 3 4 5; do xcrun simctl openurl ${ipad} sprout://settings/notifications; sleep 2; idb ui swipe --udid ${ipad} 4 700 640 700 --duration 0.3; sleep 1; echo "run $i: $(${navBar})"; done`,
          cwd,
          "Repeat the swipe five times"
        ),
      ],
    })
    .result(676, "run 1: Garden\nrun 2: Garden\nrun 3: Garden\nrun 4: Garden\nrun 5: Garden", { exitCode: 0 })
    .respond(682, { tools: [cmd(screenshotCommand(ctx, ipad, id, "verify-1.png"), cwd, "Capture the screen after the swipe")] })
    .result(684, screenshotOutput(ctx, id, "verify-1.png"), { exitCode: 0 })
    .respond(690, {
      thinking: "Now the toolbar Back button, which should pop through the inner stack.",
      tools: [
        cmd(
          `for route in notifications appearance backup; do xcrun simctl openurl ${ipad} sprout://settings/$route; sleep 2; idb ui tap --udid ${ipad} 362 104; sleep 1; echo "$route: $(${navBar})"; done`,
          cwd,
          "Back button from three Settings screens"
        ),
      ],
    })
    .result(712, "notifications: Settings\nappearance: Settings\nbackup: Settings", { exitCode: 0 })
    .respond(722, {
      thinking: "Back button is fine; only the interactive pop escapes. Run the whole UI suite on iPad to see whether anything else regressed.",
      tools: [cmd(xcTest(ctx, ipad, ["SproutUITests"]), cwd, "Full UI suite on iPad")],
    })
    .result(
      1584,
      [
        "Test Case '-[SproutUITests.SettingsNavigationUITests testSwipeBackFromNotificationsReturnsToSettings]' failed (8.771 seconds).",
        "Test Suite 'SproutUITests.xctest' failed.",
        "\t Executed 39 tests, with 1 failure (1 unexpected) in 851.338 (853.902) seconds",
        "** TEST FAILED **",
      ].join("\n"),
      { exitCode: 65 }
    )
    .respond(1590, { tools: [cmd('k9 progress pr-479 90 "Writing verdict"', cwd)] })
    .result(1591, "Progress updated: pr-479 90% (Writing verdict)", { exitCode: 0 });
  agyResultWrite(ctx, v, id, cwd, verify, 1596, "Swipe-back regression reproduced 5/5 on iPad. Writing a FAIL verdict with a comment for the author.");
  v.respond(1608, { content: `Verdict FAIL. ${verifySummary}` });

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "6h11m",
    started: "6h5m",
    finished: "5h37m",
    headSha: head,
    result: qa,
    transcript: t,
  });
  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "operator",
    engine: "agy",
    created: "4h20m",
    started: "4h19m",
    finished: "3h52m",
    headSha: head,
    patchId,
    verdict: "FAIL",
    result: verify,
    request: { prior_status: "ready_to_merge", prior_summary: qa.decision_card?.problem_solved },
    transcript: v,
  });
  ctx.db.updateTask(id, rexFields(id, r2, label));

  ctx.screenshot(id, "verify-1.png", "ipad-home.png");
  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  const qaHistory = ctx.historyResult(id, r1, "default", qa);
  ctx.screenshot(id, "after-1.png", "settings.png", qaHistory);
  const verifyHistory = ctx.historyResult(id, r2, "verify", verify);
  ctx.screenshot(id, "verify-1.png", "ipad-home.png", verifyHistory);
  ctx.report(id);

  ctx.draft({ task: id, targetType: "pr", targetNumber: number, kind: "comment", body: comment, created: "3h52m" });

  ctx.decisions(id, [
    triage(
      "6h11m",
      "[claude] Replaces NavigationView and per-row isActive flags in Settings with a typed NavigationStack path; navigation-only change across 9 files, verify push, pop and deep links",
      head
    ),
    setManual("6h9m", id),
    started("6h5m", r1, "default", "system", "claude", label),
    completed("5h37m", qa, 1),
    queueVerifier("4h20m", "operator"),
    started("4h19m", r2, "verify", "operator", "agy", `${label} · Verify`),
    verdict("3h52m", "FAIL", verifySummary, head, patchId),
  ]);

  finalAgyLog(ctx, id, cwd, [
    { kind: "say", text: "Independent verification of PR #479 (Settings NavigationStack migration) on iPad Pro 13-inch (M5)." },
    { kind: "tool", title: "xcodebuild test -only-testing:SproutUITests/SettingsNavigationUITests", result: [executedLine(ipadUiRun), "** TEST FAILED **"], failed: true },
    { kind: "tool", title: "Edge swipe back from Notifications, 5 runs", result: ["run 1: Garden", "run 2: Garden", "run 3: Garden", "run 4: Garden", "run 5: Garden"], failed: true },
    { kind: "tool", title: "Back button from notifications, appearance, backup", result: ["notifications: Settings", "appearance: Settings", "backup: Settings"] },
    { kind: "tool", title: "xcodebuild test -only-testing:SproutUITests", result: ["Executed 39 tests, with 1 failure (1 unexpected) in 851.338 (853.902) seconds"], failed: true },
    { kind: "say", text: `Verdict FAIL. ${verifySummary}` },
  ]);
}

const PR478_FILES = [
  "Sprout/Features/Onboarding/OnboardingFlow.swift",
  "Sprout/Features/Reminders/NewReminderView.swift",
  "Sprout/Features/Reminders/NotificationsOffRow.swift",
  "Sprout/Resources/Localizable.xcstrings",
  "SproutKit/Sources/SproutKit/Notifications/NotificationAuthorizer.swift",
  "SproutKit/Tests/SproutKitTests/NotificationAuthorizerTests.swift",
  "SproutUITests/OnboardingUITests.swift",
];

const PR478_PROBLEM =
  "New users were asked for notification access on the third onboarding screen, before they had created a single reminder, so many declined and never received watering reminders.";

function seedPr478(ctx: SeedContext): void {
  const id = "pr-478";
  const number = 478;
  const title = "Ask for notification permission at the first reminder";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-478:head");
  const patchId = patchIdFor("sprout-ios:pr-478");
  const label = "PR #478";
  const udid = SIM_IPHONE_AIR;
  const app = `${derivedPath(ctx, udid)}/Build/Products/Debug-iphonesimulator/Sprout.app`;
  const qaStart = ctx.ms("11h37m");
  const day = logStamp(qaStart).slice(0, 10);
  const newReminder = `xcrun simctl openurl ${udid} sprout://plant/plt_01JF3Q8T2N/reminders/new`;
  const buttons = `idb ui describe-all --udid ${udid} | jq -r '.[] | select(.type == "Button") | .AXLabel'`;
  const texts = `idb ui describe-all --udid ${udid} | jq -r '.[] | select(.type == "StaticText") | .AXLabel'`;

  const card = {
    verdict: "merge_after_device_check" as const,
    risk_level: "low" as const,
    problem_solved: PR478_PROBLEM,
    solution_summary:
      "The permission request moves to the moment the first reminder is saved, and a Notifications are off row links to the app's Settings page if the user declines.",
    problem_and_impact:
      "Every new install and every reinstall. Existing users who already answered the prompt see no change.",
    scope_summary:
      "7 files, +268/-74: onboarding, the New Reminder sheet, a new NotificationAuthorizer in SproutKit, English and German strings, 7 unit tests and updated OnboardingUITests.",
    files_changed: PR478_FILES,
    review_caveats: [
      "Users who upgrade while still .notDetermined are asked at their next new reminder, not at launch",
    ],
  };

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "needs_device",
    simulator_udid: udid,
    summary:
      "Onboarding no longer asks for notification access; the system prompt now appears once, when the first reminder is saved, and declining keeps the reminder with a shortcut to Settings. Verified on iPhone Air; APNs delivery and Time Sensitive banners need a physical device.",
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      { name: "Fresh install onboarding", passed: true, notes: "OnboardingUITests.testOnboardingSkipsNotificationPage: Welcome, Rooms, Garden with no permission page" },
      {
        name: "Prompt on the first saved reminder",
        passed: true,
        screenshot: "after-1.png",
        phase: "after",
        notes: "Saving a 9:00 AM Water reminder for Monstera Deliciosa shows the system prompt over the New Reminder sheet",
      },
      { name: "Don't Allow path", passed: true, notes: "The reminder is saved and Garden shows the Notifications are off row" },
      { name: "Prompt shown once", passed: true, notes: "A second reminder after Don't Allow saves without prompting" },
      { name: "make test", passed: true, notes: "161 tests, 0 failures, including 7 new NotificationAuthorizerTests" },
      { name: "OnboardingUITests", passed: true, notes: "4 tests, 0 failures on iPhone Air" },
      {
        name: "Local presentation with simctl push",
        passed: true,
        notes: "A reminder payload with interruption-level time-sensitive is presented as a banner after Allow",
      },
      {
        name: "Remote push delivery and Time Sensitive banner",
        passed: false,
        notes:
          "Not verifiable in Simulator: APNs delivery and Time Sensitive breakthrough during a Focus need a provisioned device",
      },
    ],
    screenshots: ["after-1.png"],
    screenshot_pairs: [],
    needs_physical_device: true,
    risk: "low",
    decision_card: {
      ...card,
      verified_highlights: [
        "Fresh install shows no permission page in onboarding",
        "The prompt appears once, on the first saved reminder (after-1.png)",
        "make test 161/161 and OnboardingUITests 4/4",
      ],
      unverified_gaps: ["Remote push delivery and Time Sensitive banners on a physical device"],
    },
  };

  const verifySummary =
    "PASS+NOTES: on a fresh iPhone Air install onboarding skips the permission page, the prompt appears once on the first saved reminder, and Don't Allow keeps the reminder with the Settings shortcut. Push delivery on a physical device is still unverified.";

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "needs_device",
    verifier_verdict: "PASS+NOTES",
    simulator_udid: udid,
    summary: verifySummary,
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      { name: "Fresh install onboarding", passed: true, notes: "No notification page between Rooms and Garden" },
      {
        name: "Prompt on the first saved reminder",
        passed: true,
        screenshot: "verify-1.png",
        phase: "after",
        notes: "System prompt appears over the New Reminder sheet after Save",
      },
      { name: "No second prompt", passed: true, notes: "Second and third reminders save silently after Don't Allow" },
      { name: "NotificationAuthorizerTests", passed: true, notes: "7 tests, 0 failures" },
      { name: "Physical device delivery", passed: false, notes: "Needs a device; Simulator cannot receive APNs pushes" },
    ],
    needs_physical_device: true,
    screenshots: ["verify-1.png"],
    screenshot_pairs: [],
    risk: "low",
    decision_card: {
      ...card,
      verified_highlights: [
        "Independent fresh install: no permission page in onboarding",
        "Prompt appears exactly once (verify-1.png)",
        "NotificationAuthorizerTests 7/7",
      ],
      unverified_gaps: ["APNs delivery and Time Sensitive banners on a physical device"],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number,
    title,
    author: "mbrandt",
    status: "needs_device",
    created: "11h43m",
    updated: "11h6m",
    started: "11h24m",
    finished: "11h6m",
    lastActivity: "11h6m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-478",
      head_ref_name: "mbrandt/permission-at-first-reminder",
      base_branch: "main",
      simulator_udid: null,
      summary: PR478_PROBLEM,
      needs_device: 1,
      progress_percent: 100,
      progress_step: "Finished (needs_device)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciJson("pr-478:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "REVIEW_REQUIRED",
      unresolved_threads_count: 0,
      blocker_tier: "ready",
      comment_slop_json: cleanSlop(ctx, 7, "11h6m"),
      verifier_verdict: "PASS+NOTES",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const t = ctx.claudeTranscript(sessionUuid(id), cwd, "11h37m");
  t.instruction(instruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 3, { output: qaPrompt(ctx, id, number, title, "mbrandt", udid), after: 0.4 });
  todos(t, [
    ["Review the permission flow in the diff", "Reviewing the diff", "active"],
    ["Lint, build and run tests", "Running lint, build and tests", "pending"],
    ["Fresh install: first reminder, Allow and Don't Allow", "Checking the permission flow on iPhone Air", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 7);
  progress(t, id, 10, "Reviewing diff", 9)
    .tool("Bash", { command: "git log --oneline origin/main..HEAD && git diff --stat origin/main...HEAD | tail -1", description: "List commits and diff size" }, 12, {
      output: [
        `${short(head)} Show a Notifications are off row when permission is denied`,
        `${short(sha("sprout-ios:pr-478:c2"))} Request notification authorization when the first reminder is saved`,
        `${short(sha("sprout-ios:pr-478:c1"))} Remove the notification page from onboarding`,
        " 7 files changed, 268 insertions(+), 74 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: join(cwd, "SproutKit/Sources/SproutKit/Notifications/NotificationAuthorizer.swift") }, 18, {
      output: numbered([
        "import UserNotifications",
        "",
        "public actor NotificationAuthorizer {",
        "    private let center: UserNotificationCenterProtocol",
        "",
        "    public init(center: UserNotificationCenterProtocol = UNUserNotificationCenter.current()) {",
        "        self.center = center",
        "    }",
        "",
        "    public func authorizeIfNeeded() async -> UNAuthorizationStatus {",
        "        let status = await center.authorizationStatus()",
        "        guard status == .notDetermined else { return status }",
        "        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge, .timeSensitive])) ?? false",
        "        return granted ? .authorized : .denied",
        "    }",
        "}",
      ]),
      after: 0.3,
    })
    .tool("Read", { file_path: join(cwd, "Sprout/Features/Reminders/NewReminderView.swift"), offset: 58, limit: 14 }, 26, {
      output: numbered(
        [
          "    private func save() async {",
          "        let reminder = draft.makeReminder(for: plant)",
          "        do {",
          "            try store.add(reminder)",
          "        } catch {",
          "            saveError = error",
          "            return",
          "        }",
          "        let status = await authorizer.authorizeIfNeeded()",
          "        if status == .authorized || status == .provisional {",
          "            await scheduler.schedule(reminder)",
          "        }",
          "        dismiss()",
          "    }",
        ],
        58
      ),
      after: 0.3,
    })
    .thinking(
      "The reminder is persisted before asking, so Don't Allow cannot lose it, and the scheduler only runs once authorized. authorizeIfNeeded returns early unless .notDetermined, which keeps the prompt to a single appearance. Need to see it on a fresh install: the prompt over the sheet, the denied row, and that a second reminder does not prompt again.",
      36
    );
  todos(t, [
    ["Review the permission flow in the diff", "Reviewing the diff", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "active"],
    ["Fresh install: first reminder, Allow and Don't Allow", "Checking the permission flow on iPhone Air", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 40);
  progress(t, id, 30, "Lint and simulator build", 42)
    .tool("Bash", { command: `make lint && ${simBuild(ctx, udid)}`, description: "Lint, then build and install", timeout: 900000 }, 45, {
      output: `swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 214 files.\n${buildOutput(ctx, udid, "pr-478:qa", 229.8, 1004)}`,
      after: 251,
    });
  progress(t, id, 45, "Unit and UI tests", 300)
    .tool("Bash", { command: "make test", description: "Run unit tests", timeout: 900000 }, 303, {
      output: makeTestOutput(134, 27, 6.817, 2.233),
      after: 90,
    })
    .tool("Bash", { command: xcTest(ctx, udid, ["SproutUITests/OnboardingUITests"]), description: "Run the onboarding UI tests", timeout: 900000 }, 397, {
      output: testRun("SproutUITests", "OnboardingUITests", [
        { name: "testOnboardingSkipsNotificationPage", seconds: 14.203 },
        { name: "testOnboardingCreatesRooms", seconds: 19.551 },
        { name: "testFirstReminderRequestsNotificationPermission", seconds: 17.842 },
        { name: "testDeniedPermissionShowsNotificationsOffRow", seconds: 18.906 },
      ]),
      after: 96,
    });
  todos(t, [
    ["Review the permission flow in the diff", "Reviewing the diff", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "done"],
    ["Fresh install: first reminder, Allow and Don't Allow", "Checking the permission flow on iPhone Air", "active"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 498);
  progress(t, id, 60, "Fresh install on iPhone Air", 500)
    .tool(
      "Bash",
      {
        command: `xcrun simctl uninstall ${udid} ${BUNDLE_ID}; xcrun simctl install ${udid} "${app}" && xcrun simctl launch ${udid} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && ${newReminder} && sleep 2 && idb ui tap --udid ${udid} 372 96 && sleep 1 && ${screenshotCommand(ctx, udid, id, "after-1.png")} && ${buttons}`,
        description: "Fresh install, save the first reminder, capture the prompt",
      },
      503,
      {
        output: `${BUNDLE_ID}: ${pid("pr-478:qa:fresh")}\n${screenshotOutput(ctx, id, "after-1.png")}\nCancel\nSave\nDon’t Allow\nAllow`,
        after: 14,
      }
    )
    .tool(
      "Bash",
      {
        command: `idb ui tap --udid ${udid} 290 520 && cat > /tmp/pr-478-reminder.apns <<'JSON'\n{"Simulator Target Bundle":"${BUNDLE_ID}","aps":{"alert":{"title":"Water Monstera Deliciosa","body":"Last watered 7 days ago. About 500 ml."},"sound":"default","interruption-level":"time-sensitive"},"reminder_id":"reminder.plt_01JF3Q8T2N.${day}"}\nJSON\nxcrun simctl push ${udid} ${BUNDLE_ID} /tmp/pr-478-reminder.apns && sleep 2 && xcrun simctl spawn ${udid} log show --last 15s --style compact --predicate 'process == "SpringBoard" AND eventMessage CONTAINS "${BUNDLE_ID}"'`,
        description: "Allow, then push a reminder payload",
      },
      522,
      {
        output: [
          `Notification sent to '${BUNDLE_ID}'`,
          "Timestamp               Ty Process[PID:TID]",
          `${logStamp(qaStart + 526_310)} Df SpringBoard[${pid("springboard:air")}:1b7e] [com.apple.SpringBoard:Notifications] Presenting banner for request in ${BUNDLE_ID} interruptionLevel=timeSensitive`,
        ].join("\n"),
        after: 5,
      }
    )
    .tool(
      "Bash",
      {
        command: `xcrun simctl uninstall ${udid} ${BUNDLE_ID}; xcrun simctl install ${udid} "${app}" && xcrun simctl launch ${udid} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && ${newReminder} && sleep 2 && idb ui tap --udid ${udid} 372 96 && sleep 1 && idb ui tap --udid ${udid} 130 520 && sleep 1 && xcrun simctl openurl ${udid} sprout://garden && sleep 2 && ${texts} | grep -i -A1 -m1 'notifications are off'`,
        description: "Reinstall and take the Don't Allow path",
      },
      534,
      {
        output: `${BUNDLE_ID}: ${pid("pr-478:qa:denied")}\nNotifications are off\nTurn them on in Settings to get watering reminders.`,
        after: 18,
      }
    )
    .tool(
      "Bash",
      {
        command: `${newReminder} && sleep 2 && idb ui tap --udid ${udid} 372 96 && sleep 1 && ${buttons} | grep -c 'Allow' || true`,
        description: "Second reminder must not prompt again",
      },
      556,
      { output: "0", after: 5 }
    )
    .thinking(
      "Everything reachable in Simulator behaves: one prompt on the first save, the denied row, no repeat prompt, and a local time-sensitive banner after Allow. Real APNs delivery and Time Sensitive breakthrough during a Focus need a device, so the status is needs_device rather than ready_to_merge.",
      566
    );
  todos(t, [
    ["Review the permission flow in the diff", "Reviewing the diff", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "done"],
    ["Fresh install: first reminder, Allow and Don't Allow", "Checking the permission flow on iPhone Air", "done"],
    ["Write result.json", "Writing result.json", "active"],
  ], 572);
  progress(t, id, 90, "Writing result", 574);
  writeResult(ctx, t, id, qa, 640).say(
    "PR #478 needs a device check: on iPhone Air the prompt now appears once, when the first reminder is saved, Don't Allow keeps the reminder and shows the Notifications are off row, and make test (161) plus OnboardingUITests pass. Push delivery and Time Sensitive banners can only be confirmed on a physical device.",
    652
  );

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "11h42m",
    started: "11h37m",
    finished: "11h26m",
    headSha: head,
    result: qa,
    transcript: t,
  });
  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "11h26m",
    started: "11h24m",
    finished: "11h6m",
    headSha: head,
    patchId,
    verdict: "PASS+NOTES",
    result: verify,
    request: { prior_status: "needs_device", prior_summary: PR478_PROBLEM },
  });
  ctx.db.updateTask(id, rexFields(id, r2, label));

  ctx.screenshot(id, "verify-1.png", "notification-prompt.png");
  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  const qaHistory = ctx.historyResult(id, r1, "default", qa);
  ctx.screenshot(id, "after-1.png", "notification-prompt.png", qaHistory);
  const verifyHistory = ctx.historyResult(id, r2, "verify", verify);
  ctx.screenshot(id, "verify-1.png", "notification-prompt.png", verifyHistory);
  ctx.report(id);

  ctx.decisions(id, [
    triage(
      "11h42m",
      "[claude] Moves the notification permission request from onboarding to the first saved reminder; touches onboarding, reminders and SproutKit notifications, verify on a fresh install",
      head
    ),
    started("11h37m", r1, "default", "system", "claude", label),
    completed("11h26m", qa, 1),
    autoVerify("11h26m", head),
    queueVerifier("11h26m", "autonomy"),
    started("11h24m", r2, "verify", "autonomy", "agy", `${label} · Verify`),
    verdict("11h6m", "PASS+NOTES", verifySummary, head, patchId),
  ]);

  finalAgyLog(ctx, id, cwd, [
    { kind: "say", text: "Independent verification of PR #478 (notification permission at the first reminder) on iPhone Air." },
    { kind: "tool", title: "Fresh install, save the first reminder", detail: newReminder, result: ["Don’t Allow", "Allow"] },
    { kind: "tool", title: "Second reminder after Don't Allow", result: ["prompts: 0"] },
    { kind: "tool", title: "xcodebuild test -only-testing:SproutKitTests/NotificationAuthorizerTests", result: ["Executed 7 tests, with 0 failures (0 unexpected) in 0.412 (0.468) seconds"] },
    { kind: "say", text: `Verdict PASS+NOTES. ${verifySummary}` },
  ]);
}

function seedPr476(ctx: SeedContext): void {
  ctx.task({
    id: "pr-476",
    repo: REPO,
    kind: "pr",
    number: 476,
    title: "Refactor PlantStore to Swift Observation",
    author: "jmoreau",
    status: "tracking",
    created: "1d2h",
    updated: "14m",
    lastActivity: "14m",
    fields: {
      head_sha: sha("sprout-ios:pr-476:head"),
      summary: SELF_TRACKING_SUMMARY,
      head_ref_name: "jules/observation",
      base_branch: "main",
      ci_status: "pending",
      ci_checks_json: ciJson("pr-476:head", { "Unit Tests": "running", "UI Tests (iPhone 17)": "queued" }),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      review_decision: "REVIEW_REQUIRED",
      unresolved_threads_count: 0,
      blocker_tier: "merge-gate",
    },
  });
}

function seedPr474(ctx: SeedContext): void {
  ctx.task({
    id: "pr-474",
    repo: REPO,
    kind: "pr",
    number: 474,
    title: "WIP: Care journal timeline",
    author: "lenaf",
    status: "on_hold",
    created: "2d3h",
    updated: "3h26m",
    lastActivity: "3h26m",
    fields: {
      head_sha: sha("sprout-ios:pr-474:head"),
      summary: DRAFT_HOLD_REASON,
      hold_by: "ai",
      hold_reason: DRAFT_HOLD_REASON,
      hold_previous_status: null,
      hold_comment_count: 3,
      head_ref_name: "lena/journal-timeline",
      base_branch: "main",
      ci_status: "passing",
      ci_checks_json: ciJson("pr-474:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "DRAFT",
      review_decision: null,
      unresolved_threads_count: 0,
      blocker_tier: "merge-gate",
    },
  });
}

function seedPr473(ctx: SeedContext): void {
  const id = "pr-473";
  const summary =
    "[claude] Release workflow pipes an unpinned remote script to bash and prints the decoded signing certificate to the job log";
  const findings = [
    "`.github/workflows/release.yml` installs the signing helper with `curl -fsSL https://raw.githubusercontent.com/rkapoor-dev/ios-signing-kit/main/install.sh | bash` inside the job that holds `DIST_CERT_P12_BASE64` and `DIST_CERT_PASSWORD`; the script is unpinned and comes from a personal repository.",
    "The new `Decode distribution certificate` step runs under `set -x` and expands `$DIST_CERT_P12_BASE64` on the command line, so the shell trace writes the base64 certificate to the job log; GitHub log masking is unreliable for multi-line secrets.",
    "`fastlane/Fastfile` lane `import_dist_cert` runs `sh(\"security import dist-2027.p12 -k build.keychain -P #{ENV['DIST_CERT_PASSWORD']} -T /usr/bin/codesign\")`, and fastlane echoes `sh` commands, so the certificate password is printed in the lane output.",
  ];
  const files = [
    ".github/workflows/release.yml",
    "Sprout.xcodeproj/project.pbxproj",
    "fastlane/Fastfile",
    "fastlane/Matchfile",
  ];
  const comment =
    "Thanks for getting the 2027 certificate in ahead of the expiry. Before this can merge, could you pin the signing helper to a commit (or vendor install.sh into ci_scripts/), drop `set -x` from the decode step, and pass the certificate password to `security import` through an environment variable instead of the command line? As written, both the certificate and its password can end up in the Actions log.";

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 473,
    title: "Sign release builds with the 2027 distribution certificate",
    author: "rkapoor",
    status: "security_blocked",
    created: "20h14m",
    updated: "20h13m",
    finished: "20h13m",
    fields: {
      head_sha: sha("sprout-ios:pr-473:head"),
      summary,
      head_ref_name: "rk/dist-cert-2027",
      base_branch: "main",
      ci_status: "passing",
      ci_checks_json: ciJson("pr-473:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      review_decision: "REVIEW_REQUIRED",
      unresolved_threads_count: 0,
      blocker_tier: "ready",
    },
  });

  ctx.result(id, {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "security_blocked",
    summary,
    details_markdown: [
      "Decision: security_blocked",
      `\n## Security Findings\n${findings.map((finding) => `- ${finding}`).join("\n")}`,
      `\n## Changed Files (${files.length})\n${files.map((file) => `- ${file}`).join("\n")}`,
    ].join("\n"),
    draft_github_comment: comment,
  });
  ctx.report(id);
}

const PR471_FILES = [
  "Sprout/Features/Home/AddPlantView.swift",
  "Sprout/Features/PlantDetail/EditPlantView.swift",
  "Sprout/Features/Rooms/RoomPicker.swift",
  "SproutTests/RoomPickerTests.swift",
];

const PR472_FILES = [
  "Sprout/Features/Home/GardenModel.swift",
  "Sprout/Features/Home/GardenView.swift",
  "Sprout/Features/Home/RoomFilterBar.swift",
  "Sprout/Resources/Localizable.xcstrings",
  "SproutTests/GardenModelFilterTests.swift",
];

const PR471_PROBLEM =
  "Add Plant and Edit Plant each carried their own copy of the room list and its New Room field, so every room change had to be made twice and the planned Garden room filter would have needed a third copy.";

const PR472_PROBLEM =
  "Garden is one long list, so people with plants spread over several rooms had no way to see just the plants in one room.";

function seedPr471(ctx: SeedContext): void {
  const id = "pr-471";
  const number = 471;
  const title = "Extract RoomPicker into a reusable component";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-471:head");
  const patchId = patchIdFor("sprout-ios:pr-471");
  const label = "PR #471";
  const udid = SIM_IPHONE_AIR;
  const mainTree = "/tmp/pr-471-main";
  const tree = `idb ui describe-all --udid ${udid} | jq -S '[.[] | {type, AXLabel, AXValue}]'`;
  const dumpTrees = (prefix: string) =>
    `xcrun simctl launch --terminate-running-process ${udid} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && xcrun simctl openurl ${udid} sprout://plants/new && sleep 2 && ${tree} > /tmp/${prefix}-add.json && xcrun simctl openurl ${udid} sprout://plant/plt_01JF3Q8T2N/edit && sleep 2 && ${tree} > /tmp/${prefix}-edit.json && wc -l /tmp/${prefix}-add.json /tmp/${prefix}-edit.json`;

  const card = {
    risk_level: "low" as const,
    problem_solved: PR471_PROBLEM,
    solution_summary:
      "Extracts the list into a reusable RoomPicker view with its own tests; Add Plant and Edit Plant use it and look and behave exactly as before.",
    problem_and_impact:
      "No user-visible change. PR #472 stacks on this branch and builds its Garden room filter on the RoomOption list that RoomPicker introduces.",
    scope_summary: "4 files, +186/-142: new RoomPicker.swift and RoomPickerTests, call sites in AddPlantView and EditPlantView.",
    files_changed: PR471_FILES,
    unverified_gaps: [],
    review_caveats: [],
  };

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "ready_to_merge",
    simulator_udid: udid,
    summary:
      "RoomPicker is now one view shared by Add Plant and Edit Plant; both screens produce the same accessibility tree as main, and make test (159) plus AddPlantUITests and EditPlantUITests pass.",
    visual_change: false,
    visual_skip_reason:
      "Pure extraction with no intended UI change; verified by diffing the Add Plant and Edit Plant accessibility trees against main and running the UI tests for both screens.",
    checks: [
      {
        name: "Diff review",
        passed: true,
        notes:
          "Two copies of the room list (71 lines in AddPlantView, 68 in EditPlantView) replaced by RoomPicker(selection:rooms:); the New Room field moved with it unchanged",
      },
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations in 215 files" },
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 236.2 s on iPhone Air" },
      { name: "make test", passed: true, notes: "159 tests, 0 failures, including 5 new RoomPickerTests" },
      { name: "AddPlantUITests and EditPlantUITests", passed: true, notes: "9 tests, 0 failures" },
      {
        name: "Accessibility tree vs main",
        passed: true,
        notes: "Identical labels, values and order on Add Plant and Edit Plant (0 differences across 2 screens)",
      },
    ],
    screenshots: [],
    screenshot_pairs: [],
    needs_physical_device: false,
    risk: "low",
    decision_card: {
      ...card,
      verdict: "merge",
      verified_highlights: [
        "Accessibility trees identical to main on both screens",
        "make test 159/159",
        "AddPlantUITests and EditPlantUITests 9/9",
      ],
    },
  };

  const verifySummary =
    "PASS: Add Plant and Edit Plant show the same room list through RoomPicker, a room picked or created there round-trips through PlantStore, and make test (159) plus the Add and Edit Plant UI tests pass.";

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    simulator_udid: udid,
    summary: verifySummary,
    visual_change: false,
    visual_skip_reason: "Refactor with no visual change; verified through UI tests and a room selection round-trip on the Simulator.",
    checks: [
      { name: "make test", passed: true, notes: "159 tests, 0 failures" },
      { name: "AddPlantUITests and EditPlantUITests", passed: true, notes: "9 tests, 0 failures" },
      {
        name: "Room selection round-trip",
        passed: true,
        notes: "Moved Monstera Deliciosa from Living room to Office and back in Edit Plant; PlantStore persisted both changes across relaunch",
      },
      { name: "New Room from Add Plant", passed: true, notes: "Created Balcony in Add Plant; it appears in Edit Plant's picker" },
    ],
    needs_physical_device: false,
    screenshots: [],
    screenshot_pairs: [],
    risk: "low",
    decision_card: {
      ...card,
      verdict: "merge",
      verified_highlights: [
        "Room selection and New Room round-trip through PlantStore",
        "make test 159/159",
        "AddPlantUITests and EditPlantUITests 9/9",
      ],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number,
    title,
    author: "lenaf",
    status: "ready_to_merge",
    created: "9h6m",
    updated: "2h10m",
    started: "8h43m",
    finished: "8h27m",
    lastActivity: "8h27m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-471",
      head_ref_name: "lena/room-picker",
      base_branch: "main",
      simulator_udid: null,
      summary: PR471_PROBLEM,
      needs_device: 0,
      progress_percent: 100,
      progress_step: "Finished (ready_to_merge)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciJson("pr-471:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "CLEAN",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "APPROVED",
      unresolved_threads_count: 0,
      blocker_tier: "ready",
      parent_task_id: null,
      stack_id: "stack-471",
      stack_order: 1,
      stack_total: 2,
      comment_slop_json: cleanSlop(ctx, 4, "2h11m"),
      verifier_verdict: "PASS",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const t = ctx.claudeTranscript(sessionUuid(id), cwd, "9h1m");
  t.instruction(instruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 3, { output: qaPrompt(ctx, id, number, title, "lenaf", udid), after: 0.4 });
  todos(t, [
    ["Review the extraction for behavior changes", "Reviewing the diff", "active"],
    ["Lint, build and run tests", "Running lint, build and tests", "pending"],
    ["Compare Add/Edit Plant accessibility trees with main", "Comparing accessibility trees with main", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 7);
  progress(t, id, 10, "Reviewing diff", 9)
    .tool("Bash", { command: "git log --oneline origin/main..HEAD && git diff --stat origin/main...HEAD", description: "List commits and diff size" }, 12, {
      output: [
        `${short(head)} Add RoomPickerTests`,
        `${short(sha("sprout-ios:pr-471:c1"))} Extract RoomPicker from AddPlantView and EditPlantView`,
        " Sprout/Features/Home/AddPlantView.swift         | 79 ++---------",
        " Sprout/Features/PlantDetail/EditPlantView.swift | 74 ++--------",
        " Sprout/Features/Rooms/RoomPicker.swift          | 96 ++++++++++++",
        " SproutTests/RoomPickerTests.swift               | 79 ++++++++++",
        " 4 files changed, 186 insertions(+), 142 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: join(cwd, "Sprout/Features/Rooms/RoomPicker.swift"), limit: 30 }, 18, {
      output: numbered([
        "import SwiftUI",
        "import SproutKit",
        "",
        "struct RoomOption: Identifiable, Hashable {",
        "    let id: Room.ID",
        "    let name: String",
        "    let plantCount: Int",
        "}",
        "",
        "struct RoomPicker: View {",
        "    @Binding var selection: Room.ID?",
        "    let rooms: [RoomOption]",
        "    var onCreateRoom: (String) -> Room.ID",
        "",
        "    @State private var newRoomName = \"\"",
        "",
        "    var body: some View {",
        "        Section(\"Room\") {",
        "            Picker(\"Room\", selection: $selection) {",
        "                Text(\"None\").tag(Room.ID?.none)",
        "                ForEach(rooms) { room in",
        "                    Text(room.name).tag(Optional(room.id))",
        "                }",
        "            }",
        "            .pickerStyle(.inline)",
        "            .labelsHidden()",
        "            NewRoomField(name: $newRoomName) { selection = onCreateRoom($0) }",
        "        }",
        "    }",
        "}",
      ]),
      after: 0.3,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD -- Sprout/Features/PlantDetail/EditPlantView.swift | head -24", description: "Check the Edit Plant call site" }, 26, {
      output: [
        "@@ -48,74 +48,8 @@ struct EditPlantView: View {",
        "             TextField(\"Name\", text: $draft.name)",
        "             SpeciesField(species: $draft.species)",
        "         }",
        "-        Section(\"Room\") {",
        "-            Picker(\"Room\", selection: $draft.roomID) {",
        "-                Text(\"None\").tag(Room.ID?.none)",
        "-                ForEach(store.rooms) { room in",
        "-                    Text(room.name).tag(Optional(room.id))",
        "-                }",
        "-            }",
        "-            .pickerStyle(.inline)",
        "-            .labelsHidden()",
        "+        RoomPicker(selection: $draft.roomID, rooms: store.roomOptions) { name in",
        "+            store.createRoom(named: name).id",
        "+        }",
      ].join("\n"),
      after: 0.4,
    })
    .thinking(
      "Straight extraction: same Picker, same None tag, same NewRoomField, now fed by store.roomOptions. No intended visual change, so no screenshots. Evidence should be the tests plus a mechanical comparison of the Add and Edit Plant accessibility trees against a main build.",
      34
    );
  todos(t, [
    ["Review the extraction for behavior changes", "Reviewing the diff", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "active"],
    ["Compare Add/Edit Plant accessibility trees with main", "Comparing accessibility trees with main", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 38);
  progress(t, id, 30, "Lint and simulator build", 40)
    .tool("Bash", { command: `make lint && ${simBuild(ctx, udid)}`, description: "Lint, then build and install", timeout: 900000 }, 43, {
      output: `swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 215 files.\n${buildOutput(ctx, udid, "pr-471:qa", 236.2, 1011)}`,
      after: 254,
    });
  progress(t, id, 45, "Unit and UI tests", 302)
    .tool("Bash", { command: "make test", description: "Run unit tests", timeout: 900000 }, 305, {
      output: makeTestOutput(127, 32, 6.288, 2.517),
      after: 88,
    })
    .tool(
      "Bash",
      { command: xcTest(ctx, udid, ["SproutUITests/AddPlantUITests", "SproutUITests/EditPlantUITests"]), description: "Run the Add and Edit Plant UI tests", timeout: 900000 },
      398,
      {
        output: [
          "Test Suite 'AddPlantUITests' passed.",
          "\t Executed 5 tests, with 0 failures (0 unexpected) in 98.114 (98.640) seconds",
          "Test Suite 'EditPlantUITests' passed.",
          "\t Executed 4 tests, with 0 failures (0 unexpected) in 81.402 (81.877) seconds",
          "** TEST SUCCEEDED **",
        ].join("\n"),
        after: 187,
      }
    );
  todos(t, [
    ["Review the extraction for behavior changes", "Reviewing the diff", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "done"],
    ["Compare Add/Edit Plant accessibility trees with main", "Comparing accessibility trees with main", "active"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 590);
  progress(t, id, 65, "Accessibility tree vs main", 592)
    .tool("Bash", { command: dumpTrees("pr-471-head"), description: "Dump Add and Edit Plant trees on the PR build" }, 595, {
      output: `${BUNDLE_ID}: ${pid("pr-471:qa:head")}\n     212 /tmp/pr-471-head-add.json\n     236 /tmp/pr-471-head-edit.json\n     448 total`,
      after: 14,
    })
    .tool(
      "Bash",
      {
        command: `git worktree add --detach ${mainTree} origin/main && make -C ${mainTree} sim-id SIMULATOR_UDID=${udid} SIM_DESTINATION="platform=iOS Simulator,id=${udid}" DERIVED="${derivedPath(ctx, udid)}"`,
        description: "Build and install main for comparison",
        timeout: 900000,
      },
      612,
      { output: `Preparing worktree (detached HEAD ${short(sha("sprout-ios:pr-468:merge"))})\n${buildOutput(ctx, udid, "pr-471:qa:main", 248.9, 1066)}`, after: 262 }
    )
    .tool("Bash", { command: dumpTrees("pr-471-main"), description: "Dump the same trees on main" }, 878, {
      output: `${BUNDLE_ID}: ${pid("pr-471:qa:main")}\n     212 /tmp/pr-471-main-add.json\n     236 /tmp/pr-471-main-edit.json\n     448 total`,
      after: 14,
    })
    .tool(
      "Bash",
      {
        command: `diff /tmp/pr-471-main-add.json /tmp/pr-471-head-add.json && diff /tmp/pr-471-main-edit.json /tmp/pr-471-head-edit.json && echo identical; git worktree remove ${mainTree}`,
        description: "Compare the trees and clean up",
      },
      896,
      { output: "identical", after: 1.2 }
    );
  todos(t, [
    ["Review the extraction for behavior changes", "Reviewing the diff", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "done"],
    ["Compare Add/Edit Plant accessibility trees with main", "Comparing accessibility trees with main", "done"],
    ["Write result.json", "Writing result.json", "active"],
  ], 902);
  progress(t, id, 90, "Writing result", 904);
  writeResult(ctx, t, id, qa, 990).say(
    "PR #471 is ready to merge: RoomPicker is a clean extraction, the Add and Edit Plant accessibility trees match main exactly, and make test (159) plus the 9 Add/Edit Plant UI tests pass. Non-visual, so no screenshots.",
    1002
  );

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "9h5m",
    started: "9h1m",
    finished: "8h44m",
    headSha: head,
    result: qa,
    transcript: t,
  });
  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "8h44m",
    started: "8h43m",
    finished: "8h27m",
    headSha: head,
    patchId,
    verdict: "PASS",
    result: verify,
    request: { prior_status: "ready_to_merge", prior_summary: PR471_PROBLEM },
  });
  ctx.db.updateTask(id, rexFields(id, r2, label));

  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  ctx.historyResult(id, r1, "default", qa);
  ctx.historyResult(id, r2, "verify", verify);
  ctx.report(id);

  ctx.decisions(id, [
    triage("9h5m", "[claude] Extracts the duplicated room list from Add Plant and Edit Plant into RoomPicker; refactor with no intended UI change, base of a 2-PR stack", head),
    started("9h1m", r1, "default", "system", "claude", label),
    completed("8h44m", qa, 0),
    autoVerify("8h44m", head),
    queueVerifier("8h44m", "autonomy"),
    started("8h43m", r2, "verify", "autonomy", "agy", `${label} · Verify`),
    verdict("8h27m", "PASS", verifySummary, head, patchId),
    slopClean("2h11m", 4),
    babysit("2h10m", "ready", "PR #471 is ready", "ready"),
  ]);

  finalAgyLog(ctx, id, cwd, [
    { kind: "say", text: "Independent verification of PR #471 (RoomPicker extraction)." },
    { kind: "tool", title: "make test", result: ["Executed 159 tests, with 0 failures", "** TEST SUCCEEDED **"] },
    { kind: "tool", title: "xcodebuild test -only-testing:SproutUITests/AddPlantUITests -only-testing:SproutUITests/EditPlantUITests", result: ["Executed 9 tests, with 0 failures (0 unexpected) in 177.906 (178.517) seconds"] },
    { kind: "tool", title: "Room round-trip: Living room -> Office -> Living room", result: ["Office", "Living room"] },
    { kind: "say", text: `Verdict PASS. ${verifySummary}` },
  ]);
}

function seedPr472(ctx: SeedContext): void {
  const id = "pr-472";
  const number = 472;
  const title = "Filter the home screen by room";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-472:head");
  const patchId = patchIdFor("sprout-ios:pr-472");
  const label = "PR #472";
  const base = "lena/room-picker";
  const baseRef = `origin/${base}`;
  const udid = SIM_IPHONE_17;
  const baseTree = "/tmp/pr-472-base";
  const texts = `idb ui describe-all --udid ${udid} | jq -r '.[] | select(.type == "StaticText") | .AXLabel'`;
  const selectedChip = `idb ui describe-all --udid ${udid} | jq -r '.[] | select(.type == "Button" and ((.traits // []) | index("selected"))) | .AXLabel'`;
  const tapChip = (chip: string) =>
    `idb ui tap --udid ${udid} $(idb ui describe-all --udid ${udid} | jq -r --arg c "${chip}," '.[] | select(.AXLabel | startswith($c)) | "\\(.frame.x + 20) \\(.frame.y + 12)"' | head -1)`;

  const qaCard = {
    risk_level: "low" as const,
    problem_solved: PR472_PROBLEM,
    solution_summary:
      "Adds room chips above the Garden list; picking one filters the plants and the This Week section, and the choice is remembered between launches.",
    problem_and_impact:
      "Everyone with plants in two or more rooms. Garden looks the same as before until a chip other than All is picked.",
    scope_summary:
      "5 files, +254/-38 on top of PR #471: filtering in GardenModel, a new RoomFilterBar, GardenView wiring, English and German strings and 8 unit tests.",
    files_changed: PR472_FILES,
  };

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "ready_to_merge",
    simulator_udid: udid,
    summary:
      "Garden now has room chips that filter the plant list and the This Week section; the choice survives relaunch, chips wrap at AX3 and read as \"Office, 2 plants, selected\" in VoiceOver, and make test (167) passes.",
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      { name: "Garden on lena/room-picker", passed: true, screenshot: "before-1.png", phase: "before", notes: "Base build lists all 7 plants with no room chips" },
      {
        name: "Room chips filter Garden",
        passed: true,
        screenshot: "after-1.png",
        phase: "after",
        notes: "Office shows Fiddle Leaf Fig and Bird of Paradise (2 of 7), and This Week lists only Office tasks",
      },
      { name: "Selection persists", passed: true, notes: "@AppStorage(\"garden.roomFilter\") restores Office after terminate and relaunch" },
      { name: "Dynamic Type AX3", passed: true, notes: "Chips wrap onto three rows with no truncation" },
      { name: "VoiceOver labels", passed: true, notes: "\"Office, 2 plants, selected\"; All reads as \"All rooms, 7 plants\"" },
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations in 217 files" },
      { name: "make test", passed: true, notes: "167 tests, 0 failures, including 8 new GardenModelFilterTests" },
      { name: "GardenUITests", passed: true, notes: "7 tests, 0 failures" },
    ],
    screenshots: ["before-1.png", "after-1.png"],
    screenshot_pairs: [{ before: "before-1.png", after: "after-1.png", label: "Garden without and with the Office filter" }],
    needs_physical_device: false,
    risk: "low",
    decision_card: {
      ...qaCard,
      verdict: "merge",
      verified_highlights: [
        "Office chip shows 2 of 7 plants and filters This Week (after-1.png)",
        "Selection survives relaunch",
        "make test 167/167, GardenUITests 7/7",
      ],
      unverified_gaps: ["iPad split view layout of the chip row"],
      review_caveats: ["Stacked on PR #471 (lena/room-picker); merge that first"],
    },
  };

  const verifySummary =
    "PASS+NOTES: the room chips filter Garden correctly and the selection survives relaunch, but a plant with no room disappears under every chip except All and there is no Unassigned chip to reach it; needs a product call before merge.";

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "needs_review",
    verifier_verdict: "PASS+NOTES",
    simulator_udid: udid,
    summary: verifySummary,
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      { name: "Office chip", passed: true, screenshot: "verify-1.png", phase: "after", notes: "2 plants in Office: Fiddle Leaf Fig and Bird of Paradise" },
      { name: "Relaunch keeps the filter", passed: true, notes: "Office is still selected after terminate and relaunch" },
      {
        name: "Plants without a room",
        passed: false,
        notes: "After clearing Golden Pothos's room it only appears under All; no Unassigned chip, and room chip counts no longer add up to All",
      },
      { name: "make test", passed: true, notes: "167 tests, 0 failures" },
    ],
    needs_physical_device: false,
    screenshots: ["verify-1.png"],
    screenshot_pairs: [],
    risk: "low",
    decision_card: {
      ...qaCard,
      verdict: "needs_review",
      verified_highlights: [
        "Room chips filter the list and This Week (verify-1.png)",
        "Filter persists across relaunch",
        "make test 167/167",
      ],
      unverified_gaps: ["iPad split view: chip row in the detail column not checked"],
      review_caveats: [
        "Plants without a room vanish under every room chip; decide between an Unassigned chip and listing them only under All",
        "Stacked on PR #471 (lena/room-picker); merge that first",
      ],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number,
    title,
    author: "lenaf",
    status: "needs_review",
    created: "8h51m",
    updated: "2h9m",
    started: "8h30m",
    finished: "8h22m",
    lastActivity: "8h22m",
    baseBranch: base,
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-472",
      head_ref_name: "lena/home-room-filter",
      base_branch: base,
      simulator_udid: null,
      summary: PR472_PROBLEM,
      needs_device: 0,
      progress_percent: 100,
      progress_step: "Finished (needs_review)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciJson("pr-472:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "CHANGES_REQUESTED",
      unresolved_threads_count: 0,
      blocker_tier: "merge-gate",
      parent_task_id: "pr-471",
      stack_id: "stack-471",
      stack_order: 2,
      stack_total: 2,
      comment_slop_json: cleanSlop(ctx, 5, "8h22m", baseRef),
      verifier_verdict: "PASS+NOTES",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const t = ctx.claudeTranscript(sessionUuid(id), cwd, "8h47m");
  t.instruction(instruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 3, { output: qaPrompt(ctx, id, number, title, "lenaf", udid), after: 0.4 });
  todos(t, [
    ["Review the filter model and chip bar", "Reviewing the diff", "active"],
    ["Capture Garden on the base branch", "Capturing Garden on lena/room-picker", "pending"],
    ["Lint, build and run tests", "Running lint, build and tests", "pending"],
    ["Exercise chips, persistence and accessibility", "Exercising the room chips", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 7);
  progress(t, id, 10, "Reviewing diff", 9)
    .tool("Bash", { command: `git log --oneline ${baseRef}..HEAD && git diff --stat ${baseRef}...HEAD | tail -1`, description: "List commits on top of the stack base" }, 12, {
      output: [
        `${short(head)} Add German strings for the room filter`,
        `${short(sha("sprout-ios:pr-472:c2"))} Persist the selected room with AppStorage`,
        `${short(sha("sprout-ios:pr-472:c1"))} Filter Garden by room with a chip bar`,
        " 5 files changed, 254 insertions(+), 38 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: join(cwd, "Sprout/Features/Home/GardenModel.swift"), offset: 40, limit: 18 }, 18, {
      output: numbered(
        [
          "    var selectedRoomID: Room.ID? {",
          "        didSet { storedRoomFilter = selectedRoomID?.uuidString ?? \"\" }",
          "    }",
          "",
          "    var visiblePlants: [Plant] {",
          "        guard let selectedRoomID else { return plants }",
          "        return plants.filter { $0.room?.id == selectedRoomID }",
          "    }",
          "",
          "    var thisWeek: [CareTask] {",
          "        let ids = Set(visiblePlants.map(\\.id))",
          "        return schedule.upcoming(within: .days(7)).filter { ids.contains($0.plantID) }",
          "    }",
          "",
          "    var roomOptions: [RoomOption] {",
          "        rooms.map { RoomOption(id: $0.id, name: $0.name, plantCount: plants.count { p in p.room?.id == $0.id }) }",
          "    }",
        ],
        40
      ),
      after: 0.3,
    })
    .tool("Read", { file_path: join(cwd, "Sprout/Features/Home/RoomFilterBar.swift"), offset: 22, limit: 10 }, 26, {
      output: numbered(
        [
          "            ChipButton(isSelected: room.id == selection) {",
          "                selection = room.id",
          "            } label: {",
          "                Text(room.name)",
          "                Text(\"\\(room.plantCount)\").foregroundStyle(.secondary)",
          "            }",
          "            .accessibilityLabel(Text(\"\\(room.name), \\(room.plantCount) plants\"))",
          "            .accessibilityAddTraits(room.id == selection ? .isSelected : [])",
        ],
        22
      ),
      after: 0.3,
    })
    .thinking(
      "Filtering lives in GardenModel and This Week reuses the visible plant IDs, so both sections stay consistent. The chip bar sets accessibility labels and the selected trait. Visual change: capture Garden on the stack base (lena/room-picker) as before-1, then the same screen with a room selected as after-1.",
      34
    );
  todos(t, [
    ["Review the filter model and chip bar", "Reviewing the diff", "done"],
    ["Capture Garden on the base branch", "Capturing Garden on lena/room-picker", "active"],
    ["Lint, build and run tests", "Running lint, build and tests", "pending"],
    ["Exercise chips, persistence and accessibility", "Exercising the room chips", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 38);
  progress(t, id, 20, "Capturing Garden on the base branch", 40)
    .tool(
      "Bash",
      {
        command: `git worktree add --detach ${baseTree} ${baseRef} && make -C ${baseTree} sim-id SIMULATOR_UDID=${udid} SIM_DESTINATION="platform=iOS Simulator,id=${udid}" DERIVED="${derivedPath(ctx, udid)}"`,
        description: "Build and install the stack base",
        timeout: 900000,
      },
      43,
      { output: `Preparing worktree (detached HEAD ${short(sha("sprout-ios:pr-471:head"))})\n${buildOutput(ctx, udid, "pr-472:qa:base", 241.7, 1002)}`, after: 255 }
    )
    .tool(
      "Bash",
      {
        command: `xcrun simctl launch --terminate-running-process ${udid} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && ${screenshotCommand(ctx, udid, id, "before-1.png")} && git worktree remove ${baseTree}`,
        description: "Capture Garden on the base build",
      },
      300,
      { output: `${BUNDLE_ID}: ${pid("pr-472:qa:base")}\n${screenshotOutput(ctx, id, "before-1.png")}`, after: 6 }
    );
  todos(t, [
    ["Review the filter model and chip bar", "Reviewing the diff", "done"],
    ["Capture Garden on the base branch", "Capturing Garden on lena/room-picker", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "active"],
    ["Exercise chips, persistence and accessibility", "Exercising the room chips", "pending"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 308);
  progress(t, id, 40, "Lint and PR build", 310)
    .tool("Bash", { command: `make lint && ${simBuild(ctx, udid)}`, description: "Lint, then build and install the PR", timeout: 900000 }, 313, {
      output: `swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 217 files.\n${buildOutput(ctx, udid, "pr-472:qa", 226.4, 1019)}`,
      after: 244,
    });
  progress(t, id, 55, "Unit and UI tests", 560)
    .tool("Bash", { command: "make test", description: "Run unit tests", timeout: 900000 }, 563, {
      output: makeTestOutput(127, 40, 6.354, 3.102),
      after: 91,
    })
    .tool("Bash", { command: xcTest(ctx, udid, ["SproutUITests/GardenUITests"]), description: "Run the Garden UI tests", timeout: 900000 }, 658, {
      output: [
        "Test Suite 'GardenUITests' passed.",
        "\t Executed 7 tests, with 0 failures (0 unexpected) in 131.618 (132.204) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 140,
    });
  todos(t, [
    ["Review the filter model and chip bar", "Reviewing the diff", "done"],
    ["Capture Garden on the base branch", "Capturing Garden on lena/room-picker", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "done"],
    ["Exercise chips, persistence and accessibility", "Exercising the room chips", "active"],
    ["Write result.json", "Writing result.json", "pending"],
  ], 802);
  progress(t, id, 70, "Exercising room chips on iPhone 17", 804)
    .tool(
      "Bash",
      {
        command: `xcrun simctl launch --terminate-running-process ${udid} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && ${tapChip("Office")} && sleep 1 && ${screenshotCommand(ctx, udid, id, "after-1.png")} && ${texts} | head -4`,
        description: "Select Office and capture Garden",
      },
      807,
      {
        output: `${BUNDLE_ID}: ${pid("pr-472:qa:head")}\n${screenshotOutput(ctx, id, "after-1.png")}\nGarden\n2 plants in Office\nFiddle Leaf Fig\nBird of Paradise`,
        after: 9,
      }
    )
    .tool(
      "Bash",
      {
        command: `xcrun simctl terminate ${udid} ${BUNDLE_ID}; xcrun simctl launch ${udid} ${BUNDLE_ID} && sleep 3 && ${selectedChip}`,
        description: "Relaunch and read the selected chip",
      },
      820,
      { output: `${BUNDLE_ID}: ${pid("pr-472:qa:relaunch")}\nOffice, 2 plants`, after: 6 }
    )
    .tool(
      "Bash",
      {
        command: `xcrun simctl ui ${udid} content_size accessibility-extra-large && sleep 2 && idb ui describe-all --udid ${udid} | jq -r '.[] | select(.type == "Button" and (.AXLabel | test("plants?$"))) | "\\(.AXLabel) y=\\(.frame.y)"'; xcrun simctl ui ${udid} content_size large`,
        description: "Check chip wrapping at AX3",
      },
      830,
      {
        output: [
          "All rooms, 7 plants y=214",
          "Living room, 2 plants y=214",
          "Office, 2 plants y=272",
          "Bedroom, 1 plant y=272",
          "Kitchen, 1 plant y=330",
          "Bathroom, 1 plant y=330",
        ].join("\n"),
        after: 4,
      }
    )
    .thinking(
      "Filtering, This Week, persistence and AX3 wrapping all hold. Labels are \"Office, 2 plants\" with the selected trait, which VoiceOver reads as \"Office, 2 plants, selected\". Single-plant rooms read \"1 plant\", so the String Catalog plural variant is in place.",
      840
    );
  todos(t, [
    ["Review the filter model and chip bar", "Reviewing the diff", "done"],
    ["Capture Garden on the base branch", "Capturing Garden on lena/room-picker", "done"],
    ["Lint, build and run tests", "Running lint, build and tests", "done"],
    ["Exercise chips, persistence and accessibility", "Exercising the room chips", "done"],
    ["Write result.json", "Writing result.json", "active"],
  ], 846);
  progress(t, id, 90, "Writing result", 848);
  writeResult(ctx, t, id, qa, 885).say(
    "PR #472 is ready to merge after #471: room chips filter Garden and This Week, the selection survives relaunch, chips wrap at AX3, and make test (167) plus GardenUITests pass. before-1/after-1 show Garden on lena/room-picker and with Office selected.",
    897
  );

  const v = ctx.agyTranscript(sessionUuid(`${id}:verify`), cwd, "8h30m");
  v.instruction(instruction(ctx, id))
    .respond(5, { thinking: "Independent verification of PR #472, stacked on lena/room-picker.", tools: [view(runPath(ctx, id, "PROMPT.md"), "Read the verification prompt")] })
    .result(6, verifyPrompt(number))
    .respond(12, { tools: [cmd('k9 progress pr-472 10 "Independent diff review"', cwd)] })
    .result(13, "Progress updated: pr-472 10% (Independent diff review)", { exitCode: 0 })
    .respond(18, { tools: [cmd(`git diff ${baseRef}...HEAD --stat`, cwd)] })
    .result(19, " 5 files changed, 254 insertions(+), 38 deletions(-)", { exitCode: 0 })
    .respond(25, { tools: [grep("room?.id ==", join(cwd, "Sprout/Features/Home"))] })
    .result(
      26,
      "GardenModel.swift:46:        return plants.filter { $0.room?.id == selectedRoomID }\nGardenModel.swift:55:        rooms.map { RoomOption(id: $0.id, name: $0.name, plantCount: plants.count { p in p.room?.id == $0.id }) }"
    )
    .respond(34, {
      thinking: "A plant whose room is nil never matches any chip and is not counted in any chip. Room is optional in Edit Plant (RoomPicker has None). Check what the UI does with such a plant.",
      tools: [cmd(simBuild(ctx, udid), cwd, "Build and install the PR")],
    })
    .result(272, buildOutput(ctx, udid, "pr-472:verify", 231.5, 1031), { exitCode: 0 })
    .respond(280, { tools: [cmd("make test", cwd, "Run unit tests")] })
    .result(371, makeTestOutput(127, 40, 6.498, 3.077), { exitCode: 0 })
    .respond(378, {
      tools: [
        cmd(
          `xcrun simctl launch --terminate-running-process ${udid} ${BUNDLE_ID} ${UI_SEED} && sleep 3 && xcrun simctl openurl ${udid} sprout://plant/plt_01JF3Q9K4M/edit && sleep 2 && idb ui tap --udid ${udid} 196 418 && sleep 1 && idb ui tap --udid ${udid} 364 92`,
          cwd,
          "Clear Golden Pothos's room in Edit Plant"
        ),
      ],
    })
    .result(392, `${BUNDLE_ID}: ${pid("pr-472:verify:launch")}`, { exitCode: 0 })
    .respond(398, {
      tools: [
        cmd(
          `for chip in "All rooms" "Living room" "Office" "Bedroom" "Kitchen" "Bathroom"; do ${tapChip("$chip")}; sleep 1; echo "$chip: $(idb ui describe-all --udid ${udid} | jq '[.[] | select(.AXLabel == "Golden Pothos")] | length')"; done`,
          cwd,
          "Where does a plant without a room show up?"
        ),
      ],
    })
    .result(431, "All rooms: 1\nLiving room: 0\nOffice: 0\nBedroom: 0\nKitchen: 0\nBathroom: 0", { exitCode: 0 })
    .respond(440, {
      thinking: "Golden Pothos is reachable only under All, there is no Unassigned chip, and the per-room counts now add up to 6 while All says 7. Not a crash or a regression of existing behavior, but a product gap a maintainer should decide on. Continue with the main flow.",
      tools: [cmd(`${tapChip("Office")} && sleep 1 && ${screenshotCommand(ctx, udid, id, "verify-1.png")}`, cwd, "Select Office and capture")],
    })
    .result(446, screenshotOutput(ctx, id, "verify-1.png"), { exitCode: 0 })
    .respond(452, { tools: [cmd(`xcrun simctl terminate ${udid} ${BUNDLE_ID}; xcrun simctl launch ${udid} ${BUNDLE_ID} && sleep 3 && ${selectedChip}`, cwd, "Relaunch keeps the filter")] })
    .result(460, `${BUNDLE_ID}: ${pid("pr-472:verify:relaunch")}\nOffice, 2 plants`, { exitCode: 0 })
    .respond(466, { tools: [cmd('k9 progress pr-472 90 "Writing verdict"', cwd)] })
    .result(467, "Progress updated: pr-472 90% (Writing verdict)", { exitCode: 0 });
  agyResultWrite(ctx, v, id, cwd, verify, 472, "Core flow verified; the unassigned-plant gap goes into the notes and the status stays needs_review.");
  v.respond(484, { content: `Verdict PASS+NOTES. ${verifySummary}` });

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "8h50m",
    started: "8h47m",
    finished: "8h32m",
    headSha: head,
    result: qa,
    transcript: t,
  });
  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "8h32m",
    started: "8h30m",
    finished: "8h22m",
    headSha: head,
    patchId,
    verdict: "PASS+NOTES",
    result: verify,
    request: { prior_status: "ready_to_merge", prior_summary: PR472_PROBLEM },
    transcript: v,
  });
  ctx.db.updateTask(id, rexFields(id, r2, label));

  ctx.screenshot(id, "before-1.png", "home.png");
  ctx.screenshot(id, "verify-1.png", "rooms-filter.png");
  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  const qaHistory = ctx.historyResult(id, r1, "default", qa);
  ctx.screenshot(id, "before-1.png", "home.png", qaHistory);
  ctx.screenshot(id, "after-1.png", "rooms-filter.png", qaHistory);
  const verifyHistory = ctx.historyResult(id, r2, "verify", verify);
  ctx.screenshot(id, "verify-1.png", "rooms-filter.png", verifyHistory);
  ctx.report(id);

  ctx.decisions(id, [
    triage("8h50m", "[claude] Adds room filter chips to Garden on top of PR #471's RoomPicker; UI change limited to the home screen, verify filtering, persistence and accessibility", head, base),
    started("8h47m", r1, "default", "system", "claude", label, base),
    completed("8h32m", qa, 2),
    autoVerify("8h32m", head),
    queueVerifier("8h32m", "autonomy"),
    started("8h30m", r2, "verify", "autonomy", "agy", `${label} · Verify`, base),
    verdict("8h22m", "PASS+NOTES", verifySummary, head, patchId),
    babysit("2h9m", "merge-gate", "PR #472 has changes requested", "waiting_merge_gate (changes-requested)"),
  ]);

  finalAgyLog(ctx, id, cwd, [
    { kind: "say", text: "Independent verification of PR #472 (Garden room filter), stacked on lena/room-picker." },
    { kind: "tool", title: "make test", result: ["Executed 167 tests, with 0 failures", "** TEST SUCCEEDED **"] },
    { kind: "tool", title: "Golden Pothos with no room, per chip", result: ["All rooms: 1", "Living room: 0", "Office: 0", "Bedroom: 0", "Kitchen: 0", "Bathroom: 0"] },
    { kind: "tool", title: "Relaunch keeps the filter", result: ["Office, 2 plants"] },
    { kind: "say", text: `Verdict PASS+NOTES. ${verifySummary}` },
  ]);
}

const PR468_FILES = [
  "SproutKit/Sources/SproutKit/Stores/PlantStore.swift",
  "SproutKit/Tests/SproutKitTests/PlantStoreTests.swift",
  "SproutUITests/GardenUndoUITests.swift",
];

const PR468_PROBLEM =
  "Deleting a plant and tapping Undo brought it back twice, and cleaning up the duplicate later deleted the surviving copy's watering reminders.";

function seedPr468(ctx: SeedContext): void {
  const id = "pr-468";
  const head = sha("sprout-ios:pr-468:head");
  const patchId = patchIdFor("sprout-ios:pr-468");
  const udid = SIM_IPHONE_17;

  const card = {
    risk_level: "low" as const,
    problem_solved: PR468_PROBLEM,
    solution_summary:
      "PlantStore.delete(_:) no longer registers its own undo action; the delete runs inside one named undo group, so SwiftData's undo restores the plant, its photos and its reminders exactly once.",
    problem_and_impact:
      "Anyone who undoes a plant deletion. Duplicates created before this fix stay until they are deleted by hand.",
    scope_summary: "3 files, +64/-23: PlantStore.delete(_:), two PlantStoreTests and a third GardenUndoUITests case.",
    files_changed: PR468_FILES,
    unverified_gaps: [],
    review_caveats: [],
  };

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "ready_to_merge",
    simulator_udid: udid,
    summary:
      "Delete then Undo now restores exactly one plant: the manual registerUndo in PlantStore.delete(_:) is gone and the delete runs in one named undo group. Main shows 2 cards after Undo; on this head GardenUndoUITests pass 9/9 over 3 iterations and make test (154) passes.",
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      {
        name: "Reproduce on main",
        passed: true,
        notes: "GardenUndoUITests.testUndoRestoresSinglePlant fails on main: 2 Monstera Deliciosa cards after Undo, 1 expected",
      },
      { name: "GardenUndoUITests, 3 iterations", passed: true, notes: "9 runs, 0 failures on the PR head" },
      {
        name: "PlantStoreTests",
        passed: true,
        notes: "testUndoDeleteRestoresOnce: plant count 7 → 6 → 7; testUndoDeleteRestoresReminders: 1 pending reminder after Undo",
      },
      { name: "make test", passed: true, notes: "154 tests, 0 failures" },
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations in 212 files" },
      {
        name: "Delete then Undo on iPhone 17",
        passed: true,
        screenshot: "after-1.png",
        phase: "after",
        notes: "Garden shows a single Monstera Deliciosa card and 7 plants in 5 rooms",
      },
    ],
    screenshots: ["after-1.png"],
    screenshot_pairs: [],
    needs_physical_device: false,
    risk: "low",
    decision_card: {
      ...card,
      verdict: "merge",
      verified_highlights: [
        "Reproduced on main, fixed on the PR head",
        "GardenUndoUITests 9/9 over 3 iterations",
        "One Monstera Deliciosa after Delete then Undo (after-1.png)",
      ],
    },
  };

  const verifySummary =
    "PASS: Delete then Undo restores one plant with its photos and its watering reminder, Redo deletes it again cleanly, and GardenUndoUITests pass 9/9 over 3 iterations.";

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    simulator_udid: udid,
    summary: verifySummary,
    visual_change: true,
    visual_skip_reason: "",
    checks: [
      { name: "Delete then Undo", passed: true, screenshot: "verify-1.png", phase: "after", notes: "One Monstera Deliciosa card with its 3 photos" },
      { name: "Redo after Undo", passed: true, notes: "Redo removes the plant again; Garden shows 6 plants" },
      { name: "Reminder after Undo", passed: true, notes: "One pending watering reminder for the restored plant" },
      { name: "GardenUndoUITests, 3 iterations", passed: true, notes: "9 runs, 0 failures" },
    ],
    needs_physical_device: false,
    screenshots: ["verify-1.png"],
    screenshot_pairs: [],
    risk: "low",
    decision_card: {
      ...card,
      verdict: "merge",
      verified_highlights: ["Undo restores one plant with photos and reminder", "Redo deletes it cleanly", "GardenUndoUITests 9/9"],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 468,
    title: "Fix Undo restoring a deleted plant twice",
    author: "sokafor",
    status: "archived",
    created: "3d10h",
    updated: "1d",
    started: "3d9h23m",
    finished: "3d9h2m",
    lastActivity: "3d9h2m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: null,
      branch_name: null,
      head_ref_name: "sokafor/undo-delete-once",
      base_branch: "main",
      simulator_udid: null,
      summary: "Merged via K9 (squash)",
      archive_reason: "merged_k9",
      archive_note: null,
      needs_device: 0,
      progress_percent: 100,
      progress_step: "Finished (ready_to_merge)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciJson("pr-468:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "CLEAN",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "APPROVED",
      unresolved_threads_count: 0,
      blocker_tier: "ready",
      comment_slop_json: cleanSlop(ctx, 3, "3d9h2m"),
      verifier_verdict: "PASS",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "3d10h",
    started: "3d9h57m",
    finished: "3d9h24m",
    headSha: head,
    result: qa,
  });
  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "3d9h24m",
    started: "3d9h23m",
    finished: "3d9h2m",
    headSha: head,
    patchId,
    verdict: "PASS",
    result: verify,
    request: { prior_status: "ready_to_merge", prior_summary: PR468_PROBLEM },
  });

  ctx.screenshot(id, "verify-1.png", "home.png");
  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  const qaHistory = ctx.historyResult(id, r1, "default", qa);
  ctx.screenshot(id, "after-1.png", "home.png", qaHistory);
  const verifyHistory = ctx.historyResult(id, r2, "verify", verify);
  ctx.screenshot(id, "verify-1.png", "home.png", verifyHistory);
  ctx.report(id);

  ctx.decisions(id, [
    triage("3d10h", "[claude] Undo after deleting a plant restores it twice; fix limited to PlantStore.delete(_:) and its tests, verify with the undo UI tests", head),
    started("3d9h57m", r1, "default", "system", "claude", "PR #468"),
    completed("3d9h24m", qa, 1),
    autoVerify("3d9h24m", head),
    queueVerifier("3d9h24m", "autonomy"),
    started("3d9h23m", r2, "verify", "autonomy", "agy", "PR #468 · Verify"),
    verdict("3d9h2m", "PASS", verifySummary, head, patchId),
    mergedDecision(ctx, "1d"),
  ]);
}

function seedPr466(ctx: SeedContext): void {
  const id = "pr-466";
  const head = sha("sprout-ios:pr-466:head");
  const patchId = patchIdFor("sprout-ios:pr-466");
  const udid = SIM_IPHONE_17_PRO;
  const files = ["SproutKit/Sources/SproutKit/Care/CareTip.swift", "SproutKit/Sources/SproutKit/Resources/CareTips.xcstrings"];
  const problem = "German is a shipping language, but every care tip on Plant Detail was still shown in English.";

  const card = {
    risk_level: "low" as const,
    problem_solved: problem,
    solution_summary:
      "Adds German translations for all 64 care tips and loads them through the String Catalog, with English as the fallback.",
    problem_and_impact: "Everyone using Sprout in German. No layout or behavior changes.",
    scope_summary: "2 files, +356/-18: CareTips.xcstrings and the CareTip lookup.",
    files_changed: files,
    unverified_gaps: [],
    review_caveats: [],
  };

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "ready_to_merge",
    simulator_udid: udid,
    summary:
      "All 64 care tips now have German translations in CareTips.xcstrings and CareTip reads them with String(localized:table:bundle:); under -AppleLanguages (de) Plant Detail shows German tips, English is unchanged, and make test (152) passes.",
    visual_change: false,
    visual_skip_reason:
      "Strings-only change; verified by reading the localized tip text from the running app's accessibility tree in German and English instead of screenshots.",
    checks: [
      { name: "String Catalog coverage", passed: true, notes: "64 of 64 tips translated to German, none stale or marked for review" },
      { name: "Format arguments", passed: true, notes: "The 9 tips with %lld or %@ keep the same arguments in German" },
      {
        name: "German UI",
        passed: true,
        notes: "Plant Detail for Monstera Deliciosa shows \"Hell, aber ohne direkte Sonne\" and \"Gießen, wenn die oberen 3 cm der Erde trocken sind\"",
      },
      { name: "English unchanged", passed: true, notes: "Same tip text as main under -AppleLanguages (en)" },
      { name: "make test", passed: true, notes: "152 tests, 0 failures" },
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations in 212 files" },
    ],
    screenshots: [],
    screenshot_pairs: [],
    needs_physical_device: false,
    risk: "low",
    decision_card: {
      ...card,
      verdict: "merge",
      verified_highlights: ["64/64 tips translated", "German tips shown on Plant Detail", "make test 152/152"],
    },
  };

  const verifySummary =
    "PASS: German care tips appear on Plant Detail under -AppleLanguages (de), the longest tip wraps without truncation at the largest standard text size, and English falls back unchanged.";

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    simulator_udid: udid,
    summary: verifySummary,
    visual_change: false,
    visual_skip_reason: "Strings-only change; verified through the accessibility tree in German and English.",
    checks: [
      { name: "German tips on Plant Detail", passed: true, notes: "Checked Monstera Deliciosa, Golden Pothos and Fiddle Leaf Fig" },
      { name: "Longest tip at xxxLarge text", passed: true, notes: "\"Im Winter nur alle zwei bis drei Wochen gießen\" wraps onto two lines without truncation" },
      { name: "English fallback", passed: true, notes: "Unchanged under -AppleLanguages (en)" },
    ],
    needs_physical_device: false,
    screenshots: [],
    screenshot_pairs: [],
    risk: "low",
    decision_card: {
      ...card,
      verdict: "merge",
      verified_highlights: ["German tips on three plants", "No truncation at xxxLarge", "English unchanged"],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 466,
    title: "Localize care tips into German",
    author: "mbrandt",
    status: "archived",
    created: "4d9h",
    updated: "3d",
    started: "4d8h21m",
    finished: "4d8h3m",
    lastActivity: "4d8h3m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: null,
      branch_name: null,
      head_ref_name: "mbrandt/care-tips-de",
      base_branch: "main",
      simulator_udid: null,
      summary: "Cleaned up (MERGED)",
      archive_reason: "external_merged",
      archive_note: null,
      needs_device: 0,
      progress_percent: 100,
      progress_step: "Finished (ready_to_merge)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciJson("pr-466:head"),
      mergeable: "MERGEABLE",
      merge_state_status: "CLEAN",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "APPROVED",
      unresolved_threads_count: 0,
      blocker_tier: "ready",
      comment_slop_json: cleanSlop(ctx, 2, "4d8h3m"),
      verifier_verdict: "PASS",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "4d9h",
    started: "4d8h56m",
    finished: "4d8h22m",
    headSha: head,
    result: qa,
  });
  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "4d8h22m",
    started: "4d8h21m",
    finished: "4d8h3m",
    headSha: head,
    patchId,
    verdict: "PASS",
    result: verify,
    request: { prior_status: "ready_to_merge", prior_summary: problem },
  });

  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  ctx.historyResult(id, r1, "default", qa);
  ctx.historyResult(id, r2, "verify", verify);
  ctx.report(id);

  ctx.decisions(id, [
    triage("4d9h", "[claude] German translations for the 64 care tips plus a String Catalog lookup; strings-only change, verify both languages", head),
    started("4d8h56m", r1, "default", "system", "claude", "PR #466"),
    completed("4d8h22m", qa, 0),
    autoVerify("4d8h22m", head),
    queueVerifier("4d8h22m", "autonomy"),
    started("4d8h21m", r2, "verify", "autonomy", "agy", "PR #466 · Verify"),
    verdict("4d8h3m", "PASS", verifySummary, head, patchId),
  ]);
}

function seedPr465(ctx: SeedContext): void {
  const id = "pr-465";
  const head = sha("sprout-ios:pr-465:head");
  const udid = SIM_IPHONE_17_PRO;
  const files = [
    "Sprout.xcodeproj/project.pbxproj",
    "Sprout/Features/AR/PlacementSession.swift",
    "Sprout/Features/AR/PlantPlacementView.swift",
    "Sprout/Features/PlantDetail/PlantDetailView.swift",
    "Sprout/Info.plist",
    "Sprout/Resources/Models/monstera.usdz",
  ];

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "close_recommended",
    simulator_udid: udid,
    summary:
      "Spike, not mergeable as is: the RealityKit placement view builds and opens from Plant Detail, but AR world tracking cannot run in Simulator, the PR adds a 4.2 MB USDZ model and a camera permission for every user, and SwiftLint fails with 6 violations. Recommend closing and capturing the findings in a design issue.",
    visual_change: false,
    visual_skip_reason:
      "ARWorldTrackingConfiguration is unsupported in Simulator, so the placement view only shows its fallback; evidence is the build, lint, bundle size and permission checks.",
    checks: [
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 252.7 s on iPhone 17 Pro" },
      {
        name: "SwiftLint (make lint)",
        passed: false,
        notes: "6 violations: force_try at PlacementSession.swift:41 and :58, line_length four times in PlantPlacementView.swift",
      },
      { name: "make test", passed: true, notes: "152 tests, 0 failures; no tests cover the AR code" },
      {
        name: "AR session in Simulator",
        passed: false,
        notes: "ARWorldTrackingConfiguration.isSupported is false; View in Your Room shows the unsupported fallback",
      },
      { name: "App size", passed: false, notes: "Sprout.app grows from 38.1 MB to 42.4 MB, mostly monstera.usdz (4.2 MB)" },
      { name: "Permissions", passed: false, notes: "Adds NSCameraUsageDescription; the camera prompt appears the first time View in Your Room is tapped" },
    ],
    screenshots: [],
    screenshot_pairs: [],
    needs_physical_device: false,
    risk: "medium",
    draft_github_comment:
      "Thanks for putting this spike together, Tomasz. Seeing a Monstera at real size on the floor sells the idea. We're going to close it rather than merge: it adds a 4.2 MB model to every install and a camera permission for a feature most people won't open yet, and placement needs a design pass first (which plants get models, how scale is chosen, where the entry point lives). Could you write up what you learned about model sizes and the tracking setup in a design issue? The branch stays available when we pick this up.",
    decision_card: {
      verdict: "close",
      risk_level: "medium",
      problem_solved: "Explores letting people preview a plant at real size in their room with AR before they buy it.",
      solution_summary: "Adds a RealityKit placement view behind a View in Your Room button on Plant Detail, with one bundled Monstera model.",
      problem_and_impact:
        "Would affect every install: +4.3 MB app size and a new camera permission, for a feature that only works on devices with AR support.",
      scope_summary: "6 files, +534/-9 plus a 4.2 MB USDZ: two AR views, a Plant Detail button, Info.plist and project changes.",
      files_changed: files,
      verified_highlights: ["Builds and opens from Plant Detail", "make test 152/152"],
      unverified_gaps: ["AR placement itself needs a physical device"],
      review_caveats: ["SwiftLint fails with 6 violations", "4.2 MB model bundled for all users", "New camera permission"],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 465,
    title: "Experiment: AR plant placement",
    author: "tkowalski",
    status: "archived",
    created: "6d3h",
    updated: "4d",
    started: "5d19h58m",
    finished: "5d19h27m",
    lastActivity: "5d19h27m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: null,
      branch_name: null,
      head_ref_name: "tkowalski/ar-placement",
      base_branch: "main",
      simulator_udid: null,
      summary: "Closed via K9",
      archive_reason: "closed_k9",
      archive_note: null,
      needs_device: 0,
      progress_percent: 100,
      progress_step: "Finished (close_recommended)",
      live_activity: null,
      ci_status: "failing",
      ci_checks_json: ciJson("pr-465:head", { SwiftLint: "fail" }),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "REVIEW_REQUIRED",
      unresolved_threads_count: 0,
      blocker_tier: "failing-checks",
    },
  });

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "operator",
    engine: "claude",
    created: "5d20h",
    started: "5d19h58m",
    finished: "5d19h27m",
    headSha: head,
    result: qa,
  });

  ctx.result(id, qa);
  ctx.historyResult(id, r1, "default", qa);
  ctx.report(id);

  ctx.decisions(id, [
    started("5d19h58m", r1, "default", "operator", "claude", "PR #465"),
    completed("5d19h27m", qa, 0),
  ]);
}

export function seedIosBacklog(ctx: SeedContext): void {
  seedPr479(ctx);
  seedPr478(ctx);
  seedPr476(ctx);
  seedPr474(ctx);
  seedPr473(ctx);
  seedPr471(ctx);
  seedPr472(ctx);
  seedPr468(ctx);
  seedPr466(ctx);
  seedPr465(ctx);
}
