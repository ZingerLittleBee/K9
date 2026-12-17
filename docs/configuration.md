# Configuration

Everything K9 stores lives under `~/.k9/`, or under `K9_HOME` when that variable is set, except the Xcode build cache (see `[build_cache]`). Most settings can be edited in K9.app under Settings or by asking the K9 Agent, and both rewrite `config.toml` in place. When the K9 Agent changes `pr_policy`, `[autonomy]`, `[risk]`, `draft_only`, `auto_poll_github`, the active or fallback providers and engines, an engine, an API provider's `base_url` or `api_key_env`, a repository's commands, GitHub repository, clone, platform, role or description, turns on GitHub sync for an existing repository, or changes an existing project's name or description, the change waits for your confirmation in the conversation. If `config.toml` cannot be read, for example after a hand edit with a TOML syntax error, the server still starts or keeps running and reports the error as a config problem, but it polls, dispatches, and collects results again only once the file is fixed. Until then, the K9 Agent refuses actions that change or start work, and a new message to it fails with the same error.

Projects and their repositories are tables in the same file, described in [Projects](projects.md). Prices and monthly budgets for the provider channels are described in [API provider billing](api-billing.md).

## `config.toml`

| Key | Default | Meaning |
|---|---|---|
| `max_concurrency` | `2` | Tasks running or awaiting input at the same time |
| `poll_interval_seconds` | `120` | Poll tick interval, at least 15. Takes effect when the server restarts. |
| `stall_timeout_minutes` | `30` | Idle time before a run is retried or marked stalled |
| `finished_tab_close_minutes` | `30` | Minutes, 5 to 1440, that a finished task's Rex tab may stay unchanged before K9 closes it. Opening the task in Rex later resumes the recorded agent session, or starts a new one if that record is gone. |
| `draft_only` | `true` | Hold review-thread replies as drafts instead of publishing them |
| `auto_poll_github` | `true` | Pick up new PRs and issues on every tick. Only items opened after a repository's baseline are picked up; older ones wait until you enqueue them (see [Projects](projects.md)). |
| `report_language` | `"en"` | Language of agent reports, decision briefs, and K9 Agent replies: `en`, or `zh-CN` for Simplified Chinese (any `zh` value works). GitHub comments and PR text are always English. |
| `[notifications] macos_popup` | `true` | macOS notifications for screening results, decisions, failures, and budget alerts |
| `[pr_policy] self_authors` | repository owners | GitHub logins whose PRs count as your own |
| `[pr_policy] self_pr_mode` | `"track_only"` | `track_only` shows your own PRs without running them, `ignore` skips them, `auto` treats them like any other PR, except that when the screening call fails, one that changes no build, script or agent instruction file and no submodule is queued instead of waiting for your decision. With `track_only` or `ignore`, a run you start on your own PR checks out its current head without screening, a PR of yours that you enqueue is screened against its own base and is not held for build, script or agent instruction files when the screening lets it proceed, and one whose diff cannot be fetched or is too large to screen is queued without screening; with `auto`, K9 screens new commits on your PRs before it checks them out and holds those that change build, script or agent instruction files, as it does for anyone else's |

**`[autonomy]`**

| Key | Default | Effect |
|---|---|---|
| `default_level` | `"babysit"` | `manual`, `babysit`, or `autopilot`; tasks can override it |
| `auto_fix_ci_and_conflicts` | `true` | Fix failing checks and merge conflicts while babysitting. Confirmed merge conflicts take priority over pending CI checks and workflow approvals: K9 short-circuits CI waiting and starts a lightweight conflict-resolution round immediately so GitHub runs fresh CI on the merged commit. Babysitting starts fix rounds up to the PR's round limit (five unless a fix you started set another) and then waits for green CI, commits that K9 did not push, or a fix you start. K9 merges only a base it trusts into a PR: the default branch, a branch protected on GitHub, the branch of your own open parent PR (unless `self_pr_mode` is `auto`), or the accepted commit of someone else's open parent PR (see [How K9 works](how-it-works.md)). A PR whose conflicts K9 has nothing it may merge for (its open parent PR has no accepted commit, is blocked or not tracked by K9, or has no accepted commit the PR does not already contain, or its base is some other branch, such as an unprotected `develop`) gets no automatic fix round until that changes; K9 records why in its decision log |
| `auto_triage_review_threads` | `true` | Triage review threads while babysitting |
| `auto_advance_reproduced_issue` | `false` | Start the fix as soon as a bug is reproduced (always on in autopilot) |
| `auto_followup_new_comments` | `true` | Act on comments that other people add to an issue or PR waiting for you: re-assess an evaluated feature request with them, triage an issue that waits for more information again, or re-check a reviewed PR without changing code. Also re-assess an evaluated feature request when someone else links a new PR to its issue (always on in autopilot) |
| `auto_verify_after_qa` | `true` | Run the independent verifier after QA (skipped for docs-only diffs) |
| `auto_interrogate_high_risk` | `true` | Interrogate medium- and high-risk diffs |
| `comment_gate` | `false` | Flag code comments, TODO markers, and lint or type suppressions that a change adds, and tell agents to write none. When off, agents match the comment style of the surrounding code. Suppressions are disallowed either way: K9 holds an automatic push or pull request when its own new commits add one. |
| `auto_fix_gate_findings` | `true` | Queue fixes for verifier and interrogation findings, and for comment gate findings when `comment_gate` is on |
| `auto_ship_after_gates` | `true` | Ship once the gates pass |
| `require_independent_verifier` | `false` | Block every merge K9 performs, at any autonomy level, until a passing verifier verdict covers the head commit. In autopilot it also starts the verifier. |
| `verifier_harness` | `"claude"` | Engine used for verifier runs |
| `auto_restack_children` | `true` | Restack stacked child PRs after K9 merges their parent. A restack onto a branch other than the default one follows the trust rule in [How K9 works](how-it-works.md): K9 restacks onto a protected branch or the branch of your own open parent PR (unless `self_pr_mode` is `auto`), onto the branch of someone else's open parent PR only while it is at the commit K9 accepted (or that commit plus the PR that just merged into it, when that PR merged at a head K9 accepted or is your own), and onto no other branch, such as an unprotected `develop`; otherwise it stops at the child without pushing it and records why. A restack rebases the child's current head on GitHub, leaving out every commit reachable from the merged parent's last head so a squash merge does not conflict; K9 keeps that head on the child until a restack of it is pushed, so a retried restack leaves them out too, and a child that already contains newer commits of its new base is rebased normally. K9 keeps it only for the branch the child moved onto: when the child's base changes in a way no merged parent explains, K9 drops it. K9 pushes the result only while the branch still has the head it rebased, so commits pushed in the meantime are kept. Ship Stack restacks every child of each PR it merges, whatever this setting is, and stops at a child it held, could not restack, or restacked to a new head that no independent verification covers (also one never verified) instead of merging it in the same run. Children that wait for your decision, were blocked or recommended for closing, are on hold and not your own, or have a head commit that K9 has not accepted (your own count as accepted unless `self_pr_mode` is `auto`) only get their base changed: K9 does not check them out, rebase or push them, also not from Ship Stack or Cascade Restack. The same applies to a child whose worktree has a K9 run queued or in progress, uncommitted changes, or commits that are not on GitHub, and to a child from a fork. When it is off, or the parent was merged on GitHub, the child keeps the merged parent's branch as its base, unless GitHub already moved it, until you run Cascade Restack, which moves it onto the branch that parent merged into; when GitHub moved it there, K9 keeps the parent's head, so the next restack still leaves the parent's commits out, also when the parent merged moments before and K9 still tracked it as open; when GitHub cannot say whether that parent merged, K9 keeps the head it stored. K9 does not merge a PR, or run an auto-merge you armed, while its base is the branch of a merged PR that K9 tracked as its parent; once that branch gets new commits after the merge, it no longer counts. Long-lived branches never count: a branch that is protected on GitHub, or that other PRs tracked by K9 (not ones stacked on the merged PR) were merged into, stays the base of the PRs that target it, so merging a `develop` to `main` release neither moves nor blocks the PRs on `develop`, and Ship Stack stops at them after it merges the release. When the merged parent was itself merged into the branch of a PR that then merged without its changes (because it had already merged, or its branch was force-pushed without them), its changes never reached the branch the child would move onto, so K9 neither moves nor merges the child and records why. The parent counts as reached when its changes, or what its merge commit or squash added to that PR's branch, are in that PR's final head or already on the branch, also after that PR was rebased (even with conflicts resolved by hand), amended or squashed, but not when it was force-pushed without them; a parent with several commits merged with GitHub's rebase method is compared by its whole changes only. A stack member that is already merged or closed on GitHub is archived instead of restacked. A fork PR is never a stack parent, even when its branch has the name of a branch in the repository |

**`[risk]`**: `high_paths` (glob list; defaults cover `.github/**`, `scripts/**`, `Makefile`, `project.yml`, `**/Package.swift`, entitlements, and similar), `medium_changed_lines` (`400`), and `high_changed_lines` (`1500`).

**`[dispatcher]`**: `active_provider`, `fallback_providers` (tried in order), `effort` (`low`, `medium`, `high`, `xhigh`, or `max`; default `medium`), and one `[dispatcher.providers.<name>]` table per channel:

| Key | Meaning |
|---|---|
| `type` | `anthropic`, `gemini`, or `openai` (any OpenAI-compatible `/chat/completions` endpoint, or ChatGPT with `auth = "subscription"`) |
| `model` | Model id, required |
| `auth` | Optional. `subscription` for a channel that uses your ChatGPT sign-in instead of a key (see below). Without it, or with `api_key`, the channel uses an API key. |
| `api_key_env` | Name of the variable that holds the key, read from `.env` or the environment. Required for an API-key channel. |
| `base_url` | Optional. For `anthropic`, the full Messages URL (for example `https://proxy.example.com/v1/messages`); for `openai`, the base before `/chat/completions` (for example `https://llm.example.com/v1`); for `gemini`, the base before `/models/<model>:generateContent` |
| `monthly_budget_usd`, `*_usd_per_mtok` | See [API provider billing](api-billing.md) |

A channel is ready when its key is set, or for a subscription channel, when you are signed in. A channel that is not ready, or whose budget is used up, is skipped. `k9 doctor` and `k9 config` show each channel's readiness, for example `missing secret ANTHROPIC_API_KEY` or `not signed in to ChatGPT (run "k9 login")`. The K9 Agent runs on `anthropic` and `gemini` API-key channels and on subscription channels; an `openai` API-key channel cannot run it.

**Sign in with ChatGPT.** A subscription channel calls OpenAI with the ChatGPT credential that `k9 login`, the Setup Guide, or the Subscriptions card in Settings > API Providers stores in `auth.json`. It needs a ChatGPT Plus or Pro plan, and its calls draw on that plan instead of being billed per token ([API provider billing](api-billing.md)).

```toml
[dispatcher.providers.chatgpt]
type = "openai"
auth = "subscription"
model = "gpt-6.1-sol"
```

- **Fields**: `auth = "subscription"` works only with `type = "openai"`. A subscription channel has no `api_key_env`, `base_url`, `monthly_budget_usd`, or `*_usd_per_mtok`: Settings refuses them, and switching an existing channel to ChatGPT Sign-In removes them. `model` must be a model that Sign in with ChatGPT offers; otherwise calls through the channel fail with `model <id> is not available with Sign in with ChatGPT`.
- **Signing in**: K9 opens the sign-in page in your browser and receives the result on port 1455 of this Mac, so one sign-in runs at a time. When the browser cannot reach this Mac, paste the final redirect URL instead. After a sign-in, K9 reuses the first subscription channel in `config.toml`, or creates `chatgpt` (`chatgpt-2`, `chatgpt-3`, and so on when that name is taken) with model `gpt-6.1-sol`. It makes the channel active when you ask it to or when the active channel is not ready, and the previous active channel moves into `fallback_providers`. A sign-in from the Setup Guide or with `k9 login --activate` asks for it; one from Settings > API Providers or with `k9 login` alone does not, so a ready active channel stays active.
- **Use ChatGPT**: when you are signed in but no ChatGPT channel is active or in `fallback_providers`, Use ChatGPT in the Setup Guide or in the Subscriptions card in Settings > API Providers makes one active without signing in again. It reuses or creates the channel as a sign-in does, and the previous active channel moves into `fallback_providers`.
- **Signing out**: `k9 logout` or Sign Out in Settings removes the credential and keeps the channel, which is skipped until you sign in again. A running server notices a sign-in or sign-out from the CLI right away.
- **Unreadable `auth.json`**: when `auth.json` exists but cannot be read or parsed, subscription channels are not ready, and `k9 doctor`, `k9 config`, the Setup Guide, and the Subscriptions card show the error, for example `~/.k9/auth.json is not valid JSON. Fix or delete it, then sign in again`. Until you fix or delete the file, signing in fails with that error before the browser opens, `k9 logout` fails with it, and the app offers Sign In… instead of Sign Out or Use ChatGPT.
- **Other subscriptions**: ChatGPT is the only subscription K9 supports. Claude Pro or Max sign-in is not offered, because Anthropic's terms forbid it in third-party apps, so Anthropic channels always use an API key. A subscription channel never falls back to an `OPENAI_API_KEY` from `.env` or the environment.

**`[executor]`**: `active_engine`, `fallback_engines` (tried in order when the active engine's command is missing or Rex cannot open its tab, and by automatic retries), `effort` (default `high`, passed to the agent as `--effort`), and one `[executor.engines.<name>]` table per agent CLI with `command`, `args`, and `prompt_mode` (`positional` appends the prompt, `flag_i` passes it with `-i`). The default config defines `agy` and `claude`, both with `--dangerously-skip-permissions`.

**`[simulators]`**: `udids` and `names` pick the Simulator pool. When neither matches a device, K9 picks up to `max(2, max_concurrency)` available Simulators with "iPhone" in the name. If the pool then has no iPad, K9 adds one. Simulators are only used when a repository has `platform = "ios"`.

**`[build_cache]`**: `enabled` (`true`), `root` (`~/.k9/cache` in your home folder, also when `K9_HOME` is set), `device_derived_path` (`<root>/derived-device`), and `enable_cas` (`true`, shares an Xcode compilation cache between Simulator builds). `{{DEVICE_DERIVED_PATH}}` in the iOS prompts and in a repository's `device_install_command` ([Projects](projects.md)) expands to `device_derived_path`, or to `build/DerivedData-device` inside the task worktree when `enabled = false`. When a repository's checkout has `.ci/source-packages`, K9 links it into each task worktree, and the iOS prompts pass it to `xcodebuild -clonedSourcePackagesDirPath` to reuse resolved Swift packages. K9 never creates that directory.

## Files

| Path | Contents |
|---|---|
| `config.toml` | The configuration above |
| `.env` | API keys (mode 600). A key you save in K9.app, in the Setup Guide or a channel's editor, replaces that variable's line here and keeps every other line. Never passed to agent runs. |
| `auth.json` | The ChatGPT sign-in credential (mode 600), written by `k9 login`, the Setup Guide, and Settings > API Providers. Created at the first sign-in. Never passed to agent runs. |
| `installation-id` | A random id for this K9 installation (mode 600), created at the first sign-in and sent as the device id whenever you sign in with ChatGPT |
| `state.db` | Tasks, runs, drafts, Simulator leases, repository baselines, K9 Agent sessions, and the API usage ledger |
| `projects/<id>/PROJECT.md` | Shared project documents |
| `runs/<task_id>/` | `PROMPT.md`, `result.json`, `progress.json`, screenshots, `screenshots.json` (the screenshots, before and after pairs, and checks that K9.app and the report show), attachments, earlier runs and their screenshots under `history/`, and the `index.html` report |
| `runtime/` | `k9.sock`, `k9.pid`, and `server.log` |
| `worktrees/<key>/` | Default worktree root for each repository |
| `workbench/images/` | Images attached to K9 Agent sessions |
| `lessons.json` | Lessons written by `k9 reflect` |
