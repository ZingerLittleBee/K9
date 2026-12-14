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
| `k9 run <task_id> [--engine NAME]` | Run a task that is not running, such as one waiting for your decision |
| `k9 babysit <task_id>` | Run one babysitting step on a PR task |
| `k9 progress <task_id> <percent> <step…>` | Report progress (agents call this) |
| `k9 preview start` / `stop` / `status <task_id>` | Start (or restart), stop, or inspect a web task's preview server ([Projects](projects.md)). `start` waits until the port answers and prints the URL, or prints the end of the preview log and exits non-zero. |
| `k9 open <task_id>` | Open a task's HTML report |
| `k9 approve <draft_id>` | Publish a pending comment or close draft |
| `k9 projects [--json]` | List projects, repositories, document paths, and config problems |
| `k9 gc` | Archive merged and closed items and remove their worktrees and Rex tabs (works without the server) |
| `k9 audit-disk` | Report worktree, Simulator, and DerivedData disk usage |
| `k9 reflect` | Distill recurring lessons from task history into `~/.k9/lessons.json` |
| `k9 config` | Print config and secrets paths, projects, providers, engines, and build cache paths |
| `k9 demo [--home PATH] [--app] [--lang CODE]` / `k9 demo stop [--home PATH]` | Run or stop [demo mode](demo-mode.md), from a source checkout |
| `k9 version` | Print the K9 version (`dev` from a source checkout) |
| `k9 help` | Print usage |

`k9 pr`, `k9 issue`, and `k9 local` pick the repository from `--repo` (a repository key or `owner/name`), else from the checkout or worktree root that contains the current directory, else the only configured repository. With several repositories and none of these, the command fails and lists the configured keys. `--engine` names an engine from `[executor.engines]`. `k9 pr` and `k9 issue` also hand K9 items that were already open before the repository's baseline, which polling leaves alone ([Projects](projects.md)).
