# K9

K9 is a local macOS orchestrator that turns GitHub pull requests, issues, and local branches into supervised coding-agent runs. It screens new work with inexpensive API calls, runs subscription agents (`claude`, `agy`, `codex`) in isolated git worktrees inside Rex terminal tabs, leases a dedicated iOS Simulator for iOS repositories, collects structured results with screenshots, and babysits pull requests until they can merge. You drive it from a native SwiftUI app, a terminal board, or the CLI.

![K9.app with the pull request queue and the inspector on a PR that is ready to merge, with its decision briefing, passed gates, and before and after Simulator screenshots](docs/screenshots/app-inspector.png)

## What K9 does

- **PR review and QA.** K9 screens new PRs and runs QA on the ones it accepts, in an isolated worktree: code review, the repository's checks, and for iOS repositories a Simulator build with before and after screenshots. The agent's small fixes are pushed to the PR once the quality gates pass. Someone else's PR that needs a product judgment from you, such as a new feature, runs first and then waits for your decision with its report and any screenshots.
- **Quality gates.** An independent verifier re-checks each result in a fresh agent context, and high-risk diffs also get an adversarial interrogation. An optional comment gate flags code comments, TODO markers, and lint suppressions that a change adds.
- **PR babysitting.** K9 fixes failing checks and merge conflicts, triages review threads, and merges the PR once you arm auto-merge and its checks pass.
- **Issues and feature requests.** K9 triages each issue, reproduces bugs with evidence, implements the fix and opens the PR, and gives feature requests a read-only evaluation.
- **Local branches and ad-hoc tasks.** Pre-PR QA for a local branch without GitHub, and free-form instructions in a fresh worktree.
- **K9 Agent.** A chat agent in the app that reads tasks, logs, CI runs, and repository files, and acts on your behalf: it does what the app's buttons and Settings do, including adding projects and repositories. It uses the skills you installed for your coding agents, and Settings > Skills picks which. It also runs commands on your Mac with your permissions and without asking first, unless you turn that off in Settings > General. Actions that reach GitHub, delete something or loosen settings wait until you confirm them in the conversation.
- **Agent memory.** K9 keeps short notes for each project on commands that failed and on what you tell agents, and gives them to later runs, so a known trap or a standing preference needs no repeating. It is on by default, and Settings > General turns it off.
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

- macOS 15 or later. The downloadable K9.app runs on Apple Silicon.
- `git` (from the Xcode Command Line Tools: `xcode-select --install`), and the GitHub CLI `gh`, signed in. All GitHub access goes through `gh`.
- Rex, with its `rex` CLI. K9.app finds it on its own; a server you start from a terminal needs `rex` on that terminal's `PATH`.
- At least one agent CLI on your login shell's `PATH`: `claude` (Claude Code) or `agy`. Ad-hoc tasks can also use `codex`.
- `rg` (ripgrep), used by the K9 Agent's repository search.
- For iOS repositories: Xcode with iOS Simulator runtimes.
- API keys or a ChatGPT Plus or Pro sign-in for the API channel, which screens and triages work and runs the K9 Agent.
- To run from source: [Bun](https://bun.sh) 1.4.1 or later, and Xcode and `xcodegen` to build the app.

The Setup Guide in K9.app and `k9 doctor` check this Mac for these tools.

## Install

### Download K9.app

1. Download `K9-<version>.dmg` from [GitHub Releases](https://github.com/ZingerLittleBee/K9/releases/latest).
2. Open the disk image and drag K9 to Applications.
3. Open K9 from Applications and confirm that you want to open an app downloaded from the internet. K9 is signed and notarized, so macOS shows no other warning.

Run K9 from Applications, not from the disk image or Downloads: the server it starts keeps running from the app's location, and updates replace the app in place. If K9 says it is running from a temporary location, quit it, move it to Applications in Finder, and open it from there.

K9.app bundles the `k9` server and command-line tool, so it needs no Bun. It starts the server on launch with the environment of your interactive login shell, so the server finds the same tools as your terminal. Rex starts agents with your login shell's environment but without its interactive configuration (such as `~/.zshrc`), so the agent CLIs must be on `PATH` from your login configuration: `~/.zprofile` for zsh, or outside `status is-interactive` blocks in fish.

To use `k9` in your own terminal, choose K9 > Install Command Line Tool…, which links `/usr/local/bin/k9` to the tool inside the app. Agents don't need the link. K9 checks for updates through Sparkle; choose K9 > Check for Updates… to check now. After an update, K9 restarts its server so that it runs the new version.

### From source

```bash
bun install
mkdir -p ~/.local/bin && ln -s "$PWD/bin/k9" ~/.local/bin/k9
make app            # optional: builds macos/build/K9.app
```

Agents call `k9 progress` from their Rex tab, so `k9` must be on `PATH`. See [Development](docs/development.md) for how a source checkout and its Debug app work together.

## Quick start

1. Open K9. It creates `~/.k9/` with a default `config.toml` and a `.env` file for API keys (mode 600), and opens the Setup Guide. The guide covers the next three steps (Check This Mac, Connect a Model, and Add a Repository) and then asks how much K9 should do on its own. Skip Setup closes it, and K9 > Setup Guide… reopens it. Without the app, `k9 config` creates the same files and prints both paths.
2. Check this Mac. The guide's Check This Mac step looks for Git, the GitHub CLI and its sign-in, Rex, a coding agent, ripgrep, and Xcode, and says how to fix what is missing. From a terminal, `k9 doctor` runs the same checks, plus the readiness of each API channel.
3. Connect a model. K9 calls it to screen PRs, triage issues, write summaries, keep notes for later agent runs, and run the K9 Agent; coding agents keep their own sign-in. Either sign in with ChatGPT (a ChatGPT Plus or Pro plan) in the Setup Guide, in the Subscriptions card in Settings > API Providers, or with `k9 login`, or use an Anthropic or Gemini API key. Paste a key in the Setup Guide or in the API Key field of a channel's editor in Settings > API Providers, and K9 saves it to `~/.k9/.env`. You can also add keys to that file yourself, for example `ANTHROPIC_API_KEY=…` and `GEMINI_API_KEY=…`. Keys exported in your shell configuration work too, because K9.app starts the server with your login shell's environment and `k9` passes on the environment of its terminal. A key in `.env` wins over an exported one and works however the server was started, so prefer `.env`.
4. Add a repository: pick a local clone in the Setup Guide, or add a project and its repositories under Settings > Projects or in `config.toml` (see [Projects](docs/projects.md)).
5. Give K9 work: `k9 pr 123`, `k9 issue 45`, or `k9 local my-branch`. With `auto_poll_github` on (the default), K9 picks up PRs and issues opened after it first polls a repository. Items that were already open are left alone until you enqueue them this way or with Enqueue PR or Issue in the app; the server log says how many it left alone.

Open K9.app from Applications or with `k9 app`, or open the terminal board with `k9`. To use `k9 doctor`, `k9 login`, and the other commands with the downloaded app, install the command-line tool first ([Install](#download-k9app)).

## Documentation

- [How K9 works](docs/how-it-works.md): the server, the API dispatcher, Rex, and what each workflow does.
- [The macOS app](docs/macos-app.md): building and opening K9.app, the Setup Guide, its views, and pointing it at another `K9_HOME`.
- [The terminal board](docs/terminal-board.md): tabs and keyboard shortcuts.
- [CLI](docs/cli.md): every `k9` command, and how it picks a repository.
- [Projects](docs/projects.md): repositories, task ids, the shared project document, and what happens when you add a repository.
- [Configuration](docs/configuration.md): `config.toml` keys for autonomy, API providers and the ChatGPT sign-in, agent engines, Simulators, and the build cache, and the files under `~/.k9/`.
- [The hub](docs/hub.md): the runs of all your machines on a web page, through your own Cloudflare account.
- [API provider billing](docs/api-billing.md): metering, prices, and monthly budgets.
- [Demo mode](docs/demo-mode.md): K9 on generated data, for screenshots and walkthroughs.
- [Development](docs/development.md): running K9 from a checkout, and the Debug app.
- [Releasing](docs/releasing.md): building, notarizing, and publishing K9.app with `make publish`, and the third-party notices.

## Acknowledgements

K9 builds on [Ghostty](https://ghostty.org) (through [libghostty-spm](https://github.com/Lakr233/libghostty-spm)) for its terminals, [Sparkle](https://sparkle-project.org) for updates, [Bun](https://bun.sh) for the server and CLI, and [Ink](https://github.com/vadimdemedes/ink) for the terminal board. The agent logos come from [Lobe Icons](https://github.com/lobehub/lobe-icons) and are trademarks of their owners.

The licenses of all the third-party software K9.app ships are in `K9.app/Contents/Resources/ThirdPartyNotices.txt`, which opens from Settings > App > Acknowledgements. They cover the libraries and fonts Ghostty links, Bun's JavaScriptCore (WebKit) and TinyCC, which are under the LGPL, and the npm packages in the `k9` tool.

## License

K9 is released under the [MIT License](LICENSE).
