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
    /// `then` runs after a successful download.
    func downloadModels(then: (() -> Void)? = nil) {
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
                if proc.terminationStatus == 0 { then?() }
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

final class SettingsUIState: ObservableObject {
    @Published var choosingAI = false
    @Published var showAdvanced = false
    @Published var calendarAccess: CalendarService.Access?
}

/// Settings, as in the Cape row "Settings, every section": Notes, AI, Prompter, Transcription, Consent.
/// An indigo bar on the left marks a row that is new or moved here from the first run.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ai = AIChoices.shared
    @StateObject private var ui = SettingsUIState()
    var apiKey: String { model.settingsKey }

    var body: some View {
        ScrollViewReader { proxy in ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                notes
                aiSection
                prompter.id("prompter")
                transcription.id("transcription")
                consent.id("consent")
                HStack {
                    Button("Open the welcome guide again") { OnboardingState.shared.step = 0; model.openWindowAction?("setup") }
                        .buttonStyle(LinkStyle()).font(Theme.ui(13))
                    Spacer()
                    SaveButton { model.saveConfig() }.keyboardShortcut(.defaultAction)
                }
                .padding(.top, Theme.Space.s12)
            }
            .padding(.horizontal, Theme.Space.s20).padding(.vertical, Theme.Space.s16)
        }
        .onAppear {   // QA screenshots of the lower sections
            if let id = QA.env("HUSH_QA_SETTINGS_SCROLL") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo(id, anchor: .top) } }
        } }
        .textFieldStyle(.roundedBorder)
        .background(Theme.paper)
        .tint(Theme.indigo)
        .frame(width: 560, height: 720)
        .sheet(isPresented: $ui.choosingAI) { aiChooser }
        .onAppear {
            ai.refresh()
            switch QA.env("HUSH_QA_SETTINGS_OPEN") {   // QA screenshots
            case "advanced": ui.showAdvanced = true
            case "choose": ui.choosingAI = true
            default: break
            }
            if model.config.calendarNames { ui.calendarAccess = CalendarService.shared.access }   // reads the state, never asks
        }
        .onDisappear { model.saveConfig() }
    }

    // MARK: Notes

    var notes: some View {
        SettingsSection(title: "Notes", caption: "One language for the summary, “What did I miss?” and prompter answers. Follow meeting uses the language spoken most.") {
            SettingsRow(label: "Notes language", marked: true) {
                HStack(spacing: Theme.Space.s4) {
                    ForEach(NotesLanguage.choices, id: \.code) { c in
                        SegmentButton(title: c.label, on: model.config.notesLanguage == c.code) { model.config.notesLanguage = c.code; model.saveConfig() }
                    }
                }
                .frame(width: 290)
                .padding(Theme.Space.s3).background(Theme.chip, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .accessibilityElement(children: .contain).accessibilityLabel("Notes language")
            }
            RowDivider()
            SettingsRow(label: "Suggest speaker names from Calendar", marked: true) {
                calendarState
                Toggle("", isOn: Binding(get: { model.config.calendarNames }, set: setCalendar)).toggleStyle(.switch).labelsHidden()
            }
        }
    }

    @ViewBuilder var calendarState: some View {
        if model.config.calendarNames, let a = ui.calendarAccess {
            switch a {
            case .allowed: Pill(text: "Access allowed", fg: Theme.ok, bg: Theme.okSoft)
            case .denied:
                Pill(text: "Access off", fg: Theme.warningTitle, bg: Theme.warningBg)
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                }.buttonStyle(LinkStyle()).font(Theme.ui(12))
            case .notAsked: Pill(text: "Not asked yet", fg: Theme.ink2, bg: Theme.chip)
            }
        }
    }

    /// Turning it on is the only moment Hush asks for Calendar access.
    func setCalendar(_ on: Bool) {
        model.config.calendarNames = on; model.saveConfig()
        guard on else { return }
        CalendarService.shared.requestAccess { ui.calendarAccess = $0 }
    }

    // MARK: AI

    /// The current pick, named as on the choice cards.
    var pick: (title: String, badge: String?, found: Bool) {
        switch model.config.provider {
        case .claudeCLI: return ("Claude Code", "Best quality", ai.claude)
        case .codexCLI: return ("Free ChatGPT account (Codex)", "Free", ai.codex)
        case .gemini: return ("Free Google Gemini", "Free · fast", ai.gemini)
        case .openAICompatible:
            return ["127.0.0.1", "localhost"].contains(URL(string: model.config.openAIBaseURL)?.host ?? "")
                ? ("Free on this Mac (Ollama)", "Fully private", ai.ollama) : ("OpenAI-compatible server", nil, false)
        case .anthropic: return ("Anthropic API", nil, false)
        case .none: return ("Without AI", nil, false)
        }
    }

    var aiCaption: String {
        model.config.provider == .none
            ? "Summaries use local rules. Audio never leaves your Mac. “Change…” opens the five choice cards from the first run."
            : "Only text you summarize or ask about goes to \(pick.title). Audio never leaves your Mac. “Change…” opens the five choice cards from the first run."
    }

    var aiSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            SettingsSection(title: "AI", caption: aiCaption) {
                SettingsRow(marked: true) {
                    HStack(spacing: Theme.Space.s6) {
                        Text(pick.title).font(Theme.ui(13))
                        if let b = pick.badge { Pill(text: b, fg: Theme.indigo, bg: Theme.indigoSoft) }
                        if pick.found { Pill(text: "Found on this Mac", fg: Theme.ok, bg: Theme.okSoft) }
                    }
                } trailing: {
                    Button("Change…") { ui.choosingAI = true }.buttonStyle(OutlineButton())
                }
                RowDivider()
                SettingsRow {
                    Button("Test") { test() }.buttonStyle(OutlineButton())
                } trailing: {
                    Text(model.settingsTest).font(Theme.ui(12)).foregroundStyle(Theme.ink3).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                RowDivider()
                SettingsRow(label: "Hide passwords, keys and card/ID numbers before sending", marked: true) {
                    Toggle("", isOn: $model.config.maskSecrets).toggleStyle(.switch).labelsHidden()
                }
            }
            Button { withAnimation(.easeOut(duration: 0.15)) { ui.showAdvanced.toggle() } } label: {
                HStack(spacing: Theme.Space.s6) {
                    Image(systemName: ui.showAdvanced ? "chevron.down" : "chevron.right").font(Theme.symbol(10, .semibold))
                    Text("Advanced AI settings").font(Theme.ui(13, .medium))
                }.foregroundStyle(Theme.ink2).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, Theme.Space.s4)
            if ui.showAdvanced { advanced }
        }
    }

    var advanced: some View {
        SettingsSection(title: nil, caption: nil) {
            SettingsRow(label: "Provider") {
                Picker("", selection: $model.config.provider) {
                    ForEach(ProviderKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().frame(width: Self.field, alignment: .trailing)
            }
            RowDivider()
            SettingsRow(label: "Model") { field($model.config.model, "default") }
            RowDivider()
            SettingsRow(label: "Faster model for the prompter") { field($model.config.prompterModel, "optional, e.g. haiku") }
            RowDivider()
            SettingsRow(label: "Prompter AI") {
                Picker("", selection: $model.config.prompterProvider) {
                    Text("Same as summaries").tag(ProviderKind?.none)
                    ForEach(ProviderKind.allCases.filter { $0 != .none }, id: \.self) { Text($0.label).tag(ProviderKind?.some($0)) }
                }.labelsHidden().frame(width: Self.field, alignment: .trailing)
            }
            providerRows
            RowDivider()
            SettingsRow {
                Button("Set up free AI on this Mac (Ollama)…") { model.openWindowAction?("ollama") }.buttonStyle(LinkStyle()).font(Theme.ui(13))
            } trailing: { EmptyView() }
        }
    }

    @ViewBuilder var providerRows: some View {
        let p = model.config.provider
        if p == .openAICompatible {
            RowDivider()
            SettingsRow(label: "Base URL") { field($model.config.openAIBaseURL, "http://127.0.0.1:11434/v1") }
        }
        if p == .claudeCLI {
            RowDivider()
            SettingsRow(label: "claude command") { field($model.config.claudePath, "found automatically") }
            RowDivider()
            SettingsRow(label: "Claude settings folder") { field($model.config.claudeConfigDir, "from your shell") }
        }
        if p == .codexCLI {
            RowDivider()
            SettingsRow(label: "codex command") { field($model.config.codexPath, "found automatically") }
            RowDivider()
            SettingsRow(label: "Codex folder") { field($model.config.codexHome, "~/.codex (CODEX_HOME)") }
            RowDivider()
            Caption(text: "Uses your Codex login (run `codex login` once). Works with a free ChatGPT account using the gpt-6-luna model; Hush switches to it automatically if your plan does not allow the default model.")
                .padding(.horizontal, Theme.Space.s14).padding(.vertical, Theme.Space.s8)
        }
        if [.openAICompatible, .anthropic, .gemini].contains(p) {
            RowDivider()
            SettingsRow(label: "API key") {
                SecureField("", text: $model.settingsKey, prompt: Text("stored in the macOS Keychain")).frame(width: Self.field - 90)
                Button("Save key") {
                    Keychain.set(p == .anthropic ? "anthropic" : p == .gemini ? "gemini" : "openai", apiKey)
                    model.settingsKey = ""; model.settingsTest = "Key saved to Keychain."
                }.buttonStyle(OutlineButton())
            }
        }
        if p == .gemini {
            RowDivider()
            Caption(text: GeminiGuideView.privacyNote).padding(.horizontal, Theme.Space.s14).padding(.vertical, Theme.Space.s8)
        }
    }

    var aiChooser: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s14) {
            Text("Choose the AI").font(Theme.serif(26))
            ScrollView { AIChoiceCards().padding(Theme.Space.s2) }
            HStack { Spacer(); Button("Done") { ui.choosingAI = false }.buttonStyle(FilledButton(bg: Theme.indigo)).keyboardShortcut(.defaultAction) }
        }
        .padding(Theme.Space.s20)
        .frame(width: 520, height: 620)
        .background(Theme.paper)
        .environmentObject(model)
    }

    // MARK: Prompter

    var prompter: some View {
        SettingsSection(title: "Prompter", caption: "⌃⌥H show or hide · ⌃⌥A answer the last question · ⌃⌥R start or stop recording. A local Ollama model answers in about 2 s, Claude Code in 5-7 s.") {
            SettingsRow(label: "Prompter style") {
                Picker("", selection: $model.config.prompterStyle) {
                    Text("Notch bar (while recording)").tag("notch")
                    Text("Floating panel").tag("panel")
                }.labelsHidden().frame(width: Self.field, alignment: .trailing)
            }
            RowDivider()
            SettingsRow(label: "Hidden from screen sharing", marked: true) { hiddenState }
            RowDivider()
            SettingsRow(label: "Answer questions from others automatically") {
                Toggle("", isOn: $model.config.prompterAutoAnswer).toggleStyle(.switch).labelsHidden()
            }
            RowDivider()
            SettingsRow(label: "Floating panel opacity") {
                Slider(value: Binding(get: { model.config.prompterOpacity }, set: { model.setOpacity($0) }), in: 0.3...1).frame(width: Self.field)
            }
            RowDivider()
            SettingsRow(label: "Your name") { field($model.config.userName, "used in the prompter") }
            RowDivider()
            SettingsRow(label: "My prepared answers") {
                if !model.config.contextFile.isEmpty {
                    Text((model.config.contextFile as NSString).lastPathComponent).font(Theme.ui(12)).foregroundStyle(Theme.ink3).lineLimit(1)
                    Button("Open") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: (model.config.contextFile as NSString).expandingTildeInPath))
                    }.buttonStyle(OutlineButton())
                }
                Button("Choose…") {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.plainText, .text]
                    if p.runModal() == .OK, let u = p.url { model.config.contextFile = u.path; model.saveConfig() }
                }.buttonStyle(OutlineButton())
            }
        }
    }

    /// The saved screen-share check ("hidden|15 Dec 2026"), a check in progress, or a button to run one.
    @ViewBuilder var hiddenState: some View {
        let parts = model.config.lastHiddenCheck.split(separator: "|").map(String.init)
        let day = parts.count == 2 ? parts[1].split(separator: " ").prefix(2).joined(separator: " ") : ""
        if model.needsScreenPermission {
            Text("Needs Screen Recording permission").font(Theme.ui(12)).foregroundStyle(Theme.ink3)
            Button("Open Settings") { model.openScreenRecordingSettings() }.buttonStyle(LinkStyle()).font(Theme.ui(13))
        } else if let h = model.hiddenCheck, h.hasPrefix("Checking") {
            Text(h).font(Theme.ui(12)).foregroundStyle(Theme.ink3).lineLimit(1)
        } else if parts.count == 2 {
            if parts[0] == "hidden" { Pill(text: "Hidden · \(day)", fg: Theme.ok, bg: Theme.okSoft) }
            else { Pill(text: "Visible · \(day)", fg: Theme.warningTitle, bg: Theme.warningBg) }
            Button("Check again") { model.checkPrompterHidden() }.buttonStyle(LinkStyle()).font(Theme.ui(13))
        } else {
            if let h = model.hiddenCheck { Text(h).font(Theme.ui(12)).foregroundStyle(Theme.ink3).lineLimit(2) }
            Button("Check now") { model.checkPrompterHidden() }.buttonStyle(LinkStyle()).font(Theme.ui(13))
        }
    }

    // MARK: Transcription

    var transcription: some View {
        SettingsSection(title: "Transcription (on this Mac)", caption: nil) {
            SettingsRow(label: "Spoken languages") {
                Picker("", selection: $model.config.language) {
                    Text("Auto (mixed languages)").tag("auto"); Text("Indonesian").tag("id"); Text("English").tag("en")
                }.labelsHidden().frame(width: Self.field, alignment: .trailing)
            }
            if model.config.language == "auto" {
                RowDivider()
                SettingsRow(label: "Languages in your meetings", secondary: true) {
                    ForEach([("id", "Indonesian"), ("en", "English"), ("jw", "Javanese")], id: \.0) { code, name in
                        Toggle(name, isOn: Binding(
                            get: { model.config.languages.contains(code) },
                            set: { on in
                                if on { if !model.config.languages.contains(code) { model.config.languages.append(code) } }
                                else if model.config.languages.count > 1 { model.config.languages.removeAll { $0 == code } }
                            }))
                        .toggleStyle(.checkbox).font(Theme.ui(13))
                    }
                }
            }
            RowDivider()
            SettingsRow(label: "Names and words") {
                TextField("", text: $model.config.vocabulary, prompt: Text("e.g. Kartika, Tokobaru, Lumio"), axis: .vertical)
                    .lineLimit(1...3).frame(width: Self.field)
            }
            RowDivider()
            SettingsRow(label: "After-meeting model") {
                Picker("", selection: $model.config.asrModel) {
                    Text("Large v3 turbo (best, 574 MB)").tag("ggml-large-v3-turbo-q5_0.bin")
                    Text("Small (faster, 190 MB)").tag("ggml-small-q5_1.bin")
                }.labelsHidden().frame(width: Self.field, alignment: .trailing)
            }
            RowDivider()
            SettingsRow(label: "Live model (captions + prompter)") {
                Picker("", selection: $model.config.liveAsrModel) {
                    Text("Small (fast, 8 GB Macs)").tag("ggml-small-q5_1.bin")
                    Text("Same as after the meeting (slower)").tag("")
                }.labelsHidden().frame(width: Self.field, alignment: .trailing)
            }
            RowDivider()
            SettingsRow(label: "Show rough text while people speak") {
                Toggle("", isOn: $model.config.livePartials).toggleStyle(.switch).labelsHidden()
            }
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.s4) {
                Caption(text: "Rough text: grey words appear about 2 s after someone starts to speak, then the final text replaces them. Takes effect at the next recording.")
                Caption(text: "Hush keeps only the languages you tick; Javanese is less accurate. A names list makes the transcript after the meeting take longer.")
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s6) {
                    Text("Meetings are stored in \(Paths.meetings.path)").font(Theme.ui(11)).foregroundStyle(Theme.ink3).textSelection(.enabled)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Paths.meetings]) }
                        .buttonStyle(LinkStyle()).font(Theme.ui(11))
                }
            }
        }
    }

    // MARK: Consent

    var consent: some View {
        SettingsSection(title: "Consent", caption: "You are responsible for telling people they are being recorded and for following the rules of each meeting, interview or exam.") {
            VStack(alignment: .leading, spacing: Theme.Space.s12) {
                Text(model.consentMessage).font(Theme.ui(13)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Button("Copy consent message") { model.copyConsent() }.buttonStyle(OutlineButton())
            }
            .padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: parts

    static let field: CGFloat = 220

    func field(_ text: Binding<String>, _ prompt: String) -> some View {
        TextField("", text: text, prompt: Text(prompt)).frame(width: Self.field)
    }

    func test() {
        model.saveConfig()
        model.settingsTest = "Testing…"
        let cfg = model.config
        DispatchQueue.global().async {
            let r: String
            if let p = AI.provider(cfg) {
                let t0 = Date()
                do { _ = try p.complete(system: "Reply with one short sentence.", user: "Say hello in Indonesian.", fast: true)
                     r = String(format: "Works: answered in %.1f s.", Date().timeIntervalSince(t0)) }
                catch { r = "Did not work: \(error)" }
            } else { r = "No AI: summaries use local rules." }
            DispatchQueue.main.async { model.settingsTest = r }
        }
    }
}

/// A titled group of rows on one card, with an optional caption under it.
private struct SettingsSection<Content: View, Footer: View>: View {
    let title: String?
    let caption: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            if let title { Text(title).font(Theme.ui(13, .semibold)).foregroundStyle(Theme.ink2).padding(.top, Theme.Space.s12) }
            VStack(spacing: 0) { content }
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.line))
            if let caption { Caption(text: caption) }
            footer
        }
    }
}

extension SettingsSection where Footer == EmptyView {
    init(title: String?, caption: String?, @ViewBuilder content: () -> Content) {
        self.init(title: title, caption: caption, content: content, footer: { EmptyView() })
    }
}

/// One settings row: label on the left, controls on the right. `marked` = the indigo bar of a new or moved row.
private struct SettingsRow<Leading: View, Trailing: View>: View {
    var marked = false
    var secondary = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Space.s10) {
            leading
            Spacer(minLength: Theme.Space.s8)
            trailing
        }
        .padding(.horizontal, Theme.Space.s14).padding(.vertical, Theme.Space.s8)
        .frame(minHeight: 46)
        .overlay(alignment: .leading) { if marked { Rectangle().fill(Theme.indigo).frame(width: Theme.Space.s3) } }
    }
}

extension SettingsRow where Leading == SettingsLabel {
    init(label: String, marked: Bool = false, secondary: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.init(marked: marked, secondary: secondary, leading: { SettingsLabel(text: label, secondary: secondary) }, trailing: trailing)
    }
}

private struct SettingsLabel: View {
    let text: String
    var secondary = false
    var body: some View {
        Text(text).font(Theme.ui(13)).foregroundStyle(secondary ? Theme.ink3 : Theme.ink).fixedSize(horizontal: false, vertical: true)
    }
}

private struct RowDivider: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

private struct Caption: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.ui(11)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
    }
}
