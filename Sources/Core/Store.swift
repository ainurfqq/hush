import Foundation

/// Meetings on disk: one folder per meeting with meeting.json + transcript.md + summary.md + audio.
public enum Store {
    /// Meeting ids come from MCP clients and the CLI, so only plain folder names are accepted (no "/", no "..").
    public static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 120 && !id.hasPrefix(".") && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    public static func folder(_ id: String) -> URL {
        Paths.meetings.appendingPathComponent(isValidID(id) ? id : "invalid-meeting-id")
    }

    /// Meeting folders are private to the user (0700), also when storage is moved outside ~/Library.
    static func makePrivateDir(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Paths.meetings.path)
    }

    public static func newID(title: String, date: Date = Date()) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        let slug = title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { s, c in if !(c == "-" && s.hasSuffix("-")) { s.append(c) } }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? f.string(from: date) : "\(f.string(from: date))-\(slug.prefix(40))"
    }

    public static func create(_ m: Meeting) throws -> URL {
        let dir = folder(m.id)
        try makePrivateDir(dir)
        try save(m)
        return dir
    }

    public static func save(_ m: Meeting) throws {
        guard isValidID(m.id) else { throw HushError.missing("valid meeting id") }
        let dir = folder(m.id)
        try makePrivateDir(dir)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        try enc.encode(m).write(to: dir.appendingPathComponent("meeting.json"), options: .atomic)
        if !m.segments.isEmpty {
            try Markdown.transcript(m).write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        }
        if m.summary != nil {
            try Markdown.summary(m).write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        }
    }

    public static func exists(_ id: String) -> Bool {
        isValidID(id) && FileManager.default.fileExists(atPath: folder(id).appendingPathComponent("meeting.json").path)
    }

    /// For saves after a long step (transcription, summary): the user may have deleted the meeting meanwhile.
    /// Then nothing is written (the folder is not made again) and this throws.
    public static func saveExisting(_ m: Meeting) throws {
        guard exists(m.id) else { throw HushError.missing("meeting \(m.id) (deleted while it was processed)") }
        try save(m)
    }

    public static func load(_ id: String) throws -> Meeting {
        guard isValidID(id) else { throw HushError.missing("meeting \(id)") }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Meeting.self, from: Data(contentsOf: folder(id).appendingPathComponent("meeting.json")))
    }

    public static func all() -> [Meeting] {
        let fm = FileManager.default
        guard let ids = try? fm.contentsOfDirectory(atPath: Paths.meetings.path) else { return [] }
        return ids.compactMap { try? load($0) }.sorted { $0.createdAt > $1.createdAt }
    }

    public static func delete(_ id: String) throws {
        guard isValidID(id) else { throw HushError.missing("meeting \(id)") }
        try FileManager.default.removeItem(at: folder(id))
    }

    /// Case- and accent-insensitive search over titles, transcript text, summary and action items.
    public static func search(_ query: String, in meetings: [Meeting]? = nil) -> [(meeting: Meeting, hits: [String])] {
        let q = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard !q.isEmpty else { return [] }
        func has(_ s: String) -> Bool { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q) }
        return (meetings ?? all()).compactMap { m in
            var hits: [String] = []
            if has(m.title) { hits.append("title: \(m.title)") }
            for s in m.segments where has(s.text) { hits.append("[\(formatTime(s.start))] \(m.displayName(s.speaker)): \(s.text)") }
            if let su = m.summary {
                if has(su.summary) { hits.append("summary: \(su.summary)") }
                for a in su.actionItems where has(a.task) || has(a.owner ?? "") { hits.append("action: \(a.task)") }
            }
            return hits.isEmpty ? nil : (m, hits)
        }
    }
}

public enum Markdown {
    public static func transcript(_ m: Meeting) -> String {
        var out = "# \(m.title)\n\n"
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        out += "_\(f.string(from: m.createdAt)) · \(formatTime(m.duration)) · speakers: \(m.speakers.map(m.displayName).joined(separator: ", "))_\n\n"
        var last = ""
        for s in m.segments {
            let who = m.displayName(s.speaker)
            if who != last { out += "\n**\(who)** [\(formatTime(s.start))]\n"; last = who }
            out += "\(s.text)\n"
        }
        return out
    }

    public static func summary(_ m: Meeting) -> String {
        guard let s = m.summary else { return "" }
        func at(_ t: Double?) -> String { t.map { " [\(formatTime($0))]" } ?? "" }
        var out = "# \(m.title): summary\n\n"
        if let tldr = s.tldr, !tldr.isEmpty {
            out += "## TL;DR\n" + tldr.map { "- \($0)\(at(s.time(of: $0)))\n" }.joined()
            if s.summary.contains(Summarizer.cutNote) { out += "\n\(Summarizer.cutNote)\n" }
        } else { out += "\(s.summary)\n" }
        if !s.decisions.isEmpty { out += "\n## Decisions\n" + s.decisions.map { "- \($0)\(at(s.time(of: $0)))\n" }.joined() }
        out += "\n## Action items\n"
        if s.actionItems.isEmpty { out += "- (none found)\n" }
        for a in s.actionItems {
            out += "- [\(a.done ? "x" : " ")] **\(a.owner ?? "Unassigned")**: \(a.task)\(a.due.map { " (due \($0))" } ?? "")\n"
        }
        if !s.openQuestions.isEmpty { out += "\n## Open questions\n" + s.openQuestions.map { "- \($0)\(at(s.time(of: $0)))\n" }.joined() }
        out += "\n_Generated by \(s.provider)._\n"
        return out
    }

    /// Full export: summary + transcript in one file.
    public static func export(_ m: Meeting) -> String {
        (m.summary != nil ? summary(m) + "\n---\n\n" : "") + transcript(m)
    }
}
