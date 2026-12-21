import SwiftUI
import AppKit
import AVFoundation

// MARK: menu bar popover

struct MenuContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) var openWindow
    @ObservedObject var flash = MenuRowFlash.shared
    @ObservedObject var setup = SetupState.shared
    var copied: Bool { flash.on }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s14) {
            if model.isRecording { recording } else { idle }
            if let e = model.lastError {
                VStack(alignment: .leading, spacing: 4) {
                    Text(e).font(Theme.ui(10)).foregroundStyle(Theme.rec).lineLimit(4)
                    Button("Dismiss") { model.lastError = nil }.buttonStyle(LinkStyle()).font(Theme.ui(10))
                }
            }
            Divider()
            VStack(spacing: 0) {
                MenuRow(icon: "doc.text", title: "Open library", shortcut: "⌘O") { open("library") }
                    .keyboardShortcut("o", modifiers: .command)
                MenuRow(icon: copied ? "checkmark" : "doc.on.clipboard", title: copied ? "Consent message copied" : "Copy consent message",
                        shortcut: nil, done: copied) {
                    model.copyConsent(); MenuRowFlash.shared.flash()
                }
                MenuRow(icon: "gearshape", title: "Settings…", shortcut: "⌘,") { open("settings") }
                    .keyboardShortcut(",", modifiers: .command)
                if Updater.available {
                    MenuRow(icon: "arrow.down.circle", title: "Check for updates…", shortcut: nil) { Updater.shared.checkNow() }
                }
                Divider().padding(.vertical, Theme.Space.s4)
                MenuRow(icon: "power", title: "Quit Hush", shortcut: "⌘Q") { NSApp.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.horizontal, -Theme.Space.s8)
        }
        .padding(Theme.Space.s16)
        .frame(width: 340)
        .background(Theme.panel)
        .tint(Theme.indigo)
        .onAppear { model.openWindowAction = { id in openWindow(id: id); NSApp.activate(ignoringOtherApps: true) }; setup.refresh() }
    }

    func open(_ id: String) { openWindow(id: id); NSApp.activate(ignoringOtherApps: true) }

    @ViewBuilder var idle: some View {
        HStack(spacing: Theme.Space.s10) {
            HushGlyph.onLight.frame(width: 30, height: 27)
            VStack(alignment: .leading, spacing: 1) {
                Text("Hush").font(Theme.ui(Theme.TextSize.title, .semibold)).kerning(Theme.Tracking.title * Theme.TextSize.title)
                Text(model.config.provider.shortName.map { "Ready · AI: \($0)" } ?? "Ready · No AI")
                    .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            Spacer()
            Pill(text: "On this Mac", fg: Theme.ok, bg: Theme.okSoft)
        }
        if let p = NotesProgress.pick(busy: model.busy, order: model.meetings.map(\.id)) { notesCard(p) }
        HStack(spacing: Theme.Space.s4) {
            SegmentButton(title: "Online call", on: model.recordingMode == .call) { model.recordingMode = .call }
            SegmentButton(title: "In the room", on: model.recordingMode == .room) { model.recordingMode = .room }
        }
        .padding(Theme.Space.s3).background(Theme.chip, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .accessibilityElement(children: .contain).accessibilityLabel("Recording mode")
        Text(model.recordingMode == .call ? "Hears your mic as \"Me\" and the call as everyone else. No bot joins."
                                          : "Uses the mic only and tells the voices in the room apart.")
            .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
        if !setup.engines { enginesWarning }
        // Button heights: the styles add 6 pt above and below, so 36 and 30 draw at Cape's 48 and 42.
        Button { model.startRecording(mode: model.recordingMode) } label: {
            HStack(spacing: Theme.Space.s8) {
                Circle().fill(Theme.onFill).frame(width: 10, height: 10); Text("Start recording")
                Text("⌃⌥R").opacity(0.8).font(Theme.symbol(Theme.TextSize.small))
            }
            .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(FilledButton(bg: Theme.indigo))
        Button { model.importAudio() } label: { Text("Import an audio file…").frame(maxWidth: .infinity, minHeight: 30) }
            .buttonStyle(OutlineButton())
        // Until the first meeting: the consent reminder of the old "How to use" step lives here.
        if model.meetings.isEmpty {
            NoticeCard(title: "Before your first recording", text: "Tell people you are taking notes. Hush has a message ready to paste in the chat.",
                       kind: .accent, link: copied ? "Consent message copied" : "Copy consent message") {
                model.copyConsent(); MenuRowFlash.shared.flash()
            }
        }
        Divider()
        HStack(alignment: .center, spacing: Theme.Space.s10) {
            VStack(alignment: .leading, spacing: Theme.Space.s2) {
                Button { model.togglePrompter() } label: {
                    Text("Prompter ").font(Theme.ui(Theme.TextSize.bodyS, .semibold))
                        + Text(model.prompterVisible ? "on · ⌃⌥H" : "off · ⌃⌥H").font(Theme.ui(Theme.TextSize.bodyS)).foregroundColor(Theme.ink3)
                }.buttonStyle(LinkStyle(color: Theme.ink))
                hiddenStatus
            }
            Spacer()
            Toggle("Auto-answer", isOn: Binding(get: { model.config.prompterAutoAnswer }, set: { model.config.prompterAutoAnswer = $0; model.saveConfig() }))
                .toggleStyle(.checkbox).font(Theme.ui(Theme.TextSize.small))
        }
        let recent = Array(model.meetings.filter { $0.status == .ready }.prefix(3))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s2) {
                Text("RECENT").font(Theme.ui(Theme.TextSize.caption, .semibold)).kerning(Theme.Tracking.caps * Theme.TextSize.caption)
                    .foregroundStyle(Theme.ink3).padding(.bottom, Theme.Space.s4)
                ForEach(recent, id: \.id) { m in
                    Button { model.libSelection = m.id; open("library") } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s8) {
                            // Two lines, like the library sidebar, instead of cutting the title off.
                            Text(m.title).font(Theme.serif(Theme.TextSize.displayXS)).lineLimit(2).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: Theme.Space.s8)
                            let n = m.summary?.actionItems.count ?? 0
                            Text(formatTime(m.duration) + (n > 0 ? " · \(n) task\(n == 1 ? "" : "s")" : ""))
                                .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize()
                        }.padding(.horizontal, Theme.Space.s8).padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(RowStyle(radius: Theme.Radius.segment)).padding(.horizontal, -Theme.Space.s8)
                }
            }
        }
    }

    /// After Stop: the notes being written, with the progress the library row already shows.
    func notesCard(_ p: NotesProgress) -> some View {
        let title = model.meetings.first(where: { $0.id == p.id })?.title ?? "your meeting"
        return VStack(alignment: .leading, spacing: Theme.Space.s6) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s8) {
                Text("Writing notes: \(title)").font(Theme.ui(Theme.TextSize.small, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer()
                if let pct = p.percent { Text("\(pct)%").font(Theme.ui(Theme.TextSize.small).monospacedDigit()).foregroundStyle(Theme.ink3) }
            }
            if let pct = p.percent {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.line)
                        Capsule().fill(Theme.indigo).frame(width: g.size.width * CGFloat(min(100, pct)) / 100)
                    }
                }.frame(height: 4)
            }
            Text("\(p.step) · you can record again").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).lineLimit(1)
        }
        .padding(.horizontal, Theme.Space.s12).padding(.vertical, Theme.Space.s10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control).stroke(Theme.line))
        .accessibilityElement(children: .combine)
    }

    /// Shown when the first download did not finish: recordings still work, but speakers are not told apart
    /// and the notes take longer, so say it before the meeting, not after.
    @ViewBuilder var enginesWarning: some View {
        NoticeCard(title: setup.downloading ? "The speech files are still downloading" : "The speech files are not fully downloaded",
                   text: setup.downloading ? setup.downloadLine
                   : (setup.downloadLine.isEmpty ? (Engines.check().prefix(2).allSatisfy { $0.1 }
                      ? "You can record now. Speakers are told apart once the download finishes."
                      : "You can record now. The notes are written after the download finishes.") : setup.downloadLine),
                   kind: .warning, link: setup.downloading ? nil : "Finish the download") { setup.downloadModels() }
    }

    @ViewBuilder var hiddenStatus: some View {
        let parts = model.config.lastHiddenCheck.split(separator: "|").map(String.init)
        if model.needsScreenPermission {
            HStack(spacing: Theme.Space.s6) {
                Text("Needs Screen Recording permission").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
                Button("Open Settings") { model.openScreenRecordingSettings() }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small))
            }
        } else if let h = model.hiddenCheck {
            Text(h).font(Theme.ui(Theme.TextSize.caption)).foregroundStyle(h.hasPrefix("Hidden") ? Theme.ok : Theme.rec).lineLimit(3)
        } else if parts.count == 2 {
            // One text with the link inline, so a wrap keeps "Check again" after the date.
            let status: AttributedString = {
                var s = AttributedString(parts[0] == "hidden" ? "Hidden from screen sharing · checked \(parts[1]) " : "Last check (\(parts[1])): visible in screen sharing ")
                s.foregroundColor = parts[0] == "hidden" ? Theme.ok : Theme.rec
                var link = AttributedString("Check again"); link.link = URL(string: "hush-menu:check-again"); link.foregroundColor = Theme.indigo
                return s + link
            }()
            Text(status).font(Theme.ui(Theme.TextSize.small)).fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { _ in model.checkPrompterHidden(); return .handled })
        } else {
            Button("Run screen-share check") { model.checkPrompterHidden() }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small))
        }
    }

    @ViewBuilder var recording: some View {
        HStack(spacing: Theme.Space.s10) {
            Circle().fill(Theme.rec).frame(width: 11, height: 11).overlay(Circle().stroke(Theme.rec.opacity(0.18), lineWidth: 6))
                .padding(.horizontal, Theme.Space.s3)
            Text("Recording").font(Theme.serif(Theme.TextSize.displayS))
            Text(formatTime(model.elapsed)).font(Theme.ui(Theme.TextSize.body).monospacedDigit()).foregroundStyle(Theme.ink3)
            Spacer()
            Pill(text: model.recordingMode == .call ? "Online call" : "In the room")
        }
        VStack(alignment: .leading, spacing: Theme.Space.s6) {
            LevelRow(label: model.recordingMode == .room ? "Room" : "You", level: model.micLevel)
            if model.recordingMode == .call { LevelRow(label: "Call audio", level: model.sysLevel) }
            if !model.silentWarning && !model.callSilentWarning {
                Text("Hearing you\(model.recordingMode == .call ? " and the call" : "")").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ok)
            }
        }
        if model.silentWarning {
            NoticeCard(title: "Hush hears nothing",
                       text: model.recordingMode == .call ? "No sound for 30 seconds. Is your mic muted, or the call on mute?"
                                                          : "No sound for 30 seconds. Is your mic muted?",
                       kind: .warning)
        } else if model.callSilentWarning {
            NoticeCard(title: "Hush hears you, but not the call",
                       text: "Turn on Hush under Screen & System Audio Recording, then keep talking. Nothing is lost.",
                       kind: .warning, link: "Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
        }
        if let q = model.recentQuestions.last, let qt = q.question { questionCard(qt, heard: q.heardAt) }
        // The Live window is optional now: it is where your own notes go.
        Button { open("live") } label: { Text("Open notes").frame(maxWidth: .infinity, minHeight: 30) }.buttonStyle(OutlineButton())
        Button { model.stopRecording() } label: {
            HStack(spacing: Theme.Space.s8) { RoundedRectangle(cornerRadius: Theme.Radius.tag).fill(Theme.onFill).frame(width: 10, height: 10); Text("Stop and make notes") }
                .frame(maxWidth: .infinity, minHeight: 36)
        }.buttonStyle(FilledButton(bg: Theme.ink))
        Text("Notes in a few minutes, on this Mac").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity)
    }

    /// The last question heard, and where its answer is. The asker's name needs the calendar (another ticket).
    func questionCard(_ question: String, heard: Date) -> some View {
        // The notch or prompter holds this question (drafting or answered), not an older one.
        let answered = model.prompterQuestion == question
        return VStack(alignment: .leading, spacing: Theme.Space.s6) {
            HStack(spacing: Theme.Space.s8) {
                Pill(text: "Question caught", fg: Theme.indigo, bg: Theme.accentTint)
                Text(ago(heard)).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
            }
            Text("“\(question)”").font(Theme.ui(Theme.TextSize.body)).fixedSize(horizontal: false, vertical: true)
            Button(answered ? (model.notchStyle ? "Answer is in the notch" : "Answer is in the prompter") : "Answer it · ⌃⌥A") {
                if answered { model.presentAnswer() } else { model.answerLastQuestion() }
            }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small))
        }
        .padding(Theme.Space.s12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.indigoSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
    }
}

/// A titled card with plain words and at most one action: warnings, and the first-run consent reminder.
struct NoticeCard: View {
    enum Kind { case warning, accent }
    let title: String
    let text: String
    let kind: Kind
    var link: String? = nil
    var action: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            Text(title).font(Theme.ui(Theme.TextSize.small, .semibold)).foregroundStyle(kind == .warning ? Theme.warningTitle : Theme.ink)
            Text(text).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(kind == .warning ? Theme.warningText : Theme.ink2)
                .fixedSize(horizontal: false, vertical: true).lineLimit(3)
            if let link { Button(link, action: action).buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.small)) }
        }
        .padding(.horizontal, Theme.Space.s12).padding(.vertical, Theme.Space.s10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(kind == .warning ? Theme.warningBg : Theme.indigoSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control).stroke(kind == .warning ? Theme.warningLine : Theme.accentTint))
    }
}

struct SegmentButton: View {
    let title: String; let on: Bool; let action: () -> Void
    @StateObject var h = HoverBox()
    var body: some View {
        Button(action: action) {
            Text(title).font(Theme.ui(13, on ? .semibold : .medium)).foregroundStyle(on ? Theme.ink : Theme.ink2)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.segment).fill(on ? Theme.card : (h.on ? Theme.card.opacity(0.5) : .clear))
                    .shadow(color: on ? Theme.segmentShadow : .clear, radius: 1, y: 1))
        }
        .buttonStyle(.plain).tracksHover(h).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Native-feeling menu row: icon, label, right-aligned shortcut, soft hover background.
struct MenuRow: View {
    let icon: String
    let title: String
    let shortcut: String?
    var done = false        // green with a check for a moment, like the Save buttons ("Consent message copied")
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s10) {
                Image(systemName: icon).font(Theme.symbol(Theme.TextSize.bodyS)).foregroundStyle(done ? Theme.ok : Theme.ink2).frame(width: 18)
                Text(title).font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(done ? Theme.ok : Theme.ink)
                Spacer()
                if let s = shortcut { Text(s).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3) }
            }
            .padding(.horizontal, Theme.Space.s8).padding(.vertical, Theme.Space.s6)
            .background(done ? Theme.okSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.segment))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle(radius: Theme.Radius.segment))
    }
}

/// Brief "copied" confirmation on the consent row.
final class MenuRowFlash: ObservableObject {
    static let shared = MenuRowFlash()
    @Published var on = false
    func flash() { on = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { self.on = false } }
}

func ago(_ d: Date) -> String {
    let s = Int(Date().timeIntervalSince(d))
    return s < 60 ? "\(max(1, s)) s ago" : "\(s / 60) min ago"
}

struct LevelRow: View {
    let label: String; let level: Float
    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(Theme.ui(12)).foregroundStyle(Theme.ink2).frame(width: 70, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line)
                    Capsule().fill(level > 0.01 ? Theme.ok : Theme.ink3).frame(width: g.size.width * CGFloat(min(1, level * 8)))
                }
            }.frame(height: 6)
        }
    }
}

/// QA only (--qa), for screenshots of the popover states:
///   HUSH_QA_MENU=<states, comma-separated>   recording, question, silent, callsilent, busy, copied, prompter
///   HUSH_QA_MENU_SNAPSHOT=<folder>            after 3 s saves menu.png (the "menupreview" window) and statusbar.png
///                                             (the menu bar button, as drawn in the menu bar's appearance), prints
///                                             MENUBAR_APPEARANCE <name>, then quits
enum MenuQA {
    static func run(_ m: AppModel) {
        if let s = QA.env("HUSH_QA_MENU") {
            let on = Set(s.split(separator: ",").map { String($0) })
            if on.contains("prompter") { m.prompterVisible = true }
            if on.contains("copied") { MenuRowFlash.shared.on = true }
            if on.contains("busy"), let id = m.meetings.first?.id { m.busy[id] = "Transcribing 3/5 (53%)" }
            if !on.isDisjoint(with: ["recording", "question", "silent", "callsilent"]) {
                m.isRecording = true; m.elapsed = 768; m.micLevel = 0.04; m.sysLevel = 0.09
            }
            if on.contains("question") {
                var l = LiveLine(t: 0, who: "them", text: "Timeline untuk campaign pertama gimana?"); l.heardAt = Date().addingTimeInterval(-4)
                m.addLiveForDemo(l)
                m.prompterQuestion = m.recentQuestions.last?.question; m.prompterAnswer = "5 Januari masih realistis."
            }
            if on.contains("silent") { m.elapsed = 185; m.micLevel = 0; m.sysLevel = 0; m.silentWarning = true }
            if on.contains("callsilent") { m.elapsed = 62; m.sysLevel = 0; m.callSilentWarning = true }
        }
        guard let dir = QA.env("HUSH_QA_MENU_SNAPSHOT") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            func save(_ v: NSView?, _ name: String) {
                guard let v, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("SNAPSHOT_MISSING \(name)"); return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
            }
            save(NSApp.windows.first { $0.title == "Hush Menu Preview" }?.contentView, "menu.png")
            let bar = NSApp.windows.first { String(describing: type(of: $0)).contains("StatusBar") }?.contentView
            print("MENUBAR_APPEARANCE \(bar?.effectiveAppearance.name.rawValue ?? "none")")
            save(bar, "statusbar.png")
            fflush(stdout); exit(0)
        }
    }
}
