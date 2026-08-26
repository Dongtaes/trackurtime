# Builds the tree that both the .deb and the .rpm install. Sourced, not
# executed. Both packages install exactly the same files; duplicating the
# layout in two scripts is how the two silently drift apart.
#
#   source tool/lib/stage_tree.sh
#   stage_tree "$staging"

_bundle="build/linux/x64/release/bundle"
_icon_sizes=(16 32 48 64 128 256 512)

stage_tree() {
  local dest="$1"

  if [[ ! -x "$_bundle/trackurtime" ]]; then
    echo "No release bundle. Build it first:" >&2
    echo "  mkdir -p build/native_assets/linux && flutter build linux --release" >&2
    return 1
  fi

  # The app ships as an opt/ tree with a symlink on PATH: the Flutter bundle
  # expects its data/ and lib/ directories to sit beside the binary, so it
  # cannot be split across /usr/bin and /usr/lib the way a plain C program
  # would be.
  install -d "$dest/opt/trackurtime"
  cp -r "$_bundle"/. "$dest/opt/trackurtime/"

  install -d "$dest/usr/bin"
  ln -sf /opt/trackurtime/trackurtime "$dest/usr/bin/trackurtime"

  install -Dm644 linux/packaging/dev.dongtaes.trackurtime.desktop \
    "$dest/usr/share/applications/dev.dongtaes.trackurtime.desktop"

  local size
  for size in "${_icon_sizes[@]}"; do
    install -Dm644 "linux/packaging/icon_${size}.png" \
      "$dest/usr/share/icons/hicolor/${size}x${size}/apps/trackurtime.png"
  done

  local metainfo="$dest/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  install -d "$(dirname "$metainfo")"
  render_metainfo > "$metainfo"
  chmod 644 "$metainfo"
  # Validate at package time, not only in CI. A malformed metainfo file does
  # not break installation — the app just never appears in a software
  # centre, which is a failure with no symptom where it is introduced.
  validate_metainfo "$metainfo" >/dev/null

  install -Dm644 /dev/stdin "$dest/usr/share/doc/trackurtime/copyright" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: trackurtime
Source: https://github.com/Dongtaes/trackurtime

Files: *
Copyright: Dongtaes <ardanazimatalay@gmail.com>
License: GPL-3.0-or-later
 This program is free software: you can redistribute it and/or modify it
 under the terms of the GNU General Public License as published by the Free
 Software Foundation, either version 3 of the License, or (at your option)
 any later version.
 .
 This program is distributed in the hope that it will be useful, but WITHOUT
 ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
 more details.
 .
 On Debian systems, the complete text of the GNU General Public License
 version 3 can be found in "/usr/share/common-licenses/GPL-3".
EOF
}
