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

version="${1:-$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d+ -f1)}"
bundle="build/linux/x64/release/bundle"
arch=amd64

if [[ ! -x "$bundle/trackurtime" ]]; then
  echo "No release bundle. Build it first:" >&2
  echo "  flutter build linux --release" >&2
  exit 1
fi

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT

# The app ships as an opt/ tree with a symlink on PATH: the Flutter bundle
# expects its data/ and lib/ directories to sit beside the binary, so it cannot
# be split across /usr/bin and /usr/lib the way a plain C program would be.
install -d "$staging/opt/trackurtime"
cp -r "$bundle"/. "$staging/opt/trackurtime/"

install -d "$staging/usr/bin"
ln -sf /opt/trackurtime/trackurtime "$staging/usr/bin/trackurtime"

install -Dm644 linux/packaging/dev.dongtaes.trackurtime.desktop \
  "$staging/usr/share/applications/dev.dongtaes.trackurtime.desktop"

for size in 16 32 48 64 128 256 512; do
  install -Dm644 "linux/packaging/icon_${size}.png" \
    "$staging/usr/share/icons/hicolor/${size}x${size}/apps/trackurtime.png"
done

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

build_dir="$(mktemp -d)"
trap 'rm -rf "$staging" "$build_dir"' EXIT

echo '2.0' > "$build_dir/debian-binary"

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
