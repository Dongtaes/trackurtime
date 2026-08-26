#!/usr/bin/env bash
# Refuses a release whose tag disagrees with pubspec.yaml, or whose version
# has no changelog section.
#
#   ./tool/check_release_version.sh v0.1.0
#
# The tag is what a user sees; pubspec.yaml is what the packages are named
# after. A v0.2.0 tag shipping trackurtime_0.1.0_amd64.deb is not noticed
# until somebody reports a bug against the wrong build.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

source tool/lib/version.sh
source tool/lib/changelog.sh

tag="${1:?usage: check_release_version.sh <tag>}"
expected="v$(project_version)"

if [[ "$tag" != "$expected" ]]; then
  echo "tag $tag does not match pubspec.yaml, which says $expected" >&2
  exit 1
fi

# changelog_section fails loudly on an absent or empty section. A release
# with empty notes is indistinguishable from the one before it.
changelog_section "$(project_version)" >/dev/null

echo "$tag matches pubspec.yaml and has release notes"
