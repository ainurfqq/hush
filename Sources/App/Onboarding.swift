import SwiftUI
import AppKit
import AVFoundation

// MARK: - first run (re-openable from Settings)
// Step 1 "Get ready" (page 0): the mic and call-audio checks, then Start.
// Optional step 2 "AI and prompter": the AI list (page 1), then the prompter (page 2), then Done.
// The speech files download in the background; the consent reminder and the tips live in the menu bar.

final class OnboardingState: ObservableObject {
    static let shared = OnboardingState()
    @Published var step = 0          // page: 0 checks, 1 AI, 2 prompter
}

/// Records 10 seconds of call + mic so macOS asks for permissions before the first real meeting.
final class PermissionTest: ObservableObject {
    static let shared = PermissionTest()
    @Published var running = false
    @Published var secondsLeft = 0
    @Published var micPeak: Float = 0
    @Published var sysPeak: Float = 0
    @Published var micLevel: Float = 0      // live, for the level bars while the test runs
    @Published var sysLevel: Float = 0
    @Published var done = false
    @Published var error: String?
    private var rec: Recorder?

    var heardMic: Bool { micPeak > 0.01 }
    var heardCall: Bool { sysPeak > 0.005 }

    func run() {
        guard !running else { return }
        error = nil; done = false; micPeak = 0; sysPeak = 0
        MicCapture.requestAccess { ok in
            guard ok else { self.objectWillChange.send(); return }   // the mic card shows "turned off" from the permission itself
            do {
                let r = try Recorder(mode: .call, title: "Hush setup test")
                r.onLevels = { m, s in DispatchQueue.main.async {   // the shared test object lives as long as the app
                    self.micLevel = m; self.sysLevel = s; self.micPeak = max(self.micPeak, m); self.sysPeak = max(self.sysPeak, s)
                } }
                try r.start(warmASR: false)
                self.rec = r; self.running = true; self.secondsLeft = 10
                self.tick()
            } catch { self.error = "\(error)" }
        }
    }

    private func tick() {
        guard running else { return }
        if secondsLeft <= 0 { finish(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.secondsLeft -= 1; self.tick() }
    }

    private func finish() {
        if let m = rec?.stop() { try? Store.delete(m.id) }     // a test, not a meeting
        rec = nil; running = false; done = true
    }
}

struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismissWindow) var dismissWindow
    @ObservedObject var ob = OnboardingState.shared
    @ObservedObject var setup = SetupState.shared
    @ObservedObject var perm = PermissionTest.shared

    var page: Int { min(max(ob.step, 0), 2) }

    var body: some View {
        VStack(spacing: 0) {
            progress
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.s16) {
                    switch page {
                    case 0: getReady
                    case 1: aiChoice
                    default: prompter
                    }
                }
                .padding(.horizontal, Theme.Space.s32).padding(.top, Theme.Space.s16).padding(.bottom, Theme.Space.s24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            footer.padding(.horizontal, Theme.Space.s32).padding(.vertical, Theme.Space.s14)
        }
        .frame(width: 640, height: 640)
        .background(Theme.panel).tint(Theme.indigo)
        .onAppear {
            guard !OnboardingQA.frozen else { return }
            setup.refresh(); AIChoices.shared.refresh()
            // Speech files download quietly while the user runs the checks (QA runs with -- flags never download).
            if !setup.engines && !setup.downloading && !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) { setup.downloadModels() }
        }
    }

    // MARK: frame

    var progress: some View {
        HStack(spacing: Theme.Space.s8) {
            stepLabel("Get ready", on: page == 0, reached: true)
            Rectangle().fill(Theme.line).frame(width: 24, height: 1)
            stepLabel("Optional: AI and prompter", on: page > 0, reached: page > 0)
            Spacer()
        }
        .padding(.horizontal, Theme.Space.s32).padding(.top, Theme.Space.s22).padding(.bottom, Theme.Space.s8)
    }

    func stepLabel(_ name: String, on: Bool, reached: Bool) -> some View {
        HStack(spacing: Theme.Space.s6) {
            Circle().fill(reached ? Theme.indigo : Theme.line).frame(width: 8, height: 8)
            Text(name).font(Theme.ui(Theme.TextSize.small, on ? .semibold : .regular)).foregroundStyle(on ? Theme.ink : Theme.ink3)
        }
    }

    @ViewBuilder var footer: some View {
        HStack(spacing: Theme.Space.s12) {
            switch page {
            case 0:
                Button("Set up AI and the prompter now") { ob.step = 1 }.buttonStyle(LinkStyle(color: Theme.ink3)).font(Theme.ui(Theme.TextSize.small))
                Spacer()
                Button { finish() } label: { big("Start") }.buttonStyle(FilledButton(bg: Theme.indigo)).disabled(perm.running)
            case 1:
                Button("Back") { ob.step = 0 }.buttonStyle(OutlineButton())
                Spacer()
                Button("Skip") { finish() }.buttonStyle(LinkStyle(color: Theme.ink3)).font(Theme.ui(Theme.TextSize.small))
                Button { ob.step = 2 } label: { big("Next: prompter") }.buttonStyle(FilledButton(bg: Theme.indigo))
            default:
                Button("Back") { ob.step = 1 }.buttonStyle(OutlineButton())
                Spacer()
                Button { finish() } label: { big("Done") }.buttonStyle(FilledButton(bg: Theme.indigo))
            }
        }
    }

    /// The large footer button (40 pt tall, 16 pt sides).
    func big(_ s: String) -> some View { Text(s).padding(.horizontal, Theme.Space.s4).padding(.vertical, Theme.Space.s8) }

    func finish() { model.config.setupDone = true; model.saveConfig(); ob.step = 0; dismissWindow(id: "setup") }

    func title(_ a: String, _ b: String) -> some View {
        (Text(a).font(Theme.serif(Theme.TextSize.displayXL)) + Text(b).font(Theme.serif(Theme.TextSize.displayXL, italic: true))).foregroundStyle(Theme.ink)
    }
    func lead(_ s: String) -> some View {
        Text(s).font(Theme.ui(Theme.TextSize.body)).foregroundStyle(Theme.ink2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: page 0: get ready

    var micAccess: MicAccess {
        if let m = OnboardingQA.mic { return m }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .off
        }
    }

    var checks: FirstRunChecks {
        FirstRunChecks(mic: micAccess, running: perm.running, secondsLeft: perm.secondsLeft, done: perm.done,
                       heardMic: perm.heardMic, heardCall: perm.heardCall, error: perm.error)
    }

    @ViewBuilder var getReady: some View {
        let c = checks
        HushGlyph.onLight.frame(width: 56, height: 50)
        if c.ready {
            title("You’re ", "ready")
            lead("Hush heard you and the call. Record your first meeting from the menu bar, or press ⌃⌥R anywhere.")
        } else {
            title("Let Hush ", "listen")
            lead("Hush hears your mic and your Mac’s sound, so no bot joins the call. Two quick checks and you can record your first meeting.")
        }
        CheckCardView(title: "Your microphone", card: c.micCard, level: perm.running && c.mic == .allowed ? ("You", perm.micLevel) : nil, act: act)
        CheckCardView(title: "The other people on the call", card: c.callCard, level: perm.running ? ("Call audio", perm.sysLevel) : nil, act: act)
        speechFilesLine
        HStack(spacing: Theme.Space.s8) {
            Image(systemName: "lock.fill").font(Theme.symbol(Theme.TextSize.small))
            Text("Audio and notes stay on this Mac.").font(Theme.ui(Theme.TextSize.small))
        }
        .foregroundStyle(Theme.ok)
        .padding(Theme.Space.s12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.okSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
    }

    func act(_ a: CheckCard.Action) {
        switch a {
        case .test, .testAgain, .testAgainLink: perm.run()
        case .openMicPrivacy: openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .openAudioPrivacy: openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case .openSound: openSettings("x-apple.systempreferences:com.apple.preference.sound")
        }
    }
    func openSettings(_ url: String) { if let u = URL(string: url) { NSWorkspace.shared.open(u) } }

    /// One quiet line: no file names, no size, no button unless it failed or never started.
    var speechFilesLine: some View {
        let l = SpeechFiles.line(ready: setup.engines, downloading: setup.downloading, log: setup.downloadLine)
        return HStack(spacing: Theme.Space.s10) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line)
                    Capsule().fill(Theme.indigo).frame(width: g.size.width * l.fraction)
                }
            }
            .frame(width: 120, height: 4)
            Text(l.text).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
            if l == .failed || l == .notStarted {
                Button(l == .failed ? "Try again" : "Download now") { setup.downloadModels() }
                    .buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small, .medium))
            }
        }
    }

    // MARK: page 1: AI

    @ViewBuilder var aiChoice: some View {
        title("Pick an ", "AI")
        lead("It writes the summary and suggests answers. You can skip it: the transcript, speakers, tasks and search work without AI.")
        AIChoiceCards()
        Text("Audio never leaves your Mac. With Claude, ChatGPT or Gemini, the meeting’s text goes to that company when Hush writes a summary or an answer.")
            .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: page 2: prompter

    @ViewBuilder var prompter: some View {
        title("Your private ", "prompter")
        lead("When someone asks you a question, Hush suggests an answer that only you can see. Pick where it shows up.")
        HStack(alignment: .top, spacing: Theme.Space.s10) {
            styleCard("notch", "In the notch", recommended: true, "Grows from the top of the screen while you record.")
            styleCard("panel", "Floating panel", recommended: false, "A small window you can put next to your camera.")
        }
        hiddenCard
        answersCard
    }

    func styleCard(_ tag: String, _ t: String, recommended: Bool, _ d: String) -> some View {
        let on = model.config.prompterStyle == tag
        return Button { model.config.prompterStyle = tag; model.saveConfig() } label: {
            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                HStack(spacing: Theme.Space.s8) {
                    Text(t).font(Theme.ui(Theme.TextSize.body, .semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    if recommended { Pill(text: "Recommended", fg: Theme.indigo, bg: Theme.indigoSoft) }
                }
                StylePreview(notch: tag == "notch")
                Text(d).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            }
            .padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .topLeading)
            .background(on ? Theme.indigoSoft : Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(on ? Theme.indigo : Theme.line, lineWidth: on ? 2 : 1))
        }
        .buttonStyle(RowStyle(radius: Theme.Radius.card))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    static let dayFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM yyyy"; return f }()

    @ViewBuilder var hiddenCard: some View {
        let checking = model.hiddenCheck?.hasPrefix("Checking") == true
        let saved = HiddenCheckText.words(model.config.lastHiddenCheck, today: Self.dayFormat.string(from: Date()))
        let card: CheckCard = checking ? CheckCard(mark: .listening, detail: "Checking… the prompter blinks twice.")
            : model.needsScreenPermission ? CheckCard(mark: .open, detail: "Hush needs Screen Recording permission for this check, only to take the test pictures. Turn on Hush in System Settings, then check again.")
            : saved.map { CheckCard(mark: $0.hidden ? .ok : .off, detail: $0.text) }
            ?? CheckCard(mark: .open, detail: model.hiddenCheck ?? "A 3-second check that the prompter stays hidden when you share your screen.")
        CheckCardView(title: "Hidden when you share your screen", card: card, level: nil, act: { _ in }) {
            if checking { EmptyView() }
            else if model.needsScreenPermission { Button("Open System Settings") { model.openScreenRecordingSettings() }.buttonStyle(FilledButton(bg: Theme.indigo)) }
            else if saved != nil { Button("Check again") { model.checkPrompterHidden() }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small)) }
            else { Button("Run check") { model.checkPrompterHidden() }.buttonStyle(OutlineButton()) }
        }
    }

    var answersCard: some View {
        let file = model.config.contextFile
        let card = file.isEmpty ? CheckCard(mark: .open, detail: "A short file with facts about you. Hush shows the matching part, even without AI.")
                                : CheckCard(mark: .ok, detail: "Using \((file as NSString).lastPathComponent). Edit it any time.")
        return CheckCardView(title: "Answers you prepared", card: card, level: nil, act: { _ in }) {
            Button(file.isEmpty ? "Create the file" : "Open file") { AnswersTemplate.createAndOpen(model) }.buttonStyle(OutlineButton())
        }
    }
}

/// The tiny picture of where the prompter appears: the notch at the top, or a small panel at the side.
struct StylePreview: View {
    let notch: Bool
    var body: some View {
        ZStack(alignment: notch ? .top : .topTrailing) {
            RoundedRectangle(cornerRadius: Theme.Radius.input).fill(Theme.paper)
            if notch {
                UnevenRoundedRectangle(bottomLeadingRadius: Theme.Radius.input, bottomTrailingRadius: Theme.Radius.input).fill(Theme.notch).frame(width: 110, height: 18)
            } else {
                RoundedRectangle(cornerRadius: Theme.Radius.segment).fill(Theme.night).frame(width: 58, height: 28).padding(.top, Theme.Space.s8).padding(.trailing, Theme.Space.s14)
            }
        }
        .frame(height: 44).frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

// MARK: - shared pieces (first run and the AI guides)

/// The round mark of a check: green tick, empty ring, red ring (off), or a dashed ring while it listens.
struct CheckMark: View {
    let mark: CheckCard.Mark
    var body: some View {
        ZStack {
            switch mark {
            case .ok:
                Circle().fill(Theme.ok)
                Image(systemName: "checkmark").font(Theme.symbol(10, .bold)).foregroundStyle(Theme.onFill)
            case .open: Circle().strokeBorder(Theme.ink3, lineWidth: 1.5)
            case .off: Circle().strokeBorder(Theme.rec, lineWidth: 1.5)
            case .listening: Circle().strokeBorder(Theme.indigo, style: StrokeStyle(lineWidth: 1.5, dash: [14, 6]))
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityLabel(mark == .ok ? "Done" : mark == .off ? "Turned off" : mark == .listening ? "Listening" : "Not done")
    }
}

/// A check card: mark, title, one sentence, an optional level bar, and the fix buttons (or a trailing control).
struct CheckCardView<Trailing: View>: View {
    let title: String
    let card: CheckCard
    let level: (String, Float)?
    let act: (CheckCard.Action) -> Void
    @ViewBuilder var trailing: Trailing

    init(title: String, card: CheckCard, level: (String, Float)?, act: @escaping (CheckCard.Action) -> Void, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title; self.card = card; self.level = level; self.act = act; self.trailing = trailing()
    }

    var fixes: [CheckCard.Action] { card.actions.filter { $0 != .test && $0 != .testAgainLink } }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s12) {
            CheckMark(mark: card.mark).padding(.top, 1)
            VStack(alignment: .leading, spacing: Theme.Space.s3) {
                Text(title).font(Theme.ui(Theme.TextSize.body, .semibold)).foregroundStyle(Theme.ink)
                Text(card.detail).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
                if let level {
                    HStack(spacing: Theme.Space.s10) {
                        Text(level.0).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink2).frame(width: 70, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.line)
                                Capsule().fill(Theme.ok).frame(width: g.size.width * CGFloat(min(1, level.1 * 8)))
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(.top, Theme.Space.s8)
                }
                if !fixes.isEmpty {
                    HStack(spacing: Theme.Space.s8) {
                        ForEach(Array(fixes.enumerated()), id: \.offset) { i, a in
                            if i == 0 { Button(label(a)) { act(a) }.buttonStyle(FilledButton(bg: Theme.indigo)) }
                            else { Button(label(a)) { act(a) }.buttonStyle(OutlineButton()) }
                        }
                    }
                    .padding(.top, Theme.Space.s10)
                }
            }
            Spacer(minLength: Theme.Space.s8)
            if card.actions.contains(.test) { Button("Test") { act(.test) }.buttonStyle(FilledButton(bg: Theme.indigo)) }
            if card.actions.contains(.testAgainLink) { Button("Test again") { act(.testAgain) }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small)) }
            trailing
        }
        .padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.line))
    }

    func label(_ a: CheckCard.Action) -> String {
        switch a {
        case .openMicPrivacy, .openAudioPrivacy: return "Open System Settings"
        case .openSound: return "Open Sound settings"
        default: return "Test again"
        }
    }
}

/// A numbered step of an AI setup guide: number (or green tick), title, one line, then its buttons.
struct GuideStep<Buttons: View>: View {
    let n: Int
    let done: Bool
    let title: String
    let detail: String
    var detailOK = false             // a passed test reads in green
    var vertical = false             // copy buttons stack, others sit in a row
    var progress: Double? = nil      // a download bar under the line
    @ViewBuilder var buttons: Buttons

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s12) {
            ZStack {
                Circle().fill(done ? Theme.ok : Theme.chip)
                if done { Image(systemName: "checkmark").font(Theme.symbol(12, .bold)).foregroundStyle(Theme.onFill) }
                else { Text("\(n)").font(Theme.ui(Theme.TextSize.bodyS, .semibold)).foregroundStyle(Theme.ink2) }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: Theme.Space.s4) {
                Text(title).font(Theme.ui(Theme.TextSize.body, .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(detailOK ? Theme.ok : Theme.ink3).fixedSize(horizontal: false, vertical: true)
                if let progress {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.line)
                            Capsule().fill(Theme.indigo).frame(width: g.size.width * progress)
                        }
                    }
                    .frame(height: 4).padding(.top, Theme.Space.s4)
                }
                Group {
                    if vertical { VStack(alignment: .leading, spacing: Theme.Space.s8) { buttons } }
                    else { HStack(spacing: Theme.Space.s8) { buttons } }
                }
                .padding(.top, Theme.Space.s4)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.line))
    }
}

/// The frame every AI guide shares: title, lead line, its steps, a small closing line.
struct GuidePage<Steps: View>: View {
    let plain: String
    let italic: String
    let lead: String
    @ViewBuilder var steps: Steps

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s14) {
            (Text(plain).font(Theme.serif(Theme.TextSize.displayXL)) + Text(italic).font(Theme.serif(Theme.TextSize.displayXL, italic: true)))
                .foregroundStyle(Theme.ink)
            Text(lead).font(Theme.ui(Theme.TextSize.body)).foregroundStyle(Theme.ink2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            steps
        }
        .padding(.horizontal, Theme.Space.s32).padding(.top, Theme.Space.s24).padding(.bottom, Theme.Space.s32)
        .frame(width: 580).background(Theme.panel).tint(Theme.indigo)
    }
}

/// Small grey closing line of a guide.
func guideNote(_ s: String) -> some View {
    Text(s).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
}

/// Copies a Terminal command; the button says what it copies.
func copyButton(_ cmd: String) -> some View {
    Button("Copy: \(cmd)") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cmd, forType: .string) }.buttonStyle(OutlineButton())
}

/// Switches nothing: runs one short request with `cfg` and reports it in plain words (the raw error goes to hush.log).
func runAITest(_ cfg: Config, name: String, fast: Bool, done: @escaping (AITestResult) -> Void) {
    DispatchQueue.global().async {
        let t0 = Date(); let r: AITestResult
        if let p = AI.provider(cfg) {
            do { _ = try p.complete(system: "Reply with one short sentence.", user: "Say hello in Indonesian.", fast: fast)
                 r = .works(name, seconds: Date().timeIntervalSince(t0)) }
            catch { Log.write("AI test \(name) failed: \(error)"); r = .failed(name, error: "\(error)") }
        } else { r = .failed(name, error: "no provider") }
        DispatchQueue.main.async { done(r) }
    }
}

// MARK: - AI choice list (used in the first run and Settings)

final class AIChoices: ObservableObject {
    static let shared = AIChoices()
    @Published var claude = false
    @Published var codex = false       // installed and signed in
    @Published var ollama = false      // running with a model
    @Published var gemini = false      // a key is saved
    func refresh() {
        guard !OnboardingQA.frozen else { return }
        DispatchQueue.global().async {
            let c = Shell.which("claude") != nil
            var x = false
            if let exe = Shell.which("codex"), let r = try? Shell.run(exe, ["login", "status"], timeout: 15) { x = (r.stdout + r.stderr).lowercased().contains("logged in") }
            var req = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/tags")!); req.timeoutInterval = 1.5
            var o = false
            if let (d, s) = try? HTTP.send(req), s == 200 {
                o = !(((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["models"] as? [[String: Any]]) ?? []).isEmpty
            }
            let g = Keychain.get("gemini") != nil
            DispatchQueue.main.async { self.claude = c; self.codex = x; self.ollama = o; self.gemini = g }
        }
    }
}

/// Five options in one list: a name, one line, one tag ("Ready on this Mac", or "Set up →" for the guided ones).
struct AIChoiceCards: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ai = AIChoices.shared

    var body: some View {
        VStack(spacing: 0) {
            row(.claudeCLI, AIChoiceText.name(.claudeCLI), "The best summaries. Uses your Claude subscription.", ready: ai.claude, guide: nil)
            Rectangle().fill(Theme.line).frame(height: 1)
            row(.codexCLI, AIChoiceText.name(.codexCLI), "Good summaries with a free OpenAI login.", ready: ai.codex, guide: "codex")
            Rectangle().fill(Theme.line).frame(height: 1)
            row(.gemini, AIChoiceText.name(.gemini), "Fast, good Indonesian. Google may read the text on the free tier.", ready: ai.gemini, guide: "gemini")
            Rectangle().fill(Theme.line).frame(height: 1)
            row(.openAICompatible, AIChoiceText.name(.openAICompatible), "Nothing leaves your Mac. Slower, simpler summaries.", ready: ai.ollama, guide: "ollama")
            Rectangle().fill(Theme.line).frame(height: 1)
            row(.none, AIChoiceText.name(.none), "Transcript, speakers, tasks and search only.", ready: false, guide: nil)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.line))
        .onAppear { ai.refresh() }
    }

    /// Guided options open their guide (it switches Hush and runs a test); the others switch at once.
    func row(_ kind: ProviderKind, _ title: String, _ line: String, ready: Bool, guide: String?) -> some View {
        let on = model.config.provider == kind
        return Button {
            if let guide { model.openWindowAction?(guide) } else { model.config.provider = kind; model.saveConfig() }
        } label: {
            HStack(spacing: Theme.Space.s12) {
                Radio(on: on)
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    Text(title).font(Theme.ui(Theme.TextSize.body, .semibold)).foregroundStyle(Theme.ink)
                    Text(line).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
                Spacer(minLength: Theme.Space.s8)
                if ready { Pill(text: "Ready on this Mac", fg: Theme.ok, bg: Theme.okSoft) }
                else if guide != nil { Text("Set up →").font(Theme.ui(Theme.TextSize.small, .medium)).foregroundStyle(Theme.indigo) }
            }
            .padding(.vertical, Theme.Space.s12).padding(.horizontal, Theme.Space.s14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? Theme.indigoSoft : Color.clear)
            .overlay(alignment: .leading) { if on { Rectangle().fill(Theme.indigo).frame(width: 3) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle(radius: 0))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A radio mark drawn like the design (a ring, filled in the middle when chosen).
struct Radio: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? Theme.indigo : Theme.ink3, lineWidth: 1.5)
            if on { Circle().fill(Theme.indigo).frame(width: 9, height: 9) }
        }
        .frame(width: 18, height: 18)
    }
}

// MARK: - ChatGPT (Codex) guide

final class CodexGuideState: ObservableObject {
    static let shared = CodexGuideState()
    @Published var installed = false
    @Published var loggedIn = false
    @Published var loginRunning = false
    @Published var testResult = AITestResult.none
    var hasNpm: Bool { OnboardingQA.frozen || Shell.which("npm") != nil }
    var hasBrew: Bool { OnboardingQA.frozen || Shell.which("brew") != nil }

    func refresh() {
        guard !OnboardingQA.frozen else { return }
        DispatchQueue.global().async {
            let exe = Shell.which("codex")
            var li = false
            if let exe, let r = try? Shell.run(exe, ["login", "status"], timeout: 15) { li = (r.stdout + r.stderr).lowercased().contains("logged in") }
            DispatchQueue.main.async { self.installed = exe != nil; self.loggedIn = li }
        }
    }

    /// `codex login` opens the browser and waits for the sign-in; we poll its status.
    func login() {
        guard let exe = Shell.which("codex"), !loginRunning else { return }
        loginRunning = true
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = ["login"]
        p.standardOutput = FileHandle(forWritingAtPath: "/dev/null"); p.standardError = FileHandle(forWritingAtPath: "/dev/null")
        p.terminationHandler = { _ in DispatchQueue.main.async { self.loginRunning = false; self.refresh() } }
        do { try p.run() } catch { loginRunning = false }
    }
}

struct CodexGuideView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var st = CodexGuideState.shared
    var inUse: Bool { model.config.provider == .codexCLI }

    var body: some View {
        GuidePage(plain: "Free AI with ", italic: "ChatGPT",
                  lead: "Hush can use OpenAI's Codex with a free ChatGPT account. No API key: Hush uses the Codex login on this Mac. Transcript text goes to OpenAI when Hush summarizes or answers.") {
            GuideStep(n: 1, done: st.installed, title: "Install Codex",
                      detail: st.installed ? "Installed." : "A small free command-line tool from OpenAI. Run one of these in Terminal:", vertical: true) {
                if !st.installed {
                    if st.hasNpm { copyButton("npm i -g @openai/codex") }
                    if st.hasBrew { copyButton("brew install --cask codex") }
                }
            }
            GuideStep(n: 2, done: st.loggedIn, title: "Sign in with your ChatGPT account",
                      detail: st.loggedIn ? "Signed in." : st.loginRunning ? "Finish signing in in your browser…" : "Opens your browser. A free account is fine.") {
                if st.installed && !st.loggedIn { Button(st.loginRunning ? "Waiting…" : "Sign in") { st.login() }.buttonStyle(FilledButton(bg: Theme.indigo)).disabled(st.loginRunning) }
            }
            GuideStep(n: 3, done: inUse && st.testResult.passed, title: "Use it in Hush",
                      detail: st.testResult.text ?? "Switches Hush's AI to ChatGPT and runs a short test.", detailOK: st.testResult.passed) {
                if st.loggedIn { Button("Use Codex") { use() }.buttonStyle(FilledButton(bg: Theme.ink)).disabled(st.testResult == .testing) }
            }
            guideNote("Free accounts can use the gpt-6-luna model; Hush switches to it by itself if your plan refuses another model. OpenAI does not publish the Free plan's limits.")
            HStack { Spacer(); Button("Check again") { st.refresh() }.buttonStyle(OutlineButton()) }
        }
        .onAppear { st.refresh() }
    }

    func use() {
        model.config.provider = .codexCLI; model.saveConfig()
        st.testResult = .testing
        runAITest(model.config, name: "ChatGPT", fast: true) { CodexGuideState.shared.testResult = $0 }
    }
}

// MARK: - QA states and pictures

/// QA only (--qa), for pictures of every first-run and guide state without touching macOS permissions or the network:
///   HUSH_QA_SETUP=<states, comma-separated>
///     step 1:  running, ready, nocall, nomic, micoff, nothing, micnotasked · dl41, dlready, dlfailed
///     step 2:  claude (Claude Code ready and chosen), hidden (checked today), answers (file chosen), panel (floating panel chosen)
///     guides:  codex-missing, gemini-passed, gemini-failed, gemini-save (types a key and clicks Save key: fake Keychain only),
///              ollama-pulling
///   HUSH_QA_SETUP_SNAPSHOT=<file.png>   after 3 s saves the open window (title bar included), then quits
/// With HUSH_QA_SETUP set, the views do not read this Mac (refresh() is skipped), so the picture shows only the injected state.
enum OnboardingQA {
    static var frozen = false
    static var mic: MicAccess?

    static func run(_ m: AppModel) {
        guard let s = QA.env("HUSH_QA_SETUP") else { return }
        let on = Set(s.split(separator: ",").map { String($0) })
        frozen = true
        let p = PermissionTest.shared, setup = SetupState.shared, ai = AIChoices.shared
        mic = on.contains("micoff") ? .off : on.contains("micnotasked") ? .notAsked : .allowed
        if on.contains("running") { p.running = true; p.secondsLeft = 7; p.micLevel = 0.058; p.sysLevel = 0.078 }
        if on.contains("ready") { p.done = true; p.micPeak = 0.2; p.sysPeak = 0.2 }
        if on.contains("nocall") { p.done = true; p.micPeak = 0.2 }
        if on.contains("nomic") { p.done = true; p.sysPeak = 0.2 }
        if on.contains("nothing") { p.done = true }
        setup.engines = on.contains("dlready")
        if on.contains("dl41") { setup.downloading = true; setup.downloadLine = "##########################                    41.0%" }
        if on.contains("dlfailed") { setup.downloadLine = "Download failed. Check the internet connection and try again." }
        if on.contains("claude") { ai.claude = true; m.config.provider = .claudeCLI }
        if on.contains("hidden") { m.config.lastHiddenCheck = "hidden|" + OnboardingView.dayFormat.string(from: Date()) }
        if on.contains("answers") { m.config.contextFile = "~/Documents/Hush/My answers.md" }
        m.config.prompterStyle = on.contains("panel") ? "panel" : "notch"

        let c = CodexGuideState.shared
        if on.contains("codex-missing") { c.installed = false; c.loggedIn = false }
        let g = GeminiGuideState.shared
        if on.contains("gemini-passed") { g.hasKey = true; m.config.provider = .gemini; g.testResult = .works("Gemini", seconds: 1.4) }
        if on.contains("gemini-failed") {
            g.hasKey = true; m.config.provider = .gemini
            g.testResult = .failed("Gemini", error: "AI provider error: HTTP 400: API key not valid. Please pass a valid API key.")
        }
        if on.contains("gemini-save") { g.key = "qa-typed-key"; g.save() }
        let o = OllamaGuideState.shared
        if on.contains("ollama-pulling") {
            o.installed = true; o.running = true; o.models = []; o.pulling = true; o.ramGBOverride = 8
            o.pullLine = "pulling 5ee4f07cdb9b:  38% ▕███████          ▏ 722 MB/1.9 GB   25 MB/s     1m12s"
        }

        guard let file = QA.env("HUSH_QA_SETUP_SNAPSHOT") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let w = NSApp.windows.first { $0.isVisible && !$0.title.isEmpty && !String(describing: type(of: $0)).contains("StatusBar") }
            let v = w?.contentView?.superview ?? w?.contentView
            if let v, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                print("SNAPSHOT \(w?.title ?? "") \(file)")
            } else { print("SNAPSHOT_MISSING") }
            fflush(stdout); exit(0)
        }
    }
}

// MARK: - answers file template

enum AnswersTemplate {
    static let text = """
    # My prepared answers for Hush

    Hush's prompter searches this file when someone asks you a question, with or without AI.
    Write short answers under each heading. Delete what you don't need. Indonesian or English are both fine.

    # About me
    Name, role, company. What I do in one or two sentences.

    # My experience
    The 2-3 results I am proud of, with numbers if possible.

    # Strengths
    What I do best, with one example.

    # Weaknesses
    One honest weakness and what I do about it.

    # Why this role / why us
    Why I want this, in two sentences.

    # Our product or service
    What it is, who it is for, the main benefit.

    # Price and budget
    Prices, packages, what is included.

    # Timeline
    How long things usually take, and the next steps.

    # How we measure success
    The numbers we report and how often.

    # Questions I want to ask
    Questions I can ask at the end of a meeting or interview.
    """

    /// Creates ~/Documents/Hush/My answers.md (if missing), selects it in Settings, opens it in the default editor.
    static func createAndOpen(_ model: AppModel) {
        if !model.config.contextFile.isEmpty {
            NSWorkspace.shared.open(URL(fileURLWithPath: (model.config.contextFile as NSString).expandingTildeInPath)); return
        }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Hush")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("My answers.md")
        if !FileManager.default.fileExists(atPath: f.path) { try? text.write(to: f, atomically: true, encoding: .utf8) }
        model.config.contextFile = f.path; model.saveConfig()
        NSWorkspace.shared.open(f)
    }
}
