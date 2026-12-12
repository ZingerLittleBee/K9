# K9 Failing GitHub CI Fix Task

You are fixing failing GitHub CI check(s) on Pull Request #{{NUMBER}} for `{{REPO}}` inside its isolated worktree.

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

{{PROJECT_CONTEXT}}
## Merge Conflicts with {{BASE_REF}}

{{MERGE_CONFLICT_SUMMARY}}

## Failing GitHub CI Checks & Logs

{{FAILED_CI_SUMMARY}}

## Prior Findings & Applied Fixes

{{PRIOR_FINDINGS}}

## Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `15` (analyzing failing CI logs), `45` (fixing root cause & rerunning failing CI command), `80` (verifying checks & simulator build), `95` (committing locally & writing result.json).

## Workflow

1. Work cleanly inside `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`, preserving all existing commits on this branch.
2. **If `Merge Conflicts with {{BASE_REF}}` above indicates conflicts**, resolve them FIRST before debugging CI:
   - Run `git fetch origin {{BASE_BRANCH}} && git merge {{BASE_REF}}`.
   - Resolve every conflicting file cleanly while preserving both the PR's intent and the latest changes from `{{BASE_REF}}` (follow `AGENTS.md`, write ZERO code comments, and run `make generate` if Swift source files or `project.yml` changed).
   - Ensure there are no remaining conflict markers before proceeding.
3. Read the failing GitHub CI job names and logs above carefully, and inspect the corresponding workflow step in `.github/workflows/` if needed so you reproduce the EXACT failing CI command locally on top of the updated branch.
4. Implement the minimal, clean fix for the failing CI check(s):
   - Follow `AGENTS.md` strictly (write ZERO code comments, regenerate `Heeler.xcodeproj` via `make generate` if Swift source files or `project.yml` changed).
   - Keep existing PR behavior and contributor intent intact.
5. Re-run the exact CI check(s) that failed locally (for example `swift test --package-path Packages/HeelerKit`, `make check-invariants`, `make check-test-membership`, `python3 scripts/check-localizations.py`, `npm --prefix plugin test`, `npm --prefix relay test`, etc.) until every failing check passes cleanly.
6. If app/UI code changed, also verify the Simulator build on `{{SIMULATOR_UDID}}` using shared cache:
   `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`
   - NEVER delete or overwrite existing `before-*.png`, `repro-*.png`, `after-*.png`, or `step-*.png` screenshots in `{{RUN_DIR}}/`.
   - If you capture fresh screenshots after UI edits, name them `after-ci-1.png`, `after-ci-2.png`, ... and tag their checks with `"phase": "after"`.
7. Commit your merge/CI fix locally on `{{BRANCH_NAME}}` using Conventional Commits (imperative, lowercase subject under 72 characters; NO AI attribution trailers).
   - NEVER push to GitHub, NEVER merge, and NEVER post comments directly. As soon as you write `{{RESULT_PATH}}`, K9 will automatically push your local commit(s) to the PR branch, refresh mergeability, monitor GitHub CI, and re-dispatch with fresh logs if another check fails.
   - Make sure you run the FULL failing test target locally (not just one filtered test) before committing so we avoid unnecessary extra CI rounds.

## Output Contract

Write all human-facing explanation fields (`summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`) in `{{REPORT_LANGUAGE}}`.
Keep `fixes_applied_by_agent` preserving all prior fixes and appending the new CI fix(es).
Keep `decision_card.problem_solved` focused on the user-facing problem this PR solves (NOT just CI mechanics), and explain both the PR effect and the CI fix cleanly in `decision_card.solution_summary` and `details_markdown`.
For `draft_github_comment`: leave it as `""` unless a short maintainer reply is genuinely needed.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}` with this exact JSON schema:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_qa",
  "engine": "{{ENGINE}}",
  "status": "took_over_and_fixed",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "fixes_applied_by_agent": ["Prior fixes...", "Fixed failing CI check ..."],
  "checks": [
    { "name": "Reproduced and fixed failing CI job", "passed": true, "notes": "Exact command passed locally" }
  ],
  "needs_physical_device": false,
  "summary": "Concise 1-2 sentence outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user problem this PR solves",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the PR fix and how the failing CI was resolved",
    "problem_and_impact": "Combined plain-language overview in {{REPORT_LANGUAGE}}",
    "scope_summary": "Brief scope summary in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Key CI checks and flows verified in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Explicit blind spots if any in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Short caveats if any in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "Root cause of failing CI, fix applied, and verification output",
  "draft_github_comment": ""
}
```

Valid `status` values: `"took_over_and_fixed"`, `"ready_to_merge"`, `"needs_device"`, `"failed"`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
