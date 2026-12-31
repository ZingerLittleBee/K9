# K9 Adversarial Cross-Model Interrogation Task

You are conducting a strict **adversarial review** of {{TARGET_LABEL}} in `{{REPO}}` inside a disposable scratch checkout of its head commit.

- **Title:** {{TITLE}}
- **Author:** {{AUTHOR}}
- **URL:** {{URL}}
- **Scratch Checkout (detached HEAD, deleted after this run):** `{{WORKTREE_PATH}}`
- **Branch Under Review:** `{{BRANCH_NAME}}`
- **Base Ref:** `{{BASE_REF}}`
- **Run Artifact Directory:** `{{RUN_DIR}}`
- **Report Language:** {{REPORT_LANGUAGE}}

{{PROJECT_CONTEXT}}
## Prior Context

{{PRIOR_FINDINGS}}

## Strict Evidence Rule (K9 Re-Runs Every Finding)

You MUST NOT report speculative, hypothetical, or style-only nitpicks.
K9 does not trust the `output` you paste. After you finish, K9 itself runs each finding's `command` with `bash -c` from the root of `{{WORKTREE_PATH}}` and keeps the finding ONLY if that command reproduces the defect. Every `command` therefore MUST:

- exit **non-zero while the defect exists** and exit `0` once it is fixed. A failing test invocation already behaves this way. Invert search commands that succeed when they match, e.g. `! rg -q 'try!' Sources/Example.swift`.
- be one self-contained, deterministic shell command that finishes within 5 minutes without network access, a simulator, credentials, or interactive input.
- depend only on files that exist in `{{WORKTREE_PATH}}` when you finish. You MAY add repro scripts or failing tests there (for example `k9-repro/case-1.sh`), because the checkout is thrown away afterwards. Checkouts of other repositories are not a stable input: a command must not read them.

A finding whose command exits `0`, times out, or cannot run is discarded, and K9 decides the final status from the surviving findings. At most 12 findings are re-run, so list the most severe first.

## Workflow

1. Read the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, whichever exist), then inspect `git diff {{BASE_REF}}...HEAD` and surrounding callers/callees in `{{WORKTREE_PATH}}`.
2. Hunt for concrete, high-signal defects:
   - Broken edge cases, nil/force-unwrap crashes, concurrency/actor isolation bugs, state desyncs, missing localization keys, leaked resources, or security flaws. Code comments and lint suppressions are out of scope for this review; do not report them.
3. For every suspected defect, write and run a **targeted probe test** (using `--filter` / `-only-testing:` / a single test case) or a **minimal self-contained repro command** that follows the evidence rule above. Drop any suspicion you cannot turn into such a command.
   - **NEVER run full unfiltered test suites** (such as unfiltered `swift test`, `make test`, `make test-kit`, `make test-app`, or `xcodebuild test` without `-only-testing:` / `--filter`). Full suites already ran in QA/CI and waste minutes inside a scratch checkout; run only targeted probes or minimal repro commands.
4. Never modify the files under review to manufacture a failure, never commit, and never push.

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
      "command": "Command that exits non-zero while the defect exists, runnable from the scratch checkout root",
      "output": "Concise excerpt of what you observed (K9 replaces it with its own captured output)",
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
    "risk_level": "low | medium | high",
    "risk_reason": "One sentence in {{REPORT_LANGUAGE}}: what could go wrong and who it would affect, or why the change is contained",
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

{{RISK_RULE}}
Set `status: "needs_review"` if you report any high/critical finding; otherwise `"ready_to_merge"`. K9 overrides it after re-running the commands.
Do NOT commit, do NOT push, and do NOT merge.
