# Builds the tree that both the .deb and the .rpm install. Sourced, not
# executed. Both packages install exactly the same files; duplicating the
# layout in two scripts is how the two silently drift apart.
#
#   source tool/lib/stage_tree.sh
#   stage_tree "$staging"

_bundle="build/linux/x64/release/bundle"

# Shared with tool/verify_packages.sh, which sources this file. The verifier
# used to keep its own copy and build its message from it, so adding a size
# here left it reporting "all 7 icon sizes are installed" while one was
# missing -- a green check about the wrong number.
packaging_icon_sizes=(16 32 48 64 128 256 512)

stage_tree() {
  local dest="$1" size _exe metainfo

  if [[ ! -x "$_bundle/trackurtime" ]]; then
    echo "No release bundle. Build it first:" >&2
    echo "  mkdir -p build/native_assets/linux && flutter build linux --release" >&2
    return 1
  fi

  # Checked before anything is copied, not at the validate call below: a tree
  # whose metainfo nothing can validate must not be staged at all. This used
  # to be a silent skip, which is how a metainfo that is not even well-formed
  # XML shipped inside a package that reported every check ok.
  if ! require_appstreamcli; then
    echo "Refusing to stage an unvalidated metainfo file." >&2
    return 1
  fi

  # mktemp -d creates the staging root 0700, and tar records that mode against
  # "./" -- an entry naming the filesystem root, whose mode dpkg applies on
  # unpack. Two builds must also agree regardless of the caller's umask.
  chmod 755 "$dest"

  # The app ships as an opt/ tree with a symlink on PATH: the Flutter bundle
  # expects its data/ and lib/ directories to sit beside the binary, so it
  # cannot be split across /usr/bin and /usr/lib the way a plain C program
  # would be.
  install -d "$dest/opt/trackurtime"
  cp -r "$_bundle"/. "$dest/opt/trackurtime/"

  # cp applies the caller's umask and tar's --owner/--group fixes ownership
  # but never modes, so under `umask 077` the packaged binary shipped as
  # -rwx------ 0/0 and no non-root user could launch the installed app.
  # Normalise explicitly so the payload does not depend on who built it.
  find "$dest/opt/trackurtime" -type d -exec chmod 755 {} +
  find "$dest/opt/trackurtime" -type f -exec chmod 644 {} +
  # Restore the executable bit for whatever the source bundle marks
  # executable, rather than hard-coding the one binary it holds today.
  ( cd "$_bundle" && find . -type f -perm -u+x -print0 ) |
    while IFS= read -r -d '' _exe; do
      chmod 755 "$dest/opt/trackurtime/${_exe#./}"
    done

  install -d "$dest/usr/bin"
  ln -sf /opt/trackurtime/trackurtime "$dest/usr/bin/trackurtime"

  install -Dm644 linux/packaging/dev.dongtaes.trackurtime.desktop \
    "$dest/usr/share/applications/dev.dongtaes.trackurtime.desktop"

  for size in "${packaging_icon_sizes[@]}"; do
    install -Dm644 "linux/packaging/icon_${size}.png" \
      "$dest/usr/share/icons/hicolor/${size}x${size}/apps/trackurtime.png"
  done

  metainfo="$dest/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  install -d "$(dirname "$metainfo")"
  render_metainfo > "$metainfo" || return 1
  chmod 644 "$metainfo"
  # Validate at package time, not only in CI. A malformed metainfo file does
  # not break installation — the app just never appears in a software
  # centre, which is a failure with no symptom where it is introduced.
  validate_metainfo "$metainfo" >/dev/null || return 1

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
