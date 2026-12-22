#!/bin/bash
# make.sh <source-checkout>: rebuilds the whole App Store screenshot set.
#   out/6.9/01..05.png (1320x2868), out/6.3/01..05.png (1206x2622), out/contact-sheet.png
# Each run works in its own new folder, runs/<time>, and never deletes anything.
# make.sh --recompose <runs/...>: only redo the captions and layout from that run's captures.
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: $0 <source-checkout> | --recompose <run-folder>" >&2; exit 2; }
B=$(cd "$(dirname "$0")" && pwd); T=$B/tools; OUT=$B/out; UDIDS=()
fail() { echo "FAILED: $*" >&2; exit 1; }
cleanup() { for u in ${UDIDS[@]+"${UDIDS[@]}"}; do
  xcrun simctl status_bar "$u" clear 2>/dev/null || true; xcrun simctl shutdown "$u" 2>/dev/null || true; done; }
trap cleanup EXIT
trap 'echo "FAILED at line $LINENO" >&2' ERR

udid() { xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
v=lambda k:[int(x) for x in k.rsplit("iOS-",1)[1].split("-")]
c=[(v(k),x["udid"]) for k,l in d.items() if "iOS-" in k for x in l if x["name"]==sys.argv[1]]
print(max(c)[1])' "$1"; }

capture() { # udid dir
  local u=$1 d=$2 i n
  xcrun simctl bootstatus "$u" -b >/dev/null || return 1
  xcrun simctl ui "$u" appearance dark || return 1
  xcrun simctl status_bar "$u" override --time 9:41 --batteryState discharging --batteryLevel 100 \
    --cellularMode active --cellularBars 4 --dataNetwork wifi --wifiMode active --wifiBars 3 --operatorName '' || return 1
  xcrun simctl install "$u" "$APP" || return 1
  for i in 1 2 3 4 5; do
    SIMCTL_CHILD_SHOT=$i SIMCTL_CHILD_SHOT_READY=$d/$i.ready \
      xcrun simctl launch --terminate-running-process "$u" "$BID" >/dev/null || return 1
    for ((n=0; n<450; n++)); do [ -e "$d/$i.ready" ] && break; sleep 0.1; done
    [ -e "$d/$i.ready" ] || { echo "shot $i never became ready" >&2; return 1; }
    # The simulator now and then paints a black Dynamic Island into a capture: retake until it's gone.
    for ((n=0; n<30; n++)); do
      xcrun simctl io "$u" screenshot --type=png "$d/$i.png" >/dev/null 2>&1 || return 1
      [ "$("$T/px" "$d/$i.png")" = clear ] && break; sleep 0.5
    done
    [ $n -lt 30 ] || { echo "shot $i: the Dynamic Island never cleared" >&2; return 1; }
  done
  xcrun simctl uninstall "$u" com.thegoldenmule.Shots
}

for t in slice px; do [ "$T/$t" -nt "$T/$t.swift" ] || swiftc -O "$T/$t.swift" -o "$T/$t"; done
if [ "$1" = --recompose ]; then
  RUN=$(cd "$2" && pwd)
else
  IN=$(cd "$1" && pwd); RUN=$B/runs/$(date +%Y%m%d-%H%M%S); SRC=$RUN/src
  mkdir -p "$SRC" "$RUN/6.9" "$RUN/6.3"
  rsync -a --exclude .git --exclude build --exclude runs --exclude '*.xcodeproj' --exclude .build "$IN/" "$SRC/"
  /usr/bin/python3 "$T/patch.py" "$SRC" "$T"
  U69=$(udid "iPhone 17 Pro Max"); U63=$(udid "iPhone 17 Pro"); UDIDS=("$U69" "$U63")
  for u in "${UDIDS[@]}"; do xcrun simctl boot "$u" 2>/dev/null || true; done   # boot while building
  (cd "$SRC" && xcodegen generate --quiet)
  P=$(ls -d "$SRC"/*.xcodeproj); S=$(basename "$P" .xcodeproj)
  xcodebuild -project "$P" -scheme "$S" -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$RUN/dd" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build >"$RUN/build.log" 2>&1 \
    || { grep -E "error:" "$RUN/build.log" | sort -u >&2; fail "build, see $RUN/build.log"; }
  APP=$(ls -d "$RUN"/dd/Build/Products/Debug-iphonesimulator/*.app)
  BID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
  capture "$U69" "$RUN/6.9" & A=$!
  capture "$U63" "$RUN/6.3" & C=$!
  r=0; wait $A || r=1; wait $C || r=1; [ $r = 0 ] || fail "capture"
fi

mkdir -p "$OUT/6.9" "$OUT/6.3"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
compose() { # size w h: one page with the five panels side by side, then cut up
  local strip; strip=$RUN/$1/strip-$(date +%s).png
  "$CHROME" --headless=new --user-data-dir="$RUN/chrome-$1" --no-first-run --disable-extensions --allow-file-access-from-files \
    --hide-scrollbars --force-device-scale-factor=1 --force-color-profile=srgb --window-size=$(($2*5)),$3 \
    --virtual-time-budget=5000 --screenshot="$strip" "file://$T/compose.html?raw=$RUN/$1&w=$2&h=$3" >/dev/null 2>&1
  [ -s "$strip" ] || return 1
  "$T/slice" "$strip" "$2" "$3" "$OUT/$1"
}
compose 6.9 1320 2868 & A=$!; compose 6.3 1206 2622 & C=$!
wait $A || fail "composite 6.9"; wait $C || fail "composite 6.3"
"$T/slice" --sheet "$OUT/contact-sheet.png" "$OUT"/6.9/0?.png "$OUT"/6.3/0?.png

check() { local i got; for i in 1 2 3 4 5; do
  got=$(sips -g pixelWidth -g pixelHeight -g hasAlpha -g space -g profile -g format "$OUT/$1/0$i.png" | awk 'NR>1{print $1 $2}' | tr '\n' ' ')
  echo "$1/0$i.png  $got"
  case "$got" in *"pixelWidth:$2 "*) ;; *) fail "width";; esac
  case "$got" in *"pixelHeight:$3 "*) ;; *) fail "height";; esac
  case "$got" in *"hasAlpha:no "*) ;; *) fail "alpha";; esac
  case "$got" in *"profile:sRGB"*) ;; *) fail "profile";; esac
done; }
check 6.9 1320 2868; check 6.3 1206 2622
echo "done: $OUT (captures in $RUN)"
