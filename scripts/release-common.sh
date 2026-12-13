GITHUB_REPO="ZingerLittleBee/K9"
DEFAULT_TEAM_ID="9VM4RM39R3"
DEFAULT_NOTARY_PROFILE="K9-notary"
CHANGELOG="CHANGELOG.md"
PROJECT_YML="macos/project.yml"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

step() {
  printf '\n==> %s\n' "$*"
}

indent() {
  awk -v prefix="$1" '{ print (length($0) ? prefix $0 : $0) }'
}

report_failed_command() {
  if [ "$BASH_SUBSHELL" -eq 0 ]; then
    printf 'error: command failed with exit code %s: %s\n' "$1" "$2" >&2
  fi
}

flag_state() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    "" | 0 | false | no) printf 'off\n' ;;
    1 | true | yes) printf 'on\n' ;;
    *) printf 'unknown\n' ;;
  esac
}

is_semver() {
  [[ "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]
}

version_gt() {
  local left right index
  IFS=. read -r -a left <<<"$1"
  IFS=. read -r -a right <<<"$2"
  for index in 0 1 2; do
    if [ "${left[$index]}" -gt "${right[$index]}" ]; then
      return 0
    fi
    if [ "${left[$index]}" -lt "${right[$index]}" ]; then
      return 1
    fi
  done
  return 1
}

bump_patch() {
  local major minor patch
  IFS=. read -r major minor patch <<<"$1"
  printf '%s.%s.%s\n' "$major" "$minor" "$((patch + 1))"
}

marketing_version() {
  awk '
    /^[[:space:]]*MARKETING_VERSION:/ {
      value = $0
      sub(/^[[:space:]]*MARKETING_VERSION:[[:space:]]*/, "", value)
      gsub(/[" \t\r]/, "", value)
      count++
    }
    END {
      if (count != 1) exit 1
      print value
    }
  ' "$1"
}

set_marketing_version() {
  local file="$1" version="$2" tmp
  tmp="$(mktemp "$file.XXXXXX")"
  awk -v version="$version" '
    /^[[:space:]]*MARKETING_VERSION:/ {
      match($0, /^[[:space:]]*MARKETING_VERSION:/)
      print substr($0, 1, RLENGTH) " \"" version "\""
      next
    }
    { print }
  ' "$file" >"$tmp"
  cat "$tmp" >"$file"
  rm -f "$tmp"
}

changelog_has_heading() {
  awk -v name="$2" '
    index($0, "## [" name "]") == 1 { found = 1 }
    END { exit !found }
  ' "$1"
}

changelog_section() {
  awk -v name="$2" '
    /^## \[/ {
      if (inside) exit
      if (index($0, "## [" name "]") == 1) inside = 1
      next
    }
    !inside { next }
    /^\[(Unreleased|[0-9]+\.[0-9]+\.[0-9]+)\]:[[:space:]]/ { next }
    { lines[++count] = $0 }
    END {
      first = 1
      while (first <= count && lines[first] ~ /^[[:space:]]*$/) first++
      last = count
      while (last >= first && lines[last] ~ /^[[:space:]]*$/) last--
      for (i = first; i <= last; i++) print lines[i]
    }
  ' "$1"
}

notes_have_entries() {
  grep -Eqv '^(#|[[:space:]]*$)' <<<"$1"
}

latest_changelog_version() {
  awk '
    match($0, /^## \[[0-9]+\.[0-9]+\.[0-9]+\]/) {
      print substr($0, 5, RLENGTH - 5)
      exit
    }
  ' "$1"
}

cut_changelog() {
  local file="$1" version="$2" date="$3" previous="$4" tmp
  tmp="$(mktemp "$file.XXXXXX")"
  awk -v version="$version" -v date="$date" -v previous="$previous" -v repo="$GITHUB_REPO" '
    !cut && index($0, "## [Unreleased]") == 1 {
      print "## [Unreleased]"
      print ""
      print "## [" version "] - " date
      cut = 1
      next
    }
    index($0, "[Unreleased]: ") == 1 {
      print "[Unreleased]: https://github.com/" repo "/compare/v" version "...HEAD"
      if (previous != "") {
        print "[" version "]: https://github.com/" repo "/compare/v" previous "...v" version
      } else {
        print "[" version "]: https://github.com/" repo "/releases/tag/v" version
      }
      next
    }
    { print }
    END { if (!cut) exit 1 }
  ' "$file" >"$tmp" || {
    rm -f "$tmp"
    return 1
  }
  cat "$tmp" >"$file"
  rm -f "$tmp"
}
