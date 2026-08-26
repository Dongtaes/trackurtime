# Reads CHANGELOG.md, which is the single source for release notes: the
# AppStream <releases> block and the GitHub Release body both come from
# here, and maintaining them separately guarantees they disagree.
#
#   source tool/lib/changelog.sh
#   changelog_section 0.1.0
#   changelog_date 0.1.0

_changelog_heading() {
  # Matches "## [0.1.0] - 2026-08-25". The brackets are literal, so the
  # version has to be escaped before it reaches grep.
  local version="$1"
  local escaped="${version//./\\.}"
  grep -n "^## \[${escaped}\] - " CHANGELOG.md | head -1
}

changelog_date() {
  local version="$1" heading
  heading="$(_changelog_heading "$version")"
  if [[ -z "$heading" ]]; then
    echo "CHANGELOG.md has no section for $version" >&2
    return 1
  fi
  echo "${heading##* - }"
}

changelog_section() {
  local version="$1" heading start body
  heading="$(_changelog_heading "$version")"
  if [[ -z "$heading" ]]; then
    echo "CHANGELOG.md has no section for $version" >&2
    return 1
  fi
  start="${heading%%:*}"

  # From the line after the heading up to the next "## [" version heading or EOF.
  body="$(awk -v start="$start" '
    NR > start {
      if ($0 ~ /^## \[/) exit
      print
    }
  ' CHANGELOG.md)"

  # Trim leading and trailing blank lines.
  body="$(printf '%s\n' "$body" | sed -e '/./,$!d' | tac | sed -e '/./,$!d' | tac)"

  if [[ -z "$body" ]]; then
    echo "CHANGELOG.md section for $version is empty" >&2
    return 1
  fi
  printf '%s\n' "$body"
}
