#!/usr/bin/env bash
# Installs ./build/claude-desktop for the current user only (no sudo):
#   ~/.local/opt/claude-desktop, ~/.local/bin/claude-desktop, a menu entry.
#   ./install.sh --uninstall   removes all of it (your chats/settings in
#                              ~/.config/Claude are left alone).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OPT="$HOME/.local/opt/claude-desktop"
BIN="$HOME/.local/bin/claude-desktop"
APPS="$HOME/.local/share/applications"
ICONS="$HOME/.local/share/icons/hicolor/256x256/apps"

if [ "${1:-}" = "--uninstall" ]; then
  rm -rf "$OPT"; rm -f "$BIN" "$APPS/claude-desktop.desktop" "$ICONS/claude-desktop.png"
  update-desktop-database "$APPS" 2>/dev/null || true
  echo "Uninstalled."; exit 0
fi

[ -x "$HERE/build/claude-desktop/claude-desktop" ] || { echo "run ./build.sh first" >&2; exit 1; }
mkdir -p "$HOME/.local/opt" "$HOME/.local/bin" "$APPS" "$ICONS"
rm -rf "$OPT"; cp -a "$HERE/build/claude-desktop" "$OPT"
# A wrapper file, not a symlink, so writing over it can never reach the app.
rm -f "$BIN"
printf '#!/bin/sh\nexec "%s/claude-desktop.sh" "$@"\n' "$OPT" > "$BIN"; chmod 755 "$BIN"
cp "$OPT/claude-desktop.png" "$ICONS/claude-desktop.png"
sed "s|@EXEC@|$BIN|; s|@ICON@|claude-desktop|" "$HERE/packaging/claude-desktop.desktop.in" > "$APPS/claude-desktop.desktop"
update-desktop-database "$APPS" 2>/dev/null || true
echo "Installed Claude Desktop $(cat "$OPT/CLAUDE_VERSION"): menu → Claude, or run 'claude-desktop'."
