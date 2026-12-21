import Foundation

/// An error the menu bar shows: what happened (bold line), what is safe (one line), one action, and the raw text
/// behind "Details" for support.
public struct ErrorNote: Equatable {
    public enum Action: Equatable {
        case openMicSettings
        case openMeeting(String)
        /// Download the speech files, then make the notes of this meeting again (if any).
        case finishDownload(meetingID: String?)
        case summarizeAgain(String)
        case transcribeAgain(String)
        case chooseAnotherFile
        case none

        public var label: String? {
            switch self {
            case .openMicSettings: return "Open System Settings"
            case .openMeeting: return "Open the meeting"
            case .finishDownload: return "Finish the download"
            case .summarizeAgain: return "Summarize again"
            case .transcribeAgain: return "Transcribe again"
            case .chooseAnotherFile: return "Choose another file"
            case .none: return nil
            }
        }
    }

    public var title: String
    public var body: String
    public var action: Action
    /// Raw error text ("Engine error: …"), shown only behind Details.
    public var details: String?

    public init(title: String, body: String, action: Action = .none, details: String? = nil) {
        self.title = title; self.body = body; self.action = action; self.details = details
    }

    static func isMissingEngine(_ error: Error) -> Bool {
        if case HushError.missing = error { return true }
        return false
    }

    public static let micOff = ErrorNote(title: "Hush cannot hear your microphone", body: "Microphone access is off for Hush.", action: .openMicSettings)

    public static func diskFull(meetingID: String) -> ErrorNote {
        ErrorNote(title: "Recording stopped: the disk is full", body: "The audio up to now is saved. Free some space, then make the notes.",
                  action: .openMeeting(meetingID))
    }

    public static func startFailed(_ error: Error) -> ErrorNote {
        isMissingEngine(error)
            ? ErrorNote(title: "Recording did not start", body: "The speech engine is missing. Download it again, then press Start recording.",
                        action: .finishDownload(meetingID: nil), details: "\(error)")
            : ErrorNote(title: "Recording did not start", body: "Hush could not open the audio. Try again in a moment.", details: "\(error)")
    }

    /// The transcribe step failed after a recording or import.
    public static func notesFailed(_ error: Error, title: String, meetingID: String) -> ErrorNote {
        isMissingEngine(error)
            ? ErrorNote(title: "Notes for “\(title)” were not made", body: "A speech file is missing. The recording is safe.",
                        action: .finishDownload(meetingID: meetingID), details: "\(error)")
            : ErrorNote(title: "Notes for “\(title)” were not made", body: "Hush could not transcribe it. The recording is safe.",
                        action: .transcribeAgain(meetingID), details: "\(error)")
    }

    /// The AI did not write the summary; local rules made the transcript and tasks.
    public static func summaryFailed(provider: ProviderKind, raw: String, meetingID: String) -> ErrorNote {
        // Codex errors end with a fixed hint about `codex login`: judge only the text before it.
        let l = (raw.components(separatedBy: "If it says you are not logged in").first ?? raw).lowercased()
        let signIn = ["not logged in", "log in", "login", "sign in", "401", "unauthorized", "api key"].contains { l.contains($0) }
        let name = provider.shortName ?? "The AI"
        let why = signIn ? "\(name) is not signed in." : "\(name) did not answer."
        return ErrorNote(title: "Summary not written", body: "\(why) The transcript and tasks are ready.",
                         action: .summarizeAgain(meetingID), details: raw)
    }

    public static func importFailed(file: String, _ error: Error) -> ErrorNote {
        ErrorNote(title: "Could not open “\(file)”", body: "Hush reads most audio and video files. Try exporting it as .m4a or .wav.",
                  action: .chooseAnotherFile, details: "\(error)")
    }
}

/// The alert before "Delete meeting" removes a meeting folder. Cancel is the first button and the default (Return);
/// "Delete meeting" is drawn red and has no key, so a stray key press never deletes.
public enum DeleteConfirm {
    public static func message(title: String) -> String { "Delete “\(title)”?" }
    public static let info = "The recording, transcript, summary and your notes are removed from this Mac. This cannot be undone."
    public static let buttons = ["Cancel", "Delete meeting"]
    /// `clicked`: index of the button the user clicked, 0 = first. Only "Delete meeting" deletes.
    public static func shouldDelete(clicked: Int) -> Bool { buttons.indices.contains(clicked) && buttons[clicked] == "Delete meeting" }
}
