#!/bin/zsh
# Renders the app window to a PNG without showing it, from the made-up disk in DemoDisk.swift.
#   scripts/snapshot.sh build/shots/a.png [--mode bubbles|flow] [--theme abyss|frost|moss|dusk]
#                                         [--size 1280x800] [--focus 资料/搬家中转] [--select FILE]
#                                         [--hover 网盘下载] [--tab dropoff] [--state pairing]
#                                         [--menu disks|settings] [--window on] [--scale 3]
set -euo pipefail
source "${0:A:h}/_env.sh"

[[ $# -ge 1 ]] || { echo "usage: scripts/snapshot.sh OUT.png [options]" >&2; exit 2; }
OUT="$1"; shift
swift build -c release --product Heirloom >/dev/null
mkdir -p "$ROOT/build" "${OUT:h}"
"$ROOT/.build/release/Heirloom" --snapshot "$OUT" "$@"
# Run outside its bundle, the binary gets a preferences domain of its own ("Heirloom") that
# AppKit creates even though nothing is saved in it. Remove it again.
defaults delete Heirloom 2>/dev/null || true
rm -f "$HOME/Library/Preferences/Heirloom.plist"
