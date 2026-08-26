#!/usr/bin/env bash
# Builds a .deb from the release bundle.
#
# Uses ar and tar directly rather than dpkg-deb, because a .deb *is* an ar
# archive of three members and requiring dpkg would mean this package can only
# be built on a Debian machine. It is developed on Fedora.
#
#   ./tool/package_deb.sh [VERSION]
#
# Output: dist/trackurtime_<version>_amd64.deb
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

source tool/lib/version.sh
source tool/lib/changelog.sh
source tool/lib/metainfo.sh
source tool/lib/stage_tree.sh

version="${1:-$(project_version)}"
arch=amd64

staging="$(mktemp -d)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$staging" "$build_dir"' EXIT

stage_tree "$staging"

installed_kb="$(du -ks "$staging" | cut -f1)"

install -d "$staging/DEBIAN"
cat > "$staging/DEBIAN/control" <<EOF
Package: trackurtime
Version: $version
Section: utils
Priority: optional
Architecture: $arch
Depends: libgtk-3-0, libayatana-appindicator3-1, libxss1, libkeybinder-3.0-0
Installed-Size: $installed_kb
Maintainer: Dongtaes <ardanazimatalay@gmail.com>
Description: Personal time tracker with nested tasks and a tray timer
 Tracks time against a tree of tasks of any depth, with stopwatch, countdown
 and Pomodoro timers, recorded breaks, idle detection, weekly reports and
 CSV/JSON export. Elapsed time is derived from timestamps, so suspending the
 machine mid-session does not lose time.
EOF
# Redirection applies the caller's umask, so without this the control member
# ships 0600 under `umask 077` -- and two builds of the same source stop being
# byte-identical depending on who ran them.
chmod 644 "$staging/DEBIAN/control"

echo '2.0' > "$build_dir/debian-binary"
chmod 644 "$build_dir/debian-binary"

# --sort=name and a fixed mtime make the archive reproducible: two builds of
# the same source produce byte-identical packages.
tar_common=(--sort=name --owner=root --group=root --numeric-owner
            --mtime=@0 --format=gnu)

( cd "$staging" && tar "${tar_common[@]}" -czf "$build_dir/control.tar.gz" \
    -C DEBIAN . )
( cd "$staging" && tar "${tar_common[@]}" -czf "$build_dir/data.tar.gz" \
    --exclude=./DEBIAN . )

mkdir -p dist
output="dist/trackurtime_${version}_${arch}.deb"
rm -f "$output"

# Member order matters: dpkg requires debian-binary first.
ar rcD "$output" \
  "$build_dir/debian-binary" \
  "$build_dir/control.tar.gz" \
  "$build_dir/data.tar.gz"

echo "Built $output ($(du -h "$output" | cut -f1))"
echo "Install with: sudo apt install ./$output"
