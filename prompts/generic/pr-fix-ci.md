# K9 Failing GitHub CI Fix Task

You are fixing failing GitHub CI check(s) on Pull Request #{{NUMBER}} for `{{REPO}}` inside its isolated worktree.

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

## Failing GitHub CI Checks & Logs

{{FAILED_CI_SUMMARY}}

## Prior Findings & Applied Fixes

{{PRIOR_FINDINGS}}

## Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `15` (analyzing failing CI logs), `45` (fixing root cause & rerunning the failing CI command), `80` (verifying the remaining checks), `95` (committing locally & writing result.json).

## Workflow

1. Work cleanly inside `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`, preserving all existing commits on this branch.
2. **If `Merge Conflicts with {{BASE_REF}}` above indicates conflicts**, resolve them FIRST before debugging CI and NEVER wait for pending GitHub CI checks:
   - {{CONFLICT_MERGE_STEP}}
   - Resolve every conflicting file cleanly while preserving both the PR's intent and the changes you merged. Follow the repository's own instructions, and regenerate generated files or lockfiles with the repository's documented command instead of merging them by hand. {{CODE_COMMENT_RULE}}
   - Ensure there are no remaining conflict markers before proceeding.
   - If no failing GitHub CI checks are listed above (for example, CI is still pending or has not run), do NOT wait for GitHub CI: run minimal local checks only if code files conflicted, then commit and write `{{RESULT_PATH}}` immediately so K9 pushes and triggers fresh CI.
3. **If failing GitHub CI checks are listed above**, read the failing job names and logs carefully, and inspect the corresponding workflow step in `.github/workflows/` if needed so you reproduce the EXACT failing CI command locally on top of the updated branch.
   - **If check-run annotations or logs indicate an infrastructure, runner acquisition, cancellation, or transient platform failure** (for example: runner not acquired, runner shutdown or lost communication, concurrency cancellation, or billing/quota failure) and local verification passes with no reproduced code or test failure: if you resolved a merge conflict in step 2, commit that conflict fix normally; otherwise do **NOT** edit code and do **NOT** create dummy commits. Exit cleanly by writing `{{RESULT_PATH}}` with `status: "failed"` and `decision_card.verdict: "needs_review"` (do **NOT** use `"took_over_and_fixed"` or `"ready_to_merge"` when no fix was made), preserve only prior entries in `fixes_applied_by_agent`, keep `decision_card.files_changed` as `[]`, record the local verification in `checks`, note the unverified GitHub CI run in `decision_card.unverified_gaps`, and explain the exact infrastructure failure in `summary` and `details_markdown` so it can be re-run on GitHub.
4. Implement the minimal, clean fix for any failing CI check(s):
   - Follow the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist) strictly. {{CODE_COMMENT_RULE}}
   - Keep existing PR behavior and contributor intent intact.
5. Re-run the exact CI check(s) that failed locally (when failing checks were reported), with the same command the workflow step runs, until every failing check passes cleanly. A check that cannot run locally (missing service, secret, or platform) is not a pass: say so in `checks` and list it in `decision_card.unverified_gaps`.
6. If the fix changes runtime behavior and not only CI or test code, verify that behavior for real as well (a targeted test run, a script or CLI call, or a request against a locally started service).
7. Commit your merge/CI fix locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers.
   - NEVER push to GitHub, NEVER merge, and NEVER post comments directly. As soon as you write `{{RESULT_PATH}}`, K9 will automatically push your local commit(s) to the PR branch, refresh mergeability, monitor GitHub CI, and re-dispatch with fresh logs if another check fails.
   - Make sure you run the FULL failing test target locally (not just one filtered test) before committing so we avoid unnecessary extra CI rounds.

## Output Contract

Write all human-facing explanation fields (`summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`, `decision_card.risk_reason`) in `{{REPORT_LANGUAGE}}`.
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
  "fixes_applied_by_agent": ["Prior fixes...", "Fixed failing CI check ..."],
  "checks": [
    { "name": "Reproduced and fixed failing CI job", "passed": true, "notes": "Exact command passed locally" }
  ],
  "summary": "Concise 1-2 sentence outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low | medium | high",
    "risk_reason": "One sentence in {{REPORT_LANGUAGE}}: what could go wrong and who it would affect, or why the change is contained",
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

Valid `status` values: `"took_over_and_fixed"`, `"ready_to_merge"`, `"failed"`.
Valid `decision_card.verdict` values: `"merge"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
{{RISK_RULE}}
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
