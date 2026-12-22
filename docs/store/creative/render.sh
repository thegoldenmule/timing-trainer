#!/bin/bash
# render.sh: redraws header.png and search.png (App Store creative assets) next to this script.
# Needs a Mac with Google Chrome and the Xcode command line tools. Uses its own throwaway Chrome profile.
set -euo pipefail
B=$(cd "$(dirname "$0")" && pwd)
CHROME=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
swiftc -O "$B/src/flatten.swift" -o "$TMP/flatten"
render() { # art w h
  "$CHROME" --headless=new --user-data-dir="$TMP/chrome-$1" --no-first-run --disable-extensions --hide-scrollbars \
    --force-device-scale-factor=1 --force-color-profile=srgb --window-size="$2,$3" --virtual-time-budget=10000 \
    --screenshot="$TMP/$1.png" "file://$B/src/art.html?art=$1" >/dev/null 2>&1
  "$TMP/flatten" "$TMP/$1.png" "$B/$1.png" "$2" "$3"
}
render header 3840 1646 & H=$!; render search 3840 2560 & S=$!
wait $H; wait $S
for f in header search; do
  sips -g pixelWidth -g pixelHeight -g hasAlpha -g space -g profile -g format "$B/$f.png" | awk 'NR>1{printf "%s%s ",$1,$2}END{print ""}' | sed "s/^/$f.png  /"
done
