# K9 Maintainer Follow-Up Task

You are continuing work on {{TARGET_LABEL}} (`{{TASK_ID}}`) for `{{REPO}}` based on follow-up feedback and any attached images from the maintainer.

- **Target:** {{TARGET_LABEL}}
- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

{{PROJECT_CONTEXT}}
## Attached Images (Inspect Every One First)

{{ATTACHED_SCREENSHOTS}}

## Maintainer Follow-Up Message

{{FOLLOWUP_MESSAGE}}

## Prior Findings & Context

{{PRIOR_FINDINGS}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `15` (inspecting attached images & code), `50` (applying requested changes & checks), `80` (verifying the changed behavior), `95` (writing updated result.json).

## Workflow

1. **Inspect EVERY attached image first:** Read/view every absolute image path listed under "Attached Images" above (maintainer-attached images are under `{{RUN_DIR}}/attachments/`) before answering or modifying any code.
2. **Read the maintainer's message and prior findings carefully** so you understand the exact question or requested fix in full context.
3. **Decide and execute cleanly:**
   - **If the maintainer asks for code or behavior changes:**
     1. Implement the requested changes cleanly in `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`. Follow the repository's own instructions in `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md` or `README.md`, and regenerate generated files only with the repository's documented command. {{CODE_COMMENT_RULE}}
     2. Run the repository's deterministic checks: build, lint or format check, type check, and the tests that cover the change. Prefer the exact commands of the CI workflow. Install dependencies only when a check needs them, with the package manager and lockfile the repository already uses.
     3. Verify the changed behavior for real with the cheapest method that gives real evidence: a targeted test run, a script or CLI call, a request against a locally started service, or an inspection of the build output. Cover at least one edge case or failure path. Other K9 tasks run on this Mac at the same time: use a free port and task-specific temporary resources, and stop every process you started.
     4. Record every command as one entry in `checks`: the exact command as `name`, whether it passed, and one line of decisive output in `notes`. A check that cannot run locally (missing service, secret, or platform) is not a pass: say so in `notes` and list it in `decision_card.unverified_gaps`.
     5. Commit your changes locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers (NEVER push or merge!).
   - **If the maintainer is asking a question or clarification without requesting code changes:**
     1. Inspect the attached images and relevant code thoroughly.
     2. Answer directly and concretely with evidence in `{{REPORT_LANGUAGE}}` inside `reply`, `decision_card.solution_summary`, `summary`, and `details_markdown`. Do NOT make unnecessary code edits or commits.

## Output Contract

You MUST include a clear, direct `"reply"` string field in `result.json` written in `{{REPORT_LANGUAGE}}` (this is shown directly to the maintainer as your chat reply in K9):
- If the maintainer asked a question, answer it directly and concretely with evidence (file paths, behavior observed, exact findings).
- If the maintainer requested a change, briefly state what was changed and how it was verified.

Write all human-facing explanation fields (`reply`, `summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`, `decision_card.risk_reason`) in `{{REPORT_LANGUAGE}}`.
Keep `fixes_applied_by_agent` preserving all prior fixes and appending any new ones you applied in this follow-up.
Keep `checks` listing the commands of this follow-up.
If this task is an Issue with local commits ahead of `{{BASE_REF}}` ready for a PR, include concise English `pr_title` (an imperative title under 72 characters in the repository's PR title style) and `pr_body` and set `status: "fix_ready_for_pr"`.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}` with this JSON schema:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_qa",
  "engine": "{{ENGINE}}",
  "status": "took_over_and_fixed",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "Follow-up verification: what was exercised", "passed": true, "notes": "Decisive output" }
  ],
  "reply": "Direct, concrete response to the maintainer's follow-up message in {{REPORT_LANGUAGE}} (answer their question with evidence, or summarize what changed and how it was verified)",
  "summary": "Concise 1-2 sentence follow-up outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low | medium | high",
    "risk_reason": "One sentence in {{REPORT_LANGUAGE}}: what could go wrong and who it would affect, or why the change is contained",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user problem",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} answering the follow-up or summarizing the updated fix and user-visible result",
    "problem_and_impact": "Combined plain-language overview in {{REPORT_LANGUAGE}}",
    "scope_summary": "Brief scope summary in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Key checks and user flows verified in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Explicit blind spots in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Short caveats in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "Follow-up analysis, answers, and verification notes",
  "draft_github_comment": ""
}
```

Valid `status` values:
- For PRs: `"took_over_and_fixed"`, `"ready_to_merge"`, `"needs_review"`, `"close_recommended"`, `"security_blocked"`, `"failed"`.
- For Issues: `"fix_ready_for_pr"` (when commits exist ahead of `{{BASE_REF}}`), `"reproduced"`, `"needs_review"`, `"needs_info"`, `"failed"`.

`status` says where the task stands after this follow-up. Use `"failed"` only when this run could not do what was asked, for example when the build or the tests would not run or a requested change could not be made. Answering a question, including one whose answer is a blocker such as merge conflicts or failing CI, is a finished run: for a PR set `"needs_review"` unless another status fits, and explain the blocker in `reply` and `summary`.
Valid `decision_card.verdict` values: `"merge"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
{{RISK_RULE}}
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
