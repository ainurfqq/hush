#!/usr/bin/env python3
"""Spike #7: metrics from one --simulate run.
Usage: analyze.py <label> <fixture.tsv|-> <chunks.tsv>   (reads raw/<label>.log, raw/<label>.ps.tsv, raw/<label>.hush.log)
Prints one JSON object. Times are on the audio clock (seconds since the simulated audio started).
- first_word: first text on screen (rough or final) minus the first speech in the clip.
- ttfw_*: per phrase, first text for that phrase minus the phrase start.
- final_after_end_*: per phrase, final text minus the phrase end.
- churn: per rough-text update, words of the earlier rough text that changed (len(prev) - common word prefix).
- wer: final live lines vs the fixture text (same normalising as tools/score_meeting.py).
- prompter: answer shown minus the end of the phrase that held the question."""
import sys, re, json, unicodedata, statistics as st, os
label, tsv, chunks_path = sys.argv[1:4]
raw = os.path.join(os.path.dirname(os.path.abspath(__file__)), "raw")
log = open(f"{raw}/{label}.log", encoding="utf-8", errors="replace").read().splitlines()
chunk_end = {}
for l in open(chunks_path):
    a, b, _ = l.split("\t"); chunk_end[f"{float(a):.2f}"] = float(b)

def norm(s):
    s = unicodedata.normalize("NFKC", s.lower()); s = re.sub(r"[^\w\s]", " ", s); return s.split()

ev = []   # (kind, time, [keys], text)
pat = re.compile(r"^(LINE_AT|PARTIAL_AT) ([\d.]+) \(audio clock\) chunk@([\d.]+)(?: end=([\d.]+) keys=([^:]*))?: (.*)$")
for l in log:
    m = pat.match(l)
    if not m: continue
    kind, t, c, end, keys, text = m.groups()
    ks = [k.split("@")[1] for k in keys.split(",")] if keys else [f"{float(c):.2f}"]
    ev.append((kind, float(t), ks, text))
answers = [(float(m.group(1)), float(m.group(2))) for m in (re.match(r"^ANSWER_SHOWN_AT ([\d.]+) \(audio clock\) \| AI ([\d.]+) s", l) for l in log) if m]
finals = [l[len("LIVE "):].split(": ", 1)[1] for l in log if l.startswith("LIVE ") and ": " in l]
stats = next((l[len("LIVE_STATS "):] for l in log if l.startswith("LIVE_STATS ")), "")

def q(a, p):
    a = sorted(a); return round(a[min(len(a) - 1, int(p * len(a)))], 2) if a else None

out = {"label": label, "events": len(ev), "partials": sum(e[0] == "PARTIAL_AT" for e in ev), "finals": sum(e[0] == "LINE_AT" for e in ev)}
first_text, final_at = {}, {}
for kind, t, ks, _ in ev:
    for k in ks:
        first_text.setdefault(k, t)
        if kind == "LINE_AT": final_at.setdefault(k, t)
out["first_word_s"] = round(min(e[1] for e in ev), 2) if ev else None   # speech starts at 0.0 in both fixtures
ttfw = [first_text[k] - float(k) for k in first_text]
fae = [final_at[k] - chunk_end[k] for k in final_at if k in chunk_end]
out.update(ttfw_median=q(ttfw, .5), ttfw_p90=q(ttfw, .9), final_after_end_median=q(fae, .5), final_after_end_p90=q(fae, .9),
           final_after_end_max=round(max(fae), 2) if fae else None)
# churn
by_key = {}
for kind, t, ks, text in ev:
    if kind == "PARTIAL_AT": by_key.setdefault(ks[0], []).append(norm(text))
def rewritten(prev, new):
    n = 0
    while n < min(len(prev), len(new)) and prev[n] == new[n]: n += 1
    return len(prev) - n
upd = [rewritten(a, b) for hs in by_key.values() for a, b in zip(hs, hs[1:])]
fin_text = {ks[0]: norm(text) for kind, _, ks, text in ev if kind == "LINE_AT" and len(ks) == 1}
last_vs_final = [rewritten(hs[-1], fin_text[k]) for k, hs in by_key.items() if k in fin_text]
words = [len(h) for hs in by_key.values() for h in hs]
out["churn"] = {"phrases_with_partials": len(by_key), "updates": len(upd),
                "words_per_partial": round(st.mean(words), 1) if words else None,
                "rewritten_per_update_mean": round(st.mean(upd), 2) if upd else None,
                "updates_with_rewrite_pct": round(100 * sum(u > 0 for u in upd) / len(upd), 1) if upd else None,
                "rewritten_last_partial_to_final_mean": round(st.mean(last_vs_final), 2) if last_vs_final else None}
# WER
if tsv != "-":
    R = norm(" ".join(l.rstrip("\n").split("\t", 1)[1] for l in open(tsv) if l.strip())); H = norm(" ".join(finals))
    d = list(range(len(H) + 1))
    for i in range(1, len(R) + 1):
        prev, d[0] = d[0], i
        for j in range(1, len(H) + 1):
            cur = d[j]; d[j] = min(d[j] + 1, d[j - 1] + 1, prev + (R[i - 1] != H[j - 1])); prev = cur
    out["wer_pct"] = round(100 * d[len(H)] / len(R), 1); out["ref_words"] = len(R); out["hyp_words"] = len(H)
# prompter: the final line that triggered the answer is the last final at or before (shown - AI time)
pr = []
for shown, ai in answers:
    trig = [e for e in ev if e[0] == "LINE_AT" and e[1] <= shown - ai + 0.05]
    if not trig: continue
    k = trig[-1][2][-1]
    if k in chunk_end: pr.append({"q_end": chunk_end[k], "shown": shown, "ai_s": ai, "after_q_end_s": round(shown - chunk_end[k], 2)})
out["prompter"] = pr
# CPU / RAM
ps = [l.rstrip("\n").split("\t") for l in open(f"{raw}/{label}.ps.tsv")][1:]
def secs(x):
    if x in ("0", ""): return None
    p = x.split(":"); return float(p[-1]) + 60 * float(p[-2]) + (3600 * float(p[-3]) if len(p) > 2 else 0)
for name, ci, ri, ti in (("hush", 1, 2, 3), ("whisper", 4, 5, 6), ("ollama", 7, 8, 9)):
    rows = [(int(r[0]), float(r[ci]), int(r[ri]), secs(r[ti])) for r in ps if len(r) > ti and r[ri] not in ("0", "")]
    if not rows: continue
    t0, t1 = rows[0], rows[-1]
    avg = 100 * (t1[3] - t0[3]) / max(1, t1[0] - t0[0]) if t0[3] is not None and t1[3] is not None else None
    out[name] = {"peak_rss_mb": round(max(r[2] for r in rows) / 1024), "avg_cpu_pct": round(avg) if avg is not None else None,
                 "peak_cpu_pct": round(max(r[1] for r in rows))}
hl = f"{raw}/{label}.hush.log"
if os.path.exists(hl): out["language_redos"] = sum("redoing as" in l for l in open(hl))
out["live_stats"] = stats
print(json.dumps(out))
