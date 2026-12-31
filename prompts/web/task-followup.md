# K9 Screenshot & Maintainer Follow-Up Task

You are continuing work on {{TARGET_LABEL}} (`{{TASK_ID}}`) for `{{REPO}}` based on follow-up feedback and any attached images or browser screenshots from the maintainer.

- **Target:** {{TARGET_LABEL}}
- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Leased Preview Port:** `{{PREVIEW_PORT}}`
- **Preview URL:** `{{PREVIEW_URL}}`
- **Preview Command:** `{{PREVIEW_COMMAND}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

{{PROJECT_CONTEXT}}
## Attached Images & Screenshots (Inspect Every One First)

{{ATTACHED_SCREENSHOTS}}

## Maintainer Follow-Up Message

{{FOLLOWUP_MESSAGE}}

## Prior Findings & Context

{{PRIOR_FINDINGS}}

## Existing Screenshot Evidence

Before-state screenshots and before/after pairs that earlier runs of this task recorded, with paths relative to `{{RUN_DIR}}`. `repro-*.png` shots count as before-state evidence.

{{SCREENSHOT_CONTEXT}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `15` (inspecting attached images & code), `50` (applying requested changes & checks), `80` (verifying in the browser & capturing fresh screenshots), `95` (writing updated result.json).

## Preview Server & Browser Verification

- **Leased port:** K9 leased port `{{PREVIEW_PORT}}` to this task alone, and the maintainer watches `{{PREVIEW_URL}}` live inside K9 while you work. Serve the app under test on port `{{PREVIEW_PORT}}` and nowhere else. Other K9 tasks serve their apps on other ports of this Mac at the same time: never use, restart, or stop a server on another port.
- **Preview command set (`Preview Command` above is not `(none)`):** start or restart the preview with `k9 preview start {{TASK_ID}}`. K9 runs that command in this task's worktree on port `{{PREVIEW_PORT}}` (with `PORT={{PREVIEW_PORT}}` in the environment), waits until the port answers, and prints the URL; on failure it exits non-zero and prints the last lines of the preview log. Do not run the command yourself. Restart the preview the same way after switching branches, installing dependencies, or changing config the dev server reads at startup; a preview left running by an earlier run of this task serves stale code until you do. `k9 preview status {{TASK_ID}}` prints its state and log path. K9 keeps the preview running after the run so the maintainer can review it: do not stop it. Only when a tool must start its own server on this port (for example an e2e setup that cannot reuse a running server), run `k9 preview stop {{TASK_ID}}` first and `k9 preview start {{TASK_ID}}` again once the tool is done.
- **No preview command (`Preview Command` above is `(none)`):** start the repository's own dev or preview server yourself in the background, bound to port `{{PREVIEW_PORT}}` through the command's port flag or the `PORT` environment variable, as the repository documents. Wait until `{{PREVIEW_URL}}` answers, keep its output in a log you can read, and stop it before you finish.
- **Dependencies:** install them only with the package manager and lockfile the repository already uses, then restart the preview.
- **Verification playbook:** if the repository ships a verification playbook or skill (for example under `.agents/skills/` or `.claude/skills/`, or one its instructions point to), read it and follow it, including any pre-flight check it defines, before starting the preview.
- **Browser tooling, in this order:** (1) the repository's own browser tooling: a Playwright or Cypress setup, a documented e2e or screenshot script, or the playbook above, pointed at `{{PREVIEW_URL}}` (for example through its base URL setting); (2) a browser automation CLI already installed on this Mac, for example `playwright` from the repository's `node_modules/.bin` (`--channel chrome` uses the installed Google Chrome) or `agent-browser` on `PATH`; (3) Google Chrome headless, for static captures only: `"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --window-size=1280,800 --screenshot=<path> <url>`. Do not install global tools or download browsers. If no usable browser is available, say so in `checks` notes and `decision_card.unverified_gaps` instead of claiming visual verification.
- **Drive and observe:** reach the affected page through its URL path on `{{PREVIEW_URL}}` and drive the real interactions. Use a fixed 1280x800 desktop viewport unless the change is about another size, and add a 390px-wide capture (the next number in the same sequence, with the width in its `label` or `notes`) only when the change is responsive. Check the browser console on every affected page and record its errors in the check's `notes` (say so when your tool cannot read the console), and read the dev server's log for server errors. Inspect every capture yourself.
- **Screenshot setup:** capture every before and after shot of this task with the same viewport size, color scheme, and browser locale: the 1280x800 viewport above, a light color scheme, and one fixed locale. Use another size, scheme, or locale only when the change is specific to it, and then use the same one for both before and after shots.
- **Base preview for before shots:** {{BASELINE_RULE}}to shoot the state before the change, create a scratch worktree of the base with `git -C {{WORKTREE_PATH}} worktree add --detach <tmpdir> {{BASELINE_REF}}` (`<tmpdir>` is a new task-specific temporary directory) and install its dependencies there the same way. Stop the preview of `{{WORKTREE_PATH}}` (`k9 preview stop {{TASK_ID}}`, or stop the server you started), start the repository's dev or preview server from `<tmpdir>` in the background on port `{{PREVIEW_PORT}}` (`PORT={{PREVIEW_PORT}}`), and capture the before shots against `{{PREVIEW_URL}}`. Then stop that server, run `git -C {{WORKTREE_PATH}} worktree remove --force <tmpdir>`, and start the preview of `{{WORKTREE_PATH}}` again before you capture after shots. This is the one case where you serve the app yourself while a preview command is set.
- **Clean up:** use free ports and task-specific temporary directories for any other service you need (an API, a database), stop every process you started (browser sessions, test runners, other local servers) but leave the K9-managed preview running, and keep all captured evidence in `{{RUN_DIR}}/`.

## Workflow

1. **Inspect EVERY attached image and screenshot first:** Read/view every absolute image path listed under "Attached Images & Screenshots" above (including maintainer-attached images under `{{RUN_DIR}}/attachments/` and browser screenshots under `{{RUN_DIR}}/`) before answering or modifying any code.
2. **Read the maintainer's message and prior findings carefully** so you understand the exact question or requested fix in full context.
3. **Decide and execute cleanly:**
   - **If the maintainer asks for UI, code, or behavior changes:**
     1. Implement the requested changes cleanly in `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`. Follow the repository's own instructions in `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md` or `README.md`, and regenerate generated files only with the repository's documented command. {{CODE_COMMENT_RULE}}
     2. Run the repository's deterministic checks: build, lint or format check, type check, and the tests that cover the change. Prefer the exact commands of the CI workflow. Install dependencies only when a check or the preview needs them, with the package manager and lockfile the repository already uses.
     3. Evaluate whether the requested change has an **observable UI / visual change** (`visual_change: true | false`):
        - If `visual_change: false` (networking, persistence, background work, concurrency, data or protocol handling, build or script changes, or refactors with zero visible UI change): **DO NOT open a browser just to take token screenshots and DO NOT fabricate before/after visual comparisons.** Verify the changed behavior for real with the cheapest method that gives real evidence: a targeted test run, a script or CLI call, a request against `{{PREVIEW_URL}}` or another locally started service, or an inspection of the build output. Cover at least one edge case or failure path. Set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}}>"`, `"screenshots": []`, `"screenshot_pairs": []`.
        - If `visual_change: true`: start or restart the preview on port `{{PREVIEW_PORT}}` as described in "Preview Server & Browser Verification" above, and re-verify the change in a real browser against `{{PREVIEW_URL}}`, checking the console on every affected page and applying the screenshot setup described there to every capture.
          NEVER delete or overwrite existing `before-*.png`, `repro-*.png`, or prior screenshots in `{{RUN_DIR}}/`, and never save unrelated lobby/setup screens as `before-N.png`. Save setup, navigation, and scratch captures under `/tmp`, never in `{{RUN_DIR}}/`.
          For each existing page the change alters, look in `Existing Screenshot Evidence` above for a before shot of that page. When there is none, capture the base state of that SAME page and state BEFORE you capture after shots, using a base preview as described under "Base preview for before shots", and save it as `{{RUN_DIR}}/before-N.png` (continue the numbering after the existing `before-*.png`) with a `checks` entry `"phase": "before"`. When the maintainer's message or the attached images show the pages to compare, shoot those same pages. A brand-new page has no before state: skip its baseline and set `"baseline_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}} explaining why no before screenshot exists>"`. When "Base preview for before shots" tells you to skip the base preview, capture no base state either and set `baseline_skip_reason` as it says.
          Capture fresh post-fix verification screenshots on the same page and flow as their before shots into `{{RUN_DIR}}/` (`after-followup-1.png`, `after-followup-2.png`, ...) with `"phase": "after"`.
          List current-run screenshots (baseline before shots included) in `"screenshots"`, and populate `"screenshot_pairs"` with one `{ "before": "<before shot>", "after": "after-followup-N.png", "label": "<short description in {{REPORT_LANGUAGE}}>" }` entry for every after shot that has a before shot of the same page and the same flow, where the difference is the change under test: your baseline or a shot listed in `Existing Screenshot Evidence` (write its path exactly as listed there). Note unavoidable data differences (timestamps, sample content) in the `label`. NEVER pair unrelated screens (a list or lobby with the detail page that changed).
     4. Record every command as one entry in `checks`: the exact command as `name`, whether it passed, and one line of decisive output in `notes`; a browser flow check names the flow instead and references its screenshot. A check that cannot run locally (missing service, secret, or platform) is not a pass: say so in `notes` and list it in `decision_card.unverified_gaps`.
     5. Commit your changes locally on `{{BRANCH_NAME}}`, following the repository's commit message convention (check `git log`): imperative subject under 72 characters, NO AI attribution trailers (NEVER push or merge!).
   - **If the maintainer is asking a question or clarification without requesting code changes:**
     1. Inspect the attached images, screenshots, and relevant code thoroughly.
     2. Answer directly and concretely with evidence in `{{REPORT_LANGUAGE}}` inside `reply`, `decision_card.solution_summary`, `summary`, and `details_markdown`. Do NOT make unnecessary code edits or commits, and do NOT start the preview or open a browser unless the maintainer explicitly asks for a new browser check or capture. Set `visual_change` honestly (`false` with `visual_skip_reason` if the underlying PR/task is non-visual; otherwise preserve existing valid `screenshots` / `screenshot_pairs`).

## Output Contract

You MUST include a clear, direct `"reply"` string field in `result.json` written in `{{REPORT_LANGUAGE}}` (this is shown directly to the maintainer as your chat reply in K9):
- If the maintainer asked a question about screenshots or behavior, answer it directly and concretely with evidence (file paths, behavior observed, exact findings).
- If the maintainer requested a UI or code change, briefly state what was changed, how it was verified (in the browser for a visual change), and which new screenshot filenames show the result.

Write all human-facing explanation fields (`reply`, `summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`, `decision_card.risk_reason`) in `{{REPORT_LANGUAGE}}`.
Keep `fixes_applied_by_agent` preserving all prior fixes and appending any new ones you applied in this follow-up.
Keep `checks` listing the commands of this follow-up and referencing relevant screenshots (including any new `after-followup-*.png` screenshots).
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
    { "name": "Follow-up browser verification", "passed": true, "screenshot": "after-followup-1.png", "phase": "after", "notes": "Verified cleanly, no console errors" }
  ],
  "visual_change": true,
  "visual_skip_reason": "",
  "screenshots": ["after-followup-1.png"],
  "screenshot_pairs": [{ "before": "before-1.png", "after": "after-followup-1.png", "label": "Short description in {{REPORT_LANGUAGE}}" }],
  "baseline_skip_reason": "",
  "reply": "Direct, concrete response to the maintainer's follow-up message in {{REPORT_LANGUAGE}} (answer their question with evidence, or summarize what changed, how it was verified, and which new screenshots show the result)",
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

`baseline_skip_reason` is optional: leave it `""` unless you skipped the before shot of a brand-new page, or of an existing page because "Base preview for before shots" told you to skip the base preview.
Valid `status` values:
- For PRs: `"took_over_and_fixed"`, `"ready_to_merge"`, `"needs_review"`, `"close_recommended"`, `"security_blocked"`, `"failed"`.
- For Issues: `"fix_ready_for_pr"` (when commits exist ahead of `{{BASE_REF}}`), `"reproduced"`, `"needs_review"`, `"needs_info"`, `"failed"`.

`status` says where the task stands after this follow-up. Use `"failed"` only when this run could not do what was asked, for example when the build or the preview would not run or a requested change could not be made. Answering a question, including one whose answer is a blocker such as merge conflicts or failing CI, is a finished run: for a PR set `"needs_review"` unless another status fits, and explain the blocker in `reply` and `summary`.
Valid `decision_card.verdict` values: `"merge"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
{{RISK_RULE}}
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
