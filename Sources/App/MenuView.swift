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
        VStack(alignment: .leading, spacing: 14) {
            if model.isRecording { recording } else { idle }
            if let e = model.lastError {
                VStack(alignment: .leading, spacing: 4) {
                    Text(e).font(Theme.ui(10)).foregroundStyle(Theme.rec).lineLimit(4)
                    Button("Dismiss") { model.lastError = nil }.buttonStyle(LinkStyle()).font(Theme.ui(10))
                }
            }
            Divider()
            VStack(spacing: 0) {
                MenuRow(icon: "doc.text", title: "Open notes", shortcut: "⌘O") { open("library") }
                    .keyboardShortcut("o", modifiers: .command)
                MenuRow(icon: "doc.on.clipboard", title: copied ? "Consent message copied" : "Copy consent message", shortcut: nil) {
                    model.copyConsent(); MenuRowFlash.shared.flash()
                }
                MenuRow(icon: "gearshape", title: "Settings…", shortcut: "⌘,") { open("settings") }
                    .keyboardShortcut(",", modifiers: .command)
                if Updater.available {
                    MenuRow(icon: "arrow.down.circle", title: "Check for updates…", shortcut: nil) { Updater.shared.checkNow() }
                }
                Divider().padding(.vertical, 4)
                MenuRow(icon: "power", title: "Quit Hush", shortcut: "⌘Q") { NSApp.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.horizontal, -8)
        }
        .padding(16)
        .frame(width: 340)
        .background(Theme.panel)
        .tint(Theme.indigo)
        .onAppear { model.openWindowAction = { id in openWindow(id: id); NSApp.activate(ignoringOtherApps: true) }; setup.refresh() }
    }

    func open(_ id: String) { openWindow(id: id); NSApp.activate(ignoringOtherApps: true) }

    @ViewBuilder var idle: some View {
        HStack(spacing: 10) {
            HushGlyph.onLight.frame(width: 30, height: 27)
            VStack(alignment: .leading, spacing: 1) {
                Text("Hush").font(Theme.ui(16, .semibold)).kerning(-0.3)
                Text("Ready · AI: \(model.config.provider.label.components(separatedBy: " (").first ?? "")")
                    .font(Theme.ui(12)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            Spacer()
            Pill(text: "On this Mac", fg: Theme.ok, bg: Theme.okSoft)
        }
        HStack(spacing: 4) {
            SegmentButton(title: "Online call", on: model.recordingMode == .call) { model.recordingMode = .call }
            SegmentButton(title: "In the room", on: model.recordingMode == .room) { model.recordingMode = .room }
        }
        .padding(3).background(Theme.chip, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .accessibilityElement(children: .contain).accessibilityLabel("Recording mode")
        Text(model.recordingMode == .call ? "Hears your mic as \"Me\" and the call as everyone else. No bot joins."
                                          : "Uses the mic only and tells the voices in the room apart.")
            .font(Theme.ui(12)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
        if !setup.engines { enginesWarning }
        Button { model.startRecording(mode: model.recordingMode) } label: {
            HStack(spacing: 8) { Circle().fill(Theme.onFill).frame(width: 10, height: 10); Text("Start recording"); Text("⌃⌥R").opacity(0.8).font(Theme.symbol(12)) }
                .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(FilledButton(bg: Theme.indigo))
        Button { model.importAudio() } label: { Text("Import an audio file…").frame(maxWidth: .infinity, minHeight: 36) }
            .buttonStyle(OutlineButton())
        Divider()
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Button { model.togglePrompter() } label: {
                    Text("Prompter ").font(Theme.ui(13, .semibold)) + Text(model.prompterVisible ? "on · ⌃⌥H" : "off · ⌃⌥H").font(Theme.ui(13)).foregroundColor(Theme.ink3)
                }.buttonStyle(LinkStyle(color: Theme.ink))
                hiddenStatus
            }
            Spacer()
            Toggle("Auto-answer", isOn: Binding(get: { model.config.prompterAutoAnswer }, set: { model.config.prompterAutoAnswer = $0; model.saveConfig() }))
                .toggleStyle(.checkbox).font(Theme.ui(12))
        }
        let recent = Array(model.meetings.filter { $0.status == .ready }.prefix(3))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("RECENT").font(Theme.ui(11, .semibold)).kerning(0.6).foregroundStyle(Theme.ink3)
                ForEach(recent, id: \.id) { m in
                    Button { model.libSelection = m.id; open("library") } label: {
                        HStack {
                            Text(m.title).font(Theme.serif(17)).lineLimit(1)
                            Spacer()
                            let n = m.summary?.actionItems.count ?? 0
                            Text(formatTime(m.duration) + (n > 0 ? " · \(n) task\(n == 1 ? "" : "s")" : "")).font(Theme.ui(12)).foregroundStyle(Theme.ink3)
                        }.padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(RowStyle(radius: 6)).padding(.horizontal, -8)
                }
            }
        }
    }

    /// Shown when the first download did not finish: recordings still work, but speakers are not told apart
    /// and the notes take longer, so say it before the meeting, not after.
    @ViewBuilder var enginesWarning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The speech files are not fully downloaded.").font(Theme.ui(12, .semibold))
            Text(setup.downloading ? setup.downloadLine
                 : (setup.downloadLine.isEmpty ? (Engines.check().prefix(2).allSatisfy { $0.1 }
                    ? "You can record now, but speakers will not be told apart until the download finishes."
                    : "You can record now. The notes are written after the download finishes.") : setup.downloadLine))
                .font(Theme.ui(12)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true).lineLimit(3)
            if !setup.downloading { Button("Finish the download") { setup.downloadModels() }.buttonStyle(LinkStyle()).font(Theme.ui(12)) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.chip, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }

    @ViewBuilder var hiddenStatus: some View {
        let parts = model.config.lastHiddenCheck.split(separator: "|").map(String.init)
        if model.needsScreenPermission {
            HStack(spacing: 6) {
                Text("Needs Screen Recording permission").font(Theme.ui(12)).foregroundStyle(Theme.ink3)
                Button("Open Settings") { model.openScreenRecordingSettings() }.buttonStyle(LinkStyle()).font(Theme.ui(12))
            }
        } else if let h = model.hiddenCheck {
            Text(h).font(Theme.ui(11)).foregroundStyle(h.hasPrefix("Hidden") ? Theme.ok : Theme.rec).lineLimit(3)
        } else if parts.count == 2 {
            HStack(spacing: 6) {
                Text(parts[0] == "hidden" ? "Hidden from screen capture · checked \(parts[1])" : "Last check (\(parts[1])): visible in screen capture")
                    .font(Theme.ui(12)).foregroundStyle(parts[0] == "hidden" ? Theme.ok : Theme.rec)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Check again") { model.checkPrompterHidden() }.buttonStyle(LinkStyle()).font(Theme.ui(12))
            }
        } else {
            Button("Run screen-share check") { model.checkPrompterHidden() }.buttonStyle(LinkStyle()).font(Theme.ui(12))
        }
    }

    @ViewBuilder var recording: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.rec).frame(width: 11, height: 11).overlay(Circle().stroke(Theme.rec.opacity(0.18), lineWidth: 6))
            Text("Recording").font(Theme.serif(22))
            Text(formatTime(model.elapsed)).font(Theme.ui(14).monospacedDigit()).foregroundStyle(Theme.ink3)
            Spacer()
            Pill(text: model.recordingMode == .call ? "Online call" : "In the room")
        }
        VStack(alignment: .leading, spacing: 6) {
            LevelRow(label: model.recordingMode == .room ? "Room" : "You", level: model.micLevel)
            if model.recordingMode == .call { LevelRow(label: "Call audio", level: model.sysLevel) }
            if model.silentWarning {
                Label("Hush hears nothing for 30 s. Check the mic and the call audio.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(Theme.ui(10))
            } else if model.callSilentWarning {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Hush hears you, but not the call. Is \"Screen & System Audio Recording\" on for Hush?", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(Theme.ui(10)).fixedSize(horizontal: false, vertical: true)
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }.buttonStyle(LinkStyle()).font(Theme.ui(10))
                }
            } else {
                Text("Hearing you\(model.recordingMode == .call ? " and the call" : "")").font(Theme.ui(12)).foregroundStyle(Theme.ok)
            }
        }
        if let q = model.recentQuestions.last, let qt = q.question {
            VStack(alignment: .leading, spacing: 6) {
                HStack { Pill(text: "Question caught", fg: Theme.indigo, bg: Theme.indigoSoft); Text(ago(q.heardAt)).font(Theme.ui(12)).foregroundStyle(Theme.ink3) }
                Text("“\(qt)”").font(Theme.ui(14)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.indigoSoft.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        }
        Button { open("live") } label: { Text("Open live window").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(OutlineButton())
        Button { model.stopRecording() } label: {
            HStack(spacing: 8) { RoundedRectangle(cornerRadius: Theme.Radius.tag).fill(Theme.onFill).frame(width: 10, height: 10); Text("Stop and make notes") }
                .frame(maxWidth: .infinity, minHeight: 40)
        }.buttonStyle(FilledButton(bg: Theme.ink))
        Text("Notes in a few minutes, on this Mac").font(Theme.ui(12)).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity)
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
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Theme.ink2).frame(width: 18)
                Text(title).font(Theme.ui(13)).foregroundStyle(Theme.ink)
                Spacer()
                if let s = shortcut { Text(s).font(Theme.ui(12)).foregroundStyle(Theme.ink3) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle(radius: 6))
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
