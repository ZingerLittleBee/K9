# Projects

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
