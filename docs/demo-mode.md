# Demo mode

Demo mode runs the real server, app, and terminal board on generated data, which makes it suitable for screenshots and walkthroughs. It runs from a source checkout: `k9 demo` seeds the data with the scripts and assets in `src/demo`, which the downloadable K9.app does not include.

```bash
k9 demo                      # reseed ~/.k9-demo and start its server
K9_HOME=~/.k9-demo k9        # open the terminal board on it
k9 demo --app --lang en      # reseed, then open K9.app on it (quit K9.app first)
k9 demo stop                 # stop the demo server
```

- **What you see.** A fictional company, Fernleaf, with two projects: Sprout (an iOS app and its Go API) and Fernleaf Web. About 30 PRs, issues, feature evaluations, and local tasks in every state, with agent transcripts, reports, Simulator screenshots, decision briefs, drafts, K9 Agent sessions, replayed Live Rex terminals, leased Simulators, 30 days of API usage, and a server log. Timestamps are relative to the moment of seeding.
- **What it never does.** The demo server makes no `gh`, `git`, `rex`, `xcrun`, agent, API, or notification calls, and its poll tick only refreshes the sync time. Browsing works, and so does a fixed set of edits: filters, settings values, project documents, autonomy levels, switching providers and engines, pausing polling, dismissing drafts, marking comments read, and renaming or archiving K9 Agent sessions. Everything else answers `K9 demo mode: <action> is unavailable`, including running, merging, holding, or archiving tasks, sending K9 Agent messages, and adding or removing projects, repositories, providers, or engines.
- **Where it lives.** `--home PATH` picks another demo home. Worktree paths, agent transcripts, and terminal screens are generated under the demo home, so for screenshots pick one outside your user folder, such as `--home /Users/Shared/k9`, to keep your user name out of them. K9 refuses a path that overlaps `~/.k9` or your `K9_HOME`, a non-empty directory that is not a demo home, and a path whose socket would exceed the 104-byte Unix socket limit. A demo home is marked by its `demo.json`, and the switch is that file, not a flag.
- **The app.** `--app` opens `macos/build/K9.app` with `K9_HOME` set to the demo home. Live Rex replays recorded terminal screens and lists no other Rex hosts, the Simulator panel shows still screens, and the Setup Guide does not open on its own. `--lang` sets the app language, for example `en` or `zh-Hans`.
- **Regenerating Simulator screens.** The Sprout screens in `src/demo/assets/` are rendered from `src/demo/screens/*.html` with headless Chrome: `bun src/demo/screens/render.ts [name…]`. Set `K9_DEMO_CHROME` to use another Chrome binary.
