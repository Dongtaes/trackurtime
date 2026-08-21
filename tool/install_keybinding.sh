#!/usr/bin/env bash
# Registers a GNOME custom keybinding that runs `trackurtime toggle`.
#
# This is not a convenience wrapper around hotkey_manager -- it is the only
# global-hotkey mechanism that works under Wayland. hotkey_manager wraps
# keybinder, keybinder grabs keys through X11, and a Wayland compositor never
# routes keystrokes to another client's XWayland grab. Registration reports
# success and the key never fires. See CLAUDE.md, "M0 spike results".
#
# The command reaches the running app over the single-instance socket, handled
# in linux/runner/main.cc before the Flutter engine starts (~10ms, versus ~1.1s
# if the engine had to boot first).
#
#   ./tool/install_keybinding.sh [BINARY_PATH] [BINDING]
#   ./tool/install_keybinding.sh --uninstall
#
# Defaults to the debug bundle and <Control><Alt>t.
set -euo pipefail

SCHEMA=org.gnome.settings-daemon.plugins.media-keys
KEY_PATH=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/trackurtime/
ITEM="${SCHEMA}.custom-keybinding:${KEY_PATH}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Removes our entry from the list while leaving every other custom keybinding
# alone -- this is the user's desktop configuration, not ours to overwrite.
current_without_ours() {
  gsettings get "$SCHEMA" custom-keybindings \
    | sed "s|'${KEY_PATH}'||; s|, *,|,|g; s|\[ *, *|[|; s|, *\]|]|"
}

if [[ "${1:-}" == "--uninstall" ]]; then
  gsettings set "$SCHEMA" custom-keybindings "$(current_without_ours)"
  gsettings reset-recursively "$ITEM" 2>/dev/null || true
  echo "Removed the TrackUrTime keybinding."
  exit 0
fi

BINARY="${1:-$repo_root/build/linux/x64/debug/bundle/trackurtime}"
BINDING="${2:-<Control><Alt>t}"

if [[ ! -x "$BINARY" ]]; then
  echo "No executable at $BINARY" >&2
  echo "Build it first: flutter build linux --debug" >&2
  exit 1
fi

existing="$(current_without_ours)"
if [[ "$existing" == "@as []" || "$existing" == "[]" ]]; then
  updated="['${KEY_PATH}']"
else
  updated="${existing%]}, '${KEY_PATH}']"
fi

gsettings set "$SCHEMA" custom-keybindings "$updated"
gsettings set "$ITEM" name 'TrackUrTime toggle'
gsettings set "$ITEM" command "$BINARY toggle"
gsettings set "$ITEM" binding "$BINDING"

echo "Bound $BINDING to: $BINARY toggle"
echo "Undo with: $0 --uninstall"
