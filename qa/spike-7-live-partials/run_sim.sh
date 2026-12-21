#!/usr/bin/env bash
# Spike #7: feed one WAV through the app's live path (--simulate) under a throwaway HUSH_HOME,
# and sample CPU / RSS of Hush, whisper-server and (when used) the Ollama runner once a second.
# Usage: run_sim.sh <Hush.app> <wav> <seconds> <label> [none|ollama] [partials 1|0]
# Output: raw/<label>.log (app stdout+stderr), raw/<label>.ps.tsv (samples), raw/<label>.hush.log (Hush log file).
set -euo pipefail
APP="$1"; WAV="$2"; SECS="$3"; LABEL="$4"; AI="${5:-none}"; PARTIALS="${6:-1}"
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="$HERE/raw"; mkdir -p "$OUT"
H="$(mktemp -d)"
REAL="$HOME/Library/Application Support/Hush"
ln -s "$REAL/models" "$H/models"; ln -s "$REAL/engines" "$H/engines"
if [ "$AI" = "ollama" ]; then
  PROV='"provider":"openai-compatible","model":"qwen2.5:3b","openAIBaseURL":"http://127.0.0.1:11434/v1",'
else
  PROV='"provider":"none",'
fi
# Live model pinned explicitly: an empty liveAsrModel would fall back to large-v3-turbo.
echo "{${PROV}\"liveAsrModel\":\"ggml-small-q5_1.bin\",\"language\":\"auto\",\"languages\":[\"id\",\"en\"],\"setupDone\":true,\"acknowledgedConsent\":true,\"prompterStyle\":\"panel\",\"prompterAutoAnswer\":true}" > "$H/config.json"

HUSH_HOME="$H" HUSH_QA_ASR_LOG=1 HUSH_LIVE_PARTIALS="$PARTIALS" "$APP/Contents/MacOS/Hush" --qa --simulate "$WAV" "$SECS" --verbose > "$OUT/$LABEL.log" 2>&1 &
PID=$!
printf 't\thush_cpu\thush_rss_kb\thush_time\twhisper_cpu\twhisper_rss_kb\twhisper_time\tollama_cpu\tollama_rss_kb\tollama_time\n' > "$OUT/$LABEL.ps.tsv"
t=0
while kill -0 "$PID" 2>/dev/null; do
  W=""; for p in $(pgrep -x whisper-server || true); do ps -o args= -p "$p" | grep -q "$H/models" && W=$p; done
  O=$(pgrep -f "ollama/llama-server" | head -1 || true)
  read -r hc hr ht <<<"$(ps -o %cpu=,rss=,time= -p "$PID" 2>/dev/null || echo '0 0 0')"
  read -r wc wr wt <<<"$( [ -n "$W" ] && ps -o %cpu=,rss=,time= -p "$W" 2>/dev/null || echo '0 0 0')"
  read -r oc or ot <<<"$( [ -n "$O" ] && ps -o %cpu=,rss=,time= -p "$O" 2>/dev/null || echo '0 0 0')"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$t" "$hc" "$hr" "$ht" "$wc" "$wr" "$wt" "$oc" "$or" "$ot" >> "$OUT/$LABEL.ps.tsv"
  sleep 1; t=$((t + 1))
done
cp "$H/logs/hush.log" "$OUT/$LABEL.hush.log" 2>/dev/null || true
rm -rf "$H"
echo "done $LABEL"
