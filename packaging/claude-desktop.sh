#!/bin/sh
# Launches the repackaged app from wherever it was installed.
here="$(dirname "$(readlink -f "$0")")"
# Wayland when the session has it, X11 otherwise.
exec "$here/claude-desktop" --ozone-platform-hint=auto --enable-features=WaylandWindowDecorations "$@"
