# Meetings for the ticket D screenshots (meeting page). usage: python3 -I seed.py <HUSH_HOME>
import json, os, sys, datetime as dt
home = sys.argv[1]
os.makedirs(home + "/meetings", exist_ok=True)
json.dump({"provider": "none", "setupDone": True, "acknowledgedConsent": True, "calendarNames": True, "userName": "Rina Wijaya",
           "notesLanguage": "id"}, open(home + "/config.json", "w"))
today = dt.datetime.now().astimezone().replace(hour=0, minute=0, second=0, microsecond=0)
def at(days, h, m): return (today + dt.timedelta(days=days, hours=h, minutes=m)).isoformat()
def seg(t, spk, text, lang="id"): return {"start": t, "end": t + 8, "speaker": spk, "text": text, "language": lang}
def task(owner, text, due, t=None, done=False):
    d = {"owner": owner, "task": text, "due": due, "done": done}
    if t is not None: d["at"] = t
    return d
def meeting(id, title, when, dur, names, segs, summary=None, status="ready", error=None, live=None):
    m = {"id": id, "title": title, "createdAt": when, "duration": dur, "source": "live", "audioFiles": [], "speakerNames": names,
         "segments": segs, "status": status}
    if summary is not None: m["summary"] = dict(summary, createdAt=when)
    if error: m["error"] = error
    if id == "kickoff": m["userNotes"] = "Daniel wants launch on 5 Jan.\nBudget 45 jt, ask about split for TikTok.\nSend revised proposal before Friday."
    os.makedirs(f"{home}/meetings/{id}", exist_ok=True)
    json.dump(m, open(f"{home}/meetings/{id}/meeting.json", "w"))
    if live: open(f"{home}/meetings/{id}/live.md", "w").write("# Live log\n\n" + live)

kick_segs = [
    seg(15, "me", "Halo semua, kita mulai ya."),
    seg(192, "me", "Launch campaign digital 5 Januari untuk young professionals 25-35 di Jakarta dan Surabaya."),
    seg(460, "spk1", "Kanal utama Instagram Reels, TikTok dan LinkedIn.", "en"),
    seg(701, "spk1", "Oke, untuk budget kita sudah dapat angka dari tim finance."),
    seg(712, "me", "Boleh, Pak. Berapa per bulannya?"),
    seg(724, "spk1", "Budget kita 45 juta per bulan, sekitar 60% untuk iklan berbayar."),
    seg(739, "me", "Siap. Sisanya untuk produksi konten dan management fee."),
    seg(751, "spk1", "That split works for us.", "en"),
    seg(760, "me", "Proposal revisinya saya kirim hari Jumat, ya."),
    seg(870, "spk1", "Target cost per lead di bawah Rp50.000 untuk bulan pertama."),
    seg(1102, "me", "Saya kirim proposal revisi dengan alokasi budget iklan."),
    seg(1275, "spk1", "Tanggal launch tetap 5 Januari."),
    seg(1450, "spk1", "Saya kirim akses brand kit dan akun iklan."),
    seg(1805, "me", "Siapa yang approve materi final di sisi klien?"),
    seg(1865, "spk1", "Finalisasi strategi konten minggu depan."),
    seg(2140, "me", "Report bulanan cukup di dashboard, atau tetap PDF?"),
]
tldr = ["Launch campaign digital 5 Januari untuk young professionals 25–35 di Jakarta dan Surabaya.",
        "Budget Rp45 juta per bulan, 60% untuk iklan berbayar.", "Kanal utama: Instagram Reels, TikTok dan LinkedIn."]
dec = ["Tanggal launch tetap 5 Januari.", "Target cost per lead di bawah Rp50.000 untuk bulan pertama."]
oq = ["Siapa yang approve materi final di sisi klien?", "Report bulanan cukup di dashboard, atau tetap PDF?"]
times = dict(zip(tldr + dec + oq, [192, 724, 460, 1275, 870, 1805, 2140]))
new_summary = {"summary": " ".join(tldr), "tldr": tldr, "decisions": dec, "openQuestions": oq, "times": times, "provider": "claude-cli",
               "actionItems": [task("Rina", "Kirim proposal revisi dengan alokasi budget iklan", "Fri 19 Dec", 1102),
                               task("Daniel", "Kirim akses brand kit dan akun iklan", "Tue 23 Dec", 1450),
                               task(None, "Finalisasi strategi konten minggu depan", None, 1865, True)]}
meeting("kickoff", "Campaign kickoff: digital launch plan for 5 January", at(0, 10, 0), 2538, {"me": "Rina", "spk1": "Daniel"}, kick_segs, new_summary)
meeting("kickoff2", "Campaign kickoff", at(0, 10, 5), 2538, {}, kick_segs, new_summary)
meeting("old", "Weekly content review with the creative team", at(-1, 14, 0), 1930, {},
        [seg(0, "spk1", "Minggu ini fokus ke caption."), seg(5, "spk2", "Kita butuh 12 caption."), seg(9, "spk3", "Saya bikin draft-nya.")],
        {"summary": "The team agreed to focus this week on captions. Ayu drafts 12 captions for the first week and Bimo picks three photos for the carousel. The client review moves to Thursday.",
         "decisions": ["Fokus minggu ini ke caption."], "actionItems": [task("Ayu", "Draft 12 caption untuk minggu pertama", "Wed 23 Dec")],
         "openQuestions": ["Perlu video pendek juga?"], "provider": "claude-cli"})
meeting("notasks", "Interview: social media lead", at(-3, 9, 30), 2462, {"spk1": "Ayu", "spk2": "Rina"},
        [seg(0, "spk1", "Ceritakan pengalaman kamu."), seg(5, "spk2", "Saya pegang akun iklan tiga brand.")],
        {"summary": "Interview.", "tldr": ["Ayu pegang akun iklan tiga brand."], "decisions": [], "actionItems": [], "openQuestions": [], "provider": "claude-cli"})
meeting("checkin", "Proposal check-in with Daniel", at(0, 15, 30), 2285, {}, [], None, "processing")
meeting("failed", "Meeting 14 Dec 16:30", at(-1, 16, 30), 312, {}, [], None, "failed", "Engine error: whisper-server exited with code 1 before it was ready",
        "[00:41] Them: Budget kita 45 juta per bulan, sekitar 60% untuk iklan berbayar.\n[00:44] QUESTION caught: Berapa?\n[00:52] Them: That split works for us.\n[01:03] Me: 5 Januari masih realistis. Minggu depan kita finalisasi strategi.\n")
meeting("never", "Meeting 13 Dec 11:00", at(-2, 11, 0), 1200, {}, [], None, "recorded")
meeting("nosummary", "Weekly content review", at(-4, 14, 0), 1930, {},
        [seg(0, "spk1", "Minggu ini fokus ke caption."), seg(5, "spk2", "Kita butuh 12 caption.")], None)
print(home)
