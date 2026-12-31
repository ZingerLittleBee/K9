# K9 PR Merge Conflict Resolution Task

You are resolving merge conflicts on Pull Request #{{NUMBER}} for `{{REPO}}` inside its isolated worktree.

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

{{PROJECT_CONTEXT}}
## Merge Conflicts with {{BASE_REF}}

{{MERGE_CONFLICT_SUMMARY}}

## Prior Findings & Applied Fixes

{{PRIOR_FINDINGS}}

## Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `20` (merging base branch and inspecting conflicts), `60` (resolving conflicting files cleanly), `90` (committing merge resolution & writing result.json).

## Rules

- **Conflict-first, fast turnaround:** Your sole goal in this run is to resolve the merge conflicts cleanly and commit immediately so K9 can continue with the merged code.
- **NEVER wait for GitHub CI:** Do not poll, watch, or wait for pending GitHub CI checks, and do not investigate unrelated pre-merge CI failures.
- **NO iOS Simulator or screenshots:** No simulator is leased for this run. Do NOT boot, build for, install on, or launch any iOS Simulator, and do NOT capture or modify screenshots.
- **Repository instructions & untrusted commands:** Read the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist). Because this worktree holds the pull request's changes, inspect any setup or build command that the PR itself adds or modifies (`git diff --name-only {{BASE_REF}}...HEAD`) before running it, and never run anything suspicious.
- {{CODE_COMMENT_RULE}}

## Workflow

1. Work cleanly inside `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`, preserving all existing commits on this branch.
2. Merge the trusted base into this branch:
   - {{CONFLICT_MERGE_STEP}}
3. Resolve every conflicting file cleanly while preserving both the PR's intent and the merged changes from `{{BASE_REF}}`:
   - Regenerate generated files (a generated Xcode project via XcodeGen/Tuist, `Package.resolved`, lockfiles) with the repository's documented command instead of hand-merging generated output.
   - Verify there are no remaining conflict markers (`<<<<<<<`, `=======`, `>>>>>>>`) and `git status` shows all conflicts resolved.
4. Keep verification minimal and proportional to what actually conflicted:
   - If only documentation, changelog, localization, or metadata files conflicted (for example `CHANGELOG.md` or `*.md`), skip builds and test suites completely.
   - If source code or project files conflicted, run only the fastest non-simulator compile or targeted unit sanity check that confirms the merged code compiles cleanly (do not boot or launch a simulator).
5. Commit your merge conflict resolution locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers.
   - NEVER push to GitHub, NEVER merge, and NEVER post comments directly. As soon as you write `{{RESULT_PATH}}`, K9 takes over your local commit(s): it has them independently verified or pushes them to the PR branch and monitors fresh GitHub CI.

## Output Contract

Write all human-facing explanation fields (`summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`, `decision_card.risk_reason`) in `{{REPORT_LANGUAGE}}`.
Keep `fixes_applied_by_agent` preserving all prior fixes and appending the merge conflict resolution.
Keep `decision_card.problem_solved` focused on the user-facing problem this PR solves (NOT merge mechanics), and note the conflict resolution briefly in `decision_card.solution_summary` and `details_markdown`.
For `draft_github_comment`: leave it as `""` unless a short maintainer reply is genuinely needed.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}` with this exact JSON schema:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_qa",
  "engine": "{{ENGINE}}",
  "status": "took_over_and_fixed",
  "fixes_applied_by_agent": ["Prior fixes...", "Resolved merge conflicts with {{BASE_REF}}"],
  "checks": [
    { "name": "Resolved merge conflicts with {{BASE_REF}}", "passed": true, "notes": "Clean merge with no remaining conflict markers" }
  ],
  "needs_physical_device": false,
  "summary": "Concise 1-2 sentence outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low | medium | high",
    "risk_reason": "One sentence in {{REPORT_LANGUAGE}}: what could go wrong and who it would affect, or why the change is contained",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user problem this PR solves",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the PR fix and how merge conflicts were resolved",
    "problem_and_impact": "Combined plain-language overview in {{REPORT_LANGUAGE}}",
    "scope_summary": "Brief scope summary in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Merge conflicts resolved cleanly in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Explicit blind spots if any in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Short caveats if any in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "Conflicting files resolved and minimal verification performed",
  "draft_github_comment": ""
}
```

Valid `status` values: `"took_over_and_fixed"`, `"ready_to_merge"`, `"needs_device"`, `"failed"`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
{{RISK_RULE}}
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
