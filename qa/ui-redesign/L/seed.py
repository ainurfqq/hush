import json, os, sys, datetime as dt
home, kind = sys.argv[1], sys.argv[2]
os.makedirs(home + "/meetings", exist_ok=True)
json.dump({"provider": "none", "setupDone": True, "acknowledgedConsent": True, "calendarNames": kind != "off"}, open(home + "/config.json", "w"))
today = dt.datetime.now().astimezone().replace(hour=0, minute=0, second=0, microsecond=0)
def at(days, h, m): return (today + dt.timedelta(days=days, hours=h, minutes=m)).isoformat()
def seg(t, spk, text): return {"start": t, "end": t + 5, "speaker": spk, "text": text}
def task(owner, text, due, done=False): return {"owner": owner, "task": text, "due": due, "done": done}
def meeting(id, title, when, dur, names, segs, tasks=None, status="ready"):
    m = {"id": id, "title": title, "createdAt": when, "duration": dur, "source": "live", "audioFiles": [], "speakerNames": names,
         "segments": segs, "status": status}
    if tasks is not None:
        m["summary"] = {"summary": "Notes.", "decisions": [], "actionItems": tasks, "openQuestions": [], "provider": "rules", "createdAt": when}
    os.makedirs(f"{home}/meetings/{id}", exist_ok=True)
    json.dump(m, open(f"{home}/meetings/{id}/meeting.json", "w"))
if kind in ("full", "off"):
    meeting("kickoff", "Campaign kickoff: digital launch plan for 5 January", at(0, 10, 0), 2538, {"spk1": "Rina", "spk2": "Daniel"},
            [seg(0, "spk1", "Halo semua, kita mulai ya."), seg(6, "spk2", "Budget kita Rp45 juta per bulan, 60% untuk iklan berbayar."), seg(12, "spk1", "Oke, saya kirim proposal revisi.")],
            [task("Rina", "Kirim proposal revisi dengan alokasi budget iklan", "Fri 25 Dec"), task("Daniel", "Kirim akses brand kit dan akun iklan", "Tue 29 Dec"), task("Rina", "Book the launch photographer", "Mon 4 Jan", True)])
    meeting("review", "Weekly content review with the creative team", at(-1, 14, 0), 1930, {},
            [seg(0, "spk1", "Minggu ini fokus ke caption."), seg(5, "spk2", "Kita butuh 12 caption."), seg(9, "spk3", "Saya bikin draft-nya.")],
            [task("Ayu", "Draft 12 caption untuk minggu pertama", "Wed 23 Dec"), task("Bimo", "Pilih 3 foto untuk carousel", "Thu 24 Dec")])
    meeting("interview", "Interview: social media lead", at(-3, 9, 30), 2462, {"spk1": "Ayu", "spk2": "Rina"},
            [seg(0, "spk1", "Ceritakan pengalaman kamu."), seg(5, "spk2", "Saya pegang akun iklan tiga brand.")],
            [task("Rina", "Send the offer letter", "Wed 23 Dec")])
if kind == "busy":
    meeting("checkin", "Proposal check-in with Daniel", at(0, 16, 30), 2285, {"spk1": "Rina", "spk2": "Daniel"}, [seg(0, "spk1", "Halo Daniel."), seg(5, "spk2", "Hi Rina.")], None, "processing")
    meeting("calreview", "Content calendar review", at(0, 14, 0), 760, {"spk1": "Rina", "spk2": "Ayu", "spk3": "Bimo"}, [seg(0, "spk1", "a"), seg(5, "spk2", "b"), seg(9, "spk3", "c")], None, "processing")
    meeting("m14", "Meeting 20 Dec 16:30", at(-1, 16, 30), 312, {}, [], None, "failed")
print(home)
