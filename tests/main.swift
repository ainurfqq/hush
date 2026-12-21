import Foundation
import Network

// Tiny test runner (SwiftPM/XCTest are unavailable on a Command-Line-Tools-only Mac; see run-1/spikes.md §0).
// Run: scripts/test.sh

var passed = 0, failed: [String] = []
var current = ""
func expect(_ cond: @autoclosure () -> Bool, _ msg: String, file: String = #file, line: Int = #line) {
    if !cond() { failed.append("\(current): \(msg) (line \(line))") }
}
func test(_ name: String, _ body: () throws -> Void) {
    current = name
    let before = failed.count
    do { try body() } catch { failed.append("\(name): threw \(error)") }
    if failed.count == before { passed += 1; print("  ok   \(name)") } else { print("  FAIL \(name)") }
}

// Isolated data folder for the whole run.
let home = FileManager.default.temporaryDirectory.appendingPathComponent("hush-tests-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
setenv("HUSH_HOME", home.path, 1)
// A fake Gemini key: building the Gemini provider must never read the real Keychain (macOS prompt, test hangs).
setenv("HUSH_GEMINI_KEY", "test-gemini-key", 1)
// (cleaned up at the end)

func sine(_ secs: Double, freq: Float = 440, amp: Float = 0.3, rate: Double = 16000) -> [Float] {
    (0..<Int(secs * rate)).map { amp * sin(2 * .pi * freq * Float($0) / Float(rate)) }
}

func sampleMeeting() -> Meeting {
    Meeting(id: "2026-11-16-000000-demo", title: "Demo kickoff", duration: 120, source: "import", audioFiles: ["audio.wav"],
            speakerNames: ["spk2": "Daniel"], segments: [
                Segment(start: 0, end: 5, speaker: "spk1", text: "Halo Daniel, terima kasih sudah join.", language: "id"),
                Segment(start: 5, end: 9, speaker: "spk2", text: "What is your timeline for the first campaign?", language: "en"),
                Segment(start: 9, end: 15, speaker: "spk1", text: "Saya akan kirim proposal revisi paling lambat hari Jumat. Sari akan bikin tiga draft konten untuk Senin depan.", language: "id"),
                Segment(start: 15, end: 19, speaker: "spk2", text: "I will share our brand guidelines by Wednesday. Let us agree on that as the first target.", language: "en"),
            ], status: .ready)
}

print("Hush unit tests")

// MARK: audio

test("WAV write/read round trip keeps samples") {
    let url = home.appendingPathComponent("rt.wav")
    let s = sine(1)
    try WAV.write(s[...], to: url)
    let (r, rate) = try WAV.read(url)
    expect(rate == 16000, "rate \(rate)")
    expect(r.count == s.count, "count \(r.count)")
    expect(zip(r, s).map { abs($0 - $1) }.max()! < 0.001, "values drift")
    expect(abs(WAV.duration(url) - 1.0) < 0.001, "duration \(WAV.duration(url))")
}

test("WAVStreamWriter header is valid after every append (crash-safe)") {
    let url = home.appendingPathComponent("stream.wav")
    let w = try WAVStreamWriter(url: url)
    w.append(sine(0.5)); expect((try? WAV.read(url).samples.count) == 8000, "after 1st append")
    w.append(sine(0.25)); expect((try? WAV.read(url).samples.count) == 12000, "after 2nd append")
    w.close()
}

test("Downsampler 48 kHz → 16 kHz keeps duration across uneven blocks") {
    var ds = Downsampler(inRate: 48000)
    var out: [Float] = []
    let src = sine(2, rate: 48000)
    var i = 0
    for n in [480, 512, 1000, 4096, 333] where i < src.count { out += ds.process(Array(src[i..<min(src.count, i + n)])); i += n }
    out += ds.process(Array(src[i...]))
    expect(abs(out.count - 32000) <= 3, "got \(out.count) samples")
    expect(WAV.rms(out[...]) > 0.18 && WAV.rms(out[...]) < 0.25, "440 Hz tone level kept: \(WAV.rms(out[...]))")
}

test("Chunker cuts at a pause and at the max length") {
    var c = Chunker()
    var chunks = c.push(sine(4) + [Float](repeating: 0, count: 8000))
    expect(chunks.count == 1, "one chunk at the pause, got \(chunks.count)")
    expect(chunks.first?.0 == 0, "starts at 0")
    chunks = c.push(sine(11))
    expect(!chunks.isEmpty && chunks.allSatisfy { Double($0.1.count) / 16000 <= 9.01 }, "long speech cut at ≤ 9 s: \(chunks.map { $0.1.count })")
    expect(c.consumed > 4, "time advances")
}

test("WAV.convert reads other formats (AIFF from `say`) to 16 kHz mono") {
    let aiff = home.appendingPathComponent("say.aiff"), wav = home.appendingPathComponent("say.wav")
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/say"); p.arguments = ["-o", aiff.path, "Halo, ini tes."]
    try p.run(); p.waitUntilExit()
    try WAV.convert(aiff, to: wav)
    let (s, rate) = try WAV.read(wav)
    expect(rate == 16000 && s.count > 8000, "converted \(s.count) samples at \(rate)")
}

// MARK: engines + pipeline helpers

test("Diarizer.parse reads sherpa-onnx output") {
    let out = "OfflineSpeakerDiarizationConfig(...)\nStarted\n0.031 -- 11.017 speaker_00\n11.765 -- 22.103 speaker_01\nDuration : 335.6 s\n"
    let t = Diarizer.parse(out)
    expect(t == [DiarTurn(start: 0.031, end: 11.017, label: "speaker_00"), DiarTurn(start: 11.765, end: 22.103, label: "speaker_01")], "\(t)")
}

test("Pipeline.relabel numbers speakers by first appearance") {
    let r = Pipeline.relabel([DiarTurn(start: 5, end: 6, label: "speaker_00"), DiarTurn(start: 0, end: 1, label: "speaker_03"), DiarTurn(start: 7, end: 8, label: "speaker_03")])
    expect(r.map(\.label) == ["spk1", "spk2", "spk1"], "\(r.map(\.label))")
}

test("Pipeline.dropEchoes removes speaker leak into the mic, keeps real 'me' speech") {
    let segs = [Segment(start: 0, end: 5, speaker: "spk1", text: "What is your timeline for the first campaign"),
                Segment(start: 0.2, end: 5, speaker: "me", text: "what is your timeline for the first campaign"),
                Segment(start: 6, end: 9, speaker: "me", text: "We can launch on the fifth of January")]
    let kept = Pipeline.dropEchoes(segs)
    expect(kept.count == 2 && kept.last?.speaker == "me", "\(kept.map(\.text))")
}

test("Pipeline.dropEchoes keeps a short 'me' reply with only short words (no echo)") {
    let segs = [Segment(start: 0, end: 4, speaker: "spk1", text: "Can we move the launch to next Monday"),
                Segment(start: 1, end: 2, speaker: "me", text: "Ya, ok.")]
    let kept = Pipeline.dropEchoes(segs)
    expect(kept.map(\.text) == ["Can we move the launch to next Monday", "Ya, ok."], "\(kept.map(\.text))")
}

test("Notes finish in order: launch resumes queued meetings, ready only after the summary is saved") {
    expect(MeetingStatus.recorded.unfinished && MeetingStatus.recording.unfinished && MeetingStatus.processing.unfinished, "resume recording, recorded, processing")
    expect(!MeetingStatus.ready.unfinished && !MeetingStatus.failed.unfinished, "do not resume ready or failed")
    var m = Meeting(id: "2026-11-16-000001-resume", title: "Resume me", source: "mic", audioFiles: ["mic.wav"], status: .recorded)
    _ = try Store.create(m)
    expect(Store.all().filter { $0.status.unfinished }.map(\.id).contains(m.id), "a queued (recorded) meeting is picked on launch")
    m.status = .processing; try Store.save(m)
    m.segments = [Segment(start: 0, end: 2, speaker: "me", text: "We ship on Friday.")]
    let t = try Pipeline.saveTranscript(m)
    expect(t.status == .processing && (try? Store.load(m.id))?.status == .processing, "transcript saved, summary not yet: still processing")
    var cur = try Store.load(m.id); cur.summary = Rules.summarize(cur); try Store.save(cur)
    let done = try Pipeline.finish(m.id)
    expect(done.status == .ready && done.summary != nil && done.segments.count == 1, "ready after the summary is saved")
    expect((try? Store.load(m.id))?.status == .ready, "ready is stored")
    try Store.delete(m.id)   // later tests read the "latest" meeting
}

test("A meeting deleted while it was processed is not saved again") {
    var m = Meeting(id: "2026-11-16-000002-deleted", title: "Delete me", source: "mic", audioFiles: ["mic.wav"], status: .processing)
    _ = try Store.create(m)
    try Store.delete(m.id)   // the user deletes it during transcription
    m.segments = [Segment(start: 0, end: 2, speaker: "me", text: "We ship on Friday.")]
    expect((try? Pipeline.saveTranscript(m)) == nil, "transcript save stops")
    expect(!FileManager.default.fileExists(atPath: Store.folder(m.id).path), "transcript save did not make the folder again")
    m.summary = Rules.summarize(m)
    expect((try? Store.saveExisting(m)) == nil, "summary save stops")
    expect((try? Pipeline.finish(m.id)) == nil, "finish stops")
    expect(!FileManager.default.fileExists(atPath: Store.folder(m.id).path), "folder still gone after summary save and finish")
    expect(!Store.exists(m.id), "Store.exists is false")
}

test("Per-speaker language lock engages after 3 agreeing turns, releases on change") {
    var l = Pipeline.SpeakerLanguages()
    expect(l.language(for: "spk1", configured: "auto") == "auto", "starts auto")
    l.record("spk1", "id"); l.record("spk1", "id")
    expect(l.language(for: "spk1", configured: "auto") == "auto", "not yet locked")
    l.record("spk1", "id")
    expect(l.language(for: "spk1", configured: "auto") == "id", "locked")
    l.record("spk1", "en")
    expect(l.language(for: "spk1", configured: "auto") == "auto", "released on change")
    expect(l.language(for: "spk9", configured: "en") == "en", "explicit config wins")
}

test("Pipeline.batch groups one speaker's turns into ≤ 28 s windows, in time order") {
    let turns = [("a", "spk1", 10.0), ("a", "spk2", 5.0), ("a", "spk1", 10.0), ("a", "spk2", 5.0), ("a", "spk1", 10.0), ("b", "me", 3.0)]
    let w = Pipeline.batch(turns.map { (src: $0.0, spk: $0.1, dur: $0.2) })
    expect(w == [[0, 2], [1, 3], [4], [5]], "\(w)")
}

test("Pipeline.split gives each turn its words by time") {
    let p = TranscriptPiece(text: "Halo semua. Apa kabar?", language: "id", noSpeech: 0, avgLogprob: 0, words: [
        TimedWord(start: 0.1, end: 0.4, word: " Halo"), TimedWord(start: 0.4, end: 0.9, word: " semua."),
        TimedWord(start: 5.2, end: 5.5, word: " Apa"), TimedWord(start: 5.5, end: 5.9, word: " kabar?")])
    expect(Pipeline.split(p, offsets: [0, 5.0], total: 7) == ["Halo semua.", "Apa kabar?"], "\(Pipeline.split(p, offsets: [0, 5.0], total: 7))")
    expect(Pipeline.split(p, offsets: [0], total: 7) == ["Halo semua. Apa kabar?"], "single turn keeps whole text")
}

test("Notes mode finds the right prepared answer (EN question, ID notes) without AI") {
    let notes = """
    # Timeline
    Kampanye pertama launch 5 Januari. Strategi final minggu depan.

    # Anggaran
    Budget 45 juta per bulan, 60% untuk iklan.

    Q: Kenapa pilih agensi kami?
    Kami respon dalam 24 jam lewat grup WhatsApp.
    """
    let a = Retrieval.notesAnswer(question: "What is the budget per month?", notes: notes) ?? ""
    expect(a.contains("45 juta"), a)
    let b = Retrieval.notesAnswer(question: "What is your timeline?", notes: notes) ?? ""
    expect(b.hasPrefix("• # Timeline") || b.contains("5 Januari"), b)
    expect(Retrieval.notesAnswer(question: "Do you like football?", notes: notes) == nil, "no match → nil")
    let c = Retrieval.catchUp([("Them", "Nice weather."), ("Them", "Budget kita 45 juta."), ("You", "Saya akan kirim proposal.")])
    expect(c.count == 2, "\(c)")
}

test("Redact hides secrets but keeps names and ordinary numbers") {
    let s = Redact.mask("Rina: password nya Hush2026! dan kartu 4111 1111 1111 1111, NIK 3471012345678901, key sk-ant-abcdefghijklmnopqrstu. Budget 45 juta.")
    expect(!s.contains("Hush2026") && !s.contains("4111 1111") && !s.contains("3471012345678901") && !s.contains("sk-ant-abc"), s)
    expect(s.contains("Rina") && s.contains("45 juta"), s)
}

test("Transcriber.cleanText strips silence tokens and whitespace") {
    expect(Transcriber.cleanText("  Halo\n dunia [BLANK_AUDIO] ") == "Halo dunia", Transcriber.cleanText("  Halo\n dunia [BLANK_AUDIO] "))
    expect(Transcriber.isLikelyHallucination("Terima kasih telah menonton!", duration: 2), "known outro")
    expect(!Transcriber.isLikelyHallucination("Terima kasih telah menonton!", duration: 9), "long real speech kept")
}

test("Repetition filter catches whisper noise loops, keeps normal speech") {
    expect(Transcriber.isRepetitive("I don't know what I'm talking about. I don't know what I'm talking about. I don't know what I'm talking about."), "loop")
    expect(!Transcriber.isRepetitive("What is your timeline? We want to launch in January. Is that realistic?"), "normal speech")
}

test("MultipartForm is well formed") {
    var f = MultipartForm(); f.addField("language", "auto"); f.addFile("file", filename: "a.wav", mime: "audio/wav", data: Data([1, 2, 3]))
    let body = String(decoding: f.finalBody, as: UTF8.self)
    expect(body.contains("name=\"language\"\r\n\r\nauto\r\n") && body.hasSuffix("--\r\n") && f.contentType.contains("boundary="), body)
}

// MARK: notes

test("Rules extract action items with owners and due words (ID + EN)") {
    let items = Rules.actionItems(sampleMeeting())
    expect(items.contains { $0.owner == "Speaker 1" && $0.task.contains("proposal") && ($0.due ?? "").contains("paling lambat") }, "speaker owns 'saya akan': \(items)")
    expect(items.contains { $0.owner == "Sari" && $0.task.contains("draft") }, "named third person owns 'Sari akan': \(items)")
    expect(items.contains { $0.owner == "Daniel" && ($0.due ?? "").lowercased().contains("wednesday") }, "renamed speaker + EN due: \(items)")
    expect(Rules.decisions(sampleMeeting()).count == 1, "one decision cue")
}

test("QuestionDetector finds Indonesian and English questions, ignores statements") {
    expect(QuestionDetector.question(in: "That sounds good. What is your timeline for the first campaign?") == "What is your timeline for the first campaign?", "EN ?")
    expect(QuestionDetector.question(in: "Bagaimana cara tim kamu mengukur hasil campaign") != nil, "ID without ?")
    expect(QuestionDetector.question(in: "Can you walk me through your process.") != nil, "EN imperative-question")
    expect(QuestionDetector.question(in: "Kita pakai tiga metrik utama.") == nil, "statement")
    expect(QuestionDetector.question(in: "Oke.") == nil, "too short")
}

test("Summarizer.parse accepts fenced JSON and nulls") {
    let raw = "```json\n{\"title\":\"Kickoff\",\"summary\":\"S\",\"decisions\":[\"D\"],\"action_items\":[{\"owner\":null,\"task\":\"Kirim proposal\",\"due\":\"Jumat\"},{\"owner\":\"Sari\",\"task\":\"Draft\",\"due\":\"null\"}],\"open_questions\":[]}\n```"
    let s = Summarizer.parse(raw, provider: "t")
    expect(s?.summary == "S" && s?.decisions == ["D"], "fields")
    expect(s?.actionItems.first?.owner == nil && s?.actionItems.first?.due == "Jumat", "null owner")
    expect(s?.actionItems.last?.due == nil, "string 'null' due → nil")
    expect(Summarizer.parseTitle(raw) == "Kickoff", "title")
    expect(Summarizer.parse("no json here", provider: "t") == nil, "garbage → nil")
}

test("Summarizer.parse reads the structured summary: tldr, points with times, task times") {
    let raw = """
    {"title":"Kickoff","tldr":[{"text":"Launch 5 Januari.","at":"03:12"},{"text":"Budget Rp45 juta.","at":"1:02:04"},"Plain point."],
     "decisions":[{"text":"Tanggal tetap.","at":"21:15"},{"text":"No time.","at":null}],
     "action_items":[{"owner":"Rina","task":"Kirim proposal","due":"Fri 19 Dec","at":"18:22"},{"owner":null,"task":"Finalisasi","due":null,"at":"soon"}],
     "open_questions":[{"text":"Siapa approve?","at":"30:05"}]}
    """
    guard let s = Summarizer.parse(raw, provider: "t") else { expect(false, "parsed"); return }
    expect(s.tldr == ["Launch 5 Januari.", "Budget Rp45 juta.", "Plain point."], "tldr: \(String(describing: s.tldr))")
    expect(s.summary == "Launch 5 Januari. Budget Rp45 juta. Plain point.", "summary still filled for export/search: \(s.summary)")
    expect(s.time(of: "Launch 5 Januari.") == 192 && s.time(of: "Budget Rp45 juta.") == 3724, "mm:ss and h:mm:ss")
    expect(s.time(of: "Plain point.") == nil && s.time(of: "No time.") == nil, "plain string and null → no time")
    expect(s.decisions == ["Tanggal tetap.", "No time."] && s.time(of: "Tanggal tetap.") == 1275, "decisions")
    expect(s.actionItems[0].at == 1102 && s.actionItems[1].at == nil && s.actionItems[1].owner == nil, "task times; garbage → nil")
    expect(s.openQuestions == ["Siapa approve?"] && s.time(of: "Siapa approve?") == 1805, "questions")
}

test("An old meeting.json (one summary paragraph, no times) still loads and shows as before") {
    let json = """
    {"id":"old","title":"Old","createdAt":"2026-11-01T10:00:00Z","duration":60,"source":"live","audioFiles":[],"speakerNames":{},
     "segments":[],"status":"ready","summary":{"summary":"One paragraph.","decisions":["D"],"actionItems":[{"owner":"Rina","task":"T","due":null,"done":false}],
     "openQuestions":["Q"],"provider":"rules","createdAt":"2026-11-01T10:00:00Z"}}
    """
    let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
    let m = try d.decode(Meeting.self, from: Data(json.utf8))
    expect(m.summary?.tldr == nil && m.summary?.times == nil && m.summary?.actionItems.first?.at == nil, "new fields absent → nil")
    expect(m.summary?.summary == "One paragraph." && m.summary?.time(of: "D") == nil, "old paragraph kept")
    let md = Markdown.summary(m)
    expect(md.contains("One paragraph.") && md.contains("- D\n") && !md.contains("TL;DR"), "old export unchanged: \(md)")
    // and a new summary exports TL;DR bullets with their times
    var n = m; n.summary = Summarizer.parse("{\"tldr\":[{\"text\":\"P\",\"at\":\"03:12\"}],\"decisions\":[],\"action_items\":[],\"open_questions\":[]}", provider: "t")
    expect(Markdown.summary(n).contains("## TL;DR\n- P [03:12]\n"), Markdown.summary(n))
}

test("Stamp: times and the transcript line they open") {
    expect(Stamp.seconds("03:12") == 192 && Stamp.seconds("[12:04]") == 724 && Stamp.seconds("1:00:00") == 3600, "formats")
    expect(Stamp.seconds(nil) == nil && Stamp.seconds("") == nil && Stamp.seconds("12") == nil && Stamp.seconds("3:75") == nil && Stamp.seconds("a:b") == nil, "garbage")
    expect(Stamp.seconds(90) == 90 && Stamp.seconds(-1) == nil, "numbers")
    expect(Stamp.seconds("999999999999999999:00") == nil && Stamp.seconds("153722867280912930:07") == nil, "huge times: nil, no overflow trap")
    expect(Stamp.seconds(1e300) == nil && Stamp.seconds(Double.nan) == nil && Stamp.seconds(Int.max) == nil && Stamp.seconds("100:00:00") == 360000, "caps")
    let segs = [Segment(start: 10, end: 20, speaker: "me", text: "a"), Segment(start: 20, end: 30, speaker: "spk1", text: "b"), Segment(start: 40, end: 50, speaker: "me", text: "c")]
    expect(Stamp.segmentIndex(segs, at: 2) == 0, "before the first line → first")
    expect(Stamp.segmentIndex(segs, at: 25) == 1 && Stamp.segmentIndex(segs, at: 40) == 2, "the line that holds it")
    expect(Stamp.segmentIndex(segs, at: 999) == 2, "after the last → last")
    expect(Stamp.segmentIndex([], at: 5) == nil, "no transcript")
}

test("Local rules give tasks and decisions a time") {
    let s = Rules.summarize(sampleMeeting())
    expect(s.actionItems.first?.at == 9, "task said in the turn at 0:09")
    expect(s.decisions.first.flatMap { s.time(of: $0) } == 15, "decision at 0:15")
}

test("Calendar names: you, the only other guest, or a guess to check") {
    let one = CalendarNames.suggest(speakers: ["me", "spk1"], attendees: ["Daniel Hart"], me: "Rina Wijaya")
    expect(one["me"]?.name == "Rina" && one["me"]?.certain == true, "me → your name")
    expect(one["spk1"] == CalendarNames.Suggestion(name: "Daniel", certain: true, note: "The only other guest"), "one guest, one voice: certain")
    let many = CalendarNames.suggest(speakers: ["me", "spk1", "spk2"], attendees: ["Sari Putri", "budi@x.com", "Daniel Hart"], me: "")
    expect(many["me"] == nil, "no name in Settings → Me stays")
    expect(many["spk1"]?.name == "Sari" && many["spk2"]?.name == "budi" && many["spk1"]?.certain == false, "more guests: a guess")
    expect(CalendarNames.suggest(speakers: ["spk1", "spk2"], attendees: [], me: "Rina").isEmpty, "no guests, no me → nothing")
    let withMe = CalendarNames.suggest(speakers: ["me", "spk1"], attendees: ["Rina Wijaya", "Daniel Hart"], me: "Rina Wijaya")
    expect(withMe["spk1"]?.name == "Daniel" && withMe["spk1"]?.certain == true, "you on the guest list are skipped: \(String(describing: withMe["spk1"]))")
    expect(CalendarNames.fromCalendar(speaker: "me", name: "Rina", attendees: ["Daniel Hart"], me: "Rina W"), "you on me: mark")
    expect(CalendarNames.fromCalendar(speaker: "spk1", name: "Daniel", attendees: ["Daniel Hart"], me: "Rina W"), "guest on a voice: mark")
    expect(!CalendarNames.fromCalendar(speaker: "spk2", name: "Rina", attendees: ["Rina W", "Daniel Hart"], me: "Rina W"), "your name on another voice: no mark")
    expect(!CalendarNames.fromCalendar(speaker: "spk1", name: "Ayu", attendees: ["Daniel Hart"], me: ""), "typed name: no mark")
}

test("Meeting page texts: steps, failure, notes language, WhatsApp, live captions") {
    func p(_ busy: String) -> NotesProgress { NotesProgress.pick(busy: ["x": busy], order: ["x"])! }
    expect(DetailText.step(p("Starting…")).index == 0 && DetailText.step(p("Finding speakers (5%)")).index == 0, "step 1")
    expect(DetailText.step(p("Transcribing 2/5 (53%)")) == (1, 53), "step 2 with percent")
    expect(DetailText.step(p("Summarizing…")).index == 2, "step 3")
    expect(DetailText.failedBody("Engine error: whisper exited 1").hasPrefix("The speech engine did not start. Your recording is safe"), "engine")
    expect(DetailText.failedBody("Missing: model").hasPrefix("A speech file is missing.") && DetailText.failedBody(nil).hasPrefix("Hush could not transcribe it."), "other errors")
    expect(DetailText.notesLanguage("en", spoken: ["id"]) == "English" && DetailText.notesLanguage("follow", spoken: ["id", "en", "id"]) == "Indonesian", "language")
    expect(DetailText.notesLanguage("follow", spoken: []) == nil, "unknown yet")
    let wa = DetailText.whatsApp(title: "Kickoff", items: [ActionItem(owner: "Rina", task: "Kirim", due: "Jumat"), ActionItem(task: "Cek"), ActionItem(task: "Done", done: true)])
    expect(wa == "*Kickoff*\n• Kirim — Rina, Jumat\n• Cek — no owner said", wa)
    let live = "# Live log\n\n[00:05] Them: Budget kita 45 juta.\n[00:09] QUESTION caught: Berapa?\n[00:12] Me: Oke.\n[00:13] ANSWER after 1.2 s (x): hi\n[00:20] Room: Halo.\n[00:21] Them: \n"
    expect(DetailText.captions(live) == [.init(time: "00:05", who: "Others", text: "Budget kita 45 juta."), .init(time: "00:12", who: "You", text: "Oke."),
                                        .init(time: "00:20", who: "Room", text: "Halo.")], "\(DetailText.captions(live))")
}

test("Summarizer falls back to local rules when the provider fails") {
    struct Broken: AIProvider { var name = "broken"; func complete(system: String, user: String, fast: Bool) throws -> String { throw HushError.provider("down") } }
    let (s, _) = try Summarizer.summarize(sampleMeeting(), provider: Broken())
    expect(s.provider.hasPrefix("local rules") && !s.actionItems.isEmpty, s.provider)
    expect((try? Summarizer.summarize(sampleMeeting(), provider: Broken(), fallback: false)) == nil, "no fallback → throws")
}

test("A long transcript keeps its start and end, drops the middle, and the summary says so") {
    final class Recorded: AIProvider {
        var name = "recorded"; var user = ""
        func complete(system: String, user: String, fast: Bool) throws -> String {
            self.user = user
            return "{\"title\":\"T\",\"summary\":\"S\",\"decisions\":[],\"action_items\":[],\"open_questions\":[]}"
        }
    }
    var long = sampleMeeting()
    long.segments = (0..<3000).map { Segment(start: Double($0), end: Double($0) + 1, speaker: "spk1", text: "line \($0) " + String(repeating: "x", count: 60)) }
    let p = Recorded()
    let (s, _) = try Summarizer.summarize(long, provider: p)
    expect(p.user.contains("line 0 ") && p.user.contains("line 2999 "), "first and last lines are in the prompt")
    expect(!p.user.contains("line 1000 "), "a middle line is left out")
    expect(p.user.contains(Summarizer.cutMarker), "marker where the cut is")
    expect(Summarizer.transcriptText(long).count <= 120_000 + Summarizer.cutMarker.count + 1, "limit kept: \(Summarizer.transcriptText(long).count)")
    expect(s.summary.hasPrefix("S") && s.summary.contains(Summarizer.cutNote), "note in the summary: \(s.summary)")
    long.summary = s
    expect(Markdown.summary(long).contains(Summarizer.cutNote), "note in summary.md")
    let short = sampleMeeting()
    let full = short.segments.map { "[\(formatTime($0.start))] \(short.displayName($0.speaker)): \($0.text)" }.joined(separator: "\n")
    expect(Summarizer.transcriptText(short) == full, "short transcript unchanged")
    let (s2, _) = try Summarizer.summarize(short, provider: p)
    expect(s2.summary == "S" && !p.user.contains(Summarizer.cutMarker), "no note, no marker when short")
}

test("Store saves, loads, searches and writes Markdown") {
    let m = sampleMeeting()
    _ = try Store.create(m)
    var loaded = try Store.load(m.id)
    expect(loaded.segments == m.segments && loaded.speakerNames == m.speakerNames && loaded.title == m.title, "round trip")
    loaded.summary = Rules.summarize(loaded); try Store.save(loaded)
    let dir = Store.folder(m.id)
    let md = try String(contentsOf: dir.appendingPathComponent("transcript.md"), encoding: .utf8)
    expect(md.contains("**Daniel**") && md.contains("**Speaker 1**"), "names in transcript.md")
    expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("summary.md").path), "summary.md")
    expect(Store.search("PROPOSAL").first?.hits.isEmpty == false, "case-insensitive search")
    expect(Store.search("zzz-nothing").isEmpty, "no false hits")
    expect((try? Store.load("../../etc")) == nil && !Store.isValidID("a/b") && !Store.isValidID("..") && Store.isValidID(m.id), "ids cannot escape the store")
    let perms = (try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int) ?? 0
    expect(perms == 0o700, "meeting folder is private, got \(String(perms, radix: 8))")
    expect(Store.newID(title: "Rapat Tim / Q4!", date: Date(timeIntervalSince1970: 0)).hasSuffix("-rapat-tim-q4"), Store.newID(title: "Rapat Tim / Q4!"))
}

test("Config decodes old/partial files with defaults") {
    let c = try JSONDecoder().decode(Config.self, from: Data(#"{"provider":"anthropic","unknownKey":1}"#.utf8))
    expect(c.provider == .anthropic && c.asrModel == Config.defaults.asrModel && c.prompterProvider == nil, "\(c)")
    let bad = try JSONDecoder().decode(Config.self, from: Data(#"{"provider":"nope"}"#.utf8))
    expect(bad.provider == Config.defaults.provider, "bad enum → default")
}

test("Config: an old file with the removed keepAudio and acknowledgedAINotice keys still loads") {
    let c = try JSONDecoder().decode(Config.self, from: Data(#"{"provider":"gemini","keepAudio":false,"acknowledgedAINotice":true,"acknowledgedConsent":true}"#.utf8))
    expect(c.provider == .gemini && c.acknowledgedConsent, "\(c)")
}

test("Config.aiStaysOnMac: only AI off or a server on this Mac counts as local") {
    var c = Config(); c.provider = .none
    expect(c.aiStaysOnMac, "none")
    c.provider = .openAICompatible; c.openAIBaseURL = "http://127.0.0.1:11434/v1"
    expect(c.aiStaysOnMac, "Ollama on localhost")
    c.openAIBaseURL = "https://api.openai.com/v1"; expect(!c.aiStaysOnMac, "OpenAI")
    c.openAIBaseURL = ""; expect(!c.aiStaysOnMac, "empty URL → not local")
    c.provider = .claudeCLI; expect(!c.aiStaysOnMac, "claude CLI")
    c.provider = .none; c.prompterProvider = .gemini; expect(!c.aiStaysOnMac, "cloud prompter")
}

// MARK: AI connectors

test("Claude CLI arguments: print mode, no tools, no session, fast → haiku") {
    let a = ClaudeCLIProvider().arguments(system: "SYS", fast: true)
    expect(a.starts(with: ["-p", "--output-format", "text", "--no-session-persistence", "--tools", "", "--strict-mcp-config"]), "\(a)")
    expect(a.contains("--system-prompt") && a.contains("SYS") && a.suffix(2) == ["--model", "haiku"], "\(a)")
    expect(!ClaudeCLIProvider(model: "opus").arguments(system: "S", fast: false).contains("haiku"), "explicit model kept")
}

test("CLI providers run a real executable with the prompt on stdin (fake claude / codex)") {
    let bin = home.appendingPathComponent("bin"); try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    for name in ["claude", "codex"] {
        let f = bin.appendingPathComponent(name)
        try "#!/bin/sh\nprintf 'ARGS:%s|' \"$*\"; cat\n".write(to: f, atomically: true, encoding: .utf8)
        chmod(f.path, 0o755)
    }
    let c = try ClaudeCLIProvider(path: bin.appendingPathComponent("claude").path).complete(system: "S", user: "halo dari stdin", fast: false)
    expect(c.contains("-p --output-format text") && c.hasSuffix("halo dari stdin"), c)
    let fakeEnv = bin.appendingPathComponent("codexenv")
    try "#!/bin/sh\nprintf 'HOME=%s' \"$CODEX_HOME\"\n".write(to: fakeEnv, atomically: true, encoding: .utf8); chmod(fakeEnv.path, 0o755)
    var cx = CodexCLIProvider(path: fakeEnv.path); cx.home = "/tmp/my-codex"
    let envOut = try cx.complete(system: "", user: "", fast: true); expect(envOut == "HOME=/tmp/my-codex", "CODEX_HOME passed: \(envOut)")
    let x = try CodexCLIProvider(path: bin.appendingPathComponent("codex").path).complete(system: "S", user: "pesan", fast: false)
    expect(x.contains("exec --skip-git-repo-check --sandbox read-only -") && x.hasSuffix("S\n\npesan"), x)
    expect((try? ClaudeCLIProvider(path: "/nonexistent/claude").complete(system: "", user: "", fast: true)) == nil, "missing binary throws")
}

/// Minimal HTTP mock server (Network framework) for the HTTP providers.
final class MockServer {
    let listener: NWListener
    var lastRequest = ""
    var reply: (String) -> (Int, String)
    init(reply: @escaping (String) -> (Int, String)) throws {
        self.reply = reply
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [unowned self] conn in
            conn.start(queue: .global())
            var buf = Data()
            func read() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, done, _ in
                    if let d { buf.append(d) }
                    let s = String(decoding: buf, as: UTF8.self)
                    if let h = s.range(of: "\r\n\r\n") {
                        let len = Int(s.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }?
                            .split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "0") ?? 0
                        if buf.count - s[..<h.upperBound].utf8.count >= len {
                            self.lastRequest = s
                            let (code, body) = self.reply(s)
                            let resp = "HTTP/1.1 \(code) X\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                            conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
                            return
                        }
                    }
                    if !done { read() }
                }
            }
            read()
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: .global())
        _ = ready.wait(timeout: .now() + 5)
    }
    var port: Int { Int(listener.port!.rawValue) }
    deinit { listener.cancel() }
}

test("Shell.run survives a child that exits without reading stdin, and the timeout covers the write") {
    let big = String(repeating: "x", count: 300_000)
    let r = try? Shell.run("/usr/bin/false", [], stdin: big, timeout: 10)
    expect(r == nil || r!.status != 0, "false → error or non-zero, got \(String(describing: r?.status))")
    let t0 = Date()
    expect((try? Shell.run("/bin/sleep", ["5"], stdin: big, timeout: 1)) == nil, "child that never reads → timeout error")
    expect(Date().timeIntervalSince(t0) < 3, "timeout covers the write, took \(Date().timeIntervalSince(t0)) s")
}

test("OpenAI-compatible provider: request shape + reply parsing against a mock server") {
    let srv = try MockServer { _ in (200, #"{"choices":[{"message":{"role":"assistant","content":" Jawaban singkat. "}}]}"#) }
    let p = OpenAICompatibleProvider(baseURL: "http://127.0.0.1:\(srv.port)/v1/", model: "big", fastModel: "small", apiKey: "sk-test")
    let out = try p.complete(system: "SYS", user: "Q", fast: true)
    expect(out == "Jawaban singkat.", out)
    expect(srv.lastRequest.hasPrefix("POST /v1/chat/completions"), String(srv.lastRequest.prefix(60)))
    expect(srv.lastRequest.lowercased().contains("authorization: bearer sk-test"), "bearer header")
    expect(srv.lastRequest.contains("\"model\":\"small\"") && srv.lastRequest.contains("\"role\":\"system\""), "fast model + system msg")
    let err = try MockServer { _ in (401, #"{"error":"bad key"}"#) }
    expect((try? OpenAICompatibleProvider(baseURL: "http://127.0.0.1:\(err.port)/v1", model: "m").complete(system: "", user: "", fast: false)) == nil, "HTTP 401 throws")
}

test("OpenAI-compatible streaming (Gemini, Ollama): partial text in order, [DONE] ends, errors throw") {
    let sse = "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n" +
              "data: {\"choices\":[{\"delta\":{\"content\":\"Halo, \"}}]}\n\n" +
              "data: {\"choices\":[{\"delta\":{\"content\":\"apa kabar?\"}}]}\n\ndata: [DONE]\n\n"
    let srv = try MockServer { _ in (200, sse) }
    let p = OpenAICompatibleProvider(baseURL: "http://127.0.0.1:\(srv.port)/v1beta/openai", model: Gemini.defaultModel, apiKey: "g-test")
    var parts: [String] = []
    let out = try p.stream(system: "SYS", user: "Q", fast: true) { parts.append($0) }
    expect(out == "Halo, apa kabar?", out)
    expect(parts == ["Halo, ", "Halo, apa kabar?"], "\(parts)")
    expect(srv.lastRequest.contains("\"stream\":true") && srv.lastRequest.contains("\"model\":\"gemini-flash-latest\""), "stream flag + model")
    let err = try MockServer { _ in (429, #"{"error":{"message":"quota"}}"#) }
    let e = OpenAICompatibleProvider(baseURL: "http://127.0.0.1:\(err.port)/v1", model: "m")
    expect((try? e.stream(system: "", user: "", fast: true) { _ in }) == nil, "HTTP 429 throws (prompter then uses the notes file)")
    let g = AI.baseProvider({ var c = Config(); c.provider = .gemini; c.model = ""; return c }(), forPrompter: false) as? OpenAICompatibleProvider
    expect(g?.baseURL == Gemini.baseURL && g?.model == Gemini.defaultModel, "gemini preset")
    expect(g?.fastModel == Gemini.fastModel && g?.fallbackModels == [Gemini.fastModel], "gemini: lite model for the prompter and as fallback")
    expect(g?.apiKey == "test-gemini-key", "gemini key comes from the test env, not the real Keychain")
    let busy = try MockServer { req in req.contains("\"model\":\"main\"") ? (503, #"[{"error":{"code":503,"message":"high demand"}}]"#) : (200, sse) }
    var fb = OpenAICompatibleProvider(baseURL: "http://127.0.0.1:\(busy.port)/v1", model: "main"); fb.fallbackModels = ["lite"]
    expect((try? fb.stream(system: "", user: "", fast: false) { _ in }) == "Halo, apa kabar?", "503 on the main model → fallback answers (stream)")
    let only = OpenAICompatibleProvider(baseURL: "http://127.0.0.1:\(busy.port)/v1", model: "main")
    do { _ = try only.complete(system: "", user: "", fast: false); expect(false, "should throw") }
    catch { expect("\(error)".contains("HTTP 503: high demand"), "readable error: \(error)") }
}

test("Anthropic provider: headers, body, text parsing, refusal handling (mock server)") {
    let srv = try MockServer { _ in (200, #"{"type":"message","stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Halo "},{"type":"text","text":"Rina."}]}"#) }
    var p = AnthropicProvider(apiKey: "sk-ant-test")
    p.endpoint = "http://127.0.0.1:\(srv.port)/v1/messages"
    let joined = try p.complete(system: "SYS", user: "Q", fast: true); expect(joined == "Halo Rina.", "text blocks joined: \(joined)")
    let r = srv.lastRequest.lowercased()
    expect(r.contains("x-api-key: sk-ant-test") && r.contains("anthropic-version: 2026-10-21"), "auth + version headers")
    expect(r.contains("anthropic-beta: server-side-fallback-2026-07-01") && srv.lastRequest.contains("\"fallbacks\":\"default\""), "fallback on Opus 5.5")
    expect(srv.lastRequest.contains("\"model\":\"claude-opus-5-5\"") && srv.lastRequest.contains("\"effort\":\"low\""), "default model + low effort for prompter")
    expect(!srv.lastRequest.contains("temperature"), "no sampling params (400 on current API)")
    let haiku = try AnthropicProvider(apiKey: "k", model: "claude-haiku-5-5").request(system: "", user: "", fast: false)
    expect(haiku.value(forHTTPHeaderField: "anthropic-beta") == nil && !String(decoding: haiku.httpBody!, as: UTF8.self).contains("fallbacks"), "no fallback for Haiku")
    expect((try? AnthropicProvider.parse(Data(#"{"stop_reason":"refusal","content":[]}"#.utf8))) == nil, "refusal throws")
    expect((try? AnthropicProvider(apiKey: "").complete(system: "", user: "", fast: true)) == nil, "missing key throws")
}

test("Keychain stores, reads and deletes a key; env override wins") {
    // The fake store, so no test touches the real login Keychain.
    let saved = Keychain.fake
    Keychain.fake = [:]
    Keychain.set("test-acct", "secret-1"); expect(Keychain.get("test-acct") == "secret-1", "stored")
    Keychain.set("test-acct", ""); expect(Keychain.get("test-acct") == nil, "deleted")
    Keychain.fake = saved
    // Without the fake, the env override answers before the Keychain is asked.
    setenv("HUSH_ENVTEST_KEY", "from-env", 1); expect(Keychain.get("envtest") == "from-env", "env override")
}

test("Fake Keychain: only with --qa and HUSH_QA_FAKE_KEYCHAIN=1; seeds, sets and deletes in memory") {
    expect(Keychain.fakeStore(qa: false, env: ["HUSH_QA_FAKE_KEYCHAIN": "1"]) == nil, "off without --qa")
    expect(Keychain.fakeStore(qa: true, env: [:]) == nil, "off without the env switch")
    expect(Keychain.fakeStore(qa: true, env: ["HUSH_QA_FAKE_KEYCHAIN": "1"]) == [:], "on, empty")
    expect(Keychain.fakeStore(qa: true, env: ["HUSH_QA_FAKE_KEYCHAIN": "1", "HUSH_QA_FAKE_KEYS": "gemini, anthropic"])
           == ["gemini": "qa-fake-gemini-key", "anthropic": "qa-fake-anthropic-key"], "seeded with dummy values")
    let saved = Keychain.fake; defer { Keychain.fake = saved }
    Keychain.fake = ["gemini": "g"]
    expect(Keychain.get("gemini") == "g", "fake wins over the HUSH_GEMINI_KEY env override")
    expect(Keychain.get("anthropic") == nil, "unseeded account is empty")
    Keychain.set("anthropic", "a"); expect(Keychain.get("anthropic") == "a", "set in memory")
    Keychain.set("anthropic", ""); expect(Keychain.get("anthropic") == nil, "\"\" deletes")
}

// MARK: MCP

test("MCP server: initialize, tools/list, tools/call, errors, notifications") {
    let s = MCPServer()
    func call(_ json: String) -> [String: Any]? {
        guard let d = s.handle(Data(json.utf8)) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }
    let ini = call(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#)
    let res = ini?["result"] as? [String: Any]
    expect(res?["protocolVersion"] as? String == "2025-06-18" && (res?["serverInfo"] as? [String: Any])?["name"] as? String == "hush", "\(String(describing: ini))")
    expect(call(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil, "no reply to notification")
    let tools = ((call(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
    expect(tools == ["list_meetings", "get_transcript", "get_summary", "get_action_items", "search"], "\(String(describing: tools))")
    func text(_ r: [String: Any]?) -> String { (((r?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "" }
    expect(text(call(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_meetings","arguments":{}}}"#)).contains("2026-11-16-000000-demo"), "list")
    expect(text(call(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_transcript","arguments":{"meeting_id":"latest"}}}"#)).contains("What is your timeline"), "transcript")
    expect(text(call(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"search","arguments":{"query":"brand guidelines"}}}"#)).contains("Daniel"), "search")
    expect(text(call(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"get_action_items","arguments":{}}}"#)).contains("Sari"), "action items")
    let trav = call(#"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"get_transcript","arguments":{"meeting_id":"../../../../etc"}}}"#)
    expect((trav?["result"] as? [String: Any])?["isError"] as? Bool == true, "path traversal id rejected")
    let missing = call(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"get_summary","arguments":{"meeting_id":"nope"}}}"#)
    expect((missing?["result"] as? [String: Any])?["isError"] as? Bool == true, "missing meeting → isError")
    expect(((call(#"{"jsonrpc":"2.0","id":8,"method":"bogus"}"#)?["error"] as? [String: Any])?["code"] as? Int) == -32601, "unknown method")
    expect(((call("not json")?["error"] as? [String: Any])?["code"] as? Int) == -32700, "parse error")
}

test("MCP server: a negative limit returns an empty result, no crash") {
    let s = MCPServer()
    func result(_ json: String) -> [String: Any]? {
        guard let d = s.handle(Data(json.utf8)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["result"] as? [String: Any]
    }
    func text(_ r: [String: Any]?) -> String { ((r?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "" }
    let list = result(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_meetings","arguments":{"limit":-1}}}"#)
    expect(list?["isError"] as? Bool == false && text(list).filter { !$0.isWhitespace } == "[]", "\(String(describing: list))")
    let search = result(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"search","arguments":{"query":"brand guidelines","limit":-1}}}"#)
    let hits = (try? JSONSerialization.jsonObject(with: Data(text(search).utf8)) as? [[String: Any]])?.map { ($0["hits"] as? [Any])?.count ?? -1 }
    expect(search?["isError"] as? Bool == false && hits?.isEmpty == false && hits?.allSatisfy { $0 == 0 } == true, text(search))
}

test("Keyterms: word list first, then names from notes, common words skipped, capped") {
    let notes = "Kita meeting dengan Bu Kartika dari Tokobaru. The plan uses Meta Business Suite and Q4 2026 numbers. Saya siap."
    let p = Keyterms.build(vocabulary: "Acme, Lumio\nAcme", notes: notes)
    expect(p.hasPrefix(Keyterms.lead + " Acme, Lumio, "), p)
    for t in ["Bu Kartika", "Tokobaru", "Meta Business Suite", "Q4"] { expect(p.contains(t), "has \(t): \(p)") }
    for t in ["Kita", "The", "Saya"] { expect(!p.contains(t + ","), "skips \(t): \(p)") }
    expect(Keyterms.build(vocabulary: "", notes: "") == "", "empty without input")
    let long = Keyterms.build(vocabulary: (1...200).map { "Name\($0)" }.joined(separator: ","), notes: "")
    expect(long.count <= Keyterms.maxChars + Keyterms.lead.count + 2, "capped: \(long.count)")
}

test("Speech regions without the speaker engine: two bursts with a long pause become two turns") {
    var s = [Float](repeating: 0.0005, count: 16000 * 6)
    for i in 16000..<32000 { s[i] = 0.1 * sin(Float(i) * 0.05) }          // 1.0-2.0 s
    for i in 64000..<80000 { s[i] = 0.1 * sin(Float(i) * 0.05) }          // 4.0-5.0 s
    let r = Pipeline.speechRegions(s)
    expect(r.count == 2, "\(r)")
    expect(abs((r.first?.start ?? 0) - 1.0) < 0.15 && abs((r.last?.end ?? 0) - 5.0) < 0.15, "\(r)")
    expect(Pipeline.speechRegions([Float](repeating: 0, count: 16000)).isEmpty, "silence → none")
}

test("Live partials: a partial updates in place, the final replaces it, late partials and empty finals") {
    let a = LiveLine.phraseKey("them", 0), b = LiveLine.phraseKey("them", 4.2)
    var lines: [LiveLine] = [], done: Set<String> = []
    LiveLine.merge(LiveLine(t: 0, who: "them", text: "halo", isPartial: true, phrases: [a]), into: &lines, finalized: &done)
    let rowID = lines.first?.id
    LiveLine.merge(LiveLine(t: 0, who: "them", text: "halo daniel", isPartial: true, phrases: [a]), into: &lines, finalized: &done)
    LiveLine.merge(LiveLine(t: 4.2, who: "them", text: "thanks", isPartial: true, phrases: [b]), into: &lines, finalized: &done)
    expect(lines.map(\.text) == ["halo daniel", "thanks"] && lines.first?.id == rowID, "\(lines.map(\.text))")
    LiveLine.merge(LiveLine(t: 0, who: "them", text: "Halo Daniel, terima kasih.", phrases: [a]), into: &lines, finalized: &done)
    expect(lines.map(\.text) == ["Halo Daniel, terima kasih.", "thanks"] && !lines[0].isPartial && lines[0].id == rowID, "final in place: \(lines.map(\.text))")
    expect(!LiveLine.merge(LiveLine(t: 0, who: "them", text: "halo dan", isPartial: true, phrases: [a]), into: &lines, finalized: &done), "late partial refused")
    LiveLine.merge(LiveLine(t: 4.2, who: "them", text: "", phrases: [b]), into: &lines, finalized: &done)
    expect(lines.map(\.text) == ["Halo Daniel, terima kasih."], "empty final removes its partial: \(lines.map(\.text))")
}

test("Live partials: one partial per second of a growing phrase, skipped while the queue is busy, then the final") {
    let live = LiveASR(partials: true)
    live.transcribe = { audio, _ in usleep(300_000); return TranscriptPiece(text: "words \(audio.count)", language: "en", noSpeech: 0, avgLogprob: 0) }
    var got: [LiveLine] = []; let lock = NSLock(), finalSeen = DispatchSemaphore(value: 0)
    live.onLine = { l in lock.lock(); got.append(l); lock.unlock(); if !l.isPartial { finalSeen.signal() } }
    let audio = sine(3, amp: 0.3) + [Float](repeating: 0, count: 8000)     // 3 s of sound, then a 0.5 s pause cuts the phrase
    var ch = Chunker(), i = 0
    while i < audio.count { let j = min(audio.count, i + 1600); let done = ch.push(Array(audio[i..<j])); live.feed(who: "them", finished: done, chunker: ch); i = j }
    expect(finalSeen.wait(timeout: .now() + 5) == .success, "final arrives")
    lock.lock(); let lines = got; lock.unlock()
    // Fed faster than real time: the 1 s partial runs, the 2 s and 3 s ones find the queue busy and are skipped.
    expect(lines.map(\.isPartial) == [true, false], "\(lines.map { ($0.isPartial, $0.text) })")
    expect(lines.first?.phrases == lines.last?.phrases && lines.last?.phrases == [LiveLine.phraseKey("them", 0)], "same phrase key")
    expect(live.summary.hasPrefix("partials sent=1 skipped=2"), live.summary)
}

test("Live partials: the language is locked only from 3 s of audio") {
    let live = LiveASR(partials: true)
    var asked: [String] = []; let lock = NSLock(), finalSeen = DispatchSemaphore(value: 0)
    live.transcribe = { audio, p in
        lock.lock(); if case .partial(let l) = p { asked.append(l ?? "auto") } else { asked.append("final") }; lock.unlock()
        usleep(10_000); return TranscriptPiece(text: "kata", language: "id", noSpeech: 0, avgLogprob: 0)
    }
    live.onLine = { if !$0.isPartial { finalSeen.signal() } }
    let audio = sine(4.5, amp: 0.3) + [Float](repeating: 0, count: 8000)
    var ch = Chunker(), i = 0
    while i < audio.count {
        let j = min(audio.count, i + 1600); let done = ch.push(Array(audio[i..<j])); live.feed(who: "them", finished: done, chunker: ch); i = j
        usleep(5_000)   // 50 ms per second of audio: each partial ends before the next tick
    }
    expect(finalSeen.wait(timeout: .now() + 5) == .success, "final arrives")
    lock.lock(); let got = asked; lock.unlock()
    expect(got == ["auto", "auto", "auto", "id", "final"], "\(got)")
}

test("Live partials cap: none while the prompter answers, none for the rest of a phrase after a slow one") {
    func run(_ setup: (LiveASR) -> Void) -> (partials: Int, summary: String) {
        let live = LiveASR(partials: true)
        live.transcribe = { _, p in usleep(p == .final ? 1_000 : 30_000); return TranscriptPiece(text: "kata", language: "id", noSpeech: 0, avgLogprob: 0) }
        var n = 0; let lock = NSLock(), finalSeen = DispatchSemaphore(value: 0)
        live.onLine = { l in if l.isPartial { lock.lock(); n += 1; lock.unlock() } else { finalSeen.signal() } }
        setup(live)
        let audio = sine(4.5, amp: 0.3) + [Float](repeating: 0, count: 8000)
        var ch = Chunker(), i = 0
        while i < audio.count {
            let j = min(audio.count, i + 1600); let done = ch.push(Array(audio[i..<j])); live.feed(who: "them", finished: done, chunker: ch); i = j
            usleep(8_000)   // 80 ms per second of audio: each 30 ms partial ends before the next tick
        }
        _ = finalSeen.wait(timeout: .now() + 5)
        lock.lock(); defer { lock.unlock() }; return (n, live.summary)
    }
    let free = run { _ in }
    expect(free.partials == 4, "no cap: one partial per second (\(free.summary))")
    let held = run { $0.holdPartials = true }
    expect(held.partials == 0 && held.summary.contains("held=4"), "held: \(held.summary)")
    let slow = run { $0.slowPartialMs = 10 }
    expect(slow.partials == 1 && slow.summary.contains("slow=3"), "slow: \(slow.summary)")
}

test("Live partials setting: on by default, kept when off; QA values ignored without --qa") {
    let d = try! JSONDecoder().decode(Config.self, from: Data("{}".utf8))
    let off = try! JSONDecoder().decode(Config.self, from: Data(#"{"livePartials":false}"#.utf8))
    expect(d.livePartials && !off.livePartials, "default \(d.livePartials), off \(off.livePartials)")
    setenv("HUSH_LIVE_PARTIALS", "0", 1); defer { unsetenv("HUSH_LIVE_PARTIALS") }
    expect(!QA.on && QA.env("HUSH_LIVE_PARTIALS") == nil, "QA.env must be nil without --qa")
}

test("Live window labels: Calendar names replace You and Them; subtitle names the notes language") {
    let cal = ["Rina Wijaya", "Daniel Hart"]
    expect(LiveLabels.speaker("me", userName: "", attendees: cal) == "You", "me without a name")
    expect(LiveLabels.speaker("me", userName: "Rina Wijaya", attendees: cal) == "Rina", "me: first name")
    expect(LiveLabels.speaker("them", userName: "Rina", attendees: cal) == "Daniel", "them: the one other attendee")
    expect(LiveLabels.speaker("them", userName: "", attendees: cal) == "Them", "two others: no guess")
    expect(LiveLabels.speaker("them", userName: "", attendees: []) == "Them", "no calendar")
    expect(LiveLabels.speaker("room", userName: "Rina", attendees: ["Daniel"]) == "Room", "room stays Room")
    expect(LiveLabels.people(["Rina", "Ayu Lestari", "Bimo"]) == "Rina, Ayu, Bimo", "three names")
    expect(LiveLabels.notesLanguage("en", transcription: "id") == "English", "setting wins")
    expect(LiveLabels.notesLanguage("follow", transcription: "id") == "Indonesian", "follow: transcription language")
    expect(LiveLabels.notesLanguage("follow", transcription: "auto") == "the meeting's language", "follow + auto")
    let s = LiveLabels.subtitle(call: true, attendees: ["Daniel Hart"], userName: "Rina", language: "Indonesian")
    expect(s == "Rina and Daniel · notes in Indonesian · stay on this Mac", "user's name goes first: \(s)")
    let twice = LiveLabels.subtitle(call: true, attendees: cal, userName: "Rina", language: "Indonesian")
    expect(twice == s, "user already in the list: \(twice)")
    let r = LiveLabels.subtitle(call: false, attendees: [], userName: "Rina", language: "English")
    expect(r == "Everyone in the room · notes in English", r)
    // Names when recording starts with the window open: the span around now finds the event that just began.
    let day = Calendar.current.startOfDay(for: Date())
    let span = LiveLabels.calendarSpan(now: day.addingTimeInterval(10 * 3600 + 5))
    expect(CalendarService.bestOverlap(CalendarService.fakeEvents(now: day), start: span.from, end: span.to)?.title == "Campaign kickoff", "just started")
}

// MARK: settings: notes language, calendar, delete confirmation

test("Notes language: each setting changes the summary, catch-up and prompter prompts; old files follow the meeting") {
    let d = try! JSONDecoder().decode(Config.self, from: Data("{}".utf8))
    expect(d.notesLanguage == "follow" && !d.calendarNames, "defaults: \(d.notesLanguage), calendar \(d.calendarNames)")
    for (setting, want) in [("id", "Write everything in Indonesian."), ("en", "Write everything in English.")] {
        let r = NotesLanguage.rule(setting, spoken: ["id", "en", "en"])
        expect(r == want, "\(setting): \(r)")
        for p in [Summarizer.system(language: r), LiveHelp.catchUpSystem(language: r), LiveHelp.askSystem(language: r), Answerer.system(userName: "Ainur", language: r)] {
            expect(p.contains(want), "\(setting) missing in prompt")
        }
    }
    expect(NotesLanguage.rule("follow", spoken: ["id", "en", "id"]).contains("Indonesian, the language spoken most"), "follow picks the most spoken")
    expect(NotesLanguage.rule("follow").contains("spoken most in the transcript"), "follow without languages leaves it to the transcript")
}

test("Calendar: the fake needs --qa; the event that overlaps the recording most gives the attendees") {
    expect(!CalendarService.fakeOn(qa: false, env: ["HUSH_QA_FAKE_CALENDAR": "1"]) && CalendarService.fakeOn(qa: true, env: ["HUSH_QA_FAKE_CALENDAR": "1"]), "fake switch")
    let ev = CalendarService.fakeEvents(now: Date())
    let kickoff = ev[0], day = Calendar.current.startOfDay(for: Date())
    expect(CalendarService.bestOverlap(ev, start: kickoff.start.addingTimeInterval(600), end: kickoff.end.addingTimeInterval(900))?.title == "Campaign kickoff", "overlap")
    expect(CalendarService.bestOverlap(ev, start: day.addingTimeInterval(3600), end: day.addingTimeInterval(7200)) == nil, "no overlap at 1-2 am")
    expect(CalendarService(fake: true).upcoming(now: day).count == 3, "today and tomorrow")
}

test("Delete meeting asks first: only the \"Delete meeting\" button deletes; Cancel is the default") {
    expect(DeleteConfirm.buttons.first == "Cancel", "Cancel first (the default)")
    expect(!DeleteConfirm.shouldDelete(clicked: 0), "Cancel keeps it")
    expect(DeleteConfirm.shouldDelete(clicked: 1), "Delete meeting deletes")
    expect(!DeleteConfirm.shouldDelete(clicked: 2) && !DeleteConfirm.shouldDelete(clicked: -1000), "anything else keeps it")
    expect(DeleteConfirm.message(title: "Campaign kickoff") == "Delete “Campaign kickoff”?", "title")
    var m = sampleMeeting(); m.status = .ready
    expect(DeleteConfirm.allowed(m, busy: false), "a finished meeting can be deleted")
    expect(!DeleteConfirm.allowed(m, busy: true), "not while its notes are made")
    m.status = .recording; expect(!DeleteConfirm.allowed(m, busy: false), "not while it records")
}

test("Quit asks first when it would stop a recording, lose typed notes, or stop notes being made") {
    expect(QuitConfirm.text(recording: false, writingNotes: false, typedNotes: "") == nil, "nothing to lose: quit")
    expect(QuitConfirm.text(recording: false, writingNotes: false, typedNotes: "  \n") == nil, "blank notes are nothing")
    expect(QuitConfirm.text(recording: false, writingNotes: false, typedNotes: "Ask Daniel")?.title == "You have notes for your next meeting.", "typed notes before Start")
    expect(QuitConfirm.text(recording: false, writingNotes: true, typedNotes: "Ask Daniel")?.title == "You have notes for your next meeting.", "typed notes win: they are the only thing lost")
    expect(QuitConfirm.text(recording: true, writingNotes: true, typedNotes: "Ask Daniel")?.title == "Hush is recording a meeting.", "recording first (stopping saves its notes)")
    expect(QuitConfirm.text(recording: false, writingNotes: true, typedNotes: "")?.title == "Hush is still writing your notes.", "notes being made")
    expect(QuitConfirm.buttons == ["Keep Hush open", "Quit"], "buttons")
}

test("Error notes: engine missing offers the download; AI sign-in failure names the provider") {
    let e = ErrorNote.notesFailed(HushError.missing("whisper-server"), title: "Kickoff", meetingID: "m1")
    expect(e.action == .finishDownload(meetingID: "m1") && e.details == "Missing: whisper-server", "missing engine")
    expect(ErrorNote.notesFailed(HushError.engine("x"), title: "Kickoff", meetingID: "m1").action == .transcribeAgain("m1"), "other failure")
    let s = ErrorNote.summaryFailed(provider: .claudeCLI, raw: "claude exit 1: Not logged in", meetingID: "m1")
    expect(s.body.hasPrefix("Claude Code is not signed in.") && s.action == .summarizeAgain("m1"), s.body)
    let codex = ErrorNote.summaryFailed(provider: .codexCLI, raw: "codex exit 1: stream error: timeout. If it says you are not logged in, run: codex login", meetingID: "m1")
    expect(codex.body.hasPrefix("ChatGPT did not answer."), "codex hint must not read as sign-in: \(codex.body)")
    expect(ErrorNote.summaryFailed(provider: .openAICompatible, raw: "timeout", meetingID: "m1").body.hasPrefix("The AI did not answer."), "Ollama card name is not a name")
    expect(ErrorNote.Action.summarizeAgain("m").label == "Write the summary again" && ErrorNote.Action.transcribeAgain("m").label == "Make the transcript again", "same retry labels as the meeting page")
    var sum = MeetingSummary(summary: "", decisions: [], actionItems: [], openQuestions: [], provider: "local rules (AI failed: boom)")
    expect(Summarizer.aiFailure(sum) == "boom", "aiFailure \(Summarizer.aiFailure(sum) ?? "nil")")
    sum.provider = "claude-cli"; expect(Summarizer.aiFailure(sum) == nil, "AI worked")
}

test("Menu bar: notes progress card and short AI names") {
    let busy = ["old": "Summarizing…", "new": "Transcribing 2/5 (53%)"]
    expect(NotesProgress.pick(busy: busy, order: ["new", "old"]) == NotesProgress(id: "new", step: "Writing the transcript", percent: 53), "newest busy first")
    expect(NotesProgress.pick(busy: busy, order: ["old", "new"]) == NotesProgress(id: "old", step: "Writing the summary", percent: nil), "summary step has no percent")
    expect(NotesProgress.pick(busy: ["x": "Starting…"], order: []) == NotesProgress(id: "x", step: "Starting", percent: nil), "a meeting not yet in the list still shows")
    expect(NotesProgress.pick(busy: ["x": "Finding speakers (5%)"], order: ["x"])?.step == "Finding speakers", "other steps keep their words")
    expect(NotesProgress.pick(busy: [:], order: ["a"]) == nil, "nothing busy, no card")
    expect(ProviderKind.claudeCLI.shortName == "Claude Code" && ProviderKind.gemini.shortName == "Google Gemini" && ProviderKind.none.shortName == nil, "short names")
    expect(ProviderKind.codexCLI.shortName == "ChatGPT", "a ChatGPT user never reads Codex")
    expect(ProviderKind.openAICompatible.menuName(baseURL: "http://127.0.0.1:11434/v1") == "Only on this Mac", "Ollama on this Mac")
    expect(ProviderKind.openAICompatible.menuName(baseURL: "https://openrouter.ai/api/v1") == "OpenAI-compatible server", "a remote server is never called on this Mac")
    expect(ProviderKind.codexCLI.menuName(baseURL: "https://openrouter.ai/api/v1") == "ChatGPT" && ProviderKind.none.menuName(baseURL: "") == nil, "other kinds keep their name")
    for k in ProviderKind.allCases where k != .none { expect(AIChoiceText.name(k).hasPrefix(k.shortName ?? "?"), "menu name is the card name: \(k)") }
}

test("Library: open tasks, home line, people and search line") {
    var a = sampleMeeting(); a.id = "a"; a.title = "Newer"
    a.summary = MeetingSummary(summary: "Budget agreed.", decisions: [], actionItems: [ActionItem(owner: "Rina", task: "Kirim akses brand kit", done: false),
        ActionItem(task: "Done one", done: true), ActionItem(owner: "Sari", task: "Tiga draft konten")], openQuestions: [], provider: "rules")
    var b = sampleMeeting(); b.id = "b"; b.summary = MeetingSummary(summary: "", decisions: [], actionItems: [ActionItem(task: "Brand guide")], openQuestions: [], provider: "rules")
    let open = LibraryText.openTasks([a, b])
    expect(open.map(\.item.task) == ["Kirim akses brand kit", "Tiga draft konten", "Brand guide"], "ticked tasks drop out, newest meeting first")
    expect(open[1].index == 2 && open[1].meetingID == "a" && open[2].meetingTitle == "Demo kickoff", "keeps where each task lives")
    var t = a
    expect(t.setTask(index: 2, task: "Tiga draft konten", done: true) && t.summary?.actionItems[2].done == true, "tick: same text at that place")
    expect(!t.setTask(index: 0, task: "Tiga draft konten", done: true) && t.summary?.actionItems[0].done == false, "tick: another task there now, nothing written")
    expect(!t.setTask(index: 9, task: "Tiga draft konten", done: true), "tick: the task is gone")
    expect(LibraryText.homeSubline(meetingsLeft: 2, openTasks: 5, hasNotes: true) == "2 meetings left today · 5 open tasks", "full line")
    expect(LibraryText.homeSubline(meetingsLeft: 1, openTasks: 0, hasNotes: false) == "1 meeting left today · no notes yet", "first day")
    expect(LibraryText.homeSubline(meetingsLeft: nil, openTasks: 1, hasNotes: true) == "1 open task", "calendar off")
    expect(LibraryText.homeSubline(meetingsLeft: 0, openTasks: 0, hasNotes: true) == "No more meetings today · no open tasks", "quiet day")
    expect(LibraryText.people(a) == "Daniel", "named speakers")
    var c = a; c.speakerNames = [:]; expect(LibraryText.people(c) == "2 speakers", "no names: a count")
    c.segments = []; expect(LibraryText.people(c) == "", "no transcript yet: nothing")
    let hit = LibraryText.searchLine(a, query: "PROPOSAL revisi", around: 8)
    expect(hit?.who == "Speaker 1" && hit?.text == "…kirim proposal revisi paling…", "transcript line: \(String(describing: hit))")
    expect(LibraryText.searchLine(a, query: "draft konten")?.who == "Speaker 1", "transcript wins over tasks")
    expect(LibraryText.searchLine(a, query: "akses brand")?.who == "Rina", "task line names its owner")
    expect(LibraryText.searchLine(a, query: "Newer") == nil, "title only: no line")
    expect(LibraryText.stepLine(NotesProgress(id: "x", step: "Finding speakers in call audio", percent: 5)) == "Finding who spoke · 5%", "plain step words")
    expect(LibraryText.stepLine(NotesProgress(id: "x", step: "Writing the summary", percent: nil)) == "Writing the summary…", "no percent")
}

test("AI choice names: Settings uses the first-run names; the caption names the company") {
    expect(AIChoiceText.name(.codexCLI) == "ChatGPT, free account" && AIChoiceText.name(.openAICompatible) == "Only on this Mac", "card names")
    let c = AIChoiceText.caption(.codexCLI, local: false)
    expect(c.hasPrefix("Only text you summarize or ask about goes to ChatGPT."), c)
    expect(AIChoiceText.caption(.openAICompatible, local: true).contains("goes to Ollama on this Mac."), "Ollama")
    expect(AIChoiceText.caption(.openAICompatible, local: false).contains("goes to the server you set."), "remote server")
    expect(AIChoiceText.caption(.none, local: false).hasPrefix("Summaries use local rules."), "no AI")
}

test("First run: check cards, speech files, hidden check, AI test words, Ollama pull") {
    let idle = FirstRunChecks(mic: .allowed)
    expect(idle.callCard.actions == [.test] && idle.micCard.mark == .ok && !idle.ready, "idle: Test button, mic allowed")
    expect(FirstRunChecks(mic: .allowed, running: true, secondsLeft: 7).callCard == CheckCard(mark: .listening, detail: "Listening… 7 s left. Keep the video playing."), "running")
    let ready = FirstRunChecks(mic: .allowed, done: true, heardMic: true, heardCall: true)
    expect(ready.ready && ready.callCard.actions == [.testAgainLink], "both heard")
    let noCall = FirstRunChecks(mic: .allowed, done: true, heardMic: true)
    expect(!noCall.ready && noCall.callCard.actions == [.openAudioPrivacy, .testAgain] && noCall.micCard.mark == .ok, "heard you, not the call")
    let noMic = FirstRunChecks(mic: .allowed, done: true, heardCall: true)
    expect(noMic.micCard.actions == [.openSound, .testAgain] && noMic.callCard.mark == .ok && noMic.callCard.actions.isEmpty, "heard the call, not you: one Test again")
    expect(FirstRunChecks(mic: .allowed, done: true).callCard.actions == [.testAgain], "heard nothing")
    expect(FirstRunChecks(mic: .off, done: true, heardMic: true, heardCall: true).micCard.actions == [.openMicPrivacy]
           && !FirstRunChecks(mic: .off, done: true, heardMic: true, heardCall: true).ready, "mic off wins, not ready")
    expect(!FirstRunChecks(mic: .allowed, error: "boom").callCard.detail.contains("✓"), "no check characters in sentences")

    expect(SpeechFiles.percent("######################                    41.2%") == 41, "curl percent")
    expect(SpeechFiles.percent("  get  ggml-large-v3-turbo.bin") == nil, "no percent between files")
    expect(SpeechFiles.line(ready: false, downloading: true, log: "### 41.2%").text == "Speech files downloading in the background · 41%", "downloading line")
    expect(SpeechFiles.line(ready: false, downloading: false, log: "Download failed. Check the internet connection and try again.") == .failed, "failed")
    expect(SpeechFiles.line(ready: true, downloading: false, log: "") == .ready, "ready")

    expect(HiddenCheckText.words("hidden|21 Dec 2026", today: "21 Dec 2026")?.text.hasPrefix("Checked on this Mac today.") == true, "today")
    expect(HiddenCheckText.words("hidden|15 Dec 2026", today: "21 Dec 2026")?.text.hasPrefix("Checked on this Mac on 15 Dec 2026.") == true, "other day")
    expect(HiddenCheckText.words("visible|15 Dec 2026", today: "x")?.hidden == false && HiddenCheckText.words("", today: "x") == nil, "visible, never")

    // prompter: screen-share check states, who asked, answers without an AI
    expect(ShareCheck.state(saved: "", running: false, notSure: false, needsPermission: false) == .never, "check: never")
    expect(ShareCheck.state(saved: "hidden|15 Dec 2026", running: true, notSure: false, needsPermission: true) == .checking, "check: running wins")
    expect(ShareCheck.state(saved: "hidden|15 Dec 2026", running: false, notSure: false, needsPermission: true) == .needsPermission, "check: permission")
    expect(ShareCheck.state(saved: "hidden|15 Dec 2026", running: false, notSure: true, needsPermission: false).chip == "Not sure", "check: not sure is not saved")
    expect(ShareCheck.state(saved: "hidden|15 Dec 2026", running: false, notSure: false, needsPermission: false).chip == "Hidden · 15 Dec", "check: dated chip")
    expect(ShareCheck.state(saved: "visible|15 Dec 2026", running: false, notSure: false, needsPermission: false).menuLine.link == "Check again", "check: visible menu link")
    expect(ShareCheck.checking.action == nil && ShareCheck.never.action == "Check now", "check: actions")
    expect(Asker.name(["Daniel Hart"], me: "") == "Daniel" && Asker.name(["Rina Wijaya", "Daniel Hart"], me: "") == nil && Asker.name([], me: "") == nil, "asker: name only with one guest")
    expect(Asker.name(["Rina Wijaya", "Daniel Hart"], me: "Rina Wijaya") == "Daniel" && Asker.name(["Rina Wijaya"], me: "Rina") == nil, "asker: never you")
    expect(Asker.people(["Rina Wijaya", "daniel@x.com"], me: "") == "Rina, daniel" && Asker.people(["Rina Wijaya", "Daniel Hart"], me: "Rina") == "Daniel", "asker: first names, without you")
    expect(Asker.pill(["Daniel Hart"], me: "") == "Daniel asked" && Asker.pill([], me: "") == "Question caught", "menu question card tag")
    expect(ShareCheck.state(saved: "hidden|15 Dec 2026", running: false, notSure: false, needsPermission: false).menuLine.text == "Hidden from screen sharing · checked 15 Dec", "one wording for the hidden check")
    expect(PrompterFallback.text(aiFailed: false, hasFile: false, match: nil).needsFile, "no AI, no file: button")
    expect(PrompterFallback.text(aiFailed: true, hasFile: true, match: "Rp15 juta").status == "AI did not answer · from your notes", "AI failed: plain status")
    expect(!PrompterFallback.text(aiFailed: true, hasFile: true, match: nil).status.contains("("), "AI failed: no raw error")
    expect(PrompterFallback.text(aiFailed: false, hasFile: true, match: nil) == ("Nothing in your notes matches this question.", "Notes mode", false), "no match")

    expect(AITestResult.works("Gemini", seconds: 1.42) == .works("It works. Gemini answered in 1.4 s."), "works text")
    expect(AITestResult.failed("Gemini", error: "AI provider error: HTTP 400: API key not valid. Please pass a valid API key.").text
           == "It didn’t work: the key was refused. Check it in AI Studio and paste it again.", "Gemini key refused")
    expect(AITestResult.failed("ChatGPT", error: "AI provider error: codex exit 1: Error: not logged in. If it says you are not logged in, run: codex login").text?.contains("not signed in") == true, "Codex sign-in")
    expect(AITestResult.failed("ChatGPT", error: "AI provider error: codex exit 1: stream error: timed out. If it says you are not logged in, run: codex login").text?.contains("not signed in") == false,
           "Codex: the fixed sign-in hint alone does not mean signed out")
    expect(AITestResult.failed("Ollama", error: "HTTP 404: model not found").text?.contains("step 3") == true, "Ollama model missing")
    expect(AITestResult.failed("Gemini", error: "weird").text?.contains("weird") == false && !AITestResult.failed("Gemini", error: "x").passed, "no raw error")

    expect(PullProgress.parse("pulling 5ee4f07cdb9b:  38% ▕███████          ▏ 722 MB/1.9 GB   25 MB/s     1m12s")
           == PullProgress(fraction: 0.38, text: "Downloading · 722 MB of 1.9 GB · about 1 min left"), "pull line")
    expect(PullProgress.parse("pulling 5ee4f07cdb9b:  97% ▕██████████████▏ 1.8 GB/1.9 GB   25 MB/s     4s")?.text.hasSuffix("less than a minute left") == true, "seconds left")
    expect(PullProgress.parse("pulling manifest")?.fraction == nil && PullProgress.parse("gibberish") == nil, "steps without a number")
}

print("\n\(passed) passed, \(failed.count) failed")
for f in failed { print("  ✗ \(f)") }
try? FileManager.default.removeItem(at: home)
exit(failed.isEmpty ? 0 : 1)
