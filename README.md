# K9

K9 is a local macOS orchestrator that turns GitHub pull requests, issues, and local branches into supervised coding-agent runs. It screens new work with inexpensive API calls, runs subscription agents (`claude`, `agy`, `codex`) in isolated git worktrees inside Rex terminal tabs, leases a dedicated iOS Simulator for iOS repositories, collects structured results with screenshots, and babysits pull requests until they can merge. You drive it from a native SwiftUI app, a terminal board, or the CLI.

![K9.app with the pull request queue and the inspector on a PR that is ready to merge, with its decision briefing, passed gates, and before and after Simulator screenshots](docs/screenshots/app-inspector.png)

## What K9 does

- **PR review and QA.** K9 screens new PRs and runs QA on the ones it accepts, in an isolated worktree: code review, the repository's checks, and for iOS repositories a Simulator build with before and after screenshots. The agent's small fixes are pushed to the PR once the quality gates pass.
- **Quality gates.** An independent verifier re-checks each result in a fresh agent context, and medium- or high-risk diffs also get an adversarial interrogation.
- **PR babysitting.** K9 fixes failing checks and merge conflicts, triages review threads, and merges the PR once you arm auto-merge and its checks pass.
- **Issues and feature requests.** K9 triages each issue, reproduces bugs with evidence, implements the fix and opens the PR, and gives feature requests a read-only evaluation.
- **Local branches and ad-hoc tasks.** Pre-PR QA for a local branch without GitHub, and free-form instructions in a fresh worktree.
- **K9 Agent.** A chat agent in the app that reads tasks, logs, CI runs, and repository files, and acts on your behalf.
- **Control and cost.** `manual`, `babysit`, or `autopilot` autonomy, GitHub comments held as drafts until you approve them, and every API call metered against an optional monthly budget.

[How K9 works](docs/how-it-works.md) describes each workflow and the architecture in detail.

## Screenshots

These screenshots come from [demo mode](docs/demo-mode.md), which runs K9 on generated data.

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
3. Add a project and its repositories in K9.app under Settings > Projects, or in `config.toml` (see [Projects](docs/projects.md)).
4. Open the app with `k9 app`, or the terminal board with `k9`.
5. Give K9 work: `k9 pr 123`, `k9 issue 45`, or `k9 local my-branch`. With `auto_poll_github` on (the default), new PRs and issues are picked up on their own.

## Documentation

- [How K9 works](docs/how-it-works.md): the server, the API dispatcher, Rex, and what each workflow does.
- [The macOS app](docs/macos-app.md): building and opening K9.app, its views, and pointing it at another `K9_HOME`.
- [The terminal board](docs/terminal-board.md): tabs and keyboard shortcuts.
- [CLI](docs/cli.md): every `k9` command, and how it picks a repository.
- [Projects](docs/projects.md): repositories, task ids, and the shared project document.
- [Configuration](docs/configuration.md): `config.toml` keys for autonomy, risk, API providers, agent engines, Simulators, and the build cache, and the files under `~/.k9/`.
- [API provider billing](docs/api-billing.md): metering, prices, and monthly budgets.
- [Demo mode](docs/demo-mode.md): K9 on generated data, for screenshots and walkthroughs.
