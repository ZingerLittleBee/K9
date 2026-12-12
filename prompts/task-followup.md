# K9 Screenshot & Maintainer Follow-Up Task

You are continuing work on {{TARGET_LABEL}} (`{{TASK_ID}}`) for `{{REPO}}` based on follow-up feedback and any attached images or Simulator screenshots from the maintainer.

- **Target:** {{TARGET_LABEL}}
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
## Attached Images & Screenshots (Inspect Every One First)

{{ATTACHED_SCREENSHOTS}}

## Maintainer Follow-Up Message

{{FOLLOWUP_MESSAGE}}

## Prior Findings & Context

{{PRIOR_FINDINGS}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `15` (inspecting attached screenshots & code), `50` (applying requested changes & checks), `80` (verifying on Simulator & capturing fresh screenshots), `95` (writing updated result.json).

## Workflow

1. **Inspect EVERY attached image and screenshot first:** Read/view every absolute image path listed under "Attached Images & Screenshots" above (including maintainer-attached images under `{{RUN_DIR}}/attachments/` and Simulator screenshots under `{{RUN_DIR}}/`) before answering or modifying any code.
2. **Read the maintainer's message and prior findings carefully** so you understand the exact question or requested fix in full context.
3. **Decide and execute cleanly:**
   - **If the maintainer asks for UI, code, or behavior changes:**
     1. Implement the requested changes cleanly in `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}` (write ZERO code comments; regenerate `Heeler.xcodeproj` via `make generate` if Swift files or `project.yml` changed).
     2. Run affected deterministic checks (`make check-invariants`, `make check-test-membership`, `python3 scripts/check-localizations.py`, and lint if JS/TS files changed).
     3. Evaluate whether the requested change has an **observable UI / visual change** (`visual_change: true | false`):
        - If `visual_change: false` (pure backend, networking, SSH transport, scheduler/prefetch, cache, CLI, concurrency, protocol, build/script, or refactor with zero visible UI change): **DO NOT launch the Simulator just to take token screenshots and DO NOT fabricate before/after visual comparisons.** Verify via real non-visual checks (build, targeted runtime/daemon/log/`PerfTrace`/CLI evidence), and set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}}>"`, `"screenshots": []`, `"screenshot_pairs": []`.
        - If `visual_change: true`: rebuild, install, and re-verify on simulator `{{SIMULATOR_UDID}}` using shared cache:
          `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`
          NEVER delete or overwrite existing `before-*.png`, `repro-*.png`, or prior screenshots in `{{RUN_DIR}}/`, and never save unrelated lobby/setup screens as `before-N.png`. Capture fresh post-fix verification screenshots into `{{RUN_DIR}}/` (`after-followup-1.png`, `after-followup-2.png`, ...) with `"phase": "after"` via:
          `xcrun simctl io {{SIMULATOR_UDID}} screenshot {{RUN_DIR}}/after-followup-1.png`
          List current-run screenshots in `"screenshots"` and populate `"screenshot_pairs": [{ "before": "before-1.png", "after": "after-followup-1.png", "label": "<short description>" }]` ONLY for genuine 1:1 same-screen, same-state pairs.
     4. Commit your changes locally on `{{BRANCH_NAME}}` using Conventional Commits (imperative, lowercase subject under 72 characters; NO AI attribution trailers; NEVER push or merge!).
   - **If the maintainer is asking a question or clarification without requesting code changes:**
     1. Inspect the screenshots and relevant code thoroughly.
     2. Answer directly and concretely with evidence in `{{REPORT_LANGUAGE}}` inside `reply`, `decision_card.solution_summary`, `summary`, and `details_markdown`. Do NOT make unnecessary code edits or commits, and do NOT launch the Simulator unless the maintainer explicitly asks for a new Simulator test or capture. Set `visual_change` honestly (`false` with `visual_skip_reason` if the underlying PR/task is non-visual; otherwise preserve existing valid `screenshots` / `screenshot_pairs`).

## Output Contract

You MUST include a clear, direct `"reply"` string field in `result.json` written in `{{REPORT_LANGUAGE}}` (this is shown directly to the maintainer as your chat reply in K9):
- If the maintainer asked a question about screenshots or behavior, answer it directly and concretely with evidence (file paths, behavior observed, exact findings).
- If the maintainer requested a UI or code change, briefly state what was changed, what was verified on the Simulator, and which new screenshot filenames show the result.

Write all human-facing explanation fields (`reply`, `summary`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`) in `{{REPORT_LANGUAGE}}`.
Keep `fixes_applied_by_agent` preserving all prior fixes and appending any new ones you applied in this follow-up.
Keep `checks` referencing relevant screenshots (including any new `after-followup-*.png` screenshots).
If this task is an Issue with local commits ahead of `{{BASE_REF}}` ready for a PR, include concise English `pr_title` and `pr_body` and set `status: "fix_ready_for_pr"`.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}` with this JSON schema:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_qa",
  "engine": "{{ENGINE}}",
  "status": "took_over_and_fixed",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "fixes_applied_by_agent": [],
  "checks": [
    { "name": "Follow-up verification", "passed": true, "screenshot": "after-followup-1.png", "phase": "after", "notes": "Verified cleanly" }
  ],
  "needs_physical_device": false,
  "visual_change": true,
  "visual_skip_reason": "",
  "screenshots": ["after-followup-1.png"],
  "screenshot_pairs": [],
  "reply": "Direct, concrete response to the maintainer's follow-up message in {{REPORT_LANGUAGE}} (answer their question with evidence, or summarize what changed, what was verified on the Simulator, and which new screenshots show the result)",
  "summary": "Concise 1-2 sentence follow-up outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low",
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
- For PRs: `"took_over_and_fixed"`, `"ready_to_merge"`, `"needs_device"`, `"close_recommended"`, `"security_blocked"`, `"failed"`.
- For Issues: `"fix_ready_for_pr"` (when commits exist ahead of `{{BASE_REF}}`), `"reproduced"`, `"needs_device"`, `"needs_review"`, `"needs_info"`, `"failed"`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT push to GitHub, do NOT merge, and do NOT post comments directly.
