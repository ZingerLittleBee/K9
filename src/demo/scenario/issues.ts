import { join } from "node:path";
import { ISSUE_BRIEF_PROMPT_VERSION } from "../../core/dispatcher";
import type { RunResult } from "../../core/types";
import { type SeedContext, hashHex, rexId, sha } from "../context";
import { agyScreen } from "../terminal";
import { REX_K9_SESSION, SIM_IPHONE_17, SIM_IPHONE_17_PRO, SIM_IPHONE_AIR } from "../world";

type Result = RunResult & Record<string, unknown>;

interface BriefContent {
  headline: string;
  request: string;
  motivation: string;
  key_points: string[];
  open_questions: string[];
}

const REPO = "sprout-ios";
const BASE_REF = "origin/main";
const AGY_MODEL = "gemini-4-neon";
const APP_VERSION = "Sprout 3.8.1 (412)";

function uuid(label: string): string {
  const hex = hashHex(`agent-session:${label}`, 32);
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-8${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
}

function short(value: string): string {
  return value.slice(0, 7);
}

function issueBrief(ctx: SeedContext, title: string, body: string, content: BriefContent, at: string): string {
  return JSON.stringify({
    ...content,
    source_hash: String(Bun.hash(`${ISSUE_BRIEF_PROMPT_VERSION}\n${title}\n${body}`)),
    provider: "claude",
    generated_at: ctx.iso(at),
  });
}

function cleanSlop(ctx: SeedContext, scannedFiles: number, at: string): string {
  return JSON.stringify({
    baseRef: BASE_REF,
    scannedFiles,
    mustKillCount: 0,
    totalFindings: 0,
    passed: true,
    findings: [],
    scannedAt: ctx.iso(at),
  });
}

function agentInstruction(ctx: SeedContext, taskId: string): string {
  const runDir = join(ctx.runsDir, taskId);
  const resultPath = join(runDir, "result.json");
  return `Read ${join(runDir, "PROMPT.md")} carefully and complete every step. Leave the Rex session as it is: do not rename it or create new sessions, because other K9 tasks share it. When finished, atomically write your structured JSON result to ${resultPath}.tmp and rename it to ${resultPath}.`;
}

function startEvidence(runId: number, kind: string, by: string, engine: string, tab: string): string {
  return `run=${runId}:${kind} by=${by} engine=${engine} tab=${tab} base=${BASE_REF}`;
}

function agyLines(lines: string[], start = 1): string {
  return lines.map((line, index) => `${start + index}: ${line}`).join("\n");
}

function catN(lines: string[], start = 1): string {
  return lines.map((line, index) => `${String(start + index).padStart(6, " ")}\t${line}`).join("\n");
}

function derivedPath(ctx: SeedContext, udid: string): string {
  return join(ctx.home, "cache", `derived-sim-${udid}`);
}

function casFlags(ctx: SeedContext): string {
  return `COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH=${join(ctx.home, "cache", "xcode-cas")}`;
}

function appPath(ctx: SeedContext, udid: string): string {
  return `${derivedPath(ctx, udid)}/Build/Products/Debug-iphonesimulator/Sprout.app`;
}

function rexWindowId(taskId: string, runKind: string): string {
  return rexId("window", `${taskId}:${runKind}`);
}

export function seedIssues(ctx: SeedContext): void {
  seedUndoDuplicate(ctx);
  seedSharedGardens(ctx);
  seedExportQuestion(ctx);
  seedStreakTimeZone(ctx);
  seedPlantIdEval(ctx);
  seedCareScheduleBranch(ctx);
  seedImportFreeze(ctx);
  seedVoiceOverAudit(ctx);
  seedDarkModeContrast(ctx);
}

function seedUndoDuplicate(ctx: SeedContext): void {
  const id = "issue-475";
  const title = "Deleting a plant and tapping Undo duplicates it";
  const body = [
    "**Describe the bug**",
    "If I delete a plant and then tap Undo in the banner, the plant comes back twice. Both copies have the same name and photo, and watering one of them doesn't update the other.",
    "",
    "**To reproduce**",
    "1. Go to Garden",
    "2. Long-press Monstera Deliciosa → Delete",
    "3. Tap Undo in the banner at the bottom",
    "4. Scroll through Your Plants",
    "",
    "**Expected**",
    "One Monstera Deliciosa, exactly like before I deleted it.",
    "",
    "**Actual**",
    "Two identical Monstera Deliciosa cards. It happens every time. Deleting one of the copies afterwards also removes the reminders of the other one.",
    "",
    "**Device**",
    `iPhone 15, iOS 27.1, ${APP_VERSION}`,
  ].join("\n");
  const wt = ctx.worktree(REPO, id);
  const runDir = join(ctx.runsDir, id);
  const label = "Issue #475";
  const fixRef = "PR #468 (Fix Undo restoring a deleted plant twice)";
  const mergeSha = sha("sprout-ios:pr-468:merge");
  const udid = SIM_IPHONE_17;
  const problem =
    "Deleting a plant and tapping Undo brought the plant back twice: two identical cards that shared photos but kept separate reminders, so deleting one later broke the other.";
  const closeComment = [
    "Thanks for the clear steps!",
    "",
    "This was fixed by #468, which landed on main yesterday: deleting a plant and tapping Undo now restores exactly one copy, with its photos and reminders intact. The fix ships in the next App Store update.",
    "",
    "If you still see a duplicate after updating, reply here and we'll reopen the issue.",
  ].join("\n");

  const repro: Result = {
    task_id: id,
    kind: "issue_repro",
    engine: "claude",
    status: "reproduced",
    recommendation: "accept",
    hold_reason: "",
    existing_fix_verified: true,
    simulator_udid: udid,
    checks: [
      {
        name: "Reproduce on main with GardenUndoUITests (run 1)",
        passed: true,
        notes: "Delete then Undo leaves 2 \"Monstera Deliciosa\" cards; the test expects 1",
      },
      {
        name: "Reproduce after erasing the Simulator (run 2)",
        passed: true,
        notes: "Same result from a clean install with the garden-7 seed: plant count 7 → 6 → 8",
      },
      {
        name: "PlantStoreTests.testUndoDeleteRestoresOnce on main",
        passed: true,
        notes: "Store-level reproduction: the undo stack holds two restore actions for one delete",
      },
      {
        name: "Same tests on the PR #468 head",
        passed: true,
        notes: "Both pass: 7 → 6 → 7, one Monstera Deliciosa card with its original reminders",
      },
    ],
    visual_change: false,
    visual_skip_reason:
      "The duplicate is an extra Plant record inserted by a second undo registration; it reproduces deterministically in a UI test that counts Garden cards and in a store unit test, so screenshots add nothing.",
    screenshots: [],
    screenshot_pairs: [],
    summary:
      "Reproduced twice on main: one Undo after deleting a plant restores it twice. Existing fix PR #468 (Fix Undo restoring a deleted plant twice) resolves it; the same UI and unit tests pass on its head.",
    decision_card: {
      verdict: "needs_review",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Confirmed on main and confirmed that PR #468 (Fix Undo restoring a deleted plant twice) fixes it. No competing change is needed; keep the issue open until #468 merges.",
      problem_and_impact:
        "Anyone who deletes a plant by mistake and taps Undo ends up with a duplicate. Cleaning it up deletes the reminders of the surviving copy, so the plant silently stops getting watering reminders.",
      scope_summary:
        "`SproutKit/Sources/SproutKit/Stores/PlantStore.swift` (delete and undo registration). PR #468 changes only that file and its tests.",
      files_changed: [],
      verified_highlights: [
        "Reproduced twice from a clean state on the iPhone 17 Simulator",
        "`PlantStore.delete(_:)` registers its own undo action while SwiftData's undo manager also restores the deleted model",
        "Both reproductions pass on the PR #468 head",
      ],
      unverified_gaps: ["Not checked on iOS 26, which the app still supports"],
      review_caveats: [],
    },
    details_markdown: [
      "## Reproduction",
      `Ran on the iPhone 17 Simulator (\`${udid}\`) with the \`garden-7\` seed.`,
      "",
      "1. **Run 1:** `GardenUndoUITests.testUndoRestoresSinglePlant` deletes Monstera Deliciosa, taps Undo and counts cards: 2 found, 1 expected.",
      "2. **Run 2 (Simulator erased):** same failure; `PlantStoreTests.testUndoDeleteRestoresOnce` shows the plant count going 7 → 6 → 8.",
      "",
      "## Root Cause",
      "`PlantStore.delete(_:)` calls `undoManager?.registerUndo(withTarget:)` with a closure that re-inserts a copy of the plant. The model container is created with `isUndoEnabled: true`, so SwiftData's own undo manager also restores the deleted object. One Undo runs both.",
      "",
      "## Existing Fix",
      "PR #468 (Fix Undo restoring a deleted plant twice) removes the manual registration and wraps the delete in a named undo group. Both tests above pass on its head.",
    ].join("\n"),
    draft_github_comment: "",
  };

  const closeResult: Result = {
    task_id: id,
    kind: "issue_repro",
    engine: "claude",
    status: "close_recommended",
    recommendation: "reject",
    hold_reason: "",
    existing_fix_verified: true,
    simulator_udid: udid,
    checks: [
      {
        name: "main includes PR #468",
        passed: true,
        notes: `${short(mergeSha)} Fix Undo restoring a deleted plant twice (#468)`,
      },
      {
        name: "GardenUndoUITests on main, 3 iterations",
        passed: true,
        notes: "3 tests x 3 iterations, 0 failures",
      },
      {
        name: "Delete then Undo Monstera Deliciosa on iPhone 17",
        passed: true,
        screenshot: "after-1.png",
        phase: "after",
        notes: "Garden shows 7 plants in 5 rooms with a single Monstera Deliciosa card",
      },
      {
        name: "Reminders after Undo",
        passed: true,
        notes: "Monstera Deliciosa keeps exactly one pending watering reminder",
      },
    ],
    visual_change: true,
    visual_skip_reason: "",
    screenshots: ["after-1.png"],
    screenshot_pairs: [],
    summary:
      "No longer reproducible on main after PR #468 (Fix Undo restoring a deleted plant twice) merged: Delete then Undo restores exactly one plant with its reminder. Recommend closing as fixed.",
    decision_card: {
      verdict: "close",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Fixed on main by PR #468 (Fix Undo restoring a deleted plant twice). Delete then Undo now restores one plant with its photos and reminder, so the issue can be closed.",
      problem_and_impact:
        "The duplicate and the lost reminders no longer happen on main. Users get the fix with the next App Store release.",
      scope_summary: "Verification only; no code changes in this run.",
      files_changed: [],
      verified_highlights: [
        `main at ${short(mergeSha)} contains the squash merge of #468`,
        "GardenUndoUITests pass 3 iterations in a row",
        "Garden shows a single Monstera Deliciosa after Delete then Undo (`after-1.png`)",
      ],
      unverified_gaps: [],
      review_caveats: ["The fix reaches users only with the next App Store release"],
    },
    details_markdown: [
      "## Verification",
      `- \`origin/main\` is at \`${short(mergeSha)}\` (Fix Undo restoring a deleted plant twice (#468)).`,
      "- `xcodebuild test -only-testing:SproutUITests/GardenUndoUITests -test-iterations 3`: 9 runs, 0 failures.",
      "- Manual check on the iPhone 17 Simulator with the `garden-7` seed: delete Monstera Deliciosa, tap Undo, the Garden shows one card (`after-1.png`) and one pending watering reminder.",
      "",
      "## Recommendation",
      "Close #475 as fixed by #468. A draft close comment is in the Inbox.",
    ].join("\n"),
    draft_github_comment: closeComment,
  };

  const t = ctx.claudeTranscript(uuid(`${id}:rerun`), wt, "23h8m");
  t.instruction(agentInstruction(ctx, id), 0)
    .thinking(
      "Issue #475 rerun. The prompt lists an existing fix, PR #468, and it has merged since the first run. Verify-existing-fix mode: confirm main contains it, rerun the undo tests, check Delete then Undo on the Simulator, then recommend closing if it holds.",
      5
    )
    .tool("Bash", { command: `k9 progress ${id} 10 "Checking that PR #468 is on main"`, description: "Report progress to K9" }, 8, {
      output: `Progress updated: ${id} 10% (Checking that PR #468 is on main)`,
    })
    .tool("Bash", { command: "git fetch -q origin && git log --oneline -4 origin/main", description: "Show the latest commits on main" }, 13, {
      output: [
        `${short(mergeSha)} Fix Undo restoring a deleted plant twice (#468)`,
        `${short(sha("sprout-ios:pr-466:merge"))} Localize care tips into German (#466)`,
        `${short(sha("sprout-ios:pr-463:merge"))} Show the next watering on the plant detail header (#463)`,
        `${short(sha("sprout-ios:pr-461:merge"))} Bump SwiftLint to 0.59.1 (#461)`,
      ].join("\n"),
      after: 2.4,
    })
    .tool(
      "Read",
      { file_path: `${wt}/SproutKit/Sources/SproutKit/Stores/PlantStore.swift`, offset: 38, limit: 12 },
      20,
      {
        output: catN(
          [
            "    public func delete(_ plant: Plant) {",
            "        let undo = context.undoManager",
            "        undo?.beginUndoGrouping()",
            '        undo?.setActionName(String(localized: "Delete Plant"))',
            "        reminders.cancelAll(for: plant.id)",
            "        context.delete(plant)",
            "        try? context.save()",
            "        undo?.endUndoGrouping()",
            "    }",
            "",
            "    public func restoreReminders(for plant: Plant) {",
            "        reminders.schedule(for: plant)",
          ],
          38
        ),
        after: 0.4,
      }
    )
    .thinking(
      "The manual registerUndo is gone; SwiftData's undo restores the model inside one named group. Run the UI tests a few times, then check by hand.",
      34
    )
    .tool("Bash", { command: `k9 progress ${id} 35 "Running GardenUndoUITests on iPhone 17"`, description: "Report progress to K9" }, 38, {
      output: `Progress updated: ${id} 35% (Running GardenUndoUITests on iPhone 17)`,
    })
    .tool(
      "Bash",
      {
        command: `xcodebuild test -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath ${derivedPath(ctx, udid)} ${casFlags(ctx)} -only-testing:SproutUITests/GardenUndoUITests -test-iterations 3 2>&1 | tail -4`,
        description: "Run the undo UI tests three times on main",
        timeout: 1800000,
      },
      42,
      {
        output: [
          "Test Suite 'GardenUndoUITests' passed at 2026-12-13 15:21:47.105.",
          "\t Executed 9 tests, with 0 failures (0 unexpected) in 141.882 (142.310) seconds",
          "",
          "** TEST SUCCEEDED **",
        ].join("\n"),
        after: 905,
      }
    )
    .tool("Bash", { command: `k9 progress ${id} 70 "Checking Delete and Undo on the Simulator"`, description: "Report progress to K9" }, 952, {
      output: `Progress updated: ${id} 70% (Checking Delete and Undo on the Simulator)`,
    })
    .tool(
      "Bash",
      {
        command: `xcrun simctl install ${udid} ${appPath(ctx, udid)} && xcrun simctl launch --console-pty --terminate-running-process ${udid} com.fernleaf.sprout -SproutUITestSeed garden-7 -SproutDebugAction delete-undo:monstera 2>&1 | grep Debug; xcrun simctl io ${udid} screenshot ${runDir}/after-1.png`,
        description: "Delete and undo Monstera Deliciosa, then capture the Garden",
      },
      957,
      {
        output: [
          "[Debug] delete-undo monstera: plants before=7 after delete=6 after undo=7",
          "[Debug] pending reminders for Monstera Deliciosa: 1",
          `Wrote screenshot to: ${runDir}/after-1.png`,
        ].join("\n"),
        after: 24,
      }
    )
    .tool("Read", { file_path: `${runDir}/after-1.png` }, 985, { output: "[image]", after: 0.4 })
    .say(
      "The Garden shows 7 plants in 5 rooms and one Monstera Deliciosa card. The bug is fixed on main by #468, so this should be closed rather than fixed again.",
      992
    )
    .tool("Bash", { command: `k9 progress ${id} 90 "Writing result.json"`, description: "Report progress to K9" }, 996, {
      output: `Progress updated: ${id} 90% (Writing result.json)`,
    })
    .tool("Write", { file_path: `${runDir}/result.json.tmp`, content: JSON.stringify(closeResult, null, 2) }, 1018, {
      output: `File created successfully at: ${runDir}/result.json.tmp`,
      after: 0.3,
    })
    .tool("Bash", { command: `mv ${runDir}/result.json.tmp ${runDir}/result.json`, description: "Publish result.json" }, 1022, {
      output: "",
      after: 0.2,
    })
    .say(
      "Verified: main includes #468 and Delete then Undo restores exactly one plant with its reminder (GardenUndoUITests 9/9, after-1.png). result.json recommends closing #475 as fixed, with a draft close comment for the reporter.",
      1026
    );

  ctx.task({
    id,
    repo: REPO,
    kind: "issue_bug",
    number: 475,
    title,
    author: "kirsten-o",
    status: "close_recommended",
    created: "3d6h52m",
    updated: "22h50m",
    started: "23h8m",
    finished: "22h50m",
    lastActivity: "22h50m",
    fields: {
      engine: "claude",
      summary: problem,
      worktree_path: wt,
      branch_name: "k9/issue-475",
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindowId(id, "default"),
      rex_session_label: label,
      simulator_udid: null,
      progress_percent: 100,
      progress_step: "Finished (close_recommended)",
      live_activity: null,
      existing_fix_ref: fixRef,
      issue_body: body,
      issue_brief_json: issueBrief(
        ctx,
        title,
        body,
        {
          headline: "Undo after deleting a plant brings it back twice",
          request:
            "Deleting a plant and tapping Undo should restore exactly one copy. Today two identical plants appear, and removing one of them also removes the other's reminders.",
          motivation: "The reporter wants Undo to be a safe way out of an accidental delete.",
          key_points: [
            "Happens every time with the Undo banner after Delete.",
            "Both copies share the same photo; watering one does not update the other.",
            "Deleting a duplicate removes reminders for the remaining copy.",
          ],
          open_questions: [],
        },
        "3d6h51m"
      ),
      related_prs_json: JSON.stringify([
        {
          number: 468,
          title: "Fix Undo restoring a deleted plant twice",
          url: ctx.githubUrl(REPO, "pull", 468),
          state: "MERGED",
          is_draft: false,
          merged_at: ctx.iso("1d"),
          author: "sokafor",
        },
      ]),
      comment_slop_json: cleanSlop(ctx, 0, "22h50m"),
    },
  });

  const reproRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "3d6h52m",
    started: "3d6h50m",
    finished: "3d6h14m",
    result: repro,
    headSha: sha("sprout-ios:main:3d7h"),
  });
  const rerun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "operator",
    engine: "claude",
    created: "23h9m",
    started: "23h8m",
    finished: "22h50m",
    result: closeResult,
    headSha: mergeSha,
    transcript: t,
  });

  ctx.historyResult(id, reproRun, "default", repro);
  const rerunHistory = ctx.historyResult(id, rerun, "default", closeResult);
  ctx.screenshot(id, "after-1.png", "home.png", rerunHistory);
  ctx.screenshot(id, "after-1.png", "home.png");
  ctx.result(id, closeResult);

  ctx.decisions(id, [
    {
      at: "3d6h52m",
      phase: "triage",
      decision: "dispatch_repro",
      why: "[claude] Undo after deleting a plant restores it twice; clear steps, and open PR #468 already targets the same undo path",
      evidence: `existing_fix=${fixRef}`,
      result: "queued",
    },
    {
      at: "3d6h50m",
      phase: "start",
      decision: "dispatch:issue-repro.md",
      why: "Launched in Rex (claude)",
      evidence: startEvidence(reproRun, "default", "system", "claude", label),
      result: "running",
    },
    {
      at: "3d6h14m",
      phase: "complete",
      decision: "reproduced",
      why: repro.summary,
      evidence: "run=default kind=issue_repro shots=0",
      result: "reproduced",
    },
    {
      at: "23h8m",
      phase: "start",
      decision: "dispatch:issue-repro.md",
      why: "Launched in Rex (claude)",
      evidence: startEvidence(rerun, "default", "operator", "claude", label),
      result: "running",
    },
    {
      at: "22h50m",
      phase: "complete",
      decision: "close_recommended",
      why: closeResult.summary,
      evidence: "run=default kind=issue_repro shots=1",
      result: "close_recommended",
    },
  ]);
  ctx.draft({ task: id, targetType: "issue", targetNumber: 475, kind: "close", body: closeComment, created: "22h50m" });
  ctx.report(id);
}

function seedSharedGardens(ctx: SeedContext): void {
  const id = "issue-480";
  const title = "Shared gardens for households";
  const body = [
    "**Is your feature request related to a problem?**",
    "My partner and I look after the same plants, but each of us has our own Sprout account. We both get the reminders, and when one of us waters the Fiddle Leaf Fig the other one's app still says it's due, so it sometimes gets watered twice.",
    "",
    "**Describe the solution you'd like**",
    "A shared garden: invite someone with a link, both of us see the same plants, and when one person logs a watering it shows up for everyone and the other person's reminder goes away.",
    "",
    "**Alternatives you've considered**",
    "Sharing one login, but then we lose our own plants and settings.",
    "",
    "**Additional context**",
    "This would also be great for plant sitters when we're on holiday.",
  ].join("\n");
  const repoPath = ctx.repoPath(REPO);
  const apiPath = ctx.repoPath("sprout-api");
  const runDir = join(ctx.runsDir, id);
  const label = "Eval #480";
  const plan = [
    "1. Build a prototype on a branch: a `Garden` model with members in SproutKit, and garden-scoped sync in sproutd (`internal/sync`) behind a `garden_id` column.",
    "2. Run sproutd locally against a scratch Postgres and point two Simulators (iPhone 17 Pro and iPhone Air) at it, signed in as two test accounts that joined the same garden through an invite link.",
    "3. Log a watering for Fiddle Leaf Fig on the first device while the second is offline, bring the second back online, and confirm the plant shows as watered and its pending reminder is gone.",
    "4. Delete a plant on one device and confirm it disappears on the other without leaving orphaned reminders.",
  ].join("\n");
  const problem =
    "Households that look after the same plants need separate accounts today, so each person gets every reminder and nobody sees when the other already watered, which leads to plants being watered twice.";

  const result: Result = {
    task_id: id,
    kind: "issue_feature",
    engine: "claude",
    status: "needs_review",
    recommendation: "accept",
    needs_hands_on_test: true,
    hands_on_test_plan: plan,
    hold_reason: "",
    summary:
      "Recommend accepting shared gardens: high value for households, but it changes sync scoping in sproutd and the data model in SproutKit (about 3-4 weeks). A hands-on prototype test should confirm reminder reconciliation between two devices first.",
    decision_card: {
      verdict: "needs_review",
      risk_level: "medium",
      problem_solved: problem,
      solution_summary:
        "Introduce a garden that several accounts can join: sync plants and care events by garden instead of by user, and cancel a member's pending reminder when someone else logs the care.",
      problem_and_impact:
        "Couples, flatmates and plant sitters either share one login or water twice. Shared gardens fix the double watering the reporter describes and make Sprout useful to a second person in every household that already uses it.",
      scope_summary:
        "sprout-api: gardens and members tables, data migration, sync scoped by garden, invite tokens, push fan-out. sprout-ios: Garden model, invite flow, garden switcher in Settings, reminder reconciliation in ReminderScheduler.",
      files_changed: [],
      verified_highlights: [
        "Plants and care events are owned by a single account today (`ownerID` in SproutKit models)",
        "sproutd scopes all 11 sync queries in `internal/sync/store.go` by `user_id`",
        "PR #402 (CKShare spike) was closed because plant data lives in sproutd/Postgres, not CloudKit",
      ],
      unverified_gaps: [
        "Reminder reconciliation depends on sync latency; not measured yet",
        "Migration cost for existing accounts with large care histories is an estimate",
      ],
      review_caveats: [
        "Every query in `internal/sync` must switch from `user_id` to garden membership; a missed filter would leak another household's plants",
        "Deleting a plant affects all members, so the confirmation text has to say so",
      ],
    },
    details_markdown: [
      "## Value",
      "Households sharing plants are the clearest growth path for Sprout: the second person in the household becomes a user instead of a duplicate reminder. The reporter's double watering is a real plant-health problem, not just a convenience issue.",
      "",
      "## Current Architecture",
      "- `Plant`, `CareEvent` and `Reminder` in SproutKit are SwiftData models stamped with `ownerID` from `Session.current.userID` (`SproutKit/Sources/SproutKit/Models/Plant.swift:14`).",
      "- `SyncClient.pull(since:)` calls `GET /v2/sync?since=`; sproutd scopes every query by `user_id` (`internal/sync/store.go`, 11 queries).",
      "- `ReminderScheduler.storeDidChange(_:)` already reschedules a plant's reminders whenever a synced change updates it.",
      "- PR #402 (\"Spike: share a plant with CKShare\", lenaf) was closed: CloudKit sharing would have meant a second sync path next to sproutd.",
      "",
      "## Proposed Approach",
      "1. sproutd: `gardens` and `garden_members` tables; migrate each user's plants into a personal garden and add `garden_id` to plants, care events and reminders.",
      "2. Scope sync by garden membership; keep `author_id` on care events so the journal can say who watered.",
      "3. iOS: `Garden` model, invite links (`https://sprout.fernleaf.app/join/<token>`), a garden switcher in Settings.",
      "4. A silent push on new care events triggers a sync, and the existing `storeDidChange` path cancels the other members' pending reminder.",
      "",
      "## Scope & Effort",
      "Large, about 3-4 weeks across both repositories. The data migration and the sync scope change carry most of the risk; the iOS UI is comparatively small.",
      "",
      "## Risks",
      "- Data leaks if any sync query keeps the old `user_id` scope.",
      "- A member who has not synced yet still gets the reminder; silent push narrows but does not remove this.",
      "- Deletes and edits by one member affect everyone.",
      "",
      "## Open Questions",
      "- Can one account belong to several gardens (home and office)?",
      "- Who may delete plants or remove members: every member or only the owner?",
      "- Free feature or part of Sprout Plus?",
    ].join("\n"),
    draft_github_comment: "",
  };

  const t = ctx.claudeTranscript(uuid(`${id}:default`), repoPath, "2d58m");
  t.instruction(agentInstruction(ctx, id), 0)
    .thinking(
      "Feature evaluation for #480, shared gardens. Read-only on the main checkout. I need to know how ownership and sync are modelled on both sides, whether anything like this was tried before, and how reminders would learn that someone else watered.",
      6
    )
    .tool("Bash", { command: `k9 progress ${id} 15 "Reading the data model and sync"`, description: "Report progress to K9" }, 10, {
      output: `Progress updated: ${id} 15% (Reading the data model and sync)`,
    })
    .tool("Grep", { pattern: "ownerID", path: `${repoPath}/SproutKit/Sources`, output_mode: "content", "-n": true }, 16, {
      output: [
        `${repoPath}/SproutKit/Sources/SproutKit/Models/Plant.swift:14:    public var ownerID: UUID`,
        `${repoPath}/SproutKit/Sources/SproutKit/Models/CareEvent.swift:11:    public var ownerID: UUID`,
        `${repoPath}/SproutKit/Sources/SproutKit/Models/Reminder.swift:9:    public var ownerID: UUID`,
        `${repoPath}/SproutKit/Sources/SproutKit/Stores/PlantStore.swift:27:        plant.ownerID = session.userID`,
        `${repoPath}/SproutKit/Sources/SproutKit/Sync/SyncClient.swift:61:            guard change.ownerID == session.userID else { continue }`,
      ].join("\n"),
      after: 0.7,
    })
    .tool("Read", { file_path: `${repoPath}/SproutKit/Sources/SproutKit/Models/Plant.swift`, limit: 24 }, 24, {
      output: catN([
        "import Foundation",
        "import SwiftData",
        "",
        "@Model",
        "public final class Plant {",
        "    @Attribute(.unique) public var id: UUID",
        "    public var name: String",
        "    public var speciesID: String?",
        "    public var room: Room?",
        "    public var schedule: CareSchedule",
        "    public var createdAt: Date",
        "    public var updatedAt: Date",
        "    public var deletedAt: Date?",
        "    public var ownerID: UUID",
        "",
        "    @Relationship(deleteRule: .cascade, inverse: \\CareEvent.plant)",
        "    public var events: [CareEvent] = []",
        "",
        "    @Relationship(deleteRule: .cascade, inverse: \\PlantPhoto.plant)",
        "    public var photos: [PlantPhoto] = []",
        "",
        "    public init(name: String, room: Room?, schedule: CareSchedule, ownerID: UUID) {",
        "        self.id = UUID()",
        "        self.name = name",
      ]),
      after: 0.4,
    })
    .tool(
      "Bash",
      {
        command: `cd ${apiPath} && grep -c "user_id" internal/sync/store.go && grep -n "^func (s \\*Store)" internal/sync/store.go`,
        description: "Check how sproutd scopes sync queries",
      },
      41,
      {
        output: [
          "11",
          "31:func (s *Store) Changes(ctx context.Context, userID uuid.UUID, since time.Time) ([]Change, error) {",
          "74:func (s *Store) ApplyPlant(ctx context.Context, userID uuid.UUID, p Plant) error {",
          "118:func (s *Store) ApplyCareEvent(ctx context.Context, userID uuid.UUID, e CareEvent) error {",
          "152:func (s *Store) Tombstone(ctx context.Context, userID uuid.UUID, kind string, id uuid.UUID) error {",
        ].join("\n"),
        after: 1.1,
      }
    )
    .tool(
      "Bash",
      {
        command:
          "gh pr view 402 --repo fernleaf/sprout-ios --json title,state,isDraft,author,closedAt --jq '[.title,.state,.isDraft,.author.login,.closedAt] | @tsv' && gh pr view 402 --repo fernleaf/sprout-ios --comments | tail -5",
        description: "Read the earlier CKShare spike",
      },
      58,
      {
        output: [
          "Spike: share a plant with CKShare\tCLOSED\ttrue\tlenaf\t2026-09-30T14:12:08Z",
          "lenaf commented:",
          "Closing this. Sharing works in the spike, but our plant data lives in sproutd/Postgres, not CloudKit,",
          "so CKShare would mean a second sync path with its own conflict rules. If we do households, it should",
          "be a sproutd concept.",
        ].join("\n"),
        after: 2.8,
      }
    )
    .tool(
      "Read",
      { file_path: `${repoPath}/SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift`, offset: 30, limit: 14 },
      79,
      {
        output: catN(
          [
            "    public func reschedule(for plant: Plant, now: Date = .now) async {",
            "        center.removePendingNotificationRequests(withIdentifiers: identifiers(for: plant))",
            "        guard plant.deletedAt == nil else { return }",
            "        for date in plant.schedule.nextDates(after: plant.lastWatered ?? now, count: 3, calendar: calendar) {",
            "            let request = makeRequest(for: plant, at: date)",
            "            try? await center.add(request)",
            "        }",
            "    }",
            "",
            "    public func storeDidChange(_ change: StoreChange) async {",
            "        for plant in change.updatedPlants {",
            "            await reschedule(for: plant)",
            "        }",
            "    }",
          ],
          30
        ),
        after: 0.4,
      }
    )
    .thinking(
      "storeDidChange already reschedules when a plant changes, including changes that arrive through sync. If care events from another member synced into the same garden, reminders would be recomputed from lastWatered for free. The hard part is the server: membership, a migration and the sync scope. Recommend accept, with a hands-on prototype test across two Simulators because the user-visible promise is reminder reconciliation.",
      96
    )
    .tool("Bash", { command: `k9 progress ${id} 80 "Writing the evaluation"`, description: "Report progress to K9" }, 410, {
      output: `Progress updated: ${id} 80% (Writing the evaluation)`,
    })
    .tool("Write", { file_path: `${runDir}/result.json.tmp`, content: JSON.stringify(result, null, 2) }, 968, {
      output: `File created successfully at: ${runDir}/result.json.tmp`,
      after: 0.3,
    })
    .tool("Bash", { command: `mv ${runDir}/result.json.tmp ${runDir}/result.json`, description: "Publish result.json" }, 973, {
      output: "",
      after: 0.2,
    })
    .say(
      "Evaluation written: accept, with a hands-on test. Ownership is per account on both sides (11 user-scoped queries in sproutd), ReminderScheduler already recomputes reminders when synced changes arrive, and the CKShare spike (#402) was closed because it added a second sync path. Estimated 3-4 weeks across sprout-api and sprout-ios.",
      978
    );

  ctx.task({
    id,
    repo: REPO,
    kind: "feature_eval",
    number: 480,
    title,
    author: "ines-moreira",
    status: "needs_review",
    created: "2d1h",
    updated: "2d41m",
    started: "2d58m",
    finished: "2d41m",
    lastActivity: "2d41m",
    fields: {
      engine: "claude",
      summary: problem,
      worktree_path: repoPath,
      branch_name: null,
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindowId(id, "default"),
      rex_session_label: label,
      simulator_udid: null,
      progress_percent: 100,
      progress_step: "Finished (needs_review)",
      live_activity: null,
      eval_stage: "reviewed",
      eval_recommendation: "accept",
      eval_needs_hands_on_test: 1,
      eval_hands_on_test_plan: plan,
      issue_body: body,
      issue_brief_json: issueBrief(
        ctx,
        title,
        body,
        {
          headline: "Let household members share one garden",
          request:
            "Allow several accounts to share the same plants, so a watering logged by one person shows for everyone and clears the others' reminders.",
          motivation: "The reporter and their partner both get every reminder and sometimes water the same plant twice.",
          key_points: [
            "Invite another person to a garden with a link.",
            "Care logged by one member updates the plant and reminders for all members.",
            "Sharing one login is not acceptable because personal plants and settings would be lost.",
            "Plant sitters during holidays are a second use case.",
          ],
          open_questions: ["Should a shared garden coexist with each person's private plants?"],
        },
        "2d59m"
      ),
      related_prs_json: JSON.stringify([
        {
          number: 402,
          title: "Spike: share a plant with CKShare",
          url: ctx.githubUrl(REPO, "pull", 402),
          state: "CLOSED",
          is_draft: true,
          merged_at: null,
          author: "lenaf",
        },
      ]),
    },
  });

  const runId = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "2d1h",
    started: "2d58m",
    finished: "2d41m",
    result,
    transcript: t,
  });
  ctx.result(id, result);
  ctx.historyResult(id, runId, "default", result);

  ctx.decisions(id, [
    {
      at: "2d1h",
      phase: "triage",
      decision: "evaluate_feature",
      why: "[claude] Feature request for shared household gardens; touches sync and ownership, needs a scoped evaluation before any work",
      evidence: "kind=feature_eval",
      result: "queued",
    },
    {
      at: "2d58m",
      phase: "start",
      decision: "dispatch:issue-feature.md",
      why: "Lightweight evaluation (claude)",
      evidence: startEvidence(runId, "default", "system", "claude", label),
      result: "running",
    },
    {
      at: "2d41m",
      phase: "complete",
      decision: "needs_review",
      why: result.summary,
      evidence: "run=default kind=issue_feature shots=0",
      result: "needs_review",
    },
  ]);
  ctx.report(id);
}

function seedExportQuestion(ctx: SeedContext): void {
  const id = "issue-482";
  const title = "How do I export my care log?";
  const body = [
    "Is there a way to export the care log for my plants? I've used Sprout for about a year and I'd like to keep a copy of all the watering and fertilizing entries.",
    "",
    "I looked in Settings and in each plant's Journal but couldn't find an export option.",
    "",
    `iPhone 13 mini, iOS 27.1, ${APP_VERSION}`,
  ].join("\n");
  const summary =
    "[claude] Asks how to export the care log; there is no export in the app today, and it is unclear whether the reporter wants a backup, a spreadsheet or a printable log";
  const draftBody = [
    "Thanks for asking! Sprout doesn't have a care log export yet, so you didn't miss a setting.",
    "",
    "To make sure we build the right thing, what would you like to do with the export?",
    "",
    "- Keep a backup of your history",
    "- Open it in a spreadsheet (CSV)",
    "- Print or share it, for example with a plant sitter (PDF)",
    "",
    "And would you export the whole garden at once, or one plant at a time?",
  ].join("\n");

  ctx.task({
    id,
    repo: REPO,
    kind: "issue_question",
    number: 482,
    title,
    author: "marguerite-l",
    status: "needs_info",
    created: "1d9h",
    updated: "1d9h",
    fields: {
      summary,
      progress_percent: 0,
      issue_body: body,
      issue_brief_json: issueBrief(
        ctx,
        title,
        body,
        {
          headline: "Asks how to export the plant care log",
          request: "The reporter wants a copy of a year of watering and fertilizing entries and could not find an export.",
          motivation: "They want to keep their care history outside the app.",
          key_points: [
            "Looked in Settings and in each plant's Journal without finding an export.",
            "About one year of care entries.",
          ],
          open_questions: ["Which format is needed: CSV, PDF or a full backup?", "Whole garden or a single plant?"],
        },
        "1d8h59m"
      ),
      related_prs_json: "[]",
      ...ctx.commentActivity("1d8h58m", [
        {
          id: "IC_kwDOMx4Rd86Yr4Wb",
          kind: "comment",
          author: "marguerite-l",
          at: "3h5m",
          url: `${ctx.githubUrl(REPO, "issues", 482)}#issuecomment-2547705518`,
          body: "CSV would be perfect, I mostly want to open it in a spreadsheet. One plant at a time is fine, but the whole garden in one file would be even better.",
        },
      ]),
    },
  });

  ctx.decisions(id, [
    {
      at: "1d9h",
      phase: "triage",
      decision: "needs_info",
      why: summary,
      evidence: "kind=issue_question",
      result: "needs_info",
    },
  ]);
  ctx.draft({ task: id, targetType: "issue", targetNumber: 482, kind: "comment", body: draftBody, created: "1d9h" });
}

const STREAK_CALCULATOR_SWIFT = [
  "import Foundation",
  "",
  "public struct StreakCalculator: Sendable {",
  "    private let calendar: Calendar",
  "",
  "    public init() {",
  "        var calendar = Calendar(identifier: .gregorian)",
  '        calendar.timeZone = TimeZone(identifier: "UTC")!',
  "        self.calendar = calendar",
  "    }",
  "",
  "    public func currentStreak(of events: [CareEvent], kind: CareKind = .water, now: Date = .now) -> Int {",
  "        let days = Set(events.filter { $0.kind == kind }.map { calendar.startOfDay(for: $0.date) })",
  "        var cursor = calendar.startOfDay(for: now)",
  "        if !days.contains(cursor) {",
  "            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }",
  "            cursor = yesterday",
  "        }",
  "        var streak = 0",
  "        while days.contains(cursor) {",
  "            streak += 1",
  "            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }",
  "            cursor = previous",
  "        }",
  "        return streak",
  "    }",
  "}",
];

function seedStreakTimeZone(ctx: SeedContext): void {
  const id = "issue-484";
  const title = "Watering streak resets at midnight in UTC+13";
  const body = [
    "My watering streak on the Journal tab keeps resetting even though I water every day. I'm in Auckland (NZDT, UTC+13).",
    "",
    "**Steps**",
    "1. Water a plant in the evening, e.g. 8 pm",
    "2. Water it again the next morning around 9 am",
    "3. Check the Journal tab after lunch",
    "",
    "**Expected**",
    "The streak follows my local days and keeps going.",
    "",
    "**Actual**",
    "After 1 pm the streak card says \"0 days\" and \"Water a plant today to start a new streak\", even though I watered that morning. 1 pm here is midnight UTC, so it looks like the streak is counted in UTC days.",
    "",
    "**Device**",
    `iPhone 14, iOS 27.1, ${APP_VERSION}. Region New Zealand, 24-hour time.`,
  ].join("\n");
  const wt = ctx.worktree(REPO, id);
  const runDir = join(ctx.runsDir, id);
  const tabLabel = "Issue #484";
  const verifyTab = "Issue #484 · Verify";
  const fixSha = sha("sprout-ios:issue-484:fix");
  const fixPatch = hashHex("patch-id:sprout-ios:issue-484:fix", 40);
  const reproUdid = SIM_IPHONE_17;
  const problem =
    "People far east of UTC, such as in New Zealand, lost their watering streak every afternoon: after 1 pm local time the Journal card dropped to 0 days even if they had watered that morning.";
  const files = [
    "SproutKit/Sources/SproutKit/Streaks/StreakCalculator.swift",
    "SproutKit/Tests/SproutKitTests/StreakCalculatorTests.swift",
    "Sprout/Features/Journal/JournalModel.swift",
    "SproutWidgets/StreakWidget.swift",
    "CHANGELOG.md",
  ];

  const repro: Result = {
    task_id: id,
    kind: "issue_repro",
    engine: "claude",
    status: "reproduced",
    recommendation: "accept",
    hold_reason: "",
    simulator_udid: reproUdid,
    checks: [
      {
        name: "Build and launch on iPhone 17 Simulator",
        passed: true,
        notes: "Launched with TZ=Pacific/Auckland and the streak-23 debug seed",
      },
      {
        name: "Reproduce in Pacific/Auckland (run 1)",
        passed: true,
        screenshot: "repro-1.png",
        phase: "before",
        notes: "23 days of evening and morning waterings, the last at 09:10; at 13:05 NZDT the Journal card shows 0 days instead of 23",
      },
      {
        name: "Reproduce after reinstall (run 2)",
        passed: true,
        notes: "Morning waterings at 07:30 give the same 0-day card once the clock passes 13:00 NZDT",
      },
      { name: "Control: Europe/Berlin", passed: true, notes: "The same seed keeps a 23-day streak all day" },
    ],
    visual_change: true,
    visual_skip_reason: "",
    screenshots: ["repro-1.png"],
    screenshot_pairs: [],
    summary:
      "Reproduced twice with the Simulator in Pacific/Auckland: after 13:00 NZDT the Journal card shows 0 days despite a morning watering, because StreakCalculator buckets days in UTC.",
    decision_card: {
      verdict: "needs_review",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Reproduced twice in Pacific/Auckland. `StreakCalculator` uses a calendar pinned to UTC, so an evening watering and the next morning's watering land on the same UTC day and the following UTC day looks missed.",
      problem_and_impact:
        "Every user east of UTC+12 sees the streak reset after 1 pm, and users in other far-off time zones see it shift by a day. The streak is the main motivation feature on the Journal tab.",
      scope_summary:
        "`SproutKit/Sources/SproutKit/Streaks/StreakCalculator.swift`, used by the Journal streak card and `SproutWidgets/StreakWidget.swift`.",
      files_changed: [],
      verified_highlights: [
        "Reproduced twice from a fresh install with TZ=Pacific/Auckland",
        "The same seed in Europe/Berlin keeps a 23-day streak, isolating the time zone as the cause",
        "`StreakCalculator.init()` sets `calendar.timeZone = TimeZone(identifier: \"UTC\")`",
      ],
      unverified_gaps: [
        "Time zones west of UTC (e.g. America/Los_Angeles) should show the mirror problem in the evening; not run in the Simulator",
      ],
      review_caveats: [
        "The UTC calendar was added to make StreakCalculatorTests deterministic; the tests will need explicit time zones instead",
      ],
    },
    details_markdown: [
      "## Reproduction",
      "Launched with `SIMCTL_CHILD_TZ=Pacific/Auckland` and the `streak-23` debug seed: 23 consecutive days of waterings alternating between 20:00 and 09:10 NZDT.",
      "",
      "1. **Run 1:** at 12:55 NZDT the Journal card shows 23 days. At 13:05 NZDT (00:05 UTC) it drops to \"0 days · Water a plant today to start a new streak\" (`repro-1.png`).",
      "2. **Run 2 (reinstall, waterings at 07:30 NZDT):** the same drop to 0 days after 13:00 NZDT.",
      "3. **Control:** the same seed in `Europe/Berlin` keeps 23 days.",
      "",
      "## Suspected Root Cause",
      "`SproutKit/Sources/SproutKit/Streaks/StreakCalculator.swift:6-10` pins its calendar to UTC. In UTC+13, the 20:00 watering and the next day's 09:10 watering both fall on the same UTC day. Once 13:00 NZDT starts a new UTC day without a watering, the day before it also looks empty, so `currentStreak` returns 0.",
      "",
      "## Fix Direction",
      "Inject the calendar (default `.autoupdatingCurrent`), pass it from `JournalModel` and `StreakWidget`, and give `StreakCalculatorTests` explicit time zones.",
    ].join("\n"),
    draft_github_comment: "",
  };

  const implement: Result = {
    task_id: id,
    kind: "issue_fix",
    engine: "claude",
    status: "fix_ready_for_pr",
    simulator_udid: reproUdid,
    pr_title: "fix(streaks): count watering streak days in the local time zone",
    pr_body: [
      "Closes #484",
      "",
      "## Summary",
      "- `StreakCalculator` takes an injected `Calendar` (default `.autoupdatingCurrent`) instead of a calendar pinned to UTC",
      "- The Journal streak card and `StreakWidget` pass the same calendar, so both show the same count",
      "- `StreakCalculatorTests` cover Pacific/Auckland, Asia/Kolkata and America/Los_Angeles across a DST change",
      "",
      "## Verification",
      "- `make test` (431 tests) and `make lint` pass",
      "- iPhone 17 Simulator with `TZ=Pacific/Auckland`: the reporter's evening plus next-morning pattern keeps a 23-day streak after 13:00 NZDT",
    ].join("\n"),
    fixes_applied_by_agent: [
      "StreakCalculator buckets watering events with the user's current calendar and time zone instead of a fixed UTC calendar",
      "Journal streak card and StreakWidget share the injected calendar so both show the same count",
      "Added StreakCalculatorTests cases for Pacific/Auckland (UTC+13), Asia/Kolkata (UTC+5:30) and America/Los_Angeles across the November DST change",
      "CHANGELOG [Unreleased] entry referencing #484",
    ],
    checks: [
      { name: "make test", passed: true, notes: "431 tests, 0 failures (6 new StreakCalculatorTests cases)" },
      { name: "make lint", passed: true, notes: "SwiftLint: 0 violations in 214 files" },
      {
        name: "Streak across 13:00 NZDT in Pacific/Auckland",
        passed: true,
        screenshot: "after-1.png",
        phase: "after",
        notes: "Same seed as the repro: the Journal card keeps a 23-day streak at 13:05 NZDT",
      },
      { name: "StreakWidget matches the Journal card", passed: true, notes: "Small widget shows 23 days after a timeline reload" },
    ],
    needs_physical_device: false,
    visual_change: true,
    visual_skip_reason: "",
    screenshots: ["after-1.png"],
    screenshot_pairs: [{ before: "repro-1.png", after: "after-1.png", label: "Journal streak card at 13:05 NZDT" }],
    local_commit_sha: fixSha,
    summary:
      "Streaks now count local calendar days: StreakCalculator takes the user's calendar, the Journal card and StreakWidget share it, and a 23-day streak survives 13:00 NZDT in the Simulator.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Streak days now follow the phone's own calendar and time zone, so the Journal card and the widget keep counting through 1 pm in New Zealand and through the evening in time zones west of UTC.",
      problem_and_impact:
        "Before: users far from UTC lost their streak every day at UTC midnight. After: the streak changes at local midnight for everyone, and the widget agrees with the Journal card.",
      scope_summary:
        "StreakCalculator, the Journal model, StreakWidget and their tests, plus a CHANGELOG entry. No data migration: stored watering dates are unchanged.",
      files_changed: files,
      verified_highlights: [
        "Repro seed in Pacific/Auckland keeps 23 days at 13:05 NZDT on the iPhone 17 Simulator",
        "New tests cover UTC+13, UTC+5:30 and a DST change in America/Los_Angeles",
        "make test (431 tests) and make lint pass",
      ],
      unverified_gaps: ["Not checked on a physical device while the time zone changes with the app running"],
      review_caveats: [
        "Travellers see streak days follow their current time zone; flying west can merge two waterings into one day",
      ],
    },
    details_markdown: [
      "## Change",
      "- `StreakCalculator.init(calendar: Calendar = .autoupdatingCurrent)` replaces the UTC-pinned initializer.",
      "- `JournalModel` and `StreakWidget.Provider` pass `Calendar.autoupdatingCurrent`, so the widget refreshes with the same day boundaries.",
      "- `StreakCalculatorTests` build a calendar per test with `Calendar.gregorian(in:)` and add 6 cases: Auckland evening plus morning, Auckland 13:00 rollover, Kolkata half-hour offset, Los Angeles DST fall-back, a gap day, and a same-day double watering.",
      "",
      "## Verification",
      "- `make test`: 431 tests, 0 failures.",
      "- `make lint`: 0 violations.",
      "- Simulator (iPhone 17, `TZ=Pacific/Auckland`, `streak-23` seed): 23 days at 12:55 and at 13:05 NZDT (`after-1.png`).",
    ].join("\n"),
    draft_github_comment: "",
  };

  const verifySummary =
    "PASS: the streak follows local days in Pacific/Auckland and Asia/Kolkata; the repro seed keeps 23 days after 13:00 NZDT and the widget matches the Journal card.";
  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    simulator_udid: SIM_IPHONE_AIR,
    checks: [
      {
        name: "Independent Simulator verification in Pacific/Auckland",
        passed: true,
        screenshot: "verify-1.png",
        phase: "after",
        notes: "23-day streak at 13:05 NZDT with the repro seed on iPhone Air",
      },
      {
        name: "Streak across local midnight in Asia/Kolkata (UTC+5:30)",
        passed: true,
        notes: "Waterings at 23:50 and 00:10 IST count as two consecutive days",
      },
      {
        name: "swift test --package-path SproutKit --filter StreakCalculatorTests",
        passed: true,
        notes: "17 tests, 0 failures",
      },
    ],
    needs_physical_device: false,
    visual_change: true,
    visual_skip_reason: "",
    screenshots: ["verify-1.png"],
    screenshot_pairs: [{ before: "repro-1.png", after: "verify-1.png", label: "Journal streak card at 13:05 NZDT" }],
    summary: verifySummary,
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary: "Independently verified: streak days follow the local calendar, so the streak no longer resets at 1 pm NZDT.",
      problem_and_impact:
        "The reporter's exact pattern (an evening watering, then a morning watering) now keeps the streak in UTC+13 and UTC+5:30.",
      scope_summary: "Verified the patch at the fix commit on iPhone Air in two time zones, plus the SproutKit tests.",
      files_changed: files,
      verified_highlights: [
        "Repro seed keeps 23 days at 13:05 NZDT",
        "Half-hour offset (Asia/Kolkata) counts days at local midnight",
        "Widget and Journal card agree",
      ],
      unverified_gaps: [],
      review_caveats: [],
    },
    details_markdown: [
      "## Independent Verification",
      `- Built the fix commit \`${short(fixSha)}\` on iPhone Air (\`${SIM_IPHONE_AIR}\`) and replayed the \`streak-23\` seed with \`TZ=Pacific/Auckland\`: 23 days at 12:55 and 13:05 NZDT (\`verify-1.png\`).`,
      "- `TZ=Asia/Kolkata`: waterings at 23:50 and 00:10 IST count as two consecutive days.",
      "- `swift test --package-path SproutKit --filter StreakCalculatorTests`: 17 tests, 0 failures.",
      "- Diff reviewed: no stored-date migration, the calendar is injected at both call sites.",
    ].join("\n"),
    draft_github_comment: "",
  };

  const guidance =
    "Count streak days in the user's current time zone, keep the stored dates as they are, and make sure the widget and the Journal card agree.";
  const derived = derivedPath(ctx, reproUdid);
  const t = ctx.claudeTranscript(uuid(`${id}:implement`), wt, "20h3m");
  t.instruction(agentInstruction(ctx, id), 0)
    .thinking(
      "Implement run for #484. The repro already found the cause: StreakCalculator pins its calendar to UTC. Plan: inject a Calendar, update both call sites, add time zone tests, verify on the iPhone 17 Simulator in Pacific/Auckland, commit locally.",
      6
    )
    .tool("Bash", { command: `k9 progress ${id} 15 "Reading StreakCalculator and call sites"`, description: "Report progress to K9" }, 9, {
      output: `Progress updated: ${id} 15% (Reading StreakCalculator and call sites)`,
    })
    .tool("Read", { file_path: `${wt}/SproutKit/Sources/SproutKit/Streaks/StreakCalculator.swift` }, 14, {
      output: catN(STREAK_CALCULATOR_SWIFT),
      after: 0.4,
    })
    .tool("Grep", { pattern: "StreakCalculator\\(", path: wt, output_mode: "content", "-n": true }, 22, {
      output: [
        `${wt}/Sprout/Features/Journal/JournalModel.swift:31:    private let streaks = StreakCalculator()`,
        `${wt}/SproutWidgets/StreakWidget.swift:19:        let streak = StreakCalculator().currentStreak(of: events, now: entryDate)`,
        `${wt}/SproutKit/Tests/SproutKitTests/StreakCalculatorTests.swift:9:    private let calculator = StreakCalculator()`,
      ].join("\n"),
      after: 0.6,
    })
    .tool(
      "Edit",
      {
        file_path: `${wt}/SproutKit/Sources/SproutKit/Streaks/StreakCalculator.swift`,
        old_string: [
          "    public init() {",
          "        var calendar = Calendar(identifier: .gregorian)",
          '        calendar.timeZone = TimeZone(identifier: "UTC")!',
          "        self.calendar = calendar",
          "    }",
        ].join("\n"),
        new_string: ["    public init(calendar: Calendar = .autoupdatingCurrent) {", "        self.calendar = calendar", "    }"].join("\n"),
      },
      41,
      { output: `The file ${wt}/SproutKit/Sources/SproutKit/Streaks/StreakCalculator.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/Sprout/Features/Journal/JournalModel.swift`,
        old_string: "    private let streaks = StreakCalculator()",
        new_string: "    private let streaks = StreakCalculator(calendar: .autoupdatingCurrent)",
      },
      49,
      { output: `The file ${wt}/Sprout/Features/Journal/JournalModel.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/SproutWidgets/StreakWidget.swift`,
        old_string: "        let streak = StreakCalculator().currentStreak(of: events, now: entryDate)",
        new_string: "        let streak = StreakCalculator(calendar: .autoupdatingCurrent).currentStreak(of: events, now: entryDate)",
      },
      55,
      { output: `The file ${wt}/SproutWidgets/StreakWidget.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/SproutKit/Tests/SproutKitTests/StreakCalculatorTests.swift`,
        old_string: "    private let calculator = StreakCalculator()",
        new_string: [
          '    private let auckland = StreakCalculator(calendar: .gregorian(in: "Pacific/Auckland"))',
          '    private let kolkata = StreakCalculator(calendar: .gregorian(in: "Asia/Kolkata"))',
          '    private let losAngeles = StreakCalculator(calendar: .gregorian(in: "America/Los_Angeles"))',
          '    private let utc = StreakCalculator(calendar: .gregorian(in: "UTC"))',
        ].join("\n"),
      },
      88,
      { output: `The file ${wt}/SproutKit/Tests/SproutKitTests/StreakCalculatorTests.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Bash",
      { command: "swift test --package-path SproutKit --filter StreakCalculatorTests 2>&1 | tail -2", description: "Run the streak tests" },
      240,
      {
        output: [
          "\t Executed 17 tests, with 0 failures (0 unexpected) in 0.041 (0.043) seconds",
          "◇ Test run with 17 tests passed after 0.043 seconds.",
        ].join("\n"),
        after: 96,
      }
    )
    .tool("Bash", { command: `k9 progress ${id} 60 "Running make test and make lint"`, description: "Report progress to K9" }, 352, {
      output: `Progress updated: ${id} 60% (Running make test and make lint)`,
    })
    .tool(
      "Bash",
      { command: "make test 2>&1 | tail -2 && make lint 2>&1 | tail -1", description: "Run the full test suite and SwiftLint", timeout: 1200000 },
      356,
      {
        output: [
          "Executed 431 tests, with 0 failures (0 unexpected) in 212.448 (213.106) seconds",
          "** TEST SUCCEEDED **",
          "Done linting! Found 0 violations, 0 serious in 214 files.",
        ].join("\n"),
        after: 548,
      }
    )
    .tool("Bash", { command: `k9 progress ${id} 80 "Checking the streak in Pacific/Auckland"`, description: "Report progress to K9" }, 908, {
      output: `Progress updated: ${id} 80% (Checking the streak in Pacific/Auckland)`,
    })
    .tool(
      "Bash",
      {
        command: `xcodebuild -scheme Sprout -destination "platform=iOS Simulator,id=${reproUdid}" -derivedDataPath ${derived} ${casFlags(ctx)} build -quiet && xcrun simctl install ${reproUdid} ${appPath(ctx, reproUdid)} && SIMCTL_CHILD_TZ=Pacific/Auckland xcrun simctl launch --terminate-running-process ${reproUdid} com.fernleaf.sprout -SproutDebugSeed streak-23 -SproutDebugNow 2026-12-13T13:05:00+13:00 && sleep 4 && xcrun simctl io ${reproUdid} screenshot ${runDir}/after-1.png`,
        description: "Build, launch in Pacific/Auckland at 13:05 and capture after-1.png",
      },
      912,
      { output: `com.fernleaf.sprout: 51877\nWrote screenshot to: ${runDir}/after-1.png`, after: 186 }
    )
    .tool("Read", { file_path: `${runDir}/after-1.png` }, 1102, { output: "[image]", after: 0.4 })
    .say("The Journal card shows a 23-day streak at 13:05 NZDT with the same seed that produced 0 days in the repro. Committing.", 1110)
    .tool(
      "Bash",
      {
        command:
          'git add -A && git commit -q -m "fix(streaks): count watering streak days in the local time zone" && git log --oneline -1 && git diff --stat HEAD~1',
        description: "Commit the fix locally",
      },
      1124,
      {
        output: [
          `${short(fixSha)} fix(streaks): count watering streak days in the local time zone`,
          " CHANGELOG.md                                                 |  1 +",
          " Sprout/Features/Journal/JournalModel.swift                       |  2 +-",
          " SproutKit/Sources/SproutKit/Streaks/StreakCalculator.swift   |  6 +-",
          " SproutKit/Tests/SproutKitTests/StreakCalculatorTests.swift   | 98 ++++++++++++++++++---",
          " SproutWidgets/StreakWidget.swift                             |  2 +-",
          " 5 files changed, 94 insertions(+), 15 deletions(-)",
        ].join("\n"),
        after: 1.2,
      }
    )
    .tool("Write", { file_path: `${runDir}/result.json.tmp`, content: JSON.stringify(implement, null, 2) }, 1170, {
      output: `File created successfully at: ${runDir}/result.json.tmp`,
      after: 0.3,
    })
    .tool("Bash", { command: `mv ${runDir}/result.json.tmp ${runDir}/result.json`, description: "Publish result.json" }, 1174, {
      output: "",
      after: 0.2,
    })
    .say(
      `Done. StreakCalculator now uses the injected local calendar, and the Journal card and StreakWidget share it. make test (431) and make lint pass, and the repro seed keeps a 23-day streak at 13:05 NZDT (after-1.png, paired with repro-1.png). Committed ${short(fixSha)} on k9/issue-484; result.json reports fix_ready_for_pr.`,
      1180
    );

  ctx.task({
    id,
    repo: REPO,
    kind: "issue_bug",
    number: 484,
    title,
    author: "aroha-w",
    status: "fix_ready_for_pr",
    created: "1d6h",
    updated: "19h21m",
    started: "19h42m30s",
    finished: "19h21m",
    lastActivity: "19h21m",
    fields: {
      engine: "claude",
      summary: problem,
      worktree_path: wt,
      branch_name: "k9/issue-484",
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindowId(id, "verify"),
      rex_session_label: verifyTab,
      simulator_udid: null,
      progress_percent: 100,
      progress_step: "Finished (fix_ready_for_pr)",
      live_activity: null,
      fixes_json: JSON.stringify(implement.fixes_applied_by_agent),
      verifier_verdict: "PASS",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: fixSha,
      verified_patch_id: fixPatch,
      comment_slop_json: cleanSlop(ctx, 5, "19h21m"),
      risk_floor: null,
      issue_body: body,
      issue_brief_json: issueBrief(
        ctx,
        title,
        body,
        {
          headline: "Watering streak resets after 1 pm in New Zealand",
          request:
            "The Journal streak card drops to 0 days after 1 pm NZDT even though the reporter watered that morning. They expect the streak to follow their local calendar days.",
          motivation: "They water every day and keep losing the streak they are trying to build.",
          key_points: [
            "An evening watering followed by a morning watering still ends in a 0-day streak.",
            "The reset happens at 1 pm NZDT, which is midnight UTC.",
            "The reporter suspects streak days are calculated in UTC.",
          ],
          open_questions: [],
        },
        "1d5h59m"
      ),
      related_prs_json: "[]",
    },
  });

  const reproRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "claude",
    created: "1d6h",
    started: "1d5h58m",
    finished: "1d5h27m",
    result: repro,
    headSha: sha("sprout-ios:main:1d6h"),
  });
  const implementRun = ctx.run({
    task: id,
    kind: "implement",
    status: "done",
    requestedBy: "operator",
    engine: "claude",
    created: "20h4m",
    started: "20h3m",
    finished: "19h43m",
    request: { guidance },
    result: implement,
    headSha: fixSha,
    patchId: fixPatch,
    transcript: t,
  });
  const verifyRun = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "19h42m58s",
    started: "19h42m30s",
    finished: "19h21m",
    result: verify,
    headSha: fixSha,
    patchId: fixPatch,
    verdict: "PASS",
  });

  ctx.screenshot(id, "repro-1.png", "streak-before.png");
  ctx.screenshot(id, "verify-1.png", "streak-after.png");
  ctx.result(id, repro, "result-repro.json");
  ctx.result(id, implement, "result-prior.json");
  ctx.result(id, verify);
  const reproHistory = ctx.historyResult(id, reproRun, "default", repro);
  ctx.screenshot(id, "repro-1.png", "streak-before.png", reproHistory);
  const implementHistory = ctx.historyResult(id, implementRun, "implement", implement);
  ctx.screenshot(id, "after-1.png", "streak-after.png", implementHistory);
  const verifyHistory = ctx.historyResult(id, verifyRun, "verify", verify);
  ctx.screenshot(id, "verify-1.png", "streak-after.png", verifyHistory);

  ctx.decisions(id, [
    {
      at: "1d6h",
      phase: "triage",
      decision: "dispatch_repro",
      why: "[claude] Streak resets daily for a UTC+13 user; clear steps, reproducible by setting the Simulator time zone",
      evidence: "kind=issue_bug",
      result: "queued",
    },
    {
      at: "1d5h58m",
      phase: "start",
      decision: "dispatch:issue-repro.md",
      why: "Launched in Rex (claude)",
      evidence: startEvidence(reproRun, "default", "system", "claude", tabLabel),
      result: "running",
    },
    {
      at: "1d5h27m",
      phase: "complete",
      decision: "reproduced",
      why: repro.summary,
      evidence: "run=default kind=issue_repro shots=1",
      result: "reproduced",
    },
    {
      at: "20h3m",
      phase: "start",
      decision: "dispatch:issue-fix.md",
      why: "Launched in Rex (claude)",
      evidence: startEvidence(implementRun, "implement", "operator", "claude", tabLabel),
      result: "running",
    },
    {
      at: "19h43m",
      phase: "complete",
      decision: "fix_ready_for_pr",
      why: implement.summary,
      evidence: "run=implement kind=issue_fix shots=2",
      result: "fix_ready_for_pr",
    },
    {
      at: "19h42m58s",
      phase: "autonomy",
      decision: "auto-verify-after-qa",
      why: "Triggered independent verification after implement run",
      evidence: `autonomy=babysit head=${short(fixSha)}`,
      result: "queued",
    },
    {
      at: "19h42m58s",
      phase: "verify",
      decision: "queue-verifier:agy",
      why: "independent verification requested (author=claude)",
      evidence: "reviewer=agy by=autonomy",
      result: "queued",
    },
    {
      at: "19h42m30s",
      phase: "start",
      decision: "dispatch:pr-verify.md",
      why: "Independent verification (agy)",
      evidence: startEvidence(verifyRun, "verify", "autonomy", "agy", verifyTab),
      result: "running",
    },
    {
      at: "19h21m",
      phase: "verify",
      decision: "verifier:PASS",
      why: verifySummary,
      evidence: `engine=agy head=${short(fixSha)} patchId=${fixPatch.slice(0, 12)}`,
      result: "PASS",
    },
  ]);
  ctx.report(id);
}

function seedPlantIdEval(ctx: SeedContext): void {
  const id = "eval-plant-id-from-photo-2";
  const title = "Identify plants from a photo on-device";
  const description = [
    "When adding a plant, let people take or pick a photo and suggest the species, entirely on-device (photos never leave the phone). Prefill the name, light and watering defaults from the match, and keep the species picker as a fallback.",
    "",
    "Evaluate model size and delivery, accuracy on common houseplants, and how it fits the Add Plant flow.",
  ].join("\n");
  const repoPath = ctx.repoPath(REPO);
  const runDir = join(ctx.runsDir, id);
  const label = "Eval idea";
  const holdReason =
    "Needs a licensed houseplant training set and a decision on shipping the model in the app bundle or through Background Assets; revisit once both are settled.";
  const problem =
    "Choosing the species is the slowest and most error-prone step of adding a plant: people scroll a list of 412 species, and a wrong pick gives the plant the wrong watering and light defaults.";

  const result: Result = {
    task_id: id,
    kind: "issue_feature",
    engine: "claude",
    status: "needs_review",
    recommendation: "defer",
    needs_hands_on_test: false,
    hands_on_test_plan: "",
    hold_reason: holdReason,
    summary:
      "Defer: the app integration is about a week of work, but there is no licensed houseplant training set and the 8-15 MB model needs a delivery decision (bundle vs Background Assets) first.",
    decision_card: {
      verdict: "needs_review",
      risk_level: "medium",
      problem_solved: problem,
      solution_summary:
        "Classify the cover photo with an on-device Core ML model and suggest the top three species, keeping the picker as a fallback. Worth doing, but only after the training data and model delivery are settled.",
      problem_and_impact:
        "Faster onboarding and better default schedules for new plants. Wrong suggestions for look-alike species, including some that are toxic to pets, would erode trust if presented as certain.",
      scope_summary:
        "App side: AddPlantView, a new SpeciesSuggester in SproutKit and a Core ML model resource. Model side: data licensing, training and evaluation, which is the unknown part.",
      files_changed: [],
      verified_highlights: [
        "AddPlantView already captures a cover photo through PhotosPicker before the species step",
        "SpeciesCatalog.json lists 412 species; no Vision or Core ML code exists in the app yet",
        "ADR 0007 requires photos to stay on the device, which rules out a cloud classifier",
      ],
      unverified_gaps: [
        "No accuracy numbers: needs a candidate model and a labelled test set",
        "Model size is an estimate for a MobileNet-class classifier with 8-bit palettization",
      ],
      review_caveats: [
        "Bundling the model adds roughly a third to the 38.4 MB download",
        "Look-alike species (e.g. Dieffenbachia and Aglaonema) differ in pet toxicity; suggestions must read as suggestions",
      ],
    },
    details_markdown: [
      "## Value",
      "Species choice drives the default watering interval and light requirement. A photo suggestion shortens onboarding and reduces wrong schedules, which are the most common cause of \"my plant died\" support mail.",
      "",
      "## Current State",
      "- `Sprout/Features/Home/AddPlantView.swift` asks for a cover photo (PhotosPicker or camera), then shows a searchable `SpeciesPicker` over `SpeciesCatalog.json` (412 species).",
      "- No Vision or Core ML usage anywhere in the app.",
      "- `docs/decisions/0007-photos-stay-on-device.md`: plant photos are never uploaded, so a server-side classifier is out.",
      "- Vision's built-in `ClassifyImageRequest` returns broad categories (for example \"plant\", \"flower\", \"cactus\"), not the species in the catalog.",
      "",
      "## Approach",
      "A custom image classifier (MobileNet-class, fine-tuned on houseplants), converted to Core ML with 8-bit palettization: roughly 8-15 MB. Run it with Vision's `CoreMLRequest` on the cover photo, show the top three matches with confidence, and keep the picker as a fallback.",
      "",
      "## Scope & Effort",
      "About 1 week for the app integration. The model is the unknown: licensing or collecting data, training and evaluation would take 2-4 weeks, or a licensed model could replace that work.",
      "",
      "## Risks",
      "- No licensed houseplant dataset today; scraped images are not an option.",
      "- App size: 38.4 MB today; bundling adds about a third. Background Assets avoids that but needs hosting.",
      "- Misidentified toxic look-alikes matter for pet owners.",
      "",
      "## Open Questions",
      "- License a model or train our own?",
      "- Bundle the model or download it with Background Assets?",
      "- What accuracy bar must it meet before shipping (for example top-3 at 90% on the 50 most common species)?",
    ].join("\n"),
    draft_github_comment: "",
  };

  const t = ctx.claudeTranscript(uuid(`${id}:default`), repoPath, "1d1h58m");
  t.instruction(agentInstruction(ctx, id), 0)
    .thinking(
      "Standalone evaluation from the maintainer: on-device plant identification. Check the Add Plant flow, the species catalog, any existing ML code, constraints on photos, and app size.",
      5
    )
    .tool("Bash", { command: `k9 progress ${id} 15 "Reviewing the Add Plant flow"`, description: "Report progress to K9" }, 9, {
      output: `Progress updated: ${id} 15% (Reviewing the Add Plant flow)`,
    })
    .tool("Read", { file_path: `${repoPath}/Sprout/Features/Home/AddPlantView.swift`, offset: 22, limit: 16 }, 15, {
      output: catN(
        [
          "    var body: some View {",
          "        Form {",
          "            Section {",
          "                CoverPhotoPicker(selection: $coverPhoto)",
          "            }",
          '            Section("Species") {',
          "                SpeciesPicker(selection: $species, catalog: catalog)",
          "            }",
          '            Section("Details") {',
          '                TextField("Name", text: $name)',
          "                RoomPicker(selection: $room)",
          "            }",
          "        }",
          '        .navigationTitle("Add Plant")',
          "        .onChange(of: species) { _, newValue in applyDefaults(from: newValue) }",
          "    }",
        ],
        22
      ),
      after: 0.4,
    })
    .tool(
      "Bash",
      {
        command: "jq length SproutKit/Sources/SproutKit/Resources/SpeciesCatalog.json && jq -r '.[0:3][] | .name' SproutKit/Sources/SproutKit/Resources/SpeciesCatalog.json",
        description: "Count the species in the catalog",
      },
      27,
      { output: "412\nMonstera Deliciosa\nFiddle Leaf Fig\nSnake Plant", after: 0.6 }
    )
    .tool("Grep", { pattern: "import (Vision|CoreML)", path: repoPath, output_mode: "files_with_matches" }, 34, {
      output: "No files found",
      after: 0.5,
    })
    .tool("Read", { file_path: `${repoPath}/docs/decisions/0007-photos-stay-on-device.md` }, 41, {
      output: catN([
        "# 7. Plant photos stay on the device",
        "",
        "Status: accepted (2025-11-04)",
        "",
        "## Decision",
        "Plant photos are stored by PhotoStore on the device and are never uploaded to sproutd or third parties.",
        "Sync carries photo metadata only. Features that need image analysis must run on-device.",
      ]),
      after: 0.3,
    })
    .tool("Bash", { command: "head -4 docs/release/size-report.md", description: "Check the current app download size" }, 52, {
      output: [
        "# App size report",
        "",
        "| Version | Download (iPhone 17 Pro, thinned) | Install |",
        "| 3.8.1 (412) | 38.4 MB | 92.7 MB |",
      ].join("\n"),
      after: 0.3,
    })
    .thinking(
      "The flow already captures a photo first, so a suggestion step fits naturally. The blockers are not code: no training data license, and a bundled model adds about a third to the download. That is a defer with a clear hold reason rather than accept.",
      70
    )
    .tool("Bash", { command: `k9 progress ${id} 80 "Writing the evaluation"`, description: "Report progress to K9" }, 360, {
      output: `Progress updated: ${id} 80% (Writing the evaluation)`,
    })
    .tool("Write", { file_path: `${runDir}/result.json.tmp`, content: JSON.stringify(result, null, 2) }, 1032, {
      output: `File created successfully at: ${runDir}/result.json.tmp`,
      after: 0.3,
    })
    .tool("Bash", { command: `mv ${runDir}/result.json.tmp ${runDir}/result.json`, description: "Publish result.json" }, 1037, {
      output: "",
      after: 0.2,
    })
    .say(
      "Evaluation written: defer. The Add Plant flow already takes a photo first, so the integration is about a week, but there is no licensed training set and the model (8-15 MB) needs a bundle vs Background Assets decision. ADR 0007 rules out cloud classification.",
      1042
    );

  ctx.task({
    id,
    repo: REPO,
    kind: "feature_eval",
    number: 0,
    title,
    author: "jmoreau",
    status: "needs_review",
    created: "1d2h",
    updated: "1d1h40m",
    started: "1d1h58m",
    finished: "1d1h40m",
    lastActivity: "1d1h40m",
    url: "",
    fields: {
      engine: "claude",
      summary: problem,
      worktree_path: repoPath,
      branch_name: null,
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindowId(id, "default"),
      rex_session_label: label,
      simulator_udid: null,
      progress_percent: 100,
      progress_step: "Finished (needs_review)",
      live_activity: null,
      eval_stage: "reviewed",
      eval_recommendation: "defer",
      eval_needs_hands_on_test: 0,
      eval_hands_on_test_plan: null,
      issue_body: description,
      issue_brief_json: issueBrief(
        ctx,
        title,
        description,
        {
          headline: "Suggest the species from a photo when adding a plant",
          request:
            "Identify the plant from its cover photo on the device and prefill name, light and watering defaults, with the species picker as a fallback.",
          motivation: "Picking the right species is slow and mistakes lead to wrong care schedules.",
          key_points: [
            "Photos must never leave the phone.",
            "Suggestions prefill defaults; the picker stays available.",
            "The evaluation should cover model size, accuracy and flow fit.",
          ],
          open_questions: ["What accuracy is good enough to show a suggestion at all?"],
        },
        "1d1h59m"
      ),
      related_prs_json: "[]",
    },
  });

  const runId = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "operator",
    engine: "claude",
    created: "1d2h",
    started: "1d1h58m",
    finished: "1d1h40m",
    result,
    transcript: t,
  });
  ctx.result(id, result);
  ctx.historyResult(id, runId, "default", result);

  ctx.decisions(id, [
    {
      at: "1d2h",
      phase: "triage",
      decision: "evaluate_feature",
      why: "Created feature evaluation (standalone)",
      evidence: "by=operator",
      result: "queued",
    },
    {
      at: "1d1h58m",
      phase: "start",
      decision: "dispatch:issue-feature.md",
      why: "Lightweight evaluation (claude)",
      evidence: startEvidence(runId, "default", "operator", "claude", label),
      result: "running",
    },
    {
      at: "1d1h40m",
      phase: "complete",
      decision: "needs_review",
      why: result.summary,
      evidence: "run=default kind=issue_feature shots=0",
      result: "needs_review",
    },
  ]);
  ctx.report(id);
}

function seedDarkModeContrast(ctx: SeedContext): void {
  const id = "issue-469";
  const title = "Care tips text has low contrast in dark mode";
  const body = [
    "In dark mode the care tips on a plant's page are really hard to read. The grey text on the dark green card almost disappears.",
    "",
    "**Steps**",
    "1. Turn on Dark Mode",
    "2. Open any plant, e.g. Calathea Orbifolia",
    "3. Scroll down to \"Care tips\"",
    "",
    "**Expected**",
    "Text that is as readable as in light mode.",
    "",
    "**Actual**",
    "Very low contrast. I checked a screenshot with a contrast checker and the tip text against the card background is about 2.1:1.",
    "",
    `iPhone 16, iOS 27.1, ${APP_VERSION}, default text size`,
  ].join("\n");
  const summary =
    "[claude] Dark mode contrast bug in the plant care tips card; clear steps and a measured 2.1:1 ratio, reproducible in the Simulator";

  ctx.task({
    id,
    repo: REPO,
    kind: "issue_bug",
    number: 469,
    title,
    author: "jonas-wirth",
    status: "queued",
    created: "11m",
    updated: "11m",
    fields: {
      summary,
      progress_percent: 0,
      issue_body: body,
      issue_brief_json: issueBrief(
        ctx,
        title,
        body,
        {
          headline: "Care tips are hard to read in dark mode",
          request:
            "The care tips text on a plant's page has very low contrast in dark mode and should be as readable as in light mode.",
          motivation: "The reporter cannot read the care advice comfortably at night.",
          key_points: [
            "Seen on Calathea Orbifolia's care tips; likely affects every plant.",
            "Measured contrast is about 2.1:1, well below the 4.5:1 WCAG AA minimum for body text.",
            "Default text size, so this is not a Dynamic Type issue.",
          ],
          open_questions: [],
        },
        "10m"
      ),
      related_prs_json: "[]",
    },
  });

  ctx.run({
    task: id,
    kind: "default",
    status: "pending",
    requestedBy: "system",
    engine: "claude",
    created: "11m",
  });

  ctx.decisions(id, [
    {
      at: "11m",
      phase: "triage",
      decision: "dispatch_repro",
      why: summary,
      evidence: "kind=issue_bug",
      result: "queued",
    },
  ]);
}

function seedCareScheduleBranch(ctx: SeedContext): void {
  const id = "local-feature-care-schedule-v2";
  const title = "feat(schedule): water on chosen weekdays";
  const branch = "feature/care-schedule-v2";
  const wt = ctx.worktree(REPO, id);
  const runDir = join(ctx.runsDir, id);
  const qaTab = `Local ${branch}`;
  const verifyTab = `Local ${branch} · Verify`;
  const branchHead = sha("sprout-ios:care-schedule-v2:head");
  const fixSha = sha("sprout-ios:care-schedule-v2:agent-fix");
  const fixPatch = hashHex("patch-id:sprout-ios:care-schedule-v2", 40);
  const udid = SIM_IPHONE_17;
  const derived = derivedPath(ctx, udid);
  const guidance =
    "Focus on reminders: weekday schedules must fire on the right days across DST and after editing a schedule. Existing interval schedules must keep working after the upgrade.";
  const problem =
    "Plants can only be watered every N days today, which does not match how people actually care for plants, such as watering on Mondays and Thursdays.";
  const files = [
    "SproutKit/Sources/SproutKit/Models/CareSchedule.swift",
    "SproutKit/Sources/SproutKit/Models/SchemaV4.swift",
    "SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift",
    "SproutKit/Tests/SproutKitTests/CareScheduleTests.swift",
    "SproutKit/Tests/SproutKitTests/ReminderSchedulerTests.swift",
    "Sprout/Features/PlantDetail/CareScheduleEditor.swift",
    "Sprout/Features/PlantDetail/WeekdayPicker.swift",
    "Sprout/Features/Today/TodayModel.swift",
    "CHANGELOG.md",
  ];
  const notificationCaveat =
    "Repeating weekday triggers use one pending notification per plant and chosen weekday; iOS keeps at most 64, so a garden of 10 plants watered on every weekday would exceed it";

  const qa: Result = {
    task_id: id,
    kind: "local_qa",
    engine: "claude",
    status: "fix_ready_for_pr",
    simulator_udid: udid,
    pr_title: "feat(schedule): water on chosen weekdays",
    pr_body: [
      "## Summary",
      "- `CareSchedule` gains a `.weekdays(Set<Weekday>, at: DateComponents)` recurrence next to the existing interval schedules",
      "- The care schedule editor gets a weekday picker; existing schedules migrate to `.interval(days:)` in SchemaV4",
      "- `ReminderScheduler` uses repeating `UNCalendarNotificationTrigger`s for weekday schedules, so reminders keep their local time across DST",
      "- Fix: a schedule that includes today now fires today when the reminder time is still ahead",
      "",
      "## Verification",
      "- `make test` (433 tests) and `make lint` pass",
      "- iPhone 17 Simulator: Monday 07:30 with Mon/Wed/Fri at 09:00 shows \"Water Monstera Deliciosa at 9:00 AM\" on Today",
      "- A 3.8.1 store with interval schedules migrates without changing the next due dates",
    ].join("\n"),
    fixes_applied_by_agent: [
      "ReminderScheduler now includes today when today's weekday is selected and the reminder time is still ahead; it started searching from tomorrow, so a Monday schedule created on Monday morning first fired a week later",
    ],
    checks: [
      { name: "make test", passed: true, notes: "433 tests, 0 failures (8 new in CareScheduleTests and ReminderSchedulerTests)" },
      { name: "make lint", passed: true, notes: "SwiftLint: 0 violations in 219 files" },
      {
        name: "Weekday reminder fires today when today is selected",
        passed: true,
        screenshot: "after-1.png",
        phase: "after",
        notes: "Monday 07:30, Mon/Wed/Fri at 09:00: Today lists Water Monstera Deliciosa at 9:00 AM (it showed Wednesday before the fix)",
      },
      {
        name: "Editing weekdays reschedules pending notifications",
        passed: true,
        notes: "Switching Mon/Wed/Fri to Tue/Sat replaces 3 pending requests with 2",
      },
      {
        name: "Upgrade from 3.8.1 keeps interval schedules",
        passed: true,
        notes: "Store from 3.8.1 with every-7-days schedules migrates to .interval(days: 7); next due dates unchanged",
      },
      {
        name: "Weekday trigger across the March DST change",
        passed: true,
        notes: "CareScheduleTests: Monday 09:00 stays 09:00 local on 2027-03-29 in Europe/Berlin",
      },
    ],
    needs_physical_device: false,
    visual_change: true,
    visual_skip_reason: "",
    screenshots: ["after-1.png"],
    screenshot_pairs: [],
    local_commit_sha: fixSha,
    summary:
      "Weekday schedules work end to end after one agent fix: ReminderScheduler skipped today when today's weekday was selected. make test (433) and make lint pass, and interval schedules survive the upgrade.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Adds weekday schedules with a picker in the care schedule editor and calendar-based reminders. QA found and fixed one bug where a schedule including today skipped to the following week.",
      problem_and_impact:
        "People can water on fixed weekdays instead of every N days. Reminders arrive at the chosen local time on those days, including across daylight saving changes.",
      scope_summary:
        "SproutKit model, migration and ReminderScheduler; the plant detail schedule editor; the Today model. Interval schedules keep working unchanged.",
      files_changed: files,
      verified_highlights: [
        "Monday schedule created on Monday morning fires the same day after the fix",
        "Editing weekdays replaces pending notification requests",
        "3.8.1 stores migrate to interval schedules with unchanged due dates",
        "make test (433 tests) and make lint pass",
      ],
      unverified_gaps: ["Notification delivery on a physical device was not observed; the Simulator only shows pending requests"],
      review_caveats: [notificationCaveat],
    },
    details_markdown: [
      "## Branch",
      `\`${branch}\`, 5 commits ahead of \`origin/main\` when queued, plus one QA fix commit (\`${short(fixSha)}\`).`,
      "",
      "## Agent Fix",
      "`ReminderScheduler.nextWeekdayDates(for:after:)` started its search at the start of tomorrow, so a schedule that included today never fired today. It now starts at `now` and keeps today's occurrence when the reminder time is still ahead. `ReminderSchedulerTests.testWeekdayScheduleIncludesTodayBeforeReminderTime` covers it.",
      "",
      "## Verification",
      "- `make test`: 433 tests, 0 failures. `make lint`: 0 violations.",
      "- iPhone 17 Simulator, `-SproutDebugNow 2026-12-14T07:30:00` (Monday): Monstera Deliciosa on Mon/Wed/Fri at 09:00 is due today at 9:00 AM (`after-1.png`).",
      "- Editing to Tue/Sat replaces the pending requests (3 → 2).",
      "- Importing a 3.8.1 store keeps every-N-days schedules and their next due dates.",
      "",
      "## Caveat",
      `- ${notificationCaveat}.`,
    ].join("\n"),
    draft_github_comment: "",
  };

  const verifySummary =
    "PASS+NOTES: weekday reminders fire on the chosen days, including today, and editing reschedules them; the weekday chips read as single letters in VoiceOver.";
  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: "agy",
    status: "ready_to_merge",
    verifier_verdict: "PASS+NOTES",
    simulator_udid: SIM_IPHONE_AIR,
    checks: [
      {
        name: "Independent Simulator verification",
        passed: true,
        screenshot: "verify-1.png",
        phase: "after",
        notes: "Monday 07:30, Mon/Wed/Fri at 09:00 on iPhone Air: Today shows Water Monstera Deliciosa at 9:00 AM",
      },
      { name: "Edit schedule to Tue/Sat", passed: true, notes: "Pending requests for Monstera Deliciosa: 3 → 2, next due Tuesday 09:00" },
      {
        name: "swift test --package-path SproutKit --filter 'CareScheduleTests|ReminderSchedulerTests'",
        passed: true,
        notes: "29 tests, 0 failures",
      },
      {
        name: "VoiceOver on the weekday picker",
        passed: true,
        notes: "Works, but the chips are announced as \"M\", \"T\", \"W\" instead of weekday names",
      },
    ],
    needs_physical_device: false,
    visual_change: true,
    visual_skip_reason: "",
    screenshots: ["verify-1.png"],
    screenshot_pairs: [],
    summary: verifySummary,
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Independently verified: weekday schedules fire on the chosen days, including today, and editing them reschedules reminders.",
      problem_and_impact: "Weekday watering works as described; one accessibility note on the picker labels.",
      scope_summary: `Verified the branch at ${short(fixSha)} on iPhone Air plus the SproutKit schedule tests.`,
      files_changed: files,
      verified_highlights: [
        "Today shows the Monday 09:00 watering on Monday morning",
        "Editing weekdays replaces pending requests",
        "29 schedule and scheduler tests pass",
      ],
      unverified_gaps: [],
      review_caveats: [
        "Weekday chips need accessibility labels with full weekday names",
        notificationCaveat,
      ],
    },
    details_markdown: [
      "## Independent Verification",
      `- Built \`${short(fixSha)}\` on iPhone Air (\`${SIM_IPHONE_AIR}\`) with \`-SproutDebugNow 2026-12-14T07:30:00\`: Today lists Water Monstera Deliciosa at 9:00 AM (\`verify-1.png\`).`,
      "- Changed the schedule to Tue/Sat in the editor: pending requests went from 3 to 2 and the next due date moved to Tuesday 09:00.",
      "- `swift test --package-path SproutKit --filter 'CareScheduleTests|ReminderSchedulerTests'`: 29 tests, 0 failures.",
      "",
      "## Notes",
      "- `WeekdayPicker` chips use `Text(weekday.veryShortSymbol)` without an accessibility label, so VoiceOver reads single letters.",
      `- ${notificationCaveat}.`,
    ].join("\n"),
    draft_github_comment: "",
  };

  const t = ctx.claudeTranscript(uuid(`${id}:default`), wt, "7h3m");
  t.instruction(agentInstruction(ctx, id), 0)
    .thinking(
      "Pre-PR QA for the maintainer's branch feature/care-schedule-v2. Guidance: weekday reminders across DST and after edits, plus interval schedules after upgrade. Start with the diff, then tests, then the Simulator.",
      6
    )
    .tool("Bash", { command: `k9 progress ${id} 10 "Reviewing branch diff"`, description: "Report progress to K9" }, 9, {
      output: `Progress updated: ${id} 10% (Reviewing branch diff)`,
    })
    .tool("Bash", { command: "git log --oneline origin/main..HEAD", description: "List the branch commits" }, 14, {
      output: [
        `${short(branchHead)} feat(schedule): water on chosen weekdays`,
        `${short(sha("care-schedule-v2:4"))} test(schedule): cover weekday recurrence across DST`,
        `${short(sha("care-schedule-v2:3"))} feat(reminders): schedule weekday reminders with calendar triggers`,
        `${short(sha("care-schedule-v2:2"))} feat(schedule): weekday picker in the care schedule editor`,
        `${short(sha("care-schedule-v2:1"))} feat(schedule): add weekday recurrence to CareSchedule`,
      ].join("\n"),
      after: 0.5,
    })
    .tool("Bash", { command: "git diff --stat origin/main...HEAD | tail -1", description: "Summarize the branch diff" }, 18, {
      output: " 9 files changed, 341 insertions(+), 38 deletions(-)",
      after: 0.4,
    })
    .tool(
      "Read",
      { file_path: `${wt}/SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift`, offset: 52, limit: 16 },
      27,
      {
        output: catN(
          [
            "    func nextWeekdayDates(for schedule: WeekdaySchedule, after now: Date, count: Int) -> [Date] {",
            "        var dates: [Date] = []",
            "        var day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!",
            "        while dates.count < count {",
            "            let weekday = Weekday(calendar.component(.weekday, from: day))",
            "            if schedule.days.contains(weekday),",
            "               let fire = calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: day) {",
            "                dates.append(fire)",
            "            }",
            "            day = calendar.date(byAdding: .day, value: 1, to: day)!",
            "        }",
            "        return dates",
            "    }",
          ],
          52
        ),
        after: 0.4,
      }
    )
    .thinking(
      "The search starts at tomorrow's midnight. If today is a chosen weekday and the reminder time is still ahead, today's occurrence is skipped. Confirm on the Simulator before changing anything.",
      44
    )
    .tool("Bash", { command: `k9 progress ${id} 30 "Running make test and make lint"`, description: "Report progress to K9" }, 48, {
      output: `Progress updated: ${id} 30% (Running make test and make lint)`,
    })
    .tool("Bash", { command: "make test 2>&1 | tail -2 && make lint 2>&1 | tail -1", description: "Run the full test suite and SwiftLint", timeout: 1200000 }, 52, {
      output: [
        "Executed 432 tests, with 0 failures (0 unexpected) in 219.071 (219.884) seconds",
        "** TEST SUCCEEDED **",
        "Done linting! Found 0 violations, 0 serious in 219 files.",
      ].join("\n"),
      after: 552,
    })
    .tool("Bash", { command: `k9 progress ${id} 50 "Checking weekday reminders on iPhone 17"`, description: "Report progress to K9" }, 610, {
      output: `Progress updated: ${id} 50% (Checking weekday reminders on iPhone 17)`,
    })
    .tool(
      "Bash",
      {
        command: `xcodebuild -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath ${derived} ${casFlags(ctx)} build -quiet && xcrun simctl install ${udid} ${appPath(ctx, udid)} && xcrun simctl launch --console-pty --terminate-running-process ${udid} com.fernleaf.sprout -SproutUITestSeed garden-7 -SproutDebugNow 2026-12-14T07:30:00 -SproutDebugSchedule "monstera=mon,wed,fri@09:00" -SproutDebugDumpReminders 2>&1 | grep Reminders`,
        description: "Launch on Monday 07:30 with a Mon/Wed/Fri schedule and dump reminders",
      },
      615,
      {
        output: "[Reminders] Monstera Deliciosa: weekdays Mon,Wed,Fri 09:00 -> next 2026-12-16 09:00 (Wed)",
        after: 214,
      }
    )
    .say("Confirmed: on Monday 07:30 the Mon/Wed/Fri 09:00 schedule skips today and first fires on Wednesday. Fixing the search start.", 836)
    .tool(
      "Edit",
      {
        file_path: `${wt}/SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift`,
        old_string: "        var day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!",
        new_string: "        var day = calendar.startOfDay(for: now)",
      },
      848,
      { output: `The file ${wt}/SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift`,
        old_string: [
          "               let fire = calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: day) {",
          "                dates.append(fire)",
        ].join("\n"),
        new_string: [
          "               let fire = calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: day),",
          "               fire > now {",
          "                dates.append(fire)",
        ].join("\n"),
      },
      861,
      { output: `The file ${wt}/SproutKit/Sources/SproutKit/Reminders/ReminderScheduler.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/SproutKit/Tests/SproutKitTests/ReminderSchedulerTests.swift`,
        old_string: "    func testWeekdayScheduleSkipsUnselectedDays() {",
        new_string: [
          "    func testWeekdayScheduleIncludesTodayBeforeReminderTime() {",
          '        let monday = date("2026-12-14T07:30:00")',
          "        let dates = scheduler.nextWeekdayDates(for: .init(days: [.monday, .wednesday], hour: 9, minute: 0), after: monday, count: 2)",
          '        XCTAssertEqual(dates, [date("2026-12-14T09:00:00"), date("2026-12-16T09:00:00")])',
          "    }",
          "",
          "    func testWeekdayScheduleSkipsUnselectedDays() {",
        ].join("\n"),
      },
      884,
      { output: `The file ${wt}/SproutKit/Tests/SproutKitTests/ReminderSchedulerTests.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Bash",
      {
        command: "swift test --package-path SproutKit --filter 'CareScheduleTests|ReminderSchedulerTests' 2>&1 | tail -1",
        description: "Run the schedule and scheduler tests",
      },
      902,
      { output: "◇ Test run with 29 tests passed after 0.118 seconds.", after: 74 }
    )
    .tool(
      "Bash",
      {
        command: `xcodebuild -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath ${derived} ${casFlags(ctx)} build -quiet && xcrun simctl install ${udid} ${appPath(ctx, udid)} && xcrun simctl launch --console-pty --terminate-running-process ${udid} com.fernleaf.sprout -SproutUITestSeed garden-7 -SproutDebugNow 2026-12-14T07:30:00 -SproutDebugSchedule "monstera=mon,wed,fri@09:00" -SproutDebugDumpReminders 2>&1 | grep Reminders; xcrun simctl io ${udid} screenshot ${runDir}/after-1.png`,
        description: "Rebuild, recheck Monday 07:30 and capture Today",
      },
      982,
      {
        output: [
          "[Reminders] Monstera Deliciosa: weekdays Mon,Wed,Fri 09:00 -> next 2026-12-14 09:00 (Mon)",
          `Wrote screenshot to: ${runDir}/after-1.png`,
        ].join("\n"),
        after: 192,
      }
    )
    .tool("Read", { file_path: `${runDir}/after-1.png` }, 1180, { output: "[image]", after: 0.4 })
    .tool(
      "Bash",
      {
        command: `xcrun simctl launch --console-pty --terminate-running-process ${udid} com.fernleaf.sprout -SproutDebugNow 2026-12-14T07:30:00 -SproutDebugSchedule "monstera=tue,sat@09:00" -SproutDebugDumpReminders 2>&1 | grep Reminders`,
        description: "Edit the schedule to Tue/Sat and check pending requests",
      },
      1192,
      {
        output: [
          "[Reminders] Monstera Deliciosa: removed 3 pending requests",
          "[Reminders] Monstera Deliciosa: weekdays Tue,Sat 09:00 -> next 2026-12-15 09:00 (Tue), 2 pending",
        ].join("\n"),
        after: 11,
      }
    )
    .tool(
      "Bash",
      {
        command: `xcrun simctl launch --console-pty --terminate-running-process ${udid} com.fernleaf.sprout -SproutDebugImportStore SproutTests/Fixtures/Stores/sprout-3.8.1.store -SproutDebugDumpReminders 2>&1 | grep -E "Migration|Reminders" | head -4`,
        description: "Upgrade a 3.8.1 store and check interval schedules",
      },
      1214,
      {
        output: [
          "[Migration] SchemaV3 -> SchemaV4: 7 plants, 7 schedules converted to .interval",
          "[Reminders] Fiddle Leaf Fig: every 7 days -> next 2026-12-16 09:00 (unchanged)",
          "[Reminders] Snake Plant: every 14 days -> next 2026-12-26 09:00 (unchanged)",
          "[Reminders] Golden Pothos: every 5 days -> next 2026-12-14 18:00 (unchanged)",
        ].join("\n"),
        after: 13,
      }
    )
    .tool("Bash", { command: `k9 progress ${id} 80 "Re-running make test after the fix"`, description: "Report progress to K9" }, 1232, {
      output: `Progress updated: ${id} 80% (Re-running make test after the fix)`,
    })
    .tool("Bash", { command: "make test 2>&1 | tail -2", description: "Run the full test suite again", timeout: 1200000 }, 1236, {
      output: [
        "Executed 433 tests, with 0 failures (0 unexpected) in 220.316 (221.047) seconds",
        "** TEST SUCCEEDED **",
      ].join("\n"),
      after: 506,
    })
    .tool(
      "Bash",
      {
        command: 'git add -A && git commit -q -m "fix(reminders): include today when the chosen weekday is today" && git log --oneline -1',
        description: "Commit the QA fix on the branch",
      },
      1748,
      { output: `${short(fixSha)} fix(reminders): include today when the chosen weekday is today`, after: 1.1 }
    )
    .tool("Write", { file_path: `${runDir}/result.json.tmp`, content: JSON.stringify(qa, null, 2) }, 1790, {
      output: `File created successfully at: ${runDir}/result.json.tmp`,
      after: 0.3,
    })
    .tool("Bash", { command: `mv ${runDir}/result.json.tmp ${runDir}/result.json`, description: "Publish result.json" }, 1795, {
      output: "",
      after: 0.2,
    })
    .say(
      `QA done. One bug fixed and committed (${short(fixSha)}): weekday schedules skipped today even when today was selected. Weekday reminders, edits and the 3.8.1 upgrade all check out; make test (433) and make lint pass. One caveat for review: repeating weekday triggers can hit iOS's 64 pending-notification limit in large gardens.`,
      1800
    );

  ctx.task({
    id,
    repo: REPO,
    kind: "local",
    number: 0,
    title,
    author: "jmoreau",
    status: "ready_to_merge",
    created: "7h5m",
    updated: "5h52m",
    started: "6h32m",
    finished: "6h9m",
    lastActivity: "6h9m",
    fields: {
      engine: "claude",
      head_sha: fixSha,
      summary: problem,
      worktree_path: wt,
      branch_name: branch,
      head_ref_name: branch,
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindowId(id, "verify"),
      rex_session_label: verifyTab,
      simulator_udid: null,
      progress_percent: 100,
      progress_step: "Finished (ready_to_merge)",
      live_activity: null,
      fixes_json: JSON.stringify(qa.fixes_applied_by_agent),
      verifier_verdict: "PASS+NOTES",
      verifier_engine: "agy",
      verifier_summary: verifySummary,
      verified_head_sha: fixSha,
      verified_patch_id: fixPatch,
      comment_slop_json: cleanSlop(ctx, 9, "5h52m"),
      risk_floor: null,
    },
  });

  const qaRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "operator",
    engine: "claude",
    created: "7h5m",
    started: "7h3m",
    finished: "6h32m",
    request: { guidance },
    result: qa,
    headSha: fixSha,
    patchId: fixPatch,
    transcript: t,
  });
  const verifyRun = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: "agy",
    created: "6h31m58s",
    started: "6h31m30s",
    finished: "6h9m",
    result: verify,
    headSha: fixSha,
    patchId: fixPatch,
    verdict: "PASS+NOTES",
  });

  ctx.screenshot(id, "verify-1.png", "reminders-fixed.png");
  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  const qaHistory = ctx.historyResult(id, qaRun, "default", qa);
  ctx.screenshot(id, "after-1.png", "reminders-fixed.png", qaHistory);
  const verifyHistory = ctx.historyResult(id, verifyRun, "verify", verify);
  ctx.screenshot(id, "verify-1.png", "reminders-fixed.png", verifyHistory);

  ctx.decisions(id, [
    {
      at: "7h5m",
      phase: "triage",
      decision: "enqueue-local-branch",
      why: `Local branch ${branch} queued for Pre-PR QA`,
      evidence: `ahead=5 worktree=${wt}`,
      result: "queued",
    },
    {
      at: "7h3m",
      phase: "start",
      decision: "dispatch:local-qa.md",
      why: "Pre-PR local QA (claude)",
      evidence: startEvidence(qaRun, "default", "operator", "claude", qaTab),
      result: "running",
    },
    {
      at: "6h32m",
      phase: "complete",
      decision: "fix_ready_for_pr",
      why: qa.summary,
      evidence: "run=default kind=local_qa shots=1",
      result: "fix_ready_for_pr",
    },
    {
      at: "6h31m58s",
      phase: "autonomy",
      decision: "auto-verify-after-qa",
      why: "Triggered independent verification after default run",
      evidence: `autonomy=babysit head=${short(fixSha)}`,
      result: "queued",
    },
    {
      at: "6h31m58s",
      phase: "verify",
      decision: "queue-verifier:agy",
      why: "independent verification requested (author=claude)",
      evidence: "reviewer=agy by=autonomy",
      result: "queued",
    },
    {
      at: "6h31m30s",
      phase: "start",
      decision: "dispatch:pr-verify.md",
      why: "Independent verification (agy)",
      evidence: startEvidence(verifyRun, "verify", "autonomy", "agy", verifyTab),
      result: "running",
    },
    {
      at: "6h9m",
      phase: "verify",
      decision: "verifier:PASS+NOTES",
      why: verifySummary,
      evidence: `engine=agy head=${short(fixSha)} patchId=${fixPatch.slice(0, 12)}`,
      result: "PASS+NOTES",
    },
    {
      at: "5h52m",
      phase: "quality-gate",
      decision: "comment-slop:clean",
      why: "Zero newly added comments or lint suppressions",
      evidence: `files=9 base=${BASE_REF}`,
      result: "pass",
    },
  ]);
  ctx.report(id);
}

const PHOTO_IMPORTER_SWIFT = [
  "import OSLog",
  "import PhotosUI",
  "import SproutKit",
  "import SwiftData",
  "import SwiftUI",
  "",
  "@MainActor",
  "@Observable",
  "final class PhotoImporter {",
  "    private(set) var imported = 0",
  "    private(set) var total = 0",
  "    private(set) var isImporting = false",
  "",
  "    private let store: PhotoStore",
  "    private let context: ModelContext",
  '    private let log = Logger(subsystem: "com.fernleaf.sprout", category: "PhotoImport")',
  "",
  "    init(store: PhotoStore, context: ModelContext) {",
  "        self.store = store",
  "        self.context = context",
  "    }",
  "",
  "    var progressText: String {",
  '        "Importing \\(imported) of \\(total)"',
  "    }",
  "",
  "    func importAll(_ items: [PhotosPickerItem], into plant: Plant) async {",
  "        isImporting = true",
  "        total = items.count",
  "        imported = 0",
  "        let started = ContinuousClock.now",
  "        await withTaskGroup(of: Data?.self) { group in",
  "            for item in items {",
  "                group.addTask { try? await item.loadTransferable(type: Data.self) }",
  "            }",
  "            for await data in group {",
  "                guard let data, let image = UIImage(data: data) else { continue }",
  "                do {",
  "                    let record = try store.save(image, for: plant.id)",
  "                    context.insert(PlantPhoto(record: record, plant: plant))",
  "                    try context.save()",
  "                    imported += 1",
  "                } catch {",
  "                    log.error(\"photo import failed: \\(error.localizedDescription)\")",
  "                }",
  "            }",
  "        }",
  "        log.debug(\"saved \\(self.imported)/\\(self.total) in \\(started.duration(to: .now))\")",
  "        isImporting = false",
  "    }",
  "}",
];

const PHOTO_STORE_SAVE_SWIFT = [
  "    public func save(_ image: UIImage, for plantID: UUID) throws -> PhotoRecord {",
  "        let id = UUID()",
  "        let folder = try directory(for: plantID)",
  "        guard let original = image.jpegData(compressionQuality: 0.92) else {",
  "            throw PhotoStoreError.encodingFailed",
  "        }",
  '        try original.write(to: folder.appending(path: "\\(id).jpg"), options: .atomic)',
  "        let renderer = UIGraphicsImageRenderer(size: Self.thumbnailSize)",
  "        let thumbnail = renderer.jpegData(withCompressionQuality: 0.8) { _ in",
  "            image.draw(in: CGRect(origin: .zero, size: Self.thumbnailSize))",
  "        }",
  '        try thumbnail.write(to: folder.appending(path: "\\(id)-thumb.jpg"), options: .atomic)',
  "        return PhotoRecord(id: id, plantID: plantID, createdAt: .now)",
  "    }",
];

function seedImportFreeze(ctx: SeedContext): void {
  const id = "issue-487";
  const title = "App freezes when importing 200+ photos";
  const body = [
    "**Describe the bug**",
    "Importing a big batch of photos into a plant's photo journal freezes the whole app. The import sheet gets to about \"Importing 70 of 214\", stops moving, and nothing responds until iOS closes the app.",
    "",
    "**To reproduce**",
    "1. Open a plant (I used my Monstera Deliciosa)",
    "2. Tap Photos → Import from Library",
    "3. Select 200+ photos (I picked my whole \"Plants\" album, 214 photos)",
    "4. Tap Add",
    "",
    "**Expected**",
    "The photos import in the background with progress, and I can keep using the app.",
    "",
    "**Actual**",
    "The progress stops, taps do nothing, and after about 30 seconds the app closes. When I reopen it, around 60 of the photos are there and the rest are missing. Importing 20-30 at a time works fine.",
    "",
    "**Device**",
    "- iPhone 15 Pro, iOS 27.1",
    `- ${APP_VERSION}`,
    "- iCloud Photos with \"Optimize iPhone Storage\" turned on",
  ].join("\n");
  const wt = ctx.worktree(REPO, id);
  const runDir = join(ctx.runsDir, id);
  const udid = SIM_IPHONE_17_PRO;
  const derived = derivedPath(ctx, udid);
  const app = appPath(ctx, udid);
  const label = "Issue #487";
  const windowId = rexWindowId(id, "default");
  const blockId = rexId("block", `${id}:default`);
  const mainSha = sha("sprout-ios:main:6h");
  const problem =
    "Importing a large batch of photos (200+) into a plant's journal freezes Sprout: the progress stops partway, taps are ignored, and iOS eventually closes the app with only part of the batch saved.";

  const callGraph = [
    "Call graph:",
    "    2871 Thread_2210345   DispatchQueue_1: com.apple.main-thread  (serial)",
    "    + 2862 PhotoImporter.importAll(_:into:)  (in Sprout.debug.dylib)  PhotoImporter.swift:37",
    "    + ! 2207 PhotoStore.save(_:for:)  (in SproutKit)  PhotoStore.swift:27",
    "    + ! : 1716 UIImageJPEGRepresentation  (in UIKitCore)",
    "    + ! : 491 -[UIGraphicsImageRenderer jpegDataWithCompressionQuality:actions:]  (in UIKitCore)",
    "    + ! 455 -[UIImage initWithData:]  (in UIKitCore)",
    "    + ! 200 ModelContext.save()  (in SwiftData)",
  ];

  const result: Result = {
    task_id: id,
    kind: "issue_repro",
    engine: "agy",
    status: "reproduced",
    recommendation: "accept",
    hold_reason: "",
    simulator_udid: udid,
    checks: [
      { name: "Build and launch on iPhone 17 Pro Simulator", passed: true, notes: "Debug build with the garden-7 UI test seed" },
      {
        name: "Seed 212 full-size photos into the Simulator library",
        passed: true,
        notes: "xcrun simctl addmedia with 212 JPEGs at 4032x3024 (3.8 MB each)",
      },
      {
        name: "Import 212 photos into Monstera Deliciosa (run 1)",
        passed: true,
        screenshot: "repro-1.png",
        phase: "before",
        notes: "Sheet stuck on \"Importing 78 of 212\"; main thread blocked for 34.8 s",
      },
      {
        name: "Import 212 photos after reinstall (run 2)",
        passed: true,
        notes: "Main thread blocked for 36.1 s; terminating the app during a third, frozen import kept 78 of 212 photos",
      },
      { name: "Control: import 25 photos", passed: true, notes: "Completes in 3.9 s, but the progress label skips from 6 to 25" },
    ],
    visual_change: true,
    visual_skip_reason: "",
    screenshots: ["repro-1.png"],
    screenshot_pairs: [],
    summary:
      "Reproduced twice: importing 212 photos blocks the main thread for 35 s and memory passes 2 GB, because PhotoImporter.importAll decodes, re-encodes and saves every photo on the main actor.",
    decision_card: {
      verdict: "needs_review",
      risk_level: "medium",
      problem_solved: problem,
      solution_summary:
        "Reproduced twice on the iPhone 17 Pro Simulator with 212 photos. `PhotoImporter.importAll` loads every photo concurrently with no limit and decodes, re-encodes and saves each one on the main actor, so the screen stops updating partway and memory keeps growing.",
      problem_and_impact:
        "Anyone importing an existing album hits this. On a phone the import holds over 2 GB of memory, so iOS terminates Sprout partway through and the user is left with a partial import and no error message.",
      scope_summary:
        "Photo import pipeline only: `Sprout/Features/Photos/PhotoImporter.swift` and `SproutKit/Sources/SproutKit/Photos/PhotoStore.swift`. Sync and the API are not involved.",
      files_changed: [],
      verified_highlights: [
        "Freeze reproduced twice from a fresh install with 212 photos (34.8 s and 36.1 s main-thread stalls)",
        "`sample` puts 2,862 of 2,871 main-thread samples inside `PhotoImporter.importAll(_:into:)`",
        "Partial import reproduced: terminating the frozen import kept 78 of 212 photos, matching the report",
        "Batches of 25 photos complete in 3.9 s",
      ],
      unverified_gaps: [
        "The Simulator does not enforce device memory limits, so the jetsam termination itself was not observed",
        "iCloud-only originals (Optimize iPhone Storage) were not exercised; the Simulator library holds local files",
      ],
      review_caveats: [
        "Open PR #481 rewrites `PhotoStore.save` for HEIC thumbnails; build the fix on top of it to avoid conflicts",
      ],
    },
    details_markdown: [
      "## Reproduction",
      `Seeded the iPhone 17 Pro Simulator (\`${udid}\`) with 212 full-size JPEGs (4032x3024, 3.8 MB each) via \`xcrun simctl addmedia\`, launched the Debug build with the \`garden-7\` seed and imported all 212 into Monstera Deliciosa through Photos → Import from Library.`,
      "",
      "1. **Run 1 (fresh install):** the sheet stays on \"Importing 78 of 212\"; Cancel and the tab bar ignore taps for 34.8 s, then all 212 photos appear at once.",
      "2. **Run 2 (reinstall, same library):** 36.1 s main-thread stall. Terminating the app while a third import was frozen left 78 of 212 photos saved, which matches the reporter's partial import.",
      "3. **Control:** 25 photos finish in 3.9 s, but the label skips from 6 to 25 in one jump.",
      "",
      "## Evidence",
      "- `sample Sprout 5`: 2,862 of 2,871 main-thread samples inside `PhotoImporter.importAll(_:into:)`; 2,207 of those in `PhotoStore.save(_:for:)` re-encoding the original JPEG and rendering the thumbnail.",
      "- `footprint -p Sprout`: 2,142 MB during the import. All 212 payloads (806 MB) are loaded concurrently with no limit, and every decoded `UIImage` adds about 48 MB until the loop ends.",
      "- `repro-1.png`: the import sheet frozen at \"Importing 78 of 212\".",
      "",
      "## Suspected Root Cause",
      "`Sprout/Features/Photos/PhotoImporter.swift:27-48` is `@MainActor`. `importAll` starts one `loadTransferable` per `PhotosPickerItem` in a task group with no limit and handles every result on the main actor: decode, JPEG re-encode, thumbnail and `context.save()` per photo. While payloads trickle in the sheet still updates; once they have all arrived, the remaining iterations resume back to back on the main actor, SwiftUI never gets to redraw `progressText` (frozen at 78 of 212 here), and memory grows with every decoded image. On a device this exceeds the memory limit, which is why iOS closes the app after about 30 s with only the photos saved so far.",
      "",
      "## Suggested Fix",
      "- Move decoding and `PhotoStore.save` off the main actor and process the selection in bounded batches (for example 4 concurrent loads), publishing progress back to the main actor.",
      "- Store the original data as delivered instead of re-encoding it with `jpegData(compressionQuality:)`.",
      "- Save the model context once per batch so an interrupted import keeps a consistent state.",
      "- Open PR #481 (HEIC thumbnails) rewrites `PhotoStore.save`; the fix should go on top of it.",
    ].join("\n"),
    draft_github_comment: "",
  };

  const finalSay =
    "Reproduced twice. Importing 212 photos freezes the import sheet at \"Importing 78 of 212\" for 35-36 s with memory above 2 GB; PhotoImporter.importAll does all decoding, JPEG re-encoding and SwiftData saves on the main actor. Killing the app mid-import keeps a partial batch (78/212), matching the report. Wrote result.json with status reproduced and repro-1.png.";

  const t = ctx.agyTranscript(uuid(`${id}:default`), wt, "6h10m");
  const prompt = join(runDir, "PROMPT.md");
  t.instruction(agentInstruction(ctx, id), 0);
  t.respond(5, {
    thinking: "Start with the K9 prompt for issue #487, then find where the photo import runs.",
    tools: [{ name: "view_file", args: { AbsolutePath: prompt, StartLine: 1, EndLine: 14, toolSummary: "Read the K9 task prompt" } }],
  });
  t.result(
    6,
    [
      `File Path: \`file://${prompt}\``,
      "Total Lines: 94",
      "Showing lines 1 to 14",
      agyLines([
        "# K9 Bug Reproduction Task",
        "",
        "You are attempting to reproduce Issue #487 for `fernleaf/sprout-ios` in an isolated worktree.",
        "",
        `- **Title:** ${title}`,
        "- **Author:** daniela-ruiz",
        "- **URL:** https://github.com/fernleaf/sprout-ios/issues/487",
        `- **Worktree:** \`${wt}\``,
        `- **Dedicated Simulator UDID:** \`${udid}\``,
        `- **Run Artifact Directory:** \`${runDir}\``,
        `- **Shared SwiftPM Cache:** \`${join(ctx.home, "cache", "source-packages")}\``,
        `- **Dedicated Simulator DerivedData:** \`${derived}\``,
        "- **Report Language:** `en`",
        "- **Existing Fix Detected:** (none)",
      ]),
    ].join("\n")
  );
  t.respond(14, {
    thinking:
      "Plan: read the import code, build for the leased iPhone 17 Pro, seed a large photo library, reproduce twice from a clean state, capture the frozen sheet and a main-thread sample.",
    tools: [
      {
        name: "update_steps",
        args: {
          toolSummary: "Plan the reproduction",
          Steps: [
            "Read PROMPT.md and the photo import code",
            "Build Sprout for the iPhone 17 Pro Simulator",
            "Reproduce the 212-photo import twice",
            "Capture evidence: screenshot, sample, footprint",
            "Write result.json",
          ],
        },
      },
    ],
  });
  t.result(15, "Updated 5 steps");
  t.respond(19, {
    tools: [{ name: "run_command", args: { CommandLine: `k9 progress ${id} 15 "Reading photo import code"`, Cwd: wt, toolSummary: "Report progress to K9" } }],
  });
  t.result(21, `Progress updated: ${id} 15% (Reading photo import code)`, { exitCode: 0 });
  t.respond(27, {
    tools: [{ name: "grep_search", args: { Query: "importAll", SearchPath: wt, toolSummary: "Find the photo import entry point" } }],
  });
  t.result(
    29,
    [
      "Found 3 results",
      `${wt}/Sprout/Features/Photos/PhotoImportSheet.swift:58:                    Task { await importer.importAll(selection, into: plant) }`,
      `${wt}/Sprout/Features/Photos/PhotoImporter.swift:27:    func importAll(_ items: [PhotosPickerItem], into plant: Plant) async {`,
      `${wt}/Sprout/App/UITestLaunchArguments.swift:44:            await importer.importAll(items, into: plant)`,
    ].join("\n")
  );
  t.respond(35, {
    tools: [{ name: "view_file", args: { AbsolutePath: `${wt}/Sprout/Features/Photos/PhotoImporter.swift`, toolSummary: "Read PhotoImporter" } }],
  });
  t.result(
    36,
    [
      `File Path: \`file://${wt}/Sprout/Features/Photos/PhotoImporter.swift\``,
      `Total Lines: ${PHOTO_IMPORTER_SWIFT.length}`,
      `Showing lines 1 to ${PHOTO_IMPORTER_SWIFT.length}`,
      agyLines(PHOTO_IMPORTER_SWIFT),
    ].join("\n")
  );
  t.respond(52, {
    thinking:
      "The whole class is @MainActor. Every item is loaded concurrently with no limit, and each result is decoded and saved on the main actor. Once all loads have finished, the loop resumes back to back on the main actor, so progressText stops redrawing. Check what PhotoStore.save does per photo.",
    tools: [
      {
        name: "view_file",
        args: {
          AbsolutePath: `${wt}/SproutKit/Sources/SproutKit/Photos/PhotoStore.swift`,
          StartLine: 24,
          EndLine: 37,
          toolSummary: "Read PhotoStore.save",
        },
      },
    ],
  });
  t.result(
    53,
    [
      `File Path: \`file://${wt}/SproutKit/Sources/SproutKit/Photos/PhotoStore.swift\``,
      "Total Lines: 88",
      "Showing lines 24 to 37",
      agyLines(PHOTO_STORE_SAVE_SWIFT, 24),
    ].join("\n")
  );
  t.respond(61, {
    content: "PhotoStore.save re-encodes the full-size original as JPEG and renders a thumbnail for every photo, all on the caller's actor. Building next.",
    tools: [
      { name: "run_command", args: { CommandLine: `k9 progress ${id} 30 "Building Sprout for iPhone 17 Pro"`, Cwd: wt, toolSummary: "Report progress to K9" } },
    ],
  });
  t.result(63, `Progress updated: ${id} 30% (Building Sprout for iPhone 17 Pro)`, { exitCode: 0 });
  t.respond(70, {
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: `xcodebuild -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath ${derived} ${casFlags(ctx)} build 2>&1 | tail -3`,
          Cwd: wt,
          toolSummary: "Build Sprout for the leased simulator",
        },
      },
    ],
  });
  t.result(
    402,
    [
      `CodeSign ${app} (in target 'Sprout' from project 'Sprout')`,
      "    /usr/bin/codesign --force --sign - --timestamp=none --generate-entitlement-der Sprout.app",
      "** BUILD SUCCEEDED ** [329.418 sec]",
    ].join("\n"),
    { exitCode: 0 }
  );
  t.respond(410, {
    thinking:
      "Seed a realistic library: 212 full-size JPEGs. The UI test fixture monstera-4032x3024.jpg has the right size; copy it 212 times with unique names so Photos imports each one.",
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: `mkdir -p /tmp/sprout-487 && for i in $(seq -w 1 212); do cp SproutUITests/Fixtures/Photos/monstera-4032x3024.jpg /tmp/sprout-487/IMG_4$i.jpg; done && xcrun simctl addmedia ${udid} /tmp/sprout-487/*.jpg && ls /tmp/sprout-487 | wc -l && du -sh /tmp/sprout-487`,
          Cwd: wt,
          toolSummary: "Seed 212 full-size photos into the Simulator library",
        },
      },
    ],
  });
  t.result(498, "     212\n806M\t/tmp/sprout-487", { exitCode: 0 });
  t.respond(505, {
    tools: [
      {
        name: "run_command",
        args: { CommandLine: `k9 progress ${id} 55 "Reproducing the 212-photo import (run 1)"`, Cwd: wt, toolSummary: "Report progress to K9" },
      },
    ],
  });
  t.result(507, `Progress updated: ${id} 55% (Reproducing the 212-photo import (run 1))`, { exitCode: 0 });
  t.respond(515, {
    thinking:
      "Start the import in the background so I can capture the frozen sheet, a main-thread sample and the memory footprint while it is stuck.",
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: `xcrun simctl install ${udid} ${app} && (xcrun simctl launch --console-pty ${udid} com.fernleaf.sprout -SproutUITestSeed garden-7 -SproutUITestImportPhotos 212 -SproutUITestImportPlant monstera > /tmp/sprout-487-run1.log 2>&1 &) ; sleep 12 ; xcrun simctl io ${udid} screenshot ${runDir}/repro-1.png ; sample Sprout 5 -file /tmp/sprout-487.sample.txt > /dev/null ; footprint -p Sprout | sed -n 2p`,
          Cwd: wt,
          toolSummary: "Run 1: start the import and capture evidence while it is frozen",
        },
      },
    ],
  });
  t.result(541, [`Wrote screenshot to: ${runDir}/repro-1.png`, "Sprout [48213]: 64-bit    Footprint: 2142 MB (16384 bytes per page)"].join("\n"), {
    exitCode: 0,
  });
  t.respond(548, {
    tools: [
      {
        name: "run_command",
        args: { CommandLine: "sed -n '/Call graph/,+7p' /tmp/sprout-487.sample.txt", Cwd: wt, toolSummary: "Read the main-thread call graph" },
      },
    ],
  });
  t.result(549, callGraph.join("\n"), { exitCode: 0 });
  t.respond(557, {
    tools: [
      {
        name: "run_command",
        args: { CommandLine: "sleep 28; cat /tmp/sprout-487-run1.log", Cwd: wt, toolSummary: "Wait for run 1 to finish and read the log" },
      },
    ],
  });
  t.result(
    588,
    [
      "com.fernleaf.sprout: 48213",
      "[Seed] garden-7: 7 plants, 31 care events",
      "[PhotoImport] picker returned 212 items for Monstera Deliciosa",
      "[PhotoImport] all 212 payloads loaded (806.0 MB) after 6.2s",
      "[PhotoImport] saved 212/212 in 34.8s",
    ].join("\n"),
    { exitCode: 0 }
  );
  t.respond(596, {
    content:
      "Run 1 reproduced: the sheet froze at 78 of 212 for 34.8 s, 2.1 GB footprint, and 2,862 of 2,871 main-thread samples inside importAll. Now a clean second run.",
    tools: [
      { name: "run_command", args: { CommandLine: `k9 progress ${id} 70 "Second independent reproduction"`, Cwd: wt, toolSummary: "Report progress to K9" } },
    ],
  });
  t.result(598, `Progress updated: ${id} 70% (Second independent reproduction)`, { exitCode: 0 });
  t.respond(606, {
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: `xcrun simctl uninstall ${udid} com.fernleaf.sprout && xcrun simctl install ${udid} ${app} && xcrun simctl launch --console-pty --terminate-running-process ${udid} com.fernleaf.sprout -SproutUITestSeed garden-7 -SproutUITestImportPhotos 212 -SproutUITestImportPlant monstera 2>&1 | grep PhotoImport`,
          Cwd: wt,
          toolSummary: "Run 2: reinstall and import 212 photos again",
        },
      },
    ],
  });
  t.result(
    662,
    [
      "[PhotoImport] picker returned 212 items for Monstera Deliciosa",
      "[PhotoImport] all 212 payloads loaded (806.0 MB) after 6.5s",
      "[PhotoImport] saved 212/212 in 36.1s",
    ].join("\n"),
    { exitCode: 0 }
  );
  t.respond(671, {
    thinking:
      "The reporter saw about 60 photos survive. Simulate the termination: start a fresh import, terminate it once the sheet freezes, relaunch and count the saved photos.",
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: `xcrun simctl uninstall ${udid} com.fernleaf.sprout && xcrun simctl install ${udid} ${app} && (xcrun simctl launch ${udid} com.fernleaf.sprout -SproutUITestSeed garden-7 -SproutUITestImportPhotos 212 -SproutUITestImportPlant monstera &) ; sleep 16 ; xcrun simctl terminate ${udid} com.fernleaf.sprout && echo "Sprout terminated while the sheet was frozen" && xcrun simctl launch --console-pty ${udid} com.fernleaf.sprout -SproutUITestDumpPhotoCount monstera 2>&1 | grep Debug`,
          Cwd: wt,
          toolSummary: "Kill the app mid-import and count what survived",
        },
      },
    ],
  });
  t.result(724, "Sprout terminated while the sheet was frozen\n[Debug] Monstera Deliciosa photos: 78", { exitCode: 0 });
  t.respond(731, {
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: `xcrun simctl uninstall ${udid} com.fernleaf.sprout && xcrun simctl install ${udid} ${app} && xcrun simctl launch --console-pty ${udid} com.fernleaf.sprout -SproutUITestSeed garden-7 -SproutUITestImportPhotos 25 -SproutUITestImportPlant monstera 2>&1 | grep PhotoImport`,
          Cwd: wt,
          toolSummary: "Control: import 25 photos",
        },
      },
    ],
  });
  t.result(
    768,
    [
      "[PhotoImport] picker returned 25 items for Monstera Deliciosa",
      "[PhotoImport] all 25 payloads loaded (95.1 MB) after 0.7s",
      "[PhotoImport] saved 25/25 in 3.2s",
    ].join("\n"),
    { exitCode: 0 }
  );
  t.respond(776, {
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: "git log --oneline -5 origin/main -- Sprout/Features/Photos SproutKit/Sources/SproutKit/Photos",
          Cwd: wt,
          toolSummary: "Check recent changes to the photo pipeline",
        },
      },
    ],
  });
  t.result(
    777,
    [
      `${short(sha("sprout-ios:photos:5"))} feat(photos): import from library with PhotosPicker multi-select`,
      `${short(sha("sprout-ios:photos:4"))} refactor(photos): move PhotoStore into SproutKit`,
      `${short(sha("sprout-ios:photos:3"))} fix(photos): keep EXIF orientation when saving originals`,
      `${short(sha("sprout-ios:photos:2"))} feat(photos): photo journal grid per plant`,
      `${short(sha("sprout-ios:photos:1"))} feat(photos): add PhotoStore with JPEG thumbnails`,
    ].join("\n"),
    { exitCode: 0 }
  );
  t.respond(786, {
    tools: [{ name: "run_command", args: { CommandLine: `k9 progress ${id} 90 "Writing result.json"`, Cwd: wt, toolSummary: "Report progress to K9" } }],
  });
  t.result(788, `Progress updated: ${id} 90% (Writing result.json)`, { exitCode: 0 });
  t.respond(812, {
    thinking:
      "Both runs reproduce from a clean install, the partial import matches the report, and the control shows the same blocking pattern at small scale. Status reproduced, recommendation accept. PR #481 touches PhotoStore.save, so the fix should land on top of it.",
    tools: [
      {
        name: "write_to_file",
        args: { TargetFile: `${runDir}/result.json.tmp`, CodeContent: JSON.stringify(result, null, 2), toolSummary: "Write the structured result" },
      },
    ],
  });
  t.result(904, `Created file file://${runDir}/result.json.tmp`);
  t.respond(910, {
    tools: [
      {
        name: "run_command",
        args: {
          CommandLine: `mv ${runDir}/result.json.tmp ${runDir}/result.json && python3 -m json.tool ${runDir}/result.json > /dev/null && echo ok`,
          Cwd: wt,
          toolSummary: "Publish result.json",
        },
      },
    ],
  });
  t.result(912, "ok", { exitCode: 0 });
  t.respond(921, { content: finalSay });

  ctx.task({
    id,
    repo: REPO,
    kind: "issue_bug",
    number: 487,
    title,
    author: "daniela-ruiz",
    status: "reproduced",
    created: "6h12m",
    updated: "5h54m",
    started: "6h10m",
    finished: "5h54m",
    lastActivity: "5h54m",
    fields: {
      engine: "agy",
      summary: problem,
      worktree_path: wt,
      branch_name: "k9/issue-487",
      rex_session_id: REX_K9_SESSION,
      rex_window_id: windowId,
      rex_session_label: label,
      simulator_udid: null,
      progress_percent: 100,
      progress_step: "Finished (reproduced)",
      live_activity: null,
      issue_body: body,
      issue_brief_json: issueBrief(
        ctx,
        title,
        body,
        {
          headline: "Importing 200+ photos freezes and closes the app",
          request:
            "Importing a large batch of photos into a plant's journal stalls the import sheet partway and the app stops responding until iOS closes it. The reporter expected a background import with visible progress.",
          motivation: "They want to bring a whole album of existing plant photos into Sprout in one go.",
          key_points: [
            "Progress stops around \"Importing 70 of 214\" and taps are ignored.",
            "The app closes after about 30 seconds; roughly 60 photos survive the relaunch.",
            "Batches of 20-30 photos import without problems.",
            "iCloud Photos with Optimize iPhone Storage is on, so originals may need downloading first.",
          ],
          open_questions: ["Should an interrupted import resume, or roll back the photos it already saved?"],
        },
        "6h11m"
      ),
      related_prs_json: "[]",
      comment_slop_json: cleanSlop(ctx, 0, "5h54m"),
    },
  });

  const runId = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: "agy",
    created: "6h12m",
    started: "6h10m",
    finished: "5h54m",
    result,
    headSha: mainSha,
    transcript: t,
  });

  ctx.screenshot(id, "repro-1.png", "import-stuck.png");
  ctx.result(id, result);
  const history = ctx.historyResult(id, runId, "default", result);
  ctx.screenshot(id, "repro-1.png", "import-stuck.png", history);

  ctx.decisions(id, [
    {
      at: "6h12m",
      phase: "triage",
      decision: "dispatch_repro",
      why: "[claude] Main-thread freeze when bulk-importing 200+ photos; clear steps, reproducible in the Simulator",
      evidence: "kind=issue_bug",
      result: "queued",
    },
    {
      at: "6h10m",
      phase: "start",
      decision: "dispatch:issue-repro.md",
      why: "Launched in Rex (agy)",
      evidence: startEvidence(runId, "default", "system", "agy", label),
      result: "running",
    },
    {
      at: "5h54m",
      phase: "complete",
      decision: "reproduced",
      why: result.summary,
      evidence: "run=default kind=issue_repro shots=1",
      result: "reproduced",
    },
  ]);
  ctx.report(id);

  ctx.rexWindow({
    session: "k9",
    windowId,
    blockId,
    label,
    task: id,
    ansi: agyScreen({
      workspace: wt,
      model: AGY_MODEL,
      steps: [
        {
          kind: "plan",
          items: [
            { text: "Read PROMPT.md and the photo import code", done: true },
            { text: "Build Sprout for the iPhone 17 Pro Simulator", done: true },
            { text: "Reproduce the 212-photo import twice", done: true },
            { text: "Capture evidence: screenshot, sample, footprint", done: true },
            { text: "Write result.json", done: true },
          ],
        },
        {
          kind: "tool",
          title: "Read the main-thread call graph",
          detail: "sed -n '/Call graph/,+7p' /tmp/sprout-487.sample.txt",
          result: callGraph.slice(2, 7).map((line) => line.trim()),
        },
        {
          kind: "tool",
          title: "Run 2: reinstall and import 212 photos again",
          detail: `xcrun simctl launch --console-pty ${udid} com.fernleaf.sprout -SproutUITestImportPhotos 212`,
          result: ["[PhotoImport] all 212 payloads loaded (806.0 MB) after 6.5s", "[PhotoImport] saved 212/212 in 36.1s"],
        },
        {
          kind: "tool",
          title: "Kill the app mid-import and count what survived",
          result: ["Sprout terminated while the sheet was frozen", "[Debug] Monstera Deliciosa photos: 78"],
        },
        {
          kind: "tool",
          title: "Control: import 25 photos",
          result: ["[PhotoImport] all 25 payloads loaded (95.1 MB) after 0.7s", "[PhotoImport] saved 25/25 in 3.2s"],
        },
        {
          kind: "tool",
          title: "Publish result.json",
          detail: `mv ${runDir}/result.json.tmp ${runDir}/result.json`,
          result: ["ok"],
        },
        { kind: "say", text: finalSay },
      ],
    }),
  });
}

function seedVoiceOverAudit(ctx: SeedContext): void {
  const number = 4;
  const slug = "audit-voiceover-labels";
  const id = `local-adhoc-${slug}-${number}`;
  const title = "Audit VoiceOver labels on the plant list";
  const branch = `k9/adhoc-${slug}-${number}`;
  const wt = ctx.worktree(REPO, `adhoc-${slug}-${number}`);
  const runDir = join(ctx.runsDir, id);
  const label = `Local ${branch}`;
  const udid = SIM_IPHONE_17_PRO;
  const derived = derivedPath(ctx, udid);
  const commitSha = sha("sprout-ios:adhoc-voiceover-4");
  const rand = Number.parseInt(hashHex(`${id}:attachment`, 12), 16).toString(36).slice(0, 6);
  const imageName = `${ctx.ms("3h18m")}-${rand}-garden-voiceover.png`;
  ctx.attachment(id, imageName, "home.png");
  const imagePath = join(runDir, "attachments", imageName);
  const requested =
    "Audit VoiceOver on the Garden tab and the full plant list (See All). Each plant card and list row should read as one element with the plant name, room and watering status, decorative images should be hidden, and icon-only buttons and swipe actions need spoken labels. Fix what you find, add a UI test that runs performAccessibilityAudit() on both screens, and commit the changes on the branch.";
  const instructions = [
    requested,
    "",
    "Reference images from the maintainer (open and inspect every one before you start):",
    `- ${imagePath}`,
  ].join("\n");
  const files = [
    "Sprout/Features/Home/PlantCard.swift",
    "Sprout/Features/Home/Plant+Accessibility.swift",
    "Sprout/Features/Home/GreetingCard.swift",
    "Sprout/Features/Home/WateringBadge.swift",
    "Sprout/Features/Home/PlantListView.swift",
    "SproutUITests/PlantListAccessibilityTests.swift",
  ];
  const problem =
    "VoiceOver users could not tell which plants need water on the Garden tab: each card was read as an unlabeled image followed by separate name, room and badge elements, and the plant list's Water and Delete swipe actions had no text labels.";
  const fixes = [
    "Garden plant cards read as one button with name, room and watering status (\"Monstera Deliciosa, Living room, needs water today\") instead of four separate elements",
    "The greeting card's avatar row is hidden from VoiceOver; it was announced as three unlabeled images",
    "Watering badges use Dynamic Type (caption2) instead of a fixed 11 pt font",
    "Plant list swipe actions are labeled Water and Delete, and each row offers Water as a VoiceOver action so no swipe is needed",
    "Added PlantListAccessibilityTests running performAccessibilityAudit() on the Garden and the plant list",
  ];

  const result: Result = {
    task_id: id,
    kind: "adhoc",
    engine: "claude",
    status: "fix_ready_for_pr",
    pr_title: "fix(a11y): give plant cards and list rows complete VoiceOver labels",
    pr_body: [
      "## Summary",
      "- Garden plant cards are a single accessibility element: name, room and watering status",
      "- Decorative avatars in the greeting card are hidden from VoiceOver",
      "- Watering badges scale with Dynamic Type",
      "- Plant list swipe actions have text labels, plus a Water custom action per row",
      "- New `PlantListAccessibilityTests` run `performAccessibilityAudit()` on both screens",
      "",
      "## Verification",
      "- Accessibility audit on the Garden: 15 issues before, 0 after",
      "- `make test` (427 tests) and `make lint` pass",
    ].join("\n"),
    fixes_applied_by_agent: fixes,
    checks: [
      {
        name: "performAccessibilityAudit() on the Garden, before changes",
        passed: true,
        notes: "15 issues: 9 images without a description (6 cover photos, 3 avatars), 6 badges with fixed font sizes",
      },
      {
        name: "PlantListAccessibilityTests on iPhone 17 Pro, after changes",
        passed: true,
        notes: "2 tests, 0 failures; the Garden audit reports 0 issues",
      },
      {
        name: "Plant list swipe actions",
        passed: true,
        notes: "The audit cannot see hidden swipe buttons; checked in code and through the new Water custom action",
      },
      { name: "make test", passed: true, notes: "427 tests, 0 failures" },
      { name: "make lint", passed: true, notes: "SwiftLint: 0 violations in 215 files" },
    ],
    needs_physical_device: false,
    visual_change: false,
    visual_skip_reason: "Accessibility labels, traits and Dynamic Type only; nothing changes on screen at the default text size",
    screenshots: [],
    screenshot_pairs: [],
    local_commit_sha: commitSha,
    summary:
      "Fixed 15 accessibility audit issues on the Garden and labeled the plant list's swipe actions: cards now read as one element with name, room and watering status. New audit tests pass, and make test (427) and make lint are green.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Each plant card now reads as \"Monstera Deliciosa, Living room, needs water today\", decorative images are hidden, badges scale with text size, and Water and Delete are spoken in the plant list.",
      problem_and_impact:
        "Blind and low-vision users can now find the plants that need water and act on them from the Garden and the plant list.",
      scope_summary: "Five SwiftUI files under Sprout/Features/Home plus one new UI test file.",
      files_changed: files,
      verified_highlights: [
        "Garden accessibility audit: 15 issues before, 0 after",
        "Combined card label asserted in PlantListAccessibilityTests",
        "make test (427 tests) and make lint pass",
      ],
      unverified_gaps: ["Not walked through with VoiceOver on a physical device"],
      review_caveats: ["Watering badges now grow with larger text sizes; check the card layout at the largest accessibility size"],
    },
    details_markdown: [
      "## Findings",
      "`performAccessibilityAudit()` on the Garden with the `garden-7` seed reported 15 issues:",
      "- 6 cover photos (`Image(uiImage:)`) and 3 greeting card avatars without a description.",
      "- 6 watering badges using `.font(.system(size: 11))`, which does not scale with Dynamic Type.",
      "",
      "Reading the code also showed the plant list's swipe actions use `Image(systemName:)` only, so Water and Delete had no text labels.",
      "",
      "## Changes",
      ...fixes.map((fix) => `- ${fix}.`),
      "",
      "## Verification",
      "- `PlantListAccessibilityTests` (2 tests) on the iPhone 17 Pro Simulator: 0 audit issues.",
      "- `make test`: 427 tests, 0 failures. `make lint`: 0 violations.",
      `- Committed as \`${short(commitSha)}\` on \`${branch}\`.`,
    ].join("\n"),
    draft_github_comment: "",
  };

  const promptLines = [
    "# K9 Ad-Hoc Task",
    "",
    "You have been dispatched by K9 to complete a standalone task or investigation in `fernleaf/sprout-ios` (no GitHub issue is attached).",
    "",
    `- **Task ID:** ${id}`,
    `- **Title:** ${title}`,
    `- **Branch:** \`${branch}\``,
    `- **Base Ref:** \`${BASE_REF}\``,
    `- **Worktree:** \`${wt}\``,
    `- **Run Artifact Directory:** \`${runDir}\``,
    "- **Report Language:** en",
    `- **Dedicated Simulator UDID:** \`${udid}\``,
  ];

  const t = ctx.claudeTranscript(uuid(`${id}:default`), wt, "3h17m50s");
  t.instruction(agentInstruction(ctx, id), 0)
    .tool("Read", { file_path: join(runDir, "PROMPT.md") }, 4, { output: catN(promptLines), after: 0.3 })
    .tool("Read", { file_path: imagePath }, 9, { output: "[image]", after: 0.5 })
    .thinking(
      "The reference image is the Garden tab: greeting card with three avatars, then the plant cards with photo, name, room and a watering badge. Plan: write the audit test first so it shows the baseline, then fix cards, avatars, badges and the plant list swipe actions, rerun the audit, run make test and lint, commit.",
      16
    )
    .tool(
      "TodoWrite",
      {
        todos: [
          { content: "Add an accessibility audit UI test for Garden and plant list", status: "in_progress", activeForm: "Adding the accessibility audit test" },
          { content: "Fix plant card labels and hide decorative images", status: "pending", activeForm: "Fixing plant card labels" },
          { content: "Label plant list swipe actions", status: "pending", activeForm: "Labeling swipe actions" },
          { content: "Re-run the audit, make test and make lint", status: "pending", activeForm: "Re-running checks" },
          { content: "Commit and write result.json", status: "pending", activeForm: "Committing and writing the result" },
        ],
      },
      20,
      { output: "Todos have been modified successfully.", after: 0.2 }
    )
    .tool("Bash", { command: `k9 progress ${id} 10 "Auditing Garden and plant list"`, description: "Report progress to K9" }, 24, {
      output: `Progress updated: ${id} 10% (Auditing Garden and plant list)`,
    })
    .tool("Grep", { pattern: "accessibility", path: `${wt}/Sprout/Features/Home`, output_mode: "content", "-n": true }, 29, {
      output: [
        `${wt}/Sprout/Features/Home/GardenView.swift:48:                .accessibilityIdentifier("garden.seeAll")`,
        `${wt}/Sprout/Features/Home/GreetingCard.swift:31:            .accessibilityIdentifier("greeting.waterAll")`,
      ].join("\n"),
      after: 0.5,
    })
    .tool("Read", { file_path: `${wt}/Sprout/Features/Home/PlantCard.swift` }, 36, {
      output: catN([
        "import SproutKit",
        "import SwiftUI",
        "",
        "struct PlantCard: View {",
        "    let plant: Plant",
        "",
        "    var body: some View {",
        "        VStack(alignment: .leading, spacing: 6) {",
        "            PlantThumbnail(photo: plant.coverPhoto)",
        "                .overlay(alignment: .topLeading) {",
        "                    WateringBadge(due: plant.nextWatering)",
        "                }",
        "            Text(plant.name)",
        "                .font(.headline)",
        '            Text(plant.room?.name ?? "")',
        "                .font(.subheadline)",
        "                .foregroundStyle(.secondary)",
        "        }",
        "        .contentShape(.rect)",
        "    }",
        "}",
      ]),
      after: 0.3,
    })
    .tool("Read", { file_path: `${wt}/Sprout/Features/Home/PlantListView.swift`, offset: 30, limit: 18 }, 50, {
      output: catN(
        [
          "                    ForEach(section.plants) { plant in",
          "                        PlantRow(plant: plant)",
          "                            .swipeActions(edge: .leading) {",
          "                                Button { store.water(plant) } label: {",
          '                                    Image(systemName: "drop.fill")',
          "                                }",
          "                                .tint(.blue)",
          "                            }",
          "                            .swipeActions(edge: .trailing) {",
          "                                Button(role: .destructive) { store.delete(plant) } label: {",
          '                                    Image(systemName: "trash")',
          "                                }",
          "                            }",
          "                    }",
          "                }",
          "            }",
          "        }",
          '        .navigationTitle("All Plants")',
        ],
        30
      ),
      after: 0.3,
    })
    .tool(
      "Write",
      {
        file_path: `${wt}/SproutUITests/PlantListAccessibilityTests.swift`,
        content: [
          "import XCTest",
          "",
          "final class PlantListAccessibilityTests: XCTestCase {",
          "    private var app: XCUIApplication!",
          "",
          "    override func setUpWithError() throws {",
          "        continueAfterFailure = false",
          "        app = XCUIApplication()",
          '        app.launchArguments = ["-SproutUITestSeed", "garden-7"]',
          "        app.launch()",
          "    }",
          "",
          "    func testGardenPassesAccessibilityAudit() throws {",
          '        app.tabBars.buttons["Garden"].tap()',
          "        try app.performAccessibilityAudit()",
          '        XCTAssertTrue(app.buttons["Monstera Deliciosa, Living room, needs water today"].exists)',
          "    }",
          "",
          "    func testPlantListPassesAccessibilityAudit() throws {",
          '        app.tabBars.buttons["Garden"].tap()',
          '        app.buttons["garden.seeAll"].tap()',
          "        try app.performAccessibilityAudit()",
          "    }",
          "}",
          "",
        ].join("\n"),
      },
      66,
      { output: `File created successfully at: ${wt}/SproutUITests/PlantListAccessibilityTests.swift`, after: 0.3 }
    )
    .tool(
      "Bash",
      {
        command: `xcodebuild test -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath ${derived} ${casFlags(ctx)} -only-testing:SproutUITests/PlantListAccessibilityTests 2>&1 | grep -E "error:|Executed|TEST"`,
        description: "Run the new audit tests to get a baseline",
        timeout: 1800000,
      },
      80,
      {
        output: [
          "PlantListAccessibilityTests.swift:15: error: -[SproutUITests.PlantListAccessibilityTests testGardenPassesAccessibilityAudit] : Element has no description: Image (and 8 more)",
          "PlantListAccessibilityTests.swift:15: error: -[SproutUITests.PlantListAccessibilityTests testGardenPassesAccessibilityAudit] : Dynamic Type font sizes are unsupported: StaticText, label: 'Today' (and 5 more)",
          "\t Executed 2 tests, with 2 failures (0 unexpected) in 38.204 (38.517) seconds",
          "** TEST FAILED **",
        ].join("\n"),
        error: true,
        after: 380,
      }
    )
    .say(
      "Baseline: 15 audit issues on the Garden (9 images without a description, 6 fixed-size badges). The plant list passes the audit, but its swipe buttons are icon-only, which the audit cannot see because they are hidden until swiped.",
      466
    )
    .tool(
      "Write",
      {
        file_path: `${wt}/Sprout/Features/Home/Plant+Accessibility.swift`,
        content: [
          "import SproutKit",
          "import SwiftUI",
          "",
          "extension Plant {",
          "    var accessibilitySummary: String {",
          '        let room = room?.name ?? String(localized: "No room")',
          '        return "\\(name), \\(room), \\(wateringStatus)"',
          "    }",
          "",
          "    private var wateringStatus: String {",
          '        guard let due = nextWatering else { return String(localized: "no watering scheduled") }',
          "        let calendar = Calendar.current",
          '        if due < .now || calendar.isDateInToday(due) { return String(localized: "needs water today") }',
          "        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: due)).day ?? 0",
          '        return days == 1 ? String(localized: "water tomorrow") : String(localized: "water in \\(days) days")',
          "    }",
          "}",
          "",
        ].join("\n"),
      },
      478,
      { output: `File created successfully at: ${wt}/Sprout/Features/Home/Plant+Accessibility.swift`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/Sprout/Features/Home/PlantCard.swift`,
        old_string: "        .contentShape(.rect)\n    }",
        new_string: [
          "        .contentShape(.rect)",
          "        .accessibilityElement(children: .ignore)",
          "        .accessibilityLabel(plant.accessibilitySummary)",
          "        .accessibilityAddTraits(.isButton)",
          "    }",
        ].join("\n"),
      },
      492,
      { output: `The file ${wt}/Sprout/Features/Home/PlantCard.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/Sprout/Features/Home/GreetingCard.swift`,
        old_string: "                ForEach(duePlants) { plant in\n                    PlantAvatar(plant: plant)\n                }\n            }",
        new_string: "                ForEach(duePlants) { plant in\n                    PlantAvatar(plant: plant)\n                }\n            }\n            .accessibilityHidden(true)",
      },
      506,
      { output: `The file ${wt}/Sprout/Features/Home/GreetingCard.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/Sprout/Features/Home/WateringBadge.swift`,
        old_string: "            .font(.system(size: 11, weight: .semibold))",
        new_string: "            .font(.caption2.weight(.semibold))",
      },
      517,
      { output: `The file ${wt}/Sprout/Features/Home/WateringBadge.swift has been updated.`, after: 0.3 }
    )
    .tool(
      "Edit",
      {
        file_path: `${wt}/Sprout/Features/Home/PlantListView.swift`,
        old_string: [
          "                        PlantRow(plant: plant)",
          "                            .swipeActions(edge: .leading) {",
          "                                Button { store.water(plant) } label: {",
          '                                    Image(systemName: "drop.fill")',
          "                                }",
          "                                .tint(.blue)",
          "                            }",
          "                            .swipeActions(edge: .trailing) {",
          "                                Button(role: .destructive) { store.delete(plant) } label: {",
          '                                    Image(systemName: "trash")',
          "                                }",
          "                            }",
        ].join("\n"),
        new_string: [
          "                        PlantRow(plant: plant)",
          "                            .swipeActions(edge: .leading) {",
          "                                Button { store.water(plant) } label: {",
          '                                    Label("Water", systemImage: "drop.fill")',
          "                                }",
          "                                .tint(.blue)",
          "                            }",
          "                            .swipeActions(edge: .trailing) {",
          "                                Button(role: .destructive) { store.delete(plant) } label: {",
          '                                    Label("Delete", systemImage: "trash")',
          "                                }",
          "                            }",
          '                            .accessibilityAction(named: Text("Water")) { store.water(plant) }',
        ].join("\n"),
      },
      538,
      { output: `The file ${wt}/Sprout/Features/Home/PlantListView.swift has been updated.`, after: 0.3 }
    )
    .tool("Bash", { command: `k9 progress ${id} 60 "Re-running the accessibility audit"`, description: "Report progress to K9" }, 552, {
      output: `Progress updated: ${id} 60% (Re-running the accessibility audit)`,
    })
    .tool(
      "Bash",
      {
        command: `xcodebuild test -scheme Sprout -destination "platform=iOS Simulator,id=${udid}" -derivedDataPath ${derived} ${casFlags(ctx)} -only-testing:SproutUITests/PlantListAccessibilityTests 2>&1 | grep -E "error:|Executed|TEST"`,
        description: "Re-run the audit tests after the fixes",
        timeout: 1800000,
      },
      556,
      {
        output: ["\t Executed 2 tests, with 0 failures (0 unexpected) in 31.877 (32.140) seconds", "** TEST SUCCEEDED **"].join("\n"),
        after: 148,
      }
    )
    .tool("Bash", { command: "make test 2>&1 | tail -2 && make lint 2>&1 | tail -1", description: "Run the full test suite and SwiftLint", timeout: 1200000 }, 712, {
      output: [
        "Executed 427 tests, with 0 failures (0 unexpected) in 216.902 (217.655) seconds",
        "** TEST SUCCEEDED **",
        "Done linting! Found 0 violations, 0 serious in 215 files.",
      ].join("\n"),
      after: 556,
    })
    .tool("Bash", { command: `k9 progress ${id} 90 "Committing and writing result.json"`, description: "Report progress to K9" }, 1274, {
      output: `Progress updated: ${id} 90% (Committing and writing result.json)`,
    })
    .tool(
      "Bash",
      {
        command:
          'git add -A && git commit -q -m "fix(a11y): give plant cards and list rows complete VoiceOver labels" && git log --oneline -1 && git diff --stat HEAD~1 | tail -1',
        description: "Commit the accessibility fixes",
      },
      1279,
      {
        output: [
          `${short(commitSha)} fix(a11y): give plant cards and list rows complete VoiceOver labels`,
          " 6 files changed, 71 insertions(+), 5 deletions(-)",
        ].join("\n"),
        after: 1.1,
      }
    )
    .tool(
      "TodoWrite",
      {
        todos: [
          { content: "Add an accessibility audit UI test for Garden and plant list", status: "completed", activeForm: "Adding the accessibility audit test" },
          { content: "Fix plant card labels and hide decorative images", status: "completed", activeForm: "Fixing plant card labels" },
          { content: "Label plant list swipe actions", status: "completed", activeForm: "Labeling swipe actions" },
          { content: "Re-run the audit, make test and make lint", status: "completed", activeForm: "Re-running checks" },
          { content: "Commit and write result.json", status: "in_progress", activeForm: "Committing and writing the result" },
        ],
      },
      1286,
      { output: "Todos have been modified successfully.", after: 0.2 }
    )
    .tool("Write", { file_path: `${runDir}/result.json.tmp`, content: JSON.stringify(result, null, 2) }, 1330, {
      output: `File created successfully at: ${runDir}/result.json.tmp`,
      after: 0.3,
    })
    .tool("Bash", { command: `mv ${runDir}/result.json.tmp ${runDir}/result.json`, description: "Publish result.json" }, 1335, {
      output: "",
      after: 0.2,
    })
    .say(
      `Done. The Garden audit went from 15 issues to 0: plant cards read as "Monstera Deliciosa, Living room, needs water today", the avatar row is hidden, and badges scale with Dynamic Type. Plant list swipe actions now say Water and Delete, with a Water custom action per row. make test (427) and make lint pass; committed ${short(commitSha)} on ${branch}.`,
      1340
    );

  ctx.task({
    id,
    repo: REPO,
    kind: "local",
    number,
    title,
    author: "jmoreau",
    status: "fix_ready_for_pr",
    created: "3h18m",
    updated: "2h55m",
    started: "3h17m50s",
    finished: "2h55m",
    lastActivity: "2h55m",
    baseBranch: "main",
    fields: {
      engine: "claude",
      head_sha: commitSha,
      summary: problem,
      worktree_path: wt,
      branch_name: branch,
      head_ref_name: branch,
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindowId(id, "default"),
      rex_session_label: label,
      simulator_udid: null,
      progress_percent: 100,
      progress_step: "Finished (fix_ready_for_pr)",
      live_activity: null,
      fixes_json: JSON.stringify(fixes),
      issue_body: instructions,
      comment_slop_json: cleanSlop(ctx, 6, "2h55m"),
      risk_floor: null,
    },
  });
  ctx.adhocSpec(id, { title, instructions, baseBranch: "main", needSimulator: true });

  const runId = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "k9_agent",
    engine: "claude",
    created: "3h18m",
    started: "3h17m50s",
    finished: "2h55m",
    request: { adhoc: true, instructions, need_simulator: true },
    result,
    headSha: commitSha,
    transcript: t,
  });
  ctx.result(id, result);
  ctx.historyResult(id, runId, "default", result);

  ctx.decisions(id, [
    {
      at: "3h17m50s",
      phase: "start",
      decision: "dispatch:adhoc-task.md",
      why: "Ad-hoc task in Rex (claude)",
      evidence: startEvidence(runId, "default", "k9_agent", "claude", label),
      result: "running",
    },
    {
      at: "2h55m",
      phase: "complete",
      decision: "fix_ready_for_pr",
      why: result.summary,
      evidence: "run=default kind=adhoc shots=0",
      result: "fix_ready_for_pr",
    },
  ]);
  ctx.report(id);
}
