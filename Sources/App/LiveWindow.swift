import SwiftUI
import AppKit
import AVFoundation

// MARK: live meeting window

/// Opens only from "Open notes" (menu bar, notch). No Record or Stop here: Record is in the menu bar, ⌃⌥R and the
/// library; Stop is in the notch (or the menu bar with the floating prompter). Catch-up and answers use the notes
/// language (Settings → Notes language); app labels stay in the app's language.
struct LiveWindow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var tab = LiveTab.shared
    @ObservedObject var scroll = LiveScroll.shared
    @ObservedObject var cal = LiveCalendar.shared
    var attendees: [String] { cal.attendees }
    var nextEvent: CalendarEvent? { cal.nextEvent }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.line)
            titleBlock
            HStack(spacing: Theme.Space.s22) {
                tabButton("My notes", 0); tabButton("Live transcript", 1)
                Spacer()
            }
            .padding(.horizontal, Theme.Space.s24).padding(.top, Theme.Space.s10)
            Divider().overlay(Theme.line)

            Group {
                if tab.index == 0 { notes } else { transcript }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(Theme.line)
            if model.isRecording { bottomBar } else { startHint }
        }
        .background(Theme.panel)
        .tint(Theme.indigo)
        .frame(minWidth: 560, minHeight: 640)
        .onAppear {
            loadCalendar(); if !model.isRecording { tab.index = 0 }
            // The title field would take focus with its text selected, and the first key typed would replace the title.
            DispatchQueue.main.async { NSApp.windows.first { $0.title == "Hush Live" }?.makeFirstResponder(nil) }
        }
        .onChange(of: model.isRecording) { _ in loadCalendar() }
        .onChange(of: model.config.calendarNames) { _ in loadCalendar() }
    }

    // MARK: header and title

    var header: some View {
        HStack(spacing: Theme.Space.s10) {
            HushGlyph(dot: model.isRecording ? Theme.rec : Theme.indigo, dotScale: model.isRecording ? 1.35 : 1).frame(width: 24, height: 22)
            Text(model.isRecording ? "Recording" : "Not recording").font(Theme.ui(Theme.TextSize.body, .semibold))
            if model.isRecording {
                Text(formatTime(model.elapsed)).font(Theme.ui(Theme.TextSize.body).monospacedDigit()).foregroundStyle(Theme.ink3)
                Pill(text: model.recordingMode == .call ? "Online call" : "In the room")
            }
            Spacer()
            Text(model.isRecording ? (model.notchStyle ? "Stop is in the notch" : "Stop is in the menu bar") : "Start: menu bar or ⌃⌥R")
                .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
        }
        .padding(.horizontal, Theme.Space.s18).padding(.vertical, Theme.Space.s12)
    }

    var language: String { LiveLabels.notesLanguage(model.config.notesLanguage, transcription: model.config.language) }

    var titleBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            if model.isRecording {
                TextField("Meeting title", text: $model.liveTitle).textFieldStyle(.plain).font(Theme.serif(Theme.TextSize.displayL))
                Text(LiveLabels.subtitle(call: model.recordingMode == .call, attendees: attendees, userName: model.config.userName, language: language))
                    .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
            } else {
                Text(nextEvent?.title ?? "Your next meeting").font(Theme.serif(Theme.TextSize.displayL)).lineLimit(1)
                Text(nextEvent.map(nextLine) ?? "Notes in \(language) · stay on this Mac")
                    .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
            }
        }
        .padding(.horizontal, Theme.Space.s24).padding(.top, Theme.Space.s16).frame(maxWidth: .infinity, alignment: .leading)
    }

    func nextLine(_ e: CalendarEvent) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return (["Next on your calendar", f.string(from: e.start)] + (e.attendees.isEmpty ? [] : [LiveLabels.people(e.attendees)])).joined(separator: " · ")
    }

    /// Reads Calendar only when the user turned Calendar names on and access is allowed. Never asks for access.
    func loadCalendar() {
        let c = CalendarService.shared
        guard model.config.calendarNames, c.access == .allowed else { cal.attendees = []; cal.nextEvent = nil; return }
        let now = LibraryQA.now
        let span = LiveLabels.calendarSpan(now: now)
        if model.isRecording { cal.attendees = c.attendees(from: span.from, to: span.to); cal.nextEvent = nil }
        else { cal.attendees = []; cal.nextEvent = c.upcoming(now: now).first }
    }

    func tabButton(_ title: String, _ i: Int) -> some View {
        Button { tab.index = i } label: {
            Text(title).font(Theme.ui(Theme.TextSize.body, tab.index == i ? .semibold : .medium))
        }.buttonStyle(TabStyle(selected: tab.index == i))
    }

    // MARK: My notes

    var notes: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            Text(model.isRecording ? "Type what matters to you. The summary uses your notes as hints."
                                   : "Write points before the meeting. They join its notes when you record.")
                .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
            TextEditor(text: $model.liveNotes).font(Theme.ui(Theme.TextSize.bodyL)).scrollContentBackground(.hidden)
                .padding(Theme.Space.s8).background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
            if model.isRecording && !model.liveNotes.isEmpty {
                Text("Saved with the meeting when you stop").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ok)
            }
        }.padding(Theme.Space.s20)
    }

    // MARK: Live transcript (PR #8: grey partials, then the final text in the same row; auto-scroll + "Jump to bottom")

    var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.s12) {
                    if model.liveLines.isEmpty {
                        Text(model.isRecording ? "Listening… lines appear a few seconds after people speak."
                                               : "Not recording. Start from the menu bar or ⌃⌥R; lines appear here a few seconds after people speak.")
                            .font(Theme.ui(Theme.TextSize.body)).foregroundStyle(Theme.ink3).padding(.top, Theme.Space.s8)
                    }
                    ForEach(model.liveLines) { l in
                        HStack(alignment: .top, spacing: Theme.Space.s12) {
                            Text(LiveLabels.speaker(l.who, userName: model.config.userName, attendees: attendees)).font(Theme.ui(Theme.TextSize.bodyS, .semibold))
                                .foregroundStyle(l.who == "me" ? Theme.ink : Theme.speaker2).lineLimit(1).frame(width: 60, alignment: .leading)
                            VStack(alignment: .leading, spacing: Theme.Space.s4) {
                                // Rough text (still changing) is grey; the final text replaces it in the same row.
                                Text(l.text).font(Theme.ui(Theme.TextSize.bodyL)).foregroundStyle(l.isPartial ? AnyShapeStyle(Theme.ink3) : AnyShapeStyle(.primary))
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    .accessibilityLabel(l.isPartial ? "Rough text: \(l.text)" : l.text)
                                if let q = l.question {
                                    Text(q == model.prompterQuestion ? "Question · answer is on the prompter"
                                         : (model.config.prompterAutoAnswer ? "Question · pick it on the prompter for an answer" : "Question · press ⌃⌥A for an answer"))
                                        .font(Theme.ui(Theme.TextSize.small, .semibold)).foregroundStyle(Theme.indigo)
                                }
                            }
                        }
                        .padding(l.question != nil ? Theme.Space.s10 : 0)
                        .background(l.question != nil ? Theme.indigoSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                        .id(l.id)
                    }
                    if showCatchUp { catchUpCard.id("catchup") }
                    if showAsk { askCard.id("ask") }
                    Color.clear.frame(height: 1).id("bottom").onAppear { scroll.follow = true }
                }
                .padding(Theme.Space.s20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay(alignment: .bottomTrailing) {
                if !scroll.follow {
                    Button { scroll.follow = true; withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } label: {
                        Label("Jump to bottom", systemImage: "arrow.down").font(Theme.ui(Theme.TextSize.bodyS, .semibold)).padding(.horizontal, Theme.Space.s6).frame(minHeight: 30)
                    }
                    .buttonStyle(OutlineButton()).background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.input)).padding(Theme.Space.s16)
                }
            }
            .onChange(of: model.liveLines) { _ in if scroll.follow { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } }
            .onChange(of: model.catchUp) { _ in withAnimation { proxy.scrollTo("catchup", anchor: .bottom) } }
            .onChange(of: model.catchUpNote) { _ in withAnimation { proxy.scrollTo("catchup", anchor: .bottom) } }
            .onChange(of: model.askAnswer) { _ in withAnimation { proxy.scrollTo("ask", anchor: .bottom) } }
            .onChange(of: model.askError) { _ in withAnimation { proxy.scrollTo("ask", anchor: .bottom) } }
            .onAppear {
                // A scroll up in this window pauses auto-scroll (content that grows does not send scroll events).
                guard scroll.monitor == nil else { return }
                scroll.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                    if e.window?.title == "Hush Live", e.scrollingDeltaY > 0 { LiveScroll.shared.follow = false }
                    return e
                }
            }
            .onDisappear { if let m = scroll.monitor { NSEvent.removeMonitor(m); scroll.monitor = nil } }
        }
    }

    var showCatchUp: Bool { model.catchUpBusy || !model.catchUp.isEmpty || model.catchUpNote != nil || model.catchUpError != nil }
    var showAsk: Bool { model.askBusy || model.askAnswer != nil || model.askError != nil }

    /// A quiet line under a card: Hush's own hint, in the app's language.
    func quiet(_ s: String) -> some View {
        Text(s).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
    }

    func aiError(_ e: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            Text("The AI did not answer.").font(Theme.ui(Theme.TextSize.body, .semibold)).foregroundStyle(Theme.warningTitle)
            quiet("AI error: \(e). Check the AI in Settings.").textSelection(.enabled)
        }
    }

    var catchUpCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s8) {
                Text("What you ").font(Theme.serif(Theme.TextSize.displayS)) + Text("missed").font(Theme.serif(Theme.TextSize.displayS, italic: true))
                Text("last 5 minutes").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
                Spacer()
                if !model.catchUpBusy {
                    Button("Close") { model.catchUp = []; model.catchUpNote = nil; model.catchUpError = nil }
                        .buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small))
                }
            }
            if model.catchUpBusy { ProgressView().controlSize(.small) }
            ForEach(model.catchUp, id: \.self) { b in
                HStack(alignment: .top, spacing: Theme.Space.s8) { Text("•").font(Theme.symbol(Theme.TextSize.body)); Text(b).fixedSize(horizontal: false, vertical: true) }
                    .font(Theme.ui(Theme.TextSize.body)).textSelection(.enabled)
            }
            if let n = model.catchUpNote { quiet(n) }
            if let e = model.catchUpError { aiError(e) }
        }
        .padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.catchupBg, in: RoundedRectangle(cornerRadius: Theme.Radius.callout))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.callout).stroke(Theme.catchupLine))
    }

    var askCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s6) {
            Text(model.askQuestion.map { "You asked: “\($0)”" } ?? "You asked").font(Theme.ui(Theme.TextSize.small, .semibold)).foregroundStyle(Theme.ink3)
            if model.askBusy { ProgressView().controlSize(.small) }
            if let a = model.askAnswer { Text(a).font(Theme.ui(Theme.TextSize.body)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            if let n = model.askNote { quiet(n) }
            if let e = model.askError { aiError(e) }
        }
        .padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.callout))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.callout).stroke(Theme.line))
    }

    // MARK: bottom

    var bottomBar: some View {
        VStack(spacing: Theme.Space.s10) {
            HStack(spacing: Theme.Space.s4) {
                Text("Tell everyone you are taking notes.").foregroundStyle(Theme.ink3)
                Button("Copy consent message") { model.copyConsent() }.buttonStyle(LinkStyle())
            }.font(Theme.ui(Theme.TextSize.small))
            HStack(spacing: Theme.Space.s8) {
                TextField("Ask anything about this meeting", text: $model.askText)
                    .textFieldStyle(.plain).font(Theme.ui(Theme.TextSize.body)).padding(.horizontal, Theme.Space.s14).frame(minHeight: 40)
                    .background(Theme.card, in: Capsule()).overlay(Capsule().stroke(Theme.line))
                    .onSubmit { model.askLive(); tab.index = 1 }
                Button { model.whatDidIMiss(); tab.index = 1 } label: { Text("What did I miss?").padding(.horizontal, Theme.Space.s14).frame(minHeight: 40) }
                    .buttonStyle(FilledButton(bg: Theme.indigo)).disabled(model.catchUpBusy)
            }
        }
        .padding(.horizontal, Theme.Space.s18).padding(.vertical, Theme.Space.s12)
    }

    /// Not recording: no Record button, the hint names where to start.
    var startHint: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s10) {
            Circle().fill(Theme.rec).frame(width: 6, height: 6)
            Text("After you start, the transcript tab reads “Listening…”. Lines appear a few seconds after people speak.")
                .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.s18).padding(.vertical, Theme.Space.s14)
    }
}

/// Calendar data for the Live window, loaded when it opens or recording starts or stops (not on every redraw).
final class LiveCalendar: ObservableObject {
    static let shared = LiveCalendar()
    /// Attendees of the event the recording overlaps (empty when Calendar names are off).
    @Published var attendees: [String] = []
    /// The next event, shown while not recording so notes can start early.
    @Published var nextEvent: CalendarEvent?
}

final class LiveTab: ObservableObject {
    static let shared = LiveTab()
    @Published var index = 1
}

/// Auto-scroll of the live transcript follows new text until the user scrolls up;
/// it starts again at the bottom or with "Jump to bottom".
final class LiveScroll: ObservableObject {
    static let shared = LiveScroll()
    @Published var follow = true
    var monitor: Any?
}

/// QA only (`--qa`): HUSH_QA_LIVE=<state> puts the Live window in one state for screenshots. Open the window with
/// `--open live`; HUSH_QA_SNAPSHOT saves "Hush Live.png". Names need HUSH_QA_FAKE_CALENDAR=1, Calendar names on in
/// config.json, and HUSH_QA_CLOCK (10:12 is inside the fake "Campaign kickoff"). Never starts a real recording.
///   call, notes, room (runs the real no-AI catch-up and ask: use {"provider":"none"}), listening, partial, jump,
///   catchup-busy, asking, ai-error, idle
///   HUSH_QA_USER=<name>   the user's name for this run (not saved)
enum LiveQA {
    static func run(_ m: AppModel) {
        guard let s = QA.env("HUSH_QA_LIVE") else { return }
        if let u = QA.env("HUSH_QA_USER") { m.config.userName = u }
        let call = [("them", "Budget kita 45 juta per bulan, sekitar 60% untuk iklan berbayar."), ("me", "Siap, sisanya untuk produksi konten."),
                    ("them", "Timeline untuk campaign pertama gimana?"), ("me", "5 Januari masih realistis. Minggu depan kita finalisasi strategi.")]
        func lines(_ ls: [(String, String)]) { for (who, t) in ls { m.addLiveForDemo(LiveLine(t: 0, who: who, text: t)) } }
        if s != "idle" { m.isRecording = true; m.elapsed = 768; m.recordingMode = .call; m.liveTitle = "Campaign kickoff" }
        LiveTab.shared.index = 1
        switch s {
        case "call":
            lines(call)
            m.catchUp = ["Budget disepakati Rp45 juta per bulan, sekitar 60% untuk iklan.", "Daniel tanya timeline. Kamu jawab 5 Januari."]
        case "notes":
            lines(call); LiveTab.shared.index = 0
            m.liveNotes = "Daniel: launch 5 Jan\nBudget 45 jt, 60% ads. Ask about TikTok split."
        case "room":
            m.recordingMode = .room; m.elapsed = 1445; m.liveTitle = "Weekly content review"
            lines([("room", "Konten minggu ini 12 post, tiga sudah approve."), ("room", "Reels yang kemarin performanya paling bagus.")])
            m.whatDidIMiss()
            m.askText = "TikTok split?"; m.askLive()
        case "listening": break
        case "partial":   // rough grey text in the last row; the final text later replaces it in the same row
            lines(Array(call.prefix(3)))
            m.liveLines.append(LiveLine(t: 0, who: "me", text: "5 Januari masih realistis, minggu", isPartial: true))
        case "jump":      // enough rows that the bottom is out of view, auto-scroll paused: "Jump to bottom" shows
            for _ in 0..<4 { lines(call) }
            LiveScroll.shared.follow = false
        case "catchup-busy":
            lines(call); m.catchUpBusy = true
        case "asking":
            lines(call); m.askQuestion = "TikTok split?"; m.askBusy = true
        case "ai-error":
            lines(call)
            m.catchUpError = "claude exit 1: Not logged in · Please run /login"
            m.askQuestion = "TikTok split?"; m.askError = "claude exit 1: Not logged in · Please run /login"
        default:   // idle: not recording, notes prepared for the next meeting
            LiveTab.shared.index = 0
            m.liveNotes = "Ask Daniel: TikTok split, approval flow"
        }
    }
}
