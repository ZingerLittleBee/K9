#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/scripts/release-common.sh"

DIST_DIR="$ROOT/dist"
BUILD_DIR="$DIST_DIR/build"
DERIVED_DATA="$BUILD_DIR/DerivedData"
SOURCE_PACKAGES="$BUILD_DIR/SourcePackages"
SPARKLE_BIN="$SOURCE_PACKAGES/artifacts/sparkle/Sparkle/bin"
ARCHIVE="$BUILD_DIR/K9.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"
EXPORT_OPTIONS="$BUILD_DIR/ExportOptions.plist"
HELPER_BUILD="$BUILD_DIR/k9"
NOTICES_BUILD="$BUILD_DIR/ThirdPartyNotices.txt"
APP="$EXPORT_DIR/K9.app"
HELPER="$APP/Contents/Helpers/k9"
NOTICES="$APP/Contents/Resources/ThirdPartyNotices.txt"
INFO_PLIST="$ROOT/macos/Info.plist"
HELPER_IDENTIFIER="dev.bybee.k9.helper"
DMG_IDENTIFIER="dev.bybee.k9.dmg"

resolve_settings() {
  if [ -n "${VERSION:-}" ]; then
    VERSION="${VERSION#v}"
  else
    VERSION="$(marketing_version "$ROOT/$PROJECT_YML")" || die "expected exactly one MARKETING_VERSION in $PROJECT_YML"
  fi
  is_semver "$VERSION" || die "version must be X.Y.Z, got '$VERSION'"
  case "$(flag_state "${NOTARIZE:-1}")" in
    on) NOTARIZE=1 ;;
    off) NOTARIZE=0 ;;
    *) die "NOTARIZE must be 1, true or yes, or 0, false or no; got '$NOTARIZE'" ;;
  esac
  TEAM_ID="${K9_TEAM_ID:-$DEFAULT_TEAM_ID}"
  NOTARY_PROFILE="${K9_NOTARY_PROFILE:-$DEFAULT_NOTARY_PROFILE}"
  DMG_BUILD="$BUILD_DIR/K9-$VERSION.dmg"
  DMG="$DIST_DIR/K9-$VERSION.dmg"
  APPCAST="$DIST_DIR/appcast.xml"
  RELEASE_NOTES="$DIST_DIR/release-notes.md"
}

announce_unnotarized() {
  printf '\n'
  printf '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n'
  printf '!!  NOTARIZE=0: K9 %s is signed but NOT notarized or stapled.\n' "$VERSION"
  printf '!!  Gatekeeper rejects it on other Macs. Never publish this build.\n'
  printf '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n'
}

resolve_signing_identity() {
  local identities
  identities="$(security find-identity -v -p codesigning)" || die "could not list code signing identities"
  if [ -n "${K9_SIGN_IDENTITY:-}" ]; then
    grep -Fq -- "$K9_SIGN_IDENTITY" <<<"$identities" || die "K9_SIGN_IDENTITY '$K9_SIGN_IDENTITY' is not a valid code signing identity in the keychain"
    IDENTITY="$K9_SIGN_IDENTITY"
    return
  fi
  IDENTITY="$(awk -v team="$TEAM_ID" '
    index($0, "\"Developer ID Application: ") && index($0, "(" team ")\"") { print $2; exit }
  ' <<<"$identities")"
  [ -n "$IDENTITY" ] || die "no 'Developer ID Application: ... ($TEAM_ID)' identity with a private key in the keychain; install the certificate or set K9_SIGN_IDENTITY"
}

select_release_notes() {
  if changelog_has_heading "$ROOT/$CHANGELOG" "$VERSION"; then
    NOTES_SECTION="$VERSION"
  elif changelog_has_heading "$ROOT/$CHANGELOG" Unreleased; then
    NOTES_SECTION="Unreleased"
  else
    die "$CHANGELOG has neither a [$VERSION] nor an [Unreleased] section"
  fi
  NOTES="$(changelog_section "$ROOT/$CHANGELOG" "$NOTES_SECTION")"
  if ! notes_have_entries "$NOTES"; then
    warn "$CHANGELOG [$NOTES_SECTION] has no entries; the appcast item will have no release notes"
    NOTES=""
  fi
}

preflight() {
  step "Preflight for K9 $VERSION"
  local tool
  for tool in bun xcodegen xcodebuild xcrun codesign security hdiutil ditto plutil lipo xmllint; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is not installed"
  done
  if [ "$NOTARIZE" = 1 ]; then
    for tool in notarytool stapler; do
      xcrun --find "$tool" >/dev/null 2>&1 || die "xcrun cannot find $tool; install Xcode"
    done
    for tool in syspolicy_check spctl; do
      command -v "$tool" >/dev/null 2>&1 || die "$tool is not available"
    done
  fi
  [ -d "$ROOT/node_modules" ] || die "node_modules is missing; run bun install"
  local file
  for file in scripts/build-k9.ts scripts/third-party-notices.ts third-party/notices.json LICENSE macos/project.yml macos/ExportOptions.plist macos/K9Helper.entitlements prompts hub; do
    [ -e "$ROOT/$file" ] || die "$file is missing"
  done
  select_release_notes
  resolve_signing_identity
  if [ "$NOTARIZE" = 1 ]; then
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 ||
      die "notary profile '$NOTARY_PROFILE' is not usable; create it with: xcrun notarytool store-credentials $NOTARY_PROFILE --key <AuthKey.p8> --key-id <id> --issuer <issuer>"
  fi
  if [ -n "${SPARKLE_ED_KEY_FILE:-}" ]; then
    [ -r "$SPARKLE_ED_KEY_FILE" ] || die "SPARKLE_ED_KEY_FILE '$SPARKLE_ED_KEY_FILE' is not readable"
  fi
  resolve_packages
  generate_notices
  check_sparkle_key
  printf 'version %s, team %s, identity %s, notarize %s, notes from [%s]\n' \
    "$VERSION" "$TEAM_ID" "$IDENTITY" "$([ "$NOTARIZE" = 1 ] && printf 'yes (%s)' "$NOTARY_PROFILE" || printf no)" "$NOTES_SECTION"
  printf 'Sparkle key from %s matches SUPublicEDKey\n' "$(sparkle_key_source)"
}

resolve_packages() {
  printf 'generating the Xcode project and resolving Swift packages into %s\n' "${SOURCE_PACKAGES#"$ROOT/"}"
  mkdir -p "$BUILD_DIR"
  (cd "$ROOT/macos" && xcodegen generate --quiet)
  run_logged "$BUILD_DIR/resolve-packages.log" xcodebuild -resolvePackageDependencies \
    -project "$ROOT/macos/K9.xcodeproj" \
    -scheme K9 \
    -derivedDataPath "$DERIVED_DATA" \
    -clonedSourcePackagesDirPath "$SOURCE_PACKAGES"
  [ -x "$SPARKLE_BIN/sign_update" ] || die "Sparkle's sign_update is missing at $SPARKLE_BIN; check the Sparkle package in $PROJECT_YML"
}

generate_notices() {
  printf 'writing the third-party notices to %s\n' "${NOTICES_BUILD#"$ROOT/"}"
  rm -f "$NOTICES_BUILD"
  bun "$ROOT/scripts/third-party-notices.ts" --version "$VERSION" --out "$NOTICES_BUILD" --swift-packages "$SOURCE_PACKAGES" ||
    die "the third-party notices are incomplete; fix the problems above in third-party/notices.json"
  [ -s "$NOTICES_BUILD" ] || die "scripts/third-party-notices.ts did not write $NOTICES_BUILD"
}

sparkle_key_source() {
  if [ -n "${SPARKLE_ED_KEY_FILE:-}" ]; then
    printf 'SPARKLE_ED_KEY_FILE %s' "$SPARKLE_ED_KEY_FILE"
  else
    printf 'the login keychain'
  fi
}

check_sparkle_key() {
  local public_key sample signature details rc=0
  public_key="$(plist_value "$INFO_PLIST" SUPublicEDKey)"
  [ -n "$public_key" ] || die "$INFO_PLIST has no SUPublicEDKey"
  sample="$(mktemp "$BUILD_DIR/sparkle-key-check.XXXXXX")"
  printf 'K9 %s Sparkle key check\n' "$VERSION" >"$sample"
  signature="$(sparkle_signature "$sample" 2>"$sample.stderr")" || rc=$?
  if [ "$rc" -ne 0 ] || [ -z "$signature" ]; then
    details="$(cat "$sample.stderr")"
    rm -f "$sample" "$sample.stderr"
    die "sign_update could not sign a test file with the Sparkle key from $(sparkle_key_source): $signature${details:+ $details}"
  fi
  verify_sparkle_signature "$public_key" "$signature" "$sample" || rc=$?
  rm -f "$sample" "$sample.stderr"
  [ "$rc" -eq 0 ] ||
    die "the Sparkle key from $(sparkle_key_source) does not match SUPublicEDKey $public_key in $INFO_PLIST; import the matching key with generate_keys -f <backup> (a new key would leave installed copies of K9 unable to verify updates)"
}

run_logged() {
  local log="$1"
  shift
  if ! "$@" >"$log" 2>&1; then
    tail -n 60 "$log" >&2
    die "$1 failed; full log: $log"
  fi
}

check_helper_version() {
  local output
  output="$(K9_HOME="$BUILD_DIR/k9-home" "$1" --version)" || die "$1 --version failed"
  [ "$output" = "$VERSION" ] || die "$1 reports version '$output', expected $VERSION"
}

build_helper() {
  step "Compiling the k9 helper"
  rm -f "$HELPER_BUILD"
  bun "$ROOT/scripts/build-k9.ts" --outfile "$HELPER_BUILD" --version "$VERSION"
  [ -x "$HELPER_BUILD" ] || die "scripts/build-k9.ts did not produce $HELPER_BUILD"
  check_helper_version "$HELPER_BUILD"
}

archive_app() {
  step "Archiving K9.app (Release)"
  rm -rf "$ARCHIVE"
  run_logged "$BUILD_DIR/archive.log" xcodebuild \
    -project "$ROOT/macos/K9.xcodeproj" \
    -scheme K9 \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$DERIVED_DATA" \
    -clonedSourcePackagesDirPath "$SOURCE_PACKAGES" \
    -archivePath "$ARCHIVE" \
    MARKETING_VERSION="$VERSION" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="$IDENTITY" \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    OTHER_CODE_SIGN_FLAGS=--timestamp \
    archive
}

export_app() {
  step "Exporting K9.app with Developer ID"
  cp "$ROOT/macos/ExportOptions.plist" "$EXPORT_OPTIONS"
  plutil -replace teamID -string "$TEAM_ID" "$EXPORT_OPTIONS"
  plutil -replace signingCertificate -string "$IDENTITY" "$EXPORT_OPTIONS"
  rm -rf "$EXPORT_DIR"
  run_logged "$BUILD_DIR/export.log" xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$EXPORT_OPTIONS" \
    -exportPath "$EXPORT_DIR"
  [ -d "$APP" ] || die "export did not produce $APP"
}

embed_and_sign() {
  step "Embedding the k9 helper, prompts and third-party notices"
  mkdir -p "$APP/Contents/Helpers"
  ditto --norsrc --noextattr --noacl "$HELPER_BUILD" "$HELPER"
  rm -rf "$APP/Contents/Resources/prompts"
  ditto --norsrc --noextattr --noacl "$ROOT/prompts" "$APP/Contents/Resources/prompts"
  find "$APP/Contents/Resources/prompts" -name .DS_Store -delete
  rm -rf "$APP/Contents/Resources/hub"
  ditto --norsrc --noextattr --noacl "$ROOT/hub" "$APP/Contents/Resources/hub"
  find "$APP/Contents/Resources/hub" -name .DS_Store -delete
  ditto --norsrc --noextattr --noacl "$NOTICES_BUILD" "$NOTICES"
  step "Signing the helper, then the app"
  codesign -f -s "$IDENTITY" --timestamp -o runtime -i "$HELPER_IDENTIFIER" \
    --entitlements "$ROOT/macos/K9Helper.entitlements" "$HELPER"
  codesign -f -s "$IDENTITY" --timestamp -o runtime \
    --preserve-metadata=identifier,entitlements,requirements,flags,runtime "$APP"
}

check_developer_id() {
  local path="$1" executable="$2" info
  info="$(codesign -dvv "$path" 2>&1)" || die "$path is not signed"
  grep -q '^Authority=Developer ID Application: ' <<<"$info" || die "$path is not signed with a Developer ID Application certificate"
  grep -Fxq "TeamIdentifier=$TEAM_ID" <<<"$info" || die "$path is not signed by team $TEAM_ID"
  grep -q '^Timestamp=' <<<"$info" || die "$path has no secure timestamp"
  if [ "$executable" = 1 ]; then
    grep -Eq '^CodeDirectory .*flags=[^ ]*runtime' <<<"$info" || die "$path is not signed with the hardened runtime"
  fi
}

plist_value() {
  plutil -extract "$2" raw -o - "$1" 2>/dev/null || true
}

verify_app() {
  step "Verifying K9.app"
  codesign --verify --deep --strict --verbose=2 "$APP"
  check_developer_id "$APP" 1
  check_developer_id "$HELPER" 1

  local entitlements="$BUILD_DIR/helper-entitlements.plist"
  codesign -d --entitlements - --xml "$HELPER" >"$entitlements" 2>/dev/null || die "could not read the helper's entitlements"
  [ "$(plist_value "$entitlements" 'com\.apple\.security\.cs\.allow-jit')" = true ] || die "the helper is missing com.apple.security.cs.allow-jit"
  grep -q "^Identifier=$HELPER_IDENTIFIER\$" <<<"$(codesign -dvv "$HELPER" 2>&1)" || die "the helper's signing identifier is not $HELPER_IDENTIFIER"

  local app_entitlements="$BUILD_DIR/app-entitlements.plist"
  codesign -d --entitlements - --xml "$APP" >"$app_entitlements" 2>/dev/null || die "could not read the app's entitlements"
  [ -z "$(plist_value "$app_entitlements" 'com\.apple\.security\.get-task-allow')" ] || die "K9.app carries com.apple.security.get-task-allow"

  local framework="$APP/Contents/Frameworks/Sparkle.framework"
  [ -d "$framework" ] || die "Sparkle.framework is not embedded in K9.app"
  check_developer_id "$framework" 0
  local component
  for component in "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app"; do
    [ -e "$component" ] || die "Sparkle component $component is missing"
    check_developer_id "$component" 1
  done
  if [ -d "$framework/Versions/B/XPCServices" ]; then
    for component in "$framework/Versions/B/XPCServices"/*.xpc; do
      [ -e "$component" ] || continue
      check_developer_id "$component" 1
    done
  fi

  local info="$APP/Contents/Info.plist" key value
  for key in CFBundleShortVersionString CFBundleVersion; do
    value="$(plist_value "$info" "$key")"
    [ "$value" = "$VERSION" ] || die "K9.app $key is '$value', expected $VERSION"
  done
  value="$(plist_value "$info" SUFeedURL)"
  [ "$value" = "https://github.com/$GITHUB_REPO/releases/latest/download/appcast.xml" ] || die "K9.app SUFeedURL is '$value'"
  [ -n "$(plist_value "$info" SUPublicEDKey)" ] || die "K9.app has no SUPublicEDKey"
  [ -n "$(plist_value "$info" LSMinimumSystemVersion)" ] || die "K9.app has no LSMinimumSystemVersion"

  local binary archs
  for binary in "$APP/Contents/MacOS/K9" "$HELPER"; do
    archs="$(lipo -archs "$binary")"
    [ "$archs" = arm64 ] || die "$binary has architectures '$archs', expected arm64 only"
  done

  [ -s "$NOTICES" ] || die "K9.app has no third-party notices at ${NOTICES#"$APP/"}"
  grep -Fqx "K9 $VERSION THIRD-PARTY NOTICES" "$NOTICES" || die "${NOTICES#"$APP/"} does not describe K9 $VERSION"
  [ -s "$APP/Contents/Resources/en.lproj/Credits.rtf" ] || die "K9.app has no Credits.rtf for the About panel"

  check_helper_version "$HELPER"
  printf 'signatures, entitlements, Sparkle components, notices, version %s and arm64 checks passed\n' "$VERSION"
}

notarize() {
  local file="$1" label="$2" output id status stderr_log log rc=0
  step "Notarizing $label"
  stderr_log="$BUILD_DIR/notary-$label-submit.stderr"
  output="$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 30m --output-format json 2>"$stderr_log")" || rc=$?
  printf '%s\n' "$output" >"$BUILD_DIR/notary-$label-submit.json"
  id="$(plutil -extract id raw -o - - <<<"$output" 2>/dev/null || true)"
  status="$(plutil -extract status raw -o - - <<<"$output" 2>/dev/null || true)"
  if [ -z "$id" ]; then
    cat "$stderr_log" >&2
    die "notarytool submit for $label failed (exit $rc) without a submission id"
  fi
  log="$BUILD_DIR/notary-$label-$id.json"
  xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" "$log" >/dev/null 2>&1 || warn "could not download the notary log for submission $id"
  [ "$status" = Accepted ] || die "notarization of $label finished with status '${status:-unknown}' (submission $id); log: $log"
  if [ -f "$log" ] && plutil -extract issues.0 json -o /dev/null "$log" >/dev/null 2>&1; then
    warn "the notary log for $label lists issues; review $log"
  fi
  printf 'accepted, submission %s, log %s\n' "$id" "$log"
}

staple() {
  xcrun stapler staple "$1"
  xcrun stapler validate "$1"
}

notarize_app() {
  local zip="$BUILD_DIR/K9-notarize.zip"
  rm -f "$zip"
  ditto -c -k --keepParent "$APP" "$zip"
  notarize "$zip" app
  staple "$APP"
}

build_dmg() {
  step "Building the disk image"
  local stage="$BUILD_DIR/dmg"
  rm -rf "$stage" "$DMG_BUILD"
  mkdir -p "$stage"
  ditto "$APP" "$stage/K9.app"
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname K9 -srcfolder "$stage" -ov -fs HFS+ -format UDZO "$DMG_BUILD"
  hdiutil verify -quiet "$DMG_BUILD"
  codesign -s "$IDENTITY" --timestamp -i "$DMG_IDENTIFIER" "$DMG_BUILD"
  codesign --verify --strict "$DMG_BUILD"
  check_developer_id "$DMG_BUILD" 0
}

notarize_dmg() {
  notarize "$DMG_BUILD" dmg
  staple "$DMG_BUILD"
}

assess_gatekeeper() {
  step "Gatekeeper assessment"
  syspolicy_check distribution "$APP"
  spctl -a -t open --context context:primary-signature -vv "$DMG_BUILD"
}

sparkle_signature() {
  if [ -n "${SPARKLE_ED_KEY_FILE:-}" ]; then
    "$SPARKLE_BIN/sign_update" --ed-key-file "$SPARKLE_ED_KEY_FILE" -p "$1"
  else
    "$SPARKLE_BIN/sign_update" -p "$1"
  fi
}

verify_sparkle_signature() {
  xcrun swift - "$1" "$2" "$3" <<'SWIFT'
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let publicKeyData = Data(base64Encoded: arguments[1]),
      let signature = Data(base64Encoded: arguments[2]),
      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData),
      let contents = FileManager.default.contents(atPath: arguments[3]),
      publicKey.isValidSignature(signature, for: contents)
else { exit(1) }
SWIFT
}

write_appcast() {
  local signature="$1" minimum_system="$2" length pub_date url
  length="$(stat -f %z "$DMG")"
  pub_date="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
  url="https://github.com/$GITHUB_REPO/releases/download/v$VERSION/K9-$VERSION.dmg"
  {
    printf '<?xml version="1.0" encoding="utf-8"?>\n'
    printf '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">\n'
    printf '  <channel>\n'
    printf '    <title>K9</title>\n'
    printf '    <link>https://github.com/%s</link>\n' "$GITHUB_REPO"
    printf '    <item>\n'
    printf '      <title>%s</title>\n' "$VERSION"
    printf '      <pubDate>%s</pubDate>\n' "$pub_date"
    printf '      <sparkle:version>%s</sparkle:version>\n' "$VERSION"
    printf '      <sparkle:shortVersionString>%s</sparkle:shortVersionString>\n' "$VERSION"
    printf '      <sparkle:minimumSystemVersion>%s</sparkle:minimumSystemVersion>\n' "$minimum_system"
    printf '      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>\n'
    if [ -n "$NOTES" ]; then
      printf '      <description sparkle:format="markdown"><![CDATA[\n%s\n]]></description>\n' "${NOTES//]]>/]]]]><![CDATA[>}"
    fi
    printf '      <enclosure url="%s" length="%s" type="application/octet-stream" sparkle:edSignature="%s"/>\n' "$url" "$length" "$signature"
    printf '    </item>\n'
    printf '  </channel>\n'
    printf '</rss>\n'
  } >"$APPCAST"
  xmllint --noout "$APPCAST"
}

publish_outputs() {
  step "Signing the update for Sparkle and writing the appcast"
  mv -f "$DMG_BUILD" "$DMG"
  local signature public_key minimum_system
  signature="$(sparkle_signature "$DMG")" || die "sign_update failed: $signature"
  public_key="$(plist_value "$APP/Contents/Info.plist" SUPublicEDKey)"
  verify_sparkle_signature "$public_key" "$signature" "$DMG" ||
    die "the EdDSA signature of $DMG does not verify against SUPublicEDKey $public_key; sign with the key that matches macos/Info.plist"
  minimum_system="$(plist_value "$APP/Contents/Info.plist" LSMinimumSystemVersion)"
  write_appcast "$signature" "$minimum_system"
  printf '%s\n' "$NOTES" >"$RELEASE_NOTES"
}

human_size() {
  du -sh "$1" | cut -f1
}

print_summary() {
  step "K9 $VERSION is ready"
  printf '  %-14s %s (%s)\n' "app" "$APP" "$(human_size "$APP")"
  printf '  %-14s %s (%s, %s bytes)\n' "disk image" "$DMG" "$(human_size "$DMG")" "$(stat -f %z "$DMG")"
  printf '  %-14s %s\n' "appcast" "$APPCAST"
  printf '  %-14s %s (from CHANGELOG [%s])\n' "release notes" "$RELEASE_NOTES" "$NOTES_SECTION"
  printf '  %-14s %s\n' "logs" "$BUILD_DIR"
  if [ "$NOTARIZE" = 1 ]; then
    printf '  %-14s %s\n' "notarized" "app and disk image, tickets stapled"
  else
    announce_unnotarized
  fi
}

main() {
  case "${1:-}" in
    "" | --check) ;;
    *) die "usage: scripts/dist.sh [--check]  (--check runs the preflight only; it generates the Xcode project, resolves Swift packages and writes the third-party notices into dist/build)" ;;
  esac
  cd "$ROOT"
  resolve_settings
  if [ "$NOTARIZE" = 0 ]; then
    announce_unnotarized
  fi
  preflight
  if [ "${1:-}" = --check ]; then
    printf 'preflight passed\n'
    return 0
  fi
  rm -f "$DMG" "$APPCAST" "$RELEASE_NOTES"
  build_helper
  archive_app
  export_app
  embed_and_sign
  verify_app
  if [ "$NOTARIZE" = 1 ]; then
    notarize_app
  fi
  build_dmg
  if [ "$NOTARIZE" = 1 ]; then
    notarize_dmg
    assess_gatekeeper
  fi
  publish_outputs
  print_summary
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  trap 'report_failed_command "$?" "$BASH_COMMAND"' ERR
  main "$@"
fi
