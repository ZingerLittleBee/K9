# CLI

Task ids and repository keys are described in [Projects](projects.md), and engines in [Configuration](configuration.md).

| Command | What it does |
|---|---|
| `k9` | Open the terminal board |
| `k9 app [--rebuild]` | Open K9.app. From a checkout it opens `macos/build/K9.app` and builds it first when it is missing; the tool inside an installed K9.app opens that app and takes no `--rebuild`. |
| `k9 server start` / `stop` / `status` / `logs` | Manage the server. `status` prints projects, providers, engines, the queue, and Simulators. `logs` prints the last 60 log lines. |
| `k9 pr <number> [--repo KEY] [--engine NAME]` | Screen and enqueue a PR |
| `k9 issue <number> [--repo KEY] [--engine NAME]` | Triage and enqueue an issue |
| `k9 local <branch> [--repo KEY] [--engine NAME] [--guidance TEXT]` | Enqueue a local branch for pre-PR QA |
| `k9 run <task_id> [--engine NAME]` | Run a task that is not running, such as one waiting for your decision. A PR that waits for your decision after its run is approved instead, and K9 continues from that run without running QA again. |
| `k9 babysit <task_id>` | Run one babysitting step on a PR task |
| `k9 progress <task_id> <percent> <step…>` | Report progress (agents call this) |
| `k9 preview start` / `stop` / `status <task_id>` | Start (or restart), stop, or inspect a web task's preview server ([Projects](projects.md)). `start` waits until the port answers and prints the URL, or prints the end of the preview log and exits non-zero. |
| `k9 open <task_id>` | Open a task's HTML report |
| `k9 approve <draft_id>` | Publish a pending comment or close draft |
| `k9 projects [--json]` | List projects, repositories, document paths, and config problems (works without the server) |
| `k9 project list [--json]` / `show <id> [--json]` | List the projects with their state and the policy in effect for each repository, or show one project in full. Each policy value says whether it comes from K9 (`global`), the project or the repository |
| `k9 project pause <id>` / `resume <id> [--skip-backlog]` | Pause one project, or resume it ([Projects](projects.md)). Resuming continues what K9 held back and handles the PRs, issues and comments that came in during the pause; `--skip-backlog` leaves those alone |
| `k9 gc` | Archive merged and closed items and remove their worktrees and Rex tabs (works without the server) |
| `k9 export <file>` | Write a copy of what K9 keeps (tasks, runs, drafts, K9 Agent sessions, notes, usage) into a SQLite file, from `~/.k9/store.db` or from [your hub](hub.md). Works with and without the server |
| `k9 import <file>` | Replace what K9 keeps with the content of such a file, or of a `state.db` of an older K9. Stop the server first |
| `k9 audit-disk` | Report worktree, Simulator, and DerivedData disk usage |
| `k9 memory list [--all]` / `show <id>` / `undo <batch>` | Show the notes K9 learned ([How K9 works](how-it-works.md)), show one note with its evidence and changes, or take back everything one batch changed. `--all` adds retired notes and earlier batches with their numbers. A note that a later batch built on stays as it is, and `undo` names that batch: undo it first, then this one once more. Needs the running server. |
| `k9 cloud-test [options] -- <command>` | Run a command in a Grok cloud agent and return its output and exit code (`--help` lists the options) |
| `k9 hub [status]` / `deploy [--new-key]` / `link` / `invite <machine>` / `join` | See the runs of your machines from anywhere, through [a hub](hub.md) on your own Cloudflare account |
| `k9 config` | Print config and secrets paths, projects, each API channel with its readiness (as in `k9 doctor`), engines, and build cache paths |
| `k9 doctor` | Check this Mac and the API channels (see below). Exits 1 when a required item is missing or no channel is ready. |
| `k9 login [chatgpt] [--activate]` | Sign in with ChatGPT (ChatGPT Plus or Pro) and set up its channel ([Configuration](configuration.md)). Works without the server. |
| `k9 logout [chatgpt]` | Sign out of ChatGPT. The channel stays in `config.toml`. |
| `k9 demo [--home PATH] [--app] [--lang CODE]` / `k9 demo stop [--home PATH]` | Run or stop [demo mode](demo-mode.md), from a source checkout |
| `k9 version` | Print the K9 version (`dev` from a source checkout) |
| `k9 help` | Print usage |

`k9 pr`, `k9 issue`, and `k9 local` pick the repository from `--repo` (a repository key or `owner/name`), else from the checkout or worktree root that contains the current directory, else the only configured repository. With several repositories and none of these, the command fails and lists the configured keys. `--engine` names an engine from `[executor.engines]`. `k9 pr` and `k9 issue` also hand K9 items that were already open before the repository's baseline, which polling leaves alone ([Projects](projects.md)).

`k9 doctor` checks from the terminal it runs in, whose `PATH` can differ from the server's: K9.app starts its server with your login shell's environment, and the Setup Guide's Check This Mac step runs the same tool checks on that server. It prints one line per check, marked `✓` (ok), `!` (warning), or `✗` (missing), with what it found and, where one helps, an indented `run:` command or `see:` link:

- **Required**: Git (from the Xcode Command Line Tools, which it checks first), the GitHub CLI, its sign-in to github.com, the `rex` CLI, and at least one configured engine command. It warns when the active engine is missing and names the engine K9 falls back to.
- **Optional**: ripgrep, which the K9 Agent uses to search repositories, and Xcode, only needed for iOS repositories.
- **API channels**: one line per channel with its type, model, and readiness: `ready`, `signed in as <account>` for a ChatGPT channel, or why it is not ready, such as `missing secret ANTHROPIC_API_KEY`.
- **Projects**: how many projects and repositories are configured.

It ends with `Ready.`, or with the number of required items missing, where having no ready channel in the provider order counts as one; it exits 1 unless it prints `Ready.` When `config.toml` cannot be read, for example after a hand edit with a TOML syntax error, the checks start with a `✗ config.toml` line that shows the error and counts as a missing item, the tool checks use the default engines, and the API channels and projects are not checked.

`k9 login` opens the ChatGPT sign-in page in your browser and prints its URL. When the browser cannot reach this Mac, paste the final redirect URL at the prompt instead; Ctrl+C cancels. The credential goes to `~/.k9/auth.json`, and a running server picks it up right away. K9 then reuses the ChatGPT channel or creates `chatgpt`, and makes it active with `--activate` or when the active channel is not ready; otherwise the active channel stays as it is, and the command says so. When `~/.k9/auth.json` cannot be read, `k9 login` prints the error and exits 1 before it opens the browser, and `k9 logout` does the same instead of signing out.
