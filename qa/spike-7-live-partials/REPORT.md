# Spike #7: word-by-word live transcript (grey partials, then final)

Issue: #7. Branch: `spike/7-live-partials`. Date: 2026-12-21. Machine: MacBook M2, 8 GB, macOS 27.3.
This is a measurement. Nothing here is released.

## Verdict

**Conditional GO for arm A2:** whisper re-decode on the same whisper-server, with a short encoder window and a per-phrase language lock.
Build it as the real feature only with a cap on slow partials (see "Before shipping"). Without that cap, the prompter's slow answers get more frequent.
Arm B (sherpa zipformer) was not run.

| Target | Baseline (today) | A2 | Met? |
|---|---|---|---|
| First word under ~2 s | 10.1 s | **1.4 s** (clip start); 2.4 s median per phrase | Yes for the first word. Per phrase it is 0.4 s over. |
| Final quality no worse | WER 11.2% / 29.0% | **11.2% / 24.0%** | Yes. 9 lines differ a little (see "What I found", point 3). |
| Prompter within ~20% | median 3.32 s, mean 3.51 s (A2 build, partials off) | median 3.24 s, mean 4.33 s | Median yes (−2%). Mean no (+23%). Tail worse: answers over 6 s were 6 of 36 with partials on, 1 of 36 off (3 rounds). |

Plain re-decode (arm A) is not enough: per phrase the first word took 3.0–3.4 s, and whisper was busy 65% of the time.
Two cheap changes made A2 faster: a short window (`audio_ctx`) and a language lock.

## Method

- **Path under test.** `Hush --simulate <wav> <s>` feeds a WAV in 100 ms blocks, in real time, through `Chunker` and the live
  speech queue. Then it goes to question detection and the prompter. This is the path that wrote `qa/simulate.log`. No live call was recorded.
- **Same scheduler as a recording.** Today `--simulate` uses its own queue (`FileFeeder`). On this branch, recording and
  `--simulate` share one scheduler (`Sources/Core/LiveASR.swift`), so the numbers describe the real app.
  The control run (new build, partials off) checks that this change alone moves nothing.
- **Clean data folder.** Each run uses a throwaway `HUSH_HOME`, with `models/` and `engines/` linked read-only.
  The config is `provider: none`, `liveAsrModel: ggml-small-q5_1.bin`, `language: auto`, `languages: [id, en]`.
  The live model is set by name: the real config has an empty `liveAsrModel`, and an empty value would use large-v3-turbo.
  `/Applications/Hush.app` (the user's copy) was open and idle during the runs. Its speech server was not running.
- **Clips.**
  - `tests/fixtures/meeting1.wav`: 5.6 min, two speakers, Indonesian + English mixed.
  - `tests/fixtures/meeting2_samevoice.wav`: 5.9 min, the same script, the same voice for both speakers.
  - Both are made by `tests/fixtures/make_meeting.sh`; the text is in `*.tsv`.
- **Prompter.** Local Ollama `qwen2.5:3b` (OpenAI-compatible, on this Mac; no paid API, no cloud).
  Each run is the first 150 s of `meeting1.wav`, which has 4 questions. 3 runs with partials off and 3 with partials on,
  alternated, same binary (`HUSH_LIVE_PARTIALS=0/1`).
- **Tools** (this folder):
  - `run_sim.sh` runs one simulation and samples `ps` once a second for Hush, whisper-server and the Ollama model process.
  - `chunks/main.swift` prints the exact phrase cuts of a WAV (the same `Chunker`).
  - `analyze.py` turns one run into numbers.
  - `raw/` holds the logs of every run cited here.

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
- **Control:** this branch, final build, partials off (`HUSH_LIVE_PARTIALS=0`). It shows that the shared scheduler alone changes nothing.
  Its final lines are the same as the baseline's, line for line.
- **A, plain re-decode (first version).** After each new second of a growing phrase, the whole phrase goes to whisper-server.
  This happens only when nothing runs or waits; otherwise that partial is skipped. Calls go one at a time, final text first, call audio first.
- **A2 (final build, `c760f76`).** Same as A, plus:
  - `audio_ctx` = 50 per second of audio + 64. The encoder then works on the audio only, not on a padded 30 s window.
  - Language detection is a second full pass, so it is skipped once it is safe. The partials of a phrase detect the language
    until the phrase has 3 s of audio. Later partials reuse that language.
  - Partials do not change the "last language heard" memory that finals use for a redo.

## Numbers

Clip 1 = `meeting1.wav` (2 voices). Clip 2 = `meeting2_samevoice.wav` (1 voice).

| | Baseline c1 | Control c1 | A c1 | A c2 | **A2 c1** | **A2 c2** | Baseline c2 |
|---|---|---|---|---|---|---|---|
| First word on screen | 10.07 s | 10.16 s | 1.97 s | 1.96 s | **1.40 s** | **1.39 s** | 10.26 s |
| First word per phrase, median / p90 | 8.09 / 10.19 s | 8.09 / 10.16 s | 3.03 / 6.20 s | 3.36 / 5.23 s | **2.42 / 4.95 s** | **2.40 / 4.46 s** | 8.88 / 10.15 s |
| Final after phrase end, median / p90 / max | 1.15 / 4.41 / 4.99 s | 1.15 / 4.32 / 4.78 s | 1.54 / 4.52 / 7.15 s | 1.82 / 3.83 / 5.62 s | **0.96 / 4.08 / 4.57 s** | **1.01 / 3.37 / 6.06 s** | 1.13 / 3.30 / 4.61 s |
| WER of final live lines | 11.2% | 11.2% | 11.4% | 29.0% | **11.2%** | **24.0%** | 29.0% |
| Partials sent / skipped (queue busy) | – | – | 141 / 173 | 143 / 193 | 265 / 49 | 264 / 72 | – |
| Partial decode, median / max | – | – | 1111 / 8834 ms | 1150 / 6444 ms | **301 / 4474 ms** | **315 / 5817 ms** | – |
| Final decode, median | – | 1155 ms | 1133 ms | 1176 ms | 939 ms | 893 ms | – |
| whisper busy share (decode time / clip) | ~20% | 20% | 65% | 65% | **40%** | **38%** | ~19% |
| Words changed per partial update, mean | – | – | 1.3 | 2.2 | 2.3 | 3.1 | – |
| Partial updates that change a word | – | – | 52% | 56% | 56% | 66% | – |
| Words per partial, mean | – | – | 10.1 | 9.8 | 9.9 | 9.4 | – |
| Last partial → final: words changed | – | – | 2.8 | 1.4 | 3.8 | 5.0 | – |
| whisper-server peak RSS | 357 MB | 366 MB | 386 MB | 393 MB | 394 MB | 425 MB | 350 MB |
| whisper-server CPU, average / peak | 2% / 25% | 2% / 31% | 5% / 37% | 6% / 44% | 12% / 46% | 14% / 47% | 2% / 26% |
| Hush app peak RSS | 98 MB | 101 MB | 99 MB | 100 MB | 97 MB | 100 MB | 100 MB |
| Language redos (guess outside id/en) | 0 | 0 | 2 | 9 | 6 | 12 | 0 |

Notes:
- The baseline's busy share is estimated from the control's decode time. The others come from `LIVE_STATS` (count × median).
- whisper.cpp runs on the GPU, so its CPU % stays low. Read the busy share as the load. A2 doubles the speech engine's
  load (20% → about 40%). Plain re-decode (A) triples it.
- The WER is for the live small model only. The after-meeting transcript (large-v3-turbo) does not change in this spike.
  Clip 2 has a high WER for both arms: the same voice reads both languages.

### Prompter (A2 build, Ollama `qwen2.5:3b` on this Mac)

The time runs from the end of the phrase with the question to the answer on screen. There were 3 runs per arm,
alternated, 4 questions per run, 12 answers per arm.

| | Partials off | Partials on |
|---|---|---|
| Median | 3.32 s | **3.24 s** (−2%) |
| Mean | 3.51 s | 4.33 s (+23%) |
| Worst | 4.81 s | 13.89 s |
| Over 6 s | 0 of 12 | 2 of 12 (6.44 s, 13.89 s) |
| Ollama time alone, median | 2.17 s | 2.15 s |

All three rounds (the two earlier ones ran on builds before fixes 1 and 2; logs in `raw/a2-ctx-bug/`, `raw/a2-lang-v1/`):

| Round | Off: median / mean / over 6 s | On: median / mean / over 6 s |
|---|---|---|
| Before fix 1 | 3.12 / 3.23 s / 0 of 12 | 3.07 / 3.08 s / 0 of 12 |
| Before fix 2 | 3.51 / 4.46 s / 1 of 12 (15.08 s) | 3.84 / 5.23 s / 4 of 12 (max 14.61 s) |
| Final build | 3.32 / 3.51 s / 0 of 12 | 3.24 / 4.33 s / 2 of 12 |
| **All** | **1 of 36 over 6 s** | **6 of 36 over 6 s** |

- In the 13.89 s case, Ollama itself took 10.4 s. Partials and the LLM share the one GPU.
- The typical answer does not slow down. The slow tail grows. That is why GO depends on a cap for slow partials.
- `ps` showed about 725 MB RSS for the Ollama model process during the runs, and about 2 GB just after load. RSS does not count GPU memory well
  on Apple Silicon, so treat all RSS numbers here as a lower bound.

### Slow partials

Some partials take far longer than the 0.3 s median. A2 clip 1, partials that arrived more than 2 s after their audio:

| Audio at | Delay | Partial text |
|---|---|---|
| 71.6 s | 4.0 s | 5 januari masyh realistis. |
| 151.3 s | 3.5 s | 45 Juta per bulan sudah cukup untuk bikin. |
| 281.3 s | 2.1 s | Oke, 3-5 mikroinfluanjer. Saya akan dikirin. |
| 326.4 s | 4.4 s | Sama Samasamajna |

A slow partial holds up the final behind it. Worst case, the final came 4.6 s after the phrase ended on clip 1 and 6.1 s after on clip 2 (control: 4.8 s).

## Screenshots (A2 build, `--simulate meeting1.wav --open live`)

| | |
|---|---|
| ![grey partial](shots/1_partial_grey.png) | ![final in the same row](shots/2_final_same_row.png) |
| 1. Rough text in grey, a few seconds into the clip | 2. The final text replaces it in the same row |
| ![partial under finals](shots/3_partial_under_finals.png) | ![jump to bottom](shots/4_scrolled_up_jump_button.png) |
| 3. Final lines in black, the phrase in progress in grey | 4. Scrolled up: auto-scroll pauses and "Jump to bottom" shows |
| ![after jump](shots/5_after_jump_following.png) | |
| 5. After a click on "Jump to bottom", the view follows new lines again | |

The scroll was a real scroll-wheel event sent through `orca computer scroll`, and the button was clicked through the accessibility tree.
The notch change (partial text dimmer, 50% instead of 85% white) is in the code, but it has no screenshot.
One `screencapture -l` attempt on the notch panel failed, and `orca computer` does not list that panel.
A screen-area capture would include the user's own screen, so it was not used.

## What I found on the way

1. **whisper-server keeps request settings for the next request.** A partial's `audio_ctx` stayed set, so the next final was cut short or translated.
   Fix: `Transcriber` now always sends `audio_ctx` (0 for finals). Any future per-request setting must be sent every time.
2. **A 1 s language guess is often wrong.** A wrong lock made whisper translate the rest of the phrase ("Mantap, jadi rangkumannya…"
   became "great, so it's a reward"). It also slowed partials to 5–9 s. Partials also overwrote the "last language heard",
   so one final was redone in English and dropped. Fix: lock only from 3 s of audio, and partials leave that memory alone.
3. **The final text is not exactly the same as the control.** WER is equal on clip 1 (11.2%), but 9 of 57 lines differ a little:
   punctuation, casing, "5 January" vs "the 5th of January", "ke produksi" vs "keproduksi".
   Arm A (partials with the same request fields as finals) changed only 2 lines, and none of A2's 9. So the A2-only settings
   (`audio_ctx`, a fixed language, `no_language_probabilities`) stay the main suspect.
   The same request sequence replayed on a fresh server gave the control's text, so the cause is not found.
   On clip 2 the difference went the other way (WER 29.0% → 24.0%).
4. **`--simulate` used its own queue.** It now uses the recording's scheduler, so simulated numbers describe a real call.

## Arm B (sherpa-onnx streaming zipformer): not run

- A2 meets the targets, and the brief says to run arm B only if A misses them.
- License: the converted model `csukuangfj/sherpa-onnx-streaming-zipformer-ar_en_id_ja_ru_th_vi_zh-2025-02-10` states no license.
  The card has no license metadata and the repo has no LICENSE file. The card only points to
  [PengChengStarling](https://github.com/PCL-Voice/PengChengStarling), which also states no license.
  The upstream checkpoint [`stdo/PengChengStarling`](https://huggingface.co/stdo/PengChengStarling) is tagged `apache-2.0` on Hugging Face,
  but has no LICENSE file, and its training data is "primarily sourced from open datasets" with no list.
- Before arm B is used at all, the license should be confirmed with the authors. Nothing was downloaded.

## Before shipping (if GO)

- Measure a real recording with mic + call audio. This spike fed call audio only. Mic partials are in the code: they are skipped while call audio is in a phrase.
- **Required for GO:** cap the slow partials. Drop a partial that is still running when its final is ready, or limit its tokens.
  Then measure the prompter tail again.
- Find the cause of the small final-text differences (point 3 above), or run partials on a second whisper context and measure its RAM.
- About 2–3 words change on each partial update, and 56–66% of updates change something. Keep the grey text calm: no animation per word.
- Auto-scroll pauses only on a scroll-wheel or trackpad scroll up. A drag on the scroll bar or a keyboard scroll does not pause it.
- The grey (`Theme.ink3`) is close to the final text colour. A designer should check it.
- On an 8 GB Mac with a local LLM, the speech engine and the LLM share the GPU. Expect a slow prompter answer now and then (2 of 12 here).

## Reproduce

```bash
scripts/build.sh
swiftc -O -module-cache-path build/obj/cache -module-name Chunks Sources/Core/*.swift qa/spike-7-live-partials/chunks/main.swift -o build/chunks
build/chunks tests/fixtures/meeting1.wav > qa/spike-7-live-partials/raw/chunks_m1.tsv
qa/spike-7-live-partials/run_sim.sh build/Hush.app tests/fixtures/meeting1.wav 365 A2_m1 none 1   # partials on
qa/spike-7-live-partials/run_sim.sh build/Hush.app tests/fixtures/meeting1.wav 365 ctl_m1 none 0  # partials off
python3 qa/spike-7-live-partials/analyze.py A2_m1 tests/fixtures/meeting1.tsv qa/spike-7-live-partials/raw/chunks_m1.tsv
```

The fixture WAVs are not committed: run `tests/fixtures/make_meeting.sh`, as `scripts/test.sh` does.
`raw/metrics.jsonl` has every number above. `raw/a2-ctx-bug/` and `raw/a2-lang-v1/` hold the runs from before fixes 1 and 2.
