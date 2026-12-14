# The terminal board

`k9` opens an Ink board with four tabs: PRs, Issues (every other task kind), Decisions & Inbox, and Runtime & Logs. A side inspector shows the selected task or draft. For side-by-side list and inspector, use a terminal at least 108 columns wide.

| Key | Action |
|---|---|
| `1`–`4`, Tab | Switch tab |
| `j`/`k`, ↑/↓ | Move the selection |
| `f` | Cycle the filter: active, needs decision, running, ready, archived |
| `/` | Search by id, title, author, status, summary, or repository |
| `v`, Enter | Full-screen reader: summary, fixes, checks, details, draft comment |
| `l` | Live preview of the task's Rex tab |
| `n` | Enqueue a PR or issue |
| `y` | Run the task now |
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
