import SwiftUI
import AppKit
import AVFoundation

// MARK: live meeting window

struct LiveWindow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var tab = LiveTab.shared
    @ObservedObject var scroll = LiveScroll.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HushGlyph(dot: model.isRecording ? Theme.rec : Theme.indigo, dotScale: model.isRecording ? 1.35 : 1).frame(width: 24, height: 22)
                Text(model.isRecording ? "Recording" : "Not recording").font(Theme.ui(14, .semibold))
                if model.isRecording { Text(formatTime(model.elapsed)).font(Theme.ui(14).monospacedDigit()).foregroundStyle(Theme.ink3) }
                Pill(text: model.recordingMode == .call ? "Online call" : "In the room")
                Spacer()
                Button(model.prompterVisible ? "Hide prompter ⌃⌥H" : "Show prompter ⌃⌥H") { model.togglePrompter() }.buttonStyle(OutlineButton()).frame(height: 30)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            Divider().overlay(Theme.line)

            VStack(alignment: .leading, spacing: 4) {
                TextField("Meeting title", text: $model.liveTitle).textFieldStyle(.plain).font(Theme.serif(32))
                Text(model.recordingMode == .call ? "You and the call · notes stay on this Mac" : "Everyone in the room · notes stay on this Mac")
                    .font(Theme.ui(13)).foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 24).padding(.top, 16).frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 22) {
                tabButton("My notes", 0); tabButton("Live transcript", 1)
                Spacer()
            }
            .padding(.horizontal, 24).padding(.top, 10)
            Divider().overlay(Theme.line)

            Group {
                if tab.index == 0 { notes } else { transcript }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(Theme.line)
            bottomBar
        }
        .background(Theme.panel)
        .tint(Theme.indigo)
        .frame(minWidth: 560, minHeight: 640)
    }

    func tabButton(_ title: String, _ i: Int) -> some View {
        Button { tab.index = i } label: {
            Text(title).font(Theme.ui(14, tab.index == i ? .semibold : .medium))
        }.buttonStyle(TabStyle(selected: tab.index == i))
    }

    var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Type what matters to you. The summary uses your notes as hints.").font(Theme.ui(12)).foregroundStyle(Theme.ink3)
            TextEditor(text: $model.liveNotes).font(Theme.ui(15)).scrollContentBackground(.hidden)
                .padding(8).background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
        }.padding(20)
    }

    var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if model.liveLines.isEmpty {
                        Text(model.isRecording ? "Listening… lines appear a few seconds after people speak." : "Start a recording from the menu bar.")
                            .font(Theme.ui(14)).foregroundStyle(Theme.ink3).padding(.top, 8)
                    }
                    ForEach(model.liveLines) { l in
                        HStack(alignment: .top, spacing: 12) {
                            Text(l.who == "me" ? "You" : l.who == "room" ? "Room" : "Them").font(Theme.ui(13, .semibold))
                                .foregroundStyle(l.who == "me" ? Theme.ink : Theme.speaker2).frame(width: 52, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                // Rough text (still changing) is grey; the final text replaces it in the same row.
                                Text(l.text).font(Theme.ui(15)).foregroundStyle(l.isPartial ? AnyShapeStyle(Theme.ink3) : AnyShapeStyle(.primary))
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    .accessibilityLabel(l.isPartial ? "Rough text: \(l.text)" : l.text)
                                if let q = l.question {
                                    Text(q == model.prompterQuestion ? "Question · answer is on the prompter"
                                         : (model.config.prompterAutoAnswer ? "Question · pick it on the prompter for an answer" : "Question · press ⌃⌥A for an answer"))
                                        .font(Theme.ui(12, .semibold)).foregroundStyle(Theme.indigo)
                                }
                            }
                        }
                        .padding(l.question != nil ? 10 : 0)
                        .background(l.question != nil ? Theme.indigoSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                        .id(l.id)
                    }
                    if model.catchUpBusy || !model.catchUp.isEmpty { catchUpCard.id("catchup") }
                    if model.askBusy || model.askAnswer != nil { askCard.id("ask") }
                    Color.clear.frame(height: 1).id("bottom").onAppear { scroll.follow = true }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay(alignment: .bottomTrailing) {
                if !scroll.follow {
                    Button { scroll.follow = true; withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } label: {
                        Label("Jump to bottom", systemImage: "arrow.down").font(Theme.ui(13, .semibold)).padding(.horizontal, 6).frame(minHeight: 30)
                    }
                    .buttonStyle(OutlineButton()).background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.input)).padding(16)
                }
            }
            .onChange(of: model.liveLines) { _ in if scroll.follow { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } }
            .onChange(of: model.catchUp) { _ in withAnimation { proxy.scrollTo("catchup", anchor: .bottom) } }
            .onChange(of: model.askAnswer) { _ in withAnimation { proxy.scrollTo("ask", anchor: .bottom) } }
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

    var catchUpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("What you ").font(Theme.serif(22)) + Text("missed").font(Theme.serif(22, italic: true))
                Text("last 5 minutes").font(Theme.ui(12)).foregroundStyle(Theme.ink3)
                Spacer()
                if !model.catchUpBusy { Button("Close") { model.catchUp = [] }.buttonStyle(LinkStyle()).font(Theme.ui(10)).tint(Theme.indigo) }
            }
            if model.catchUpBusy { ProgressView().controlSize(.small) }
            ForEach(model.catchUp, id: \.self) { b in
                HStack(alignment: .top, spacing: 8) { Text("•").font(Theme.symbol(14)); Text(b).fixedSize(horizontal: false, vertical: true) }.font(Theme.ui(14))
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.catchupBg, in: RoundedRectangle(cornerRadius: Theme.Radius.callout))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.callout).stroke(Theme.catchupLine))
    }

    var askCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("You asked").font(Theme.ui(12, .semibold)).foregroundStyle(Theme.ink3)
            if model.askBusy { ProgressView().controlSize(.small) }
            if let a = model.askAnswer { Text(a).font(Theme.ui(14)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.callout))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.callout).stroke(Theme.line))
    }

    var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Text("Tell everyone you are taking notes.").foregroundStyle(Theme.ink3)
                Button("Copy consent message") { model.copyConsent() }.buttonStyle(LinkStyle()).tint(Theme.indigo)
            }.font(Theme.ui(12))
            HStack(spacing: 8) {
                if model.isRecording {
                    Button { model.stopRecording() } label: {
                        HStack(spacing: 8) { RoundedRectangle(cornerRadius: Theme.Radius.tag).fill(Theme.onFill).frame(width: 9, height: 9); Text("Stop") }
                            .padding(.horizontal, 16).frame(minHeight: 40)
                    }.buttonStyle(FilledButton(bg: Theme.ink))
                } else {
                    Button { model.startRecording(mode: model.recordingMode) } label: {
                        HStack(spacing: 8) { Circle().fill(Theme.onFill).frame(width: 9, height: 9); Text("Record") }.padding(.horizontal, 16).frame(minHeight: 40)
                    }.buttonStyle(FilledButton(bg: Theme.indigo))
                }
                TextField("Ask anything about this meeting", text: $model.askText)
                    .textFieldStyle(.plain).font(Theme.ui(14)).padding(.horizontal, 14).frame(minHeight: 40)
                    .background(Theme.card, in: Capsule()).overlay(Capsule().stroke(Theme.line))
                    .onSubmit { model.askLive() }
                Button { model.whatDidIMiss(); tab.index = 1 } label: { Text("What did I miss?").padding(.horizontal, 14).frame(minHeight: 40) }
                    .buttonStyle(FilledButton(bg: Theme.indigo)).disabled(model.catchUpBusy)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }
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
