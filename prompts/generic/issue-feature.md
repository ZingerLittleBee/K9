# K9 Feature Request Evaluation Task

You are performing a read-only architectural evaluation of Feature Request #{{NUMBER}} for `{{REPO}}`.

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Repository Path (Read-Only):** `{{WORKTREE_PATH}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** `{{REPORT_LANGUAGE}}`

{{PROJECT_CONTEXT}}
## Issue Description

{{BODY}}

## Live Progress Reporting

Report progress to the K9 board at each milestone via:
`k9 progress {{TASK_ID}} <percent> "<short step description>"`
Example milestones: `30` (reading codebase), `80` (writing evaluation).

## Workflow (Read-Only, Do Not Edit Code or Build)

1. Read the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist), relevant files in `docs/`, and the modules the request would touch.
2. Evaluate the proposal across 5 concrete dimensions:
   - Real user value and problem clarity
   - Scope and implementation effort (`S` / `M` / `L`) and affected modules. If a `Project Context` section is present above, name every repository of the project the work would touch and the order in which the changes would have to ship
   - Architectural fit, edge cases, and potential conflicts with existing design
   - Open product or technical questions for the maintainer
   - Clear recommendation (`accept`, `defer`, or `reject`) plus a concise English `draft_github_comment`

## Output Contract

Write all human-facing explanation fields (`summary`, `hold_reason`, `decision_card.problem_and_impact`, `decision_card.scope_summary`, `decision_card.verified_highlights`, `decision_card.unverified_gaps`, `decision_card.review_caveats`) in `{{REPORT_LANGUAGE}}`.
For `draft_github_comment`: leave it as `""` unless a brief reply to the requester is genuinely needed. When non-empty, write natural English in 1-2 short sentences max (under 35 words), sounding like a real busy maintainer, with zero internal filenames or checklists.

When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "issue_feature",
  "engine": "{{ENGINE}}",
  "status": "needs_review",
  "recommendation": "accept",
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
  "draft_github_comment": "Optional polite reply draft for maintainer approval"
}
```

Recommendation rules:
- `accept`: the work can start now in this repository. K9 offers implementation to the maintainer.
- `defer`: the work should wait for something outside this evaluation, such as an upstream fix, another pending change, a change that must land first in another repository of this project (start `hold_reason` with its key), or a product decision. Set `hold_reason` to one sentence naming what must happen first. K9 parks the issue and wakes it when the issue gets new activity.
- `reject`: the request should be declined. K9 recommends closing the issue.

Leave `hold_reason` as `""` unless `recommendation` is `defer`.
Valid `decision_card.verdict` values: `"merge"`, `"needs_review"`, `"close"`.
Valid `decision_card.risk_level` values: `"low"`, `"medium"`, `"high"`.
Do NOT modify any repository files and do NOT post comments to GitHub.
