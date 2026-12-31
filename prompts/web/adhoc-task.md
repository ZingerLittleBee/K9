# K9 Ad-Hoc Task

You have been dispatched by K9 to complete a standalone task or investigation in `{{REPO}}` (no GitHub issue is attached).

- **Task ID:** {{TASK_ID}}
- **Title:** {{TITLE}}
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Worktree:** `{{WORKTREE_PATH}}`
- **Leased Preview Port:** `{{PREVIEW_PORT}}`
- **Preview URL:** `{{PREVIEW_URL}}`
- **Preview Command:** `{{PREVIEW_COMMAND}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** {{REPORT_LANGUAGE}}

{{PROJECT_CONTEXT}}
## Task Instructions

{{INSTRUCTIONS}}

## Existing Screenshot Evidence

Before-state screenshots and before/after pairs that earlier runs of this task recorded, with paths relative to `{{RUN_DIR}}`.

{{SCREENSHOT_CONTEXT}}

## Live Progress Reporting

Report progress at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`

## Preview Server & Browser Verification

Apply this section only when the task needs the running app.

- **Leased port:** K9 leased port `{{PREVIEW_PORT}}` to this task alone, and the maintainer watches `{{PREVIEW_URL}}` live inside K9 while you work. Serve the app under test on port `{{PREVIEW_PORT}}` and nowhere else. Other K9 tasks serve their apps on other ports of this Mac at the same time: never use, restart, or stop a server on another port.
- **Preview command set (`Preview Command` above is not `(none)`):** start or restart the preview with `k9 preview start {{TASK_ID}}`. K9 runs that command in this task's worktree on port `{{PREVIEW_PORT}}` (with `PORT={{PREVIEW_PORT}}` in the environment), waits until the port answers, and prints the URL; on failure it exits non-zero and prints the last lines of the preview log. Do not run the command yourself. Restart the preview the same way after switching branches, installing dependencies, or changing config the dev server reads at startup; a preview left running by an earlier run of this task serves stale code until you do. `k9 preview status {{TASK_ID}}` prints its state and log path. K9 keeps the preview running after the run so the maintainer can review it: do not stop it. Only when a tool must start its own server on this port (for example an e2e setup that cannot reuse a running server), run `k9 preview stop {{TASK_ID}}` first and `k9 preview start {{TASK_ID}}` again once the tool is done.
- **No preview command (`Preview Command` above is `(none)`):** start the repository's own dev or preview server yourself in the background, bound to port `{{PREVIEW_PORT}}` through the command's port flag or the `PORT` environment variable, as the repository documents. Wait until `{{PREVIEW_URL}}` answers, keep its output in a log you can read, and stop it before you finish.
- **Dependencies:** install them only with the package manager and lockfile the repository already uses, then restart the preview.
- **Verification playbook:** if the repository ships a verification playbook or skill (for example under `.agents/skills/` or `.claude/skills/`, or one its instructions point to), read it and follow it, including any pre-flight check it defines, before starting the preview.
- **Browser tooling, in this order:** (1) the repository's own browser tooling: a Playwright or Cypress setup, a documented e2e or screenshot script, or the playbook above, pointed at `{{PREVIEW_URL}}` (for example through its base URL setting); (2) a browser automation CLI already installed on this Mac, for example `playwright` from the repository's `node_modules/.bin` (`--channel chrome` uses the installed Google Chrome) or `agent-browser` on `PATH`; (3) Google Chrome headless, for static captures only: `"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --window-size=1280,800 --screenshot=<path> <url>`. Do not install global tools or download browsers. If no usable browser is available, say so in `checks` notes and `decision_card.unverified_gaps` instead of claiming visual verification.
- **Drive and observe:** reach the affected page through its URL path on `{{PREVIEW_URL}}` and drive the real interactions. Use a fixed 1280x800 desktop viewport unless the task is about another size, and add a 390px-wide capture only when the task concerns responsive layout. Check the browser console on every affected page and record its errors in the check's `notes` (say so when your tool cannot read the console), and read the dev server's log for server errors. Inspect every capture yourself.
- **Clean up:** use free ports and task-specific temporary directories for any other service you need (an API, a database), stop every process you started (browser sessions, test runners, other local servers) but leave the K9-managed preview running, and keep all captured evidence in `{{RUN_DIR}}/`.

## Working Rules

1. Perform all file edits and git operations inside `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`.
2. Focus directly on the task instructions above. For build, test, and style commands, follow the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist, and any verification playbook they point to); do not guess a toolchain. Do NOT start the preview or open a browser unless the task needs the running app or a visual check.
3. When the task needs the running app, serve it and drive it only as described in "Preview Server & Browser Verification" above. Save screenshots into `{{RUN_DIR}}/` as `<name>.png`, list them in `screenshots`, and set `"visual_change": true`; otherwise keep `"visual_change": false` with a one-sentence `visual_skip_reason` and never take token screenshots. Keep setup, navigation, and scratch captures under `/tmp`, and use the same viewport size, color scheme, and browser locale for every before and after shot.
   - When your code change alters an existing page and `Existing Screenshot Evidence` above has no before shot of it, capture that page before you edit any code as `before-N.png` (continue the numbering after the existing `before-*.png`) with a `checks` entry `"phase": "before"`; when `{{WORKTREE_PATH}}` already has changes, serve `{{BASE_REF}}` from a scratch worktree instead (`git -C {{WORKTREE_PATH}} worktree add --detach <tmpdir> {{BASE_REF}}`, served on port `{{PREVIEW_PORT}}` while the preview is stopped, and removed afterwards with `git -C {{WORKTREE_PATH}} worktree remove --force <tmpdir>`). Shoot the result on the same page and flow as `after-N.png` (`"phase": "after"`), and add one `{ "before": "<before shot>", "after": "after-N.png", "label": "<short description in {{REPORT_LANGUAGE}}>" }` entry to `screenshot_pairs` for every after shot that has a before shot of the same page and flow (write a listed shot's path exactly as listed). A brand-new page has no before state: set `"baseline_skip_reason"` to one sentence in `{{REPORT_LANGUAGE}}` instead.
4. If the task calls for code changes:
   - Implement the changes cleanly. {{CODE_COMMENT_RULE}}
   - Verify the affected behavior with relevant checks or commands.
   - Commit your changes locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers.
   - Do NOT push to the remote and do NOT open a Pull Request or Merge Request unless the task instructions explicitly ask you to.
5. If the task is an investigation, diagnosis, profiling, or audit that does not require code changes:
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
  "visual_change": false,
  "visual_skip_reason": "Ad-hoc non-visual task or investigation",
  "screenshots": [],
  "screenshot_pairs": [],
  "baseline_skip_reason": "",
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
`baseline_skip_reason` is optional: leave it `""` unless you skipped the before shot of a brand-new page.
Valid `status` values: `"fix_ready_for_pr"`, `"needs_review"`, `"failed"`.
