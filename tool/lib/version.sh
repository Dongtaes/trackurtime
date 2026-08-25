# The one place pubspec.yaml is parsed. Sourced, not executed.
#
#   source tool/lib/version.sh
#   project_version   # -> 0.1.0

project_version() {
  local raw
  raw="$(grep '^version:' pubspec.yaml | awk '{print $2}')"
  if [[ -z "$raw" ]]; then
    echo "no version: line in pubspec.yaml" >&2
    return 1
  fi
  # Flutter versions may carry a +build suffix. Package versions may not.
  echo "${raw%%+*}"
}
