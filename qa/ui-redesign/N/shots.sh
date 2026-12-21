#!/bin/bash
# Notch, prompter and screen-share check screenshots (ticket N). Take the GUI lock first (mkdir ~/.cache/hush-gui-lock), release it after.
# The real screen-share check never runs: HUSH_QA_SHARECHECK sets its state. Pictures are the windows' own drawing (no Screen Recording).
# usage: S=<scratch dir> qa/ui-redesign/N/shots.sh <name> <window id or -> [env assignments...]
# e.g.   S=/tmp/n qa/ui-redesign/N/shots.sh notch-hover - HUSH_QA_NOTCH=hover "HUSH_QA_PEOPLE=Daniel Hart"
#        S=/tmp/n qa/ui-redesign/N/shots.sh check-visible settings HUSH_QA_SHARECHECK=visible HUSH_QA_SETTINGS_SCROLL=prompter
set -u
: "${S:?set S to a scratch folder}"
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$HERE/../../../build/Hush.app/Contents/MacOS/Hush
name=$1; win=$2; shift 2
H=$S/home-$name; SNAP=$S/snap-$name
mkdir -p "$H" "$SNAP"
printf '%s\n' '# My prepared answers' '' '## Retainer' 'Retainer bulanannya Rp15 juta per bulan: 12 post, 4 reels, laporan bulanan.' > "$H/answers.md"
printf '{"provider":"none","setupDone":true,"acknowledgedConsent":true,"notesLanguage":"id","prompterStyle":"notch","contextFile":"%s"}\n' \
  "$([ "${NOFILE:-}" = 1 ] || echo "$H/answers.md")" > "$H/config.json"
open=(); [ "$win" != "-" ] && open=(--open "$win")
menu=(); [ "$win" = "menupreview" ] && menu=(HUSH_QA_MENU_SNAPSHOT="$SNAP")   # MenuQA saves menu.png and quits after 3 s
env HUSH_HOME="$H" HUSH_QA_FAKE_KEYCHAIN=1 HUSH_QA_SNAPSHOT="$SNAP" HUSH_QA_NOTCH_SNAPSHOT="$SNAP" "${menu[@]+"${menu[@]}"}" "$@" \
  "$APP" --qa "${open[@]+"${open[@]}"}" >"$S/log-$name.txt" 2>&1 &
pid=$!
sleep 6
kill $pid 2>/dev/null; wait $pid 2>/dev/null
ls "$SNAP"
