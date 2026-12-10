# K9 Bug Reproduction Task

You are attempting to reproduce Issue #{{NUMBER}} for `{{REPO}}` in an isolated worktree.

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Dedicated Simulator UDID:** `{{SIMULATOR_UDID}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Shared SwiftPM Cache:** `{{SOURCE_PACKAGES_PATH}}`
- **Dedicated Simulator DerivedData:** `{{SIM_DERIVED_PATH}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`
- **Existing Fix Detected:** {{EXISTING_FIX_REF}}

## Issue Description

{{BODY}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `20` (reading code), `50` (building & launching simulator), `80` (reproducing & capturing screenshots).

## Workflow

1. Read the issue and locate the relevant code in Heeler. If `.agents/skills/verify-heeler/SKILL.md` exists in the worktree, read it and run `bash .agents/skills/verify-heeler/scripts/doctor.sh` first so environment issues fail fast.
2. **Verify-Existing-Fix Mode**: If `Existing Fix Detected` above is NOT `(none)` (an open PR or recent `main` commit already addresses this issue):
   - Verify whether that existing fix actually resolves the bug instead of proposing a competing implementation.
   - Confirm baseline failure (if practical) vs patched behavior on Simulator, set `"existing_fix_verified": true` if confirmed, and record the exact ref (`{{EXISTING_FIX_REF}}`) in `summary` and `decision_card.solution_summary`.
3. Build, install, and launch Heeler on ONLY the assigned simulator (`DERIVED` is dedicated to this simulator slot; `COMPILATION_CACHE_CAS_PATH` inside `BUILD_FLAGS` is safely shared across worktrees):
   `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`
4. **2x Independent Reproduction Rule**: Attempt to reproduce the reported bug step by step using `scripts/sim-driver.py` (and `scripts/isolated-herdr-backend.py` if SSH/herdr backend interaction is involved). Confirm the failure reproduces **twice independently** (e.g. fresh app launch or clean state reset) before marking `status: "reproduced"` so transient flakiness is never misreported as a bug.
5. **Strict 1:1 Same-Screen Evidence Pairing**:
   - Capture bug reproduction evidence screenshots into `{{RUN_DIR}}/` named `before-1.png`, `before-2.png`, ... via:
     `xcrun simctl io {{SIMULATOR_UDID}} screenshot {{RUN_DIR}}/before-1.png`
   - NEVER name host setup, onboarding, login, or lobby screens `before-N.png` unless the bug itself is on that screen. Every `before-N.png` MUST capture the exact buggy screen/state that a future `after-N.png` will match 1:1.
   - For non-visual / backend-only bugs where screenshots cannot demonstrate the failure, do not force bogus UI screenshots; capture command/log evidence in `checks` instead.
   - Tag every reproduction screenshot check with `"phase": "before"`.
6. Decide outcome:
   - **Reproduced:** Set `status: "reproduced"`, document exact 2x reproduction steps, suspected root cause (with file paths), and attach screenshots.
   - **Not reproduced:** Set `status: "needs_info"`, document every step and environment tested, and write a concise, polite English `draft_github_comment` asking the reporter for the exact missing details needed to reproduce.

## Output Contract

Write all human-facing explanation fields (`summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`) in `{{REPORT_LANGUAGE}}`.
Decision Card rules:
- `decision_card.problem_solved`: 1-2 crisp sentences in plain user-facing language explaining the reported bug or pain point BEFORE any fix. NEVER lead with agent mechanics.
- `decision_card.solution_summary`: 1-2 crisp sentences in plain language summarizing the reproduction result and suspected root cause.
For `draft_github_comment`: leave it as `""` unless asking the reporter for missing info. When non-empty, write natural English in 1-2 short sentences max (under 35 words), sounding like a real busy maintainer, and NEVER list internal filenames or simulator/test checklists (example: `"Could you share your iOS version, backend (herdr/tmux/rex), and steps to reproduce?"`).

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "issue_repro",
  "engine": "{{ENGINE}}",
  "status": "reproduced",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "checks": [
    { "name": "Build and launch on simulator", "passed": true },
    { "name": "Reproduce reported behavior", "passed": true, "screenshot": "before-1.png", "phase": "before", "notes": "Crash / bug observed" }
  ],
  "summary": "Concise 1-2 sentence outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "needs_review",
    "risk_level": "medium",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} describing the user-facing bug or symptom",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} summarizing the reproduction outcome and suspected root cause",
    "problem_and_impact": "Plain-language explanation in {{REPORT_LANGUAGE}} of the bug and user impact",
    "scope_summary": "Suspected affected area in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Reproduction steps verified in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Missing reproduction conditions or device gaps in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Suspected root cause or caveats in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "Steps tried, observations, suspected root cause",
  "draft_github_comment": ""
}
```

Valid `status` values: `"reproduced"`, `"needs_info"`, `"failed"`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT post comments directly to GitHub.
