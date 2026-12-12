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
k9 pr <number> [--repo KEY]     # Enqueue PR diff review, simulator QA, and takeover fix
k9 issue <number> [--repo KEY]  # Enqueue issue triage, bug repro, or feature evaluation
k9 projects                # List projects, repositories, and shared document paths
k9 open <task_id>          # Open HTML verification report in browser
k9 approve <draft_id>      # Publish a pending GitHub comment/close draft
k9 gc                      # Clean up Rex sessions and worktrees for merged/closed items
k9 config                  # Print config and secrets paths
```

`k9 pr`, `k9 issue`, and `k9 local` pick the repository from `--repo` (a repository key or `owner/name`), else from the checkout or worktree root that contains the current directory, else the only configured repository. With several repositories and none of these, the command fails and lists the configured keys.

## Projects

One K9 server manages several projects. A project groups related repositories (for example an app and its backend) and owns a shared Markdown document that tells agents what the product is and how the repositories relate. Edit projects in K9.app under Settings > Projects, or as tables in `~/.k9/config.toml`:

```toml
[projects.heeler]
name = "Heeler"
description = "Dog training app"

[projects.heeler.repos.heeler]
repo = "ZingerLittleBee/Heeler"
repo_path = "~/Documents/Heeler"
worktree_root = "~/.heeler/worktrees/Heeler"
base_branch = "main"
role = "iOS app"
description = "SwiftUI client"
platform = "ios"
legacy_task_ids = true

[projects.heeler.repos.heeler-api]
repo = "ZingerLittleBee/heeler-api"
repo_path = "~/Documents/heeler-api"
platform = "generic"
```

- **Ids and keys**: project ids and repository keys match `^[a-z0-9][a-z0-9-]{0,31}$`. Repository keys are unique across the whole instance and never change, because task ids contain them.
- **Repository fields**: `repo` and `repo_path` are required. Defaults: `worktree_root = "~/.k9/worktrees/<key>"`, `base_branch = "main"`, `platform = "generic"`, empty `role` and `description`. A project's `name` defaults to its id.
- **Platform**: `ios` uses the Simulator-based prompts and leases a Simulator. `generic` uses stack-neutral prompts that follow the repository's own build and test instructions and never leases a Simulator.
- **Task ids**: the repository flagged `legacy_task_ids = true` (at most one) keeps short ids such as `pr-12`. Every other repository appends its key: `pr-12@heeler-api`, `issue-7@heeler-api`.
- **Shared document**: `~/.k9/projects/<id>/PROJECT.md`, never inside a checkout. Agents receive it in a generated project context block together with a table of the project's repositories. The first 16,000 characters are inlined; text inside HTML comments is not sent.
- **Single-repository config**: a `config.toml` with root `repo`, `repo_path`, and `worktree_root` keeps working unchanged as one implicit `ios` project. The first project edit in Settings rewrites it into `[projects.*]` tables and keeps a copy as `config.toml.pre-projects`.
- **Invalid entries**: entries K9 cannot use (for example a malformed id or key, a duplicate key or GitHub repository, overlapping paths, or `legacy_task_ids` on two repositories) are skipped and reported as config problems by `k9 projects` and `k9 server status`. The server keeps running.
- **Base branch**: set `base_branch` for a repository whose default branch is not `main`. In a single-repository config this is the root `base_branch` key.
- **Renamed repositories**: after a repository is renamed or transferred on GitHub, keep its old `owner/name` in `config.toml`. K9 keeps working through GitHub's redirect and stores task URLs under the configured name. Do not point a key that has tasks at another repository; add that repository under a new key.

## Configuration

Runtime configuration lives outside the target repository under `~/.k9/`:

- `~/.k9/config.toml`: projects and their repositories, concurrency cap, active/fallback API providers, active/fallback Rex engines, simulator pool, and macOS notification toggle.
- `~/.k9/projects/<id>/PROJECT.md`: shared project document that agents receive with every prompt of that project.
- `~/.k9/.env` (`chmod 600`): API keys for the metadata-only dispatcher (never passed into Rex sessions).
- `~/.k9/state.db`: SQLite WAL database shared between `k9 server` and `k9`.
- `~/.k9/runs/<task_id>/`: prompt, `result.json`, simulator screenshots, and generated `index.html` report.
