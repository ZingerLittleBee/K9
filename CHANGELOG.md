# Changelog

All notable changes to K9 are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and K9 uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- First public release of K9, a local macOS board and orchestrator that automates GitHub pull request and issue work.
- `k9 server`, a persistent local backend on Bun and SQLite that serves clients over a Unix domain socket, and `k9`, a terminal board built with Ink.
- K9.app, a native SwiftUI client with an inspector, decision briefs, an embedded iOS Simulator panel and a Simplified Chinese localization.
- Projects that group several repositories with a shared project document, edited in Settings > Projects or in `~/.k9/config.toml`.
- Pull request review, Simulator QA, CI fixes, merge conflict resolution and auto-merge, plus issue triage, bug reproduction, fixes and feature evaluations, carried out by `agy`, `claude` or `codex` agents in Rex terminals on isolated Git worktrees.
- Quality gates, risk-gated interrogation, and GitHub comments and closes that wait as drafts until you approve them.
- Workbench, a conversation with the K9 Agent that can read CI and repositories, create issues, dispatch ad-hoc tasks and accept images and files.
- Metering of API provider calls with per-provider prices, monthly budgets and spend in Settings > API Providers.
- Live Rex terminals streamed into the app through libghostty, with terminal appearance settings.
- Demo mode (`k9 demo`, from a source checkout), which runs the server, app and terminal board on generated data without external calls.
- A Developer ID signed and notarized disk image for Apple Silicon, with the `k9` command-line tool bundled in the app and automatic updates through Sparkle.
