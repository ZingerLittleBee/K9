# K9

Local macOS automation board and orchestrator for iOS Issue triage, bug reproduction, PR Simulator verification, agent takeover fixes, and post-merge worktree/Rex cleanup.

## Architecture

- **Persistent Backend (`k9 server`)**: Runs locally with TypeScript (Bun), `bun:sqlite` (WAL mode), and a Unix domain socket (`~/.k9/runtime/k9.sock`).
- **TUI Board (`k9`)**: Lightweight Ink TUI client. Auto-starts `k9 server` if not running. Pressing `q` closes only the board; running `k9 server stop` broadcasts a shutdown event so every connected TUI exits cleanly.
- **Metadata-Only API Dispatcher**: Model-agnostic multi-provider interface (`anthropic`, `gemini`, `openai`-compatible). One active provider at a time with configurable fallback order. Never reads repository code or local signing credentials.
- **Rex Execution Layer**: Launches subscription agents (`agy --dangerously-skip-permissions` / `claude --dangerously-skip-permissions`) in isolated Git worktrees with configurable active engine + fallback order and dedicated iOS Simulator leases.

## Usage

```bash
k9                         # Open TUI board (auto-starts backend if stopped)
k9 server start            # Start persistent background server
k9 server stop             # Stop server and exit connected TUI boards
k9 server status           # Inspect server, queues, and simulator leases
k9 server logs             # Show recent server logs
k9 pr <number>             # Enqueue PR diff review, simulator QA, and takeover fix
k9 issue <number>          # Enqueue issue triage, bug repro, or feature evaluation
k9 open <task_id>          # Open HTML verification report in browser
k9 approve <draft_id>      # Publish a pending GitHub comment/close draft
k9 gc                      # Clean up Rex sessions and worktrees for merged/closed items
k9 config                  # Print config and secrets paths
```

## Configuration

Runtime configuration lives outside the target repository under `~/.k9/`:

- `~/.k9/config.toml`: repository paths, concurrency cap, active/fallback API providers, active/fallback Rex engines, simulator pool, and macOS notification toggle.
- `~/.k9/.env` (`chmod 600`): API keys for the metadata-only dispatcher (never passed into Rex sessions).
- `~/.k9/state.db`: SQLite WAL database shared between `k9 server` and `k9`.
- `~/.k9/runs/<task_id>/`: prompt, `result.json`, simulator screenshots, and generated `index.html` report.
