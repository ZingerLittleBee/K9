import { join } from "node:path";
import type { CICheckItem, InterrogateFinding, RunResult } from "../../core/types";
import {
  type DecisionSeed,
  type RexWindowSeed,
  type SeedContext,
  type TaskFields,
  hashHex,
  rexId,
  sha,
  stripAnsi,
} from "../context";
import { type AgyStep, type ClaudeStep, agyScreen, claudeScreen } from "../terminal";
import { REX_K9_SESSION, SIM_IPHONE_17, SIM_IPHONE_17_PRO, SIM_IPHONE_AIR } from "../world";

const REPO = "sprout-ios";
const BUNDLE_ID = "com.fernleaf.sprout";
const AGY_MODEL = "Gemini 4 Neon";
const TASK_LIST_SAVED =
  "Todos have been modified successfully. Ensure that you continue to use the todo list to track your progress. Please proceed with the current tasks if applicable";

type Result = RunResult & Record<string, unknown>;
type CheckState = "pass" | "fail" | "running" | "queued";
type TodoState = "done" | "active" | "pending";

function short(value: string): string {
  return value.slice(0, 7);
}

function sessionUuid(label: string): string {
  const hex = hashHex(`agent-session:${label}`, 32);
  const variant = "89ab"[Number.parseInt(hex[16], 16) % 4];
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-${variant}${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
}

function runPath(ctx: SeedContext, taskId: string, file: string): string {
  return join(ctx.runsDir, taskId, file);
}

function agentInstruction(ctx: SeedContext, taskId: string): string {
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

function xcTest(ctx: SeedContext, udid: string, only: string[]): string {
  const filters = only.map((name) => ` -only-testing:${name}`).join("");
  return `xcodebuild test -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath "${derivedPath(ctx, udid)}"${filters}`;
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
    `note: Using compilation cache (${cached} of ${cached + 9} compile tasks were cache hits)`,
    "CompileSwiftSources normal arm64 com.apple.xcode.tools.swift.compiler (in target 'SproutKit' from project 'SproutKit')",
    "CompileSwiftSources normal arm64 com.apple.xcode.tools.swift.compiler (in target 'Sprout' from project 'Sprout')",
    "Ld Sprout.app/Sprout normal (in target 'Sprout' from project 'Sprout')",
    "CodeSign Sprout.app (in target 'Sprout' from project 'Sprout')",
    "** BUILD SUCCEEDED ** [" + seconds.toFixed(1) + " sec]",
    `xcrun simctl install ${udid} "${derived}/Build/Products/Debug-iphonesimulator/Sprout.app"`,
    `xcrun simctl launch ${udid} ${BUNDLE_ID}`,
    `${BUNDLE_ID}: ${pid(label)}`,
  ].join("\n");
}

function xcTime(ctx: SeedContext, ago: string): string {
  const date = new Date(ctx.ms(ago));
  const two = (value: number) => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${two(date.getMonth() + 1)}-${two(date.getDate())} ${two(date.getHours())}:${two(date.getMinutes())}:${two(date.getSeconds())}.${String(date.getMilliseconds()).padStart(3, "0")}`;
}

function ciUrl(label: string): string {
  const run = 13400000000 + (Number.parseInt(hashHex(`ci-run:${label}`, 6), 16) % 90000000);
  return `https://github.com/fernleaf/sprout-ios/actions/runs/${run}`;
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

function cleanSlop(ctx: SeedContext, files: number, at: string): string {
  return JSON.stringify({
    baseRef: "origin/main",
    scannedFiles: files,
    mustKillCount: 0,
    totalFindings: 0,
    passed: true,
    findings: [],
    scannedAt: ctx.iso(at),
  });
}

function writeProgress(ctx: SeedContext, taskId: string, percent: number, step: string, at: string): void {
  ctx.runFile(
    taskId,
    "progress.json",
    `${JSON.stringify({ task_id: taskId, percent, step, updated_at: ctx.iso(at) }, null, 2)}\n`
  );
}

function patchRequest(ctx: SeedContext, runId: number, extra: Record<string, unknown>): void {
  const run = ctx.db.getRun(runId);
  const current = run?.request_json ? (JSON.parse(run.request_json) as Record<string, unknown>) : {};
  ctx.db.updateRun(runId, { request_json: JSON.stringify({ ...current, ...extra }) });
}

function rexFields(taskId: string, label: string): TaskFields {
  return {
    rex_session_id: REX_K9_SESSION,
    rex_window_id: rexId("window", taskId),
    rex_session_label: label,
  };
}

function rexSeed(taskId: string, label: string, ansi: string, options: { focused?: boolean; final?: boolean } = {}): RexWindowSeed {
  return {
    session: "k9",
    windowId: rexId("window", taskId),
    blockId: rexId("block", taskId),
    label,
    ansi,
    ...(options.final ? { task: taskId } : {}),
    ...(options.focused ? { focused: true } : {}),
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

function screenTodos(items: Array<[string, string, TodoState]>): ClaudeStep {
  return { kind: "todos", items: items.map(([text, , state]) => ({ text, state })) };
}

function triage(at: string, why: string, headSha: string): DecisionSeed {
  return { at, phase: "triage", decision: "queued", why, evidence: `base=main sha=${short(headSha)}`, result: "queued" };
}

const STEP_LABELS: Record<string, (engine: string) => string> = {
  default: (engine) => `Launched in Rex (${engine})`,
  fix_ci: (engine) => `Launched in Rex (${engine})`,
  verify: (engine) => `Independent verification (${engine})`,
  interrogate: (engine) => `Adversarial interrogation (${engine})`,
  followup: (engine) => `Follow-up in Rex (${engine})`,
};

const TEMPLATES: Record<string, string> = {
  default: "pr-qa.md",
  fix_ci: "pr-fix-ci.md",
  verify: "pr-verify.md",
  interrogate: "pr-interrogate.md",
  followup: "task-followup.md",
};

function started(
  at: string,
  runId: number,
  kind: string,
  requester: string,
  engine: string,
  tab: string,
  resumedFrom?: string
): DecisionSeed {
  return {
    at,
    phase: "start",
    decision: `dispatch:${TEMPLATES[kind]}`,
    why: STEP_LABELS[kind](engine),
    evidence: `run=${runId}:${kind} by=${requester} engine=${engine} tab=${tab} base=origin/main${resumedFrom ? ` session=resumed:${resumedFrom}` : ""}`,
    result: "running",
  };
}

function completed(at: string, kind: string, result: Result, shots: number): DecisionSeed {
  return {
    at,
    phase: "complete",
    decision: result.status,
    why: result.summary,
    evidence: `run=${kind} kind=${result.kind} shots=${shots}`,
    result: result.status,
  };
}

function autoVerify(at: string, runKind: string, headSha: string): DecisionSeed {
  return {
    at,
    phase: "autonomy",
    decision: "auto-verify-after-qa",
    why: `Triggered independent verification after ${runKind} run`,
    evidence: `autonomy=babysit head=${short(headSha)}`,
    result: "queued",
  };
}

function queueVerifier(at: string, author: string, reviewer: string): DecisionSeed {
  return {
    at,
    phase: "verify",
    decision: `queue-verifier:${reviewer}`,
    why: `independent verification requested (author=${author})`,
    evidence: `reviewer=${reviewer} by=autonomy`,
    result: "queued",
  };
}

function verdict(at: string, value: string, summary: string, engine: string, headSha: string, patchId: string): DecisionSeed {
  return {
    at,
    phase: "verify",
    decision: `verifier:${value}`,
    why: summary,
    evidence: `engine=${engine} head=${short(headSha)} patchId=${patchId.slice(0, 12)}`,
    result: value,
  };
}

function slopDecision(at: string, files: number): DecisionSeed {
  return {
    at,
    phase: "quality-gate",
    decision: "comment-slop:clean",
    why: "Zero newly added comments or lint suppressions",
    evidence: `files=${files} base=origin/main`,
    result: "pass",
  };
}

function runCommand(command: string, cwd: string, summary?: string): { name: string; args: Record<string, unknown> } {
  return { name: "run_command", args: { CommandLine: command, Cwd: cwd, ...(summary ? { toolSummary: summary } : {}) } };
}

function viewFile(path: string, summary?: string): { name: string; args: Record<string, unknown> } {
  return { name: "view_file", args: { AbsolutePath: path, ...(summary ? { toolSummary: summary } : {}) } };
}

function grepSearch(query: string, path: string): { name: string; args: Record<string, unknown> } {
  return { name: "grep_search", args: { Query: query, SearchPath: path, MatchPerLine: true } };
}

function replaceContent(path: string, instruction: string, target: string, replacement: string): { name: string; args: Record<string, unknown> } {
  return {
    name: "replace_file_content",
    args: {
      TargetFile: path,
      Instruction: instruction,
      ReplacementChunks: [{ TargetContent: target, ReplacementContent: replacement, AllowMultiple: false }],
    },
  };
}

function writeFile(path: string, content: string, summary: string): { name: string; args: Record<string, unknown> } {
  return { name: "write_to_file", args: { TargetFile: path, CodeContent: content, Overwrite: true, toolSummary: summary } };
}

function updateSteps(summary: string, steps: Array<[string, boolean]>): { name: string; args: Record<string, unknown> } {
  return {
    name: "update_steps",
    args: { toolSummary: summary, Steps: steps.map(([text, done]) => ({ text, status: done ? "done" : "pending" })) },
  };
}

function claudeEdited(path: string, lines: string[], start: number): string {
  return `The file ${path} has been updated. Here's the result of running \`cat -n\` on a snippet of the edited file:\n${numbered(lines, start)}`;
}

function verifyPatchId(label: string): string {
  return hashHex(`patch-id:${label}`, 40);
}

const IDENTIFIER_LINES = [
  "import Foundation",
  "",
  "public struct ReminderIdentifier: Hashable, Sendable {",
  "    public static let prefix = \"water\"",
  "",
  "    public let plantID: UUID",
  "    public let day: DateComponents",
  "",
  "    public init(plantID: UUID, fireDate: Date, calendar: Calendar) {",
  "        self.plantID = plantID",
  "        self.day = calendar.dateComponents([.year, .month, .day], from: fireDate)",
  "    }",
  "",
  "    public var rawValue: String {",
  "        let year = day.year ?? 0",
  "        let month = String(format: \"%02d\", day.month ?? 0)",
  "        let dayOfMonth = String(format: \"%02d\", day.day ?? 0)",
  "        return \"\\(Self.prefix).\\(plantID.uuidString).\\(year)-\\(month)-\\(dayOfMonth)\"",
  "    }",
  "",
  "    public static func isWatering(_ identifier: String) -> Bool {",
  "        identifier.hasPrefix(prefix + \".\")",
  "    }",
  "}",
];

function seedPr486(ctx: SeedContext): RexWindowSeed {
  const id = "pr-486";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-486:head");
  const udid = SIM_IPHONE_17_PRO;
  const label = "PR #486";
  const step = "Running WateringScheduleTests on iPhone 17 Pro";
  const live =
    "Test Case '-[SproutKitTests.WateringScheduleTests testSpringForwardSkipsMissingHour]' passed (0.021 seconds).";
  const runDir = runPath(ctx, id, "");
  const launch = `xcrun simctl terminate ${udid} ${BUNDLE_ID}; xcrun simctl launch ${udid} ${BUNDLE_ID} -SproutClockOverride 2026-11-01T10:15:00Z -SproutTimeZone America/Los_Angeles -SproutSeedFixture dst-garden -SproutInitialTab today`;
  const shot = `xcrun simctl io ${udid} screenshot ${runPath(ctx, id, "before-1.png")}`;
  const testCommand = xcTest(ctx, udid, ["SproutKitTests/WateringScheduleTests"]);

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 486,
    title: "Fix duplicate watering reminders after DST change",
    author: "priya-n",
    status: "running",
    created: "21m",
    updated: "40s",
    started: "14m",
    lastActivity: "40s",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-486",
      head_ref_name: "fix/dst-duplicate-reminders",
      base_branch: "main",
      ...rexFields(id, label),
      simulator_udid: udid,
      summary: `64% · ${step}`,
      progress_percent: 64,
      progress_step: step,
      live_activity: live,
      ci_status: "pending",
      ci_checks_json: JSON.stringify(iosChecks("pr-486:head", { "UI Tests (iPhone 17)": "running" })),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "REVIEW_REQUIRED",
      blocker_tier: "merge-gate",
    },
  });

  const todos = (stage: number): Array<[string, string, TodoState]> => {
    const items: Array<[string, string]> = [
      ["Review diff and the new ReminderIdentifier", "Reviewing diff and the new ReminderIdentifier"],
      ["Run checks and build main on iPhone 17 Pro", "Running checks and building main on iPhone 17 Pro"],
      ["Reproduce the duplicate reminder on main (before-1)", "Reproducing the duplicate reminder on main"],
      ["Build PR head and run WateringScheduleTests", "Building PR head and running WateringScheduleTests"],
      ["Verify Today and Reminders after fall-back (after-1)", "Verifying Today and Reminders after fall-back"],
      ["Write result.json", "Writing result.json"],
    ];
    return items.map(([text, active], index): [string, string, TodoState] => [text, active, index < stage ? "done" : index === stage ? "active" : "pending"]);
  };

  const t = ctx.claudeTranscript(sessionUuid(id), cwd, "14m");
  t.instruction(agentInstruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 4, {
      output: numbered([
        "# K9 PR Verification & Takeover Task",
        "",
        "You are verifying Pull Request #486 for `fernleaf/sprout-ios` in an isolated worktree.",
        "",
        "- **Title:** Fix duplicate watering reminders after DST change",
        "- **Author:** priya-n",
        "- **URL:** https://github.com/fernleaf/sprout-ios/pull/486",
        `- **Worktree:** \`${cwd}\``,
        `- **Dedicated Simulator UDID:** \`${udid}\``,
        `- **Run Artifact Directory:** \`${runDir.replace(/\/$/, "")}\``,
      ]),
      after: 0.4,
    })
    .thinking(
      "PR #486 changes how watering reminders are identified. The PR body says reminders fired twice on Nov 1 for users in US time zones. I need to reproduce on main with the clock pinned after the fall-back, then confirm the PR head schedules one reminder per plant per day.",
      11
    )
    .tool("TodoWrite", todoInput(todos(0)), 14, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-486 10 "Reviewing diff"', description: "Report progress to K9" }, 17, {
      output: "Progress updated: pr-486 10% (Reviewing diff)",
      after: 0.6,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD --stat", description: "Show PR diff stat" }, 21, {
      output: [
        " SproutKit/Sources/SproutKit/Reminders/ReminderIdentifier.swift |  41 ++++++",
        " SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift  |  63 +++++----",
        " SproutKit/Tests/SproutKitTests/WateringScheduleTests.swift     | 118 ++++++++++++++++++",
        " Sprout/Features/Reminders/ReminderListView.swift               |   6 +-",
        " 4 files changed, 197 insertions(+), 31 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD -- SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift | head -n 40", description: "Show scheduler diff" }, 26, {
      output: [
        "@@ -14,19 +14,17 @@ public actor ReminderScheduler {",
        "     public func reschedule(_ plants: [PlantSnapshot], from now: Date = .now) async throws {",
        "-        let pending = await center.pendingNotificationRequests()",
        "-        for plant in plants {",
        "-            for fireDate in WateringSchedule(plant: plant, calendar: calendar).upcoming(from: now, limit: 3) {",
        "-                let identifier = \"\\(plant.id.uuidString)-\\(Int(fireDate.timeIntervalSince1970))\"",
        "-                guard !pending.contains(where: { $0.identifier == identifier }) else { continue }",
        "-                try await center.add(request(for: plant, fireDate: fireDate, identifier: identifier))",
        "-            }",
        "-        }",
        "+        let pending = await center.pendingNotificationRequests().map(\\.identifier)",
        "+        var wanted: [String: UNNotificationRequest] = [:]",
        "+        for plant in plants {",
        "+            for fireDate in WateringSchedule(plant: plant, calendar: calendar).upcoming(from: now, limit: 3) {",
        "+                let identifier = ReminderIdentifier(plantID: plant.id, fireDate: fireDate, calendar: calendar)",
        "+                wanted[identifier.rawValue] = request(for: plant, fireDate: fireDate, identifier: identifier)",
        "+            }",
        "+        }",
        "+        let stale = pending.filter { ReminderIdentifier.isWatering($0) && wanted[$0] == nil }",
        "+        center.removePendingNotificationRequests(withIdentifiers: stale)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: join(cwd, "SproutKit/Sources/SproutKit/Reminders/ReminderIdentifier.swift") }, 33, {
      output: numbered(IDENTIFIER_LINES),
      after: 0.3,
    })
    .thinking(
      "The old identifier embedded the epoch seconds of the fire date. When the clock falls back, WateringSchedule recomputes 8:00 local as a different epoch value (one hour later in UTC), so reschedule() saw no matching pending request and added a second one. Keying on plant id plus the local calendar day makes the identifier stable across the offset change, and the stale filter removes the old epoch-keyed requests that are already on devices. I should check that nothing else parses the old identifier format.",
      45
    )
    .tool("Grep", { pattern: "timeIntervalSince1970|\\.identifier\\.split", path: cwd, output_mode: "content", "-n": true }, 52, {
      output: [
        "Sprout/Features/Journal/JournalExport.swift:31:        let stamp = Int(entry.createdAt.timeIntervalSince1970)",
        "SproutKit/Tests/SproutKitTests/WateringScheduleTests.swift:142:        XCTAssertFalse(identifiers.contains { $0.hasSuffix(String(Int(legacy.timeIntervalSince1970))) })",
      ].join("\n"),
      after: 0.4,
    })
    .tool("TodoWrite", todoInput(todos(1)), 58, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-486 35 "Checks and simulator build"', description: "Report progress to K9" }, 60, {
      output: "Progress updated: pr-486 35% (Checks and simulator build)",
      after: 0.6,
    })
    .tool("Bash", { command: "make check-invariants; make check-test-membership; make lint", description: "Run deterministic checks and SwiftLint" }, 63, {
      output: [
        "make: *** No rule to make target `check-invariants'.  Stop.",
        "make: *** No rule to make target `check-test-membership'.  Stop.",
        "swiftlint lint --strict --quiet",
        "Done linting! Found 0 violations, 0 serious in 214 files.",
      ].join("\n"),
      after: 23,
    })
    .tool("Bash", { command: `git switch --detach origin/main && ${simBuild(ctx, udid)}`, description: "Build and install main on the assigned simulator", timeout: 900000 }, 92, {
      output: `HEAD is now at ${short(sha("sprout-ios:main"))} chore(release): 3.4.0 (412)\n${buildOutput(ctx, udid, "pr-486:main", 271.4, 1184)}`,
      after: 284,
    })
    .tool("TodoWrite", todoInput(todos(2)), 380, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: launch, description: "Relaunch Sprout pinned after the Nov 1 fall-back" }, 384, {
      output: `${BUNDLE_ID}: ${pid("pr-486:repro")}`,
      after: 2.1,
    })
    .tool("Bash", { command: `sleep 4 && ${shot}`, description: "Capture before screenshot of Today" }, 391, {
      output: `Detected file type 'PNG' from extension\nWrote screenshot to: ${runPath(ctx, id, "before-1.png")}`,
      after: 5.3,
    })
    .say(
      "Reproduced on main: with the clock pinned to 02:15 PST on Nov 1, Today lists \"Water Monstera\" and \"Water Pothos\" twice at 8:00 AM. `before-1.png` captures it. Switching to the PR head next.",
      402
    )
    .tool("TodoWrite", todoInput(todos(3)), 406, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: `git switch k9/pr-486 && ${simBuild(ctx, udid)}`, description: "Build and install the PR head", timeout: 900000 }, 409, {
      output: `Switched to branch 'k9/pr-486'\n${buildOutput(ctx, udid, "pr-486:head", 162.8, 1201)}`,
      after: 171,
    })
    .tool("Bash", { command: `k9 progress pr-486 64 "${step}"`, description: "Report progress to K9" }, 586, {
      output: `Progress updated: pr-486 64% (${step})`,
      after: 0.6,
    })
    .tool("Bash", { command: testCommand, description: "Run WateringScheduleTests on iPhone 17 Pro", timeout: 900000 }, 590);

  const runId = ctx.run({
    task: id,
    kind: "default",
    status: "running",
    requestedBy: "autonomy",
    engine: "claude",
    created: "21m",
    started: "14m",
    headSha: head,
    transcript: t,
  });

  ctx.screenshot(id, "before-1.png", "reminders-duplicate.png");
  writeProgress(ctx, id, 64, step, "4m13s");
  ctx.decisions(id, [
    triage(
      "21m",
      "[claude] Fixes duplicate watering reminders after the Nov 1 DST change in ReminderScheduler; needs simulator QA with a pinned clock and ships alongside the reminder dedupe in fernleaf/sprout-api#131",
      head
    ),
    started("14m", runId, "default", "autonomy", "claude", label),
  ]);

  const steps: ClaudeStep[] = [
    { kind: "tool", name: "Bash", arg: "make check-invariants; make check-test-membership; make lint", result: ["make: *** No rule to make target `check-invariants'.  Stop.", "… +2 lines", "Done linting! Found 0 violations, 0 serious in 214 files."] },
    { kind: "tool", name: "Bash", arg: "git switch --detach origin/main && make sim-id SIMULATOR_UDID=8F3C2A1E-5B7D-4E9A…", result: ["** BUILD SUCCEEDED ** [271.4 sec]", `${BUNDLE_ID}: ${pid("pr-486:main")}`] },
    { kind: "tool", name: "Bash", arg: `xcrun simctl launch ${udid} ${BUNDLE_ID} -SproutClockOverride 2026-11-01T10:15:00Z …`, result: [`${BUNDLE_ID}: ${pid("pr-486:repro")}`] },
    { kind: "tool", name: "Bash", arg: `xcrun simctl io ${udid} screenshot …/before-1.png`, result: ["Wrote screenshot to: before-1.png"] },
    {
      kind: "say",
      text: "Reproduced on main: with the clock pinned to 02:15 PST on Nov 1, Today lists \"Water Monstera\" and \"Water Pothos\" twice at 8:00 AM. before-1.png captures it. Switching to the PR head next.",
    },
    { kind: "tool", name: "Bash", arg: "git switch k9/pr-486 && make sim-id SIMULATOR_UDID=8F3C2A1E-5B7D-4E9A…", result: ["** BUILD SUCCEEDED ** [162.8 sec]", `${BUNDLE_ID}: ${pid("pr-486:head")}`] },
    { kind: "tool", name: "Bash", arg: `k9 progress pr-486 64 "${step}"`, result: [`Progress updated: pr-486 64% (${step})`] },
    screenTodos(todos(3)),
    {
      kind: "tool",
      name: "Bash",
      arg: "xcodebuild test -scheme Sprout -destination \"platform=iOS Simulator,id=8F3C2A1E…\" -only-testing:SproutKitTests/WateringScheduleTests",
      result: [
        "Test Suite 'WateringScheduleTests' started at " + xcTime(ctx, "1m02s"),
        "Test Case '-[SproutKitTests.WateringScheduleTests testFallBackKeepsOneReminderPerPlantAndDay]' passed (0.034 seconds).",
        "Test Case '-[SproutKitTests.WateringScheduleTests testIdentifierIsStableAcrossUTCOffsetChange]' passed (0.006 seconds).",
        "Test Case '-[SproutKitTests.WateringScheduleTests testLegacyEpochIdentifiersAreRemoved]' passed (0.018 seconds).",
        live,
        "Test Case '-[SproutKitTests.WateringScheduleTests testWeeklyIntervalAcrossFallBack]' started.",
      ],
    },
  ];
  return rexSeed(
    id,
    label,
    claudeScreen({
      cwd,
      instruction: agentInstruction(ctx, id),
      steps,
      spinner: { verb: "Simmering", elapsed: "13m 52s", tokens: "38.6k" },
    }),
    { focused: true }
  );
}

const WIDGET_VIEW_LINES = [
  "import SwiftUI",
  "import WidgetKit",
  "import SproutKit",
  "",
  "struct NextWateringWidgetView: View {",
  "    let entry: NextWateringEntry",
  "    @Environment(\\.widgetFamily) private var family",
  "",
  "    var body: some View {",
  "        switch family {",
  "        case .accessoryCircular:",
  "            ZStack {",
  "                AccessoryWidgetBackground()",
  "                dropImage",
  "            }",
  "        case .accessoryRectangular:",
  "            VStack(alignment: .leading, spacing: 1) {",
  "                Label(entry.plantName, systemImage: \"drop.fill\")",
  "                    .font(.headline)",
  "                    .widgetAccentable()",
  "                Text(entry.dueDate, style: .relative)",
  "                    .font(.caption)",
  "            }",
  "        default:",
  "            Text(entry.plantName)",
  "        }",
  "    }",
  "",
  "    @ViewBuilder",
  "    private var dropImage: some View {",
  "        if #available(iOSApplicationExtension 18.0, *) {",
  "            Image(entry.thumbnailName)",
  "                .resizable()",
  "                .widgetAccentedRenderingMode(.accentedDesaturated)",
  "                .clipShape(Circle())",
  "        } else {",
  "            Image(systemName: \"drop.circle.fill\")",
  "                .font(.title)",
  "        }",
  "    }",
  "}",
];

function seedPr485(ctx: SeedContext): RexWindowSeed {
  const id = "pr-485";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-485:head");
  const udid = SIM_IPHONE_AIR;
  const label = "⚠ PR #485";
  const waiting = "Waiting for confirmation prompt in Rex";
  const question = "Raise the SproutWidgets deployment target from iOS 17.0 to 18.0?";
  const appBump = short(sha("sprout-ios:ios18-app-target"));
  const bumpCommand = `sed -i '' '96s/deploymentTarget: "17.0"/deploymentTarget: "18.0"/' project.yml && make generate`;
  const options = [
    "Yes",
    `Yes, and don't ask again for sed commands in ${cwd}`,
    "No, and tell Claude what to do differently (esc)",
  ];

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 485,
    title: "Add Lock Screen widget for next watering",
    author: "sokafor",
    status: "awaiting_input",
    created: "34m",
    updated: "7m",
    started: "33m",
    lastActivity: "22m51s",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-485",
      head_ref_name: "sokafor/lock-screen-widget",
      base_branch: "main",
      ...rexFields(id, label),
      simulator_udid: udid,
      summary: `${waiting} (open Rex tab "${label}")`,
      progress_percent: 42,
      progress_step: waiting,
      live_activity: question,
      ci_status: "passing",
      ci_checks_json: JSON.stringify(iosChecks("pr-485:head")),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "REVIEW_REQUIRED",
      blocker_tier: "ready",
    },
  });

  const todos = (stage: number): Array<[string, string, TodoState]> => {
    const items: Array<[string, string]> = [
      ["Review diff and audit project.yml changes", "Reviewing diff and auditing project.yml changes"],
      ["Lint and build on iPhone Air", "Linting and building on iPhone Air"],
      ["Run NextWateringQueryTests and SproutWidgetsTests", "Running widget tests"],
      ["Check widget extension deployment target", "Checking widget extension deployment target"],
      ["Verify Lock Screen widget families (after-1, after-2)", "Verifying Lock Screen widget families"],
      ["Write result.json", "Writing result.json"],
    ];
    return items.map(([text, active], index): [string, string, TodoState] => [text, active, index < stage ? "done" : index === stage ? "active" : "pending"]);
  };

  const t = ctx.claudeTranscript(sessionUuid(id), cwd, "33m");
  t.instruction(agentInstruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 4, {
      output: numbered([
        "# K9 PR Verification & Takeover Task",
        "",
        "You are verifying Pull Request #485 for `fernleaf/sprout-ios` in an isolated worktree.",
        "",
        "- **Title:** Add Lock Screen widget for next watering",
        "- **Author:** sokafor",
        "- **URL:** https://github.com/fernleaf/sprout-ios/pull/485",
        `- **Worktree:** \`${cwd}\``,
        `- **Dedicated Simulator UDID:** \`${udid}\``,
      ]),
      after: 0.4,
    })
    .thinking(
      "New WidgetKit surface: accessoryCircular and accessoryRectangular families backed by a NextWateringQuery in SproutKit. project.yml changed, so I have to audit it before building.",
      10
    )
    .tool("TodoWrite", todoInput(todos(0)), 13, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-485 10 "Reviewing diff"', description: "Report progress to K9" }, 16, {
      output: "Progress updated: pr-485 10% (Reviewing diff)",
      after: 0.6,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD --stat", description: "Show PR diff stat" }, 19, {
      output: [
        " Sprout/Resources/Localizable.xcstrings                      |  24 +++",
        " SproutKit/Sources/SproutKit/Widgets/NextWateringQuery.swift |  58 ++++++",
        " SproutKit/Tests/SproutKitTests/NextWateringQueryTests.swift |  87 +++++++++",
        " SproutWidgets/NextWateringProvider.swift                    |  74 ++++++++",
        " SproutWidgets/NextWateringWidget.swift                      | 112 +++++++++++",
        " SproutWidgets/SproutWidgetsBundle.swift                     |   3 +-",
        " project.yml                                                 |   6 +-",
        " 7 files changed, 361 insertions(+), 3 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD -- project.yml", description: "Audit project.yml changes" }, 24, {
      output: [
        "diff --git a/project.yml b/project.yml",
        "@@ -94,9 +94,9 @@ targets:",
        "   SproutWidgets:",
        "     type: app-extension",
        "     platform: iOS",
        "     deploymentTarget: \"17.0\"",
        "     sources:",
        "       - SproutWidgets",
        "     entitlements:",
        "       path: SproutWidgets/SproutWidgets.entitlements",
        "       properties:",
        "-        com.apple.security.application-groups: []",
        "+        com.apple.security.application-groups:",
        "+          - group.com.fernleaf.sprout",
      ].join("\n"),
      after: 0.5,
    })
    .say(
      "project.yml only adds the shared App Group to the widget entitlements so the extension can read the SwiftData store. Nothing executable changed; safe to build.",
      31
    )
    .tool("Read", { file_path: join(cwd, "SproutWidgets/NextWateringWidget.swift"), offset: 40, limit: 41 }, 35, {
      output: numbered(WIDGET_VIEW_LINES, 40),
      after: 0.3,
    })
    .tool("Bash", { command: 'grep -n "deploymentTarget" -A1 project.yml', description: "Check deployment targets" }, 44, {
      output: ["7:  deploymentTarget:", "8:    iOS: \"18.0\"", "--", "96:    deploymentTarget: \"17.0\""].join("\n"),
      after: 0.3,
    })
    .tool("Bash", { command: "git log --oneline -3 -- project.yml", description: "Show recent project.yml history" }, 48, {
      output: [
        `${short(sha("sprout-ios:pr-485:head"))} feat(widgets): share App Group with SproutWidgets`,
        `${appBump} build: raise Sprout deployment target to iOS 18.0`,
        `${short(sha("sprout-ios:swiftlint-0.59"))} build: pin SwiftLint 0.59.1 in project.yml`,
      ].join("\n"),
      after: 0.4,
    })
    .tool("TodoWrite", todoInput(todos(1)), 53, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-485 35 "Checks and simulator build"', description: "Report progress to K9" }, 55, {
      output: "Progress updated: pr-485 35% (Checks and simulator build)",
      after: 0.6,
    })
    .tool("Bash", { command: "make lint", description: "Run SwiftLint" }, 58, {
      output: "swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 221 files.",
      after: 19,
    })
    .tool("Bash", { command: simBuild(ctx, udid), description: "Build and install on the assigned iPhone Air", timeout: 900000 }, 80, {
      output: buildOutput(ctx, udid, "pr-485:head", 318.6, 1097).replace(
        "Ld Sprout.app/Sprout normal",
        "CompileSwiftSources normal arm64 com.apple.xcode.tools.swift.compiler (in target 'SproutWidgetsExtension' from project 'Sprout')\nLd Sprout.app/Sprout normal"
      ),
      after: 327,
    })
    .tool("TodoWrite", todoInput(todos(2)), 410, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool(
      "Bash",
      { command: xcTest(ctx, udid, ["SproutKitTests/NextWateringQueryTests", "SproutWidgetsTests"]), description: "Run widget query and timeline tests", timeout: 900000 },
      413,
      {
        output: [
          "Test Suite 'NextWateringQueryTests' passed at " + xcTime(ctx, "23m52s") + ".",
          "\t Executed 9 tests, with 0 failures (0 unexpected) in 0.412 (0.431) seconds",
          "Test Suite 'NextWateringProviderTests' passed at " + xcTime(ctx, "23m51s") + ".",
          "\t Executed 5 tests, with 0 failures (0 unexpected) in 1.207 (1.219) seconds",
          "Test Suite 'All tests' passed at " + xcTime(ctx, "23m51s") + ".",
          "\t Executed 14 tests, with 0 failures (0 unexpected) in 1.619 (1.650) seconds",
          "** TEST SUCCEEDED **",
        ].join("\n"),
        after: 138,
      }
    )
    .tool("TodoWrite", todoInput(todos(3)), 556, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-485 42 "Checking widget deployment target"', description: "Report progress to K9" }, 559, {
      output: "Progress updated: pr-485 42% (Checking widget deployment target)",
      after: 0.6,
    })
    .tool(
      "Bash",
      { command: "xcodebuild -showBuildSettings -scheme Sprout 2>/dev/null | grep -E '^Build settings for action|IPHONEOS_DEPLOYMENT_TARGET'", description: "Compare app and widget deployment targets" },
      563,
      {
        output: [
          "Build settings for action build and target Sprout:",
          "    IPHONEOS_DEPLOYMENT_TARGET = 18.0",
          "Build settings for action build and target SproutWidgetsExtension:",
          "    IPHONEOS_DEPLOYMENT_TARGET = 17.0",
          "Build settings for action build and target SproutKit:",
          "    IPHONEOS_DEPLOYMENT_TARGET = 18.0",
        ].join("\n"),
        after: 14,
      }
    )
    .thinking(
      `Sprout has required iOS 18.0 since ${appBump}, and a widget extension cannot be installed without its host app, so SproutWidgets at 17.0 only keeps dead code alive: the else branch of the #available(iOSApplicationExtension 18.0, *) check in NextWateringWidgetView.dropImage can never run. Raising the extension to 18.0 and deleting the drop.circle.fill fallback is the clean fix, but it changes project.yml and removes code sokafor wrote on purpose, so the maintainer should decide before I take it over.`,
      584
    )
    .say(
      `SproutWidgets still targets iOS 17.0 while the app has required 18.0 since ${appBump}, so the \`#available(iOSApplicationExtension 18.0, *)\` fallback in \`NextWateringWidgetView.dropImage\` (NextWateringWidget.swift:70) is unreachable. ${question} This edits project.yml and drops the \`drop.circle.fill\` fallback icon, so I'm confirming before applying it.`,
      604
    )
    .tool("Bash", { command: bumpCommand, description: "Raise SproutWidgets deployment target to iOS 18.0 and regenerate the project" }, 609);

  const runId = ctx.run({
    task: id,
    kind: "default",
    status: "running",
    requestedBy: "system",
    engine: "claude",
    created: "34m",
    started: "33m",
    headSha: head,
    transcript: t,
  });

  writeProgress(ctx, id, 42, "Checking widget deployment target", "23m40s");
  ctx.decisions(id, [
    triage(
      "34m",
      "[claude] New Lock Screen widget (accessoryCircular and accessoryRectangular) reading the shared SwiftData store; project.yml entitlements changed, QA on iPhone Air",
      head
    ),
    started("33m", runId, "default", "system", "claude", "PR #485"),
  ]);

  const steps: ClaudeStep[] = [
    { kind: "tool", name: "Bash", arg: "make sim-id SIMULATOR_UDID=D2B6E9F1-7C34-4A85-8F12-60E4A9C3B7D8 SIM_DESTINATION=…", result: ["** BUILD SUCCEEDED ** [318.6 sec]", `${BUNDLE_ID}: ${pid("pr-485:head")}`] },
    { kind: "tool", name: "Bash", arg: "xcodebuild test -scheme Sprout -only-testing:SproutKitTests/NextWateringQueryTests …", result: ["Executed 14 tests, with 0 failures (0 unexpected) in 1.619 (1.650) seconds", "** TEST SUCCEEDED **"] },
    screenTodos(todos(3)),
    { kind: "tool", name: "Bash", arg: 'k9 progress pr-485 42 "Checking widget deployment target"', result: ["Progress updated: pr-485 42% (Checking widget deployment target)"] },
    { kind: "tool", name: "Bash", arg: "xcodebuild -showBuildSettings -scheme Sprout | grep IPHONEOS_DEPLOYMENT_TARGET", result: ["Sprout: IPHONEOS_DEPLOYMENT_TARGET = 18.0", "SproutWidgetsExtension: IPHONEOS_DEPLOYMENT_TARGET = 17.0"] },
    {
      kind: "say",
      text: `SproutWidgets still targets iOS 17.0 while the app has required 18.0 since ${appBump}, so the #available(iOSApplicationExtension 18.0, *) fallback in NextWateringWidgetView.dropImage (NextWateringWidget.swift:70) is unreachable. ${question} This edits project.yml and drops the drop.circle.fill fallback icon, so I'm confirming before applying it.`,
    },
    { kind: "tool", name: "Bash", arg: bumpCommand },
  ];
  return rexSeed(
    id,
    label,
    claudeScreen({
      cwd,
      instruction: agentInstruction(ctx, id),
      steps,
      question: { title: "Do you want to proceed?", options, selected: 0 },
    })
  );
}

const LIGHT_CHIPS_LINES = [
  "import SwiftUI",
  "import SproutKit",
  "",
  "struct LightRequirementChips: View {",
  "    let requirements: [LightRequirement]",
  "",
  "    var body: some View {",
  "        ViewThatFits(in: .horizontal) {",
  "            HStack(spacing: 6) { chips }",
  "            VStack(alignment: .leading, spacing: 6) { chips }",
  "        }",
  "    }",
  "",
  "    private var chips: some View {",
  "        ForEach(requirements) { requirement in",
  "            Label(requirement.title, systemImage: requirement.symbolName)",
  "                .font(.subheadline.weight(.medium))",
  "                .padding(.horizontal, 10)",
  "                .padding(.vertical, 5)",
  "                .background(requirement.tint.opacity(0.16), in: Capsule())",
  "                .foregroundStyle(requirement.tint)",
  "                .accessibilityLabel(Text(\"Light: \\(requirement.title)\"))",
  "        }",
  "    }",
  "}",
];

function seedPr483(ctx: SeedContext): RexWindowSeed {
  const id = "pr-483";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-483:head");
  const patchId = verifyPatchId("sprout-ios:pr-483");
  const udid = SIM_IPHONE_17_PRO;
  const label = "PR #483";
  const openPlant = (plant: string, extra = "") =>
    `xcrun simctl terminate ${udid} ${BUNDLE_ID}; xcrun simctl launch ${udid} ${BUNDLE_ID} -SproutSeedFixture garden-12 -SproutOpenPlant "${plant}"${extra}`;

  const qaResult: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "ready_to_merge",
    simulator_udid: udid,
    summary:
      "Light requirement chips render under the plant name on Plant Detail for all 12 seeded species. SwiftLint, the simulator build, the 6 new LightRequirementTests and the full make test run (148 tests) pass, and the chips wrap onto a second line at Accessibility XXL without truncation.",
    visual_change: true,
    checks: [
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations, 0 serious in 219 files" },
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 176.3 s on iPhone 17 Pro" },
      { name: "LightRequirementTests", passed: true, notes: "6 tests, 0 failures" },
      { name: "make test", passed: true, notes: "148 tests, 0 failures" },
      { name: "Plant Detail on origin/main", passed: true, screenshot: "before-1.png", phase: "before", notes: "Monstera Deliciosa shows the watering and room rows only" },
      { name: "Plant Detail light chips", passed: true, screenshot: "after-1.png", phase: "after", notes: "Bright indirect and Avoid direct sun chips under the plant name" },
      { name: "Accessibility XXL Dynamic Type", passed: true, notes: "ViewThatFits falls back to the vertical stack; no truncation" },
      { name: "VoiceOver label", passed: true, notes: "Each chip reads \"Light: Bright indirect\" style labels" },
    ],
    screenshots: ["before-1.png", "after-1.png"],
    screenshot_pairs: [{ before: "before-1.png", after: "after-1.png", label: "Monstera Deliciosa plant detail before and after the light chips" }],
    needs_physical_device: false,
    risk: "low",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved:
        "Plant Detail never said how much light a plant needs, so people looked it up elsewhere before deciding where to put a new plant.",
      solution_summary:
        "Plant Detail now shows light requirement chips such as Bright indirect and Avoid direct sun under the plant name, taken from the species care profile.",
      problem_and_impact:
        "Care profiles already carried light data, but nothing in the app surfaced it. Every plant detail screen is affected.",
      scope_summary:
        "One new SwiftUI view, a LightRequirement enum in SproutKit with tests, two lines in PlantDetailView and 12 new localized strings.",
      files_changed: [
        "Sprout/Features/PlantDetail/LightRequirementChips.swift",
        "Sprout/Features/PlantDetail/PlantDetailView.swift",
        "SproutKit/Sources/SproutKit/Care/LightRequirement.swift",
        "SproutKit/Tests/SproutKitTests/LightRequirementTests.swift",
        "Sprout/Resources/Localizable.xcstrings",
      ],
      verified_highlights: [
        "Chips match the care profile for Monstera Deliciosa, ZZ Plant and Fiddle Leaf Fig on iPhone 17 Pro",
        "Accessibility XXL wraps the chips onto a second line",
        "148 unit tests pass, including the 6 new LightRequirementTests",
      ],
      unverified_gaps: ["German and Japanese strings were checked in the catalog only, not on screen"],
      review_caveats: [],
    },
    details_markdown: [
      "### What changed",
      "- `LightRequirement` maps `CareProfile.lightLevel` and `CareProfile.toleratesDirectSun` to at most two chips.",
      "- `LightRequirementChips` uses `ViewThatFits` so the row becomes a column at large text sizes.",
      "",
      "### Evidence",
      "- `before-1.png` / `after-1.png`: Monstera Deliciosa on origin/main and on the PR head.",
      "- At Accessibility XXL the two chips stack vertically; nothing is truncated.",
    ].join("\n"),
  };

  const verifyResult: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    simulator_udid: udid,
    summary:
      "Independent rebuild on iPhone 17 Pro confirms the light chips: Monstera Deliciosa shows Bright indirect and Avoid direct sun, ZZ Plant shows Low light tolerant. LightRequirementTests (6) and PlantDetailUITests (7) pass with no regressions on the watering and room rows.",
    visual_change: true,
    checks: [
      { name: "Simulator build (make sim-id)", passed: true, notes: "Clean DerivedData rebuild, 281.7 s" },
      { name: "LightRequirementTests", passed: true, notes: "6 tests, 0 failures" },
      { name: "PlantDetailUITests", passed: true, notes: "7 tests, 0 failures" },
      { name: "Independent Simulator verification", passed: true, screenshot: "verify-1.png", phase: "after", notes: "Monstera Deliciosa detail matches the care profile" },
    ],
    screenshots: ["verify-1.png"],
    screenshot_pairs: [{ before: "before-1.png", after: "verify-1.png", label: "Monstera Deliciosa plant detail, independent check" }],
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 483,
    title: "Plant detail: show light requirement chips",
    author: "lenaf",
    status: "ready_to_merge",
    created: "1h08m",
    updated: "16m",
    started: "41m",
    finished: "16m",
    lastActivity: "16m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-483",
      head_ref_name: "lena/light-chips",
      base_branch: "main",
      ...rexFields(id, label),
      simulator_udid: null,
      summary: verifyResult.summary,
      progress_percent: 100,
      progress_step: "Finished (ready_to_merge)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: JSON.stringify(iosChecks("pr-483:head")),
      mergeable: "MERGEABLE",
      merge_state_status: "CLEAN",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "APPROVED",
      blocker_tier: "ready",
      comment_slop_json: cleanSlop(ctx, 5, "16m"),
      verifier_verdict: "PASS",
      verifier_engine: "agy",
      verifier_summary: verifyResult.summary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const todos = (stage: number): Array<[string, string, TodoState]> => {
    const items: Array<[string, string]> = [
      ["Review diff and care profile mapping", "Reviewing diff and care profile mapping"],
      ["Lint and build main on iPhone 17 Pro (before-1)", "Building main for the before screenshot"],
      ["Build PR head and run LightRequirementTests", "Building PR head and running LightRequirementTests"],
      ["Verify chips, Dynamic Type and VoiceOver (after-1)", "Verifying chips, Dynamic Type and VoiceOver"],
      ["Run make test and write result.json", "Running make test and writing result.json"],
    ];
    return items.map(([text, active], index): [string, string, TodoState] => [text, active, index < stage ? "done" : index === stage ? "active" : "pending"]);
  };

  const qa = ctx.claudeTranscript(sessionUuid(id), cwd, "1h05m");
  qa.instruction(agentInstruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 4, {
      output: numbered([
        "# K9 PR Verification & Takeover Task",
        "",
        "You are verifying Pull Request #483 for `fernleaf/sprout-ios` in an isolated worktree.",
        "",
        "- **Title:** Plant detail: show light requirement chips",
        "- **Author:** lenaf",
        "- **URL:** https://github.com/fernleaf/sprout-ios/pull/483",
        `- **Worktree:** \`${cwd}\``,
        `- **Dedicated Simulator UDID:** \`${udid}\``,
      ]),
      after: 0.4,
    })
    .thinking("Visual PR on Plant Detail. I need a same-screen before/after pair for one plant, plus a large Dynamic Type pass because chips in an HStack tend to truncate.", 10)
    .tool("TodoWrite", todoInput(todos(0)), 12, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-483 10 "Reviewing diff"', description: "Report progress to K9" }, 15, {
      output: "Progress updated: pr-483 10% (Reviewing diff)",
      after: 0.6,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD --stat", description: "Show PR diff stat" }, 18, {
      output: [
        " Sprout/Features/PlantDetail/LightRequirementChips.swift   | 25 +++++",
        " Sprout/Features/PlantDetail/PlantDetailView.swift         |  9 ++-",
        " Sprout/Resources/Localizable.xcstrings                    | 36 +++++++",
        " SproutKit/Sources/SproutKit/Care/LightRequirement.swift   | 44 ++++++++",
        " SproutKit/Tests/SproutKitTests/LightRequirementTests.swift | 52 ++++++++++",
        " 5 files changed, 164 insertions(+), 2 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: join(cwd, "Sprout/Features/PlantDetail/LightRequirementChips.swift") }, 24, {
      output: numbered(LIGHT_CHIPS_LINES),
      after: 0.3,
    })
    .tool("Grep", { pattern: "lightLevel|toleratesDirectSun", path: join(cwd, "SproutKit/Sources"), output_mode: "content", "-n": true }, 33, {
      output: [
        "SproutKit/Sources/SproutKit/Care/CareProfile.swift:14:    public let lightLevel: LightLevel",
        "SproutKit/Sources/SproutKit/Care/CareProfile.swift:15:    public let toleratesDirectSun: Bool",
        "SproutKit/Sources/SproutKit/Care/LightRequirement.swift:21:        switch profile.lightLevel {",
        "SproutKit/Sources/SproutKit/Care/LightRequirement.swift:31:        if !profile.toleratesDirectSun && profile.lightLevel != .low {",
      ].join("\n"),
      after: 0.4,
    })
    .thinking("Mapping looks right: low light never also gets Avoid direct sun, so at most two chips. The VoiceOver label is set per chip. ViewThatFits handles wrapping, which I will confirm at Accessibility XXL.", 41)
    .tool("TodoWrite", todoInput(todos(1)), 46, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-483 35 "Checks and simulator build"', description: "Report progress to K9" }, 49, {
      output: "Progress updated: pr-483 35% (Checks and simulator build)",
      after: 0.6,
    })
    .tool("Bash", { command: "make lint", description: "Run SwiftLint" }, 52, {
      output: "swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 219 files.",
      after: 18,
    })
    .tool("Bash", { command: `git switch --detach origin/main && ${simBuild(ctx, udid)}`, description: "Build and install main on the assigned simulator", timeout: 900000 }, 74, {
      output: `HEAD is now at ${short(sha("sprout-ios:main"))} chore(release): 3.4.0 (412)\n${buildOutput(ctx, udid, "pr-483:main", 243.5, 1162)}`,
      after: 252,
    })
    .tool("Bash", { command: `${openPlant("Monstera Deliciosa")} && sleep 4 && xcrun simctl io ${udid} screenshot ${runPath(ctx, id, "before-1.png")}`, description: "Open Monstera detail and capture before screenshot" }, 330, {
      output: `${BUNDLE_ID}: ${pid("pr-483:before")}\nDetected file type 'PNG' from extension\nWrote screenshot to: ${runPath(ctx, id, "before-1.png")}`,
      after: 7.2,
    })
    .tool("TodoWrite", todoInput(todos(2)), 341, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: `git switch k9/pr-483 && ${simBuild(ctx, udid)}`, description: "Build and install the PR head", timeout: 900000 }, 344, {
      output: `Switched to branch 'k9/pr-483'\n${buildOutput(ctx, udid, "pr-483:head", 176.3, 1188)}`,
      after: 185,
    })
    .tool("Bash", { command: xcTest(ctx, udid, ["SproutKitTests/LightRequirementTests"]), description: "Run LightRequirementTests", timeout: 900000 }, 534, {
      output: [
        "Test Case '-[SproutKitTests.LightRequirementTests testBrightIndirectAvoidsDirectSun]' passed (0.003 seconds).",
        "Test Case '-[SproutKitTests.LightRequirementTests testFullSunHasSingleChip]' passed (0.001 seconds).",
        "Test Case '-[SproutKitTests.LightRequirementTests testLowLightNeverAddsAvoidDirectSun]' passed (0.001 seconds).",
        "Test Case '-[SproutKitTests.LightRequirementTests testMediumLightTitles]' passed (0.002 seconds).",
        "Test Case '-[SproutKitTests.LightRequirementTests testUnknownSpeciesHasNoChips]' passed (0.001 seconds).",
        "Test Case '-[SproutKitTests.LightRequirementTests testRequirementsAreOrderedByLevel]' passed (0.001 seconds).",
        "\t Executed 6 tests, with 0 failures (0 unexpected) in 0.009 (0.014) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 94,
    })
    .tool("TodoWrite", todoInput(todos(3)), 632, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-483 65 "Simulator UI verification and screenshots"', description: "Report progress to K9" }, 635, {
      output: "Progress updated: pr-483 65% (Simulator UI verification and screenshots)",
      after: 0.6,
    })
    .tool("Bash", { command: `${openPlant("Monstera Deliciosa")} && sleep 4 && xcrun simctl io ${udid} screenshot ${runPath(ctx, id, "after-1.png")}`, description: "Capture after screenshot on the same screen" }, 638, {
      output: `${BUNDLE_ID}: ${pid("pr-483:after")}\nDetected file type 'PNG' from extension\nWrote screenshot to: ${runPath(ctx, id, "after-1.png")}`,
      after: 7.1,
    })
    .tool(
      "Bash",
      {
        command: `${openPlant("Monstera Deliciosa", " -UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXL")} && sleep 4 && xcrun simctl io ${udid} screenshot /tmp/pr-483-xxl.png`,
        description: "Check chip wrapping at Accessibility XXL",
      },
      652,
      { output: `${BUNDLE_ID}: ${pid("pr-483:xxl")}\nDetected file type 'PNG' from extension\nWrote screenshot to: /tmp/pr-483-xxl.png`, after: 7.4 }
    )
    .say("At Accessibility XXL the two chips stack vertically under the name and nothing truncates. ZZ Plant shows a single Low light tolerant chip, as the mapping intends.", 668)
    .tool("TodoWrite", todoInput(todos(4)), 672, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: "make test", description: "Run the unit test suite", timeout: 900000 }, 675, {
      output: [
        "Test Suite 'SproutKitTests.xctest' passed at " + xcTime(ctx, "46m57s") + ".",
        "\t Executed 121 tests, with 0 failures (0 unexpected) in 4.882 (5.104) seconds",
        "Test Suite 'SproutTests.xctest' passed at " + xcTime(ctx, "46m56s") + ".",
        "\t Executed 27 tests, with 0 failures (0 unexpected) in 2.317 (2.401) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 412,
    })
    .tool("Bash", { command: "python3 scripts/check-localizations.py", description: "Check the new strings in every locale" }, 1094, {
      output: "Localizable.xcstrings: 418 keys, 4 locales (en, de, ja, es)\n12 new keys in this branch, 0 missing translations, 0 stale",
      after: 2.4,
    })
    .thinking(
      "Everything the PR claims holds up and nothing needs a takeover fix. The German and Japanese chip strings exist in the catalog; I only looked at English on screen, which goes in unverified_gaps.",
      1103
    )
    .tool("Bash", { command: 'k9 progress pr-483 95 "Writing result.json"', description: "Report progress to K9" }, 1360, {
      output: "Progress updated: pr-483 95% (Writing result.json)",
      after: 0.6,
    })
    .tool(
      "Bash",
      {
        command: `cat > ${runPath(ctx, id, "result.json")}.tmp <<'JSON'\n${JSON.stringify(qaResult, null, 2)}\nJSON\nmv ${runPath(ctx, id, "result.json")}.tmp ${runPath(ctx, id, "result.json")}`,
        description: "Write result atomically",
      },
      1371,
      { output: "", after: 0.3 }
    )
    .say(
      "PR #483 is ready to merge. The light chips match the care profile on iPhone 17 Pro (`before-1.png` / `after-1.png` for Monstera Deliciosa), wrap correctly at Accessibility XXL, and read as \"Light: …\" in VoiceOver. Lint, the 6 new LightRequirementTests and all 148 unit tests pass. No fixes were needed.",
      1384
    );

  const qaRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "1h08m",
    started: "1h05m",
    finished: "41m50s",
    headSha: head,
    result: qaResult,
    transcript: qa,
  });

  const verifyCwd = cwd;
  const v = ctx.agyTranscript(sessionUuid(`${id}:verify`), verifyCwd, "41m");
  v.instruction(agentInstruction(ctx, id))
    .respond(6, { thinking: "Independent verification of PR #483. Start with the prompt.", tools: [viewFile(runPath(ctx, id, "PROMPT.md"), "Read the verification prompt")] })
    .result(7, "# K9 Independent Verification Task (Author != Verifier)\n\nYou are acting as an **independent verifier** with a fresh context for PR #483 in `fernleaf/sprout-ios`. You did NOT author this change.")
    .respond(13, { tools: [runCommand('k9 progress pr-483 10 "Independent diff review"', verifyCwd)] })
    .result(14, "Progress updated: pr-483 10% (Independent diff review)", { exitCode: 0 })
    .respond(19, { tools: [runCommand("git diff origin/main...HEAD --stat", verifyCwd)] })
    .result(20, " 5 files changed, 164 insertions(+), 2 deletions(-)", { exitCode: 0 })
    .respond(28, {
      thinking: "The author agent already captured before-1. I will rebuild from clean DerivedData so nothing from the QA build leaks in, then check two species with different light profiles.",
      tools: [viewFile(join(verifyCwd, "SproutKit/Sources/SproutKit/Care/LightRequirement.swift"))],
    })
    .result(29, "public enum LightRequirement: String, CaseIterable, Identifiable, Sendable {\n    case brightIndirect\n    case mediumLight\n    case lowLightTolerant\n    case fullSun\n    case avoidDirectSun")
    .respond(40, { tools: [runCommand(`rm -rf "${derivedPath(ctx, udid)}/Build" && ${simBuild(ctx, udid)}`, verifyCwd, "Clean rebuild on iPhone 17 Pro")] })
    .result(326, "** BUILD SUCCEEDED ** [281.7 sec]", { exitCode: 0 })
    .respond(334, { tools: [runCommand(xcTest(ctx, udid, ["SproutKitTests/LightRequirementTests", "SproutUITests/PlantDetailUITests"]), verifyCwd)] })
    .result(702, "Executed 13 tests, with 0 failures (0 unexpected) in 96.204 (96.881) seconds\n** TEST SUCCEEDED **", { exitCode: 0 })
    .respond(710, { tools: [runCommand(`${openPlant("Monstera Deliciosa")} && sleep 4 && xcrun simctl io ${udid} screenshot ${runPath(ctx, id, "verify-1.png")}`, verifyCwd)] })
    .result(718, `Wrote screenshot to: ${runPath(ctx, id, "verify-1.png")}`, { exitCode: 0 })
    .respond(724, { tools: [runCommand(`${openPlant("ZZ Plant")} && sleep 4 && xcrun simctl io ${udid} screenshot /tmp/pr-483-zz.png`, verifyCwd)] })
    .result(732, "Wrote screenshot to: /tmp/pr-483-zz.png", { exitCode: 0 })
    .respond(1480, { content: "Both species match their care profiles. Writing the verdict.", tools: [writeFile(`${runPath(ctx, id, "result.json")}.tmp`, JSON.stringify(verifyResult, null, 2), "Write verification result")] })
    .result(1481, `Created file ${runPath(ctx, id, "result.json")}.tmp`)
    .respond(1484, { tools: [runCommand(`mv ${runPath(ctx, id, "result.json")}.tmp ${runPath(ctx, id, "result.json")}`, verifyCwd)] })
    .result(1485, "", { exitCode: 0 })
    .respond(1490, { content: `Verdict PASS. ${verifyResult.summary}` });

  const verifyRun = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "41m50s",
    started: "41m",
    finished: "16m",
    headSha: head,
    patchId,
    verdict: "PASS",
    result: verifyResult,
    transcript: v,
  });

  ctx.result(id, qaResult, "result-prior.json");
  ctx.result(id, verifyResult);
  ctx.screenshot(id, "before-1.png", "plant-detail-before.png");
  ctx.screenshot(id, "after-1.png", "plant-detail-after.png");
  ctx.screenshot(id, "verify-1.png", "plant-detail-after.png");
  const qaHistory = ctx.historyResult(id, qaRun, "default", qaResult);
  ctx.screenshot(id, "before-1.png", "plant-detail-before.png", qaHistory);
  ctx.screenshot(id, "after-1.png", "plant-detail-after.png", qaHistory);
  const verifyHistory = ctx.historyResult(id, verifyRun, "verify", verifyResult);
  ctx.screenshot(id, "verify-1.png", "plant-detail-after.png", verifyHistory);
  ctx.report(id);

  ctx.decisions(id, [
    triage("1h08m", "[claude] Adds light requirement chips to Plant Detail from the species care profile; visual change, QA with before/after on iPhone 17 Pro", head),
    started("1h05m", qaRun, "default", "system", "claude", label),
    completed("41m50s", "default", qaResult, 2),
    autoVerify("41m50s", "default", head),
    queueVerifier("41m50s", "claude", "agy"),
    started("41m", verifyRun, "verify", "autonomy", "agy", `${label} · Verify`),
    verdict("16m", "PASS", verifyResult.summary, "agy", head, patchId),
    slopDecision("16m", 5),
  ]);

  const steps: AgyStep[] = [
    { kind: "say", text: "Independent verification of PR #483 on iPhone 17 Pro from a clean DerivedData build." },
    { kind: "tool", title: "Clean rebuild on iPhone 17 Pro", detail: "make sim-id SIMULATOR_UDID=8F3C2A1E-5B7D-4E9A-A6C1-2D4F6B8E0A13 …", result: ["** BUILD SUCCEEDED ** [281.7 sec]"] },
    { kind: "tool", title: "xcodebuild test -only-testing:SproutKitTests/LightRequirementTests -only-testing:SproutUITests/PlantDetailUITests", result: ["Executed 13 tests, with 0 failures (0 unexpected) in 96.204 (96.881) seconds", "** TEST SUCCEEDED **"] },
    { kind: "tool", title: "Capture verify-1.png (Monstera Deliciosa)", result: ["Wrote screenshot to: verify-1.png"] },
    { kind: "tool", title: "Check ZZ Plant detail", result: ["Wrote screenshot to: /tmp/pr-483-zz.png"] },
    {
      kind: "plan",
      items: [
        { text: "Read prompt and diff", done: true },
        { text: "Clean rebuild", done: true },
        { text: "LightRequirementTests and PlantDetailUITests", done: true },
        { text: "Simulator check of two light profiles", done: true },
        { text: "Write result.json", done: true },
      ],
    },
    { kind: "tool", title: "result.json", detail: "Write verification result", result: ["verifier_verdict: PASS"] },
    { kind: "say", text: `Verdict PASS. ${verifyResult.summary}` },
  ];
  return rexSeed(id, label, agyScreen({ workspace: cwd, model: AGY_MODEL, steps }), { final: true });
}

const THUMBNAIL_CACHE_LINES = [
  "import Foundation",
  "import ImageIO",
  "import UIKit",
  "",
  "public final class ThumbnailCache: @unchecked Sendable {",
  "    public enum Size: String, Sendable { case grid, detail }",
  "",
  "    private let directory: URL",
  "    private let memory = NSCache<NSString, UIImage>()",
  "",
  "    public init(directory: URL) {",
  "        self.directory = directory",
  "        memory.countLimit = 200",
  "    }",
  "",
  "    func key(for photoID: UUID, size: Size) -> String {",
  "        \"\\(photoID.hashValue)-\\(size.rawValue)\"",
  "    }",
  "",
  "    public func thumbnail(for photo: PhotoSnapshot, size: Size) async throws -> UIImage {",
  "        let key = key(for: photo.id, size: size)",
  "        if let cached = memory.object(forKey: key as NSString) { return cached }",
  "        let url = directory.appending(path: key).appendingPathExtension(\"heic\")",
  "        if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {",
  "            memory.setObject(image, forKey: key as NSString)",
  "            return image",
  "        }",
  "        let image = try await HEICEncoder.thumbnail(of: photo.fileURL, maxPixel: size.maxPixel)",
  "        try HEICEncoder.write(image, to: url, quality: 0.72)",
  "        memory.setObject(image, forKey: key as NSString)",
  "        return image",
  "    }",
];

function seedPr481(ctx: SeedContext): void {
  const id = "pr-481";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-481:head");
  const qaSha = sha("sprout-ios:pr-481:local-qa");
  const followSha = sha("sprout-ios:pr-481:local-followup");
  const qaPatch = verifyPatchId("sprout-ios:pr-481:qa");
  const followPatch = verifyPatchId("sprout-ios:pr-481:followup");
  const label = "PR #481";
  const udid = SIM_IPHONE_17;
  const verifyUdid = SIM_IPHONE_17_PRO;
  const sessionId = sessionUuid(id);
  const cacheLog = (hits: number, misses: number, seconds: string, at: string) =>
    `${xcTime(ctx, at)} Sprout[${pid("pr-481:grid")}:1f3a] [com.fernleaf.sprout:ThumbnailCache] grid load photos=48 memoryHit=0 diskHit=${hits} encoded=${misses} in ${seconds}s`;
  const openGrid = `xcrun simctl terminate ${udid} ${BUNDLE_ID}; xcrun simctl launch ${udid} ${BUNDLE_ID} -SproutSeedFixture garden-48-photos -SproutOpenPlant "Fiddle Leaf Fig" -SproutOpenPhotos`;
  const logCommand = `sleep 6 && xcrun simctl spawn ${udid} log show --last 1m --style compact --predicate 'subsystem == "com.fernleaf.sprout" AND category == "ThumbnailCache"' | tail -n 1`;
  const keyFix = `Keyed HEIC thumbnails by photo.id.uuidString instead of hashValue, which Swift reseeds on every launch, so the disk cache missed after each relaunch and re-encoded all 48 thumbnails (commit ${short(qaSha)})`;
  const purgeFix = `Emptied the in-memory thumbnail NSCache on UIApplication.didReceiveMemoryWarningNotification at the maintainer's request; HEIC files on disk are kept (commit ${short(followSha)})`;
  const message =
    "Before this ships, release the decoded thumbnails when the app gets a memory warning. On the 48-photo garden the NSCache sits around 38 MB and the grid never trims it. The disk cache can stay as it is.";

  const files = [
    "SproutKit/Sources/SproutKit/Photos/ThumbnailCache.swift",
    "SproutKit/Sources/SproutKit/Photos/PhotoStore.swift",
    "SproutKit/Tests/SproutKitTests/ThumbnailCacheTests.swift",
    "Sprout/Features/Photos/PhotoGridView.swift",
  ];
  const card = (fixes: number) => ({
    verdict: "merge" as const,
    risk_level: "medium" as const,
    problem_solved:
      "Photo grids decoded every full-size photo on each scroll, so gardens with many photos stuttered and kept hundreds of megabytes of images alive.",
    solution_summary:
      "Photos now get HEIC thumbnails cached on disk and in memory; the grid loads them instead of the originals, and the cache survives relaunches.",
    problem_and_impact:
      "Every Garden and Plant Detail photo grid is affected. On the 48-photo fixture the first load took 2.9 s and repeated on every launch before the takeover fix.",
    scope_summary: `New ThumbnailCache in SproutKit, PhotoStore and PhotoGridView wired to it, ThumbnailCacheTests; ${fixes} takeover fix${fixes === 1 ? "" : "es"} on top.`,
    files_changed: files,
    verified_highlights: [
      "Relaunch serves 48/48 grid thumbnails from disk with no re-encode",
      "ThumbnailCacheTests and the full make test run pass",
    ],
    unverified_gaps: ["Thumbnail quality on a physical device with HDR photos"],
    review_caveats: ["Deleting a photo leaves its HEIC thumbnail on disk until the 7-day sweep"],
  });

  const qaResult: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "took_over_and_fixed",
    simulator_udid: udid,
    summary:
      "HEIC thumbnails work, but the disk cache missed on every relaunch because keys used UUID.hashValue. Fixed by keying on uuidString; relaunch now serves 48/48 thumbnails from disk and ThumbnailCacheTests plus make test pass.",
    visual_change: true,
    fixes_applied_by_agent: [keyFix],
    local_commit_sha: qaSha,
    checks: [
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations in 216 files" },
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED on iPhone 17" },
      { name: "Disk cache across relaunch (PR head)", passed: false, notes: "diskHit=0 encoded=48 on second launch" },
      { name: "Disk cache across relaunch (after fix)", passed: true, notes: "diskHit=48 encoded=0 in 0.21 s" },
      { name: "Photo grid renders HEIC thumbnails", passed: true, screenshot: "after-1.png", phase: "after", notes: "Fiddle Leaf Fig photo grid, no placeholders after scroll" },
      { name: "ThumbnailCacheTests", passed: true, notes: "6 tests, 0 failures" },
      { name: "make test", passed: true, notes: "154 tests, 0 failures" },
    ],
    screenshots: ["after-1.png"],
    screenshot_pairs: [],
    risk: "medium",
    decision_card: card(1),
  };

  const verify1: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS+NOTES",
    simulator_udid: verifyUdid,
    summary:
      "Independent check on iPhone 17 Pro: relaunch serves 48/48 grid thumbnails from disk and ThumbnailCacheTests pass. Note: the in-memory NSCache holds about 38 MB of decoded thumbnails on the 48-photo fixture and is never purged on memory warning.",
    visual_change: true,
    checks: [
      { name: "Clean rebuild (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 268.2 s" },
      { name: "Relaunch disk cache", passed: true, notes: "diskHit=48 encoded=0" },
      { name: "Photo grid", passed: true, screenshot: "verify-1.png", phase: "after", notes: "Thumbnails render sharp at 3x" },
      { name: "Memory footprint", passed: true, notes: "Sprout at 212 MB with the grid open; NSCache about 38 MB, never trimmed" },
    ],
    screenshots: ["verify-1.png"],
    screenshot_pairs: [],
  };

  const orphan: InterrogateFinding = {
    severity: "low",
    title: "Deleting a photo leaves its HEIC thumbnail on disk until the 7-day sweep",
    command: 'grep -n "func delete(_ photo" -A 12 SproutKit/Sources/SproutKit/Photos/PhotoStore.swift | grep -c thumbnail',
    file: "SproutKit/Sources/SproutKit/Photos/PhotoStore.swift",
    line: 58,
    recommendation: "Call thumbnails.remove(photoID:) in PhotoStore.delete(_:) so the grid and detail HEIC files go with the photo.",
  };
  const race: InterrogateFinding = {
    severity: "medium",
    title: "Concurrent requests for the same photo can write a truncated HEIC",
    command: `xcodebuild test -scheme Sprout -destination "platform=iOS Simulator,id=${verifyUdid}" -only-testing:SproutKitTests/ThumbnailCacheTests/testConcurrentRequestsShareOneEncode -quiet`,
    file: "SproutKit/Sources/SproutKit/Photos/ThumbnailCache.swift",
    line: 29,
    recommendation: "Coalesce in-flight encodes per key.",
  };
  const interrogateAgent: Result = {
    task_id: id,
    kind: "pr_interrogate",
    engine: "agy",
    status: "ready_to_merge",
    summary:
      "Two claims: deleted photos leave HEIC thumbnails behind until the weekly sweep, and parallel requests for one photo might write a truncated file. No crash or data loss paths found.",
    interrogate_findings: [orphan, race],
  };
  const reproduced: InterrogateFinding = { ...orphan, output: "0", exit_code: 1 };
  const interrogateEnd = "21h28m";

  const followResult: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "took_over_and_fixed",
    simulator_udid: udid,
    summary:
      "ThumbnailCache now empties its NSCache on memory warning while keeping the HEIC files on disk; ThumbnailCacheTests (7) and make test (155) pass and the grid refills 48/48 from disk.",
    reply: `Done in \`${short(followSha)}\`: \`ThumbnailCache\` observes \`UIApplication.didReceiveMemoryWarningNotification\` and calls \`memory.removeAllObjects()\`. The HEIC files on disk stay, so the grid refills from disk without re-encoding (48/48 disk hits after the purge). Added \`ThumbnailCacheTests.testMemoryWarningEmptiesMemoryCache\`; all 7 ThumbnailCacheTests and \`make test\` (155) pass. The orphaned-thumbnail note from the interrogation is still open; the 7-day sweep removes those files.`,
    visual_change: false,
    visual_skip_reason: "Memory cache purge has no visible UI change; verified with a unit test and the ThumbnailCache log after relaunch.",
    fixes_applied_by_agent: [keyFix, purgeFix],
    local_commit_sha: followSha,
    checks: [
      { name: "ThumbnailCacheTests", passed: true, notes: "7 tests, 0 failures" },
      { name: "make test", passed: true, notes: "155 tests, 0 failures" },
      { name: "Grid reload after purge", passed: true, notes: "diskHit=48 encoded=0" },
    ],
    screenshots: [],
    screenshot_pairs: [],
    risk: "medium",
    decision_card: card(2),
  };

  const verify2: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "took_over_and_fixed",
    verifier_verdict: "PASS+NOTES",
    simulator_udid: verifyUdid,
    summary:
      "Independent check of both takeover commits on iPhone 17 Pro: thumbnails survive relaunch (48/48 from disk) and a simulated memory warning drops Sprout from 212 MB to 176 MB with the grid refilling from disk. Note: deleted photos still leave HEIC thumbnails until the 7-day sweep.",
    visual_change: true,
    checks: [
      { name: "Clean rebuild (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 259.4 s" },
      { name: "ThumbnailCacheTests", passed: true, notes: "7 tests, 0 failures" },
      { name: "Memory warning purge", passed: true, notes: "212 MB to 176 MB, grid refilled with diskHit=48" },
      { name: "Photo grid", passed: true, screenshot: "verify-1.png", phase: "after", notes: "Thumbnails render after purge" },
    ],
    screenshots: ["verify-1.png"],
    screenshot_pairs: [],
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 481,
    title: "Cache plant photos as HEIC thumbnails",
    author: "tkowalski",
    status: "took_over_and_fixed",
    created: "22h41m",
    updated: "20h58m",
    started: "21h16m",
    finished: "20h58m",
    lastActivity: "20h58m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-481",
      head_ref_name: "tk/heic-thumbnails",
      base_branch: "main",
      simulator_udid: null,
      summary: verify2.summary,
      progress_percent: 100,
      progress_step: "Finished (took_over_and_fixed)",
      live_activity: null,
      fixes_json: JSON.stringify([keyFix, purgeFix]),
      ci_status: "passing",
      ci_checks_json: JSON.stringify(iosChecks("pr-481:head")),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "REVIEW_REQUIRED",
      blocker_tier: "ready",
      comment_slop_json: cleanSlop(ctx, 4, "20h58m"),
      verifier_verdict: "PASS+NOTES",
      verifier_engine: "agy",
      verifier_summary: verify2.summary,
      verified_head_sha: followSha,
      verified_patch_id: followPatch,
      interrogate_report_json: JSON.stringify({
        engine: "agy",
        summary: `[K9 reproduced 1/2 claimed finding(s)] ${interrogateAgent.summary}`,
        findings: [reproduced],
        dropped: [{ title: race.title, reason: "command exited 0" }],
        headSha: qaSha,
        generatedAt: ctx.iso(interrogateEnd),
        outdated: true,
        fix: null,
      }),
    },
  });

  const todos = (stage: number): Array<[string, string, TodoState]> => {
    const items: Array<[string, string]> = [
      ["Review ThumbnailCache and PhotoStore changes", "Reviewing ThumbnailCache and PhotoStore changes"],
      ["Build on iPhone 17 and check the cache across relaunch", "Checking the cache across relaunch"],
      ["Fix cache key and re-verify (after-1)", "Fixing the cache key and re-verifying"],
      ["Run ThumbnailCacheTests and make test", "Running ThumbnailCacheTests and make test"],
      ["Commit and write result.json", "Committing and writing result.json"],
    ];
    return items.map(([text, active], index): [string, string, TodoState] => [text, active, index < stage ? "done" : index === stage ? "active" : "pending"]);
  };
  const cachePath = join(cwd, "SproutKit/Sources/SproutKit/Photos/ThumbnailCache.swift");
  const testsPath = join(cwd, "SproutKit/Tests/SproutKitTests/ThumbnailCacheTests.swift");

  const t = ctx.claudeTranscript(sessionId, cwd, "22h36m");
  t.instruction(agentInstruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 4, {
      output: numbered([
        "# K9 PR Verification & Takeover Task",
        "",
        "You are verifying Pull Request #481 for `fernleaf/sprout-ios` in an isolated worktree.",
        "",
        "- **Title:** Cache plant photos as HEIC thumbnails",
        "- **Author:** tkowalski",
        "- **URL:** https://github.com/fernleaf/sprout-ios/pull/481",
        `- **Worktree:** \`${cwd}\``,
        `- **Dedicated Simulator UDID:** \`${udid}\``,
      ]),
      after: 0.4,
    })
    .thinking("Performance PR: a disk and memory thumbnail cache. The interesting checks are cache keys, invalidation and whether the cache actually hits after a relaunch.", 10)
    .tool("TodoWrite", todoInput(todos(0)), 12, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-481 10 "Reviewing diff"', description: "Report progress to K9" }, 15, {
      output: "Progress updated: pr-481 10% (Reviewing diff)",
      after: 0.6,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD --stat", description: "Show PR diff stat" }, 18, {
      output: [
        " Sprout/Features/Photos/PhotoGridView.swift               | 12 +-",
        " SproutKit/Sources/SproutKit/Photos/PhotoStore.swift      | 21 ++-",
        " SproutKit/Sources/SproutKit/Photos/ThumbnailCache.swift  | 96 ++++++++++",
        " SproutKit/Tests/SproutKitTests/ThumbnailCacheTests.swift | 74 ++++++++",
        " 4 files changed, 189 insertions(+), 14 deletions(-)",
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: cachePath, limit: 33 }, 24, { output: numbered(THUMBNAIL_CACHE_LINES), after: 0.3 })
    .thinking(
      "key(for:size:) uses photoID.hashValue. Since Swift 4.2 hashValue is randomly seeded per process, so the on-disk file name changes on every launch: the disk cache can only hit within one process lifetime, and old files pile up until the sweep. I expect encoded=48 on every cold launch. Let me prove it on the simulator before touching code.",
      33
    )
    .tool("TodoWrite", todoInput(todos(1)), 40, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: 'k9 progress pr-481 35 "Checks and simulator build"', description: "Report progress to K9" }, 42, {
      output: "Progress updated: pr-481 35% (Checks and simulator build)",
      after: 0.6,
    })
    .tool("Bash", { command: `make lint && ${simBuild(ctx, udid)}`, description: "Lint, then build and install on iPhone 17", timeout: 900000 }, 45, {
      output: `swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 216 files.\n${buildOutput(ctx, udid, "pr-481:head", 214.7, 1170)}`,
      after: 238,
    })
    .tool("Bash", { command: `${openGrid} && ${logCommand}`, description: "Open the photo grid and read the cache log" }, 290, {
      output: `${BUNDLE_ID}: ${pid("pr-481:launch-1")}\n${cacheLog(0, 48, "2.91", "22h31m02s")}`,
      after: 9.4,
    })
    .tool("Bash", { command: `${openGrid} && ${logCommand}`, description: "Relaunch and read the cache log again" }, 305, {
      output: `${BUNDLE_ID}: ${pid("pr-481:launch-2")}\n${cacheLog(0, 48, "2.87", "22h30m47s")}`,
      after: 9.3,
    })
    .say("Confirmed: the second launch re-encodes all 48 thumbnails (diskHit=0) because the cache key changes with every process. Taking this over.", 318)
    .tool("TodoWrite", todoInput(todos(2)), 321, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool(
      "Edit",
      {
        file_path: cachePath,
        old_string: "        \"\\(photoID.hashValue)-\\(size.rawValue)\"",
        new_string: "        \"\\(photoID.uuidString)-\\(size.rawValue)\"",
      },
      326,
      { output: claudeEdited(cachePath, ["    func key(for photoID: UUID, size: Size) -> String {", "        \"\\(photoID.uuidString)-\\(size.rawValue)\"", "    }"], 16), after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: testsPath,
        old_string: "    func testDiskHitAfterMemoryEviction() async throws {",
        new_string:
          "    func testKeyIsStableAcrossProcesses() {\n        let id = UUID(uuidString: \"6F1C2B9A-3D4E-4F50-8A61-7B2C3D4E5F60\")!\n        XCTAssertEqual(cache.key(for: id, size: .grid), \"6F1C2B9A-3D4E-4F50-8A61-7B2C3D4E5F60-grid\")\n    }\n\n    func testDiskHitAfterMemoryEviction() async throws {",
      },
      333,
      { output: claudeEdited(testsPath, ["    func testKeyIsStableAcrossProcesses() {", "        let id = UUID(uuidString: \"6F1C2B9A-3D4E-4F50-8A61-7B2C3D4E5F60\")!", "        XCTAssertEqual(cache.key(for: id, size: .grid), \"6F1C2B9A-3D4E-4F50-8A61-7B2C3D4E5F60-grid\")", "    }"], 41), after: 0.3 }
    )
    .tool("Bash", { command: `${simBuild(ctx, udid)} && ${openGrid} && sleep 8 && ${openGrid} && ${logCommand}`, description: "Rebuild, launch twice and read the cache log", timeout: 900000 }, 340, {
      output: `${buildOutput(ctx, udid, "pr-481:fix", 71.2, 1201)}\n${BUNDLE_ID}: ${pid("pr-481:launch-3")}\n${BUNDLE_ID}: ${pid("pr-481:launch-4")}\n${cacheLog(48, 0, "0.21", "22h28m32s")}`,
      after: 104,
    })
    .tool("Bash", { command: `xcrun simctl io ${udid} screenshot ${runPath(ctx, id, "after-1.png")}`, description: "Capture the photo grid" }, 450, {
      output: `Detected file type 'PNG' from extension\nWrote screenshot to: ${runPath(ctx, id, "after-1.png")}`,
      after: 1.2,
    })
    .tool("TodoWrite", todoInput(todos(3)), 455, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool("Bash", { command: `${xcTest(ctx, udid, ["SproutKitTests/ThumbnailCacheTests"])} && make test`, description: "Run ThumbnailCacheTests and the unit suite", timeout: 900000 }, 458, {
      output: [
        "Test Case '-[SproutKitTests.ThumbnailCacheTests testKeyIsStableAcrossProcesses]' passed (0.001 seconds).",
        "\t Executed 6 tests, with 0 failures (0 unexpected) in 1.884 (1.902) seconds",
        "** TEST SUCCEEDED **",
        "Test Suite 'SproutKitTests.xctest' passed.",
        "\t Executed 127 tests, with 0 failures (0 unexpected) in 6.413 (6.702) seconds",
        "Test Suite 'SproutTests.xctest' passed.",
        "\t Executed 27 tests, with 0 failures (0 unexpected) in 2.291 (2.377) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 486,
    })
    .tool("TodoWrite", todoInput(todos(4)), 950, { output: TASK_LIST_SAVED, after: 0.2 })
    .tool(
      "Bash",
      {
        command: `git add -A && git commit -m "fix(photos): key HEIC thumbnails by photo UUID" -m "UUID.hashValue is reseeded per launch, so every relaunch missed the disk cache." --trailer "Co-authored-by: Tomasz Kowalski <tkowalski@users.noreply.github.com>"`,
        description: "Commit the takeover fix",
      },
      954,
      { output: `[k9/pr-481 ${short(qaSha)}] fix(photos): key HEIC thumbnails by photo UUID\n 2 files changed, 6 insertions(+), 1 deletion(-)`, after: 0.8 }
    )
    .tool("Bash", { command: 'k9 progress pr-481 95 "Writing result.json"', description: "Report progress to K9" }, 958, {
      output: "Progress updated: pr-481 95% (Writing result.json)",
      after: 0.6,
    })
    .tool(
      "Bash",
      {
        command: `cat > ${runPath(ctx, id, "result.json")}.tmp <<'JSON'\n${JSON.stringify(qaResult, null, 2)}\nJSON\nmv ${runPath(ctx, id, "result.json")}.tmp ${runPath(ctx, id, "result.json")}`,
        description: "Write result atomically",
      },
      1290,
      { output: "", after: 0.3 }
    )
    .say(
      `Took over PR #481. The HEIC thumbnails themselves are fine, but \`ThumbnailCache.key(for:size:)\` used \`UUID.hashValue\`, which is reseeded every launch, so the disk cache never hit after a relaunch (diskHit=0, encoded=48, 2.9 s). Committed \`${short(qaSha)}\` switching to \`uuidString\`; relaunch now serves 48/48 from disk in 0.21 s. ThumbnailCacheTests (6) and make test (154) pass.`,
      1305
    );

  const fu = 4140;
  t.instruction(agentInstruction(ctx, id), fu)
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, fu + 4, {
      output: numbered([
        "# K9 Screenshot & Maintainer Follow-Up Task",
        "",
        "You are continuing work on PR #481 (`pr-481`) for `fernleaf/sprout-ios` based on follow-up feedback and any attached images or Simulator screenshots from the maintainer.",
        "",
        "- **Target:** PR #481",
        "- **Title:** Cache plant photos as HEIC thumbnails",
        `- **Branch:** \`k9/pr-481\``,
        "",
        "## Maintainer Message",
        "",
        message,
      ]),
      after: 0.4,
    })
    .thinking(
      "The verifier flagged the same thing: NSCache is never trimmed. NSCache does evict under system pressure on its own, but not reliably before a jetsam on older devices, and the maintainer wants an explicit purge. Observe didReceiveMemoryWarningNotification in ThumbnailCache and keep the disk files.",
      fu + 11
    )
    .tool(
      "Edit",
      {
        file_path: cachePath,
        old_string: "        memory.countLimit = 200\n    }",
        new_string:
          "        memory.countLimit = 200\n        memoryWarning = NotificationCenter.default.addObserver(\n            forName: UIApplication.didReceiveMemoryWarningNotification,\n            object: nil,\n            queue: .main\n        ) { [memory] _ in\n            memory.removeAllObjects()\n        }\n    }\n\n    deinit {\n        memoryWarning.map(NotificationCenter.default.removeObserver)\n    }",
      },
      fu + 22,
      {
        output: claudeEdited(
          cachePath,
          [
            "        memory.countLimit = 200",
            "        memoryWarning = NotificationCenter.default.addObserver(",
            "            forName: UIApplication.didReceiveMemoryWarningNotification,",
            "            object: nil,",
            "            queue: .main",
            "        ) { [memory] _ in",
            "            memory.removeAllObjects()",
            "        }",
            "    }",
          ],
          13
        ),
        after: 0.3,
      }
    )
    .tool(
      "Edit",
      {
        file_path: cachePath,
        old_string: "    private let memory = NSCache<NSString, UIImage>()",
        new_string: "    private let memory = NSCache<NSString, UIImage>()\n    private var memoryWarning: NSObjectProtocol?",
      },
      fu + 27,
      { output: claudeEdited(cachePath, ["    private let memory = NSCache<NSString, UIImage>()", "    private var memoryWarning: NSObjectProtocol?"], 9), after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: testsPath,
        old_string: "    func testKeyIsStableAcrossProcesses() {",
        new_string:
          "    func testMemoryWarningEmptiesMemoryCache() async throws {\n        _ = try await cache.thumbnail(for: fixture.photos[0], size: .grid)\n        XCTAssertNotNil(cache.memoryImage(for: fixture.photos[0].id, size: .grid))\n        await MainActor.run { NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil) }\n        XCTAssertNil(cache.memoryImage(for: fixture.photos[0].id, size: .grid))\n        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.fileURL(for: fixture.photos[0].id, size: .grid).path))\n    }\n\n    func testKeyIsStableAcrossProcesses() {",
      },
      fu + 38,
      { output: claudeEdited(testsPath, ["    func testMemoryWarningEmptiesMemoryCache() async throws {", "        _ = try await cache.thumbnail(for: fixture.photos[0], size: .grid)"], 41), after: 0.3 }
    )
    .tool("Bash", { command: `${xcTest(ctx, udid, ["SproutKitTests/ThumbnailCacheTests"])} && make test`, description: "Run ThumbnailCacheTests and the unit suite", timeout: 900000 }, fu + 46, {
      output: [
        "Test Case '-[SproutKitTests.ThumbnailCacheTests testMemoryWarningEmptiesMemoryCache]' passed (0.142 seconds).",
        "\t Executed 7 tests, with 0 failures (0 unexpected) in 2.031 (2.050) seconds",
        "** TEST SUCCEEDED **",
        "\t Executed 128 tests, with 0 failures (0 unexpected) in 6.502 (6.790) seconds",
        "\t Executed 27 tests, with 0 failures (0 unexpected) in 2.305 (2.388) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 214,
    })
    .tool("Bash", { command: `${simBuild(ctx, udid)} && ${openGrid} && sleep 8 && ${openGrid} && ${logCommand}`, description: "Rebuild and confirm the grid still loads from disk", timeout: 900000 }, fu + 268, {
      output: `${buildOutput(ctx, udid, "pr-481:followup", 64.9, 1204)}\n${cacheLog(48, 0, "0.19", "21h21m03s")}`,
      after: 92,
    })
    .tool(
      "Bash",
      {
        command: `git add -A && git commit -m "fix(photos): purge thumbnail memory cache on memory warning"`,
        description: "Commit the follow-up change",
      },
      fu + 368,
      { output: `[k9/pr-481 ${short(followSha)}] fix(photos): purge thumbnail memory cache on memory warning\n 2 files changed, 23 insertions(+)`, after: 0.7 }
    )
    .tool(
      "Bash",
      {
        command: `cat > ${runPath(ctx, id, "result.json")}.tmp <<'JSON'\n${JSON.stringify(followResult, null, 2)}\nJSON\nmv ${runPath(ctx, id, "result.json")}.tmp ${runPath(ctx, id, "result.json")}`,
        description: "Write result atomically",
      },
      fu + 470,
      { output: "", after: 0.3 }
    )
    .say(String(followResult.reply), fu + 482);

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "22h41m",
    started: "22h36m",
    finished: "22h13m48s",
    headSha: qaSha,
    result: qaResult,
    transcript: t,
  });

  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "22h13m48s",
    started: "22h11m",
    finished: "21h47m",
    headSha: qaSha,
    patchId: qaPatch,
    verdict: "PASS+NOTES",
    result: verify1,
    request: { prior_status: "took_over_and_fixed", prior_summary: qaResult.decision_card?.problem_solved },
  });

  const r3 = ctx.run({
    task: id,
    kind: "interrogate",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "21h47m",
    started: "21h45m",
    finished: interrogateEnd,
    headSha: qaSha,
    patchId: qaPatch,
    verdict: "PASS+NOTES",
    result: { ...interrogateAgent, status: "ready_to_merge", interrogate_findings: [reproduced], findings_reproduced: true },
    request: { prior_status: "ready_to_merge", prior_summary: verify1.summary },
  });
  const scratch = ctx.worktree(REPO, `interrogate-${r3}`);
  const it = ctx.agyTranscript(sessionUuid(`${id}:interrogate`), scratch, "21h45m");
  it.instruction(agentInstruction(ctx, id))
    .respond(5, { thinking: "Adversarial review of the HEIC cache. Look for invalidation gaps, races and unbounded growth.", tools: [viewFile(runPath(ctx, id, "PROMPT.md"))] })
    .result(6, "# K9 Adversarial Cross-Model Interrogation Task\n\nYou are conducting a strict **adversarial review** of PR #481 in `fernleaf/sprout-ios` inside a disposable scratch checkout of its head commit.")
    .respond(14, { tools: [grepSearch("thumbnail", join(scratch, "SproutKit/Sources/SproutKit/Photos"))] })
    .result(15, "ThumbnailCache.swift:21: public func thumbnail(for photo: PhotoSnapshot, size: Size) async throws -> UIImage\nPhotoStore.swift:33: let image = try await thumbnails.thumbnail(for: snapshot, size: .grid)")
    .respond(24, { tools: [viewFile(join(scratch, "SproutKit/Sources/SproutKit/Photos/PhotoStore.swift"), "Check photo deletion")] })
    .result(25, "    public func delete(_ photo: PlantPhoto) throws {\n        try FileManager.default.removeItem(at: photo.fileURL)\n        context.delete(photo)\n        try context.save()\n    }")
    .respond(38, {
      thinking: "delete(_:) removes the original but never the grid or detail HEIC files. The sweep in ThumbnailCache.sweep(olderThan:) runs weekly. Low severity: disk only. Second angle: two simultaneous requests for one key both encode and write the same URL.",
      tools: [runCommand(orphan.command, scratch, "Check whether delete removes thumbnails")],
    })
    .result(39, "0", { exitCode: 1 })
    .respond(52, { tools: [runCommand(race.command, scratch, "Probe concurrent encodes for one photo")] })
    .result(410, "Test Case '-[SproutKitTests.ThumbnailCacheTests testConcurrentRequestsShareOneEncode]' passed (0.611 seconds).\n** TEST SUCCEEDED **", { exitCode: 0 })
    .respond(420, {
      content: "The concurrent case passed locally, but HEICEncoder.write is not atomic, so I am keeping it as a medium claim for K9 to re-run.",
      tools: [writeFile(`${runPath(ctx, id, "result.json")}.tmp`, JSON.stringify(interrogateAgent, null, 2), "Write interrogation result")],
    })
    .result(421, `Created file ${runPath(ctx, id, "result.json")}.tmp`)
    .respond(424, { tools: [runCommand(`mv ${runPath(ctx, id, "result.json")}.tmp ${runPath(ctx, id, "result.json")}`, scratch)] })
    .result(425, "", { exitCode: 0 })
    .respond(430, { content: interrogateAgent.summary });
  ctx.writeAgentFile(it.relativePath(), it.toJsonl());
  patchRequest(ctx, r3, {
    scratch_worktree: scratch,
    agent_session: { engine: "agy", kind: "agy", id: it.sessionId, cwd: scratch, resumed: false },
  });

  const r4 = ctx.run({
    task: id,
    kind: "followup",
    status: "done",
    requestedBy: "operator",
    engine: "claude",
    created: "21h36m",
    started: "21h27m",
    finished: "21h18m33s",
    headSha: followSha,
    result: followResult,
    request: {
      message,
      queued_messages: [message],
      screenshots: [],
      conversation: "",
      open_in_rex: false,
      head_sha_before: qaSha,
      prior_status: "ready_to_merge",
      prior_summary: verify1.summary,
      agent_session: { engine: "claude", kind: "claude", id: sessionId, cwd, resumed: true, resumed_from_run_id: String(r1) },
    },
  });

  const r5 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "21h18m33s",
    started: "21h16m",
    finished: "20h58m",
    headSha: followSha,
    patchId: followPatch,
    verdict: "PASS+NOTES",
    result: verify2,
    request: { prior_status: "took_over_and_fixed", prior_summary: followResult.decision_card?.problem_solved },
  });

  const messages = ctx.followups(id, [
    { role: "user", at: "21h36m", content: message, source: "operator" },
    {
      role: "assistant",
      at: "21h18m33s",
      content: String(followResult.reply),
      status: "done",
      commitSha: followSha,
      newScreenshots: [],
      engine: "claude",
      source: "operator",
      runId: r4,
      runKind: "followup",
    },
  ]);
  patchRequest(ctx, r4, { queued_user_message_ids: [messages[0].id], assistant_message_id: messages[1].id });

  ctx.result(id, followResult, "result-prior.json");
  ctx.result(id, verify2);
  ctx.screenshot(id, "after-1.png", "photo-grid.png");
  ctx.screenshot(id, "verify-1.png", "photo-grid.png");
  const h1 = ctx.historyResult(id, r1, "default", qaResult);
  ctx.screenshot(id, "after-1.png", "photo-grid.png", h1);
  const h2 = ctx.historyResult(id, r2, "verify", verify1);
  ctx.screenshot(id, "verify-1.png", "photo-grid.png", h2);
  ctx.historyResult(id, r3, "interrogate", interrogateAgent);
  ctx.historyResult(id, r4, "followup", followResult);
  const h5 = ctx.historyResult(id, r5, "verify", verify2);
  ctx.screenshot(id, "verify-1.png", "photo-grid.png", h5);
  ctx.report(id);

  ctx.decisions(id, [
    triage("22h41m", "[claude] New HEIC thumbnail cache in SproutKit touching PhotoStore and the photo grid; performance change, QA cache behavior across relaunch", head),
    started("22h36m", r1, "default", "system", "claude", label),
    completed("22h13m48s", "default", qaResult, 1),
    autoVerify("22h13m48s", "default", qaSha),
    queueVerifier("22h13m48s", "claude", "agy"),
    started("22h11m", r2, "verify", "autonomy", "agy", `${label} · Verify`),
    verdict("21h47m", "PASS+NOTES", verify1.summary, "agy", qaSha, qaPatch),
    {
      at: "21h47m",
      phase: "autonomy",
      decision: "auto-interrogate-high-risk",
      why: "Triggered adversarial interrogation after verify run (risk=medium)",
      evidence: "autonomy=babysit risk=medium floor=medium",
      result: "queued",
    },
    {
      at: "21h47m",
      phase: "interrogate",
      decision: "queue-interrogate:agy",
      why: "adversarial interrogation requested (author=claude)",
      evidence: "reviewer=agy by=autonomy",
      result: "queued",
    },
    started("21h45m", r3, "interrogate", "autonomy", "agy", `${label} · Interrogate`),
    {
      at: interrogateEnd,
      phase: "interrogate",
      decision: "findings:1",
      why: interrogateAgent.summary,
      evidence: "engine=agy claimed=2 reproduced=1 dropped=1",
      result: "findings",
    },
    started("21h27m", r4, "followup", "operator", "claude", label, sessionId),
    completed("21h18m33s", "followup", followResult, 0),
    autoVerify("21h18m33s", "followup", followSha),
    queueVerifier("21h18m33s", "claude", "agy"),
    started("21h16m", r5, "verify", "autonomy", "agy", `${label} · Verify`),
    verdict("20h58m", "PASS+NOTES", verify2.summary, "agy", followSha, followPatch),
    slopDecision("20h58m", 4),
  ]);

  const finalSteps: AgyStep[] = [
    { kind: "say", text: "Independent verification of both takeover commits on PR #481 (iPhone 17 Pro)." },
    { kind: "tool", title: "Clean rebuild on iPhone 17 Pro", detail: "make sim-id SIMULATOR_UDID=8F3C2A1E-5B7D-4E9A-A6C1-2D4F6B8E0A13 …", result: ["** BUILD SUCCEEDED ** [259.4 sec]"] },
    { kind: "tool", title: "xcodebuild test -only-testing:SproutKitTests/ThumbnailCacheTests", result: ["Executed 7 tests, with 0 failures (0 unexpected) in 2.044 (2.061) seconds"] },
    { kind: "tool", title: "Simulate memory warning with the grid open", result: ["footprint 212 MB -> 176 MB", "grid load photos=48 memoryHit=0 diskHit=48 encoded=0"] },
    { kind: "tool", title: "Capture verify-1.png", result: ["Wrote screenshot to: verify-1.png"] },
    { kind: "say", text: `Verdict PASS+NOTES. ${verify2.summary}` },
  ];
  ctx.runFile(id, "rex-final.log", `${stripAnsi(agyScreen({ workspace: cwd, model: AGY_MODEL, steps: finalSteps })).trimEnd()}\n`);
}

function seedPr477(ctx: SeedContext): void {
  const id = "pr-477";
  const cwd = ctx.worktree(REPO, id);
  const head = sha("sprout-ios:pr-477:head");
  const patchId = verifyPatchId("sprout-ios:pr-477");
  const udid = SIM_IPHONE_17_PRO;
  const label = "PR #477";

  const qaResult: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "claude",
    status: "ready_to_merge",
    simulator_udid: udid,
    summary:
      "Kingfisher 8.1.0 to 8.2.1 is a patch-level bump: Package.resolved is the only change, the 8.2.x changelog has no API removals, and the build, 154 unit tests and the PhotoGridUITests pass against the new version.",
    visual_change: false,
    visual_skip_reason:
      "Dependency-only bump with no UI code changes; verified with a clean build, make test and PhotoGridUITests, which load remote plant images through Kingfisher.",
    checks: [
      { name: "Package.resolved audit", passed: true, notes: "Only Kingfisher revision changed (8.1.0 to 8.2.1, tag signed by onevcat)" },
      { name: "SwiftLint (make lint)", passed: true, notes: "0 violations in 214 files" },
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 233.9 s" },
      { name: "make test", passed: true, notes: "154 tests, 0 failures" },
      { name: "PhotoGridUITests", passed: true, notes: "5 tests, 0 failures; remote images load through KFImage" },
    ],
    screenshots: [],
    screenshot_pairs: [],
    needs_physical_device: false,
    risk: "low",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved:
        "Sprout was two patch releases behind on Kingfisher, the library that downloads and caches remote plant images.",
      solution_summary:
        "Moves Kingfisher to 8.2.1, which fixes a disk cache size miscount and a crash when cancelling downsampled image requests.",
      problem_and_impact: "Affects every remote plant image in the catalog and journal. No Sprout code changes.",
      scope_summary: "Package.resolved only.",
      files_changed: ["Sprout.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"],
      verified_highlights: ["Clean build and 154 unit tests pass", "PhotoGridUITests load remote images through KFImage"],
      unverified_gaps: [],
      review_caveats: [],
    },
  };

  const verifyResult: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    simulator_udid: udid,
    summary:
      "Independent clean build with Kingfisher 8.2.1 resolved from scratch: make test (154) and PhotoGridUITests (5) pass, and catalog images load and cache with no new warnings.",
    visual_change: false,
    visual_skip_reason: "Dependency bump without UI changes; verified with tests and the Kingfisher cache log.",
    checks: [
      { name: "Fresh package resolution", passed: true, notes: "Kingfisher 8.2.1 (revision 4c5e1f2)" },
      { name: "make test", passed: true, notes: "154 tests, 0 failures" },
      { name: "PhotoGridUITests", passed: true, notes: "5 tests, 0 failures" },
    ],
    screenshots: [],
    screenshot_pairs: [],
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 477,
    title: "Bump Kingfisher from 8.1.0 to 8.2.1",
    author: "dependabot[bot]",
    status: "ready_to_merge",
    created: "9h20m",
    updated: "6m",
    started: "8h56m",
    finished: "8h40m",
    lastActivity: "6m",
    fields: {
      head_sha: head,
      engine: "claude",
      worktree_path: cwd,
      branch_name: "k9/pr-477",
      head_ref_name: "dependabot/swift/SproutKit/github.com/onevcat/Kingfisher-8.2.1",
      base_branch: "main",
      simulator_udid: null,
      summary: verifyResult.summary,
      progress_percent: 100,
      progress_step: "Merge queued on GitHub (OPEN); watching until confirmed merged",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: JSON.stringify(iosChecks("pr-477:head")),
      mergeable: "MERGEABLE",
      merge_state_status: "CLEAN",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "APPROVED",
      blocker_tier: "ready",
      auto_merge_method: "squash",
      auto_merge_ci_wait: "required",
      auto_merge_sha: head,
      comment_slop_json: cleanSlop(ctx, 1, "8h40m"),
      verifier_verdict: "PASS",
      verifier_engine: "agy",
      verifier_summary: verifyResult.summary,
      verified_head_sha: head,
      verified_patch_id: patchId,
    },
  });

  const t = ctx.claudeTranscript(sessionUuid(id), cwd, "9h16m");
  t.instruction(agentInstruction(ctx, id))
    .tool("Read", { file_path: runPath(ctx, id, "PROMPT.md") }, 4, {
      output: numbered([
        "# K9 PR Verification & Takeover Task",
        "",
        "You are verifying Pull Request #477 for `fernleaf/sprout-ios` in an isolated worktree.",
        "",
        "- **Title:** Bump Kingfisher from 8.1.0 to 8.2.1",
        "- **Author:** dependabot[bot]",
      ]),
      after: 0.4,
    })
    .tool("Bash", { command: 'k9 progress pr-477 10 "Reviewing diff"', description: "Report progress to K9" }, 9, {
      output: "Progress updated: pr-477 10% (Reviewing diff)",
      after: 0.6,
    })
    .tool("Bash", { command: "git diff origin/main...HEAD", description: "Show the full diff" }, 12, {
      output: [
        "diff --git a/Sprout.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved b/Sprout.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved",
        "@@ -6,8 +6,8 @@",
        "       \"location\" : \"https://github.com/onevcat/Kingfisher.git\",",
        "       \"state\" : {",
        "-        \"revision\" : \"2e8b0f0c1d9a7f1b8e3c4d5a6b7c8d9e0f1a2b3c\",",
        "-        \"version\" : \"8.1.0\"",
        "+        \"revision\" : \"4c5e1f2a3b4c5d6e7f8091a2b3c4d5e6f7a8b9c0\",",
        "+        \"version\" : \"8.2.1\"",
      ].join("\n"),
      after: 0.5,
    })
    .thinking(
      "Dependency-only change, nothing executable in the repo touched. Per the prompt this is non-visual: no simulator screenshots, verify with a build, the unit suite and the UI tests that exercise KFImage.",
      18
    )
    .tool("Bash", { command: 'k9 progress pr-477 35 "Checks and simulator build"', description: "Report progress to K9" }, 22, {
      output: "Progress updated: pr-477 35% (Checks and simulator build)",
      after: 0.6,
    })
    .tool("Bash", { command: `make lint && ${simBuild(ctx, udid)}`, description: "Lint, then build and install", timeout: 900000 }, 25, {
      output: `swiftlint lint --strict --quiet\nDone linting! Found 0 violations, 0 serious in 214 files.\n${buildOutput(ctx, udid, "pr-477:head", 233.9, 1032).replace("Kingfisher.git @ 8.1.0", "Kingfisher.git @ 8.2.1")}`,
      after: 252,
    })
    .tool("Bash", { command: `make test && ${xcTest(ctx, udid, ["SproutUITests/PhotoGridUITests"])}`, description: "Run unit tests and PhotoGridUITests", timeout: 900000 }, 282, {
      output: [
        "\t Executed 127 tests, with 0 failures (0 unexpected) in 6.388 (6.671) seconds",
        "\t Executed 27 tests, with 0 failures (0 unexpected) in 2.284 (2.360) seconds",
        "** TEST SUCCEEDED **",
        "Test Suite 'PhotoGridUITests' passed.",
        "\t Executed 5 tests, with 0 failures (0 unexpected) in 71.402 (71.950) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 598,
    })
    .tool(
      "Bash",
      {
        command: `cat > ${runPath(ctx, id, "result.json")}.tmp <<'JSON'\n${JSON.stringify(qaResult, null, 2)}\nJSON\nmv ${runPath(ctx, id, "result.json")}.tmp ${runPath(ctx, id, "result.json")}`,
        description: "Write result atomically",
      },
      1050,
      { output: "", after: 0.3 }
    )
    .say("PR #477 is ready to merge: Package.resolved is the only change, and the build, 154 unit tests and PhotoGridUITests pass on Kingfisher 8.2.1. No screenshots, since nothing visible changed.", 1062);

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "9h20m",
    started: "9h16m",
    finished: "8h58m",
    headSha: head,
    result: qaResult,
    transcript: t,
  });
  const r2 = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "8h58m",
    started: "8h56m",
    finished: "8h40m",
    headSha: head,
    patchId,
    verdict: "PASS",
    result: verifyResult,
    request: { prior_status: "ready_to_merge", prior_summary: qaResult.decision_card?.problem_solved },
  });

  ctx.result(id, qaResult, "result-prior.json");
  ctx.result(id, verifyResult);
  ctx.historyResult(id, r1, "default", qaResult);
  ctx.historyResult(id, r2, "verify", verifyResult);
  ctx.report(id);

  ctx.decisions(id, [
    triage("9h20m", "[claude] Dependabot patch bump of Kingfisher (Package.resolved only); low-risk dependency update, verify build and image loading", head),
    started("9h16m", r1, "default", "system", "claude", label),
    completed("8h58m", "default", qaResult, 0),
    autoVerify("8h58m", "default", head),
    queueVerifier("8h58m", "claude", "agy"),
    started("8h56m", r2, "verify", "autonomy", "agy", `${label} · Verify`),
    verdict("8h40m", "PASS", verifyResult.summary, "agy", head, patchId),
    slopDecision("8h40m", 1),
    {
      at: "6m",
      phase: "merge",
      decision: "merge-queued:OPEN",
      why: "PR remained OPEN after merge request (likely merge queue)",
      evidence: "base=main mergeState=CLEAN",
      result: "OPEN",
    },
  ]);

  const finalSteps: AgyStep[] = [
    { kind: "say", text: "Independent verification of PR #477 (Kingfisher 8.1.0 to 8.2.1)." },
    { kind: "tool", title: "Resolve packages from scratch", detail: "xcodebuild -resolvePackageDependencies -clonedSourcePackagesDirPath /tmp/pr-477-spm", result: ["Kingfisher: https://github.com/onevcat/Kingfisher.git @ 8.2.1"] },
    { kind: "tool", title: "make test", result: ["Executed 154 tests, with 0 failures", "** TEST SUCCEEDED **"] },
    { kind: "tool", title: "xcodebuild test -only-testing:SproutUITests/PhotoGridUITests", result: ["Executed 5 tests, with 0 failures (0 unexpected) in 70.886 (71.402) seconds"] },
    { kind: "say", text: `Verdict PASS. ${verifyResult.summary}` },
  ];
  ctx.runFile(id, "rex-final.log", `${stripAnsi(agyScreen({ workspace: cwd, model: AGY_MODEL, steps: finalSteps })).trimEnd()}\n`);
}

const PLANT_STORE_ROUND_ONE = [
  "    public func delete(_ plant: Plant) async throws {",
  "        let identifiers = plant.reminders.map(\\.notificationIdentifier)",
  "        for reminder in plant.reminders {",
  "            context.delete(reminder)",
  "        }",
  "        context.delete(plant)",
  "        try context.save()",
  "        await scheduler.cancel(identifiers: identifiers)",
  "    }",
];

function ciLog(ctx: SeedContext, job: string, step: string, endAgo: string, lines: Array<[number, string]>): string {
  const end = ctx.ms(endAgo);
  return lines
    .map(([offset, line]) => `${job}\t${step}\t${new Date(end - offset * 1000).toISOString().replace("Z", "1234Z")} ${line}`)
    .join("\n");
}

function seedPr470(ctx: SeedContext): RexWindowSeed {
  const id = "pr-470";
  const cwd = ctx.worktree(REPO, id);
  const push1 = sha("pr-470-push-1");
  const push2 = sha("pr-470-push-2");
  const round1Sha = sha("sprout-ios:pr-470:ci-round-1");
  const udid = SIM_IPHONE_17;
  const label = "PR #470";
  const uiStep = 'make ui-test DEVICE="iPhone 17"';
  const storePath = join(cwd, "SproutKit/Sources/SproutKit/Persistence/PlantStore.swift");
  const live = "Running full SproutUITests suite on iPhone 17 (27 of 38 passed)";
  const roundStep = "CI auto-fix round 2/5";
  const k9Guidance =
    "UI Tests (iPhone 17) fails in PlantDeletionUITests.testDeletePlantWithPendingReminders (PlantDeletionUITests.swift:58): Today still lists a reminder after the plant is deleted. Plant.reminders uses deleteRule .nullify, so Reminder rows survive with plant == nil. Delete the plant's reminders in PlantStore.delete(_:) before deleting the plant instead of changing the delete rule, which would need a SwiftData schema migration. Run make ui-test ONLY_TESTING=SproutUITests/PlantDeletionUITests on iPhone 17 and make test before committing.";
  const round1Note =
    "Automated CI fix round 1 of 5. Run the FULL failing CI check locally before committing; K9 will automatically push your commit and monitor GitHub CI until all checks pass.";
  const round2Note =
    "This is automated CI fix round 2 of 5. GitHub CI still fails after the previous round; inspect the fresh logs above carefully and run the FULL failing test suite locally before committing.";

  const failed1 = [
    "### 1. UI Tests (iPhone 17) (iOS CI) — FAILURE",
    "URL: https://github.com/fernleaf/sprout-ios/actions/runs/13418734211/job/37719687433",
    "```",
    ciLog(ctx, "UI Tests (iPhone 17)", uiStep, "3h05m", [
      [96, "Test Case '-[SproutUITests.PlantDeletionUITests testDeletePlantWithPendingReminders]' started."],
      [89, '    t =     6.02s Tap "Delete Plant" Button'],
      [88, '    t =     6.71s Tap "Delete" Button'],
      [87, '    t =     7.33s Tap "Today" Button'],
      [
        86,
        '/Users/runner/work/sprout-ios/sprout-ios/SproutUITests/PlantDeletionUITests.swift:58: error: -[SproutUITests.PlantDeletionUITests testDeletePlantWithPendingReminders] : XCTAssertEqual failed: ("1") is not equal to ("0") - Today should not list reminders for a deleted plant',
      ],
      [41, "\t Executed 38 tests, with 1 failure (0 unexpected) in 412.118 (412.904) seconds"],
      [33, "** TEST FAILED **"],
      [31, "##[error]Process completed with exit code 2."],
    ]),
    "```",
  ].join("\n");

  const roundOneChecks = iosChecks("pr-470:ci-round-1", { "UI Tests (iPhone 17)": "fail" });
  const failingUi = roundOneChecks.find((check) => check.name === "UI Tests (iPhone 17)");
  const failed2 = [
    "### 1. UI Tests (iPhone 17) (iOS CI) — FAILURE",
    `URL: ${failingUi?.url ?? ""}`,
    "```",
    ciLog(ctx, "UI Tests (iPhone 17)", uiStep, "30m20s", [
      [74, "Test Case '-[SproutUITests.TodayUITests testDeletingPlantUpdatesTodayBadge]' started."],
      [69, '    t =     4.88s Tap "Monstera Deliciosa" Cell'],
      [67, '    t =     6.40s Tap "Delete" Button'],
      [66, '    t =     7.12s Checking `"Today" Button` badge value'],
      [
        65,
        '/Users/runner/work/sprout-ios/sprout-ios/SproutUITests/TodayUITests.swift:88: error: -[SproutUITests.TodayUITests testDeletingPlantUpdatesTodayBadge] : XCTAssertEqual failed: ("2") is not equal to ("1") - Today badge should drop the deleted plant\'s reminder',
      ],
      [38, "\t Executed 38 tests, with 1 failure (0 unexpected) in 409.551 (410.307) seconds"],
      [31, "** TEST FAILED **"],
      [29, "##[error]Process completed with exit code 2."],
    ]),
    "```",
  ].join("\n");

  const qaResult: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: "agy",
    status: "needs_review",
    simulator_udid: udid,
    summary:
      "Deleting Monstera Deliciosa with two pending reminders no longer crashes, but Today still lists one of its reminders afterwards. GitHub UI Tests fail on the same symptom in PlantDeletionUITests.testDeletePlantWithPendingReminders.",
    visual_change: true,
    checks: [
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED on iPhone 17" },
      { name: "Delete plant with pending reminders", passed: true, screenshot: "after-1.png", phase: "after", notes: "No crash; Garden updates immediately" },
      { name: "Today after delete", passed: false, notes: "One \"Water Monstera Deliciosa\" row remains with an empty thumbnail" },
      { name: "make test", passed: true, notes: "152 tests, 0 failures" },
    ],
    screenshots: ["after-1.png"],
    screenshot_pairs: [],
    risk: "low",
    decision_card: {
      verdict: "needs_review",
      risk_level: "low",
      problem_solved:
        "Deleting a plant that still had pending watering reminders crashed Sprout with a SwiftData invalidated-model error.",
      solution_summary:
        "The crash is gone because reminder identifiers are captured before the delete, but orphaned reminders still show on Today.",
      problem_and_impact: "Anyone deleting a plant with reminders hit the crash; 41 crash reports in TestFlight build 3.3.2 (398).",
      scope_summary: "PlantStore.delete(_:) and PlantDeletionUITests.",
      files_changed: ["SproutKit/Sources/SproutKit/Persistence/PlantStore.swift", "SproutUITests/PlantDeletionUITests.swift"],
      verified_highlights: ["No crash when deleting a plant with two pending reminders on iPhone 17"],
      unverified_gaps: [],
      review_caveats: [
        "Fixing the orphaned reminders needs a choice between deleting them in PlantStore.delete(_:) and switching Plant.reminders to .cascade, which needs a SwiftData migration; left for the author.",
      ],
    },
  };

  const fixFix =
    `Deleted the plant's Reminder rows in PlantStore.delete(_:) before deleting the plant instead of changing the .nullify delete rule, which would need a SwiftData migration (commit ${short(round1Sha)})`;
  const round1Result: Result = {
    task_id: id,
    kind: "pr_fix_ci",
    engine: "agy",
    status: "took_over_and_fixed",
    simulator_udid: udid,
    summary:
      "PlantStore.delete(_:) now deletes the plant's Reminder rows before the plant, so Today no longer lists orphaned reminders. PlantDeletionUITests (4) and make test (152) pass on iPhone 17.",
    fix_summary:
      "PlantStore.delete(_:) now deletes the plant's Reminder rows before deleting the plant, so Today stops listing orphaned reminders; PlantDeletionUITests and make test pass on iPhone 17.",
    fixes_applied_by_agent: [fixFix],
    local_commit_sha: round1Sha,
    visual_change: false,
    visual_skip_reason: "CI fix verified with PlantDeletionUITests on iPhone 17; no new UI.",
    checks: [
      { name: "Simulator build (make sim-id)", passed: true, notes: "BUILD SUCCEEDED in 236.8 s" },
      { name: "PlantDeletionUITests", passed: true, notes: "4 tests, 0 failures" },
      { name: "make test", passed: true, notes: "152 tests, 0 failures" },
    ],
    screenshots: [],
    screenshot_pairs: [],
    risk: "low",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: qaResult.decision_card!.problem_solved,
      solution_summary:
        "Deleting a plant now removes its reminders too, so neither a crash nor a leftover Today row appears.",
      problem_and_impact: qaResult.decision_card!.problem_and_impact,
      scope_summary: "PlantStore.delete(_:) only.",
      files_changed: ["SproutKit/Sources/SproutKit/Persistence/PlantStore.swift"],
      verified_highlights: ["PlantDeletionUITests pass on iPhone 17", "make test passes"],
      unverified_gaps: ["Only PlantDeletionUITests from SproutUITests ran locally, as the guidance asked; the rest of the UI suite was not run"],
      review_caveats: [],
    },
  };

  ctx.task({
    id,
    repo: REPO,
    kind: "pr",
    number: 470,
    title: "Fix crash when deleting a plant with pending reminders",
    author: "sokafor",
    status: "running",
    created: "23h17m",
    updated: "35s",
    started: "29m05s",
    lastActivity: "35s",
    fields: {
      head_sha: round1Sha,
      engine: "agy",
      worktree_path: cwd,
      branch_name: "k9/pr-470",
      head_ref_name: "fix/delete-plant-pending-reminders",
      base_branch: "main",
      ...rexFields(id, label),
      simulator_udid: udid,
      summary: `38% · ${roundStep}`,
      progress_percent: 38,
      progress_step: roundStep,
      live_activity: live,
      fixes_json: JSON.stringify([fixFix]),
      ci_status: "failing",
      ci_checks_json: JSON.stringify(roundOneChecks),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "REVIEW_REQUIRED",
      blocker_tier: "failing-checks",
      ci_fix_loop_active: 1,
      ci_fix_attempt: 2,
      ci_fix_max_attempts: 5,
      ci_fix_watched_sha: null,
      ci_fix_pushed_at: null,
      autonomy_level: "manual",
    },
  });

  const r1 = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "agy",
    created: "23h17m",
    started: "22h44m",
    finished: "22h09m",
    headSha: push2,
    result: qaResult,
  });

  const f1 = ctx.agyTranscript(sessionUuid(`${id}:ci-1`), cwd, "1h18m30s");
  f1.instruction(agentInstruction(ctx, id))
    .respond(5, { thinking: "CI fix round 1 for PR #470. Read the prompt with the failing log and the maintainer guidance.", tools: [viewFile(runPath(ctx, id, "PROMPT.md"))] })
    .result(6, `# K9 Failing GitHub CI Fix Task\n\nYou are fixing failing GitHub CI check(s) on Pull Request #470 for \`fernleaf/sprout-ios\` inside its isolated worktree.\n\n${round1Note}\n\n${k9Guidance}`)
    .respond(12, { tools: [runCommand('k9 progress pr-470 10 "Reading the failing UI test"', cwd)] })
    .result(13, "Progress updated: pr-470 10% (Reading the failing UI test)", { exitCode: 0 })
    .respond(17, { tools: [viewFile(join(cwd, "SproutUITests/PlantDeletionUITests.swift"), "Read the failing UI test")] })
    .result(18, '        app.buttons["Delete"].tap()\n        app.tabBars.buttons["Today"].tap()\n        let rows = app.cells.matching(identifier: "reminder-row")\n        XCTAssertEqual(rows.count, 0, "Today should not list reminders for a deleted plant")')
    .respond(27, { tools: [grepSearch("deleteRule", join(cwd, "SproutKit/Sources/SproutKit/Models"))] })
    .result(28, "Plant.swift:18:    @Relationship(deleteRule: .cascade, inverse: \\PlantPhoto.plant)\nPlant.swift:21:    @Relationship(deleteRule: .cascade, inverse: \\JournalEntry.plant)\nPlant.swift:24:    @Relationship(deleteRule: .nullify, inverse: \\Reminder.plant)")
    .respond(36, { tools: [viewFile(storePath, "Read PlantStore.delete")] })
    .result(37, "    public func delete(_ plant: Plant) async throws {\n        let identifiers = plant.reminders.map(\\.notificationIdentifier)\n        context.delete(plant)\n        try context.save()\n        await scheduler.cancel(identifiers: identifiers)\n    }")
    .respond(50, {
      thinking: "Confirmed: .nullify keeps the Reminder rows with plant == nil and TodayViewModel fetches all reminders due today. Following the guidance, delete the reminders explicitly before the plant and keep the identifier capture that fixed the crash.",
      tools: [
        replaceContent(
          storePath,
          "Delete the plant's reminders before deleting the plant",
          "        let identifiers = plant.reminders.map(\\.notificationIdentifier)\n        context.delete(plant)",
          "        let identifiers = plant.reminders.map(\\.notificationIdentifier)\n        for reminder in plant.reminders {\n            context.delete(reminder)\n        }\n        context.delete(plant)"
        ),
      ],
    })
    .result(51, `The following changes were made by the replace_file_content tool to: ${storePath}\n${PLANT_STORE_ROUND_ONE.join("\n")}`)
    .respond(58, { tools: [runCommand('k9 progress pr-470 40 "Building on iPhone 17"', cwd)] })
    .result(59, "Progress updated: pr-470 40% (Building on iPhone 17)", { exitCode: 0 })
    .respond(63, { tools: [runCommand(simBuild(ctx, udid), cwd, "Build and install on iPhone 17")] })
    .result(303, "** BUILD SUCCEEDED ** [236.8 sec]", { exitCode: 0 })
    .respond(310, { tools: [runCommand(`make ui-test DEVICE_ID=${udid} ONLY_TESTING=SproutUITests/PlantDeletionUITests`, cwd, "Run PlantDeletionUITests")] })
    .result(498, "Test Suite 'PlantDeletionUITests' passed.\n\t Executed 4 tests, with 0 failures (0 unexpected) in 58.207 (58.774) seconds\n** TEST SUCCEEDED **", { exitCode: 0 })
    .respond(506, { tools: [runCommand("make test", cwd, "Run the unit suite")] })
    .result(768, "\t Executed 125 tests, with 0 failures (0 unexpected) in 6.204 (6.488) seconds\n\t Executed 27 tests, with 0 failures (0 unexpected) in 2.270 (2.351) seconds\n** TEST SUCCEEDED **", { exitCode: 0 })
    .respond(776, { tools: [runCommand('git add -A && git commit -m "fix(plants): delete pending reminders with their plant"', cwd)] })
    .result(777, `[k9/pr-470 ${short(round1Sha)}] fix(plants): delete pending reminders with their plant\n 1 file changed, 3 insertions(+)`, { exitCode: 0 })
    .respond(782, { tools: [runCommand('k9 progress pr-470 95 "Writing result.json"', cwd)] })
    .result(783, "Progress updated: pr-470 95% (Writing result.json)", { exitCode: 0 })
    .respond(1135, { tools: [writeFile(`${runPath(ctx, id, "result.json")}.tmp`, JSON.stringify(round1Result, null, 2), "Write CI fix result")] })
    .result(1136, `Created file ${runPath(ctx, id, "result.json")}.tmp`)
    .respond(1139, { tools: [runCommand(`mv ${runPath(ctx, id, "result.json")}.tmp ${runPath(ctx, id, "result.json")}`, cwd)] })
    .result(1140, "", { exitCode: 0 })
    .respond(1146, { content: round1Result.summary });

  const r2 = ctx.run({
    task: id,
    kind: "fix_ci",
    status: "done",
    requestedBy: "k9_agent",
    engine: "agy",
    created: "1h19m",
    started: "1h18m30s",
    finished: "59m15s",
    headSha: round1Sha,
    result: round1Result,
    transcript: f1,
    request: {
      failed_ci_summary: failed1,
      merge_conflict_summary: "No merge conflicts with origin/main.",
      guidance: `${round1Note}\n\n${k9Guidance}`,
      prior_status: "needs_review",
      prior_summary: qaResult.decision_card!.problem_solved,
    },
  });

  const todayPath = join(cwd, "SproutUITests/TodayUITests.swift");
  const f2 = ctx.agyTranscript(sessionUuid(`${id}:ci-2`), cwd, "29m05s");
  f2.instruction(agentInstruction(ctx, id))
    .respond(5, { thinking: "Round 2: the round 1 push still fails UI Tests, now in a different test.", tools: [viewFile(runPath(ctx, id, "PROMPT.md"))] })
    .result(6, `# K9 Failing GitHub CI Fix Task\n\nYou are fixing failing GitHub CI check(s) on Pull Request #470 for \`fernleaf/sprout-ios\` inside its isolated worktree.\n\n${round2Note}`)
    .respond(11, { tools: [runCommand('k9 progress pr-470 10 "CI auto-fix round 2/5: reading logs"', cwd)] })
    .result(12, "Progress updated: pr-470 10% (CI auto-fix round 2/5: reading logs)", { exitCode: 0 })
    .respond(16, { tools: [viewFile(todayPath, "Read the failing Today badge test")] })
    .result(17, '        plantCell("Monstera Deliciosa").swipeLeft()\n        app.buttons["Delete"].tap()\n        let today = app.tabBars.buttons["Today"]\n        XCTAssertEqual(today.value as? String, "1", "Today badge should drop the deleted plant\'s reminder")')
    .respond(26, { tools: [grepSearch("didSave", join(cwd, "Sprout/Features/Today"))] })
    .result(27, "TodayViewModel.swift:41:        for await _ in NotificationCenter.default.notifications(named: ModelContext.didSave) {")
    .respond(34, { tools: [viewFile(join(cwd, "Sprout/Features/Today/TodayViewModel.swift"), "Read how Today computes its badge")] })
    .result(35, "    private func refresh() async {\n        reminders = try? store.remindersDue(on: .now)\n        badgeCount = await scheduler.pendingCount(dueBefore: Calendar.current.endOfDay(for: .now))\n    }")
    .respond(44, { tools: [viewFile(storePath, "Read PlantStore.delete after round 1")] })
    .result(45, PLANT_STORE_ROUND_ONE.join("\n"))
    .respond(56, {
      thinking: "The badge comes from pending notification requests, and refresh() runs on ModelContext.didSave. delete(_:) saves first and only then awaits scheduler.cancel(identifiers:), so the refresh still counts the deleted plant's request: badge 2 instead of 1. Reproduce before changing anything.",
      tools: [runCommand(simBuild(ctx, udid), cwd, "Build round 1 head on iPhone 17")],
    })
    .result(292, "** BUILD SUCCEEDED ** [228.5 sec]", { exitCode: 0 })
    .respond(300, { tools: [runCommand(`make ui-test DEVICE_ID=${udid} ONLY_TESTING=SproutUITests/TodayUITests`, cwd, "Reproduce the TodayUITests failure")] })
    .result(
      478,
      'TodayUITests.swift:88: error: -[SproutUITests.TodayUITests testDeletingPlantUpdatesTodayBadge] : XCTAssertEqual failed: ("2") is not equal to ("1") - Today badge should drop the deleted plant\'s reminder\n\t Executed 6 tests, with 1 failure (0 unexpected) in 71.904 (72.388) seconds\n** TEST FAILED **',
      { exitCode: 2 }
    )
    .respond(490, {
      content: "Reproduced locally. Cancelling the notification requests before saving makes the didSave refresh see the final count.",
      tools: [
        replaceContent(
          storePath,
          "Cancel notification requests before saving so Today refreshes with the final badge count",
          "        context.delete(plant)\n        try context.save()\n        await scheduler.cancel(identifiers: identifiers)",
          "        context.delete(plant)\n        await scheduler.cancel(identifiers: identifiers)\n        try context.save()"
        ),
      ],
    })
    .result(491, `The following changes were made by the replace_file_content tool to: ${storePath}`)
    .respond(500, {
      tools: [
        replaceContent(
          join(cwd, "SproutTests/PlantStoreTests.swift"),
          "Assert requests are cancelled before the save notification",
          "    func testDeleteRemovesReminders() async throws {",
          "    func testDeleteCancelsRequestsBeforeSaving() async throws {\n        let plant = try fixture.plant(named: \"Monstera Deliciosa\", reminders: 2)\n        let saved = expectation(forNotification: ModelContext.didSave, object: nil) { _ in\n            self.scheduler.pendingIdentifiers.isEmpty\n        }\n        try await store.delete(plant)\n        await fulfillment(of: [saved], timeout: 1)\n    }\n\n    func testDeleteRemovesReminders() async throws {"
        ),
      ],
    })
    .result(501, `The following changes were made by the replace_file_content tool to: ${join(cwd, "SproutTests/PlantStoreTests.swift")}`)
    .respond(510, { tools: [runCommand(simBuild(ctx, udid), cwd, "Rebuild on iPhone 17")] })
    .result(602, "** BUILD SUCCEEDED ** [84.1 sec]", { exitCode: 0 })
    .respond(610, { tools: [runCommand(`make ui-test DEVICE_ID=${udid} ONLY_TESTING=SproutUITests/TodayUITests,SproutUITests/PlantDeletionUITests`, cwd, "Run TodayUITests and PlantDeletionUITests")] })
    .result(846, "\t Executed 10 tests, with 0 failures (0 unexpected) in 131.416 (132.020) seconds\n** TEST SUCCEEDED **", { exitCode: 0 })
    .respond(855, { tools: [runCommand("make test", cwd, "Run the unit suite")] })
    .result(1118, "\t Executed 125 tests, with 0 failures (0 unexpected) in 6.231 (6.502) seconds\n\t Executed 28 tests, with 0 failures (0 unexpected) in 2.611 (2.698) seconds\n** TEST SUCCEEDED **", { exitCode: 0 })
    .respond(1126, {
      thinking: "Round 1 only ran PlantDeletionUITests, which is how TodayUITests slipped through. This time run the whole SproutUITests suite before committing.",
      tools: [
        updateSteps("Round 2 plan", [
          ["Reproduce TodayUITests failure", true],
          ["Cancel requests before saving in PlantStore.delete", true],
          ["Targeted UI tests and make test", true],
          ["Full SproutUITests suite on iPhone 17", false],
          ["Commit and write result.json", false],
        ]),
      ],
    })
    .result(1127, "Steps updated.")
    .respond(1134, { tools: [runCommand(`k9 progress pr-470 38 "${roundStep}"`, cwd)] })
    .result(1135, `Progress updated: pr-470 38% (${roundStep})`, { exitCode: 0 })
    .respond(1140, { tools: [runCommand(`make ui-test DEVICE_ID=${udid}`, cwd, "Run the full SproutUITests suite")] });

  const r3 = ctx.run({
    task: id,
    kind: "fix_ci",
    status: "running",
    requestedBy: "autonomy",
    engine: "agy",
    created: "29m40s",
    started: "29m05s",
    headSha: round1Sha,
    transcript: f2,
    request: {
      failed_ci_summary: failed2,
      merge_conflict_summary: "No merge conflicts with origin/main.",
      guidance: round2Note,
      prior_status: "took_over_and_fixed",
      prior_summary: round1Result.decision_card!.problem_solved,
    },
  });

  ctx.result(id, round1Result, "result-prior.json");
  ctx.screenshot(id, "after-1.png", "home.png");
  const h1 = ctx.historyResult(id, r1, "default", qaResult);
  ctx.screenshot(id, "after-1.png", "home.png", h1);
  ctx.historyResult(id, r2, "fix_ci", round1Result);
  writeProgress(ctx, id, 38, roundStep, "10m09s");

  ctx.decisions(id, [
    triage("23h17m", "[agy] Crash fix in PlantStore.delete(_:) for plants with pending reminders; QA delete flows and Today on iPhone 17", push1),
    started("22h44m", r1, "default", "system", "agy", label),
    completed("22h09m", "default", qaResult, 1),
    { at: "22h05m", phase: "autonomy", decision: "set-level:manual", why: "Maintainer updated per-task autonomy level", evidence: "task=pr-470", result: "manual" },
    started("1h18m30s", r2, "fix_ci", "k9_agent", "agy", label),
    completed("59m15s", "fix_ci", round1Result, 0),
    started("29m05s", r3, "fix_ci", "autonomy", "agy", label),
  ]);

  const steps: AgyStep[] = [
    { kind: "tool", title: "Reproduce the TodayUITests failure", detail: `make ui-test DEVICE_ID=${udid} ONLY_TESTING=SproutUITests/TodayUITests`, failed: true, result: ['TodayUITests.swift:88: XCTAssertEqual failed: ("2") is not equal to ("1")', "** TEST FAILED **"] },
    { kind: "say", text: "Reproduced locally. Cancelling the notification requests before saving makes the didSave refresh see the final count." },
    { kind: "tool", title: "PlantStore.swift", detail: "Cancel notification requests before saving so Today refreshes with the final badge count", result: ["+        await scheduler.cancel(identifiers: identifiers)", "+        try context.save()"] },
    { kind: "tool", title: "PlantStoreTests.swift", detail: "Assert requests are cancelled before the save notification" },
    { kind: "tool", title: "Run TodayUITests and PlantDeletionUITests", result: ["Executed 10 tests, with 0 failures (0 unexpected) in 131.416 (132.020) seconds"] },
    { kind: "tool", title: "Run the unit suite", detail: "make test", result: ["** TEST SUCCEEDED **"] },
    {
      kind: "plan",
      items: [
        { text: "Reproduce TodayUITests failure", done: true },
        { text: "Cancel requests before saving in PlantStore.delete", done: true },
        { text: "Targeted UI tests and make test", done: true },
        { text: "Full SproutUITests suite on iPhone 17", done: false },
        { text: "Commit and write result.json", done: false },
      ],
    },
    { kind: "tool", title: "Run the full SproutUITests suite", detail: `make ui-test DEVICE_ID=${udid}`, result: ["Test Suite 'TodayUITests' passed.", "Test Suite 'RoomsFilterUITests' started."] },
  ];
  return rexSeed(id, label, agyScreen({ workspace: cwd, model: AGY_MODEL, steps, working: live }));
}

export function seedIosActive(ctx: SeedContext): void {
  seedPr481(ctx);
  seedPr477(ctx);
  const pr470 = seedPr470(ctx);
  const pr483 = seedPr483(ctx);
  const pr485 = seedPr485(ctx);
  const pr486 = seedPr486(ctx);
  for (const window of [pr483, pr470, pr485, pr486]) {
    ctx.rexWindow(window);
  }
}
