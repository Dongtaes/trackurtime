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

# Regression test: body lines starting with "## " but not "[" should not
# truncate the section. Without the anchor to "[", a line like "## Important"
# in the body would cause silent truncation.
echo "changelog.sh - regression test"
# Create a temporary directory with the fixture, leaving the real CHANGELOG.md untouched.
fixture_dir="$(mktemp -d)"
cat > "$fixture_dir/CHANGELOG.md" << 'FIXTURE'
# Changelog

## [1.0.0] - 2026-08-25

First paragraph.

## Important note

This is a body line starting with "## " but it's not a version heading.
It should not truncate the section.

More content here.

## [0.9.0] - 2026-08-24

Previous version.
FIXTURE

# Test that the full body is returned, including the "## Important note" line.
# Run in the temp directory so changelog_section reads the fixture.
body="$(cd "$fixture_dir" && changelog_section 1.0.0)"

# The body should contain both the first paragraph and the "## Important" line
if echo "$body" | grep -q "First paragraph" && echo "$body" | grep -q "## Important note"; then
  echo "  ok   body lines starting with ## but not [[ do not truncate"
else
  echo "  FAIL body lines starting with ## but not [[ do not truncate"
  echo "         body contained: $(echo "$body" | head -1)"
  failures=$((failures + 1))
fi

# Clean up temporary directory
rm -rf "$fixture_dir"

source tool/lib/metainfo.sh

echo "metainfo.sh"
rendered="$(mktemp)"; trap 'rm -f "$rendered"' EXIT
render_metainfo > "$rendered"

# Not `xmllint ... && echo yes || echo no`. That reports exactly "no" when
# xmllint is missing as when the XML is malformed, and the two want opposite
# responses: one is "install a package", the other is "the renderer is
# broken". It cost a red CI run against a file appstreamcli accepted on the
# very next line. Same rule as require_appstreamcli -- a validator that
# cannot validate has not validated, and says so.
if ! command -v xmllint >/dev/null 2>&1; then
  echo "  FAIL the rendered metainfo is well-formed XML"
  echo "         xmllint is not installed, so the XML could not be checked."
  echo "         Fedora:        sudo dnf install libxml2"
  echo "         Debian/Ubuntu: sudo apt install libxml2-utils"
  failures=$((failures + 1))
else
  check "the rendered metainfo is well-formed XML" \
    "yes" \
    "$(xmllint --noout "$rendered" 2>/dev/null && echo yes || echo no)"
fi

check "no placeholder survives rendering" \
  "yes" \
  "$(grep -q 'RELEASES' "$rendered" && echo no || echo yes)"

check "the current version appears as a release" \
  "yes" \
  "$(grep -q "version=\"$(project_version)\"" "$rendered" && echo yes || echo no)"

check "the launchable matches the installed desktop file name" \
  "yes" \
  "$(grep -q '<launchable type="desktop-id">dev.dongtaes.trackurtime.desktop</launchable>' "$rendered" && echo yes || echo no)"

# A malformed metainfo file does not break installation. It means the app
# never appears in a software centre, which is a failure with no symptom
# at the point it is introduced.
check "appstreamcli accepts it" \
  "yes" \
  "$(validate_metainfo "$rendered" >/dev/null 2>&1 && echo yes || echo no)"

check "the desktop file is installed under the component id" \
  "yes" \
  "$([[ -f linux/packaging/dev.dongtaes.trackurtime.desktop ]] && echo yes || echo no)"

# Regression test: a bullet wrapped onto a second line must not be
# truncated. _render_bullets used to recognise only lines starting with
# "- ", so a continuation line -- the prevailing wrap style in this repo's
# changelog prose -- was silently dropped, leaving a sentence fragment in
# the rendered <li> even though the XML stayed well-formed.
echo "metainfo.sh - regression test"
fixture_dir="$(mktemp -d)"
cat > "$fixture_dir/CHANGELOG.md" << 'FIXTURE'
# Changelog

## [2.0.0] - 2026-08-01

### Added

- This bullet wraps onto a second line and the continuation must not be
  dropped from the rendered release notes.
FIXTURE

# render_metainfo reads the real metainfo template by its relative path, so
# point it at the real one by absolute path before changing directory --
# only CHANGELOG.md comes from the fixture.
_metainfo_template="$repo_root/linux/packaging/dev.dongtaes.trackurtime.metainfo.xml"
wrapped_rendered="$(cd "$fixture_dir" && render_metainfo)"

check "a bullet's continuation line is joined onto it, not dropped" \
  "yes" \
  "$(grep -q 'This bullet wraps onto a second line and the continuation must not be dropped from the rendered release notes.' <<< "$wrapped_rendered" && echo yes || echo no)"

_metainfo_template="linux/packaging/dev.dongtaes.trackurtime.metainfo.xml"
rm -rf "$fixture_dir"

# Regression test: a heading whose date is missing must make render_metainfo
# fail. It used to emit date="" beside an empty <ul> and return 0 -- bash does
# not inherit errexit into a command substitution, so the failures of
# changelog_date and changelog_section inside $(_render_releases) could not
# reach the caller. appstreamcli calls an empty date a W: rather than an E:,
# so validate_metainfo passed it and the verifier printed ok about a release
# that shipped with no notes and no date.
echo "metainfo.sh - a heading without a date"
fixture_dir="$(mktemp -d)"
cat > "$fixture_dir/CHANGELOG.md" << 'FIXTURE'
# Changelog

## [3.0.0]

### Added

- A release whose heading omits its date.
FIXTURE

_metainfo_template="$repo_root/linux/packaging/dev.dongtaes.trackurtime.metainfo.xml"
dateless_rendered="$(cd "$fixture_dir" && render_metainfo 2>/dev/null)"
dateless_status=$?

check "a heading without a date makes render_metainfo fail" \
  "yes" \
  "$([[ $dateless_status -ne 0 ]] && echo yes || echo no)"

check "no release is rendered with an empty date" \
  "yes" \
  "$(grep -q 'date=""' <<< "$dateless_rendered" && echo no || echo yes)"

_metainfo_template="linux/packaging/dev.dongtaes.trackurtime.metainfo.xml"
rm -rf "$fixture_dir"

echo "check_release_version.sh"
check "the matching tag is accepted" \
  "yes" \
  "$(./tool/check_release_version.sh "v$(project_version)" >/dev/null 2>&1 && echo yes || echo no)"

# A v0.2.0 tag producing trackurtime_0.1.0_amd64.deb is not noticed until
# someone reports a bug against the wrong build.
check_fails "a mismatched tag is refused" \
  ./tool/check_release_version.sh v9.9.9
check_fails "a tag without the leading v is refused" \
  ./tool/check_release_version.sh "$(project_version)"

echo
if (( failures > 0 )); then
  echo "$failures test(s) failed"
  exit 1
fi
echo "all tests passed"
