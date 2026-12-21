import SwiftUI
import AVFoundation
import AppKit
import Carbon.HIToolbox

@main
struct HushApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(AppDelegate.model).font(Theme.ui(13))
        } label: {
            MenuBarIcon().environmentObject(AppDelegate.model)
        }
        .menuBarExtraStyle(.window)

        Window("Hush", id: "library") { LibraryView().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
        Window("Hush Live", id: "live") { LiveWindow().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
            .defaultSize(width: 640, height: 780)
        Window("Welcome to Hush", id: "setup") { OnboardingView().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
            .windowResizability(.contentSize)
        Window("ChatGPT, free account", id: "codex") { CodexGuideView().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
            .windowResizability(.contentSize)
        Window("Google Gemini, free key", id: "gemini") { GeminiGuideView().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
            .windowResizability(.contentSize)
        Window("Only on this Mac", id: "ollama") { OllamaGuideView().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
            .windowResizability(.contentSize)
        Window("Hush Settings", id: "settings") { SettingsView().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
            .windowResizability(.contentSize)
        // QA only (opened with --open menupreview): the menu-bar popover in a normal window for screenshots.
        Window("Hush Menu Preview", id: "menupreview") { MenuContent().environmentObject(AppDelegate.model).font(Theme.ui(13)) }
            .windowResizability(.contentSize)
    }
}

struct MenuBarIcon: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Image(nsImage: MenuBarGlyph.image(recording: model.isRecording))
            .onAppear {
                model.openWindowAction = { id in openWindow(id: id); NSApp.activate(ignoringOtherApps: true) }
                if !model.config.setupDone && !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.openWindowAction?("setup") }
                }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let model = AppModel()

    func applicationDidFinishLaunching(_ n: Notification) {
        Theme.registerFonts()
        // The warm design is light-only; without this, macOS dark mode turns system text white on our light panels.
        NSApp.appearance = NSAppearance(named: .aqua)
        NSApp.setActivationPolicy(.accessory)
        let m = Self.model
        let mods = controlKey | optionKey
        Hotkeys.shared.register(keyCode: kVK_ANSI_H, modifiers: mods) { m.togglePrompter() }
        Hotkeys.shared.register(keyCode: kVK_ANSI_A, modifiers: mods) { m.answerLastQuestion() }
        Hotkeys.shared.register(keyCode: kVK_ANSI_R, modifiers: mods) { m.toggleRecording() }
        recoverInterrupted()
        Updater.shared.start()
        if !Self.model.config.setupDone && !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) { Self.model.detectAI() }
        TestHooks.run(Self.model, CommandLine.arguments)
    }

    /// Quitting mid-meeting or while notes are made would stop that work: ask first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let m = Self.model
        guard m.isRecording || !m.busy.isEmpty else { return .terminateNow }
        let a = NSAlert()
        a.messageText = m.isRecording ? "Hush is recording a meeting." : "Hush is still writing your notes."
        a.informativeText = m.isRecording ? "If you quit now, the recording stops. Hush finishes the notes the next time it opens."
                                          : "If you quit now, Hush finishes the notes the next time it opens."
        a.addButton(withTitle: "Keep Hush open"); a.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ n: Notification) {
        if Self.model.isRecording { _ = Self.model.stopRecording() }
        WhisperServer.shared.stop()
    }

    /// A crash mid-recording leaves status .recording with valid WAVs (headers are rewritten on every write).
    /// A meeting still queued (.recorded) or being summarized (.processing) is resumed too.
    private func recoverInterrupted() {
        var resume: [String] = []
        for var m in Store.all() where m.status.unfinished {
            if m.status != .recorded {
                m.status = .recorded; m.error = "Recovered after Hush quit during recording or processing."
                try? Store.save(m)
            }
            resume.append(m.id)
        }
        Self.model.reload()
        // Finish the notes the quit interrupted (QA runs with -- flags keep their own flow).
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) { resume.forEach { Self.model.process($0) } }
    }
}

/// Command-line hooks for automated QA (only active when these flags are passed).
/// The QA debug flag `--qa` (`QA.on`, Sources/Core/Shell.swift) turns on the hooks added for live partials (spike #7):
///   --qa --mic-status                       print the mic permission (never asks) and quit
///   --qa with --simulate                    LIVE_PARTIALS and LIVE_STATS lines; PARTIAL_AT lines (as LINE_AT)
///   --qa with --record                      RECORD_STARTED, then LINE_AT / PARTIAL_AT / ANSWER_SHOWN_AT on the recording clock
///   HUSH_QA_ASR_LOG=1                       one hush.log line per whisper request, with its text
///   HUSH_QA_NOTCH_OPEN=1                    the notch bar opens in its hover view without a pointer
///   HUSH_QA_NOTCH_SNAPSHOT=<folder>         the notch bar saves its own drawing there every second (notch-<n>.png)
///   HUSH_LIVE_PARTIALS=0|1                  overrides the "rough text while people speak" setting
///   HUSH_QA_FAKE_KEYCHAIN=1                 API keys live in memory, never the real Keychain (also hush-cli --qa);
///   HUSH_QA_FAKE_KEYS=gemini,anthropic        seeds dummy keys. hush.log gets KEYCHAIN_FAKE / KEYCHAIN_REAL lines
///   HUSH_QA_FAKE_CALENDAR=1                 Calendar access is "allowed" and returns fixed fake events; EventKit is never called
///   HUSH_QA_ERROR=mic|disk|start|notes|summary|import   the menu bar shows that error banner (with --open menupreview)
///   HUSH_QA_SNAPSHOT=<folder>              every visible window (alerts too) saves its own drawing there each second
///                                           (<title>.png, alert.png): screenshots without Screen Recording permission
///   HUSH_QA_SETTINGS_SCROLL=prompter|transcription|consent, HUSH_QA_SETTINGS_OPEN=advanced|choose   Settings opens scrolled, expanded, or on the AI cards
///   --qa --confirm-delete <meeting id>      show the delete confirmation; prints DELETE_CONFIRM deleted|kept
///   --qa --quit-alert recording|notes       ask to quit while recording (or writing notes) to show the quit alert
///   HUSH_QA_MENU=<states>, HUSH_QA_MENU_SNAPSHOT=<folder>  menu bar popover states and pictures (MenuQA, MenuView.swift)
///   HUSH_QA_SEARCH, HUSH_QA_BUSY, HUSH_QA_CLOCK   Library search text, busy rows, and the home's clock (LibraryQA, LibraryView.swift)
///   HUSH_QA_LIVE=<state>, HUSH_QA_USER=<name>   Live window states for screenshots (LiveQA, LiveWindow.swift)
///   HUSH_QA_SETUP=<states>, HUSH_QA_SETUP_SNAPSHOT=<file>  first-run and AI guide states and pictures (OnboardingQA, Onboarding.swift)
///   HUSH_QA_NOTCH, HUSH_QA_PROMPTER, HUSH_QA_SHARECHECK, HUSH_QA_PEOPLE  notch, prompter and screen-share check states (PrompterQA, Prompter.swift)
///   (the HUSH_* values are read only with --qa; a dropped live final logs its text only with --qa)
/// Flags that work without --qa:
///   --show-prompter <seconds> "<text>"      show the prompter with text, then quit
///   --record <seconds> [call|room] [title]  record headlessly, process, quit
///   --simulate <wav> [seconds]              feed a WAV through the live path → prompter; logs answer latency
///   --verify-hidden                         run the prompter screen-capture self-test, exit 0 if hidden
enum TestHooks {
    static func run(_ m: AppModel, _ argv: [String]) {
        Log.echo = argv.contains("--verbose")
        if let i = argv.firstIndex(of: "--show-prompter"), i + 2 < argv.count {
            m.prompterQuestion = "Test question"; m.prompterAnswer = argv[i + 2]; m.prompterStatus = "QA"
            m.showPrompter()
            if let n = m.prompterWindowNumber { print("PROMPTER_WINDOW \(n)"); fflush(stdout) }
            quit(after: Double(argv[i + 1]) ?? 10)
        }
        if QA.on, argv.contains("--mic-status") {   // QA: reads the mic permission without asking for it
            print("MIC_STATUS \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) (3 = authorized, 0 = not asked yet)"); fflush(stdout); exit(0)
        }
        if let kind = QA.env("HUSH_QA_ERROR") { m.lastError = demoError(kind) }
        if let dir = QA.env("HUSH_QA_SNAPSHOT") { snapshotWindows(to: URL(fileURLWithPath: dir)) }
        if QA.on, let i = argv.firstIndex(of: "--confirm-delete"), i + 1 < argv.count {
            let id = argv[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let mt = m.meetings.first(where: { $0.id == id }) else { print("DELETE_CONFIRM no meeting \(id)"); fflush(stdout); return }
                print("DELETE_CONFIRM \(m.confirmDelete(mt) ? "deleted" : "kept")"); fflush(stdout)
            }
        }
        if QA.on, let i = argv.firstIndex(of: "--quit-alert"), i + 1 < argv.count {
            if argv[i + 1] == "notes" { m.busy["qa"] = "Summarizing…" } else { m.isRecording = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let quit = NSApp.delegate?.applicationShouldTerminate?(NSApp) == .terminateNow
                print("QUIT_ALERT \(quit ? "quit" : "kept open")"); fflush(stdout)
                m.isRecording = false; m.busy["qa"] = nil
            }
        }
        if argv.contains("--check-updates") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Updater.shared.checkNow() } }   // QA: Sparkle flow
        MenuQA.run(m)
        LibraryQA.run(m)
        OnboardingQA.run(m)
        LiveQA.run(m)
        PrompterQA.run(m)
        if argv.contains("--demo") { demo(m); if argv.contains("--prompter") { m.showPrompter() } }
        if let i = argv.firstIndex(of: "--notch"), i + 1 < argv.count {     // QA: --notch collapsed|hover|question
            demo(m); m.isRecording = true; m.elapsed = 768; m.sysLevel = 0.06
            m.notch.show()
            switch argv[i + 1] { case "hover": m.notch.state.mode = .hover; case "question": m.notch.showQuestion(); m.notch.state.pinned = true; default: break }
        }
        if let i = argv.firstIndex(of: "--open"), i + 1 < argv.count {
            let id = argv[i + 1]
            if let j = argv.firstIndex(of: "--select"), j + 1 < argv.count { m.libSelection = argv[j + 1] }
            if let j = argv.firstIndex(of: "--step"), j + 1 < argv.count, let n = Int(argv[j + 1]) { OnboardingState.shared.step = n }
            if let j = argv.firstIndex(of: "--tab"), j + 1 < argv.count, let t = Int(argv[j + 1]), let id = m.libSelection,
               let mt = m.meetings.first(where: { $0.id == id }) { m.detailState(mt).tab = t }
            if argv.contains("--recording-look") { m.isRecording = true; m.elapsed = 768; m.micLevel = 0.04; m.sysLevel = 0.09 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { m.openWindowAction?(id) }
        }
        if argv.contains("--perm-test") {
            let t = PermissionTest.shared
            t.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 13) {
                print(String(format: "PERM_TEST done=%@ mic=%.3f call=%.3f heardMic=%@ heardCall=%@ meetingsLeft=%d", "\(t.done)", t.micPeak, t.sysPeak, "\(t.heardMic)", "\(t.heardCall)",
                             Store.all().filter { $0.title == "Hush setup test" }.count))
                fflush(stdout); exit(0)
            }
        }
        if argv.contains("--verify-hidden") {
            m.prompterQuestion = "Self-test"; m.prompterAnswer = "Hush prompter self-test: this text must not appear in screen captures."
            m.checkPrompterHidden { r in
                print("VERIFY_HIDDEN \(m.hiddenCheck ?? "no result")")
                fflush(stdout); exit(r?.hidden == true && r?.valid == true ? 0 : 1)
            }
        }
        if let i = argv.firstIndex(of: "--record"), i + 1 < argv.count {
            let secs = Double(argv[i + 1]) ?? 20
            let mode = Recorder.Mode(rawValue: argv.count > i + 2 ? argv[i + 2] : "call") ?? .call
            let title = argv.count > i + 3 ? argv[i + 3] : "QA live capture"
            m.startRecording(mode: mode, title: title)
            DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
                for l in m.finalLines { print("LIVE \(String(format: "%.1f", l.t)) \(l.who): \(l.text)") }
                m.stopRecording()
                waitIdle(m)
            }
        }
        if let i = argv.firstIndex(of: "--simulate"), i + 1 < argv.count {
            let url = URL(fileURLWithPath: argv[i + 1])
            let secs = argv.count > i + 2 ? Double(argv[i + 2]) ?? 120 : 120
            var marks: [(String, Date)] = []
            NotificationCenter.default.addObserver(forName: .hushAnswerShown, object: nil, queue: .main) { n in
                print(String(format: "ANSWER %.2f s after question line | Q: %@ | A: %@", n.object as? Double ?? -1,
                             m.prompterQuestion ?? "", m.prompterAnswer.replacingOccurrences(of: "\n", with: " ")))
                fflush(stdout)
            }
            _ = marks
            m.simulate(url)
            DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
                for l in m.finalLines { print("LIVE \(String(format: "%.1f", l.t)) \(l.who): \(l.text)") }
                if QA.on { print("LIVE_STATS \(m.simStats)") }
                exit(0)
            }
            marks.append(("start", Date()))
        }
    }

    /// Fills the live state with sample lines so the live window and prompter can be screenshotted in QA.
    static func demo(_ m: AppModel) {
        m.liveTitle = "Campaign kickoff"
        for (who, t) in [("them", "Budget kita 45 juta per bulan, sekitar 60% untuk iklan berbayar."), ("them", "That split works for us."),
                         ("them", "How do you measure success?"), ("them", "What is your timeline for the first campaign?"),
                         ("me", "5 Januari masih realistis. Minggu depan kita finalisasi strategi.")] {
            m.addLiveForDemo(LiveLine(t: 0, who: who, text: t))
        }
        m.catchUp = ["Budget agreed: Rp45 juta a month, about 60% for ads.", "Daniel asked for the timeline. You said 5 January.", "New task: Rina sends the revised proposal by Fri 21 Nov."]
        m.prompterQuestion = "What is your timeline for the first campaign?"
        m.prompterAskedAt = Date().addingTimeInterval(-4)
        m.prompterAnswer = "Launch on 5 January is realistic. Strategy is final next week, content is ready by end of December."
        m.prompterStatus = "Answered in 5.0 s · claude-cli"
    }

    /// QA: one sample of each error banner in the Cape row "Alerts and errors".
    static func demoError(_ kind: String) -> ErrorNote {
        let id = Store.all().first?.id ?? "qa"
        switch kind {
        case "mic": return .micOff
        case "disk": return .diskFull(meetingID: id)
        case "start": return .startFailed(HushError.missing("whisper-server not found"))
        case "notes": return .notesFailed(HushError.missing("ASR model at models/ggml-large-v3-turbo-q5_0.bin"), title: "Campaign kickoff", meetingID: id)
        case "summary": return .summaryFailed(provider: .claudeCLI, raw: "AI provider error: claude exit 1: Not logged in · Please run /login", meetingID: id)
        default: return .importFailed(file: "Rapat Q4.m4a", HushError.badAudio("cannot convert Rapat Q4.m4a"))
        }
    }

    /// QA: draws each visible window into a PNG every second, in the modal run loop too (alerts).
    static func snapshotWindows(to dir: URL) {
        let t = Timer(timeInterval: 1, repeats: true) { _ in
            for w in NSApp.windows where w.isVisible && w.frame.width > 120 {
                guard let v = w.contentView?.superview ?? w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep)
                let name = w.title.isEmpty ? (w.className.contains("Panel") ? "alert" : "window-\(w.windowNumber)") : w.title
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }
        RunLoop.main.add(t, forMode: .common)
    }

    static func waitIdle(_ m: AppModel) {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            if m.busy.isEmpty {
                t.invalidate()
                if let latest = Store.all().first { print("MEETING \(Store.folder(latest.id).path)") }
                if let e = m.lastError { print("ERROR \(e.details ?? e.title)") }
                fflush(stdout); exit(0)
            }
        }
    }

    static func quit(after s: Double) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { exit(0) } }
}
