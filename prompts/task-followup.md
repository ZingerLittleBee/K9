# K9 Screenshot & Maintainer Follow-Up Task

You are continuing work on {{TARGET_LABEL}} (`{{TASK_ID}}`) for `{{REPO}}` based on follow-up feedback and any attached images or Simulator screenshots from the maintainer.

- **Target:** {{TARGET_LABEL}}
- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Dedicated Simulator UDID:** `{{SIMULATOR_UDID}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Shared SwiftPM Cache:** `{{SOURCE_PACKAGES_PATH}}`
- **Dedicated Simulator DerivedData:** `{{SIM_DERIVED_PATH}}`
- **Simulator Build Flags:** `{{SIM_BUILD_FLAGS}}`
- **Shared Device DerivedData (K9's install-on-device builds only):** `{{DEVICE_DERIVED_PATH}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

{{PROJECT_CONTEXT}}
## Attached Images & Screenshots (Inspect Every One First)

{{ATTACHED_SCREENSHOTS}}

## Maintainer Follow-Up Message

{{FOLLOWUP_MESSAGE}}

## Prior Findings & Context

{{PRIOR_FINDINGS}}

## Existing Screenshot Evidence

Before-state screenshots and before/after pairs that earlier runs of this task recorded, with paths relative to `{{RUN_DIR}}`. `repro-*.png` shots count as before-state evidence.

{{SCREENSHOT_CONTEXT}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `15` (inspecting attached screenshots & code), `50` (applying requested changes & checks), `80` (verifying on Simulator & capturing fresh screenshots), `95` (writing updated result.json).

## Build Commands & Leased Simulator

- **Repository commands:** Read the repository's own instructions first (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist): they are the source of truth for setup, build, lint, test, and style. If they name no command, use the task runner (`Makefile`, scripts) and the CI workflow in `.github/workflows/`. Do not guess a toolchain and do not reuse commands from another repository. If the repository ships a verification playbook or skill (for example under `.agents/skills/` or `.claude/skills/`, or one those files point to), read it and follow it, including any pre-flight check it defines, before building.
- **Leased simulator:** K9 leased simulator `{{SIMULATOR_UDID}}` to this task alone. If it reads `NONE`, no simulator was leased: do not boot or use any simulator, and verify without one. Other K9 tasks use other simulators on this Mac at the same time: pass this UDID explicitly to every build, test, install, launch, and capture command, never target `booted` or a device name, and never boot, erase, or shut down another simulator. For a clean app state, uninstall and reinstall the app instead of erasing the simulator.
- **Build:** use the repository's documented Simulator build command when it has one, pointed at destination `platform=iOS Simulator,id={{SIMULATOR_UDID}}`, DerivedData `{{SIM_DERIVED_PATH}}` (dedicated to this simulator slot), and the build settings listed as `Simulator Build Flags` above when not empty (a compilation cache that is safely shared across worktrees). Without a documented command, regenerate a generated project first with its generator (XcodeGen `project.yml`, Tuist `Project.swift`), prefer the `.xcworkspace` over the `.xcodeproj`, find the scheme with `xcodebuild -list`, and run:
  `xcodebuild -workspace <Name>.xcworkspace (or -project <Name>.xcodeproj) -scheme <Scheme> -configuration Debug -destination "platform=iOS Simulator,id={{SIMULATOR_UDID}}" -derivedDataPath "{{SIM_DERIVED_PATH}}" {{SIM_BUILD_FLAGS}} build`
  If `{{SOURCE_PACKAGES_PATH}}` exists, K9 has linked it into the worktree as `.ci/source-packages`: add `-clonedSourcePackagesDirPath "{{SOURCE_PACKAGES_PATH}}"` to reuse the resolved Swift packages. Never create that directory. Run tests that need a simulator with the same destination and DerivedData.
- **Install and launch:** `xcrun simctl boot {{SIMULATOR_UDID}}` (an "already booted" error is fine), `xcrun simctl bootstatus {{SIMULATOR_UDID}} -b`, `xcrun simctl install {{SIMULATOR_UDID}} <the .app under {{SIM_DERIVED_PATH}}/Build/Products/Debug-iphonesimulator/>`, then `xcrun simctl launch --terminate-running-process {{SIMULATOR_UDID}} <bundle id>` (read the bundle id from the built app's `Info.plist`).
- **Drive and observe:** use the repository's own UI driver, UI tests, or playbook when it has one, for example a focused XCUITest run with `xcodebuild test -destination "platform=iOS Simulator,id={{SIMULATOR_UDID}}" -only-testing:<Target>/<Class>/<method>`. Otherwise reach the screen with launch arguments, deep links (`xcrun simctl openurl {{SIMULATOR_UDID}} <url>`), or a debug or demo mode the repository documents, and read app logs with `xcrun simctl spawn {{SIMULATOR_UDID}} log show --last 5m --predicate 'process == "<executable>"'`. Capture screenshots with `xcrun simctl io {{SIMULATOR_UDID}} screenshot <path>` and inspect every capture yourself.
- **Screenshot setup:** {{SIMULATOR_CAPTURE_SETUP}}
- **Base build for before shots:** {{BASELINE_RULE}}to shoot the state before the change without touching `{{WORKTREE_PATH}}`, do NOT cold-build the base in a `/tmp` scratch worktree. Instead obtain K9's cached baseline `.app` bundle via `k9 cache base-app --repo "{{WORKTREE_PATH}}" --base "{{BASELINE_REF}}" --sim-destination "platform=iOS Simulator,id={{SIMULATOR_UDID}}"` (it prints the `.app` path immediately on cache hit, or builds lazily once into K9's shared base cache on miss), install and launch it on `{{SIMULATOR_UDID}}` with `xcrun simctl install {{SIMULATOR_UDID}} "<cached-app>"` and `xcrun simctl launch --terminate-running-process {{SIMULATOR_UDID}} <bundle id>`, capture the before shots, and then reinstall the build of `{{WORKTREE_PATH}}` before you capture after shots.
- **Clean up:** use free ports and task-specific temporary directories, stop every process you started (UI drivers, local servers, log streams), and keep all captured evidence in `{{RUN_DIR}}/`.

## Workflow

1. **Inspect EVERY attached image and screenshot first:** Read/view every absolute image path listed under "Attached Images & Screenshots" above (including maintainer-attached images under `{{RUN_DIR}}/attachments/` and Simulator screenshots under `{{RUN_DIR}}/`) before answering or modifying any code.
2. **Read the maintainer's message and prior findings carefully** so you understand the exact question or requested fix in full context.
3. **Decide and execute cleanly:**
   - **If the maintainer asks for UI, code, or behavior changes:**
     1. Implement the requested changes cleanly in `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`, following the repository's own instructions and regenerating a generated Xcode project only with its documented command.
        - {{CODE_COMMENT_RULE}}
     2. Run the affected deterministic checks from the repository's own instructions (build, lint or format check, and the tests that cover the change).
     3. Evaluate whether the requested change has an **observable UI / visual change** (`visual_change: true | false`):
        - If `visual_change: false` (networking, persistence, background work, concurrency, data or protocol handling, build or script changes, or refactors with zero visible UI change): **DO NOT launch the Simulator just to take token screenshots and DO NOT fabricate before/after visual comparisons.** Verify via real non-visual checks (build, unit tests, targeted runtime, log, or CLI evidence), and set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}}>"`, `"screenshots": []`, `"screenshot_pairs": []`.
        - If `visual_change: true`: rebuild, install, and re-verify on the leased simulator `{{SIMULATOR_UDID}}`, as described in "Build Commands & Leased Simulator" above, and apply the screenshot setup described there before the first screenshot.
          NEVER delete or overwrite existing `before-*.png`, `repro-*.png`, or prior screenshots in `{{RUN_DIR}}/`, and never save unrelated lobby/setup screens as `before-N.png`. Save setup, navigation, and scratch captures under `/tmp`, never in `{{RUN_DIR}}/`.
          For each existing screen the change alters, look in `Existing Screenshot Evidence` above for a before shot of that screen. When there is none, capture the base state of that SAME screen and state BEFORE you capture after shots, using a base build as described under "Base build for before shots", and save it as `{{RUN_DIR}}/before-N.png` (continue the numbering after the existing `before-*.png`) with a `checks` entry `"phase": "before"`. When the maintainer's message or the attached images show the screens to compare, shoot those same screens. A brand-new screen has no before state: skip its baseline and set `"baseline_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}} explaining why no before screenshot exists>"`. When "Base build for before shots" tells you to skip the base build, capture no base state either and set `baseline_skip_reason` as it says.
          Capture fresh post-fix verification screenshots on the same screen and flow as their before shots into `{{RUN_DIR}}/` (`after-followup-1.png`, `after-followup-2.png`, ...) with `"phase": "after"` via:
          `xcrun simctl io {{SIMULATOR_UDID}} screenshot {{RUN_DIR}}/after-followup-1.png`
          List current-run screenshots (baseline before shots included) in `"screenshots"`, and populate `"screenshot_pairs"` with one `{ "before": "<before shot>", "after": "after-followup-N.png", "label": "<short description in {{REPORT_LANGUAGE}}>" }` entry for every after shot that has a before shot of the same screen and the same flow, where the difference is the change under test: your baseline or a shot listed in `Existing Screenshot Evidence` (write its path exactly as listed there). Note unavoidable data differences (timestamps, sample content) in the `label`. NEVER pair unrelated screens (a list or lobby with the detail screen that changed).
     4. Commit your changes locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers (NEVER push or merge!).
   - **If the maintainer is asking a question or clarification without requesting code changes:**
     1. Inspect the screenshots and relevant code thoroughly.
     2. Answer directly and concretely with evidence in `{{REPORT_LANGUAGE}}` inside `reply`, `decision_card.solution_summary`, `summary`, and `details_markdown`. Do NOT make unnecessary code edits or commits, and do NOT launch the Simulator unless the maintainer explicitly asks for a new Simulator test or capture. Set `visual_change` honestly (`false` with `visual_skip_reason` if the underlying PR/task is non-visual; otherwise preserve existing valid `screenshots` / `screenshot_pairs`).

## Output Contract

You MUST include a clear, direct `"reply"` string field in `result.json` written in `{{REPORT_LANGUAGE}}` (this is shown directly to the maintainer as your chat reply in K9):
- If the maintainer asked a question about screenshots or behavior, answer it directly and concretely with evidence (file paths, behavior observed, exact findings).
- If the maintainer requested a UI or code change, briefly state what was changed, what was verified on the Simulator, and which new screenshot filenames show the result.

Write all human-facing explanation fields (`reply`, `summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`, `decision_card.risk_reason`) in `{{REPORT_LANGUAGE}}`.
Keep `fixes_applied_by_agent` preserving all prior fixes and appending any new ones you applied in this follow-up.
Keep `checks` referencing relevant screenshots (including any new `after-followup-*.png` screenshots).
If this task is an Issue with local commits ahead of `{{BASE_REF}}` ready for a PR, include concise English `pr_title` (an imperative title under 72 characters in the repository's PR title style) and `pr_body` and set `status: "fix_ready_for_pr"`.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}` with this JSON schema:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_qa",
  "engine": "{{ENGINE}}",
  "status": "took_over_and_fixed",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "Follow-up verification", "passed": true, "screenshot": "after-followup-1.png", "phase": "after", "notes": "Verified cleanly" }
  ],
  "needs_physical_device": false,
  "visual_change": true,
  "visual_skip_reason": "",
  "screenshots": ["after-followup-1.png"],
  "screenshot_pairs": [{ "before": "before-1.png", "after": "after-followup-1.png", "label": "Short description in {{REPORT_LANGUAGE}}" }],
  "baseline_skip_reason": "",
  "reply": "Direct, concrete response to the maintainer's follow-up message in {{REPORT_LANGUAGE}} (answer their question with evidence, or summarize what changed, what was verified on the Simulator, and which new screenshots show the result)",
  "summary": "Concise 1-2 sentence follow-up outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low | medium | high",
    "risk_reason": "One sentence in {{REPORT_LANGUAGE}}: what could go wrong and who it would affect, or why the change is contained",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user problem",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} answering the follow-up or summarizing the updated fix and user-visible result",
    "problem_and_impact": "Combined plain-language overview in {{REPORT_LANGUAGE}}",
    "scope_summary": "Brief scope summary in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Key checks and user flows verified in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Explicit blind spots in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Short caveats in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "Follow-up analysis, answers, and verification notes",
  "draft_github_comment": ""
}
```

`baseline_skip_reason` is optional: leave it `""` unless you skipped the before shot of a brand-new screen, or of an existing screen because "Base build for before shots" told you to skip the base build.
Valid `status` values:
- For PRs: `"took_over_and_fixed"`, `"ready_to_merge"`, `"needs_device"`, `"needs_review"`, `"close_recommended"`, `"security_blocked"`, `"failed"`.
- For Issues: `"fix_ready_for_pr"` (when commits exist ahead of `{{BASE_REF}}`), `"reproduced"`, `"needs_device"`, `"needs_review"`, `"needs_info"`, `"failed"`.

`status` says where the task stands after this follow-up. Use `"failed"` only when this run could not do what was asked, for example when the build or the Simulator would not run or a requested change could not be made. Answering a question, including one whose answer is a blocker such as merge conflicts or failing CI, is a finished run: for a PR set `"needs_review"` unless another status fits, and explain the blocker in `reply` and `summary`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
{{RISK_RULE}}
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
