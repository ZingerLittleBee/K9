# The hub

A hub is a small service on your own Cloudflare account: a Worker, one Durable Object with a database, and an R2 bucket for screenshots. It does two things. It shows the runs of your machines on a web page, from any device and also while a machine is asleep. And the Mac that deployed it keeps its tasks there instead of in a file on its disk.

K9 works without a hub. Once a Mac keeps its tasks on a hub, K9 on that Mac needs the hub to answer.

## Set it up

You need a Cloudflare account with R2 turned on once in the dashboard, and Node.js for Cloudflare's `wrangler`, which `k9 hub deploy` runs through `npx`.

1. Run `npx wrangler login` once, then `k9 hub deploy`. It creates the service `k9-hub`, stores its key as `K9_HUB_TOKEN` in `~/.k9/.env` and its address under `[hub]` in `config.toml`, and prints the link to your runs. Run it again after a K9 update to update the hub. It keeps the key, and an address you changed in `config.toml`. In place of the login you can save a Cloudflare API token as `CLOUDFLARE_API_TOKEN` in `~/.k9/.env`. It needs Workers Scripts: Edit, Workers R2 Storage: Edit and Account Settings: Read for your account, and User Details: Read and Memberships: Read.
2. Open the link on your phone or another computer. `k9 hub link` prints it again. Anyone who has the link can see your runs, so keep it private.
3. To add another Mac with K9, run `k9 hub invite <name>` here and `k9 hub join` there, and paste the link that `invite` printed. That Mac then reports its runs and their screenshots.

## Tasks on the hub

After `k9 hub deploy`, the server on that Mac moves what it knows to the hub the next time it starts: tasks, runs, drafts, Simulator leases, repository baselines, K9 Agent sessions, notes K9 learned and the API usage ledger. The file it used until then is kept as `~/.k9/backups/state-<date>.db`. From then on the server reads everything from the hub when it starts, works on it in memory and sends every change. None of it is on the Mac's disk any more.

- K9 starts a command (`git`, `gh`, a Rex tab, a command of the K9 Agent) only after the hub has taken every change made before it. After a crash the hub knows everything K9 had decided before it acted.
- Progress of a run, and other text that changes all the time, is sent at most every 15 seconds for each task.
- While the hub cannot be reached, K9.app and the boards show everything as before, and K9 starts no command that depends on a change the hub has not taken. The server log says so once, and K9 goes on when the hub is back. A server that starts while the hub does not answer waits for it.
- When the hub is older than K9, the server updates it like `k9 hub deploy` does. Without `npx` or a Cloudflare sign-in it asks you in the log to run that command.
- `~/.k9/state-home` says which hub has the tasks. Without the hub's address or key, or with another hub, the server does not start, so that it never starts with an empty list. It does not start either when the hub has tasks and the Mac has a task file of its own, and its log says how to choose one.
- The files of a run (prompt, agent transcript, report, screenshots) and the project documents stay in `~/.k9` on the Mac.

Only the owner key reads or changes the tasks. A Mac that joined with `k9 hub join` keeps its own tasks in `~/.k9/store.db`, like K9 without a hub. `k9 hub status` says where the tasks of a Mac are. `k9 export <file>` writes a copy of them into a SQLite file, and `k9 import <file>` puts such a copy back in place of what K9 has.

One K9 server at a time works on the tasks of a hub. When a second one starts on them, with the same key on another Mac or on the same one, the first one starts no more commands and says so in its log.

## What is reported

- **Cloud tests.** Every `k9 cloud-test` shows its command, repository, branch and commit when it starts, and its log and exit code when it ends. The log arrives at the end, in one piece.
- **Runs.** With `runs = true`, every run that starts on this Mac: task, repository, kind, branch, commit, progress, outcome and the summary of its result. Runs from before you turned it on are not reported. While the hub cannot be reached, K9 keeps trying and reports what ended in the meantime. When you turn `runs` off, runs in progress end on the page as No Longer Reported.
- **Screenshots.** With `screenshots = true` as well, up to 60 screenshots of each of those runs. They follow the outcome, and K9 tries for a day when the hub does not take them.

A report never has prompts, notes K9 learned, project documents, agent transcripts or the detailed report in it. In the text K9 shortens the paths of your repositories to `.` and your home folder to `~`, and removes everything that looks like a key or token. It cannot do that for what a screenshot shows.

The hub deletes a run with its files 14 days after it started, and refuses new files above 5 GB. Change `RETENTION_DAYS` and `MAX_STORED_GB` in `hub/wrangler.jsonc` of a source checkout, then deploy from there.

## Who can do what

| Key | Where it is | Can |
|---|---|---|
| Owner | `K9_HUB_TOKEN` on the Mac that deployed the hub | Everything |
| Machine | `K9_HUB_TOKEN` on a Mac that joined | Add and update the runs of that one machine. It cannot read anything |
| View | In the link to your runs | Read the reported runs, not the tasks |

Machine and view keys are derived from the owner key. To make all of them invalid, run `k9 hub deploy --new-key`, open the new link, and invite your other machines again. The same command takes over the hub when the Mac that deployed it is gone, and K9 on the new Mac then reads the tasks from it.

The keys stay in K9. The Grok cloud machine never gets one, because a pull request it tests could read it. A result on the page is what the machine reported, and K9 does not use it to approve or merge anything.

## Cost

Reporting fits Cloudflare's free plan: a run takes some tens of writes out of 100,000 a day, and an open page costs next to nothing while nothing changes. Keeping the tasks on the hub adds one write for each row that changes, and reads the whole list once when the server starts. On the Workers Paid plan ($5 a month) the daily limits do not apply. One machine can add at most 300 runs and 10,000 updates and files a day. R2 is free up to 10 GB for your whole account, then about 2 cents per GB and month. The daily limits count for the whole account. When another project uses them up, the hub stops until midnight UTC. K9 reports the missed runs after that, and a Mac that keeps its tasks on the hub starts no commands until then.
