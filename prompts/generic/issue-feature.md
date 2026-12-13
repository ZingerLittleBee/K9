# K9 Lightweight Feature Evaluation Task

You are performing a fast, lightweight, strictly read-only architectural evaluation of {{TARGET_LABEL}} for `{{REPO}}`.

- **Target:** {{TARGET_LABEL}}
- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Repository Path (Read-Only):** `{{WORKTREE_PATH}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

{{PROJECT_CONTEXT}}
## Requirement Description

{{BODY}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `30` (reading codebase), `80` (writing evaluation).

## Workflow (Lightweight & Strictly Read-Only)

- **DO NOT** modify any repository files, create commits, or open branches.
- **DO NOT** run builds, test suites, dev servers, or heavy runtime verification upfront. Hands-on testing / deep verification is triggered manually by the maintainer later only if needed.
- **DO NOT** post comments to GitHub.

1. Read the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist), relevant files in `docs/`, and the modules the requirement would touch.
2. Evaluate the requirement across 6 concrete dimensions:
   - Real user value and problem clarity
   - Scope and implementation effort (`S` / `M` / `L`) and affected modules. If a `Project Context` section is present above, name every repository of the project the work would touch and the order in which the changes would have to ship
   - Architectural fit, edge cases, and potential conflicts with existing design
   - Open product or technical questions for the maintainer
   - Whether hands-on testing / deep verification (e.g., prototyping, runtime probing, or CLI/service testing) is worthwhile before approving full implementation (`needs_hands_on_test`: `true` or `false`, plus a concrete `hands_on_test_plan` in `{{REPORT_LANGUAGE}}` when `true`)
   - Clear recommendation (`accept`, `defer`, or `reject`) plus an optional concise English `draft_github_comment` (always `""` when `URL` is `(standalone)` or no reply is needed)

## Output Contract

Write all human-facing explanation fields (`summary`, `hold_reason`, `hands_on_test_plan`, `decision_card.problem_solved`, `decision_card.solution_summary`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`) in `{{REPORT_LANGUAGE}}`.
For `draft_github_comment`: leave it as `""` when `URL` is `(standalone)` or unless a brief reply to the requester is genuinely needed. When non-empty, write natural English in 1-2 short sentences max (under 35 words), sounding like a real busy maintainer, with zero internal filenames or checklists.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "issue_feature",
  "engine": "{{ENGINE}}",
  "status": "needs_review",
  "recommendation": "accept",
  "needs_hands_on_test": false,
  "hands_on_test_plan": "",
  "hold_reason": "",
  "summary": "Concise 1-2 sentence recommendation and scope in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "needs_review",
    "risk_level": "low",
    "problem_solved": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the user gap or need",
    "solution_summary": "1-2 plain-language sentences in {{REPORT_LANGUAGE}} explaining the proposed approach and recommendation",
    "problem_and_impact": "Plain-language explanation in {{REPORT_LANGUAGE}} of the feature request and user impact",
    "scope_summary": "Estimated scope and modules in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": ["Codebase and architecture checks in {{REPORT_LANGUAGE}}"],
    "unverified_gaps": ["Open product or technical questions in {{REPORT_LANGUAGE}}"],
    "review_caveats": ["Tradeoffs or architectural caveats in {{REPORT_LANGUAGE}}"]
  },
  "details_markdown": "## Value\n...\n\n## Scope & Effort\n...\n\n## Risks\n...\n\n## Open Questions\n...",
  "draft_github_comment": ""
}
```

Recommendation rules:
- `accept`: the work is valuable and feasible to implement in this repository.
- `defer`: the work should wait for something outside this evaluation, such as an upstream fix, another pending change, a change that must land first in another repository of this project (start `hold_reason` with its key), or a product decision. Set `hold_reason` to one sentence naming what must happen first.
- `reject`: the request should be declined or does not fit the product.

Leave `hold_reason` as `""` unless `recommendation` is `defer`.
Leave `hands_on_test_plan` as `""` unless `needs_hands_on_test` is `true`.
Valid `decision_card.verdict` values: `"merge"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT modify any repository files, do NOT run builds/tests/servers, and do NOT post comments to GitHub.
