#!/bin/bash
# Live window screenshots (ticket V). Take the GUI lock first (mkdir ~/.cache/hush-gui-lock), release it after.
# usage: S=<scratch dir> qa/ui-redesign/V/shots.sh <name> <HUSH_QA_LIVE state> <provider> <calendarNames true|false> [extra env...]
# e.g.   S=/tmp/v qa/ui-redesign/V/shots.sh 1-call call claudeCLI true HUSH_QA_CLOCK=10:12 HUSH_QA_USER=Rina
set -u
: "${S:?set S to a scratch folder}"
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$HERE/../../../build/Hush.app/Contents/MacOS/Hush
name=$1; state=$2; provider=$3; cal=$4; shift 4
H=$S/home-$name; SNAP=$S/snap-$name
mkdir -p "$H/meetings" "$SNAP"
printf '{"provider":"%s","setupDone":true,"acknowledgedConsent":true,"calendarNames":%s,"notesLanguage":"follow","language":"id"}' "$provider" "$cal" > "$H/config.json"
env HUSH_HOME="$H" HUSH_QA_FAKE_KEYCHAIN=1 HUSH_QA_FAKE_CALENDAR=1 HUSH_QA_SNAPSHOT="$SNAP" HUSH_QA_LIVE="$state" "$@" "$APP" --qa --open live >"$S/log-$name.txt" 2>&1 &
pid=$!
sleep 6
# The app rewrites the PNG every second: copy one that reads as a whole image, then quit the app.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  cp "$SNAP/Hush Live.png" "$S/$name.png" 2>/dev/null && sips -g pixelWidth "$S/$name.png" >/dev/null 2>&1 && break
  sleep 0.3
done
kill $pid 2>/dev/null; wait $pid 2>/dev/null
cp "$S/$name.png" "$HERE/after-$name.png" && echo "saved after-$name.png"
