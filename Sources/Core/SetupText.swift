import Foundation

/// Texts the first-run window and the AI setup guides build from app state, here so the unit tests can check them.

// MARK: - first run, step 1: the two checks

public enum MicAccess: Equatable { case allowed, notAsked, off }

/// One check card: its mark, one plain sentence, and the buttons that fix it (the first one is filled).
public struct CheckCard: Equatable {
    public enum Mark: Equatable { case ok, open, off, listening }
    public enum Action: Equatable { case test, testAgain, testAgainLink, openMicPrivacy, openAudioPrivacy, openSound }
    public var mark: Mark
    public var detail: String
    public var actions: [Action] = []
}

/// The 10-second test of step 1 (mic + call audio) and what its two cards say.
public struct FirstRunChecks: Equatable {
    public var mic: MicAccess
    public var running = false
    public var secondsLeft = 0
    public var done = false
    public var heardMic = false
    public var heardCall = false
    public var error: String?        // the test could not start (not the mic permission)

    public init(mic: MicAccess, running: Bool = false, secondsLeft: Int = 0, done: Bool = false,
                heardMic: Bool = false, heardCall: Bool = false, error: String? = nil) {
        self.mic = mic; self.running = running; self.secondsLeft = secondsLeft; self.done = done
        self.heardMic = heardMic; self.heardCall = heardCall; self.error = error
    }

    public var ready: Bool { done && !running && heardMic && heardCall && mic == .allowed }

    public var micCard: CheckCard {
        if mic == .off {
            return CheckCard(mark: .off, detail: "macOS has the microphone turned off for Hush. Turn it on in System Settings, then come back.", actions: [.openMicPrivacy])
        }
        if running || !done {
            return mic == .allowed ? CheckCard(mark: .ok, detail: "Allowed. Hush hears your voice.")
                                   : CheckCard(mark: .open, detail: "macOS asks once when you click Test. Click Allow.")
        }
        if heardMic { return CheckCard(mark: .ok, detail: "Hush hears your voice.") }
        if heardCall {
            return CheckCard(mark: .open, detail: "Hush hears the call but not your voice. Pick the right microphone in Sound settings, then test again.", actions: [.openSound, .testAgain])
        }
        return CheckCard(mark: .open, detail: "Hush heard no voice. Say a few words during the test.")
    }

    public var callCard: CheckCard {
        if running { return CheckCard(mark: .listening, detail: "Listening… \(secondsLeft) s left. Keep the video playing.") }
        if let error { return CheckCard(mark: .open, detail: "The test did not start: \(error)", actions: [.testAgain]) }
        if done {
            // The link only when the mic card has no "Test again" button of its own.
            if heardCall { return CheckCard(mark: .ok, detail: "Hush hears your Mac’s sound.", actions: heardMic || mic == .off ? [.testAgainLink] : []) }
            if heardMic {
                return CheckCard(mark: .open, detail: "Hush heard you, but not your Mac’s sound. Did a video play? If it did, macOS is blocking Hush: turn Hush on in System Settings, then test again.",
                                 actions: [.openAudioPrivacy, .testAgain])
            }
            return CheckCard(mark: .open, detail: "Hush heard nothing. Play a video with sound, say a few words, then test again.", actions: [.testAgain])
        }
        return CheckCard(mark: .open, detail: "Click Test and play any video with sound for 10 seconds. If macOS asks to let Hush hear system audio, click Allow.", actions: [.test])
    }
}

// MARK: - speech files (background download)

public enum SpeechFiles {
    public enum Line: Equatable {
        case ready
        case downloading(percent: Int?)
        case failed
        case notStarted

        public var text: String {
            switch self {
            case .ready: return "Speech files ready"
            case .downloading(let p): return "Speech files downloading in the background" + (p.map { " · \($0)%" } ?? "")
            case .failed: return "The speech files did not download. Check the internet connection."
            case .notStarted: return "Speech files are not downloaded yet."
            }
        }
        /// The bar's fill, 0…1.
        public var fraction: Double {
            switch self {
            case .ready: return 1
            case .downloading(let p): return Double(p ?? 0) / 100
            case .failed, .notStarted: return 0
            }
        }
    }

    /// `log` is the newest line of fetch-engines.sh (curl's progress bar ends in "41.2%").
    public static func line(ready: Bool, downloading: Bool, log: String) -> Line {
        if ready { return .ready }
        if downloading { return .downloading(percent: percent(log)) }
        if log.hasPrefix("Download failed") || log.hasPrefix("Could not start") { return .failed }
        return .notStarted
    }

    /// The last "NN%" or "NN.N%" in a progress line, as a whole number 0…100.
    public static func percent(_ log: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)%"#) else { return nil }
        let ns = log as NSString
        guard let m = re.matches(in: log, range: NSRange(location: 0, length: ns.length)).last,
              let v = Double(ns.substring(with: m.range(at: 1))) else { return nil }
        return min(100, Int(v))
    }
}

// MARK: - prompter: the screen-share check in words

public enum HiddenCheckText {
    /// `saved` is `Config.lastHiddenCheck` ("hidden|21 Dec 2026" or "visible|…"); nil when it was never checked.
    public static func words(_ saved: String, today: String) -> (hidden: Bool, text: String)? {
        let p = saved.split(separator: "|", maxSplits: 1).map(String.init)
        guard p.count == 2, p[0] == "hidden" || p[0] == "visible" else { return nil }
        let when = p[1] == today ? "today" : "on \(p[1])"
        if p[0] == "hidden" { return (true, "Checked on this Mac \(when). Share one window, not the whole screen, to be extra safe.") }
        return (false, "Other people could see it when this Mac shared its screen (checked \(when)). Share one window, not the whole screen, then check again.")
    }
}

// MARK: - AI choices: one set of names for the first-run cards and the Settings AI row

public enum AIChoiceText {
    /// The green tag of an AI that is ready, on the first-run cards and in Settings.
    public static let ready = "Ready on this Mac"
    /// The name of an OpenAI-compatible server that is not on this Mac (the Ollama card name would be false there).
    public static let remoteServer = "OpenAI-compatible server"
    /// The server runs on this Mac (Ollama, LM Studio). Same hosts as `Config.aiStaysOnMac`.
    public static func isLocal(_ baseURL: String) -> Bool { ["127.0.0.1", "localhost", "::1", "[::1]"].contains(URL(string: baseURL)?.host ?? "") }

    /// The name on the choice card. `.openAICompatible` is the Ollama card; a server elsewhere is named by Settings.
    public static func name(_ kind: ProviderKind) -> String {
        switch kind {
        case .claudeCLI: return "Claude Code"
        case .codexCLI: return "ChatGPT, free account"
        case .gemini: return "Google Gemini, free key"
        case .openAICompatible: return "Only on this Mac"
        case .none: return "No AI"
        case .anthropic: return "Anthropic API"
        }
    }

    /// The Settings AI caption: where the text goes, named as people know the company. `local` = the server runs on this Mac.
    public static func caption(_ kind: ProviderKind, local: Bool) -> String {
        let change = " “Change…” opens the five choice cards from the first run."
        let to: String
        switch kind {
        case .none: return "Summaries use local rules. Audio never leaves your Mac." + change
        case .openAICompatible where local: to = "Ollama on this Mac"
        case .openAICompatible: to = "the server you set"
        case .claudeCLI, .anthropic: to = "Claude"
        case .codexCLI: to = "ChatGPT"
        case .gemini: to = "Gemini"
        }
        return "Only text you summarize or ask about goes to \(to). Audio never leaves your Mac." + change
    }
}

// MARK: - AI setup guides: the short test in plain words

public enum AITestResult: Equatable {
    case none, testing, works(String), failed(String)

    public var passed: Bool { if case .works = self { return true }; return false }
    public var text: String? {
        switch self {
        case .none: return nil
        case .testing: return "Testing…"
        case .works(let s), .failed(let s): return s
        }
    }

    /// `name` as people know it: "ChatGPT", "Gemini", "Ollama".
    public static func works(_ name: String, seconds: Double) -> AITestResult {
        .works(String(format: "It works. %@ answered in %.1f s.", name, seconds))
    }

    /// What went wrong and what to do, instead of the raw error (which goes to hush.log).
    public static func failed(_ name: String, error: String) -> AITestResult {
        // The Codex error always ends with a fixed sign-in hint; match only what codex itself said.
        let e = (error.range(of: ". If it says").map { String(error[..<$0.lowerBound]) } ?? error).lowercased()
        func has(_ words: String...) -> Bool { words.contains { e.contains($0) } }
        let s: String
        if has("api key", "api_key", "http 401", "http 403") && name == "Gemini" {
            s = "It didn’t work: the key was refused. Check it in AI Studio and paste it again."
        } else if has("not logged in", "codex login", "unauthorized", "http 401") {
            s = "It didn’t work: \(name) is not signed in. Sign in (step 2), then try again."
        } else if has("missing: codex") {
            s = "It didn’t work: Codex is not installed. Install it (step 1), then try again."
        } else if has("http 404") && name == "Ollama" {
            s = "It didn’t work: the model is not downloaded yet. Download it (step 3), then try again."
        } else if has("http 429") {
            s = "It didn’t work: \(name) is busy or your free limit is reached. Try again in a minute."
        } else if has("http 5") {
            s = "It didn’t work: \(name) is busy right now. Try again in a minute."
        } else if has("timed out", "timeout", "could not connect", "connection", "offline", "network") {
            s = name == "Ollama" ? "It didn’t work: Hush could not reach Ollama. Start Ollama (step 2), then try again."
                                 : "It didn’t work: Hush could not reach \(name). Check the internet connection and try again."
        } else {
            s = "It didn’t work. Try again; if it fails again, the details are in Hush’s log."
        }
        return .failed(s)
    }
}

// MARK: - Ollama model download

public struct PullProgress: Equatable {
    public var fraction: Double?     // nil for steps without a number (manifest, checking)
    public var text: String

    /// One line of `ollama pull`, e.g. "pulling 5ee4f07cdb9b:  38% ▕███     ▏ 722 MB/1.9 GB   25 MB/s     45s".
    public static func parse(_ line: String) -> PullProgress? {
        let l = line.trimmingCharacters(in: .whitespaces)
        let ns = l as NSString
        let pattern = #"(\d{1,3})%.*?(\d+(?:\.\d+)?\s?[KMGT]?B)\s*/\s*(\d+(?:\.\d+)?\s?[KMGT]?B)(?:\s+\d+(?:\.\d+)?\s?[KMGT]?B/s)?(?:\s+((?:\d+h)?(?:\d+m)?(?:\d+s)?))?"#
        if let re = try? NSRegularExpression(pattern: pattern),
           let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)),
           let pct = Double(ns.substring(with: m.range(at: 1))) {
            var t = "Downloading · \(ns.substring(with: m.range(at: 2))) of \(ns.substring(with: m.range(at: 3)))"
            if m.range(at: 4).location != NSNotFound, let left = timeLeft(ns.substring(with: m.range(at: 4))) { t += " · " + left }
            return PullProgress(fraction: min(1, pct / 100), text: t)
        }
        if l.hasPrefix("pulling manifest") { return PullProgress(fraction: nil, text: "Starting the download…") }
        if l.hasPrefix("verifying") { return PullProgress(fraction: nil, text: "Checking the download…") }
        if l.hasPrefix("writing manifest") || l == "success" { return PullProgress(fraction: nil, text: "Finishing…") }
        return nil
    }

    /// "45s" → "less than a minute left", "1m12s" → "about 1 min left", "2h5m" → "about 2 h left".
    static func timeLeft(_ s: String) -> String? {
        func num(_ unit: Character) -> Int? {
            guard let i = s.firstIndex(of: unit) else { return nil }
            return Int(String(s[..<i].reversed().prefix { $0.isNumber }.reversed()))
        }
        if let h = num("h"), h > 0 { return "about \(h) h left" }
        if let m = num("m"), m > 0 { return "about \(m) min left" }
        if num("s") != nil { return "less than a minute left" }
        return nil
    }
}
