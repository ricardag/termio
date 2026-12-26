#!/usr/bin/env bash
# Builds the dev channel and puts it in /Applications without ending its sessions:
# the running daemon is handed off to the new binary instead of being restarted.
set -euo pipefail

repository="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
installed="/Applications/termio-dev.app"
daemon="$installed/Contents/Helpers/Termio Dev Server.app/Contents/MacOS/termio-dev"
toolchains="$HOME/.local/share/termiod-toolchains/zig-0.17.0:/opt/homebrew/opt/rustup/bin"

export PATH="$toolchains:$PATH"
export TERMIO_CHANNEL=dev

"$repository/scripts/build-app.sh"

running() { pgrep -f "$installed/Contents/MacOS/termio\$" >/dev/null; }
if running; then
    osascript -e 'tell application id "sh.termio.app.dev" to quit'
    for _ in $(seq 1 40); do running || break; sleep 0.5; done
    if running; then
        echo "termio-dev did not quit; nothing was replaced." >&2
        exit 1
    fi
fi

previous="$(mktemp -d)"
if [ -d "$installed" ]; then
    mv "$installed" "$previous/"
fi
ditto "$repository/termio-dev.app" "$installed"
rm -rf "$previous"

# A handed-off daemon runs as `serve`, a freshly started one as `server run`.
if pgrep -f "termio-dev (server run|serve )" >/dev/null; then
    "$daemon" server handoff
fi
open "$installed"
