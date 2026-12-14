# The macOS app

`k9 app` opens `macos/build/K9.app` and builds it first when it is missing (`--rebuild` forces a build). `make app` builds it, `make run-app` builds if needed and opens it, and `make clean-app` removes the build. The app is available in English and Simplified Chinese.

- **Sidebar**: Workbench (K9 Agent), In Progress, Pull Requests, Issues, Feature Evaluation, Local Branches, Decisions & Inbox, Live Rex, Runtime & Logs, and Settings.
- **Inspector**: the Overview tab shows status, progress, checks, screenshots, the decision brief, fixes, CI, and review threads. The Agent Follow-up tab shows each run's transcript and lets you send follow-up instructions with images.
- **Live Rex**: the agent terminals, embedded with Ghostty, next to the Simulator the task leased.
- **Settings**: General, Projects, Repository, Autonomy, API Providers, Rex Engines, Simulators & Build, Terminal Appearance, and App.

The app reads `K9_HOME` from its own environment. `open` does not pass your shell's environment, and neither does `k9 app`, so to point the app at another home, quit K9.app and use `open --env K9_HOME=/path/to/home macos/build/K9.app`. When the app is already running, `open` brings that instance forward and ignores `--env`.
