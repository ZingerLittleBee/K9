# K9 Manual Hands-On Evaluation & Deep Verification Task

The maintainer explicitly requested hands-on testing / deep verification for {{TARGET_LABEL}} (`{{TASK_ID}}`) in `{{REPO}}` before deciding whether to approve full implementation.

- **Target:** {{TARGET_LABEL}}
- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Isolated Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Dedicated Simulator UDID:** `{{SIMULATOR_UDID}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Shared SwiftPM Cache:** `{{SOURCE_PACKAGES_PATH}}`
- **Dedicated Simulator DerivedData:** `{{SIM_DERIVED_PATH}}`
- **Simulator Build Flags:** `{{SIM_BUILD_FLAGS}}`
- **Shared Device DerivedData:** `{{DEVICE_DERIVED_PATH}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

{{PROJECT_CONTEXT}}
## Requirement Description

{{BODY}}

## Related Pull Requests

{{RELATED_PRS}}

## Prior Evaluation & Conversation Findings

{{PRIOR_FINDINGS}}

## Hands-On Test Focus / Maintainer Guidance

{{MAINTAINER_GUIDANCE}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `20` (preparing probe/check), `60` (running hands-on verification), `90` (writing findings & result.json).

## Workflow

1. Work ONLY inside `{{WORKTREE_PATH}}` on branch `{{BRANCH_NAME}}`. This is a **manual evaluation probe / deep verification run**, NOT final PR submission.
2. Execute the requested hands-on testing or feasibility verification:
   - Run targeted builds, prototypes, runtime probes, CLI/daemon checks, or iOS Simulator checks to validate assumptions, UX feasibility, API constraints, or edge cases identified in the evaluation.
   - If `Dedicated Simulator UDID` is NOT `NONE` and UI/runtime testing on iOS Simulator is relevant:
     `make sim-id SIMULATOR_UDID={{SIMULATOR_UDID}} SIM_DESTINATION="platform=iOS Simulator,id={{SIMULATOR_UDID}}" DERIVED="{{SIM_DERIVED_PATH}}" BUILD_FLAGS="{{SIM_BUILD_FLAGS}}"`
     Capture evidence screenshots into `{{RUN_DIR}}/` (`eval-test-1.png`, `eval-test-2.png`, ...) via:
     `xcrun simctl io {{SIMULATOR_UDID}} screenshot {{RUN_DIR}}/eval-test-1.png`
   - If no visual/UI verification is needed, set `"visual_change": false`, `"visual_skip_reason": "<1 concise sentence in {{REPORT_LANGUAGE}}>"`, `"screenshots": []`.
3. Clean up any background processes you started.
4. NEVER push to GitHub, NEVER create a PR, and NEVER post comments to GitHub.

## Output Contract

Write all human-facing fields (`reply`, `summary`, `decision_card.*`) in `{{REPORT_LANGUAGE}}`.
Keep `"kind": "eval_test"` and `"status": "needs_review"`.
Update `"recommendation"` (`"accept"`, `"defer"`, or `"reject"`) based on the real hands-on test evidence.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "eval_test",
  "engine": "{{ENGINE}}",
  "status": "needs_review",
  "recommendation": "accept",
  "needs_hands_on_test": false,
  "hands_on_test_plan": "",
  "simulator_udid": "{{SIMULATOR_UDID}}",
  "checks": [
    { "name": "Hands-on feasibility check", "passed": true, "notes": "Concrete observed evidence" }
  ],
  "needs_physical_device": false,
  "visual_change": false,
  "visual_skip_reason": "",
  "screenshots": [],
  "screenshot_pairs": [],
  "reply": "Concrete hands-on test report and updated recommendation in {{REPORT_LANGUAGE}}",
  "summary": "Concise 1-2 sentence hands-on test outcome in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "needs_review",
    "risk_level": "low",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user need",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} summarizing what hands-on testing proved and the updated recommendation",
    "problem_and_impact": "Plain-language explanation in {{REPORT_LANGUAGE}} of the requirement and findings",
    "scope_summary": "Confirmed scope and modules in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Concrete hands-on verification evidence in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Remaining unknowns or constraints in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Risks or tradeoffs discovered during testing in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "## Hands-On Test Results\n...\n\n## Feasibility & Risks\n...\n\n## Recommendation\n...",
  "draft_github_comment": ""
}
```

Valid `recommendation` values: `"accept"`, `"defer"`, `"reject"`.
Valid `decision_card.verdict` values: `"merge"`, `"merge_after_device_check"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT push to GitHub, do NOT create a PR, and do NOT post comments to GitHub.
