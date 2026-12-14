# K9

K9 is a local macOS orchestrator that turns GitHub pull requests, issues, and local branches into supervised coding-agent runs. It screens new work with inexpensive API calls, runs subscription agents (`claude`, `agy`, `codex`) in isolated git worktrees inside Rex terminal tabs, leases a dedicated iOS Simulator for iOS repositories, collects structured results with screenshots, and babysits pull requests until they can merge. You drive it from a native SwiftUI app, a terminal board, or the CLI.

![K9.app with the pull request queue and the inspector on a PR that is ready to merge, with its decision briefing, passed gates, and before and after Simulator screenshots](docs/screenshots/app-inspector.png)

## What K9 does

- **PR review, QA, and takeover.** K9 screens each new PR from its metadata and diff (`proceed`, `needs_decision`, `close_recommended`, `security_blocked`, or `on_hold`). An accepted PR gets a QA run: code review, a build-file audit, the repository's checks, a Simulator build with before and after screenshots for iOS repositories, and small fixes the agent commits in the worktree ("took over and fixed"), which K9 pushes to the PR once the quality gates pass. Draft PRs are put on hold, and your own PRs are tracked without running.
- **Quality gates.** An independent verifier re-checks the result in a fresh agent context (`PASS`, `PASS+NOTES`, or `FAIL`). Diffs rated medium or high risk (the agent's rating, raised to at least the floor that `[risk]` paths and changed lines set) also get an adversarial interrogation. Gate findings are queued as fixes, and `k9 reflect` distills recurring lessons from task history.
- **PR babysitting.** K9 works on a PR's most important blocker first: merge conflicts, then review threads, failing checks, and the merge gate. It fixes CI failures and conflicts, triages review threads (fix, dismiss, or ask), approves pending workflow runs, arms auto-merge, and restacks stacked PRs.
- **Issues.** Each issue is triaged to reproduce, evaluate as a feature, ask for more information, wait for your decision, or go on hold. K9 detects related PRs and existing fixes first. A reproduction run captures evidence and screenshots. A fix run implements the change on a branch, and once the quality gates pass K9 pushes it and opens the PR.
- **Feature evaluations.** A read-only assessment recommends accept, defer, or reject. You can follow up in chat, ask for a hands-on test, and approve the implementation.
- **Local branches and ad-hoc tasks.** `k9 local <branch>` runs pre-PR QA without GitHub. Ad-hoc tasks run free-form instructions in a fresh worktree with the agent CLI you pick.
- **K9 Agent.** A chat agent in the app's Workbench reads tasks, logs, CI runs, and repository files, and acts on your behalf: enqueue work, fix CI, verify, hold, archive, or dispatch an ad-hoc task. It also drafts each project's shared document.
- **Drafts.** GitHub comments and close actions wait as drafts until you approve them.
- **Autonomy.** `manual`, `babysit`, or `autopilot`, set globally or per task.
- **Cleanup.** Merged and closed items are archived and their worktrees and Rex tabs removed. A disk audit reports worktree, Simulator, and DerivedData usage.
- **Budgets.** Every API call is metered, and each provider channel can have a monthly budget with alerts and fallback.

## Screenshots

These screenshots come from [demo mode](#demo-mode), which runs K9 on generated data.

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/screenshots/app-pull-requests.png" alt="The pull request queue with the inspector on a PR whose agent waits for a confirmation in Rex">
      <br><b>Pull Requests.</b> The queue across projects. This agent waits for your answer in its Rex tab.
    </td>
    <td width="50%" valign="top">
      <img src="docs/screenshots/app-in-progress.png" alt="The In Progress list with a running QA run on an iPhone 17 Pro and its first Simulator screenshot">
      <br><b>In Progress.</b> Running and queued work with live progress, CI state, and the first Simulator screenshot.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/screenshots/app-agent-transcript.png" alt="The Agent Follow-up tab with a run transcript, grouped tool calls, and the follow-up composer">
      <br><b>Agent Follow-up.</b> The run's transcript with grouped tool calls, and a composer for follow-up instructions.
    </td>
    <td width="50%" valign="top">
      <img src="docs/screenshots/app-workbench.png" alt="A K9 Agent conversation in the Workbench that monitors the CI fix loop on PR 470">
      <br><b>Workbench.</b> A K9 Agent conversation that watches the CI fix loop on a PR and reports back.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/screenshots/app-live-rex.png" alt="Live Rex with an agent's terminal tab and the Live Simulator panel">
      <br><b>Live Rex.</b> The agent's terminal tab inside the app, next to the Live Simulator panel.
    </td>
    <td width="50%" valign="top">
      <img src="docs/screenshots/app-api-usage.png" alt="Settings with API providers, monthly budgets, and 30 days of usage by provider and purpose">
      <br><b>API Providers.</b> Provider channels with monthly budgets, and usage by day and purpose.
    </td>
  </tr>
  <tr>
    <td colspan="2">
      <img src="docs/screenshots/tui.png" alt="The terminal board with the PR queue and the inspector on a finished PR">
      <br><b>Terminal board.</b> The queue and the inspector in the terminal.
    </td>
  </tr>
</table>

## How it works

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
- **Rex** is the execution layer. Each run is a Rex tab that starts an agent CLI in a git worktree with a prompt rendered from `prompts/` (`prompts/generic/` for generic repositories). The agent reports progress with `k9 progress` and writes `result.json`, which K9 turns into an HTML report.
- **Clients**: the macOS app (`K9.app`), the Ink terminal board (`k9`), and the CLI. Stopping the server with `k9 server stop` closes every connected board.

## Requirements

- macOS 15 or later.
- [Bun](https://bun.sh).
- `git`, and the GitHub CLI `gh`, signed in. All GitHub access goes through `gh`.
- Rex, with its `rex` CLI on `PATH`.
- At least one agent CLI: `claude` (Claude Code) or `agy`. Ad-hoc tasks can also use `codex`.
- `rg` (ripgrep), used by the K9 Agent's repository search.
- For iOS repositories: Xcode with iOS Simulator runtimes.
- To build the app: Xcode and `xcodegen`.
- API keys for the provider channels you configure.

## Install

From a checkout of this repository:

```bash
bun install
mkdir -p ~/.local/bin && ln -s "$PWD/bin/k9" ~/.local/bin/k9
make app            # optional: builds macos/build/K9.app
```

Agents call `k9 progress` from their Rex tab, so `k9` must be on `PATH`.

## Quick start

1. Run `k9 config` once. It creates `~/.k9/` with a default `config.toml` and a `.env` template (mode 600), and prints both paths.
2. Add your keys to `~/.k9/.env`, for example `ANTHROPIC_API_KEY=…` and `GEMINI_API_KEY=…`. Keys exported in the shell that starts the server (when you run `k9`) work too, but a server that K9.app starts does not see shell exports, so prefer `.env`.
3. Add a project and its repositories in K9.app under Settings > Projects, or in `config.toml` (see [Projects](#projects)).
4. Open the app with `k9 app`, or the terminal board with `k9`.
5. Give K9 work: `k9 pr 123`, `k9 issue 45`, or `k9 local my-branch`. With `auto_poll_github` on (the default), new PRs and issues are picked up on their own.

## Demo mode

Demo mode runs the real server, app, and terminal board on generated data, which makes it suitable for screenshots and walkthroughs.

```bash
k9 demo                      # reseed ~/.k9-demo and start its server
K9_HOME=~/.k9-demo k9        # open the terminal board on it
k9 demo --app --lang en      # reseed, then open K9.app on it (quit K9.app first)
k9 demo stop                 # stop the demo server
```

- **What you see.** A fictional company, Fernleaf, with two projects: Sprout (an iOS app and its Go API) and Fernleaf Web. About 30 PRs, issues, feature evaluations, and local tasks in every state, with agent transcripts, reports, Simulator screenshots, decision briefs, drafts, K9 Agent sessions, replayed Live Rex terminals, leased Simulators, 30 days of API usage, and a server log. Timestamps are relative to the moment of seeding.
- **What it never does.** The demo server makes no `gh`, `git`, `rex`, `xcrun`, agent, API, or notification calls, and its poll tick only refreshes the sync time. Browsing works, and so does a fixed set of edits: filters, settings values, project documents, autonomy levels, switching providers and engines, pausing polling, dismissing drafts, and renaming or archiving K9 Agent sessions. Everything else answers `K9 demo mode: <action> is unavailable`, including running, merging, holding, or archiving tasks, sending K9 Agent messages, and adding or removing projects, repositories, providers, or engines.
- **Where it lives.** `--home PATH` picks another demo home. Worktree paths, agent transcripts, and terminal screens are generated under the demo home, so for screenshots pick one outside your user folder, such as `--home /Users/Shared/k9`, to keep your user name out of them. K9 refuses a path that overlaps `~/.k9` or your `K9_HOME`, a non-empty directory that is not a demo home, and a path whose socket would exceed the 104-byte Unix socket limit. A demo home is marked by its `demo.json`, and the switch is that file, not a flag.
- **The app.** `--app` opens `macos/build/K9.app` with `K9_HOME` set to the demo home. Live Rex replays recorded terminal screens, and the Simulator panel shows still screens. `--lang` sets the app language, for example `en` or `zh-Hans`.
- **Regenerating Simulator screens.** The Sprout screens in `src/demo/assets/` are rendered from `src/demo/screens/*.html` with headless Chrome: `bun src/demo/screens/render.ts [name…]`. Set `K9_DEMO_CHROME` to use another Chrome binary.

## The macOS app

`k9 app` opens `macos/build/K9.app` and builds it first when it is missing (`--rebuild` forces a build). `make app` builds it, `make run-app` builds if needed and opens it, and `make clean-app` removes the build. The app is available in English and Simplified Chinese.

- **Sidebar**: Workbench (K9 Agent), In Progress, Pull Requests, Issues, Feature Evaluation, Local Branches, Decisions & Inbox, Live Rex, Runtime & Logs, and Settings.
- **Inspector**: the Overview tab shows status, progress, checks, screenshots, the decision brief, fixes, CI, and review threads. The Agent Follow-up tab shows each run's transcript and lets you send follow-up instructions with images.
- **Live Rex**: the agent terminals, embedded with Ghostty, next to the Simulator the task leased.
- **Settings**: General, Projects, Repository, Autonomy, API Providers, Rex Engines, Simulators & Build, Terminal Appearance, and App.

The app reads `K9_HOME` from its own environment. `open` does not pass your shell's environment, and neither does `k9 app`, so to point the app at another home, quit K9.app and use `open --env K9_HOME=/path/to/home macos/build/K9.app`. When the app is already running, `open` brings that instance forward and ignores `--env`.

## The terminal board

`k9` opens an Ink board with four tabs: PRs, Issues (every other task kind), Decisions & Inbox, and Runtime & Logs. A side inspector shows the selected task or draft. For side-by-side list and inspector, use a terminal at least 108 columns wide.

| Key | Action |
|---|---|
| `1`–`4`, Tab | Switch tab |
| `j`/`k`, ↑/↓ | Move the selection |
| `f` | Cycle the filter: active, needs decision, running, ready, archived |
| `/` | Search by id, title, author, status, summary, or repository |
| `v`, Enter | Full-screen reader: summary, fixes, checks, details, draft comment |
| `l` | Live preview of the task's Rex tab |
| `n` | Enqueue a PR or issue |
| `y` | Run the task now |
| `r` | Rerun the task |
| `K` | Kill the task |
| `x` | Skip (archive) the task |
| `a` / `d` | Approve or dismiss the selected draft |
| `o` | Open the HTML report |
| `b` | Open the PR or issue on GitHub |
| `p` / `e` | Cycle the active API provider or Rex engine (saved to `config.toml`) |
| `t` | Run a poll tick now |
| `g` | Run cleanup |
| Space | Pause or resume polling (until the server restarts) |
| `?` | Help |
| `q`, Ctrl+C | Close the board (the server keeps running) |

## CLI

| Command | What it does |
|---|---|
| `k9` | Open the terminal board |
| `k9 app [--rebuild]` | Open K9.app, building it first when it is missing |
| `k9 server start` / `stop` / `status` / `logs` | Manage the server. `status` prints projects, providers, engines, the queue, and Simulators. `logs` prints the last 60 log lines. |
| `k9 pr <number> [--repo KEY] [--engine NAME]` | Screen and enqueue a PR |
| `k9 issue <number> [--repo KEY] [--engine NAME]` | Triage and enqueue an issue |
| `k9 local <branch> [--repo KEY] [--engine NAME] [--guidance TEXT]` | Enqueue a local branch for pre-PR QA |
| `k9 run <task_id> [--engine NAME]` | Run a task that is not running, such as one waiting for your decision |
| `k9 babysit <task_id>` | Run one babysitting step on a PR task |
| `k9 progress <task_id> <percent> <step…>` | Report progress (agents call this) |
| `k9 open <task_id>` | Open a task's HTML report |
| `k9 approve <draft_id>` | Publish a pending comment or close draft |
| `k9 projects [--json]` | List projects, repositories, document paths, and config problems |
| `k9 gc` | Archive merged and closed items and remove their worktrees and Rex tabs (works without the server) |
| `k9 audit-disk` | Report worktree, Simulator, and DerivedData disk usage |
| `k9 reflect` | Distill recurring lessons from task history into `~/.k9/lessons.json` |
| `k9 config` | Print config and secrets paths, projects, providers, engines, and build cache paths |
| `k9 demo [--home PATH] [--app] [--lang CODE]` / `k9 demo stop [--home PATH]` | Run or stop [demo mode](#demo-mode) |
| `k9 help` | Print usage |

`k9 pr`, `k9 issue`, and `k9 local` pick the repository from `--repo` (a repository key or `owner/name`), else from the checkout or worktree root that contains the current directory, else the only configured repository. With several repositories and none of these, the command fails and lists the configured keys. `--engine` names an engine from `[executor.engines]`.

## Projects

One K9 server manages several projects. A project groups related repositories (for example an app and its backend) and owns a shared Markdown document that tells agents what the product is and how the repositories relate. Edit projects in K9.app under Settings > Projects, or as tables in `~/.k9/config.toml`:

```toml
[projects.sprout]
name = "Sprout"
description = "Plant care app"

[projects.sprout.repos.sprout-ios]
repo = "acme/sprout-ios"
repo_path = "~/Developer/sprout-ios"
worktree_root = "~/.k9/worktrees/sprout-ios"
base_branch = "main"
role = "iOS app"
description = "SwiftUI client"
platform = "ios"
legacy_task_ids = true

[projects.sprout.repos.sprout-api]
repo = "acme/sprout-api"
repo_path = "~/Developer/sprout-api"
platform = "generic"
```

- **Ids and keys**: project ids and repository keys match `^[a-z0-9][a-z0-9-]{0,31}$`. Repository keys are unique across the whole instance and never change, because task ids contain them.
- **Repository fields**: `repo` and `repo_path` are required. Defaults: `worktree_root = "~/.k9/worktrees/<key>"` (under `K9_HOME`), `base_branch = "main"`, `platform = "generic"`, empty `role` and `description`. A project's `name` defaults to its id.
- **Platform**: `ios` uses the Simulator-based prompts and leases a Simulator. `generic` uses stack-neutral prompts that follow the repository's own build and test instructions and never leases a Simulator. The `ios` prompts in `prompts/*.md` were written against one app's tooling (for example `make check-invariants`), so review them before you point K9 at another iOS app.
- **Task ids**: the repository flagged `legacy_task_ids = true` (at most one) keeps short ids such as `pr-12`. Every other repository appends its key: `pr-12@sprout-api`, `issue-7@sprout-api`. Local branches, ad-hoc tasks, and feature evaluations use `local-<branch>`, `local-adhoc-<slug>-<n>`, and `eval-<slug>-<n>`.
- **Shared document**: `~/.k9/projects/<id>/PROJECT.md`, never inside a checkout. Agents receive it in a generated project context block together with a table of the project's repositories. The first 16,000 characters are inlined; text inside HTML comments is not sent. The K9 Agent can draft it for you.
- **Single-repository config**: a `config.toml` with root `repo`, `repo_path`, and `worktree_root` keeps working unchanged as one implicit `ios` project. The first project edit in Settings rewrites it into `[projects.*]` tables and keeps a copy as `config.toml.pre-projects`.
- **Invalid entries**: entries K9 cannot use (for example a malformed id or key, a duplicate key or GitHub repository, overlapping paths, or `legacy_task_ids` on two repositories) are skipped and reported as config problems by `k9 projects` and `k9 server status`. The server keeps running.
- **Base branch**: set `base_branch` for a repository whose default branch is not `main`. In a single-repository config this is the root `base_branch` key.
- **Renamed repositories**: after a repository is renamed or transferred on GitHub, keep its old `owner/name` in `config.toml`. K9 keeps working through GitHub's redirect and stores task URLs under the configured name. Do not point a key that has tasks at another repository; add that repository under a new key.

## Configuration

Everything K9 stores lives under `~/.k9/`, or under `K9_HOME` when that variable is set, except the Xcode build cache (see `[build_cache]`). Most settings can be edited in K9.app under Settings, which rewrites `config.toml` in place.

### `config.toml`

| Key | Default | Meaning |
|---|---|---|
| `max_concurrency` | `2` | Tasks running or awaiting input at the same time |
| `poll_interval_seconds` | `120` | Poll tick interval, at least 15. Takes effect when the server restarts. |
| `stall_timeout_minutes` | `30` | Idle time before a run is retried or marked stalled |
| `draft_only` | `true` | Hold review-thread replies as drafts instead of publishing them |
| `auto_poll_github` | `true` | Pick up new PRs and issues on every tick |
| `report_language` | `"zh-CN"` | Language of agent reports and briefs (`zh-CN` or `en`) |
| `[notifications] macos_popup` | `true` | macOS notifications for screening results, decisions, failures, and budget alerts |
| `[pr_policy] self_authors` | repository owners | GitHub logins whose PRs count as your own |
| `[pr_policy] self_pr_mode` | `"track_only"` | `track_only` shows your own PRs without running them, `ignore` skips them, `auto` treats them like any other PR |

**`[autonomy]`**

| Key | Default | Effect |
|---|---|---|
| `default_level` | `"babysit"` | `manual`, `babysit`, or `autopilot`; tasks can override it |
| `auto_fix_ci_and_conflicts` | `true` | Fix failing checks and merge conflicts while babysitting |
| `auto_triage_review_threads` | `true` | Triage review threads while babysitting |
| `auto_advance_reproduced_issue` | `false` | Start the fix as soon as a bug is reproduced (always on in autopilot) |
| `auto_verify_after_qa` | `true` | Run the independent verifier after QA (skipped for docs-only diffs) |
| `auto_interrogate_high_risk` | `true` | Interrogate medium- and high-risk diffs |
| `auto_fix_gate_findings` | `true` | Queue fixes for verifier and interrogation findings |
| `auto_ship_after_gates` | `true` | Ship once the gates pass |
| `require_independent_verifier` | `false` | Block every merge K9 performs, at any autonomy level, until a passing verifier verdict covers the head commit. In autopilot it also starts the verifier. |
| `verifier_harness` | `"claude"` | Engine used for verifier runs |
| `auto_restack_children` | `true` | Restack stacked child PRs |

**`[risk]`**: `high_paths` (glob list; defaults cover `.github/**`, `scripts/**`, `Makefile`, `project.yml`, `**/Package.swift`, entitlements, and similar), `medium_changed_lines` (`400`), and `high_changed_lines` (`1500`).

**`[dispatcher]`**: `active_provider`, `fallback_providers` (tried in order), `effort` (`low`, `medium`, `high`, `xhigh`, or `max`; default `medium`), and one `[dispatcher.providers.<name>]` table per channel:

| Key | Meaning |
|---|---|
| `type` | `anthropic`, `gemini`, or `openai` (any OpenAI-compatible `/chat/completions` endpoint) |
| `model` | Model id, required |
| `api_key_env` | Name of the variable that holds the key, read from `.env` or the environment |
| `base_url` | Optional. For `anthropic`, the full Messages URL (for example `https://proxy.example.com/v1/messages`); for `openai`, the base before `/chat/completions` (for example `https://llm.example.com/v1`); for `gemini`, the base before `/models/<model>:generateContent` |
| `monthly_budget_usd`, `*_usd_per_mtok` | See [API provider billing](#api-provider-billing) |

The K9 Agent runs on `anthropic` and `gemini` channels. A channel is skipped when its key is missing or its budget is used up.

**`[executor]`**: `active_engine`, `fallback_engines` (tried in order when the active engine's command is missing or Rex cannot open its tab, and by automatic retries), `effort` (default `high`, passed to the agent as `--effort`), and one `[executor.engines.<name>]` table per agent CLI with `command`, `args`, and `prompt_mode` (`positional` appends the prompt, `flag_i` passes it with `-i`). The default config defines `agy` and `claude`, both with `--dangerously-skip-permissions`.

**`[simulators]`**: `udids` and `names` pick the Simulator pool. When neither matches a device, K9 picks up to `max(2, max_concurrency)` available iPhones (only those whose name contains "Heeler", when there are any). If the pool then has no iPad, K9 adds one. Simulators are only used when a repository has `platform = "ios"`.

**`[build_cache]`**: `enabled` (`true`), `root` (`~/.k9/cache` in your home folder, also when `K9_HOME` is set), `device_derived_path` (`<root>/derived-device`), and `enable_cas` (`true`, shares an Xcode compilation cache between Simulator builds).

### API provider billing

K9 meters every call it makes through an API channel (`[dispatcher.providers.<name>]`) and can cap each channel's monthly spend. Edit the fields in K9.app under Settings > API Providers, or in `config.toml`:

```toml
[dispatcher.providers.claude]
type = "anthropic"
model = "claude-opus-5-5"
api_key_env = "ANTHROPIC_API_KEY"
monthly_budget_usd = 50

[dispatcher.providers.relay]
type = "openai"
model = "relay-large"
api_key_env = "RELAY_API_KEY"
base_url = "https://llm.example.com/v1"
monthly_budget_usd = 20
input_usd_per_mtok = 0.8
output_usd_per_mtok = 3.2
cache_read_usd_per_mtok = 0.08
```

- **Keys**: all optional. `monthly_budget_usd` is greater than 0. `input_usd_per_mtok`, `output_usd_per_mtok`, `cache_read_usd_per_mtok`, and `cache_write_usd_per_mtok` are USD per million tokens, 0 or more.
- **Cost**: each call is priced from the built-in pi-ai price list for the channel's `type`, matched by its exact `model` id. Each price key you set overrides that field only. Cache prices fall back to the list price, or 0 when the model is not listed. A model that is not listed records tokens without a cost unless both `input_usd_per_mtok` and `output_usd_per_mtok` are set, and calls without a cost do not count toward the budget.
- **Budget**: spend counts per calendar month in the server's local time. K9 logs a warning, plus a macOS notification when notifications are on, at 80% and at 100% of the budget, once each per month. Changing the budget re-arms them.
- **Exhausted channels**: a channel at or over its budget is skipped. Dispatcher calls use the next channel in the fallback order, and the K9 Agent picks the next usable channel at its next launch. Raising or removing the budget makes the channel usable again.
- **Estimates**: spend comes from K9's own ledger, not from the provider, and can differ from the provider's invoice. Set price overrides for OpenAI-compatible endpoints and other channels whose prices differ from the list.
- **Ledger**: one row per model call in the `api_usage` table of `~/.k9/state.db`. Calls whose response K9 rejects are still recorded; requests that fail before a billed response are not. Renaming a channel in Settings moves its history; a removed channel keeps it.
- **Where to see it**: Settings > API Providers, each K9 Agent session header, and the task Inspector.

### Files

| Path | Contents |
|---|---|
| `config.toml` | The configuration above |
| `.env` | API keys (mode 600). Never passed to agent runs. |
| `state.db` | Tasks, runs, drafts, Simulator leases, K9 Agent sessions, and the API usage ledger |
| `projects/<id>/PROJECT.md` | Shared project documents |
| `runs/<task_id>/` | `PROMPT.md`, `result.json`, `progress.json`, screenshots, attachments, earlier runs under `history/`, and the `index.html` report |
| `runtime/` | `k9.sock`, `k9.pid`, and `server.log` |
| `worktrees/<key>/` | Default worktree root for each repository |
| `workbench/images/` | Images attached to K9 Agent sessions |
| `lessons.json` | Lessons written by `k9 reflect` |
