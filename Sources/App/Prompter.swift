import AppKit
import SwiftUI
import Carbon.HIToolbox

/// The floating answer panel. `sharingType = .none` keeps it out of standard macOS screen capture
/// (verified on macOS 27.2 for screencapture, ScreenCaptureKit and CGWindowList: run-1/spikes.md §D).
/// Meeting apps can use their own capture paths, so the UI never promises "undetectable".
final class PrompterPanel: NSPanel {
    init(model: AppModel) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 380),
                   styleMask: [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView, .utilityWindow],
                   backing: .buffered, defer: false)
        // QA control only: HUSH_QA_CAPTURABLE=1 makes the panel capturable, to prove it is on screen in tests.
        sharingType = ProcessInfo.processInfo.environment["HUSH_QA_CAPTURABLE"] == "1" ? .readOnly : .none
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        contentView = NSHostingView(rootView: PrompterView().environmentObject(model).font(Theme.ui(13)))
        alphaValue = CGFloat(model.config.prompterOpacity)
        setFrameAutosaveName("HushPrompter")
        if frame.origin == .zero, let s = NSScreen.main?.visibleFrame {
            setFrameOrigin(NSPoint(x: s.midX - 230, y: s.maxY - 280))
        }
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct PrompterView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(model.isRecording ? Theme.notchRec : Color.gray).frame(width: 8, height: 8)
                AskedLine(idle: model.isRecording ? "Listening for questions" : "Prompter")
                Spacer()
                HiddenChip()
            }
            if let q = model.prompterQuestion {
                Text("“\(q)”").font(Theme.ui(14).italic()).foregroundStyle(Theme.notchText.opacity(0.82)).lineLimit(3)
            }
            ScrollView(showsIndicators: false) {
                Text(model.prompterAnswer.isEmpty ? (model.prompterQuestion == nil ? "When someone asks you a question, a suggested answer appears here." : "Drafting an answer…")
                                                  : model.prompterAnswer)
                    .font(Theme.ui(model.prompterAnswer.isEmpty ? 15 : 19, model.prompterAnswer.isEmpty ? .regular : .semibold))
                    .lineSpacing(3)
                    .foregroundStyle(model.prompterAnswer.isEmpty ? Theme.notchText2 : Theme.notchText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 110, maxHeight: .infinity)
          }
          .overlay(WindowDragArea())          // header, question and answer: drag the panel from here
          .layoutPriority(1)
            let others = model.recentQuestions.compactMap(\.question).filter { $0 != model.prompterQuestion }.suffix(2)
            if !others.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Wrong question? Pick one").font(Theme.ui(Theme.TextSize.caption)).foregroundStyle(Theme.notchText2)
                    HStack(spacing: 6) {
                        ForEach(Array(others), id: \.self) { q in
                            Button { model.answer(q) } label: {
                                Text("“\(q)”").font(Theme.ui(12)).lineLimit(1).foregroundStyle(Theme.notchText)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Theme.notchChip, in: Capsule()).overlay(Capsule().stroke(Theme.notchLine))
                            }.buttonStyle(ChipStyle(dark: true)).help("Answer this question instead")
                        }
                    }
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(Rectangle().fill(Theme.notchDivider).frame(height: 1), alignment: .top)
            }
            HStack(spacing: 10) {
                Text(model.prompterStatus).font(Theme.ui(11)).foregroundStyle(Theme.notchText2).lineLimit(1)
                Spacer()
                if model.prompterNeedsFile {
                    // No AI and no answers file: one button makes the file (the first run's template) instead of a Settings path.
                    Button("Add my answers file") { AnswersTemplate.createAndOpen(model); model.prompterNeedsFile = false }
                        .buttonStyle(FilledButton(bg: Theme.indigo)).font(Theme.ui(Theme.TextSize.small, .semibold))
                } else {
                    Button("Again ⌃⌥A") { model.answerLastQuestion() }.buttonStyle(NotchChip()).help("Answer the last question from others now")
                    Slider(value: Binding(get: { model.config.prompterOpacity }, set: { model.setOpacity($0) }), in: 0.3...1)
                        .frame(width: 64).controlSize(.mini).help("Opacity")
                }
            }
        }
        .padding(16).padding(.top, 8)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.prompter).fill(Theme.night.opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.prompter).stroke(Theme.notchDivider))
        .environment(\.colorScheme, .dark)
    }
}

/// "Daniel asked · 4 s ago" (the name only when the Calendar event has one other person), else `idle`.
/// Shared by the floating prompter and the notch.
struct AskedLine: View {
    @EnvironmentObject var model: AppModel
    let idle: String
    var body: some View {
        Group {
            if model.prompterQuestion != nil, let t = model.prompterAskedAt {
                if let n = Asker.name(model.liveAttendees, me: model.config.userName) {
                    Text(n).foregroundColor(Theme.notchSpeaker) + Text(" asked · \(ago(t))").foregroundColor(Theme.notchText2)
                } else {
                    Text("They asked · \(ago(t))").foregroundColor(Theme.notchText2)
                }
            } else {
                Text(idle).foregroundColor(Theme.notchText2)
            }
        }
        .font(Theme.ui(Theme.TextSize.small)).lineLimit(1)
    }
}

/// "Hidden from sharing" once the screen-share check passed on this Mac (same words in the notch and the panel).
struct HiddenChip: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.config.lastHiddenCheck.hasPrefix("hidden") {
            Text("Hidden from sharing").font(Theme.ui(Theme.TextSize.caption, .semibold)).foregroundStyle(Theme.notchMeter)
                .padding(.horizontal, Theme.Space.s8).padding(.vertical, Theme.Space.s3).background(Theme.notchOkBg, in: Capsule())
        }
    }
}

/// Lets the user drag the prompter from anywhere that is not a button or slider. SwiftUI text and scroll views
/// swallow the click, so `isMovableByWindowBackground` alone only worked on the thin title strip.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        /// The layer sits on top of the answer; hand the scroll wheel to the scroll view underneath.
        override func scrollWheel(with event: NSEvent) {
            isHidden = true
            let under = window?.contentView?.hitTest(event.locationInWindow)
            isHidden = false
            (under ?? superview)?.scrollWheel(with: event)
        }
        override var mouseDownCanMoveWindow: Bool { true }
        /// The panel never becomes active, so without this the first click is used up and the drag never starts.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        /// An open hand over the panel shows that it can be dragged (works while the panel is not active).
        override func updateTrackingAreas() {
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
            super.updateTrackingAreas()
        }
        override func cursorUpdate(with event: NSEvent) { NSCursor.openHand.set() }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// System-wide hotkeys through Carbon (no Accessibility permission needed).
final class Hotkeys {
    static let shared = Hotkeys()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []
    private var installed = false

    func register(keyCode: Int, modifiers: Int, _ action: @escaping () -> Void) {
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hk)
                DispatchQueue.main.async { Hotkeys.shared.handlers[hk.id]?() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        let id = UInt32(handlers.count + 1)
        handlers[id] = action
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: OSType(0x48555348), id: id), GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }
}

/// QA only (--qa): each state of the Cape rows "Notch", "Prompter panel" and "Prompter, screen-share check", without a call.
///   HUSH_QA_NOTCH=collapsed|hover|catchup|catchup-long|answer|empty|drafting|nofile   the notch while "recording" (pictures: HUSH_QA_NOTCH_SNAPSHOT)
///   HUSH_QA_PROMPTER=empty|drafting|answer|nofile|notes|nomatch           the floating panel (pictures: HUSH_QA_SNAPSHOT)
///   HUSH_QA_SHARECHECK=never|checking|hidden|visible|notsure|permission   the check's state; the real check never runs
///   HUSH_QA_PEOPLE="Rina Wijaya,Daniel Hart"                              the Calendar guests of the meeting
/// "notes" and "nomatch" read the answers file named in config.json (contextFile).
enum PrompterQA {
    static func run(_ m: AppModel) {
        if let p = QA.env("HUSH_QA_PEOPLE") { m.liveAttendees = p.split(separator: ",").map(String.init) }
        if let c = QA.env("HUSH_QA_SHARECHECK") { shareCheck(m, c) }
        let notch = QA.env("HUSH_QA_NOTCH"), panel = QA.env("HUSH_QA_PROMPTER")
        guard notch != nil || panel != nil else { return }
        m.isRecording = true; m.elapsed = 768; m.sysLevel = 0.06; m.liveTitle = "Campaign kickoff"; m.prompterStatus = "Listening"
        let heard: [(String, Double)] = [("Gimana kalian ukur keberhasilannya?", 40), ("Timeline untuk campaign pertama gimana?", 4)]
        for (t, ago) in (notch == "empty" || panel == "empty" ? [] : heard) + [("Budget kita 45 juta per bulan, sekitar 60% untuk iklan.", 1)] {
            var l = LiveLine(t: 0, who: "them", text: t); l.heardAt = Date().addingTimeInterval(-ago)
            m.addLiveForDemo(l)
        }
        let q = "Timeline untuk campaign pertama gimana?"
        let full = "Launch 5 Januari realistis. Strategi final minggu depan, konten siap akhir Desember."
        func ask(_ question: String, _ answer: String, _ status: String, secondsAgo: Double) {
            m.prompterQuestion = question; m.prompterAnswer = answer; m.prompterStatus = status
            m.prompterAskedAt = Date().addingTimeInterval(-secondsAgo)
        }
        if let s = panel {
            m.config.prompterStyle = "panel"
            switch s {
            case "drafting": ask(q, "Launch 5 Januari realistis. Strategi", "Answering…", secondsAgo: 2)
            case "answer": ask(q, full, "Answered in 5.0 s · claude-cli", secondsAgo: 4)
            case "nofile", "notes": m.answerFromNotes("Berapa retainer bulanannya?", aiFailed: s == "notes")
            case "nomatch": m.answerFromNotes("Siapa lagi yang ada di tim kalian?", aiFailed: false)
            default: break   // empty
            }
            m.showPrompter()
        }
        guard let s = notch else { return }
        m.notch.show()
        switch s {
        case "hover": m.notch.state.mode = .hover
        case "catchup-long":
            m.catchUp = Array(repeating: "Budget disepakati Rp45 juta per bulan, sekitar 60% untuk iklan berbayar di Instagram, TikTok dan LinkedIn, sisanya untuk konten organik.", count: 6)
            m.notch.showCatchUp()
        case "catchup":
            m.catchUp = ["Budget disepakati Rp45 juta per bulan, sekitar 60% untuk iklan.", "Daniel tanya timeline. Kamu jawab launch 5 Januari.",
                         "Tugas baru: Rina kirim proposal revisi hari Jumat."]
            m.notch.showCatchUp()
        case "answer": ask(q, full, "Answered in 5.0 s · claude-cli", secondsAgo: 4); m.notch.showQuestion()
        case "empty": m.notch.showQuestion()
        case "drafting": ask(q, "", "Drafting answer…", secondsAgo: 1); m.notch.showQuestion()
        case "nofile": m.answerFromNotes("Berapa retainer bulanannya?", aiFailed: false)
        default: break   // collapsed
        }
        m.notch.state.pinned = s != "collapsed" && s != "hover"
    }

    static func shareCheck(_ m: AppModel, _ s: String) {
        switch s {
        case "checking": m.hiddenRunning = true
        case "hidden", "visible":
            m.config.lastHiddenCheck = s + "|15 Dec 2026"
            m.hiddenDetails = PrompterCheck.Result(hidden: s == "hidden", valid: true, noise: 0.8, shown: s == "hidden" ? 0.9 : 31.4, control: 32.6).details
        case "notsure": m.hiddenNotSure = true
        case "permission": m.needsScreenPermission = true
        default: m.config.lastHiddenCheck = ""
        }
    }
}
