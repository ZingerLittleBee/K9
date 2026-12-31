# The terminal board

`k9` opens an Ink board with four tabs: PRs, Issues (every other task kind), Your Turn & Drafts (everything that waits for you, stuck tasks first, and the drafts for GitHub), and Runtime & Logs. A side inspector shows the selected task or draft. For side-by-side list and inspector, use a terminal at least 108 columns wide.

When no channel in the provider order is ready and within its monthly budget, the header shows `API not connected (run k9 login or k9 doctor)` in place of the provider order, and with no repositories configured, the empty list points to `k9 doctor` and to Settings > Projects in K9.app.

A task with comments from other people that you have not read shows `✎` and their number in its row, and the header counts these tasks. The reader lists the latest comments right after the task's header, and they count as read once the newest one is on screen; selecting a row alone does not.

| Key | Action |
|---|---|
| `1`–`4`, Tab | Switch tab |
| `j`/`k`, ↑/↓ | Move the selection |
| `f` | Cycle the filter: active, your turn, K9 is on it, waiting on others, comments (tasks with comment activity, the most recently commented first), archived |
| `/` | Search by id, title, author, status, summary, or repository |
| `v`, Enter | Full-screen reader: comments, summary, fixes, checks, details, draft comment |
| `l` | Live preview of the task's Rex tab |
| `n` | Enqueue a PR or issue |
| `y` | Run the task now, or approve a PR that waits for your decision after its run and continue from that run |
| `r` | Rerun the task |
| `K` | Kill the task |
| `x` | Skip (archive) the task |
| `a` / `d` | Approve or dismiss the selected draft |
| `o` | Open the HTML report |
| `b` | Open the PR or issue on GitHub |
| `p` / `e` | Cycle the active API provider or Rex engine (saved to `config.toml`) |
| `t` | Run a poll tick now |
| `g` | Run cleanup |
| Space | Pause or resume polling (until the server restarts) |
| `?` | Help |
| `q`, Ctrl+C | Close the board (the server keeps running) |
