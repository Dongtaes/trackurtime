#!/usr/bin/env bash
# Extracts each built package and asserts the layout a user depends on.
#
#   ./tool/verify_packages.sh            # every artifact in dist/
#   ./tool/verify_packages.sh dist/x.deb # one artifact
#
# Packaging cannot be unit-tested. This is the substitute: it checks the
# things that would actually break an install, on the real artifact, the
# same way every other platform integration in this project is verified.
#
# No -e on purpose: this is a harness. It must run every check and report
# all the failures, not abort at the first one.
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

source tool/lib/version.sh
source tool/lib/metainfo.sh

failures=0
icon_sizes=(16 32 48 64 128 256 512)

fail() { echo "  FAIL $1"; failures=$((failures + 1)); }
ok()   { echo "  ok   $1"; }

assert() {
  local name="$1" condition="$2"
  if [[ "$condition" == "yes" ]]; then ok "$name"; else fail "$name"; fi
}

# The layout every format shares: the binary, and the two directories the
# Flutter bundle requires to sit beside it.
assert_bundle() {
  local bindir="$1" prefix="$2"
  assert "$prefix: the binary is present and executable" \
    "$([[ -x "$bindir/trackurtime" ]] && echo yes || echo no)"
  assert "$prefix: data/ sits beside the binary" \
    "$([[ -d "$bindir/data" ]] && echo yes || echo no)"
  assert "$prefix: lib/ sits beside the binary" \
    "$([[ -d "$bindir/lib" ]] && echo yes || echo no)"
}

# The native-package layout: /opt tree, PATH symlink, icons, metadata.
assert_native_tree() {
  local root="$1" prefix="$2"
  assert_bundle "$root/opt/trackurtime" "$prefix"

  local link="$root/usr/bin/trackurtime"
  assert "$prefix: /usr/bin/trackurtime is a symlink" \
    "$([[ -L "$link" ]] && echo yes || echo no)"
  assert "$prefix: the symlink points into /opt/trackurtime" \
    "$([[ "$(readlink "$link")" == "/opt/trackurtime/trackurtime" ]] && echo yes || echo no)"

  local missing=0 size
  for size in "${icon_sizes[@]}"; do
    [[ -f "$root/usr/share/icons/hicolor/${size}x${size}/apps/trackurtime.png" ]] || missing=1
  done
  assert "$prefix: all ${#icon_sizes[@]} icon sizes are installed" \
    "$([[ $missing -eq 0 ]] && echo yes || echo no)"

  assert "$prefix: the desktop entry carries the component id" \
    "$([[ -f "$root/usr/share/applications/dev.dongtaes.trackurtime.desktop" ]] && echo yes || echo no)"

  local metainfo="$root/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  assert "$prefix: the metainfo is installed" \
    "$([[ -f "$metainfo" ]] && echo yes || echo no)"
  if [[ -f "$metainfo" ]]; then
    assert "$prefix: the installed metainfo validates" \
      "$(validate_metainfo "$metainfo" >/dev/null 2>&1 && echo yes || echo no)"
  fi
}

verify_deb() {
  local deb="$1"
  echo "deb: $deb"
  local root; root="$(mktemp -d)"
  ar p "$deb" data.tar.gz | tar xz -C "$root"
  assert_native_tree "$root" "deb"

  local control; control="$(ar p "$deb" control.tar.gz | tar xzO ./control)"
  assert "deb: the version matches pubspec.yaml" \
    "$(grep -q "^Version: $(project_version)$" <<< "$control" && echo yes || echo no)"
  assert "deb: the four runtime dependencies are declared" \
    "$(grep '^Depends:' <<< "$control" | grep -q 'libgtk-3-0' \
       && grep '^Depends:' <<< "$control" | grep -q 'libayatana-appindicator3-1' \
       && grep '^Depends:' <<< "$control" | grep -q 'libxss1' \
       && grep '^Depends:' <<< "$control" | grep -q 'libkeybinder-3.0-0' \
       && echo yes || echo no)"
  # Debian has no License control field, so the licence has to be stated
  # where dpkg and every Debian tool actually look for it.
  assert "deb: the copyright file states the licence" \
    "$(grep -q 'GPL-3.0-or-later' "$root/usr/share/doc/trackurtime/copyright" 2>/dev/null && echo yes || echo no)"
  rm -rf "$root"
}

main() {
  local targets=("$@")
  if (( ${#targets[@]} == 0 )); then
    shopt -s nullglob
    targets=(dist/*.deb dist/*.rpm dist/*.AppImage)
    shopt -u nullglob
  fi
  if (( ${#targets[@]} == 0 )); then
    echo "nothing in dist/ to verify" >&2
    exit 1
  fi

  local target
  for target in "${targets[@]}"; do
    case "$target" in
      *.deb)      verify_deb "$target" ;;
      *.rpm)      echo "rpm: $target — no verifier yet" ;;
      *.AppImage) echo "AppImage: $target — no verifier yet" ;;
      *)          fail "unknown artifact type: $target" ;;
    esac
    echo
  done

  if (( failures > 0 )); then
    echo "$failures check(s) failed"
    exit 1
  fi
  echo "all checks passed"
}

main "$@"
