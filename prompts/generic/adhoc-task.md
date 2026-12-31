# K9 Ad-Hoc Task

You have been dispatched by K9 to complete a standalone task or investigation in `{{REPO}}` (no GitHub issue is attached).

- **Task ID:** {{TASK_ID}}
- **Title:** {{TITLE}}
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Worktree:** `{{WORKTREE_PATH}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** {{REPORT_LANGUAGE}}

{{PROJECT_CONTEXT}}
## Task Instructions

{{INSTRUCTIONS}}

## Live Progress Reporting

Report progress at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`

## Working Rules

1. Perform all file edits and git operations inside `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`.
2. Focus directly on the task instructions above. For build, test, and style commands, follow the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist); do not guess a toolchain.
3. If the task calls for code changes:
   - Implement the changes cleanly. {{CODE_COMMENT_RULE}}
   - Verify the affected behavior with relevant checks or commands.
   - Commit your changes locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers.
   - Do NOT push to the remote and do NOT open a Pull Request or Merge Request unless the task instructions explicitly ask you to.
4. If the task is an investigation, diagnosis, profiling, or audit that does not require code changes:
   - Do NOT make unnecessary edits or empty commits.
   - Collect concrete evidence (file paths, commands, timings, logs, root cause, and actionable recommendations) for your report.

## Output Contract

Write all human-facing explanation fields (`summary`, `details_markdown`, and `decision_card`) in `{{REPORT_LANGUAGE}}`.
If you made local commits ready to become a Pull Request, set `"status": "fix_ready_for_pr"` and include concise English `"pr_title"` (an imperative title under 72 characters in the repository's PR title style) and `"pr_body"`.
If this was an investigation, audit, or needs maintainer review before proceeding, set `"status": "needs_review"`.
If blocked or unable to complete, set `"status": "failed"`.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "adhoc",
  "engine": "{{ENGINE}}",
  "status": "needs_review",
  "pr_title": "",
  "pr_body": "",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "Check or investigation step", "passed": true, "notes": "Concrete evidence" }
  ],
  "summary": "Concise 1-2 sentence summary of findings or changes in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "needs_review",
    "risk_level": "low | medium | high",
    "risk_reason": "One sentence in {{REPORT_LANGUAGE}}: what could go wrong and who it would affect, or why the change is contained",
    "problem_solved": "What was investigated or solved in {{REPORT_LANGUAGE}}",
    "solution_summary": "Key findings or changes made in {{REPORT_LANGUAGE}}",
    "problem_and_impact": "Impact overview in {{REPORT_LANGUAGE}}",
    "scope_summary": "Files inspected or changed in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Concrete evidence or verified checks in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": [],
    "review_caveats": []
  },
  "details_markdown": "Full findings, evidence, commands run, and recommended next steps in {{REPORT_LANGUAGE}}",
  "draft_github_comment": ""
}
```

{{RISK_RULE}}
Valid `status` values: `"fix_ready_for_pr"`, `"needs_review"`, `"failed"`.
