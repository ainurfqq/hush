import SwiftUI
import AppKit
import AVFoundation

// MARK: first run

final class SetupState: ObservableObject {
    static let shared = SetupState()
    @Published var engines = false
    @Published var enginesDetail = ""
    @Published var mic = false
    @Published var callAudioTried = false
    @Published var downloading = false
    @Published var downloadLine = ""

    /// Runs the bundled fetch-engines.sh (pinned SHA-256) and shows its newest line.
    func downloadModels() {
        guard !downloading, let script = Bundle.main.resourceURL?.appendingPathComponent("fetch-engines.sh").path else { return }
        downloading = true; downloadLine = "Starting…"
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = [script]
        var env = ProcessInfo.processInfo.environment; env["PATH"] = Shell.searchDirs.joined(separator: ":"); p.environment = env
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { h in
            let s = String(decoding: h.availableData, as: UTF8.self)
            if let last = s.components(separatedBy: CharacterSet(charactersIn: "\r\n")).map({ $0.trimmingCharacters(in: .whitespaces) }).last(where: { !$0.isEmpty }) {
                DispatchQueue.main.async { self.downloadLine = String(last.suffix(90)) }
            }
        }
        p.terminationHandler = { proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                self.downloading = false
                if proc.terminationStatus != 0 { self.downloadLine = "Download failed. Check the internet connection and try again." }
                self.refresh()
            }
        }
        do { try p.run() } catch { downloading = false; downloadLine = "Could not start the download: \(error.localizedDescription)" }
    }
    func refresh() {
        let checks = Engines.check()
        engines = checks.allSatisfy { $0.1 }
        enginesDetail = engines ? "whisper.cpp + speaker models · checked" : "Missing: " + checks.filter { !$0.1 }.map(\.0).joined(separator: ", ") + ". " + Engines.setupHint
        mic = AVCaptureDeviceAuthorized()
        callAudioTried = Store.all().contains { $0.source == "live" }
    }
}

func AVCaptureDeviceAuthorized() -> Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }


// MARK: settings

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var apiKey: String { model.settingsKey }

    var body: some View {
        Form {
            Section("AI") {
                AIChoiceCards()
                Button("Open the welcome guide again") { OnboardingState.shared.step = 0; model.openWindowAction?("setup") }.buttonStyle(LinkStyle())
            }
            Section("AI provider details") {
                Picker("Provider", selection: $model.config.provider) {
                    ForEach(ProviderKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                TextField("Model", text: $model.config.model, prompt: Text("default"))
                TextField("Faster model for the prompter", text: $model.config.prompterModel, prompt: Text("optional, e.g. haiku"))
                if model.config.provider == .openAICompatible {
                    TextField("Base URL", text: $model.config.openAIBaseURL, prompt: Text("http://127.0.0.1:11434/v1"))
                }
                if model.config.provider == .claudeCLI {
                    TextField("claude command", text: $model.config.claudePath, prompt: Text("found automatically"))
                    TextField("Claude settings folder", text: $model.config.claudeConfigDir, prompt: Text("from your shell (CLAUDE_CONFIG_DIR)"))
                }
                if model.config.provider == .codexCLI {
                    TextField("codex command", text: $model.config.codexPath, prompt: Text("found automatically"))
                    TextField("Codex folder", text: $model.config.codexHome, prompt: Text("~/.codex (CODEX_HOME)"))
                    Text("Uses your Codex login (run `codex login` once). Works with a free ChatGPT account using the gpt-6-luna model; Hush switches to it automatically if your plan does not allow the default model.")
                        .font(Theme.ui(10)).foregroundStyle(.secondary)
                }
                if [.openAICompatible, .anthropic, .gemini].contains(model.config.provider) {
                    SecureField("API key", text: $model.settingsKey, prompt: Text("stored in the macOS Keychain"))
                    Button("Save key") {
                        Keychain.set(model.config.provider == .anthropic ? "anthropic" : model.config.provider == .gemini ? "gemini" : "openai", apiKey)
                        model.settingsKey = ""; model.settingsTest = "Key saved to Keychain."
                    }
                }
                if model.config.provider == .gemini {
                    Text(GeminiGuideView.privacyNote).font(Theme.ui(10)).foregroundStyle(.secondary)
                }
                Button("Set up free AI on this Mac (Ollama)…") { model.openWindowAction?("ollama") }.buttonStyle(LinkStyle())
                HStack {
                    Button("Test") { test() }.buttonStyle(OutlineButton())
                    Text(model.settingsTest).font(Theme.ui(10)).foregroundStyle(.secondary).lineLimit(2)
                }
                Toggle("Hide passwords, keys and card/ID numbers before sending", isOn: $model.config.maskSecrets)
                Text("Only transcript text you summarize or ask about is sent to this provider. Audio never leaves your Mac.")
                    .font(Theme.ui(10)).foregroundStyle(.secondary)
            }
            Section("Prompter") {
                Picker("Prompter style", selection: $model.config.prompterStyle) {
                    Text("Notch bar (while recording)").tag("notch")
                    Text("Floating panel").tag("panel")
                }
                Picker("Prompter AI", selection: $model.config.prompterProvider) {
                    Text("Same as summaries").tag(ProviderKind?.none)
                    ForEach(ProviderKind.allCases.filter { $0 != .none }, id: \.self) { Text($0.label).tag(ProviderKind?.some($0)) }
                }
                Text("Tip: a local Ollama model answers in about 2 s; Claude Code CLI in about 5-7 s but writes better answers.").font(Theme.ui(10)).foregroundStyle(.secondary)
                Toggle("Answer questions from others automatically", isOn: $model.config.prompterAutoAnswer)
                Slider(value: Binding(get: { model.config.prompterOpacity }, set: { model.setOpacity($0) }), in: 0.3...1) { Text("Opacity") }
                TextField("Your name", text: $model.config.userName, prompt: Text("used in the prompter"))
                HStack {
                    TextField("Context notes file", text: $model.config.contextFile, prompt: Text("CV, product facts… (.txt)"))
                    Button("Choose…") {
                        let p = NSOpenPanel(); p.allowedContentTypes = [.plainText, .text]
                        if p.runModal() == .OK, let u = p.url { model.config.contextFile = u.path }
                    }
                }
                Text("⌃⌥H show/hide · ⌃⌥A answer last question · ⌃⌥R start/stop recording").font(Theme.ui(10)).foregroundStyle(.secondary)
            }
            Section("Transcription (on this Mac)") {
                Picker("Model", selection: $model.config.asrModel) {
                    Text("Large v3 turbo (best, 574 MB)").tag("ggml-large-v3-turbo-q5_0.bin")
                    Text("Small (faster, 190 MB)").tag("ggml-small-q5_1.bin")
                }
                Picker("Live model (captions + prompter)", selection: $model.config.liveAsrModel) {
                    Text("Small (fast, recommended on 8 GB Macs)").tag("ggml-small-q5_1.bin")
                    Text("Same as final transcript (slower, more accurate)").tag("")
                }
                Toggle("Show rough text while people speak", isOn: $model.config.livePartials)
                Text("Grey text appears about 2 s after someone starts to speak, then the final text replaces it. Off: text shows when a phrase ends. Takes effect at the next recording.")
                    .font(Theme.ui(10)).foregroundStyle(.secondary)
                Picker("Language", selection: $model.config.language) {
                    Text("Auto (mixed languages)").tag("auto"); Text("Indonesian").tag("id"); Text("English").tag("en")
                }
                if model.config.language == "auto" {
                    HStack(spacing: 14) {
                        Text("Languages in your meetings").foregroundStyle(.secondary)
                        Spacer()
                        ForEach([("id", "Indonesian"), ("en", "English"), ("jw", "Javanese")], id: \.0) { code, name in
                            Toggle(name, isOn: Binding(
                                get: { model.config.languages.contains(code) },
                                set: { on in
                                    if on { if !model.config.languages.contains(code) { model.config.languages.append(code) } }
                                    else if model.config.languages.count > 1 { model.config.languages.removeAll { $0 == code } }
                                }))
                            .toggleStyle(.checkbox)
                        }
                    }
                    Text("Hush only keeps these languages. Lines it guesses as another language are transcribed again. Javanese is less accurate than Indonesian.")
                        .font(Theme.ui(10)).foregroundStyle(.secondary)
                }
                TextField("Names and words", text: $model.config.vocabulary, prompt: Text("e.g. Kartika, Tokobaru, Lumio"), axis: .vertical)
                    .lineLimit(2...4)
                Text("Hush spells these the way you write them. With a list, the transcript after the meeting takes longer.")
                    .font(Theme.ui(10)).foregroundStyle(.secondary)
                Text("Meetings are stored in \(Paths.meetings.path)").font(Theme.ui(10)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Section("Consent") {
                Text(model.consentMessage).font(Theme.ui(12))
                Button("Copy consent message") { model.copyConsent() }
                Text("You are responsible for telling people they are being recorded and for following the rules of each meeting, interview or exam.")
                    .font(Theme.ui(10)).foregroundStyle(.secondary)
            }
            HStack { Spacer(); SaveButton { model.saveConfig() }.keyboardShortcut(.defaultAction) }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .tint(Theme.indigo)
        .frame(width: 560, height: 680)
        .onDisappear { model.saveConfig() }
    }

    func test() {
        model.saveConfig()
        model.settingsTest = "Testing…"
        let cfg = model.config
        DispatchQueue.global().async {
            let r: String
            if let p = AI.provider(cfg) {
                let t0 = Date()
                do { let a = try p.complete(system: "Reply with one short sentence.", user: "Say hello in Indonesian.", fast: true)
                     r = String(format: "OK in %.1f s: %@", Date().timeIntervalSince(t0), a) }
                catch { r = "Failed: \(error)" }
            } else { r = "No provider: summaries use local rules." }
            DispatchQueue.main.async { model.settingsTest = r }
        }
    }
}
