# K9 Issue Fix & PR Preparation Task

You are implementing a clean fix or feature for {{TARGET_LABEL}} in `{{REPO}}` inside an isolated worktree, verifying it end to end on iOS Simulator, and preparing a local branch ready for PR creation.

- **Target:** {{TARGET_LABEL}}
- **Issue Number:** {{NUMBER}} (0 means standalone requirement without a GitHub issue)

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Dedicated Simulator UDID:** `{{SIMULATOR_UDID}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Shared SwiftPM Cache:** `{{SOURCE_PACKAGES_PATH}}`
- **Dedicated Simulator DerivedData:** `{{SIM_DERIVED_PATH}}`
- **Shared Device DerivedData (for maintainer `make install`):** `{{DEVICE_DERIVED_PATH}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`
- **Existing Fix Detected:** {{EXISTING_FIX_REF}}

{{PROJECT_CONTEXT}}
## Issue Description

{{BODY}}

## Related Pull Requests

{{RELATED_PRS}}

## Prior Investigation Findings

{{PRIOR_FINDINGS}}

## Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `15` (reading codebase & prior findings), `45` (implementing fix & checks), `75` (building & verifying on Simulator), `95` (committing locally & writing result.json).

## Workflow

1. Work cleanly inside `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}` (based on latest `{{BASE_REF}}`). If `.agents/skills/verify-heeler/SKILL.md` exists in the worktree, read it and run `bash .agents/skills/verify-heeler/scripts/doctor.sh` before building.
2. **Verify-Existing-Fix Guard**: If `Existing Fix Detected` above is NOT `(none)` OR `## Related Pull Requests` lists an `OPEN` or `MERGED` PR, inspect that PR/commit and `{{BASE_REF}}` first. Do NOT author a redundant competing implementation if the existing PR or `{{BASE_REF}}` already satisfies the issue (unless `Maintainer Guidance` explicitly instructs you to implement a replacement or follow-up anyway); instead verify it and report clearly with PR number(s) in `summary` and `decision_card`.
3. Read `AGENTS.md` and the prior investigation findings above. For bug fixes without prior confirmed repro, confirm the bug reproduces twice independently before editing code. Implement the minimal, clean fix or feature:
   - Write ZERO code comments (`//`, `/* */`, doc comments, TODOs) and ZERO lint/type suppressions (`swiftlint:disable`, `nonisolated(unsafe)`, `@ts-ignore`).
   - Regenerate `Heeler.xcodeproj` via `make generate` if Swift source files or `project.yml` changed.
   - Add a concise `CHANGELOG.md` `[Unreleased]` entry (referencing `#<Issue Number>` when `Issue Number` is greater than `0`; omit any issue number when `0`).
4. Run deterministic checks in `{{WORKTREE_PATH}}`:
   - `make check-invariants`
   - `make check-test-membership`
   - `python3 scripts/check-localizations.py`
   - If JS/TS files under `plugin/`, `relay/`, or `adhoc-host/` changed, run the relevant lint/check target; for Swift/Python-only changes run `uvx ruff check scripts/`.
5. Evaluate whether this fix or feature has an **observable UI / visual change** (`visual_change: true | false`):
   - **Non-visual changes (`visual_change: false`)** (pure backend, networking, SSH transport, scheduler/prefetch, cache, CLI, concurrency, protocol, build/script, or refactor with zero visible UI change):
     - **DO NOT launch the Simulator just to take token screenshots and DO NOT fabricate before/after visual comparisons.**
     - Verify via real non-visual checks (build, targeted runtime/daemon/log/`PerfTrace`/CLI evidence) in `checks` and `details_markdown`.
     - Set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}} explaining why no screenshot is needed and how it was verified instead>"`, `"screenshots": []`, and `"screenshot_pairs": []`.
   - **Visual / UI changes (`visual_change: true`)**:
     - Build, install, and launch on ONLY the assigned simulator (`DERIVED` is dedicated to this simulator slot; `COMPILATION_CACHE_CAS_PATH` inside `BUILD_FLAGS` is safely shared across worktrees):
       `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`
     - Verify the fix or feature end to end on simulator `{{SIMULATOR_UDID}}` using `scripts/sim-driver.py` (and `scripts/isolated-herdr-backend.py` when backend connectivity is involved).
     - NEVER delete or overwrite existing `before-*.png` or `repro-*.png` bug reproduction screenshots in `{{RUN_DIR}}/`.
     - Only capture screenshots that genuinely demonstrate the visual behavior or fix, named `after-1.png`, `after-2.png`, ... into `{{RUN_DIR}}/` via:
       `xcrun simctl io {{SIMULATOR_UDID}} screenshot {{RUN_DIR}}/after-1.png`
     - Tag every post-fix screenshot check with `"phase": "after"` in `checks` and list current-run filenames in `"screenshots"`.
     - **Explicit 1:1 Same-Screen Pairing**: Populate `"screenshot_pairs": [{ "before": "before-1.png", "after": "after-1.png", "label": "<short description in {{REPORT_LANGUAGE}}>" }]` ONLY for genuine 1:1 same-screen, same-state pairs. NEVER pair an unrelated lobby/setup screen (such as an Agents list) with a Chat/detail screen; leave unrelated single screenshots out of `screenshot_pairs` (keep them in `screenshots` / `checks` only).
6. Commit all changes cleanly locally on `{{BRANCH_NAME}}` using Conventional Commits (imperative, lowercase subject under 72 characters; NO AI attribution trailers).
   - NEVER push to GitHub.
   - NEVER run `gh pr create` or post comments to GitHub.

## Output Contract

Write all human-facing explanation fields (`summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`) in `{{REPORT_LANGUAGE}}`.
Write `pr_title` and `pr_body` in clean, concise English ready for GitHub:
- `pr_title`: Conventional Commit style under 72 characters (e.g. `fix(chat): read OpenCode 2.4.3 assistant parts from session_part`).
- `pr_body`: Start with `Closes #<Issue Number>` ONLY when `Issue Number` is greater than `0` (NEVER write `Closes #0`), followed by a concise summary of the change and verification performed (no AI attribution).
Decision Card rules:
- `decision_card.problem_solved`: 1-2 crisp sentences in plain user-facing language explaining the bug or missing capability BEFORE this fix. NEVER lead with agent mechanics.
- `decision_card.solution_summary`: 1-2 crisp sentences in plain language explaining what changed and the observable user-facing result AFTER.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}` with this exact JSON schema:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "issue_fix",
  "engine": "{{ENGINE}}",
  "status": "fix_ready_for_pr",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "pr_title": "fix(scope): concise conventional commit title",
  "pr_body": "{{PR_BODY_CLOSES_PREFIX}}## Summary\n- ...\n\n## Verification\n- ...",
  "fixes_applied_by_agent": ["Brief summary of changes committed on branch"],
  "checks": [
    { "name": "make check-invariants", "passed": true },
    { "name": "End-to-end Simulator verification", "passed": true, "screenshot": "after-1.png", "phase": "after", "notes": "Verified cleanly" }
  ],
  "needs_physical_device": false,
  "visual_change": true,
  "visual_skip_reason": "",
  "screenshots": ["after-1.png"],
  "screenshot_pairs": [],
  "summary": "Concise 1-2 sentence outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user problem before this fix",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the fix and user-visible result after",
    "problem_and_impact": "Plain-language explanation in {{REPORT_LANGUAGE}} of what problem this solves and the before/after impact",
    "scope_summary": "Brief scope summary in {{REPORT_LANGUAGE}}",
    "files_changed": ["Sources/Example.swift"],
    "verified_highlights": ["Key checks and user flows verified in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Explicit blind spots or physical-device gaps in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Non-blocking observations or risks in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "Implementation details, verification steps, and caveats",
  "draft_github_comment": ""
}
```

Valid `status` values: `"fix_ready_for_pr"`, `"needs_device"`, `"failed"`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT push to GitHub, do NOT create a PR, and do NOT post comments directly.
