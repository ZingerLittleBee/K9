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
scripts/dist.sh --check    # preflight only; also generates the Xcode project and resolves Swift packages
```

`make dist` takes `K9_SIGN_IDENTITY`, `K9_TEAM_ID`, `K9_NOTARY_PROFILE` (default `K9-notary`) and `SPARKLE_ED_KEY_FILE` from the environment. Intermediate files and logs, including notarization logs, are kept in `dist/build`.

The app bundle puts the compiled `k9` in `Contents/Helpers/k9`, signed with only the `com.apple.security.cs.allow-jit` entitlement (`macos/K9Helper.entitlements`), and the prompt templates in `Contents/Resources/prompts`. `Contents/MacOS` can't hold it, because `k9` and `K9` are the same name on a case-insensitive volume.
