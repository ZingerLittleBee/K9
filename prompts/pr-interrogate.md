# K9 Adversarial Cross-Model Interrogation Task

You are conducting a strict **read-only adversarial review** of {{TARGET_LABEL}} in `{{REPO}}` inside its isolated worktree.

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Worktree:** `{{WORKTREE_PATH}}`
- **Branch:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** {{REPORT_LANGUAGE}}

## Prior Context

{{PRIOR_FINDINGS}}

## Strict Evidence Rule (ONLY Executed Repros Survive)

You MUST NOT report speculative, hypothetical, or style-only nitpicks.
Every finding you include in `interrogate_findings` MUST be backed by an **executable command or repro you actually ran** inside `{{WORKTREE_PATH}}` (e.g., `rg`, `swift`, `python3`, `git`, `xcodebuild`, `sim-driver.py`, invariant scripts) whose concrete output proves the defect, race condition, edge-case crash, security risk, or broken assumption.

## Workflow

1. Inspect `git diff {{BASE_REF}}...HEAD` and surrounding callers/callees in `{{WORKTREE_PATH}}`.
2. Hunt for concrete, high-signal defects:
   - Broken edge cases, nil/force-unwrap crashes, concurrency/actor isolation bugs, state desyncs, missing localization keys, leaked resources, security flaws, or comment/suppression slop.
3. For every suspected defect, run a concrete command or reproduction to PROVE it. Drop any suspicion you cannot prove with real command output.
4. Do NOT edit files, do NOT commit, and do NOT push.

## Output Contract

Write all human-facing explanation fields in `{{REPORT_LANGUAGE}}`.
When finished, atomically write `{{RESULT_PATH}}.tmp` and rename it to `{{RESULT_PATH}}`:

```json
{
  "task_id": "{{TASK_ID}}",
  "kind": "pr_interrogate",
  "engine": "{{ENGINE}}",
  "status": "ready_to_merge",
  "interrogate_findings": [
    {
      "severity": "high",
      "title": "Short defect title in {{REPORT_LANGUAGE}}",
      "command": "Exact command executed to prove the finding",
      "output": "Concise command output excerpt proving the issue",
      "file": "Sources/Example.swift",
      "line": 42,
      "recommendation": "Concrete minimal fix in {{REPORT_LANGUAGE}}"
    }
  ],
  "checks": [
    { "name": "Adversarial diff interrogation", "passed": true, "notes": "0 proven blocking defects" }
  ],
  "summary": "Concise adversarial interrogation summary in {{REPORT_LANGUAGE}}",
  "decision_card": {
    "verdict": "merge",
    "risk_level": "low",
    "problem_solved": "Plain-language user problem in {{REPORT_LANGUAGE}}",
    "solution_summary": "Interrogation verdict in {{REPORT_LANGUAGE}}",
    "problem_and_impact": "Risk assessment in {{REPORT_LANGUAGE}}",
    "scope_summary": "Reviewed scope in {{REPORT_LANGUAGE}}",
    "files_changed": [],
    "verified_highlights": [],
    "unverified_gaps": [],
    "review_caveats": []
  },
  "details_markdown": "Commands run and proven findings (or why none survived)",
  "draft_github_comment": ""
}
```

Set `status: "needs_review"` if any high/critical proven finding exists; otherwise `"ready_to_merge"`.
Do NOT edit files, do NOT commit, do NOT push, and do NOT merge.
