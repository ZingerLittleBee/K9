# Changelog

All notable changes to K9 are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and K9 uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- New comments from other people on tracked PRs and issues, including reviews and inline review comments, are shown in K9.app and the terminal board: an unread count on task rows, a blue dot on the Pull Requests and Issues sidebar rows, a Comments filter sorted by the latest comment, and a Comments card in the inspector. K9 refreshes them on every tick for every open item it tracks, and they count as read once you view them in the inspector or the reader.
- A Setup Guide in K9.app that opens while setup is incomplete and walks through checking this Mac, connecting a model, adding the first repository and picking an autonomy level. It reopens from K9 > Setup Guide…, Settings > General or Finish Setup in the sidebar. `k9 doctor` checks Git, the GitHub CLI and its sign-in, Rex, the coding agents, ripgrep, Xcode and each API channel's readiness from a terminal.
- Sign in with ChatGPT (ChatGPT Plus or Pro) for the API channel, with `k9 login` and `k9 logout`, the Setup Guide, and a Subscriptions card in Settings > API Providers. A signed-in channel (`auth = "subscription"`) screens, triages and runs the K9 Agent on your ChatGPT plan, and records its tokens at no cost and without a budget. The credential is stored in `~/.k9/auth.json`.
- API keys can be saved from K9.app, in the Setup Guide or in the API Key field of a channel's editor in Settings > API Providers, and K9 writes them to `~/.k9/.env`. Test Connection in the Setup Guide sends one request through a channel to check it.
- The K9 Agent can do what K9.app does: merge, close and restack PRs, create a PR from a fix, publish, rewrite or dismiss drafts, reply to review threads, start previews, install on a device, and clean up disk, and it changes what Settings changes, including creating projects, adding repositories, API providers, engines and Simulators, and editing a project's shared document. It merges, closes, publishes or removes something only when you ask for that action.

### Changed

- Agents shoot a before screenshot of each existing screen a visual change touches when no earlier run has one: a fix run before it edits, and QA, verification, follow-up and CI-fix runs from the base branch in a scratch worktree. Every prompt lists the before shots and pairs that earlier runs recorded, including reproduction shots, so agents pair the same screen and flow across runs, and a brand-new screen gets a `baseline_skip_reason` instead of a before shot. The verifier also sees an earlier run's verdict that the change is not visual, and explains when it disagrees.
- iOS runs set the Simulator to light appearance and the language of `report_language` before the first screenshot, and web runs keep the viewport, color scheme and locale fixed, so before and after shots match.
- K9 writes `screenshots.json` to each run directory with the screenshots, before and after pairs and checks to show, and K9.app and the HTML report read it. The inspector shows only the pairs agents recorded, then the unpaired before, after and other shots in labeled groups, and says when a visual change has no before screenshot.

### Fixed

- Before and after pairs from an earlier run no longer disappear when a later run, such as a verification, records none, and each pair shows the images of the run that recorded it even after a later run reuses the file names.
- A PR opened from an issue, or an open PR that K9 links to an issue it reproduced, now gets the issue's before screenshots and recorded pairs.
- Images that no result lists, such as setup shots, are no longer shown as after screenshots in the report and as before screenshots in K9.app, and K9.app no longer pairs unrelated shots by position.
- K9.app no longer fails to load a run result whose check has a phase it does not know.
- A run that fails to launch is recorded in the task's decision log and notifies you (`[notifications] macos_popup`). Runs other than follow-ups are retried with a delay, up to the task's retry limit, instead of failing the task at once, and a reproduced issue whose fix run never started is advanced again after a follow-up.
- A server started from source no longer fails a run when a prompt template uses a placeholder it does not provide yet: it renders the template it read at startup and logs that it needs a restart.
- The Workbench notice shown when the K9 Agent pauses after a long run of tool calls no longer says it stopped after 12 tool steps, which did not match the actual limit.
- Babysitting no longer starts a CI fix over at round 1 after a round ends without fixing CI, which repeated the same fix run for hours when GitHub cancelled a PR's checks during a runner outage. Rounds started on later polls now count toward the PR's round limit (five unless a CI fix you started set another), the count starts over when CI passes with no conflicts left, the PR gets commits that K9 did not push or you start a CI fix, and once the rounds are used up K9 waits and records why in the decision log. Stop Auto-Fix also keeps babysitting from starting the fix again and cancels an armed auto-merge once CI fails or the PR has conflicts. Pressed while a round runs, it leaves the PR waiting for your decision instead of marking it taken over and fixed when K9 made no fixes on it. A PR whose last run failed or stalled, including a run you stopped, is no longer fixed again on its own until it gets commits that K9 did not push.

## [0.1.0] - 2026-12-15

### Added

- First public release of K9, a local macOS board and orchestrator that automates GitHub pull request and issue work, released under the MIT License.
- `k9 server`, a persistent local backend on Bun and SQLite that serves clients over a Unix domain socket, and `k9`, a terminal board built with Ink.
- K9.app, a native SwiftUI client with an inspector, decision briefs, an embedded iOS Simulator panel and a Simplified Chinese localization.
- Projects that group several repositories with a shared project document (`PROJECT.md`) for project-specific agent guidance, edited in Settings > Projects or in `~/.k9/config.toml`.
- Pull request review, Simulator QA, CI fixes, merge conflict resolution and auto-merge, plus issue triage, bug reproduction, fixes and feature evaluations, carried out by `agy`, `claude` or `codex` agents in Rex terminals on isolated Git worktrees.
- Issue and PR comments as agent context, and follow-ups on new comments from other people: an evaluated feature request is re-assessed, an issue waiting for more information is triaged again, and a reviewed PR is re-checked without changing code (`[autonomy] auto_followup_new_comments`).
- Agent prompts that fit any repository: agents take build and test commands from the repository's own instructions and the project document, and follow its commit message and PR title style. iOS repositories get builds and screenshots on a Simulator that K9 leases to each task, and Install on iPhone runs the repository's `device_install_command`.
- Web repositories (`platform = "web"`): each task gets its own port, agents verify changes in a browser and capture screenshots, and the app shows the task's dev server live in a preview panel. K9 starts it with the repository's `preview_command`, from the app or with `k9 preview start`.
- A baseline for each repository: K9 handles only PRs and issues opened after it first polls the repository, and a repository added in Settings is polled right away. Items that were already open wait until you enqueue them.
- Quality gates, risk-gated interrogation, an optional comment gate (`[autonomy] comment_gate`, off by default), and GitHub comments and closes that wait as drafts until you approve them.
- Agent reports, decision briefs and K9 Agent replies in English by default, or in Simplified Chinese with `report_language = "zh-CN"` or Settings > General.
- Workbench, a conversation with the K9 Agent that can read CI and repositories, create issues, dispatch ad-hoc tasks and accept images and files.
- Metering of API provider calls with per-provider prices, monthly budgets and spend in Settings > API Providers.
- Live Rex terminals streamed into the app through libghostty, with terminal appearance settings.
- Rex tabs of finished tasks close once they have been unchanged for `finished_tab_close_minutes` (30 by default, also in Settings > General), and opening the task in Rex again resumes its recorded agent session or starts a new one when no record exists.
- Demo mode (`k9 demo`, from a source checkout), which runs the server, app and terminal board on generated data without external calls.
- A Developer ID signed and notarized disk image for Apple Silicon, with the `k9` command-line tool bundled in the app and automatic updates through Sparkle.
- Licenses of the bundled third-party software in Settings > App > Acknowledgements, and copyright and credits in About K9.
