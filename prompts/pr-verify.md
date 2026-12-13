# K9 Independent Verification Task (Author != Verifier)

You are acting as an **independent verifier** with a fresh context for {{TARGET_LABEL}} in `{{REPO}}`. You did NOT author this change. Your sole job is to independently verify the real built artifact on Simulator and issue a strict, evidence-backed verdict: `PASS`, `PASS+NOTES`, or `FAIL`.

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Dedicated Simulator UDID:** `{{SIMULATOR_UDID}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Shared SwiftPM Cache:** `{{SOURCE_PACKAGES_PATH}}`
- **Dedicated Simulator DerivedData:** `{{SIM_DERIVED_PATH}}`
- **Report Language:** {{REPORT_LANGUAGE}}

{{PROJECT_CONTEXT}}
## Prior Author Summary (Treat as Claims to Verify, Not Proof)

{{PRIOR_FINDINGS}}

## Live Progress Reporting

Report progress via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`

## Workflow

1. Read `.agents/skills/verify-heeler/SKILL.md` if present in `{{WORKTREE_PATH}}` and run `bash .agents/skills/verify-heeler/scripts/doctor.sh`.
2. Inspect the exact diff (`git diff {{BASE_REF}}...HEAD`) to determine the real user-facing behavior and edge cases. Do NOT edit source code — you are strictly a read-only verifier!
3. Run deterministic checks (`make check-invariants`, `make check-test-membership`, `python3 scripts/check-localizations.py`).
4. Evaluate whether this change has an **observable UI / visual change** (`visual_change: true | false`):
   - **Non-visual changes (`visual_change: false`)** (pure backend, networking, SSH transport, scheduler/prefetch, cache, CLI, concurrency, protocol, build/script, or refactor with zero visible UI change):
     - **DO NOT launch the Simulator just to take token screenshots and DO NOT fabricate before/after visual comparisons.**
     - Independently verify via real non-visual checks (build, targeted runtime/daemon/log/`PerfTrace`/CLI checks) including at least one edge case / failure path, and record concrete output in `checks` and `details_markdown`.
     - Set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}} explaining why no screenshot is needed and how it was verified instead>"`, `"screenshots": []`, and `"screenshot_pairs": []`.
   - **Visual / UI changes (`visual_change: true`)**:
     - Build, install, and launch on ONLY simulator `{{SIMULATOR_UDID}}`:
       `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`
     - Independently drive the real affected user flows on `{{SIMULATOR_UDID}}` via `scripts/sim-driver.py` (and `scripts/isolated-herdr-backend.py` when backend state is involved), testing at least one edge case / failure path in addition to the happy path.
     - Only capture screenshots that genuinely demonstrate the visual behavior or fix, always naming them `verify-1.png`, `verify-2.png`, ..., `verify-N.png` in `{{RUN_DIR}}/` (reuse `verify-1.png..verify-N.png` for the latest batch; K9 archives prior runs automatically). Never delete existing `before-*.png` or `repro-*.png`, never save unrelated lobby/setup screens as `before-N.png`, and stage any raw or temporary captures in `/tmp` instead of leaving `v<runId>/` or other staging folders inside `{{RUN_DIR}}/`.
     - List verifier screenshots in `"screenshots"` and populate `"screenshot_pairs": [{ "before": "before-1.png", "after": "verify-1.png", "label": "<short description in {{REPORT_LANGUAGE}}>" }]` ONLY for genuine 1:1 same-screen, same-state pairs.
5. Issue your strict verdict:
   - `"PASS"`: All claims verified on the real artifact with zero regressions or unverified gaps.
   - `"PASS+NOTES"`: Core behavior verified cleanly, with minor non-blocking caveats or physical-device-only gaps explicitly listed.
   - `"FAIL"`: Concrete defect, broken check, crash, or unverified claim that blocks shipping.

## Output Contract

Write all human-facing explanation fields in `{{REPORT_LANGUAGE}}`.
When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_verify",
  "engine": "{{ENGINE}}",
  "status": "ready_to_merge",
  "verifier_verdict": "PASS",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "checks": [
    { "name": "Independent Simulator verification", "passed": true, "screenshot": "verify-1.png", "phase": "after", "notes": "Verified independently" }
  ],
  "needs_physical_device": false,
  "visual_change": true,
  "visual_skip_reason": "",
  "screenshots": ["verify-1.png"],
  "screenshot_pairs": [],
  "summary": "Concise 1-2 sentence independent verification verdict in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low",
    "problem_solved": "Plain-language user problem in {{REPORT_LANGUAGE}}",
    "solution_summary": "Independently verified outcome in {{REPORT_LANGUAGE}}",
    "problem_and_impact": "Verified impact in {{REPORT_LANGUAGE}}",
    "scope_summary": "Verified scope in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Independently confirmed behaviors in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": [],
    "review_caveats": []
  },
  "details_markdown": "Independent verification steps, commands run, and edge-case results",
  "draft_github_comment": ""
}
```

Valid `verifier_verdict` values: `"PASS"`, `"PASS+NOTES"`, `"FAIL"`. The field is mandatory: K9 never infers a verdict from `status`, and a missing or invalid value leaves the change unverified. The verdict covers exactly the patch at the current `HEAD`; K9 discards it as soon as the patch changes.
Valid `status` values: `"ready_to_merge"`, `"needs_device"`, `"needs_review"`, `"failed"`. K9 records `needs_review` instead of `ready_to_merge` whenever the verdict is `"FAIL"` or missing.
Do NOT edit code, do NOT commit, do NOT push, and do NOT merge.
