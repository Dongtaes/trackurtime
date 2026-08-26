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
# For packaging_icon_sizes. The verifier used to keep its own copy of the
# list and build its own message from it, so a size added to the packager
# left this reporting "all 7 icon sizes are installed" about a package
# missing one.
source tool/lib/stage_tree.sh

failures=0

# Extraction roots, cleaned up together. Each verify_* makes one with
# mktemp -d and an interrupt mid-extract would otherwise leak ~30 MB per
# artifact. One trap at file scope rather than one per function, so no
# verifier can clobber another's.
temp_roots=()
cleanup_temp_roots() {
  local dir
  for dir in ${temp_roots[@]+"${temp_roots[@]}"}; do rm -rf "$dir"; done
  temp_roots=()
}
trap cleanup_temp_roots EXIT
trap 'cleanup_temp_roots; exit 130' INT
trap 'cleanup_temp_roots; exit 143' TERM

# Sets $extracted_root rather than printing it: a command substitution runs
# in a subshell, so a dir registered there would never reach the parent's
# temp_roots and the trap would have nothing to clean up.
extracted_root=""
extraction_root() {
  extracted_root="$(mktemp -d)"
  temp_roots+=("$extracted_root")
}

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
  for size in "${packaging_icon_sizes[@]}"; do
    [[ -f "$root/usr/share/icons/hicolor/${size}x${size}/apps/trackurtime.png" ]] || missing=1
  done
  assert "$prefix: all ${#packaging_icon_sizes[@]} icon sizes are installed" \
    "$([[ $missing -eq 0 ]] && echo yes || echo no)"

  assert "$prefix: the desktop entry carries the component id" \
    "$([[ -f "$root/usr/share/applications/dev.dongtaes.trackurtime.desktop" ]] && echo yes || echo no)"

  local metainfo="$root/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  assert "$prefix: the metainfo is installed" \
    "$([[ -f "$metainfo" ]] && echo yes || echo no)"
  if [[ -f "$metainfo" ]]; then
    # A verifier that cannot verify has not verified. When appstreamcli is
    # absent this assertion used to print ok about a file nothing had read,
    # so the absence is itself the failure -- not a reason to skip.
    if ! require_appstreamcli; then
      fail "$prefix: the installed metainfo validates (appstreamcli is not installed, so it could not be checked)"
    else
      assert "$prefix: the installed metainfo validates" \
        "$(validate_metainfo "$metainfo" >/dev/null 2>&1 && echo yes || echo no)"
    fi
  fi
}

# Assertions on data.tar.gz's own metadata rather than on an extracted copy.
# Extraction rewrites modes through the extracting user's umask and rewrites
# ownership to that user, so a deb built with --owner/--group/--sort/--mtime
# and --exclude=./DEBIAN stripped from the tar calls -- one that installs a
# /DEBIAN directory into the filesystem root and owns every file as uid 1000
# -- passed every check the extracted tree could make.
assert_deb_archive() {
  local deb="$1" listing
  listing="$(ar p "$deb" data.tar.gz | tar tvz)"

  assert "deb: data.tar.gz carries no DEBIAN entry" \
    "$(grep -qE '(^|/)DEBIAN(/|$)' <<< "$listing" && echo no || echo yes)"

  # tar's second column. --numeric-owner renders root as 0/0; a name there
  # means --owner/--group/--numeric-owner went missing.
  local foreign; foreign="$(awk '$2 != "0/0" { print; exit }' <<< "$listing")"
  assert "deb: every entry in data.tar.gz is owned 0/0" \
    "$([[ -z "$foreign" ]] && echo yes || echo no)"

  # Position 9 of the mode string is other-write. Symlinks are exempt: every
  # symlink is lrwxrwxrwx and the mode is never consulted.
  local writable
  writable="$(awk 'substr($1, 1, 1) != "l" && substr($1, 9, 1) == "w" { print; exit }' <<< "$listing")"
  assert "deb: no entry in data.tar.gz is world-writable" \
    "$([[ -z "$writable" ]] && echo yes || echo no)"

  local mode
  # "./" names the filesystem root, and dpkg applies directory modes on
  # unpack. mktemp -d makes the staging root 0700, so this shipped as
  # drwx------ until the packager chmod'd it.
  mode="$(_deb_entry_mode "$listing" "./")"
  assert "deb: the archive root ./ is drwxr-xr-x" \
    "$([[ "$mode" == "drwxr-xr-x" ]] && echo yes || echo no)"

  # cp applies the builder's umask; under umask 077 this was -rwx------ and
  # no non-root user could launch the installed app.
  mode="$(_deb_entry_mode "$listing" "./opt/trackurtime/trackurtime")"
  assert "deb: the binary is world-executable inside the archive ($mode)" \
    "$([[ "$mode" == "-rwxr-xr-x" ]] && echo yes || echo no)"

  local path
  for path in ./usr/share/applications/dev.dongtaes.trackurtime.desktop \
              ./usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml \
              ./usr/share/doc/trackurtime/copyright; do
    mode="$(_deb_entry_mode "$listing" "$path")"
    assert "deb: ${path##*/} is 644 inside the archive ($mode)" \
      "$([[ "$mode" == "-rw-r--r--" ]] && echo yes || echo no)"
  done
}

_deb_entry_mode() {
  awk -v want="$2" '$NF == want { print $1; exit }' <<< "$1"
}

verify_deb() {
  local deb="$1"
  echo "deb: $deb"
  extraction_root
  local root="$extracted_root"
  ar p "$deb" data.tar.gz | tar xz -C "$root"
  assert_native_tree "$root" "deb"
  assert_deb_archive "$deb"

  # ar p is order-agnostic, so nothing above can see member order -- and dpkg
  # requires debian-binary first or it refuses the archive outright.
  assert "deb: debian-binary is the first ar member" \
    "$([[ "$(ar t "$deb" | head -1)" == "debian-binary" ]] && echo yes || echo no)"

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

verify_rpm() {
  local rpm="$1"
  echo "rpm: $rpm"

  # A verifier that cannot verify has NOT verified. Skipping here would print
  # a clean run about an artifact nothing had opened, which is the same defect
  # validate_metainfo used to have when appstreamcli was absent.
  if ! command -v rpm >/dev/null 2>&1 || ! command -v rpm2cpio >/dev/null 2>&1 \
     || ! command -v cpio >/dev/null 2>&1; then
    fail "rpm: the package could not be inspected (rpm/rpm2cpio/cpio are not installed, so nothing was checked)"
    return 1
  fi

  extraction_root
  local root="$extracted_root" abs
  abs="$(readlink -f "$rpm")"
  ( cd "$root" && rpm2cpio "$abs" | cpio -idm --quiet )
  # The same tree stage_tree built, so the same assertions the deb makes.
  assert_native_tree "$root" "rpm"

  assert "rpm: the version matches pubspec.yaml" \
    "$([[ "$(rpm -qp --queryformat '%{VERSION}' "$rpm" 2>/dev/null)" == "$(project_version)" ]] && echo yes || echo no)"
  assert "rpm: the licence is stated" \
    "$([[ "$(rpm -qp --queryformat '%{LICENSE}' "$rpm" 2>/dev/null)" == "GPL-3.0-or-later" ]] && echo yes || echo no)"
  assert "rpm: the changelog carries this release" \
    "$(rpm -qp --changelog "$rpm" 2>/dev/null | grep -q -- "- $(project_version)-1" && echo yes || echo no)"

  local requires; requires="$(rpm -qp --requires "$rpm" 2>/dev/null)"
  local soname missing=0
  # Dependencies are matched by soname, not by distribution package name.
  # That is what makes a package built on the Ubuntu runner installable on
  # Fedora, and it is worth asserting rather than assuming.
  for soname in libgtk-3.so.0 libayatana-appindicator3.so.1 \
                libkeybinder-3.0.so.0 libXss.so.1 libX11.so.6; do
    grep -q "$soname" <<< "$requires" || { echo "         missing: $soname"; missing=1; }
  done
  assert "rpm: all five runtime sonames are required" \
    "$([[ $missing -eq 0 ]] && echo yes || echo no)"

  # libdartjni.so declares NEEDED libjvm.so. Unfiltered, the automatic
  # dependency generator turns that into a requirement no desktop Fedora
  # can satisfy, and the package simply refuses to install.
  assert "rpm: libjvm.so is not required" \
    "$(grep -q 'libjvm' <<< "$requires" && echo no || echo yes)"

  # The bundled libraries require each other. If they leak into the
  # package's requires while being excluded from its provides, the result
  # is unsatisfiable.
  assert "rpm: no bundled soname leaked into requires" \
    "$(grep -qE 'libapp\.so|libflutter_linux_gtk\.so|_plugin\.so' <<< "$requires" && echo no || echo yes)"

  local provides; provides="$(rpm -qp --provides "$rpm" 2>/dev/null)"
  assert "rpm: the bundled libraries are not advertised system-wide" \
    "$(grep -qE 'libflutter_linux_gtk\.so|_plugin\.so' <<< "$provides" && echo no || echo yes)"

  rm -rf "$root"
}

verify_appimage() {
  local image="$1"
  echo "AppImage: $image"

  local abs
  abs="$(readlink -f "$image")"
  if [[ ! -x "$abs" ]]; then
    fail "AppImage: the image is not executable, so nothing could be extracted or checked"
    return 1
  fi

  extraction_root
  local work="$extracted_root"
  # --appimage-extract rather than mounting: FUSE is unavailable in
  # containers and on CI runners, which is where this runs most often.
  if ! ( cd "$work" && "$abs" --appimage-extract >/dev/null 2>&1 ); then
    fail "AppImage: the image could not be extracted, so nothing was checked"
    return 1
  fi
  local root="$work/squashfs-root"
  if [[ ! -d "$root" ]]; then
    fail "AppImage: --appimage-extract produced no squashfs-root, so nothing was checked"
    return 1
  fi

  # An AppDir puts the whole bundle under usr/bin beside an AppRun, rather
  # than in /opt with a symlink. The format dictates it, so the native-tree
  # assertions do not apply here.
  assert_bundle "$root/usr/bin" "AppImage"
  assert "AppImage: AppRun is present and executable" \
    "$([[ -x "$root/AppRun" ]] && echo yes || echo no)"
  assert "AppImage: the desktop entry sits at the AppDir root" \
    "$([[ -f "$root/dev.dongtaes.trackurtime.desktop" ]] && echo yes || echo no)"
  assert "AppImage: the icon sits at the AppDir root" \
    "$([[ -f "$root/trackurtime.png" ]] && echo yes || echo no)"

  local metainfo="$root/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  assert "AppImage: the metainfo is included" \
    "$([[ -f "$metainfo" ]] && echo yes || echo no)"
  if [[ -f "$metainfo" ]]; then
    # Same rule as the native packages: an absent appstreamcli is the
    # failure, not a reason to print ok about a file nothing has read.
    if ! require_appstreamcli; then
      fail "AppImage: the included metainfo validates (appstreamcli is not installed, so it could not be checked)"
    else
      assert "AppImage: the included metainfo validates" \
        "$(validate_metainfo "$metainfo" >/dev/null 2>&1 && echo yes || echo no)"
    fi
  fi

  # Inside an AppImage there is no /usr/bin/trackurtime on PATH, and %U
  # would be forwarded to the socket command parser as an argument.
  assert "AppImage: Exec is the bare binary name" \
    "$(grep -q '^Exec=trackurtime$' "$root/dev.dongtaes.trackurtime.desktop" 2>/dev/null && echo yes || echo no)"

  rm -rf "$work"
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
      *.rpm)      verify_rpm "$target" ;;
      *.AppImage) verify_appimage "$target" ;;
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
