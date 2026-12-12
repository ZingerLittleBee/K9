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
- **Shared Device DerivedData:** `{{DEVICE_DERIVED_PATH}}`
- **Report Language:** {{REPORT_LANGUAGE}}

{{PROJECT_CONTEXT}}
## Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Live Progress Reporting

Report progress at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`

## Workflow

1. Inspect `git diff {{BASE_REF}}...HEAD` and `git log {{BASE_REF}}..HEAD --oneline` in `{{WORKTREE_PATH}}`.
2. If `.agents/skills/verify-heeler/SKILL.md` exists, read it and run `bash .agents/skills/verify-heeler/scripts/doctor.sh`.
3. Run deterministic checks:
   - `make check-invariants`
   - `make check-test-membership`
   - `python3 scripts/check-localizations.py`
   - Lint checks relevant to changed files (`uvx ruff check scripts/` or `make check-lint`).
   - Verify ZERO newly added code comments (`//`, `/* */`, doc comments, TODOs) and ZERO lint/type suppressions.
   - Verify `Heeler.xcodeproj` is up to date (`make generate` if needed) and `CHANGELOG.md` `[Unreleased]` has an entry if user-visible.
4. Evaluate whether this branch has an **observable UI / visual change** (`visual_change: true | false`):
   - **Non-visual changes (`visual_change: false`)** (pure backend, networking, SSH transport, scheduler/prefetch, cache, CLI, concurrency, protocol, build/script, or refactor with zero visible UI change):
     - **DO NOT launch the Simulator just to take token screenshots and DO NOT fabricate before/after visual comparisons.**
     - Verify via real non-visual checks (build, targeted runtime/daemon/log/`PerfTrace`/CLI evidence) in `checks` and `details_markdown`.
     - Set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}} explaining why no screenshot is needed and how it was verified instead>"`, `"screenshots": []`, and `"screenshot_pairs": []`.
   - **Visual / UI changes (`visual_change: true`)**:
     - Build, install, and launch on ONLY simulator `{{SIMULATOR_UDID}}`:
       `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`
     - Exercise the affected user flows end to end via `scripts/sim-driver.py` and capture only screenshots that genuinely demonstrate the visual behavior or fix (`after-1.png`, `after-2.png`, ...) into `{{RUN_DIR}}/`.
     - Never save unrelated lobby/setup screens as `before-N.png`. Populate `"screenshot_pairs": [{ "before": "before-1.png", "after": "after-1.png", "label": "<short description in {{REPORT_LANGUAGE}}>" }]` ONLY for genuine 1:1 same-screen, same-state pairs, and keep unpaired shots in `"screenshots"` / `checks` only.
5. If you fix any check failures or bugs, commit them cleanly locally on `{{BRANCH_NAME}}` using Conventional Commits (NO AI attribution trailers). NEVER push to GitHub and NEVER open a PR directly.

## Output Contract

Write human-facing explanation fields in `{{REPORT_LANGUAGE}}`, and write `pr_title` and `pr_body` in clean, concise English ready for GitHub PR creation.
When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "local_qa",
  "engine": "{{ENGINE}}",
  "status": "fix_ready_for_pr",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "pr_title": "feat(scope): concise conventional commit title",
  "pr_body": "## Summary\n- ...\n\n## Verification\n- ...",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "make check-invariants", "passed": true },
    { "name": "Simulator end-to-end verification", "passed": true, "screenshot": "after-1.png", "phase": "after", "notes": "Verified cleanly" }
  ],
  "needs_physical_device": false,
  "visual_change": true,
  "visual_skip_reason": "",
  "screenshots": ["after-1.png"],
  "screenshot_pairs": [],
  "summary": "Concise 1-2 sentence Pre-PR verification verdict in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low",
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

Valid `status` values: `"fix_ready_for_pr"`, `"needs_device"`, `"needs_review"`, `"failed"`.
Do NOT push to GitHub and do NOT run `gh pr create`.
