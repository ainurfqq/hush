import Foundation

/// Text the Live window shows: speaker labels and the subtitle under the meeting title.
/// Names come from Calendar attendees (`CalendarService`), only when the user turned Calendar names on.
public enum LiveLabels {
    static func first(_ name: String) -> String { name.split(separator: " ").first.map(String.init) ?? name }

    /// "me" is the user's name (else "You"); "them" in a call is the one other attendee's first name (else "Them");
    /// "room" stays "Room" (one mic, the voices are split only after the meeting).
    public static func speaker(_ who: String, userName: String, attendees: [String]) -> String {
        switch who {
        case "me": return userName.isEmpty ? "You" : first(userName)
        case "room": return "Room"
        default:
            let others = attendees.map(first).filter { $0.lowercased() != first(userName).lowercased() }
            return others.count == 1 ? others[0] : "Them"
        }
    }

    /// First names: "Rina", "Rina and Daniel", "Rina, Ayu, Bimo".
    public static func people(_ names: [String]) -> String {
        let f = names.map(first)
        return f.count == 2 ? "\(f[0]) and \(f[1])" : f.joined(separator: ", ")
    }

    /// The notes language as a name: the setting, else the transcription language, else a plain fallback.
    /// (Live lines carry no language, so "Follow meeting" names one only when transcription is set to a language.)
    public static func notesLanguage(_ setting: String, transcription: String) -> String {
        if setting != "follow", let n = NotesLanguage.name(setting) { return n }
        if transcription != "auto", let n = NotesLanguage.name(transcription) { return n }
        return "the meeting's language"
    }

    /// "Rina and Daniel · notes in Indonesian · stay on this Mac" (call), "Rina, Ayu, Bimo in the room · notes in Indonesian" (room).
    /// Calendar attendees leave out the user, so the user's name goes first when it is set and not in the list.
    public static func subtitle(call: Bool, attendees: [String], userName: String, language: String) -> String {
        let me = first(userName)
        let names = attendees.isEmpty || me.isEmpty || attendees.map(first).contains { $0.lowercased() == me.lowercased() } ? attendees : [me] + attendees
        let who = names.isEmpty ? (call ? "You and the call" : "Everyone in the room")
                                : people(names) + (call ? "" : " in the room")
        return "\(who) · notes in \(language)" + (call ? " · stay on this Mac" : "")
    }

    /// The time to look up in Calendar for a recording that is running now: a short span around now. (Not start…now:
    /// at the moment recording starts the clock still holds 0 or the last meeting's length.)
    public static func calendarSpan(now: Date) -> (from: Date, to: Date) { (now.addingTimeInterval(-60), now.addingTimeInterval(60)) }
}
