# Development

Development needs Bun 1.4.1 or later, Xcode, and XcodeGen (`brew install xcodegen`).

```bash
bun install                # install dependencies
bin/k9 server start        # run the server from source
bin/k9                     # open the terminal board from source
make app                   # build the Debug app into macos/build/K9.app (ad-hoc signed)
make run-app               # build the app if needed and open it
```

Before you change the interface, read the [design standard](design.md) and [UI copy](ui-copy.md).

The Debug app has no bundled server. It starts the `k9` it finds on your `PATH` or in `~/.local/bin`, so link the checkout's `bin/k9` once:

```bash
mkdir -p ~/.local/bin
ln -sf "$PWD/bin/k9" ~/.local/bin/k9
```

A server started from source reads `prompts/*.md` on every agent run, so template edits apply without a restart. A template that uses a placeholder the running server does not provide yet is rendered from the copy the server read at startup instead, and the server log says to restart it. It reports itself as a development server, and K9.app never restarts it automatically. Debug builds don't check for updates and can't install the command-line tool. They also have no third-party notices file, so Settings > App > Acknowledgements disables Show Notices. To preview the notices a release would ship:

```bash
bun scripts/third-party-notices.ts --version 0.1.0 --out /tmp/ThirdPartyNotices.txt
```

The generator fails when your Bun version differs from `pins.bun` in `third-party/notices.json`. `mise.toml` pins the same Bun version, so with [mise](https://mise.jdx.dev) `mise install` in the checkout gets the version a release build needs, and `bun` there runs it even when a newer Bun is your global default. Without `--swift-packages`, it skips the check of the resolved Swift packages; [Releasing](releasing.md#third-party-notices) describes the full run.

K9.app bundles a standalone `k9` compiled with Bun. To build one on its own:

```bash
bun scripts/build-k9.ts --outfile dist/k9 --version 0.0.0
```

A standalone `k9` loads its prompt templates once at server start from `../Resources/prompts` next to itself, which is `K9.app/Contents/Resources/prompts` inside the app. Built on its own it has no templates, so it can't start a server, but commands that need none, such as `--version` and `config`, work. `k9 demo` is not available in it, because demo mode seeds its data with the scripts and assets in `src/demo`. [Releasing](releasing.md) describes how the release build puts the app together.
