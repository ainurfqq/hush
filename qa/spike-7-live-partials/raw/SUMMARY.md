# Run summary (spike #7)

One row per run. Numbers come from `metrics.jsonl` (made by `analyze.py`). The raw logs of most runs were removed to keep the PR small;
they are in git history at commit `d09cf12` (`qa/spike-7-live-partials/raw/`). The logs kept here are the ones `REPORT.md` quotes.

| Run | Build | First word | First word/phrase median | Final lag median / max | WER | Prompter answers (median, max, over 6 s) | live stats |
|---|---|---|---|---|---|---|---|
| base_m1 | main 9071fab | 10.07 s | 8.09 s | 1.15 / 4.99 s | 11.2% | – | – |
| base_m2 | main 9071fab | 10.26 s | 8.88 s | 1.13 / 4.61 s | 29.0% | – | – |
| ctl_m1 | branch, partials off | 10.16 s | 8.09 s | 1.15 / 4.78 s | 11.2% | – | sent=0 skipped=0 partialMs.median=0 |
| A_m1 | arm A | 1.97 s | 3.03 s | 1.54 / 7.15 s | 11.4% | – | sent=141 skipped=173 partialMs.median=1111 |
| A_m2 | arm A | 1.96 s | 3.36 s | 1.82 / 5.62 s | 29.0% | – | sent=143 skipped=193 partialMs.median=1150 |
| A2_m1 | arm A2 (audio_ctx; bug) | 1.4 s | 2.42 s | 0.96 / 4.57 s | 11.2% | – | sent=265 skipped=49 partialMs.median=301 |
| A2_m2 | arm A2 (audio_ctx; bug) | 1.39 s | 2.4 s | 1.01 / 6.06 s | 24.0% | – | sent=264 skipped=72 partialMs.median=315 |
| P_off_1 | A2 build (first report) | 10.2 s | 9.9 s | 1.22 / 4.82 s | – | 4: 4.24 s, 4.81 s, 0 | sent=0 skipped=0 partialMs.median=0 |
| P_on_1 | A2 build (first report) | 1.39 s | 2.43 s | 0.95 / 4.6 s | – | 4: 3.44 s, 3.72 s, 0 | sent=123 skipped=19 partialMs.median=265 |
| P_off_2 | A2 build (first report) | 10.11 s | 10.04 s | 1.26 / 4.84 s | – | 4: 3.18 s, 3.64 s, 0 | sent=0 skipped=0 partialMs.median=0 |
| P_on_2 | A2 build (first report) | 1.43 s | 3.67 s | 1.95 / 8.2 s | – | 4: 6.44 s, 13.89 s, 2 | sent=108 skipped=34 partialMs.median=367 |
| P_off_3 | A2 build (first report) | 10.13 s | 10.01 s | 1.29 / 4.89 s | – | 4: 3.24 s, 4.02 s, 0 | sent=0 skipped=0 partialMs.median=0 |
| P_on_3 | A2 build (first report) | 1.38 s | 2.51 s | 0.96 / 4.6 s | – | 4: 3.62 s, 4.20 s, 0 | sent=120 skipped=21 partialMs.median=270 |
| v2/A4_m1 | A4 | 1.98 s | 2.94 s | 1.28 / 5.65 s | 11.4% | – | sent=197 skipped=117 held=0 slow=0 partialMs.median=532 |
| v2/A4_m2 | A4 | 1.98 s | 2.94 s | 1.28 / 5.38 s | 29.0% | – | sent=215 skipped=115 held=0 slow=6 partialMs.median=546 |
| v2/ctl_m1 | A4 build, partials off | 10.23 s | 7.98 s | 1.05 / 4.81 s | 11.2% | – | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/ctl_m2 | A4 build, partials off | 10.15 s | 8.7 s | 1.07 / 4.54 s | 29.0% | – | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_1 | A5 (= A4 + QA hooks) | 10.18 s | 9.8 s | 1.12 / 4.88 s | – | 4: 3.10 s, 3.33 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_2 | A5 (= A4 + QA hooks) | 10.64 s | 9.97 s | 1.22 / 4.86 s | – | 4: 3.96 s, 4.53 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_3 | A5 (= A4 + QA hooks) | 10.23 s | 9.82 s | 1.34 / 5.04 s | – | 4: 3.98 s, 5.39 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_4 | A5 (= A4 + QA hooks) | 10.13 s | 9.95 s | 1.17 / 4.78 s | – | 4: 3.06 s, 3.13 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_5 | A5 (= A4 + QA hooks) | 10.09 s | 9.99 s | 1.12 / 4.79 s | – | 4: 3.09 s, 3.58 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_6 | A5 (= A4 + QA hooks) | 10.13 s | 9.86 s | 1.28 / 4.83 s | – | 4: 3.24 s, 3.70 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_7 | A5 (= A4 + QA hooks) | 10.33 s | 10.01 s | 1.28 / 4.89 s | – | 4: 3.14 s, 4.31 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_8 | A5 (= A4 + QA hooks) | 10.2 s | 10.0 s | 1.25 / 4.89 s | – | 4: 3.18 s, 3.29 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_off_9 | A5 (= A4 + QA hooks) | 10.21 s | 9.92 s | 1.18 / 4.87 s | – | 4: 3.39 s, 3.75 s, 0 | sent=0 skipped=0 held=0 slow=0 partialMs.median=0 |
| v2/P_on_1 | A5 (= A4 + QA hooks) | 1.97 s | 3.99 s | 1.57 / 6.4 s | – | 4: 2.80 s, 3.30 s, 0 | sent=82 skipped=55 held=5 slow=0 partialMs.median=550 |
| v2/P_on_2 | A5 (= A4 + QA hooks) | 2.35 s | 4.04 s | 1.44 / 4.92 s | – | 4: 3.37 s, 4.02 s, 0 | sent=74 skipped=55 held=8 slow=5 partialMs.median=606 |
| v2/P_on_3 | A5 (= A4 + QA hooks) | 2.02 s | 3.95 s | 1.44 / 6.89 s | – | 4: 2.97 s, 3.18 s, 0 | sent=71 skipped=60 held=6 slow=5 partialMs.median=576 |
| v2/P_on_4 | A5 (= A4 + QA hooks) | 2.02 s | 4.11 s | 1.48 / 5.51 s | – | 4: 3.43 s, 5.20 s, 0 | sent=69 skipped=61 held=9 slow=3 partialMs.median=586 |
| v2/P_on_5 | A5 (= A4 + QA hooks) | 1.99 s | 3.94 s | 1.42 / 6.19 s | – | 4: 3.33 s, 3.38 s, 0 | sent=78 skipped=58 held=6 slow=0 partialMs.median=515 |
| v2/P_on_6 | A5 (= A4 + QA hooks) | 2.18 s | 4.31 s | 1.45 / 5.37 s | – | 4: 4.03 s, 5.19 s, 0 | sent=67 skipped=59 held=11 slow=5 partialMs.median=679 |
| v2/P_on_7 | A5 (= A4 + QA hooks) | 1.99 s | 3.96 s | 1.49 / 5.63 s | – | 4: 3.37 s, 3.84 s, 0 | sent=76 skipped=59 held=7 slow=0 partialMs.median=542 |
| v2/P_on_8 | A5 (= A4 + QA hooks) | 2.01 s | 4.18 s | 1.42 / 6.19 s | – | 4: 3.33 s, 4.07 s, 0 | sent=74 skipped=59 held=9 slow=0 partialMs.median=538 |
| v2/P_on_9 | A5 (= A4 + QA hooks) | 1.99 s | 3.96 s | 1.47 / 5.37 s | – | 4: 3.15 s, 4.11 s, 0 | sent=81 skipped=54 held=7 slow=0 partialMs.median=547 |

Logs kept:

| File | Why |
|---|---|
| `v2/ctl_m1.log`, `v2/A3_m1.log` | Same audio and settings, different final text: the `audio_ctx` bug (REPORT point 3). |
| `v2/replay_all.txt`, `v2/replay_finals.txt`, `v2/replay_ctx0.txt`, `v2/replay_auto.txt`, `v2/replay_all_v2.txt` | The replay bisect of that bug. |
| `v2/A4_m1.log` | The joined line on clip 1 (REPORT point 4) and the 7.4 s partial. |
| `v2/mic_room.log` | The mic test through the speakers. |
| `chunks_m1.tsv`, `chunks_m2.tsv` | Phrase cuts of both clips; `analyze.py` and `replay/main.swift` need them. |
