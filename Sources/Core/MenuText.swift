import Foundation

/// Texts the menu bar popover builds from app state, here so the unit tests can check them.
public extension ProviderKind {
    /// The AI name without its technical tail ("Claude Code", not "Claude Code CLI"); nil when there is no AI.
    var shortName: String? {
        switch self {
        case .none: return nil
        case .claudeCLI: return "Claude Code"
        case .codexCLI: return "Codex"
        case .openAICompatible: return "OpenAI-compatible"
        case .anthropic: return "Anthropic"
        case .gemini: return "Google Gemini"
        }
    }
}

/// The notes Hush is making right now, as the menu bar's "Writing notes" card shows them.
public struct NotesProgress: Equatable {
    public var id: String
    public var step: String      // plain words: "Writing the transcript"
    public var percent: Int?     // nil when the step has no number ("Starting…", "Summarizing…")

    /// The first meeting in `order` (newest first) that has a busy text, parsed from the texts
    /// `AppModel.process` sets: "Starting…", "Transcribing 2/5 (53%)", "Summarizing…".
    public static func pick(busy: [String: String], order: [String]) -> NotesProgress? {
        guard let id = order.first(where: { busy[$0] != nil }) ?? busy.keys.sorted().first, let text = busy[id] else { return nil }
        var step = text, percent: Int?
        if let open = text.range(of: " (", options: .backwards), text.hasSuffix("%)") {
            percent = Int(text[open.upperBound...].dropLast(2))
            step = String(text[..<open.lowerBound])
        }
        if step.hasPrefix("Transcribing") { step = "Writing the transcript" }
        else if step.hasPrefix("Summarizing") { step = "Writing the summary" }
        else if step.hasSuffix("…") { step = String(step.dropLast()) }
        return NotesProgress(id: id, step: step, percent: percent)
    }
}
