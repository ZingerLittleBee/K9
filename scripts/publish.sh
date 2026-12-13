#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/scripts/release-common.sh"

RELEASE_BRANCH="main"
REMOTE="origin"
RESTORE_ON_EXIT=0

remote_tag_versions() {
  local refs
  refs="$(git ls-remote --tags --refs "$REMOTE")" || die "could not list tags on $REMOTE"
  sed -n -E 's#^[0-9a-f]+[[:space:]]+refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)$#\1#p' <<<"$refs"
}

newest_tag_version() {
  local remote local_tags
  remote="$(remote_tag_versions)" || exit 1
  local_tags="$(git tag --list 'v*' | sed -n -E 's/^v([0-9]+\.[0-9]+\.[0-9]+)$/\1/p')"
  printf '%s\n%s\n' "$remote" "$local_tags" | sed '/^$/d' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1
}

resolve_version() {
  local heading tag requested
  heading="$(latest_changelog_version "$CHANGELOG")"
  tag="$(newest_tag_version)" || exit 1
  DECLARED_VERSION="$(marketing_version "$PROJECT_YML")" || die "expected exactly one MARKETING_VERSION in $PROJECT_YML"
  if [ "$heading" != "$tag" ]; then
    die "the newest released heading in $CHANGELOG is [${heading:-none}] but the newest tag is ${tag:+v}${tag:-none}; one of them is wrong, fix it before publishing"
  fi
  PREVIOUS_VERSION="$heading"
  if [ -n "${VERSION:-}" ]; then
    requested="${VERSION#v}"
    is_semver "$requested" || die "VERSION must be X.Y.Z (prereleases are not supported), got '$VERSION'"
    if [ -n "$PREVIOUS_VERSION" ] && ! version_gt "$requested" "$PREVIOUS_VERSION"; then
      die "VERSION $requested is not newer than the latest release $PREVIOUS_VERSION"
    fi
    RELEASE_VERSION="$requested"
    VERSION_ORIGIN="explicit VERSION${PREVIOUS_VERSION:+, previous $PREVIOUS_VERSION}"
  elif [ -n "$PREVIOUS_VERSION" ]; then
    RELEASE_VERSION="$(bump_patch "$PREVIOUS_VERSION")"
    VERSION_ORIGIN="patch bump from $PREVIOUS_VERSION"
  else
    is_semver "$DECLARED_VERSION" || die "MARKETING_VERSION in $PROJECT_YML must be X.Y.Z, got '$DECLARED_VERSION'"
    RELEASE_VERSION="$DECLARED_VERSION"
    VERSION_ORIGIN="first release, MARKETING_VERSION from $PROJECT_YML"
  fi
  TAG="v$RELEASE_VERSION"
  DMG="dist/K9-$RELEASE_VERSION.dmg"
  APPCAST="dist/appcast.xml"
  RELEASE_NOTES="dist/release-notes.md"
}

origin_is_release_repo() {
  local url
  url="$(git config --get "remote.$REMOTE.url" || true)"
  url="${url%.git}"
  case "$url" in
    "https://github.com/$GITHUB_REPO" | "git@github.com:$GITHUB_REPO" | "ssh://git@github.com/$GITHUB_REPO") return 0 ;;
    *) return 1 ;;
  esac
}

preflight() {
  local problems="" branch changes count listing remote_head dist_output

  add_problem() {
    problems="$problems  - $*"$'\n'
  }

  command -v gh >/dev/null 2>&1 || add_problem "gh is not installed"

  branch="$(git symbolic-ref --quiet --short HEAD || true)"
  [ "$branch" = "$RELEASE_BRANCH" ] || add_problem "on branch '${branch:-detached HEAD}'; releases are cut from $RELEASE_BRANCH"

  changes="$(git status --porcelain --untracked-files=normal)"
  if [ -n "$changes" ]; then
    count="$(wc -l <<<"$changes" | tr -d ' ')"
    listing="$(head -n 10 <<<"$changes")"
    if [ "$count" -gt 10 ]; then
      listing="$listing"$'\n'"... and $((count - 10)) more"
    fi
    add_problem "the working tree is not clean:"$'\n'"$(indent "      " <<<"$listing")"
  fi

  origin_is_release_repo || add_problem "$REMOTE is $(git config --get "remote.$REMOTE.url" || printf 'not set'), expected github.com/$GITHUB_REPO"

  remote_head="$(git ls-remote "$REMOTE" "refs/heads/$RELEASE_BRANCH" | cut -f1)" || remote_head=""
  if [ -z "$remote_head" ]; then
    add_problem "could not read $RELEASE_BRANCH from $REMOTE"
  elif ! git merge-base --is-ancestor "$remote_head" HEAD 2>/dev/null; then
    add_problem "$REMOTE/$RELEASE_BRANCH has commits that are not in HEAD; pull first"
  fi

  if ! changelog_has_heading "$CHANGELOG" Unreleased; then
    add_problem "$CHANGELOG has no ## [Unreleased] section"
  elif ! notes_have_entries "$NOTES"; then
    add_problem "$CHANGELOG [Unreleased] is empty: there is nothing to release"
  fi
  if changelog_has_heading "$CHANGELOG" "$RELEASE_VERSION"; then
    add_problem "$CHANGELOG already has a [$RELEASE_VERSION] section"
  fi

  if git rev-parse --quiet --verify "refs/tags/$TAG" >/dev/null; then
    add_problem "tag $TAG already exists locally"
  fi
  if [ -n "$(git ls-remote --tags "$REMOTE" "refs/tags/$TAG")" ]; then
    add_problem "tag $TAG already exists on $REMOTE"
  fi

  if command -v gh >/dev/null 2>&1; then
    if ! gh auth status --hostname github.com >/dev/null 2>&1; then
      add_problem "gh is not signed in to github.com; run gh auth login"
    elif gh release view "$TAG" -R "$GITHUB_REPO" >/dev/null 2>&1; then
      add_problem "a GitHub release $TAG already exists in $GITHUB_REPO"
    fi
  fi

  if ! dist_output="$(VERSION="$RELEASE_VERSION" NOTARIZE=1 "$ROOT/scripts/dist.sh" --check 2>&1)"; then
    add_problem "build preflight (scripts/dist.sh --check) failed:"$'\n'"$(indent "      " <<<"$dist_output")"
  fi

  if [ -n "$problems" ]; then
    printf 'Cannot publish %s:\n%s' "$TAG" "$problems" >&2
    exit 1
  fi
}

release_command_text() {
  printf 'gh release create %s -R %s --title "K9 %s" --notes-file %s --latest --verify-tag %s %s' \
    "$TAG" "$GITHUB_REPO" "$RELEASE_VERSION" "$RELEASE_NOTES" "$DMG" "$APPCAST"
}

print_plan() {
  local version_line link_note=""
  if grep -q '^\[Unreleased\]: ' "$CHANGELOG"; then
    link_note=", link references updated"
  fi
  if [ "$DECLARED_VERSION" = "$RELEASE_VERSION" ]; then
    version_line="MARKETING_VERSION $DECLARED_VERSION (already the release version, unchanged)"
  else
    version_line="MARKETING_VERSION $DECLARED_VERSION -> $RELEASE_VERSION"
  fi

  printf 'Publish %s  (%s)\n\n' "$TAG" "$VERSION_ORIGIN"
  printf '  %-19s %s\n' "$CHANGELOG" "[Unreleased] -> [$RELEASE_VERSION] - $TODAY, new empty [Unreleased]$link_note"
  printf '  %-19s %s\n' "$PROJECT_YML" "$version_line"
  printf '  %-19s %s\n' "derived files" "none: package.json is private (declares nothing), macos/K9.xcodeproj is"
  printf '  %-19s %s\n' "" "generated by xcodegen and git-ignored, and Package.resolved lives inside it"
  printf '\n'
  printf '  %-19s %s\n' "build" "VERSION=$RELEASE_VERSION NOTARIZE=1 scripts/dist.sh (Developer ID, notarized, stapled)"
  printf '  %-19s %s\n' "" "-> $DMG, $APPCAST, $RELEASE_NOTES"
  printf '  %-19s %s\n' "commit" "chore: release $TAG ($CHANGELOG, $PROJECT_YML)"
  printf '  %-19s %s\n' "push" "$REMOTE $RELEASE_BRANCH"
  printf '  %-19s %s\n' "tag" "$TAG (annotated) -> $REMOTE"
  printf '  %-19s %s\n' "release" "local build (Mode 2): gh release create $TAG --title \"K9 $RELEASE_VERSION\" --latest"
  printf '  %-19s %s\n' "" "assets $DMG, $APPCAST; notes from CHANGELOG [$RELEASE_VERSION]"
  printf '  %-19s %s\n' "verify" "gh release view $TAG: not a draft, body equals the notes, both assets uploaded"
  printf '\nRelease notes (from CHANGELOG [Unreleased]):\n'
  indent "  " <<<"$NOTES"
  printf '\n'
}

resolve_flags() {
  if [ "$(flag_state "${DRY_RUN:-}")" = off ]; then
    DRY_RUN=0
  else
    DRY_RUN=1
  fi
  case "$(flag_state "${YES:-}")" in
    on) YES=1 ;;
    off) YES=0 ;;
    *) die "YES must be 1, true or yes to skip the confirmation, or 0, false or no; got '$YES'" ;;
  esac
}

confirm() {
  local answer=""
  if [ "$YES" = 1 ]; then
    return 0
  fi
  [ -t 0 ] || die "no terminal to confirm on; review the plan with DRY_RUN=1, then rerun with YES=1"
  printf 'Proceed? [y/N] '
  read -r answer || true
  case "$answer" in
    y | Y | yes | YES | Yes) ;;
    *)
      printf 'Aborted; nothing was changed.\n'
      exit 1
      ;;
  esac
}

restore_version_files() {
  if [ "$RESTORE_ON_EXIT" = 1 ]; then
    RESTORE_ON_EXIT=0
    git checkout -- "$CHANGELOG" "$PROJECT_YML"
    printf 'Restored %s and %s; nothing was committed.\n' "$CHANGELOG" "$PROJECT_YML" >&2
  fi
}

apply_version() {
  step "Cutting $CHANGELOG and setting MARKETING_VERSION"
  RESTORE_ON_EXIT=1
  cut_changelog "$CHANGELOG" "$RELEASE_VERSION" "$TODAY" "$PREVIOUS_VERSION" || die "could not cut $CHANGELOG"
  [ "$(changelog_section "$CHANGELOG" "$RELEASE_VERSION")" = "$NOTES" ] || die "the cut [$RELEASE_VERSION] section does not match [Unreleased]"
  [ -z "$(changelog_section "$CHANGELOG" Unreleased)" ] || die "the new [Unreleased] section is not empty"
  set_marketing_version "$PROJECT_YML" "$RELEASE_VERSION"
  [ "$(marketing_version "$PROJECT_YML")" = "$RELEASE_VERSION" ] || die "could not set MARKETING_VERSION in $PROJECT_YML"
}

build_release() {
  step "Building K9 $RELEASE_VERSION"
  VERSION="$RELEASE_VERSION" NOTARIZE=1 "$ROOT/scripts/dist.sh" || die "the build failed"
  local file
  for file in "$DMG" "$APPCAST" "$RELEASE_NOTES"; do
    [ -s "$file" ] || die "the build did not produce $file"
  done
  [ "$(cat "$RELEASE_NOTES")" = "$NOTES" ] || die "$RELEASE_NOTES does not match CHANGELOG [$RELEASE_VERSION]"
}

commit_and_tag() {
  step "Committing, pushing and tagging $TAG"
  git commit --quiet -m "chore: release $TAG" -- "$CHANGELOG" "$PROJECT_YML"
  RESTORE_ON_EXIT=0
  git push "$REMOTE" "HEAD:refs/heads/$RELEASE_BRANCH" ||
    die "pushing the release commit failed; it exists only locally. Fix the cause, then run: git push $REMOTE $RELEASE_BRANCH && git tag -a $TAG -m \"K9 $RELEASE_VERSION\" && git push $REMOTE $TAG && $(release_command_text)"
  git tag -a "$TAG" -m "K9 $RELEASE_VERSION"
  git push "$REMOTE" "refs/tags/$TAG" ||
    die "pushing tag $TAG failed after the release commit was pushed. Run: git push $REMOTE $TAG && $(release_command_text)"
}

create_release() {
  step "Creating the GitHub release $TAG"
  gh release create "$TAG" -R "$GITHUB_REPO" --title "K9 $RELEASE_VERSION" --notes-file "$RELEASE_NOTES" --latest --verify-tag "$DMG" "$APPCAST" ||
    die "creating the GitHub release failed after tag $TAG was pushed; do not rerun make publish. Delete any draft $TAG release that was left behind (gh release delete $TAG -R $GITHUB_REPO keeps the tag), then run: $(release_command_text)"
}

verify_release() {
  step "Verifying the GitHub release $TAG"
  local problems="" draft body assets file name size
  draft="$(gh release view "$TAG" -R "$GITHUB_REPO" --json isDraft --jq .isDraft)" || die "could not read release $TAG"
  [ "$draft" = false ] || problems="$problems  - the release is a draft"$'\n'
  body="$(gh release view "$TAG" -R "$GITHUB_REPO" --json body --jq .body | tr -d '\r')"
  [ "$body" = "$NOTES" ] || problems="$problems  - the release body differs from CHANGELOG [$RELEASE_VERSION]; fix with: gh release edit $TAG -R $GITHUB_REPO --notes-file $RELEASE_NOTES"$'\n'
  assets="$(gh release view "$TAG" -R "$GITHUB_REPO" --json assets --jq '.assets[] | select(.state == "uploaded") | "\(.name) \(.size)"')"
  for file in "$DMG" "$APPCAST"; do
    name="$(basename "$file")"
    size="$(stat -f %z "$file")"
    grep -Fxq "$name $size" <<<"$assets" ||
      problems="$problems  - asset $name ($size bytes) is missing or incomplete; fix with: gh release upload $TAG -R $GITHUB_REPO $file --clobber"$'\n'
  done
  if [ -n "$problems" ]; then
    printf 'Release %s was created but is not right:\n%s' "$TAG" "$problems" >&2
    exit 1
  fi
  printf 'Published %s: %s\n' "$TAG" "$(gh release view "$TAG" -R "$GITHUB_REPO" --json url --jq .url)"
}

main() {
  cd "$ROOT"
  resolve_flags
  command -v git >/dev/null 2>&1 || die "git is not installed"
  TODAY="$(date +%Y-%m-%d)"
  resolve_version
  NOTES="$(changelog_section "$CHANGELOG" Unreleased)"
  preflight
  print_plan
  if [ "$DRY_RUN" = 1 ]; then
    printf 'Dry run: nothing was changed.\n'
    return 0
  fi
  confirm
  trap restore_version_files EXIT
  apply_version
  build_release
  commit_and_tag
  create_release
  verify_release
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  trap 'report_failed_command "$?" "$BASH_COMMAND"' ERR
  main "$@"
fi
