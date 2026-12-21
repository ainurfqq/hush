# Spike #7: word-by-word live transcript (grey partials, then final)

Issue: #7. Branch: `spike/7-live-partials`. Date: 2026-12-21. Machine: MacBook M2, 8 GB, macOS 27.3.
This is a measurement. Nothing here is released.

## Verdict

**GO for arm A4, with the first word at the limit of the target:** whisper re-decode on the same whisper-server, with a per-phrase language lock and a cap on partials.
A4 is the final build of this branch. It replaces A2 (A2 used a short encoder window, and that window changed the final text: see "What I found", point 3).
Arm B (sherpa zipformer) was not run.

| Target | Baseline (today) | A4 | Met? |
|---|---|---|---|
| First word under ~2 s | 10.1 s | **1.97–2.35 s** (clip start, 11 runs); 2.94 s median per phrase | At the limit: 8 of 11 runs at 2.02 s or less, worst 2.35 s. Per phrase it is about 1 s over. |
| Final quality no worse | WER 11.2% / 29.0% | **11.4% / 29.0%** | Yes. Clip 2: the same lines as the control, word for word. Clip 1: 1 line differs (two phrases joined, with one word split; see point 4). |
| Prompter not slower | 0 of 36 answers over 6 s, median 3.12 s (partials off) | **0 of 36 over 6 s**, median 3.18 s | Yes. Mean +1.6%, p90 +2%. |

What changed since the first report (A2, conditional GO):
1. **Cap on partials.** No partials while the prompter writes an answer. A partial slower than 1.5 s turns off partials for the rest of its phrase.
2. **No short encoder window.** The bug behind the different final lines is found and fixed. Partials now cost more (median 0.53 s, was 0.30 s).
3. **A user setting.** Settings → Transcription → "Show rough text while people speak" (`Config.livePartials`, default on).
   With it off, text shows only when a phrase ends, as on `main`. It takes effect at the next recording.
4. **One QA flag.** Every QA hook added in this spike works only when Hush starts with `--qa` (`QA.on`). The list is on `TestHooks` in `Sources/App/HushApp.swift`.
   Without `--qa`, the general log has no transcript text: a dropped live final logs its scores, not its words.

## Method

- **Path under test.** `Hush --simulate <wav> <s>` feeds a WAV in 100 ms blocks, in real time, through `Chunker` and the live
  speech queue. Then it goes to question detection and the prompter. No live call was recorded. A mic test through the speakers is below.
- **Same scheduler as a recording.** On this branch, recording and `--simulate` share one scheduler (`Sources/Core/LiveASR.swift`),
  so the numbers describe the real app. The control run (same build, partials off) checks that this change alone moves nothing.
- **Clean data folder.** Each run uses a throwaway `HUSH_HOME`, with `models/` and `engines/` linked read-only.
  The config is `provider: none`, `liveAsrModel: ggml-small-q5_1.bin`, `language: auto`, `languages: [id, en]`.
  The live model is set by name: the real config has an empty `liveAsrModel`, and an empty value would use large-v3-turbo.
- **Clips.**
  - `tests/fixtures/meeting1.wav`: 5.6 min, two speakers, Indonesian + English mixed.
  - `tests/fixtures/meeting2_samevoice.wav`: 5.9 min, the same script, the same voice for both speakers.
  - Both are made by `tests/fixtures/make_meeting.sh`; the text is in `*.tsv`.
- **Prompter.** Local Ollama `qwen2.5:3b` (OpenAI-compatible, on this Mac; no paid API, no cloud).
  Each run is the first 150 s of `meeting1.wav`, which has 4 questions. 9 runs with partials off and 9 with partials on,
  alternated, same binary (`--qa` with `HUSH_LIVE_PARTIALS=0/1`): 36 answers per arm.
- **Tools** (this folder):
  - `run_sim.sh` runs one simulation and samples `ps` once a second for Hush, whisper-server and the Ollama model process.
    It starts Hush with `--qa` and `HUSH_QA_ASR_LOG=1`, so the log has one `asr …` line per whisper request.
  - `chunks/main.swift` prints the exact phrase cuts of a WAV (the same `Chunker`).
  - `replay/main.swift` sends the whisper requests of one run again, in the same order and with the same audio, to a fresh whisper-server.
  - `analyze.py` turns one run into numbers.
  - `raw/SUMMARY.md` has one row per run (from `raw/metrics.jsonl`). `raw/` keeps only the logs this report quotes.
    All other run logs are in git history at commit `d09cf12`.

### Metrics

| Metric | How |
|---|---|
| First word | Audio-clock time of the first text on screen. Speech starts at 0.0 s in both clips. |
| Time to first word per phrase | For each phrase: first text for it (rough or final) minus the phrase start. Median and p90. |
| Final lag | Final text minus the phrase end. Median, p90, max. |
| Word changes | For each rough update of a phrase: words of the earlier rough text that changed (its length minus the common word prefix). |
| Final quality | WER of the final live lines against the clip text (same normalising as `tools/score_meeting.py`). This is the live small model, not the after-meeting large-v3-turbo pass, which this spike does not touch. |
| CPU, RAM | Peak RSS and average CPU (CPU time / wall time) from `ps`. whisper.cpp runs on the GPU (Metal), so CPU % is low; the **busy share** (total decode time / clip length) shows the real load. |
| Prompter | Answer shown minus the end of the phrase that held the question, on the audio clock. |

## Arms

- **Baseline:** `main` at `9071fab`. A phrase shows only when it ends (2.5–9 s, cut at a 0.4 s pause).
- **Control:** this branch, partials off (`--qa` with `HUSH_LIVE_PARTIALS=0`). Its final lines are the same as the baseline's, line for line, on both clips.
- **A, plain re-decode (first version).** After each new second of a growing phrase, the whole phrase goes to whisper-server.
  This happens only when nothing runs or waits; otherwise that partial is skipped. Calls go one at a time, final text first, call audio first.
- **A2 (`c760f76`, first report).** A, plus a short encoder window (`audio_ctx`) for partials, plus the language lock (below).
- **A4 (final build).** A, plus:
  - Language lock. Language detection is a second full pass. The partials of a phrase detect the language until the phrase
    has 3 s of audio. Later partials reuse that language. Partials do not change the "last language heard" memory that finals use for a redo.
  - Cap. No partials while a prompter answer is being written (`LiveASR.holdPartials`, set by `AppModel.answer`).
    A partial that takes over 1.5 s turns off the partials for the rest of its phrase (`LiveASR.slowPartialMs`). The final still comes.
  - No `audio_ctx`. Every request uses the full window, like a final.
- A3 was A2 with the cap. It was used only to find the cause of the different lines (`raw/v2/A3_m1.log`).

## Numbers

Clip 1 = `meeting1.wav` (2 voices). Clip 2 = `meeting2_samevoice.wav` (1 voice). A and A2 are from the first report.

| | Control c1 | A c1 | A2 c1 | **A4 c1** | Control c2 | A c2 | A2 c2 | **A4 c2** |
|---|---|---|---|---|---|---|---|---|
| First word on screen | 10.23 s | 1.97 s | 1.40 s | **1.98 s** | 10.15 s | 1.96 s | 1.39 s | **1.98 s** |
| First word per phrase, median / p90 | 7.98 / 10.06 s | 3.03 / 6.20 s | 2.42 / 4.95 s | **2.94 / 5.65 s** | 8.70 / 10.10 s | 3.36 / 5.23 s | 2.40 / 4.46 s | **2.94 / 4.95 s** |
| Final after phrase end, median / p90 / max | 1.05 / 4.26 / 4.81 s | 1.54 / 4.52 / 7.15 s | 0.96 / 4.08 / 4.57 s | **1.28 / 4.28 / 5.65 s** | 1.07 / 3.21 / 4.54 s | 1.82 / 3.83 / 5.62 s | 1.01 / 3.37 / 6.06 s | **1.28 / 3.35 / 5.38 s** |
| WER of final live lines | 11.2% | 11.4% | 11.2% | **11.4%** | 29.0% | 29.0% | 24.0% | **29.0%** |
| Final lines different from the control | – | 2 | 8–9 | **1** (a join) | – | – | 18 (vs baseline) | **0** |
| Partials sent / skipped (busy) / stopped (slow) | – | 141 / 173 / – | 265 / 49 / – | **197 / 117 / 0** | – | 143 / 193 / – | 264 / 72 / – | **215 / 115 / 6** |
| Partial decode, median / max | – | 1111 / 8834 ms | 301 / 4474 ms | **532 / 7494 ms** | – | 1150 / 6444 ms | 315 / 5817 ms | **546 / 6175 ms** |
| Final decode, median | 1102 ms | 1133 ms | 939 ms | 1071 ms | 1113 ms | 1176 ms | 893 ms | 1078 ms |
| whisper busy share (decode time / clip) | 19% | 65% | 40% | **49%** | 18% | 65% | 38% | **50%** |
| Words changed per partial update, mean | – | 1.3 | 2.3 | 1.2 | – | 2.2 | 3.1 | 1.4 |
| Partial updates that change a word | – | 52% | 56% | 47% | – | 56% | 66% | 46% |
| Last partial → final: words changed | – | 2.8 | 3.8 | 2.3 | – | 1.4 | 5.0 | 3.6 |
| whisper-server peak RSS | 342 MB | 386 MB | 394 MB | 413 MB | 354 MB | 393 MB | 425 MB | 412 MB |
| whisper-server CPU, average / peak | 2% / 20% | 5% / 37% | 12% / 46% | 6% / 37% | 2% / 15% | 6% / 44% | 14% / 47% | 8% / 46% |
| Hush app peak RSS | 96 MB | 99 MB | 97 MB | 95 MB | 99 MB | 100 MB | 100 MB | 99 MB |
| Language redos (guess outside id/en) | 0 | 2 | 6 | 2 | 0 | 9 | 12 | 7 |

Notes:
- The busy share comes from `LIVE_STATS` (count × median decode time). whisper.cpp runs on the GPU, so its CPU % stays low.
  A4 raises the speech engine's load from about 19% to about 50%.
- A2's better WER on clip 2 (24.0%) came from the bug in point 3, not from a better model. A4 is back to the control's text.
- The WER is for the live small model only. The after-meeting transcript (large-v3-turbo) does not change in this spike.

### Prompter (A4 build, Ollama `qwen2.5:3b` on this Mac)

The time runs from the end of the phrase with the question to the answer on screen. 9 runs per arm, alternated,
4 questions per run, 36 answers per arm.

| | Partials off | Partials on |
|---|---|---|
| Median | 3.12 s | 3.18 s (+2%) |
| Mean | 3.22 s | 3.27 s (+1.6%) |
| p90 | 3.98 s | 4.07 s |
| Worst | 5.39 s | 5.20 s |
| **Over 6 s** | **0 of 36** | **0 of 36** |
| Ollama time alone, median / worst | 1.85 / 2.89 s | 1.77 / 3.71 s |

- Build: A5 = A4 plus the QA hooks (notch snapshot, `--mic-status`). The live code is the same as A4.
- Every "on" run held some partials during answers (`held=5` to `held=11` per run), so the cap was active.
- Ollama did not stall in either arm in this session (its worst time was 2.89 s off, 3.71 s on). So the target is met,
  but the cap was not tested against an Ollama stall like the 10.4 s one in the first report.
- First word on screen in the 9 "on" runs: 1.97–2.35 s (off: 10.09–10.64 s).
- First report (A2, no cap): 1 of 36 over 6 s with partials off and 6 of 36 with partials on. The target "no more than off" is now met.
- While an answer is written, no grey text shows. In these runs the first word per phrase was about 4.0 s median (2.9 s without questions).
- `ps` showed about 725 MB RSS for the Ollama model process. RSS does not count GPU memory well on Apple Silicon, so treat all RSS numbers as a lower bound.

### Mic test (speakers → mic, A4 build)

`Hush --qa --mic-status` (a new QA flag that only reads the permission, never asks) gave `3` = authorized, so no dialog could show.
It was run from the same terminal as the recording. A process started from a terminal can use the terminal's mic permission,
so this does not prove that the Hush build itself has the permission. The recording used the A5 build.
The room recording was deleted after the numbers were taken; only the log is kept.
Recording: `--record 128 room` (mic only, no system audio, so no screen-recording permission either), while
`afplay -t 120 tests/fixtures/meeting1.wav` played through the MacBook speakers. Log: `raw/v2/mic_room.log`.

| | Value |
|---|---|
| First word on screen | 2.98 s after playback start |
| First text per speaker turn (turns with text), median / p90 / max | 3.73 / 4.75 / 4.75 s |
| Final after turn end, median / p90 / max | 1.63 / 2.30 / 2.30 s |
| Turns with text | 6 of 11 |

- The first rough decode (1 s of audio) gave no text. The second (2 s) showed at 2.98 s. Mic partials ran about every 2 s, not every 1 s.
- **All 5 English turns (speaker B) got no text at all.** Through the speakers, speaker B reached the mic at RMS 0.011.
  The mic gate drops a phrase under RMS 0.015 (`LiveASR.gate`; the same value as on `main`). Speaker A reached 0.017–0.022 and passed.
  This is not caused by partials. A quiet person in the room is dropped on `main` too. The gate needs a separate look.
- The room, the speaker volume and the mic distance were not controlled. Treat these numbers as a rough check, not a benchmark.

### Slow partials

Some partials still take far longer than the median:

| Run | Audio at | Delay | Partial text |
|---|---|---|---|
| A4 c1 | 132.5 s | 7.4 s | Setuju, jadi target cost per liter di bawah 5000. |
| A4 c2 | 28.5 s | 6.1 s | Tentu, biasanya kita mulai dari reset audience dul… |
| A4 c2 | 245.9 s | 3.8 s | Kita pantau setiap hari selama dua minggu pertama. |

The cap stops the later partials of such a phrase, but not the first slow one. A slow partial holds up the finals behind it
(worst final lag 5.65 s, control 4.81 s).

## Screenshots

Live window (A4 build, `--qa --simulate meeting1.wav 120 --open live`, taken again for this version):

| | |
|---|---|
| ![grey partial](shots/1_partial_grey.png) | ![final in the same row](shots/2_final_same_row.png) |
| 1. Rough text in grey, a few seconds into the clip | 2. The final text replaces it in the same row |
| ![partial under finals](shots/3_partial_under_finals.png) | ![jump to bottom](shots/4_scrolled_up_jump_button.png) |
| 3. Final lines in black, the phrase in progress in grey | 4. Scrolled up: auto-scroll pauses and "Jump to bottom" shows |
| ![after jump](shots/5_after_jump_following.png) | |
| 5. After a click on "Jump to bottom", the view follows new lines again | |

Notch (A4 build, `prompterStyle: notch`, open view):

| | |
|---|---|
| ![notch partial](shots/6_notch_partial_dimmed.png) | ![notch final](shots/7_notch_final_white.png) |
| 6. Rough text dimmed (50% white) | 7. Final text (85% white) |

- The notch panel is hidden from screen capture on purpose, and `screencapture -l` failed on it even with `HUSH_QA_CAPTURABLE=1`.
  So the app draws its own notch view to a PNG: `--qa` with `HUSH_QA_NOTCH_SNAPSHOT=<folder>`, plus `HUSH_QA_NOTCH_OPEN=1` to open it without a pointer.
  No screen area was captured. The white area under the bar is the clear part of the panel.
- `--simulate` now shows the notch when `prompterStyle` is `notch`, as a real recording does.
- The Live window scroll was a real scroll-wheel event sent through `orca computer scroll`, and the button was clicked through the accessibility tree.

## What I found on the way

1. **whisper-server keeps request settings for the next request.** A partial's `audio_ctx` stayed set, so the next final was cut short or translated.
   The first fix sent `audio_ctx` on every request. Point 3 shows that this was not enough.
2. **A 1 s language guess is often wrong.** A wrong lock made whisper translate the rest of the phrase ("Mantap, jadi rangkumannya…"
   became "great, so it's a reward"). It also slowed partials to 5–9 s. Partials also overwrote the "last language heard",
   so one final was redone in English and dropped. Fix: lock only from 3 s of audio, and partials leave that memory alone.
3. **The different final lines were a bug, not noise. Fixed.** A2 changed 8–9 of 57 final lines on clip 1 (punctuation, casing,
   "5 January" vs "the 5th of January"), and 18 on clip 2. The cause: **a request with a short encoder window (`audio_ctx` > 0) changes
   the server's state, and the next requests decode differently, even with `audio_ctx=0`.** Proof (`replay/main.swift`, logs in `raw/v2/`):
   - Same audio, same settings: the final "What is your timeline…" was different in the control run and the A3 run.
   - All requests of the A3 run, replayed on a fresh server: the same 8 lines differ as in the real run (`replay_all.txt`, 0 of 57 lines differ from A3).
   - Only the finals, replayed: the control's text (`replay_finals.txt`, 0 of 57 differ from the control).
   - All requests, but partials without `audio_ctx`: the control's text (`replay_ctx0.txt`).
   - All requests, but partials with language detection instead of the lock: still 8 lines differ (`replay_auto.txt`). So the lock is not the cause.
   - A replay of one phrase only (its partials, then its final, on a fresh server) gave the control's text, with the exact cut too.
     Only the replay of the whole run shows the difference: the state builds up over many requests.
   - `replay_all_v2.txt` is the same check with the committed tool (it sends the old `audio_ctx` requests directly): again 8 lines differ from the control, 0 from A3.

   Fix: `Transcriber` sends no `audio_ctx` at all. (Its `partial:` flag only stops a partial from changing the "last language heard".) Result: on clip 2 A4's final lines are the same as the control's,
   and on clip 1 only the join in point 4 is different. Cost: the median partial decode went from 0.30 s to 0.53 s, and the first word from 1.4 s to 2.0 s.
4. **A slow partial can join two finals.** On clip 1, a 7.4 s partial made two finished phrases wait. The queue then joined them into one line
   ("…untuk bulan pertama. Nanti kita evaluasi lagi di akhir Janu ari."). One line instead of two, and the joined decode split
   "Januari" into "Janu ari". That one word is the WER change on clip 1 (11.2% → 11.4%). The join is the existing "join waiting chunks" rule.
5. **`--simulate` used its own queue.** It now uses the recording's scheduler, so simulated numbers describe a real call.

## Arm B (sherpa-onnx streaming zipformer): not run

- A4 meets the targets, and the brief says to run arm B only if A misses them.
- License: the converted model `csukuangfj/sherpa-onnx-streaming-zipformer-ar_en_id_ja_ru_th_vi_zh-2025-02-10` states no license.
  The card has no license metadata and the repo has no LICENSE file. The card only points to
  [PengChengStarling](https://github.com/PCL-Voice/PengChengStarling), which also states no license.
  The upstream checkpoint [`stdo/PengChengStarling`](https://huggingface.co/stdo/PengChengStarling) is tagged `apache-2.0` on Hugging Face,
  but has no LICENSE file, and its training data is "primarily sourced from open datasets" with no list.
- Before arm B is used at all, the license should be confirmed with the authors. Nothing was downloaded.

## Before shipping

- Never send `audio_ctx` (or any other per-request decode setting) to the shared whisper-server. It changes later requests (point 3).
  If partials must be faster, use a second whisper context and measure its RAM.
- The first slow partial of a phrase is not capped (up to 7.4 s here). A cancel of a running request is the next step if this matters.
- First word per phrase is 2.9 s median, over the ~2 s target. Only the first word of the clip meets it.
- Measure a real call with mic + call audio. This spike fed call audio, plus one room test through the speakers.
- Look at the mic gate (0.015): it dropped a quieter speaker in the room test, on `main` too.
- About 1–2 words change on each partial update, and about 46% of updates change something. Keep the grey text calm: no animation per word.
- Auto-scroll pauses only on a scroll-wheel or trackpad scroll up. A drag on the scroll bar or a keyboard scroll does not pause it.
- The grey (`Theme.ink3`) is close to the final text colour. A designer should check it.

## Reproduce

```bash
scripts/build.sh
swiftc -O -module-cache-path build/obj/cache -module-name Chunks Sources/Core/*.swift qa/spike-7-live-partials/chunks/main.swift -o build/chunks
build/chunks tests/fixtures/meeting1.wav > qa/spike-7-live-partials/raw/chunks_m1.tsv
cd qa/spike-7-live-partials
./run_sim.sh ../../build/Hush.app ../../tests/fixtures/meeting1.wav 365 v2/A4_m1 none 1    # partials on
./run_sim.sh ../../build/Hush.app ../../tests/fixtures/meeting1.wav 365 v2/ctl_m1 none 0   # partials off
./run_sim.sh ../../build/Hush.app ../../tests/fixtures/meeting1.wav 150 v2/P_on_1 ollama 1 # prompter (Ollama running)
python3 analyze.py v2/A4_m1 ../../tests/fixtures/meeting1.tsv raw/chunks_m1.tsv
# Replay one run's requests on a fresh whisper-server (HUSH_HOME = a throwaway home with models/ and engines/ linked):
swiftc -O -module-cache-path ../../build/obj/cache -module-name Replay ../../Sources/Core/*.swift replay/main.swift -o ../../build/replay
HUSH_HOME=<throwaway> ../../build/replay raw/v2/A3_m1.log ../../tests/fixtures/meeting1.wav raw/chunks_m1.tsv all
```

The fixture WAVs are not committed: run `tests/fixtures/make_meeting.sh`, as `scripts/test.sh` does.
`raw/metrics.jsonl` has every number above, and `raw/SUMMARY.md` shows it as a table. The runs from before the first two fixes
(`raw/a2-ctx-bug/`, `raw/a2-lang-v1/`) and all other run logs are in git history at commit `d09cf12`.

## Tests

`HUSH_HOME=<throwaway, provider none> scripts/test.sh` on the branch head: 44 passed, 0 failed. e2e PASS (speaker accuracy 97.9%, WER 10.1%, 38/38 turns, 8 action items; the same as `main`).
New unit tests: "Live partials cap: none while the prompter answers, none for the rest of a phrase after a slow one";
"Live partials setting: on by default, kept when off; QA values ignored without --qa".

`verify-hush` (run `run-20261221-140653`, isolated `HUSH_HOME`, provider `none`; evidence in `qa/verify-hush/`, not committed):
- `doctor`: every line `ok`.
- Settings → "Show rough text while people speak": switch value `1` (default), click, value `0`, click Save → `config.json` has `"livePartials" : false`.
- Second view: `--qa --simulate` with that home printed `LIVE_PARTIALS off` and `partials sent=0`.
- Without `--qa`: 0 QA lines on stdout, 0 `asr` lines in `hush.log` (with `HUSH_QA_ASR_LOG=1` set), and `--mic-status` printed nothing.
- Notch snapshot hook: 8 PNGs with `--qa`, 0 without.
- Live window: the 5 shots above (grey partial, final in the same row, scroll up → "Jump to bottom", click → button gone and the view at the bottom).
- The cmux-cua tools were not in this session. Clicks and scrolls went through `orca computer`, and window shots through `screencapture -l <window id>`.
