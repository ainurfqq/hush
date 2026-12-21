import SwiftUI
import AppKit

/// "Google Gemini, free key": get a free key in Google AI Studio, paste it, switch Hush to Gemini and run a short test.
final class GeminiGuideState: ObservableObject {
    static let shared = GeminiGuideState()
    @Published var key = ""
    @Published var hasKey = false   // read in refresh(), off the main thread: a Keychain prompt must not block launch
    @Published var testResult = AITestResult.none
    func refresh() {
        guard !OnboardingQA.frozen else { return }
        DispatchQueue.global().async { let h = Keychain.get("gemini") != nil; DispatchQueue.main.async { self.hasKey = h } }
    }
    /// Keeps the pasted key in the Keychain (the in-memory fake under --qa with HUSH_QA_FAKE_KEYCHAIN=1).
    func save() {
        Keychain.set("gemini", key.trimmingCharacters(in: .whitespacesAndNewlines)); key = ""
        hasKey = Keychain.get("gemini") != nil
    }
}

struct GeminiGuideView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var st = GeminiGuideState.shared
    var inUse: Bool { model.config.provider == .gemini }

    static let privacyNote = "Free tier: Google may use the text Hush sends (meeting transcripts, your notes file) to improve its products. A paid Gemini key does not. Audio never leaves your Mac. For fully private AI, use Ollama."

    var body: some View {
        GuidePage(plain: "Free AI with ", italic: "Gemini",
                  lead: "Google gives a free API key in AI Studio. Hush uses it for summaries and live answers. Answers stream in, so the prompter shows the first words quickly.") {
            HStack(alignment: .top, spacing: Theme.Space.s10) {
                Image(systemName: "exclamationmark.shield").font(Theme.symbol(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink2)
                Text(Self.privacyNote).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Space.s12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.chip, in: RoundedRectangle(cornerRadius: Theme.Radius.button))

            GuideStep(n: 1, done: st.hasKey, title: "Get a free API key",
                      detail: st.hasKey ? "Key saved in the macOS Keychain." : "Sign in with a Google account, click “Create API key”, then copy it.") {
                if !st.hasKey { Button("Open Google AI Studio") { NSWorkspace.shared.open(URL(string: Gemini.keyPage)!) }.buttonStyle(FilledButton(bg: Theme.indigo)) }
            }
            GuideStep(n: 2, done: st.hasKey, title: "Paste the key", detail: "Hush keeps it in the macOS Keychain, never in a file.") {
                SecureField("API key", text: $st.key)
                    .textFieldStyle(.plain).font(Theme.ui(Theme.TextSize.bodyS))
                    .padding(.horizontal, Theme.Space.s10).frame(width: 300, height: 34)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.input))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.input).stroke(Theme.line))
                Button("Save key") { st.save() }
                    .buttonStyle(OutlineButton()).disabled(st.key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            GuideStep(n: 3, done: inUse && st.testResult.passed, title: "Use it in Hush",
                      detail: st.testResult.text ?? "Switches Hush's AI to Gemini (\(Gemini.defaultModel)) and runs a short test.", detailOK: st.testResult.passed) {
                if st.hasKey { Button("Use Gemini") { use() }.buttonStyle(FilledButton(bg: Theme.ink)).disabled(st.testResult == .testing) }
            }
            guideNote("Google shows your free limits in AI Studio. When a limit is reached, Hush falls back to your notes file for live answers.")
        }
        .onAppear { st.refresh() }
    }

    func use() {
        model.config.provider = .gemini
        model.config.model = Gemini.defaultModel
        model.config.prompterProvider = nil; model.config.prompterModel = ""
        model.saveConfig()
        st.testResult = .testing
        runAITest(model.config, name: "Gemini", fast: true) { GeminiGuideState.shared.testResult = $0 }
    }
}
