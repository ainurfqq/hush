#!/bin/bash
# Meeting page screenshots (ticket D). Take the GUI lock first (mkdir ~/.cache/hush-gui-lock), release it after.
# usage: S=<scratch dir> qa/ui-redesign/D/shots.sh <name> <meeting id> <tab 0-4> [extra env assignments...]
# e.g.   S=/tmp/d qa/ui-redesign/D/shots.sh jump kickoff 1 HUSH_QA_DETAIL=jump:724
set -u
: "${S:?set S to a scratch folder}"
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$HERE/../../../build/Hush.app/Contents/MacOS/Hush
name=$1; id=$2; tab=$3; shift 3
H=$S/home-$name; SNAP=$S/snap-$name
mkdir -p "$H" "$SNAP"
python3 -I "$HERE/seed.py" "$H" >/dev/null
env HUSH_HOME="$H" HUSH_QA_FAKE_KEYCHAIN=1 HUSH_QA_FAKE_CALENDAR=1 HUSH_QA_SNAPSHOT="$SNAP" "$@" "$APP" --qa --open library --select "$id" --tab "$tab" >"$S/log-$name.txt" 2>&1 &
pid=$!
sleep 6
kill $pid 2>/dev/null; wait $pid 2>/dev/null
ls "$SNAP"
