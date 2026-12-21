import Foundation

/// One live line shown while recording.
/// A partial is rough text for a phrase that is still being spoken; the final text for that phrase replaces it.
public struct LiveLine: Identifiable, Equatable {
    public var id = UUID()
    public var t: Double
    public var who: String   // "me", "them", or "room" (in-room mode: one mic, everyone)
    public var text: String
    public var question: String? = nil
    public var heardAt = Date()
    public var isPartial = false
    /// The phrases this line is for (`phraseKey`): one for a partial; one or more for a final (joined chunks).
    public var phrases: [String] = []
    /// Audio time where the (last) phrase ends; QA logs only.
    public var end: Double = 0

    public init(t: Double, who: String, text: String, isPartial: Bool = false, phrases: [String] = [], end: Double = 0) {
        self.t = t; self.who = who; self.text = text; self.isPartial = isPartial; self.phrases = phrases; self.end = end
    }

    public static func phraseKey(_ who: String, _ t: Double) -> String { who + "@" + String(format: "%.2f", t) }

    /// Puts a live result into `lines`. A partial replaces the partial of its phrase, else it is appended.
    /// A final replaces the partials of all its phrases at the first one's place (same row id, so the row updates
    /// in place); a final with empty text only removes them. Returns false for a partial that came after its final.
    @discardableResult
    public static func merge(_ line: LiveLine, into lines: inout [LiveLine], finalized: inout Set<String>) -> Bool {
        if line.isPartial, line.phrases.contains(where: finalized.contains) { return false }
        if !line.isPartial { finalized.formUnion(line.phrases) }
        let keys = Set(line.phrases)
        let hits = lines.indices.filter { lines[$0].isPartial && !keys.isDisjoint(with: lines[$0].phrases) }
        guard let first = hits.first else {
            if !line.text.isEmpty { lines.append(line) }
            return true
        }
        var l = line; l.id = lines[first].id
        for i in hits.reversed() { lines.remove(at: i) }
        if !l.text.isEmpty { lines.insert(l, at: first) }
        return true
    }
}

/// Live speech-to-text scheduling, shared by recording and `--simulate`.
/// One ASR call at a time. Call audio ("them") goes first: that is where questions come from.
/// When behind, waiting chunks of the same channel are joined into one call instead of dropped.
/// Mic chunks are context only: kept to the newest 3 and skipped when quiet.
/// Partials (spike #7): after each new second of a still-growing phrase, that phrase is sent too,
/// but only when the queue is idle; otherwise that partial is skipped. Once a phrase has 3 s of audio its language
/// is locked for its later partials (detection is a second pass). No short encoder window (audio_ctx): whisper-server
/// keeps state from such a request that changes later finals (spike #7).
/// Cap: no partials while `holdPartials` is set (a prompter answer is being written: it shares the GPU), and none
/// for the rest of a phrase once one of its partials took longer than `slowPartialMs`.
public final class LiveASR {
    public var onLine: ((LiveLine) -> Void)?
    public let partials: Bool
    public enum Pass: Equatable { case final, partial(language: String?) }
    /// One whisper call; replaceable in tests.
    public var transcribe: ([Float], Pass) throws -> TranscriptPiece = { audio, pass in
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("hush-live-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: f) }
        try WAV.write(audio[...], to: f)
        let c = Config.load()
        var language = c.language
        if case .partial(let locked?) = pass, language == "auto" { language = locked }
        return try Transcriber.transcribe(f, language: language, config: c, live: true, partial: pass != .final)
    }

    private let q = DispatchQueue(label: "hush.live-sched")
    private let asrQ = DispatchQueue(label: "hush.live-asr")
    private var waiting: [(t: Double, who: String, samples: [Float])] = []
    private var asrBusy = false
    private var talking: Set<String> = []          // channels with a phrase in progress (on q)
    private let lock = NSLock()
    private var sentLen: [String: (key: String, n: Int)] = [:]   // per channel: samples of the phrase at the last partial tick
    private var partialMs: [Double] = [], finalMs: [Double] = []
    private var sent = 0, skipped = 0
    private var phraseLang: [String: (key: String, lang: String)] = [:]   // per channel, on asrQ
    private var slowPhrase: Set<String> = []        // phrases whose partials are off (one was too slow), on q
    private var held = false, heldSkips = 0, slowSkips = 0
    /// Set while the prompter writes an answer.
    public var holdPartials: Bool {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
    /// A partial slower than this turns partials off for the rest of its phrase.
    public var slowPartialMs: Double = 1500

    /// `partials`: the user's setting (`Config.livePartials`); with `--qa`, HUSH_LIVE_PARTIALS=0/1 overrides it.
    public init(partials: Bool = QA.env("HUSH_LIVE_PARTIALS").map { $0 != "0" } ?? Config.load().livePartials) { self.partials = partials }

    static func gate(_ who: String) -> Float { who != "them" ? 0.015 : 0.006 }   // the mic hears room noise; be stricter

    /// Call after each `Chunker.push` with what it returned and the chunker itself (its growing `buf`).
    public func feed(who: String, finished: [(Double, [Float])], chunker c: Chunker) {
        var snap: (t: Double, samples: [Float])?
        if partials {
            let key = LiveLine.phraseKey(who, c.consumed), n = c.buf.count
            lock.lock()
            if sentLen[who]?.key != key { sentLen[who] = (key, 0) }
            if n >= 16000, n - sentLen[who]!.n >= 16000 { sentLen[who]!.n = n; snap = (c.consumed, c.buf) }
            lock.unlock()
        }
        if finished.isEmpty && snap == nil { return }
        q.async { [self] in
            for (t, chunk) in finished { add(chunk, at: t, who: who) }
            if let s = snap { partial(s.samples, at: s.t, who: who) }
            pump()
        }
    }

    /// "partials sent=… skipped=… · partial decode median … ms · final decode median … ms" (QA).
    public var summary: String {
        q.sync {
            func med(_ a: [Double]) -> Int { a.isEmpty ? 0 : Int(a.sorted()[a.count / 2]) }
            return "partials sent=\(sent) skipped=\(skipped) held=\(heldSkips) slow=\(slowSkips) partialMs.median=\(med(partialMs)) partialMs.max=\(Int(partialMs.max() ?? 0))"
                + " finals=\(finalMs.count) finalMs.median=\(med(finalMs)) finalMs.max=\(Int(finalMs.max() ?? 0))"
        }
    }

    /// On q.
    private func add(_ chunk: [Float], at t: Double, who: String) {
        talking.remove(who)
        guard WAV.rms(chunk[...]) > Self.gate(who) else { drop([LiveLine.phraseKey(who, t)], who: who, t: t); return }
        waiting.append((t, who, chunk))
        let mine = waiting.filter { $0.who != "them" }
        if mine.count > 3, let oldest = waiting.firstIndex(where: { $0.who != "them" }) {
            let o = waiting.remove(at: oldest)
            drop([LiveLine.phraseKey(o.who, o.t)], who: o.who, t: o.t)
            Log.write("live ASR busy: skipped an old mic chunk")
        }
    }

    /// A chunk that gets no text: its rough line (if any) goes away.
    private func drop(_ keys: [String], who: String, t: Double) {
        guard partials else { return }
        onLine?(LiveLine(t: t, who: who, text: "", phrases: keys))
    }

    /// On q. A partial only when nothing is running or waiting, and call audio before the mic.
    private func partial(_ samples: [Float], at t: Double, who: String) {
        guard WAV.rms(samples[...]) > Self.gate(who) else { return }
        talking.insert(who)
        let key = LiveLine.phraseKey(who, t), end = t + Double(samples.count) / 16000
        guard !holdPartials else { heldSkips += 1; return }
        guard !slowPhrase.contains(key) else { slowSkips += 1; return }
        guard !asrBusy, waiting.isEmpty, who == "them" || !talking.contains("them") else { skipped += 1; return }
        sent += 1; asrBusy = true
        asrQ.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            let lang = self.phraseLang[who].flatMap { $0.key == key ? $0.lang : nil }
            let p = try? self.transcribe(samples, .partial(language: lang))
            // Lock the phrase's language only from 3 s of audio: a guess on 1-2 s is often wrong, and a wrong
            // language makes whisper translate (and run slow) for the rest of the phrase.
            if lang == nil, samples.count >= 3 * 16000, let l = p?.language { self.phraseLang[who] = (key, l) }
            let ms = Date().timeIntervalSince(t0) * 1000
            if let p, Self.usable(p, duration: Double(samples.count) / 16000) {
                self.onLine?(LiveLine(t: t, who: who, text: p.text, isPartial: true, phrases: [key], end: end))
            }
            self.q.async {
                self.partialMs.append(ms); self.asrBusy = false
                if ms > self.slowPartialMs { self.slowPhrase.insert(key); Log.write(String(format: "live partial took %.0f ms: no more partials for %@", ms, key)) }
                self.pump()
            }
        }
    }

    static func usable(_ p: TranscriptPiece, duration: Double) -> Bool {
        !p.text.isEmpty && p.noSpeech < 0.8 && !Transcriber.isLikelyHallucination(p.text, duration: duration) && !Transcriber.isRepetitive(p.text)
    }

    /// On q.
    private func pump() {
        guard !asrBusy, !waiting.isEmpty else { return }
        let who = waiting.contains { $0.who == "them" } ? "them" : waiting[0].who   // "me", or "room" in in-room mode
        var t0 = -1.0, joined: [Float] = [], keys: [String] = [], end = 0.0
        let gap = [Float](repeating: 0, count: 4800)       // 0.3 s between joined chunks
        while let i = waiting.firstIndex(where: { $0.who == who }), Double(joined.count + waiting[i].samples.count) / 16000 <= 25 || joined.isEmpty {
            let c = waiting.remove(at: i)
            if t0 < 0 { t0 = c.t } else { joined += gap }
            joined += c.samples
            keys.append(LiveLine.phraseKey(who, c.t)); end = c.t + Double(c.samples.count) / 16000
        }
        if joined.count > 9 * 16000 { Log.write(String(format: "live ASR caught up: joined %.1f s of %@ audio", Double(joined.count) / 16000, who)) }
        asrBusy = true
        let start = t0, audio = joined, phrases = keys, stop = end
        asrQ.async { [weak self] in
            guard let self else { return }
            let t1 = Date()
            var line = LiveLine(t: start, who: who, text: "", phrases: phrases, end: stop)
            do {
                let p = try self.transcribe(audio, .final)
                if Self.usable(p, duration: Double(audio.count) / 16000) { line.text = p.text }
                else if !p.text.isEmpty {   // the text itself only with --qa: no transcript in the general log
                    Log.write(String(format: "live final dropped (noSpeech %.2f, lang %@)%@", p.noSpeech, p.language ?? "?", QA.on ? ": " + p.text : ""))
                }
            } catch { Log.write("live ASR: \(error)") }
            let ms = Date().timeIntervalSince(t1) * 1000
            if !line.text.isEmpty || self.partials { self.onLine?(line) }
            self.q.async { self.finalMs.append(ms); self.asrBusy = false; self.pump() }
        }
    }
}
