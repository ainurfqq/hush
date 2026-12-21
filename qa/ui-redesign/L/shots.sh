#!/bin/bash
# Library screenshots (ticket L). Take the GUI lock first (mkdir ~/.cache/hush-gui-lock), release it after.
# usage: S=<scratch dir> qa/ui-redesign/L/shots.sh <name> full|empty|busy|off [extra env assignments...]
# e.g.   S=/tmp/l qa/ui-redesign/L/shots.sh busy busy "HUSH_QA_BUSY=checkin=Transcribing 2/5 (53%);calreview=Summarizing…" HUSH_QA_CLOCK=09:00
set -u
: "${S:?set S to a scratch folder}"
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$HERE/../../../build/Hush.app/Contents/MacOS/Hush
name=$1; kind=$2; shift 2
H=$S/home-$name; SNAP=$S/snap-$name
mkdir -p "$H" "$SNAP"
python3 -I "$HERE/seed.py" "$H" "$kind" >/dev/null
env HUSH_HOME="$H" HUSH_QA_FAKE_KEYCHAIN=1 HUSH_QA_FAKE_CALENDAR=1 HUSH_QA_SNAPSHOT="$SNAP" "$@" "$APP" --qa --open library >"$S/log-$name.txt" 2>&1 &
pid=$!
sleep 6
kill $pid 2>/dev/null; wait $pid 2>/dev/null
ls "$SNAP"
