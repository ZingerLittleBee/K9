# Releasing

`make publish` cuts a release from `CHANGELOG.md`: everything under `## [Unreleased]` becomes the next version and its release notes. `MARKETING_VERSION` in `macos/project.yml` is the only declared version. `package.json` is private and declares nothing, and `macos/K9.xcodeproj` is generated and ignored.

Releases are built locally, not on GitHub Actions. Developer ID signing and notarization need the certificate's private key and the notary credentials, which live in the release machine's login keychain. `make publish` builds, signs, and notarizes on this Mac, then pushes the release commit and tag and creates the GitHub release with `gh`.

## One-time setup

1. Install the Developer ID Application certificate for team `9VM4RM39R3` with its private key. `security find-identity -v -p codesigning` must list it. The build uses the first matching identity; set `K9_SIGN_IDENTITY` to pick another.
2. Create an App Store Connect Team API key (Users and Access > Integrations > Team Keys) and store it as the notary profile:

   ```bash
   xcrun notarytool store-credentials K9-notary --key <AuthKey.p8> --key-id <id> --issuer <issuer>
   ```

3. Keep the Sparkle EdDSA private key in the login keychain. Its public key is `SUPublicEDKey` in `macos/Info.plist`. Sparkle's tools are in `dist/build/SourcePackages/artifacts/sparkle/Sparkle/bin` after the first `scripts/dist.sh --check` or `make dist`. On a new machine, import the backup with `generate_keys -f <file>`. Don't create a new key: it would not match `SUPublicEDKey`, and installed copies of K9 could no longer verify updates. Back up the key with `generate_keys -x <file>` and store the file outside the repository. To sign from an exported key file instead of the keychain, set `SPARKLE_ED_KEY_FILE`. Before building, the preflight signs a test file with this key and checks the signature against `SUPublicEDKey`.

## Workflow

1. Add entries under `## [Unreleased]` in `CHANGELOG.md` as changes land.
2. Run `make publish DRY_RUN=1` and check the version, the steps, and the release notes it prints. Any `DRY_RUN` value other than `0`, `false` or `no` is a dry run.
3. Run `make publish`, and confirm the plan. Use `make publish VERSION=X.Y.Z` to choose the version instead of a patch bump, and `YES=1` to skip the prompt.

`make publish` releases from a clean `main` that has all of `origin/main`. It renames `[Unreleased]` to `[X.Y.Z] - <date>`, sets `MARKETING_VERSION`, runs `scripts/dist.sh`, commits `chore: release vX.Y.Z`, pushes `main`, pushes the annotated tag `vX.Y.Z`, and creates the GitHub release with `dist/K9-X.Y.Z.dmg` and `dist/appcast.xml`. Sparkle reads the appcast from the latest release. If the build fails, the CHANGELOG and version edits are reverted and nothing is committed. If a step fails after the tag is pushed, don't rerun `make publish`; run the command it prints: `gh release create` when creating the release failed, or `gh release edit` or `gh release upload` when the release exists but its notes or assets are wrong.

## Local builds

```bash
make dist                  # signed and notarized dist/K9-<version>.dmg and dist/appcast.xml
make dist NOTARIZE=0       # signed only, for a quick local test; never publish this
make dist VERSION=0.2.0    # build another version than MARKETING_VERSION
scripts/dist.sh --check    # preflight only; also generates the Xcode project, resolves Swift packages, and writes dist/build/ThirdPartyNotices.txt
```

`make dist` takes `K9_SIGN_IDENTITY`, `K9_TEAM_ID`, `K9_NOTARY_PROFILE` (default `K9-notary`) and `SPARKLE_ED_KEY_FILE` from the environment. Intermediate files and logs, including notarization logs, are kept in `dist/build`.

The app bundle puts the compiled `k9` in `Contents/Helpers/k9`, signed with only the `com.apple.security.cs.allow-jit` entitlement (`macos/K9Helper.entitlements`), the prompt templates in `Contents/Resources/prompts`, and the source of the [hub](hub.md) that `k9 hub deploy` uses in `Contents/Resources/hub`. `Contents/MacOS` can't hold it, because `k9` and `K9` are the same name on a case-insensitive volume. `Contents/Resources` also gets `ThirdPartyNotices.txt`, and the final checks fail when it is missing or describes another version.

## Third-party notices

`scripts/third-party-notices.ts` writes `ThirdPartyNotices.txt`: K9's `LICENSE`, then the components of K9.app, the `k9` helper (Bun, with the LGPL source links and relinking steps for WebKit and TinyCC), the npm packages bundled into the helper, and the artwork. The npm list comes from the helper build's own module graph, with license and notice files read from `node_modules`. Everything else comes from `third-party/notices.json`, which holds the pinned versions and the native component entries, and the license texts in `third-party/licenses/`. The preflight runs the generator, and the build copies its output into the app.

The generator writes nothing and stops the build when:

- a bundled npm package ships no license file and has no entry under `npm` in `notices.json`;
- a bundled module comes from neither the repository nor `node_modules`;
- the Bun version differs from `pins.bun`;
- a resolved Swift package or xcframework URL differs from `pins.swiftPackages` or `pins.swiftArtifacts`;
- a license file the manifest names is missing or empty.

Unused manifest entries and unreferenced license files only produce warnings. To keep the manifest current:

- **Bun**: update the `k9` helper section for the new tag (Bun's `LICENSE.md`, `WEBKIT_VERSION` and `TINYCC_COMMIT` and the other library commits in Bun's `scripts/build/deps/`) and the matching files in `third-party/licenses/`, then set `pins.bun` and the `bun` version in `mise.toml`. Also check the crates `bun_runtime` depends on in Bun's `Cargo.lock`: a crate under MPL-2.0 or a BSD license needs its own entry, as cssparser, selectors, dtoa-short, encoding_rs, arrayref and subtle have now.
- **Sparkle, libghostty-spm, or DisplayLink**: update their entries and `pins.swiftPackages`, or `pins.swiftArtifacts` when an xcframework URL changes. For a new GhosttyKit build, check again which libraries and fonts libghostty links and embeds. DisplayLink comes in through libghostty-spm with a version range, so a new DisplayLink release fails the preflight until its entry is updated.
- **An npm package without a license file**: add its upstream license under `third-party/licenses/npm-<name>/` and an entry under `npm` in `notices.json`.

To check the notices without a build, run `scripts/dist.sh --check`, or the generator on its own after the Swift packages are resolved:

```bash
bun scripts/third-party-notices.ts --version 0.1.0 --out /tmp/ThirdPartyNotices.txt --swift-packages dist/build/SourcePackages
```
