# The hub

A hub shows the runs of your machines on a web page, from any device and also while a machine is asleep. It is a small service on your own Cloudflare account: a Worker, one Durable Object that stores the runs and pushes changes, and an R2 bucket for screenshots. Nothing in K9 needs it. Without a hub, or while it cannot be reached, K9 works as before.

## Set it up

You need a Cloudflare account with R2 turned on once in the dashboard, and Node.js for Cloudflare's `wrangler`, which `k9 hub deploy` runs through `npx`.

1. Run `npx wrangler login` once, then `k9 hub deploy`. It creates the service `k9-hub`, stores its key as `K9_HUB_TOKEN` in `~/.k9/.env` and its address under `[hub]` in `config.toml`, and prints the link to your runs. Run it again after a K9 update to update the hub. It keeps the key, and an address you changed in `config.toml`. In place of the login you can save a Cloudflare API token as `CLOUDFLARE_API_TOKEN` in `~/.k9/.env`. It needs Workers Scripts: Edit, Workers R2 Storage: Edit and Account Settings: Read for your account, and User Details: Read and Memberships: Read.
2. Open the link on your phone or another computer. `k9 hub link` prints it again. Anyone who has the link can see your runs, so keep it private.
3. To add another Mac with K9, run `k9 hub invite <name>` here and `k9 hub join` there, and paste the link that `invite` printed. That Mac then reports its runs and their screenshots.

## What is reported

- **Cloud tests.** Every `k9 cloud-test` shows its command, repository, branch and commit when it starts, and its log and exit code when it ends. The log arrives at the end, in one piece.
- **Runs.** With `runs = true`, every run that starts on this Mac: task, repository, kind, branch, commit, progress, outcome and the summary of its result. Runs from before you turned it on are not reported. While the hub cannot be reached, K9 keeps trying and reports what ended in the meantime. When you turn `runs` off, runs in progress end on the page as No Longer Reported.
- **Screenshots.** With `screenshots = true` as well, up to 60 screenshots of each of those runs. They follow the outcome, and K9 tries for a day when the hub does not take them.

K9 never sends prompts, notes it learned, project documents, agent transcripts or the detailed report. In the text it shortens the paths of your repositories to `.` and your home folder to `~`, and removes everything that looks like a key or token. It cannot do that for what a screenshot shows.

The hub deletes a run with its files 14 days after it started, and refuses new files above 5 GB. Change `RETENTION_DAYS` and `MAX_STORED_GB` in `hub/wrangler.jsonc` of a source checkout, then deploy from there.

## Who can do what

| Key | Where it is | Can |
|---|---|---|
| Owner | `K9_HUB_TOKEN` on the Mac that deployed the hub | Everything |
| Machine | `K9_HUB_TOKEN` on a Mac that joined | Add and update the runs of that one machine. It cannot read anything |
| View | In the link to your runs | Read |

Machine and view keys are derived from the owner key. To make all of them invalid, run `k9 hub deploy --new-key`, open the new link, and invite your other machines again. The same command takes over the hub when the Mac that deployed it is gone.

The keys stay in K9. The Grok cloud machine never gets one, because a pull request it tests could read it. A result on the page is what the machine reported, and K9 does not use it to approve or merge anything.

## Cost

The hub fits Cloudflare's free plan: a run takes some tens of writes out of 100,000 a day, and an open page costs next to nothing while nothing changes. One machine can add at most 300 runs and 10,000 updates and files a day. R2 is free up to 10 GB for your whole account, then about 2 cents per GB and month. The daily limits count for the whole account. When another project uses them up, the hub stops until midnight UTC, and K9 reports the missed runs after that.
