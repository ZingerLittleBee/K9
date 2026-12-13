# The macOS app

From a checkout, `k9 app` opens `macos/build/K9.app` and builds it first when it is missing (`--rebuild` forces a build). `make app` builds it, `make run-app` builds if needed and opens it, and `make clean-app` removes the build. The app is available in English and Simplified Chinese.

The released K9.app ([Install](../README.md#download-k9app)) bundles the server and runs it from `K9.app/Contents/Helpers/k9`; `k9 app` from that tool opens the app it belongs to. After an update, K9 restarts a server that runs a different version or comes from another copy of K9, but never a server started from source. K9 > Check for Updates… and Settings > App > Updates check for a new version through Sparkle. K9 > Install Command Line Tool… and Settings > App > Command Line Tool link `/usr/local/bin/k9` to the bundled tool, after asking for an administrator password. When K9 runs from the disk image or another temporary location, it asks you to move it to Applications before it starts the server.

- **Sidebar**: Workbench (K9 Agent), In Progress, Pull Requests, Issues, Feature Evaluation, Local Branches, Decisions & Inbox, Live Rex, Runtime & Logs, and Settings.
- **Inspector**: the Overview tab shows status, progress, checks, screenshots, the decision brief, fixes, CI, and review threads. The Agent Follow-up tab shows each run's transcript and lets you send follow-up instructions with images.
- **Live Rex**: the agent terminals, embedded with Ghostty, next to the Simulator the task leased.
- **Settings**: General, Projects, Repository, Autonomy, API Providers, Rex Engines, Simulators & Build, Terminal Appearance, and App.

The app reads `K9_HOME` from its own environment. `open` does not pass your shell's environment, and neither does `k9 app`, so to point the app at another home, quit K9.app and use `open --env K9_HOME=/path/to/home /Applications/K9.app` (or `macos/build/K9.app` from a checkout). When the app is already running, `open` brings that instance forward and ignores `--env`.
