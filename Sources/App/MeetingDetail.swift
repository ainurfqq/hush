import SwiftUI
import AppKit
import AVFoundation

final class DetailState: ObservableObject {
    @Published var meeting: Meeting
    @Published var tab = 0
    private var base: Meeting          // the copy last read from disk: tells which fields the user changed
    init(_ m: Meeting) { meeting = m; base = m }

    /// Typed edits (title, my notes, speaker names) are saved on their own, a moment after typing stops,
    /// so they survive switching meetings or quitting. Only those fields are written, onto a fresh copy from disk,
    /// so a transcript that finished in the meantime is never overwritten.
    private var saveWork: DispatchWorkItem?
    func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveEdits() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    func saveEdits() {
        saveWork?.cancel()
        guard var cur = try? Store.load(meeting.id) else { return }
        var changed = false
        if meeting.title != base.title { cur.title = meeting.title; changed = true }
        if meeting.userNotes != base.userNotes { cur.userNotes = meeting.userNotes; changed = true }
        if meeting.speakerNames != base.speakerNames { cur.speakerNames = meeting.speakerNames; changed = true }
        if changed { try? Store.save(cur) }
        base.title = meeting.title; base.userNotes = meeting.userNotes; base.speakerNames = meeting.speakerNames
    }
    /// A newer copy arrived (processing finished, reload): keep pending edits, then show what is on disk.
    func refresh() {
        saveEdits()
        if let d = try? Store.load(meeting.id) { meeting = d; base = d }
    }
}

struct MeetingDetail: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var st: DetailState
    var meeting: Meeting { st.meeting }
    let tabs = ["Summary", "Transcript", "Tasks", "My notes", "Speakers"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    TextField("Title", text: $st.meeting.title, axis: .vertical)
                        .lineLimit(1...3).onSubmit { st.saveEdits(); model.reload() }
                        .textFieldStyle(.plain).font(Theme.serif(32))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let b = model.busy[meeting.id] { ProgressView().controlSize(.small); Text(b).font(Theme.ui(10)).foregroundStyle(Theme.ink3) }
                    Button("Copy as Markdown") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Markdown.export(meeting), forType: .string)
                    }.buttonStyle(OutlineButton()).frame(height: 32)
                    Menu {
                        Button("Export Markdown…") { model.export(meeting) }
                        Button("Transcribe again") { model.process(meeting.id) }.disabled(model.busy[meeting.id] != nil)
                        Button("Summarize again with \(model.config.provider.label)") { model.summarize(meeting.id) }.disabled(model.busy[meeting.id] != nil)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.folder(meeting.id)]) }
                        Divider()
                        Button("Delete meeting", role: .destructive) { model.confirmDelete(meeting) }
                    } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).frame(width: 36)
                }
                Text(meta).font(Theme.ui(13)).foregroundStyle(Theme.ink3)
                HStack(spacing: 8) {
                    Text("Speakers").font(Theme.ui(12)).foregroundStyle(Theme.ink3)
                    ForEach(Array(meeting.speakers.enumerated()), id: \.offset) { i, spk in
                        Button { st.tab = 4 } label: {
                            Pill(text: "\(meeting.displayName(spk)) · \(meeting.segments.filter { $0.speaker == spk }.count) ", glyph: "✎",
                                 fg: [Theme.accentDeep, Theme.speaker2, Theme.ok, Theme.ink2][i % 4],
                                 bg: [Theme.accentTint, Theme.speaker2Bg, Theme.okSoft, Theme.chip][i % 4])
                        }.buttonStyle(ChipStyle()).help("Rename speakers")
                    }
                }
                HStack(spacing: 22) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { i, t in
                        Button { st.tab = i } label: {
                            HStack(spacing: 6) {
                                Text(t).font(Theme.ui(14, st.tab == i ? .semibold : .medium))
                                if t == "Tasks", let n = meeting.summary?.actionItems.count, n > 0 { Pill(text: "\(n)") }
                            }
                        }.buttonStyle(TabStyle(selected: st.tab == i))
                    }
                }.padding(.top, 6)
            }
            .padding(.horizontal, 32).padding(.top, 24)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch st.tab {
                    case 0: summaryTab
                    case 1: transcriptTab
                    case 2: actionsTab
                    case 3: notesTab
                    default: speakersTab
                    }
                }.padding(.horizontal, 32).padding(.vertical, 22).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: model.meetings) { ms in if let fresh = ms.first(where: { $0.id == st.meeting.id }) { _ = fresh; st.refresh() } }
        .onChange(of: st.meeting.title) { _ in st.scheduleSave() }
        .onChange(of: st.meeting.userNotes) { _ in st.scheduleSave() }
        .onChange(of: st.meeting.speakerNames) { _ in st.scheduleSave() }
        .onDisappear { st.saveEdits() }
    }

    var meta: String {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM · HH:mm"
        let langs = Set(meeting.segments.compactMap(\.language)).sorted().map { $0 == "id" ? "Indonesian" : $0 == "en" ? "English" : $0 }
        return "\(f.string(from: meeting.createdAt)) · \(formatTime(meeting.duration))" + (langs.isEmpty ? "" : " · " + langs.joined(separator: " + "))
            + (meeting.summary.map { " · summary by \($0.provider)" } ?? "")
    }

    func heading(_ s: String) -> some View {
        Text(s.uppercased()).font(Theme.ui(12, .bold)).kerning(0.5).foregroundStyle(Theme.ink2).padding(.top, 8)
    }

    @ViewBuilder var summaryTab: some View {
        if let s = meeting.summary {
            Text(s.summary).font(Theme.ui(15)).lineSpacing(4).textSelection(.enabled)
            if !s.decisions.isEmpty { heading("Decisions"); ForEach(s.decisions, id: \.self) { Text("• \($0)").font(Theme.ui(14)).textSelection(.enabled) } }
            if !s.openQuestions.isEmpty { heading("Open questions"); ForEach(s.openQuestions, id: \.self) { Text("• \($0)").font(Theme.ui(14)).textSelection(.enabled) } }
        } else if let b = model.busy[meeting.id] {
            Text("Making the notes: \(b)").foregroundStyle(Theme.ink3)
        } else if meeting.segments.isEmpty {
            Text(meeting.status == .failed ? "Processing failed: \(meeting.error ?? "")" : "Not transcribed yet.").foregroundStyle(Theme.ink3)
            Button("Transcribe now") { model.process(meeting.id) }.buttonStyle(OutlineButton()).frame(width: 160, height: 34)
        } else {
            Button("Summarize with \(model.config.provider.label)") { model.summarize(meeting.id) }.buttonStyle(OutlineButton()).frame(height: 34)
        }
    }

    /// The live captions saved during the call (live.md): shown when there is no full transcript yet, or processing failed.
    var liveLog: String? {
        let url = Store.folder(meeting.id).appendingPathComponent("live.md")
        guard let t = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let body = t.replacingOccurrences(of: "# Live log\n\n", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    @ViewBuilder var transcriptTab: some View {
        if meeting.segments.isEmpty, let live = liveLog {
            Text(meeting.status == .failed
                 ? "The full transcript failed, so these are the live captions from the call. They are rougher, but nothing is lost."
                 : "Live captions from the call. The full transcript replaces them after processing.")
                .font(Theme.ui(13)).foregroundStyle(Theme.ink3)
            if meeting.status == .failed && model.busy[meeting.id] == nil {
                Button("Transcribe again") { model.process(meeting.id) }.buttonStyle(OutlineButton()).frame(width: 160, height: 34)
            }
            Text(live).font(Theme.ui(14)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(meeting.segments.enumerated()), id: \.offset) { _, s in
            HStack(alignment: .top, spacing: 12) {
                Text(formatTime(s.start)).font(Theme.ui(12).monospacedDigit()).foregroundStyle(Theme.ink3).frame(width: 46, alignment: .leading)
                Text(meeting.displayName(s.speaker)).font(Theme.ui(13, .semibold)).frame(width: 90, alignment: .leading)
                Text(s.text).font(Theme.ui(14)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder var actionsTab: some View {
        let items = meeting.summary?.actionItems ?? []
        if items.isEmpty { Text("No tasks found.").foregroundStyle(Theme.ink3) }
        ForEach(Array(items.enumerated()), id: \.offset) { i, a in
            HStack(alignment: .top, spacing: 12) {
                Toggle("", isOn: Binding(get: { a.done }, set: { v in
                    st.meeting.summary?.actionItems[i].done = v
                    if var cur = try? Store.load(meeting.id), cur.summary?.actionItems.indices.contains(i) == true {
                        cur.summary?.actionItems[i].done = v; try? Store.save(cur)
                    }
                    model.reload()
                }))
                    .toggleStyle(.checkbox).labelsHidden()
                VStack(alignment: .leading, spacing: 6) {
                    Text(a.task).font(Theme.ui(14)).strikethrough(a.done).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Pill(text: a.owner ?? "Unassigned", fg: Theme.accentDeep, bg: Theme.accentTint)
                        if let d = a.due { Pill(text: d) }
                    }
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button)).overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
            .opacity(a.done ? 0.6 : 1)
        }
        if !items.isEmpty {
            Button("Copy tasks for WhatsApp") {
                let text = items.filter { !$0.done }.map { "• \($0.task) — \($0.owner ?? "?")\($0.due.map { ", \($0)" } ?? "")" }.joined(separator: "\n")
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString("*\(meeting.title)*\n" + text, forType: .string)
            }.buttonStyle(OutlineButton()).frame(width: 220, height: 34)
        }
    }

    @ViewBuilder var notesTab: some View {
        Text("Your own notes from this meeting. The summary uses them as hints.").font(Theme.ui(12)).foregroundStyle(Theme.ink3)
        TextEditor(text: Binding(get: { st.meeting.userNotes ?? "" }, set: { st.meeting.userNotes = $0 }))
            .font(Theme.ui(14)).scrollContentBackground(.hidden).frame(minHeight: 220).padding(8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button)).overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
        SaveButton(title: "Save notes", outline: true) { st.saveEdits(); model.reload() }.frame(width: 120, height: 32)
    }

    @ViewBuilder var speakersTab: some View {
        if meeting.speakers.isEmpty {
            Text("Speakers appear here after the full transcript is made. Then you can give each one a real name.")
                .font(Theme.ui(13)).foregroundStyle(Theme.ink3)
            if model.busy[meeting.id] == nil {
                Button("Transcribe now") { model.process(meeting.id) }.buttonStyle(OutlineButton()).frame(width: 160, height: 34)
            }
        } else {
        Text("Give speakers real names. The transcript and export use these names. Click Summarize again to use them in the summary too.").font(Theme.ui(13)).foregroundStyle(Theme.ink3)
        ForEach(meeting.speakers, id: \.self) { spk in
            HStack {
                Text(spk == "me" ? "Me" : spk.replacingOccurrences(of: "spk", with: "Speaker ")).frame(width: 90, alignment: .leading)
                TextField("Name", text: Binding(get: { meeting.speakerNames[spk] ?? "" }, set: { st.meeting.speakerNames[spk] = $0 }),
                          onCommit: { st.saveEdits(); model.reload() })
                Text("\(meeting.segments.filter { $0.speaker == spk }.count) turns").font(Theme.ui(10)).foregroundStyle(Theme.ink3)
            }
        }
        SaveButton(title: "Save names", outline: true) { st.saveEdits(); model.reload() }.frame(width: 120, height: 32)
        }
    }
}
