#!/bin/bash
# Ticket G screenshots. Take the GUI lock first (mkdir ~/.cache/hush-gui-lock), release it after.
# Pictures are the windows' own drawing (HUSH_QA_SNAPSHOT, HUSH_QA_MENU_SNAPSHOT, ...): no Screen Recording permission.
# usage: S=<scratch dir> [PROVIDER=codex-cli] qa/ui-redesign/G/shots.sh <name> "<app args>" [env assignments...]
# e.g.   S=/tmp/g PROVIDER=codex-cli qa/ui-redesign/G/shots.sh menu-idle "--open menupreview" HUSH_QA_SHARECHECK=hidden
#        S=/tmp/g qa/ui-redesign/G/shots.sh quit-typed "--quit-alert typed"
set -u
: "${S:?set S to a scratch folder}"
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$HERE/../../../build/Hush.app/Contents/MacOS/Hush
name=$1; args=$2; shift 2
H=$S/home-$name; SNAP=$S/snap-$name
mkdir -p "$H" "$SNAP"
printf '{"provider":"%s","openAIBaseURL":"%s","setupDone":true,"acknowledgedConsent":true,"notesLanguage":"id","prompterStyle":"notch"}\n' \
  "${PROVIDER:-none}" "${BASEURL:-http://127.0.0.1:11434/v1}" > "$H/config.json"
menu=(); case "$args" in *menupreview*) menu=(HUSH_QA_MENU_SNAPSHOT="$SNAP");; esac   # MenuQA saves menu.png and quits after 3 s
# shellcheck disable=SC2086
env HUSH_HOME="$H" HUSH_QA_FAKE_KEYCHAIN=1 HUSH_QA_SNAPSHOT="$SNAP" HUSH_QA_NOTCH_SNAPSHOT="$SNAP" HUSH_QA_SETUP_SNAPSHOT="$SNAP/setup.png" \
  "${menu[@]+"${menu[@]}"}" "$@" "$APP" --qa $args >"$S/log-$name.txt" 2>&1 &
pid=$!
sleep 6
kill $pid 2>/dev/null; wait $pid 2>/dev/null
ls "$SNAP"
