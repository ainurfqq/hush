import Foundation

// Words for the notch, the floating prompter and the screen-share check (Cape rows "Notch", "Prompter panel",
// "Prompter, screen-share check"). Pure functions, so the unit tests can check every state.

// MARK: - who asked

public enum Asker {
    /// The first name of the only other person in the Calendar event, else nil. `me` is your name from Settings (never the asker).
    /// Live lines only know "me", "them" or "room", so with two or more guests Hush cannot tell who spoke.
    public static func name(_ attendees: [String], me: String) -> String? {
        let g = others(attendees, me: me)
        return g.count == 1 ? g[0] : nil
    }

    /// The menu bar question card's tag: "Daniel asked" when the asker is known, else "Question caught".
    public static func pill(_ attendees: [String], me: String) -> String { name(attendees, me: me).map { "\($0) asked" } ?? "Question caught" }

    /// "Rina, Daniel" for the hover line (first names, without you); empty when there is no event.
    public static func people(_ attendees: [String], me: String) -> String { others(attendees, me: me).joined(separator: ", ") }

    static func others(_ attendees: [String], me: String) -> [String] {
        let mine = CalendarNames.firstName(me).lowercased()
        return attendees.map(CalendarNames.firstName).filter { !$0.isEmpty && $0.lowercased() != mine }
    }
}

// MARK: - prompter without an AI answer

public enum PrompterFallback {
    /// What the prompter shows when no AI writes the answer: there is no AI, or the AI failed (its raw error goes to the log only).
    /// `match` is the best part of the answers file; `hasFile` says if there is an answers file with text in it.
    /// `needsFile`: show the button "Add my answers file".
    public static func text(aiFailed: Bool, hasFile: Bool, match: String?) -> (answer: String, status: String, needsFile: Bool) {
        let why = aiFailed ? "AI did not answer" : "No AI"
        guard hasFile else {
            return (aiFailed ? "The AI did not answer, and there is no answers file yet." : "No AI is set up, so Hush can only show answers you prepared.",
                    why + " · notes mode", true)
        }
        if let match { return (match, aiFailed ? "AI did not answer · from your notes" : "From your notes · no AI", false) }
        return ("Nothing in your notes matches this question.", aiFailed ? "AI did not answer · notes mode" : "Notes mode", false)
    }
}

// MARK: - screen-share check

/// The prompter screen-share check as one state, with its words for Settings → Prompter and the menu bar line.
public enum ShareCheck: Equatable {
    case never, checking, hidden(day: String), visible(day: String), notSure, needsPermission

    /// The one name of this check: the chip in the notch and the panel, Settings, the first run and the menu bar.
    public static let title = "Hidden from screen sharing"

    /// `saved` is `Config.lastHiddenCheck` ("hidden|15 Dec 2026"). `notSure`: the last run could not tell (never saved).
    public static func state(saved: String, running: Bool, notSure: Bool, needsPermission: Bool) -> ShareCheck {
        if running { return .checking }
        if needsPermission { return .needsPermission }
        if notSure { return .notSure }
        let p = saved.split(separator: "|", maxSplits: 1).map(String.init)
        guard p.count == 2 else { return .never }
        let day = p[1].split(separator: " ").prefix(2).joined(separator: " ")   // "15 Dec 2026" → "15 Dec"
        switch p[0] {
        case "hidden": return .hidden(day: day)
        case "visible": return .visible(day: day)
        default: return .never
        }
    }

    /// The line under "Hidden from screen sharing" in Settings.
    public var detail: String {
        switch self {
        case .never: return "A 3-second check. The prompter blinks twice."
        case .checking: return "Checking… the prompter blinks twice."
        case .hidden: return "Screen sharing cannot see the prompter on this Mac."
        case .visible: return "The prompter shows when you share the whole screen. Share one window instead."
        case .notSure: return "Hush could not tell. Keep the screen still and try again."
        case .needsPermission: return "Needs Screen Recording, only to take the test pictures."
        }
    }

    /// The dated chip: "Hidden · 15 Dec", "Visible · 15 Dec", "Not sure". Nil when there is none.
    public var chip: String? {
        switch self {
        case .hidden(let d): return "Hidden · \(d)"
        case .visible(let d): return "Visible · \(d)"
        case .notSure: return "Not sure"
        default: return nil
        }
    }

    /// The action: a button ("Check now", "Try again", "Open System Settings") or the link "Check again". Nil while checking.
    public var action: String? {
        switch self {
        case .never: return "Check now"
        case .checking: return nil
        case .hidden, .visible: return "Check again"
        case .notSure: return "Try again"
        case .needsPermission: return "Open System Settings"
        }
    }

    /// The short menu bar line, same words as Settings: status text, then an optional link.
    public var menuLine: (text: String, link: String?) {
        switch self {
        case .never: return ("", "Check screen sharing")
        case .checking: return ("Checking…", nil)
        case .hidden(let d): return ("\(Self.title) · checked \(d)", nil)
        case .visible: return ("Visible when sharing · ", "Check again")
        case .notSure: return ("Not sure · ", "Try again")
        case .needsPermission: return ("Needs Screen Recording · ", "Open System Settings")
        }
    }
}
