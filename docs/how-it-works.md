# How K9 works

The settings named here are described in [Configuration](configuration.md), and projects and repositories in [Projects](projects.md).

## Architecture

```
             gh                         API dispatcher
GitHub  ◄────────►  k9 server  ─────────────────────────►  Anthropic / Gemini / OpenAI-compatible
                    (Bun, SQLite WAL, Unix socket)
                       │
                       │ rex window new … -- claude/agy/codex
                       ▼
                    Rex tabs  ──►  git worktrees, iOS Simulators, k9 progress, result.json
                       ▲
         K9.app ───────┼─────── k9 (TUI) ─────── k9 <command>
```

- **`k9 server`** is a persistent Bun process. It keeps state in `~/.k9/state.db` (`bun:sqlite` in WAL mode) and serves clients over a Unix socket at `~/.k9/runtime/k9.sock`. Every `poll_interval_seconds` it polls GitHub through `gh`, reaps finished runs, babysits PRs, cleans up, and dispatches queued tasks up to `max_concurrency`. Every client starts the server when it is not running.
- **The API dispatcher** handles screening, triage, issue briefs, comment drafts, decision summaries, project document drafts, and the K9 Agent. It uses one active provider channel at a time, with a fallback order. Calls send PR and issue metadata, the PR diff (prioritized and capped at 24,000 characters), and the project context: the project's name and description, its repository table, and the first 2,000 characters of its shared document. The K9 Agent can also read repository files through tools that block secret files and redact secret-looking values. API keys are never passed to agent runs.
- **Rex** is the execution layer. Each run is a Rex tab that starts an agent CLI in a git worktree with a prompt rendered from `prompts/` (`prompts/generic/` for generic repositories, and `prompts/web/`, falling back to `prompts/generic/`, for web repositories). Both sets take build, test, and style commands from the repository's own instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, its task runner, and CI), and agents write commit messages and PR titles in the repository's style, checked with `git log` and recent PR titles. When an agent gives no PR title, K9 uses the issue or task title. The agent reports progress with `k9 progress` and writes `result.json`, which K9 turns into an HTML report.
- **Clients**: the macOS app (`K9.app`), the Ink terminal board (`k9`), and the CLI. Stopping the server with `k9 server stop` closes every connected board.

## What K9 does

- **New items only.** The first time K9 polls a repository, it records a baseline. Polling handles only PRs and issues opened after it; items that were already open are never screened, triaged, labeled, tracked, or run until you enqueue them, and from then on K9 handles them like any other. An item opened before the baseline stays old when it is later marked ready for review or reopened. [Projects](projects.md) describes when a repository gets its baseline.
- **PR review, QA, and takeover.** K9 screens each new PR from its metadata and diff (`proceed`, `needs_decision`, `close_recommended`, `security_blocked`, or `on_hold`). When no API provider can screen it (none is set up, its key is missing, its monthly budget is used up, or the call fails), a PR that touches build or script files is blocked, and any other PR waits for your decision instead of running, unless its author is in `[pr_policy] self_authors` and it reached screening because you enqueued it or `self_pr_mode` is `auto`. Once a provider works again, enqueue a waiting PR to screen it, or approve it to run without screening. An accepted PR gets a QA run: code review, a build-file audit, the repository's checks, a Simulator build with before and after screenshots for iOS repositories, and small fixes the agent commits in the worktree ("took over and fixed"), which K9 pushes to the PR once the quality gates pass. Draft PRs are put on hold, and your own PRs are tracked without running.
- **Quality gates.** An independent verifier re-checks the result in a fresh agent context (`PASS`, `PASS+NOTES`, or `FAIL`). Diffs rated medium or high risk (the agent's rating, raised to at least the floor that `[risk]` paths and changed lines set) also get an adversarial interrogation. With `[autonomy] comment_gate` on (off by default), K9 also flags code comments, TODO markers, and lint or type suppressions that a change adds. Gate findings are queued as fixes, and `k9 reflect` distills recurring lessons from task history.
- **PR babysitting.** K9 works on a PR's most important blocker first: merge conflicts, then review threads, failing checks, and the merge gate. It fixes CI failures and conflicts, triages review threads (fix, dismiss, or ask), approves pending workflow runs, keeps an auto-merge you armed going through its own fix commits until the PR merges, and restacks stacked PRs after it merges their parent. A child that waits for your decision, was blocked or recommended for closing, or is on hold and not your own only gets its base changed: K9 does not check it out, rebase or push it, and Ship Stack and Cascade Restack stop there.
- **Issues.** Each issue is triaged to reproduce, evaluate as a feature, ask for more information, wait for your decision, or go on hold. K9 detects related PRs and existing fixes first. A reproduction run captures evidence and screenshots. A fix run implements the change on a branch, and once the quality gates pass K9 pushes it and opens the PR. Triage and every issue run see the issue's comments as well as its body; hidden comments are left out.
- **Feature evaluations.** A read-only assessment recommends accept, defer, or reject. You can follow up in chat, ask for a hands-on test, and approve the implementation.
- **New issue comments.** When someone other than you comments on an issue that waits for you, K9 acts on it (`[autonomy] auto_followup_issue_comments`, not in manual): an evaluated feature request gets a read-only follow-up that quotes the new comments and updates the recommendation and decision card, and an issue that waits for more information is triaged again. Comments from your own account, which include the drafts K9 posts for you, and from bots are ignored. In manual, or with the setting off, K9 only notifies you.
- **Local branches and ad-hoc tasks.** `k9 local <branch>` runs pre-PR QA without GitHub. Ad-hoc tasks run free-form instructions in a fresh worktree with the agent CLI you pick.
- **K9 Agent.** A chat agent in the app's Workbench reads tasks, logs, CI runs, and repository files, and acts on your behalf: enqueue work, fix CI, verify, hold, archive, or dispatch an ad-hoc task. It also drafts each project's shared document.
- **Drafts.** GitHub comments and close actions wait as drafts until you approve them.
- **Autonomy.** `manual`, `babysit`, or `autopilot`, set globally or per task.
- **Cleanup.** A finished task's Rex tab closes after it has been unchanged for `finished_tab_close_minutes`, and opening the task in Rex again resumes the agent session. Merged and closed items are archived and their worktrees and Rex tabs removed. A disk audit reports worktree, Simulator, and DerivedData usage.
- **Budgets.** Every API call is metered, and each provider channel can have a monthly budget with alerts and fallback.
