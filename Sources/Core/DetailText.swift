import Foundation

/// Times in the structured summary: "03:12" chips that open the transcript at that line.
public enum Stamp {
    /// Longer than any meeting. The cap keeps the math below and `Int(t)` in the chip from overflowing.
    static let maxSeconds = 1_000_000

    /// "03:12", "1:02:03" or a number of seconds → seconds; anything else (null, "", "soon", a huge number) → nil.
    public static func seconds(_ v: Any?) -> Double? {
        if let n = v as? Double { return (0...Double(maxSeconds)).contains(n) ? n : nil }
        if let n = v as? Int { return (0...maxSeconds).contains(n) ? Double(n) : nil }
        guard var s = (v as? String)?.trimmingCharacters(in: .whitespaces) else { return nil }
        if s.hasPrefix("[") && s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        let p = parts.map { $0! }
        guard p.dropFirst().allSatisfy({ $0 < 60 }), p[0] <= maxSeconds else { return nil }
        let t = p.reduce(0) { $0 * 60 + $1 }
        return t <= maxSeconds ? Double(t) : nil
    }

    /// The transcript line a time points at: the last turn that starts at or before it (the first turn for an earlier time).
    public static func segmentIndex(_ segments: [Segment], at t: Double) -> Int? {
        guard !segments.isEmpty else { return nil }
        return segments.lastIndex { $0.start <= t } ?? 0
    }
}

/// Speaker names suggested from the Calendar event of the meeting. Nothing is saved until the user clicks "Use calendar names".
public enum CalendarNames {
    public struct Suggestion: Equatable {
        public var name: String
        /// true when the match cannot be wrong (you, or the only other guest for the only other voice).
        public var certain: Bool
        public var note: String
    }

    /// "Rina Wijaya" → "Rina", "daniel@x.com" → "daniel": the transcript has room for one word.
    public static func firstName(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        let base = t.contains("@") ? String(t.split(separator: "@").first ?? "") : t
        return String(base.split(separator: " ").first ?? Substring(base))
    }

    /// "me" gets your name from Settings. The other voices get the other guests in order; with one other voice and one guest that is certain,
    /// with more it is a guess to check. Speakers with no guest left get nothing.
    public static func suggest(speakers: [String], attendees: [String], me: String) -> [String: Suggestion] {
        var out: [String: Suggestion] = [:]
        let myName = firstName(me)
        if speakers.contains("me"), !myName.isEmpty { out["me"] = Suggestion(name: myName, certain: true, note: "You, from your name in Settings") }
        let others = speakers.filter { $0 != "me" }
        // Your own name can be on the guest list too: it is never another voice.
        let guests = attendees.map(firstName).filter { !$0.isEmpty && $0.lowercased() != myName.lowercased() }
        let certain = others.count == 1 && guests.count == 1
        for (spk, g) in zip(others, guests) {
            out[spk] = Suggestion(name: g, certain: certain, note: certain ? "The only other guest" : "A guess from the guest list. Check it.")
        }
        return out
    }

    /// Whether a speaker's name matches the event: your name on "me", another guest's name on the other voices.
    /// A name match, not a stored origin: a typed name that equals a guest's also shows the calendar mark.
    public static func fromCalendar(speaker: String, name: String, attendees: [String], me: String) -> Bool {
        let myName = firstName(me)
        if speaker == "me" { return !myName.isEmpty && name == myName }
        return attendees.map(firstName).contains { !$0.isEmpty && $0 == name && $0.lowercased() != myName.lowercased() }
    }
}

/// Texts of the meeting page, here so the unit tests can check them.
public enum DetailText {
    /// The three steps while notes are made, and which one is running (0, 1, 2) with its percent.
    public static let steps = ["Finding who spoke", "Writing the transcript", "Writing the summary and tasks"]
    public static func step(_ p: NotesProgress) -> (index: Int, percent: Int?) {
        if p.step.hasPrefix("Writing the transcript") { return (1, p.percent) }
        if p.step.hasPrefix("Writing the summary") { return (2, nil) }
        return (0, nil)   // "Starting", "Finding speakers…"
    }

    /// Body of the "The notes could not be made" card: what happened, in plain words, and that the recording is safe.
    public static func failedBody(_ error: String?) -> String {
        let e = error ?? ""
        let what = e.hasPrefix("Missing") ? "A speech file is missing."
            : e.hasPrefix("Engine error") ? "The speech engine did not start."
            : e.hasPrefix("Audio error") ? "Hush could not read the audio."
            : "Hush could not transcribe it."
        return what + " Your recording is safe on this Mac. Try again; if it fails twice, restart the Mac."
    }

    /// "notes in Indonesian": the language the notes are written in, or nil when it is not known yet.
    public static func notesLanguage(_ setting: String, spoken: [String]) -> String? {
        if setting != "follow" { return NotesLanguage.name(setting) }
        let counts = Dictionary(grouping: spoken, by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key else { return nil }
        return NotesLanguage.name(top)
    }

    /// "Copy open tasks for WhatsApp": the title in bold, then one line per open task.
    public static func whatsApp(title: String, items: [ActionItem]) -> String {
        let lines = items.filter { !$0.done }.map { "• \($0.task) — \($0.owner ?? "no owner said")\($0.due.map { ", \($0)" } ?? "")" }
        return "*\(title)*\n" + lines.joined(separator: "\n")
    }

    /// One line of the live captions saved during the call (live.md).
    public struct Caption: Equatable {
        public var time: String
        public var who: String     // "You", "Others", "Room"
        public var text: String
    }

    /// The captions in live.md ("[01:02] Me: …", "Them: …", "Room: …"). Prompter lines (QUESTION, ANSWER, CATCH-UP) are left out.
    public static func captions(_ liveMD: String) -> [Caption] {
        let who = ["Me": "You", "Them": "Others", "Room": "Room"]
        return liveMD.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return nil }
            let time = String(line[line.index(after: line.startIndex)..<close])
            let rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            guard let colon = rest.firstIndex(of: ":"), let w = who[String(rest[..<colon])] else { return nil }
            let text = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : Caption(time: time, who: w, text: text)
        }
    }
}
