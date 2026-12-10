# K9 PR Verification & Takeover Task

You are verifying Pull Request #{{NUMBER}} for `{{REPO}}` in an isolated worktree.

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Dedicated Simulator UDID:** `{{SIMULATOR_UDID}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Shared SwiftPM Cache:** `{{SOURCE_PACKAGES_PATH}}`
- **Dedicated Simulator DerivedData:** `{{SIM_DERIVED_PATH}}`
- **Shared Device DerivedData (for maintainer `make install`):** `{{DEVICE_DERIVED_PATH}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

## PR Description

{{BODY}}

## Live Progress Reporting

Report progress to the K9 board at the start of every major step by running:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `10` (diff review), `35` (checks & simulator build), `65` (simulator UI verification & screenshots), `85` (takeover fixes & re-verification).

## Workflow

### Step 1: Diff Review, Value Assessment, and Build Safety Audit (Before Running Any Build)
1. Inspect the PR diff via `gh pr diff {{NUMBER}} --repo {{REPO}}` and `git diff origin/main...HEAD --stat`.
2. Evaluate whether the PR is valuable and aligned with `AGENTS.md` and Heeler's architecture.
   - If the PR is spam, off-scope, or low value, do NOT run builds. Write `status: "close_recommended"` with a polite `draft_github_comment` explaining why, and finish.
3. Audit any changes to executable build/script/dependency files (`Makefile`, `project.yml`, `Package.swift`, `scripts/**`, `.github/**`, `ci_scripts/**`).
   - If you find suspicious or malicious execution logic, do NOT build. Write `status: "security_blocked"` explaining the exact finding, and finish.

### Step 2: Deterministic Checks & Simulator Build
Run these checks in the worktree (skip any target that does not exist on an older PR base branch and record that note in `checks`):
- `make check-invariants`
- `make check-test-membership`
- `python3 scripts/check-localizations.py`
- Lint: run `make check-lint` when JS/TS files under `plugin/`, `relay/`, or `adhoc-host/` changed (install dependencies first if `node_modules` is missing in the worktree); for Swift/Python-only PRs without JS/TS changes, run `uvx ruff check scripts/` directly instead of failing on uninstalled JS dependencies.
- Build, install, and launch on ONLY the assigned simulator (`DERIVED` is dedicated to this simulator slot; `COMPILATION_CACHE_CAS_PATH` inside `BUILD_FLAGS` is safely shared across worktrees):
  `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`

### Step 3: End-to-End Simulator Acceptance & Screenshots
1. If `.agents/skills/verify-heeler/SKILL.md` exists in the worktree, read it and run `bash .agents/skills/verify-heeler/scripts/doctor.sh` first.
2. Derive a concrete user-flow verification checklist directly from the PR diff.
3. Exercise the affected flows on simulator `{{SIMULATOR_UDID}}` using `scripts/sim-driver.py` (and `scripts/isolated-herdr-backend.py` when backend connectivity is affected).
4. **Strict 1:1 Same-Screen Evidence Pairing**:
   - For bug-fix PRs with visible UI impact where pre-fix behavior can be observed, capture pre-fix evidence as `before-1.png` (`"phase": "before"`) on the EXACT target screen (NEVER name host-setup/onboarding/lobby screens `before-N.png`), and NEVER delete existing `before-*.png` / `repro-*.png` files.
   - Capture matching post-fix verification screenshots on the EXACT SAME screen/state as `after-1.png`, `after-2.png`, ... (`"phase": "after"`) via:
     `xcrun simctl io {{SIMULATOR_UDID}} screenshot {{RUN_DIR}}/after-1.png`
   - For non-visual / backend-only PRs where UI appearance does not change, skip forced before/after visual pairing and capture concrete functional proof in `checks`.
5. Inspect every screenshot and accessibility dump carefully for regressions, layout glitches, or crashes, and clean up temporary test hosts without deleting captured screenshot/log evidence.
6. Flag `needs_physical_device: true` if the PR touches hardware-only capabilities (external keyboards, haptics, background SSH keepalive, physical device networking).

### Step 4: Take Over and Fix (Do Not Bounce Back to Contributor)
If the PR is valuable and has build errors, failing invariants, missing localizations, missing `CHANGELOG.md` `[Unreleased]` entry, merge conflicts, comment slop / lint suppressions, or UI/behavior bugs:
1. Fix them directly in this worktree (keep code clean, ZERO code comments and ZERO lint/type suppressions, regenerate `Heeler.xcodeproj` via `make generate` if files or `project.yml` changed).
2. Commit your fix locally on this branch using Conventional Commits (preserve contributor credit; do NOT push or merge).
3. Re-run the affected Simulator flows and capture fresh verification screenshots until everything passes.
4. Set `status: "took_over_and_fixed"` and list every fix in `fixes_applied_by_agent`.

## Output Contract

Write all human-facing explanation fields (`summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`) in `{{REPORT_LANGUAGE}}`.
Decision Card rules:
- `decision_card.problem_solved`: 1-2 crisp sentences in plain user-facing language explaining the bug, pain point, or missing capability BEFORE this PR (read the PR description and linked issue context). NEVER lead with agent mechanics ("merged origin/main", "resolved CHANGELOG conflict", "ran 5 simulator checks").
- `decision_card.solution_summary`: 1-2 crisp sentences in plain language explaining what this PR changes and the observable user-facing result AFTER.
- Keep agent takeover steps in `fixes_applied_by_agent` and `details_markdown`, not in `problem_solved`.
For `draft_github_comment`: leave it as `""` unless a public reply is genuinely needed (e.g. closing a PR or briefly thanking a contributor after a takeover fix). When non-empty, write natural English in 1-2 short sentences max (under 35 words), sounding like a real busy maintainer, and NEVER list internal filenames, refactor details, or simulator/test checklists (example: `"Merged main and fixed a small conflict, looks good, thanks!"` or `"Thanks for the PR, but this is out of scope for Heeler so closing for now."`).

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}` with this exact JSON schema:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_qa",
  "engine": "{{ENGINE}}",
  "status": "ready_to_merge",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "make check-invariants", "passed": true },
    { "name": "Affected UI flow", "passed": true, "screenshot": "after-1.png", "phase": "after", "notes": "Verified cleanly" }
  ],
  "needs_physical_device": false,
  "summary": "Concise 1-2 sentence verdict in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user problem or bug before this PR (never agent chores)",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining what this PR changes and the user-visible result after",
    "problem_and_impact": "Plain-language explanation in {{REPORT_LANGUAGE}} of what problem this solves and the before/after impact",
    "scope_summary": "Brief scope summary in {{REPORT_LANGUAGE}}",
    "files_changed": ["Sources/Example.swift"],
    "verified_highlights": ["Key checks and user flows verified in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Explicit blind spots or physical-device gaps in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Non-blocking observations or risks in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "Detailed findings and verification notes",
  "draft_github_comment": ""
}
```

Valid `status` values: `"ready_to_merge"`, `"took_over_and_fixed"`, `"needs_device"`, `"close_recommended"`, `"security_blocked"`, `"failed"`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
