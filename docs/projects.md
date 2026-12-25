# Projects

One K9 server manages several projects. A project groups related repositories (for example an app and its backend) and owns a shared Markdown document that tells agents what the product is and how the repositories relate. The Setup Guide's Add a Repository step ([The macOS app](macos-app.md)) creates a first project and repository from a local clone. Edit projects in K9.app under Settings > Projects, by asking the K9 Agent, or as tables in `~/.k9/config.toml`:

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
device_install_command = "make install DERIVED={{DEVICE_DERIVED_PATH}}"

[projects.sprout.repos.sprout-api]
repo = "gitlab.com/acme/backend/sprout-api"
repo_path = "~/Developer/sprout-api"
platform = "generic"
github_sync = false

[projects.sprout.repos.sprout-web]
repo = "acme/sprout-web"
repo_path = "~/Developer/sprout-web"
platform = "web"
preview_command = "npm run dev -- --port {{PORT}} --strictPort"
```

- **Ids and keys**: project ids and repository keys match `^[a-z0-9][a-z0-9-]{0,31}$`. Repository keys are unique across the whole instance and never change, because task ids contain them.
- **Repository fields**: `repo` and `repo_path` are required. `repo` accepts GitHub `owner/name` slugs as well as non-GitHub or GitLab slugs with host and optional subgroups such as `gitlab.com/group/repo` or `gitlab.corp.com/group/sub/repo`. Defaults: `worktree_root = "~/.k9/worktrees/<key>"` (under `K9_HOME`), `base_branch = "main"`, `platform = "generic"`, `github_sync = true`, empty `role` and `description`, and no `device_install_command` or `preview_command`. A project's `name` defaults to its id.
- **GitHub sync & local workflow**: set `github_sync = false` for repositories that do not use GitHub Issues or PRs (such as GitLab remotes or solo/local workflows). Discovery and Settings automatically default `github_sync = false` when a repository's `origin` host is not GitHub. Repositories with `github_sync = false` are skipped during GitHub polling and baseline tracking, keep approved feature evaluations local instead of creating GitHub PRs, and use ad-hoc tasks (`k9 task <title> [instructions]`, alias `k9 adhoc`), local branches (`k9 local <branch>`), and local merges (`k9 merge-local <task_id> [--method squash|merge|rebase] [--message TEXT] [--delete-branch]`) to land completed work directly into `base_branch`.
- **Platform**: `ios` uses the Simulator-based prompts and leases a Simulator. `web` leases the task a port instead: its prompts serve the app on that port, verify changes in a browser, and capture screenshots, and the app shows the page live (see Preview command below). `generic` uses stack-neutral prompts and leases neither. All of them take every command from the repository's own instructions ([How K9 works](how-it-works.md)). The `ios` prompts build and run the app on the Simulator leased to the task, with its own DerivedData and the shared build cache ([Configuration](configuration.md)), and follow any verification playbook or skill the repository ships, for example under `.agents/skills/` or `.claude/skills/`. Put commands and conventions a repository doesn't document in its `AGENTS.md` or in the project's shared document.
- **Device install command**: `device_install_command` (iOS repositories only) is what Install on iPhone runs for a task that needs a physical device. K9 runs it with `/bin/sh -c` in the task worktree, with a 240-second timeout. It must be a single line, and `{{DEVICE_DERIVED_PATH}}` ([Configuration](configuration.md)) is its only placeholder. The placeholder expands to an already shell-quoted path, so don't put quotes around it. Without a command, the app hides Install on iPhone and the server refuses the action. An invalid command is reported as a config problem and treated as unset.
- **Preview command**: `preview_command` (web repositories only) starts the repository's dev server for a task. K9 leases each web task a port from 4310 to 4409 when its first run starts, and the port stays with the task until it is archived. K9 runs the command with `/bin/sh -c` in the task worktree, replaces `{{PORT}}` (its only placeholder) with that port, and sets `PORT` as well. Like the commands K9 replays to check agent findings, it runs without the API provider keys and without `GH_TOKEN` or `GITHUB_TOKEN`, because it runs the task's code. The command runs in the worktree as it is: when the dev server needs dependencies that a fresh worktree doesn't have yet, include the install step, for example `npm install && npm run dev -- --port {{PORT}}`. The preview counts as running once the port answers on `localhost`, within 180 seconds. It keeps running after the agent finishes and after the server restarts, until you stop it (Stop Preview in the app, or `k9 preview stop`), archive the task, or change the repository to another platform. When it exits on its own, the app marks it as errored and shows the end of its output. Its output goes to `~/.k9/runtime/previews/<task id>.log`. Agents start it with `k9 preview start <task id>`; without a command, they start the dev server themselves on the leased port and stop it when they finish. It must be a single line. An invalid command is reported as a config problem and treated as unset.
- **Policy**: `autonomy_level`, `auto_ship_after_gates` and `engine` on a project, and `autonomy_level` and `engine` on a repository, replace the K9-wide setting for the tasks of that project or repository ([Configuration](configuration.md)). For example, `autonomy_level = "manual"` under `[projects.sprout.repos.sprout-ios]` makes K9 wait for you in that repository only. In K9.app they are in the project and repository editors under Settings > Projects, which marks every value that is not inherited, and the autonomy menu of a task says where its level comes from.
- **Task ids**: the repository flagged `legacy_task_ids = true` (at most one) keeps short ids such as `pr-12`. Every other repository appends its key: `pr-12@sprout-api`, `issue-7@sprout-api`. Local branches, ad-hoc tasks, and feature evaluations use `local-<branch>`, `local-adhoc-<slug>-<n>`, and `eval-<slug>-<n>`.
- **Shared document**: `~/.k9/projects/<id>/PROJECT.md`, never inside a checkout. Agents receive it in a generated project context block together with a table of the project's repositories. The first 16,000 characters are inlined without the text inside HTML comments, and `{{…}}` placeholders are not expanded. An agent that opens or edits the document sees the comments. This is the place for project-specific agent guidance: what the product is, how to triage its issues, and the build commands, UI driving, Simulator conventions, and commit style its repositories don't document themselves. API dispatcher calls such as screening and triage get the same 16,000 characters as the coding agents. The K9 Agent can draft it for you.
- **Adding a repository**: K9 records a repository's baseline the first time it polls it, and leaves the PRs and issues already open alone ([How K9 works](how-it-works.md)). Saving a new repository in Settings polls it right away, so the baseline is the moment you save; while polling is paused, it is the first poll after you resume. A repository added by editing `config.toml` gets its baseline at the next poll, or right away with Sync Now in the app or `t` on the terminal board. With `auto_poll_github` off, no baseline is recorded until polling is turned on. The server log records the baseline and how many open PRs and issues it left alone; to hand K9 one of them, use `k9 pr <number> --repo KEY`, `k9 issue <number> --repo KEY`, or Enqueue PR or Issue in the app. A repository that was out of the configuration for an hour or more, or a key pointed at another GitHub repository, gets a new baseline.
- **Single-repository config**: a `config.toml` with root `repo`, `repo_path`, and `worktree_root` keeps working unchanged as one implicit `ios` project. The first project edit in Settings rewrites it into `[projects.*]` tables and keeps a copy as `config.toml.pre-projects`.
- **Invalid entries**: entries K9 cannot use (for example a malformed id or key, a duplicate key or GitHub repository, overlapping paths, or `legacy_task_ids` on two repositories) are skipped and reported as config problems by `k9 projects` and `k9 server status`. The server keeps running.
- **Base branch**: set `base_branch` for a repository whose default branch is not `main`. In a single-repository config this is the root `base_branch` key.
- **Renamed repositories**: after a repository is renamed or transferred on GitHub, keep its old `owner/name` in `config.toml`. K9 keeps working through GitHub's redirect and stores task URLs under the configured name. Do not point a key that has tasks at another repository; add that repository under a new key.
