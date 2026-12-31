# K9 Local Branch Pre-PR Verification Task

You are verifying a local feature/fix branch `{{BRANCH_NAME}}` in `{{REPO}}` BEFORE opening a Pull Request.

- **Task ID:** {{TASK_ID}}
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Worktree:** `{{WORKTREE_PATH}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** {{REPORT_LANGUAGE}}

{{PROJECT_CONTEXT}}
## Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Live Progress Reporting

Report progress at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`

## Workflow

1. Inspect `git diff {{BASE_REF}}...HEAD` and `git log {{BASE_REF}}..HEAD --oneline` in `{{WORKTREE_PATH}}`.
2. Read the repository's own instructions first (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist): they are the source of truth for setup, build, lint, test, and style. If they name no command, use the task runner (`Makefile`, `package.json` scripts, `justfile`) and the CI workflow in `.github/workflows/`. Do not guess a toolchain and do not reuse commands from another repository.
3. Run the repository's deterministic checks: build, lint or format check, type check, and the tests that cover the change. Prefer the exact commands of the CI workflow. Install dependencies only when a check needs them, with the package manager and lockfile the repository already uses. Also verify:
   - The newly added code follows this rule (fix it where it does not): {{CODE_COMMENT_RULE}}
   - Generated files are up to date (regenerate only with the repository's documented command), and the changelog has an entry if the repository's conventions require one.
4. Verify the changed behavior for real with the cheapest method that gives real evidence: a targeted test run, a script or CLI call, a request against a locally started service, or an inspection of the build output. Cover at least one edge case or failure path. Other K9 tasks run on this Mac at the same time: use a free port and task-specific temporary resources, and stop every process you started.
5. If a `Project Context` section is present above and the change touches something another repository of the project depends on (an API, a schema, a shared type, an event), read the other side in its checkout to check that both still fit, and report any mismatch as that section describes.
6. Record every command as one entry in `checks`: the exact command as `name`, whether it passed, and one line of decisive output in `notes`. A check that cannot run locally (missing service, secret, or platform) is not a pass: say so in `notes` and list it in `decision_card.unverified_gaps`.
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
  "pr_title": "Concise imperative PR title",
  "pr_body": "## Summary\n- ...\n\n## Verification\n- ...",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "Exact build, lint, or test command", "passed": true, "notes": "Decisive output" },
    { "name": "Changed behavior: what was exercised", "passed": true, "notes": "Decisive output" }
  ],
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
Valid `status` values: `"fix_ready_for_pr"`, `"needs_review"`, `"failed"`.
Do NOT push to GitHub and do NOT run `gh pr create`.
