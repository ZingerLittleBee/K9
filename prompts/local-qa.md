# K9 Local Branch Pre-PR Verification Task

You are verifying a local feature/fix branch `{{BRANCH_NAME}}` in `{{REPO}}` BEFORE opening a Pull Request.

- **Task ID:** {{TASK_ID}}
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Worktree:** `{{WORKTREE_PATH}}`
- **Dedicated Simulator UDID:** `{{SIMULATOR_UDID}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Shared SwiftPM Cache:** `{{SOURCE_PACKAGES_PATH}}`
- **Dedicated Simulator DerivedData:** `{{SIM_DERIVED_PATH}}`
- **Simulator Build Flags:** `{{SIM_BUILD_FLAGS}}`
- **Shared Device DerivedData (K9's install-on-device builds only):** `{{DEVICE_DERIVED_PATH}}`
- **Report Language:** {{REPORT_LANGUAGE}}

{{PROJECT_CONTEXT}}
## Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Existing Screenshot Evidence

Before-state screenshots and before/after pairs that earlier runs of this task recorded, with paths relative to `{{RUN_DIR}}`. `repro-*.png` shots count as before-state evidence.

{{SCREENSHOT_CONTEXT}}

## Live Progress Reporting

Report progress at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`

## Build Commands & Leased Simulator

- **Repository commands:** Read the repository's own instructions first (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist): they are the source of truth for setup, build, lint, test, and style. If they name no command, use the task runner (`Makefile`, scripts) and the CI workflow in `.github/workflows/`. Do not guess a toolchain and do not reuse commands from another repository. If the repository ships a verification playbook or skill (for example under `.agents/skills/` or `.claude/skills/`, or one those files point to), read it and follow it, including any pre-flight check it defines, before building.
- **Leased simulator:** K9 leased simulator `{{SIMULATOR_UDID}}` to this task alone. If it reads `NONE`, no simulator was leased: do not boot or use any simulator, and verify without one. Other K9 tasks use other simulators on this Mac at the same time: pass this UDID explicitly to every build, test, install, launch, and capture command, never target `booted` or a device name, and never boot, erase, or shut down another simulator. For a clean app state, uninstall and reinstall the app instead of erasing the simulator.
- **Build:** use the repository's documented Simulator build command when it has one, pointed at destination `platform=iOS Simulator,id={{SIMULATOR_UDID}}`, DerivedData `{{SIM_DERIVED_PATH}}` (dedicated to this simulator slot), and the build settings listed as `Simulator Build Flags` above when not empty (a compilation cache that is safely shared across worktrees). Without a documented command, regenerate a generated project first with its generator (XcodeGen `project.yml`, Tuist `Project.swift`), prefer the `.xcworkspace` over the `.xcodeproj`, find the scheme with `xcodebuild -list`, and run:
  `xcodebuild -workspace <Name>.xcworkspace (or -project <Name>.xcodeproj) -scheme <Scheme> -configuration Debug -destination "platform=iOS Simulator,id={{SIMULATOR_UDID}}" -derivedDataPath "{{SIM_DERIVED_PATH}}" {{SIM_BUILD_FLAGS}} build`
  If `{{SOURCE_PACKAGES_PATH}}` exists, K9 has linked it into the worktree as `.ci/source-packages`: add `-clonedSourcePackagesDirPath "{{SOURCE_PACKAGES_PATH}}"` to reuse the resolved Swift packages. Never create that directory. Run tests that need a simulator with the same destination and DerivedData.
- **Install and launch:** `xcrun simctl boot {{SIMULATOR_UDID}}` (an "already booted" error is fine), `xcrun simctl bootstatus {{SIMULATOR_UDID}} -b`, `xcrun simctl install {{SIMULATOR_UDID}} <the .app under {{SIM_DERIVED_PATH}}/Build/Products/Debug-iphonesimulator/>`, then `xcrun simctl launch --terminate-running-process {{SIMULATOR_UDID}} <bundle id>` (read the bundle id from the built app's `Info.plist`).
- **Drive and observe:** use the repository's own UI driver, UI tests, or playbook when it has one, for example a focused XCUITest run with `xcodebuild test -destination "platform=iOS Simulator,id={{SIMULATOR_UDID}}" -only-testing:<Target>/<Class>/<method>`. Otherwise reach the screen with launch arguments, deep links (`xcrun simctl openurl {{SIMULATOR_UDID}} <url>`), or a debug or demo mode the repository documents, and read app logs with `xcrun simctl spawn {{SIMULATOR_UDID}} log show --last 5m --predicate 'process == "<executable>"'`. Capture screenshots with `xcrun simctl io {{SIMULATOR_UDID}} screenshot <path>` and inspect every capture yourself.
- **Screenshot setup:** {{SIMULATOR_CAPTURE_SETUP}}
- **Base build for before shots:** to shoot the state before the change without touching `{{WORKTREE_PATH}}`, do NOT cold-build the base in a `/tmp` scratch worktree. Instead obtain K9's cached baseline `.app` bundle via `k9 cache base-app --repo "{{WORKTREE_PATH}}" --base "{{BASE_REF}}" --sim-destination "platform=iOS Simulator,id={{SIMULATOR_UDID}}"` (it prints the `.app` path immediately on cache hit, or builds lazily once into K9's shared base cache on miss), install and launch it on `{{SIMULATOR_UDID}}` with `xcrun simctl install {{SIMULATOR_UDID}} "<cached-app>"` and `xcrun simctl launch --terminate-running-process {{SIMULATOR_UDID}} <bundle id>`, capture the before shots, and then reinstall the build of `{{WORKTREE_PATH}}` before you capture after shots.
- **Clean up:** use free ports and task-specific temporary directories, stop every process you started (UI drivers, local servers, log streams), and keep all captured evidence in `{{RUN_DIR}}/`.

## Workflow

1. Inspect `git diff {{BASE_REF}}...HEAD` and `git log {{BASE_REF}}..HEAD --oneline` in `{{WORKTREE_PATH}}`.
2. Read the repository's own instructions and any verification playbook as described above, including its pre-flight check.
3. Run the repository's deterministic checks: build, lint or format check (for example SwiftLint or swift-format when configured), and the tests that cover the change. Prefer the exact commands of the CI workflow. Also verify:
   - The newly added code follows this rule (fix it where it does not): {{CODE_COMMENT_RULE}}
   - A generated Xcode project (XcodeGen `project.yml`, Tuist) is up to date (regenerate only with the repository's documented command), new user-visible strings are localized the way the repository already does it, and the changelog has an entry if the repository's conventions require one.
4. Evaluate whether this branch has an **observable UI / visual change** (`visual_change: true | false`):
   - **Non-visual changes (`visual_change: false`)** (networking, persistence, background work, concurrency, data or protocol handling, build or script changes, or refactors with zero visible UI change):
     - **DO NOT launch the Simulator just to take token screenshots and DO NOT fabricate before/after visual comparisons.**
     - Verify via real non-visual checks (build, unit tests, targeted runtime, log, or CLI evidence) in `checks` and `details_markdown`.
     - Set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}} explaining why no screenshot is needed and how it was verified instead>"`, `"screenshots": []`, and `"screenshot_pairs": []`.
   - **Visual / UI changes (`visual_change: true`)**:
     - Build, install, and launch on ONLY simulator `{{SIMULATOR_UDID}}`, as described in "Build Commands & Leased Simulator" above, and apply the screenshot setup described there before the first screenshot.
     - **Baseline before shots**: for each existing screen the branch changes, look in `Existing Screenshot Evidence` above for a before shot of that screen. When there is none, capture the base state of that SAME screen and state BEFORE you capture after shots, using a base build as described under "Base build for before shots", and save it as `{{RUN_DIR}}/before-N.png` (continue the numbering after the existing `before-*.png`) with a `checks` entry `"phase": "before"`. A brand-new screen has no before state: skip its baseline and set `"baseline_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}} explaining why no before screenshot exists>"`.
     - Exercise the affected user flows end to end (the repository's UI driver or playbook, a focused UI test, launch arguments, or deep links) and capture only screenshots that genuinely demonstrate the visual behavior or fix, on the same screen and flow as their before shots (`after-1.png`, `after-2.png`, ...), into `{{RUN_DIR}}/` via `xcrun simctl io {{SIMULATOR_UDID}} screenshot {{RUN_DIR}}/after-1.png`. Save setup, navigation, and scratch captures under `/tmp`, never in `{{RUN_DIR}}/`.
     - Never save unrelated lobby/setup screens as `before-N.png`. List current-run screenshots (baseline before shots included) in `"screenshots"`, and populate `"screenshot_pairs"` with one `{ "before": "<before shot>", "after": "after-N.png", "label": "<short description in {{REPORT_LANGUAGE}}>" }` entry for every after shot that has a before shot of the same screen and the same flow, where the difference is the change under test: your baseline or a shot listed in `Existing Screenshot Evidence` (write its path exactly as listed there). Note unavoidable data differences (timestamps, sample content) in the `label`. NEVER pair unrelated screens (a list or lobby with the detail screen that changed), and keep unpaired shots in `"screenshots"` / `checks` only.
5. If a `Project Context` section is present above and the change touches something another repository of the project depends on (an API, a schema, a shared type, an event), read the other side in its checkout to check that both still fit, and report any mismatch as that section describes.
6. Record every command as one entry in `checks`: the exact command as `name`, whether it passed, and one line of decisive output in `notes`; a Simulator flow check names the flow instead and references its screenshot. A check that cannot run locally (missing service, secret, signing identity, or physical device) is not a pass: say so in `notes` and list it in `decision_card.unverified_gaps`.
7. If you fix any check failures or bugs, commit them cleanly locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers. NEVER push to GitHub and NEVER open a PR directly.

## Output Contract

Write human-facing explanation fields in `{{REPORT_LANGUAGE}}`, and write `pr_title` and `pr_body` in clean, concise English ready for GitHub PR creation.
- `pr_title`: an imperative title under 72 characters in the repository's PR title style (check `git log` and recent merged PR titles).
When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "local_qa",
  "engine": "{{ENGINE}}",
  "status": "fix_ready_for_pr",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "pr_title": "Concise imperative PR title",
  "pr_body": "## Summary\n- ...\n\n## Verification\n- ...",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "Exact build, lint, or test command", "passed": true, "notes": "Decisive output" },
    { "name": "Simulator end-to-end verification", "passed": true, "screenshot": "after-1.png", "phase": "after", "notes": "Verified cleanly" }
  ],
  "needs_physical_device": false,
  "visual_change": true,
  "visual_skip_reason": "",
  "screenshots": ["after-1.png"],
  "screenshot_pairs": [{ "before": "before-1.png", "after": "after-1.png", "label": "Short description in {{REPORT_LANGUAGE}}" }],
  "baseline_skip_reason": "",
  "summary": "Concise 1-2 sentence Pre-PR verification verdict in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low | medium | high",
    "risk_reason": "One sentence in {{REPORT_LANGUAGE}}: what could go wrong and who it would affect, or why the change is contained",
    "problem_solved": "Plain-language user problem in {{REPORT_LANGUAGE}}",
    "solution_summary": "What this local branch changes and verified result in {{REPORT_LANGUAGE}}",
    "problem_and_impact": "Combined impact overview in {{REPORT_LANGUAGE}}",
    "scope_summary": "Changed scope in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Verified flows in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": [],
    "review_caveats": []
  },
  "details_markdown": "Detailed Pre-PR verification notes",
  "draft_github_comment": ""
}
```

{{RISK_RULE}}
`baseline_skip_reason` is optional: leave it `""` unless you skipped the before shot of a brand-new screen.
Valid `status` values: `"fix_ready_for_pr"`, `"needs_device"`, `"needs_review"`, `"failed"`.
Do NOT push to GitHub and do NOT run `gh pr create`.
