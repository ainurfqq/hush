import Foundation

/// Texts and lists the Library window builds from meetings, here so the unit tests can check them.
public struct OpenTask: Equatable {
    public var meetingID: String
    public var meetingTitle: String
    public var index: Int          // position in the meeting's action items
    public var item: ActionItem
}

public extension Meeting {
    /// Ticks or unticks the task at `index` only if it still says `task`: the list on screen can be older than the file.
    /// Returns false (and changes nothing) when the task moved or changed.
    mutating func setTask(index: Int, task: String, done: Bool) -> Bool {
        guard summary?.actionItems.indices.contains(index) == true, summary?.actionItems[index].task == task else { return false }
        summary?.actionItems[index].done = done
        return true
    }
}

public enum LibraryText {
    /// Tasks not ticked yet, from every meeting, newest meeting first (`meetings` comes newest first from `Store.all`).
    public static func openTasks(_ meetings: [Meeting]) -> [OpenTask] {
        meetings.flatMap { m in
            (m.summary?.actionItems ?? []).enumerated().compactMap { i, a in
                a.done ? nil : OpenTask(meetingID: m.id, meetingTitle: m.title, index: i, item: a)
            }
        }
    }

    /// The line under the home headline: "2 meetings left today · 5 open tasks".
    /// `meetingsLeft` is nil when Calendar is off; `hasNotes` is false before the first meeting.
    public static func homeSubline(meetingsLeft: Int?, openTasks: Int, hasNotes: Bool) -> String {
        var parts: [String] = []
        if let n = meetingsLeft { parts.append(n == 0 ? "No more meetings today" : "\(n) meeting\(n == 1 ? "" : "s") left today") }
        parts.append(!hasNotes ? "no notes yet" : openTasks == 0 ? "no open tasks" : "\(openTasks) open task\(openTasks == 1 ? "" : "s")")
        let s = parts.joined(separator: " · ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// The step line of a sidebar row while notes are made: "Writing the transcript · 53%", "Writing the summary…".
    public static func stepLine(_ p: NotesProgress) -> String {
        let step = p.step.hasPrefix("Finding") ? "Finding who spoke" : p.step
        return p.percent.map { "\(step) · \($0)%" } ?? step + "…"
    }

    /// Who was in the meeting, for a sidebar row: the names given to speakers, else "3 speakers"; empty with no transcript.
    public static func people(_ m: Meeting) -> String {
        let named = m.speakers.compactMap { s -> String? in
            guard let n = m.speakerNames[s]?.trimmingCharacters(in: .whitespaces), !n.isEmpty else { return nil }
            return n
        }
        if !named.isEmpty { return named.joined(separator: ", ") }
        let n = m.speakers.count
        return n == 0 ? "" : "\(n) speaker\(n == 1 ? "" : "s")"
    }

    /// The line a search result shows: who said it and the words around the match. Transcript first, then tasks,
    /// then the summary. Nil when only the title matches. Case- and accent-insensitive, as `Store.search`.
    public static func searchLine(_ m: Meeting, query: String, around: Int = 34) -> (who: String?, text: String)? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func cut(_ s: String) -> String? {
            guard let r = s.range(of: q, options: opts) else { return nil }
            let lo = s.index(r.lowerBound, offsetBy: -around, limitedBy: s.startIndex) ?? s.startIndex
            let hi = s.index(r.upperBound, offsetBy: around, limitedBy: s.endIndex) ?? s.endIndex
            var part = s[lo..<hi]   // whole words only: drop a word the cut split
            if lo > s.startIndex, let sp = part[..<r.lowerBound].firstIndex(of: " ") { part = part[part.index(after: sp)...] }
            if hi < s.endIndex, let sp = part[r.upperBound...].lastIndex(of: " ") { part = part[..<sp] }
            return (lo > s.startIndex ? "…" : "") + part.trimmingCharacters(in: .whitespaces) + (hi < s.endIndex ? "…" : "")
        }
        for s in m.segments { if let t = cut(s.text) { return (m.displayName(s.speaker), t) } }
        for a in m.summary?.actionItems ?? [] { if let t = cut(a.task) { return (a.owner, t) } }
        if let su = m.summary?.summary, let t = cut(su) { return (nil, t) }
        return nil
    }
}
