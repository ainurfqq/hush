import SwiftUI
import AppKit

/// "Only on this Mac": a 4-step guide to Ollama with live status for each step.
/// Model picks come from ollama.com/library/qwen2.5 (checked 2026-11-16): 3b = 1.9 GB (Qwen license), 7b = 4.7 GB (Apache 2.0).
final class OllamaGuideState: ObservableObject {
    static let shared = OllamaGuideState()
    @Published var installed = false
    @Published var running = false
    @Published var models: [String] = []
    @Published var pulling = false
    @Published var pullLine = ""
    @Published var testResult = AITestResult.none

    var ramGBOverride: Int?          // QA pictures: the small-Mac model on any Mac
    var ramGB: Int { ramGBOverride ?? Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) }
    /// The pull line in plain words with its bar fraction ("Downloading · 722 MB of 1.9 GB · about 1 min left").
    var pullProgress: PullProgress? { pulling ? PullProgress.parse(pullLine) : nil }
    var recommended: (tag: String, size: String, note: String) {
        ramGB >= 16 ? ("qwen2.5:7b", "4.7 GB", "Good for summaries and live answers on your \(ramGB) GB Mac.")
                    : ("qwen2.5:3b", "1.9 GB", "Your Mac has \(ramGB) GB of memory. This small model is fine for summaries after the meeting. For live answers Hush keeps using your notes file, because a local AI next to live speech-to-text is too slow on \(ramGB) GB.")
    }
    var ollamaPath: String? { Shell.which("ollama") ?? (FileManager.default.fileExists(atPath: "/Applications/Ollama.app/Contents/Resources/ollama") ? "/Applications/Ollama.app/Contents/Resources/ollama" : nil) }
    var hasModel: Bool { models.contains { $0.hasPrefix(recommended.tag) } }

    func refresh() {
        guard !OnboardingQA.frozen else { return }
        DispatchQueue.global().async {
            let inst = self.ollamaPath != nil || FileManager.default.fileExists(atPath: "/Applications/Ollama.app")
            var req = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/tags")!); req.timeoutInterval = 1.5
            var run = false, names: [String] = []
            if let (d, s) = try? HTTP.send(req), s == 200 {
                run = true
                names = ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            }
            DispatchQueue.main.async { self.installed = inst; self.running = run; self.models = names }
        }
    }

    func start() {
        if FileManager.default.fileExists(atPath: "/Applications/Ollama.app") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Ollama.app"))
        } else if let exe = ollamaPath {
            let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = ["serve"]
            p.standardOutput = FileHandle(forWritingAtPath: "/dev/null"); p.standardError = FileHandle(forWritingAtPath: "/dev/null")
            try? p.run()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.refresh() }
    }

    func pull() {
        guard let exe = ollamaPath, !pulling else { return }
        pulling = true; pullLine = "Starting download…"
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = ["pull", recommended.tag]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { h in
            let s = String(decoding: h.availableData, as: UTF8.self)
            // ollama redraws its progress line with \r; keep the newest readable part
            let last = s.components(separatedBy: CharacterSet(charactersIn: "\r\n")).map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty }?.replacingOccurrences(of: "\u{1B}[?25l", with: "").replacingOccurrences(of: "\u{1B}[?25h", with: "")
            if let last { DispatchQueue.main.async { self.pullLine = String(last.suffix(90)) } }
        }
        p.terminationHandler = { proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                self.pulling = false
                if proc.terminationStatus != 0 { Log.write("ollama pull exit \(proc.terminationStatus): \(self.pullLine)") }
                self.pullLine = proc.terminationStatus == 0 ? "Downloaded." : "The download stopped. Check the internet connection and try again."
                self.refresh()
            }
        }
        do { try p.run() } catch { pulling = false; pullLine = "Hush could not start Ollama. Start Ollama (step 2), then try again." }
    }
}

struct OllamaGuideView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var st = OllamaGuideState.shared

    var inUse: Bool { model.config.provider == .openAICompatible && model.config.openAIBaseURL.contains("11434") && model.config.model.hasPrefix(st.recommended.tag) }

    var body: some View {
        GuidePage(plain: "Free AI ", italic: "on this Mac",
                  lead: "Ollama runs an AI model on your Mac. No account, no subscription, nothing leaves the Mac. Hush uses it for summaries, and on Macs with 16 GB or more also for live answers.") {
            GuideStep(n: 1, done: st.installed, title: "Install Ollama", detail: st.installed ? "Installed." : "Free download from ollama.com (about 200 MB).") {
                if !st.installed {
                    Button("Download Ollama") { NSWorkspace.shared.open(URL(string: "https://ollama.com/download/mac")!) }.buttonStyle(FilledButton(bg: Theme.indigo))
                    if Shell.which("brew") != nil { copyButton("brew install ollama") }
                }
            }
            GuideStep(n: 2, done: st.running, title: "Start Ollama", detail: st.running ? "Running." : "It runs in the background after you open it once.") {
                if st.installed && !st.running { Button("Start Ollama") { st.start() }.buttonStyle(FilledButton(bg: Theme.indigo)) }
            }
            GuideStep(n: 3, done: st.hasModel, title: "Download a model: \(st.recommended.tag) (\(st.recommended.size))",
                      detail: st.pullProgress?.text ?? (st.pulling ? "Downloading…" : st.pullLine.isEmpty ? st.recommended.note : st.pullLine),
                      progress: st.pulling ? (st.pullProgress?.fraction ?? 0) : nil) {
                if st.running && !st.hasModel && !st.pulling { Button("Download") { st.pull() }.buttonStyle(FilledButton(bg: Theme.indigo)) }
            }
            GuideStep(n: 4, done: inUse && st.testResult != .testing && !isFailed, title: "Use it in Hush",
                      detail: st.testResult.text ?? (inUse ? "Hush uses Ollama now." : "Switches Hush's AI to Ollama and runs a short test."), detailOK: st.testResult.passed) {
                if st.hasModel && (!inUse || isFailed) { Button("Use Ollama") { useOllama() }.buttonStyle(FilledButton(bg: Theme.ink)) }
            }
            guideNote("Want better answers? Claude Code or an API key gives stronger summaries. You can switch any time in Settings → AI.")
            HStack { Spacer(); Button("Check again") { st.refresh() }.buttonStyle(OutlineButton()) }
        }
        .onAppear { st.refresh() }
    }

    var isFailed: Bool { if case .failed = st.testResult { return true }; return false }

    func useOllama() {
        model.config.provider = .openAICompatible
        model.config.openAIBaseURL = "http://127.0.0.1:11434/v1"
        model.config.model = st.recommended.tag
        // On small Macs keep live answers on the notes file (no local AI next to live speech-to-text).
        model.config.prompterProvider = st.ramGB >= 16 ? nil : ProviderKind.none
        model.saveConfig()
        st.testResult = .testing
        runAITest(model.config, name: "Ollama", fast: false) { OllamaGuideState.shared.testResult = $0 }
    }
}
