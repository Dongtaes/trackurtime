#!/usr/bin/env bash
# Unit tests for the tool/lib helpers.
#
#   ./tool/test/lib_test.sh
#
# Plain bash rather than a framework: these helpers are consumed by shell
# scripts, and a Dart test could only exercise them through a subprocess.
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"

failures=0

check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  ok   $name"
  else
    echo "  FAIL $name"
    echo "         expected: $expected"
    echo "         actual:   $actual"
    failures=$((failures + 1))
  fi
}

check_fails() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    echo "  FAIL $name (expected non-zero exit)"
    failures=$((failures + 1))
  else
    echo "  ok   $name"
  fi
}

source tool/lib/version.sh
source tool/lib/changelog.sh

echo "version.sh"
check "the version comes from pubspec.yaml, without any build suffix" \
  "$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d+ -f1)" \
  "$(project_version)"

echo "changelog.sh"
check "a released version yields its notes without the heading" \
  "yes" \
  "$(changelog_section "$(project_version)" | grep -q '^## ' && echo no || echo yes)"

check "the notes are not empty" \
  "yes" \
  "$([[ -n "$(changelog_section "$(project_version)")" ]] && echo yes || echo no)"

check "the date comes from the section heading" \
  "yes" \
  "$(changelog_date "$(project_version)" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' && echo yes || echo no)"

# An unreleased version must fail loudly. A release published with empty
# notes is indistinguishable from the one before it, and by then it is
# too late to fix.
check_fails "an absent version is an error, not empty output" \
  changelog_section 9.9.9
check_fails "an absent version has no date either" \
  changelog_date 9.9.9

echo
if (( failures > 0 )); then
  echo "$failures test(s) failed"
  exit 1
fi
echo "all tests passed"
