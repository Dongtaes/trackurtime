#!/usr/bin/env bash
# Builds an AppImage from the release bundle.
#
#   ./tool/package_appimage.sh [VERSION]
#
# Output: dist/TrackUrTime-<version>-x86_64.AppImage
#
# appimagetool is downloaded to build/tools on first run. It is itself an
# AppImage, so it needs FUSE; where FUSE is unavailable the script falls back
# to extracting it, which works in containers and CI.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

# pubspec.yaml is parsed in exactly one place, tool/lib/version.sh. This
# script used to keep its own grep|awk|cut of it, which is how the AppImage
# and the native packages could end up disagreeing about the version.
source tool/lib/version.sh
source tool/lib/changelog.sh
source tool/lib/metainfo.sh

version="${1:-$(project_version)}"
bundle="build/linux/x64/release/bundle"
tools="build/tools"

if [[ ! -x "$bundle/trackurtime" ]]; then
  echo "No release bundle. Build it first:" >&2
  echo "  flutter build linux --release" >&2
  exit 1
fi

appimagetool="$tools/appimagetool"
if [[ ! -x "$appimagetool" ]]; then
  echo "Fetching appimagetool..."
  mkdir -p "$tools"
  curl -fsSL -o "$appimagetool" \
    https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
  chmod +x "$appimagetool"
fi

appdir="build/TrackUrTime.AppDir"
rm -rf "$appdir"

install -d "$appdir/usr/bin"
cp -r "$bundle"/. "$appdir/usr/bin/"

# An AppImage needs the desktop file, the icon and AppRun at the AppDir root.
# The Exec line is rewritten to the bare binary name: inside an AppImage there
# is no /usr/bin/trackurtime on PATH, and %U would be passed through as an
# argument the socket forwarder would try to interpret as a command.
sed -e 's|^Exec=.*|Exec=trackurtime|' \
    linux/packaging/dev.dongtaes.trackurtime.desktop > "$appdir/dev.dongtaes.trackurtime.desktop"

cp linux/packaging/icon_256.png "$appdir/trackurtime.png"
install -Dm644 linux/packaging/icon_256.png \
  "$appdir/usr/share/icons/hicolor/256x256/apps/trackurtime.png"
install -Dm644 "$appdir/dev.dongtaes.trackurtime.desktop" \
  "$appdir/usr/share/applications/dev.dongtaes.trackurtime.desktop"

# appimaged and some software centres read metadata from inside the image,
# so it ships here too rather than only in the native packages. Validated at
# package time for the same reason stage_tree does: a malformed metainfo has
# no symptom where it is introduced -- the app simply never appears in a
# software centre.
metainfo="$appdir/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
install -d "$(dirname "$metainfo")"
render_metainfo > "$metainfo"
chmod 644 "$metainfo"
validate_metainfo "$metainfo" >/dev/null

cat > "$appdir/AppRun" <<'EOF'
#!/usr/bin/env bash
# Resolve the AppDir even when invoked through a symlink on PATH.
here="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$here/usr/bin/lib:${LD_LIBRARY_PATH:-}"
exec "$here/usr/bin/trackurtime" "$@"
EOF
chmod +x "$appdir/AppRun"

mkdir -p dist
output="dist/TrackUrTime-${version}-x86_64.AppImage"
rm -f "$output"

export ARCH=x86_64
if ! "$appimagetool" "$appdir" "$output" 2>/dev/null; then
  echo "appimagetool failed (usually no FUSE); extracting and retrying..."
  ( cd "$tools" && rm -rf squashfs-root && ./appimagetool --appimage-extract >/dev/null )
  "$tools/squashfs-root/AppRun" "$appdir" "$output"
fi

echo "Built $output ($(du -h "$output" | cut -f1))"
