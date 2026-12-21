import SwiftUI
import AppKit
import AVFoundation

// MARK: notes window

struct LibraryView: View {
    @EnvironmentObject var model: AppModel

    var filtered: [Meeting] {
        model.libQuery.isEmpty ? model.meetings : Store.search(model.libQuery, in: model.meetings).map(\.meeting)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 280)
            PanelCard {
                Group {
                    if let id = model.libSelection, let m = model.meetings.first(where: { $0.id == id }) { MeetingDetail(st: model.detailState(m)).id(m.id) }
                    else {
                        VStack(spacing: 10) {
                            HushGlyph.onLight.frame(width: 64, height: 58).opacity(0.5)
                            Text(model.meetings.isEmpty ? "No meetings yet" : "Pick a meeting").font(Theme.serif(28))
                            Text("Record one from the menu bar, or import an audio file.").font(Theme.ui(13)).foregroundStyle(Theme.ink3)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding([.top, .bottom, .trailing], 12)
        }
        .background(Theme.paper)
        .tint(Theme.indigo)
        .frame(minWidth: 960, minHeight: 600)
        .onAppear { model.reload() }
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                HushGlyph.onLight.frame(width: 28, height: 25)
                Text("Hush").font(Theme.ui(17, .semibold)).kerning(-0.3)
                Spacer()
                Button { model.toggleRecording() } label: {
                    (Text(model.isRecording ? "■" : "●").font(Theme.symbol(14, .semibold)) + Text(model.isRecording ? " Stop" : " Record")).padding(.horizontal, 10).frame(minHeight: 30)
                }.buttonStyle(FilledButton(bg: model.isRecording ? Theme.ink : Theme.indigo))
            }
            TextField("Search words, people, tasks", text: $model.libQuery)
                .textFieldStyle(.plain).font(Theme.ui(13)).padding(.horizontal, 10).frame(minHeight: 34)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.input)).overlay(RoundedRectangle(cornerRadius: Theme.Radius.input).stroke(Theme.line))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(groups, id: \.0) { g in
                            Text(g.0.uppercased()).font(Theme.ui(11, .semibold)).kerning(0.6).foregroundStyle(Theme.ink3).padding(.top, 8).padding(.horizontal, 8)
                            ForEach(g.1, id: \.id) { m in row(m).id(m.id) }
                        }
                    }
                }
                .onAppear { if let s = model.libSelection { proxy.scrollTo(s, anchor: .center) } }
                .onChange(of: model.libSelection) { s in if let s { withAnimation { proxy.scrollTo(s, anchor: .center) } } }
            }
            Spacer(minLength: 0)
            HStack {
                Button { model.importAudio() } label: { Label("Import audio", systemImage: "square.and.arrow.down") }.buttonStyle(LinkStyle(color: Theme.ink2))
                Spacer()
            }.font(Theme.ui(12))
            let open = model.meetings.reduce(0) { $0 + ($1.summary?.actionItems.filter { !$0.done }.count ?? 0) }
            Text("Open tasks across meetings: \(open)").font(Theme.ui(12)).foregroundStyle(Theme.ink3)
        }
        .padding(.horizontal, 14).padding(.vertical, 18)
    }

    var groups: [(String, [Meeting])] {
        let cal = Calendar.current
        var out: [(String, [Meeting])] = []
        for m in filtered {
            let key = cal.isDateInToday(m.createdAt) ? "Today" : cal.isDateInYesterday(m.createdAt) ? "Yesterday" : {
                let f = DateFormatter(); f.dateFormat = "EEE d MMM"; return f.string(from: m.createdAt) }()
            if let i = out.firstIndex(where: { $0.0 == key }) { out[i].1.append(m) } else { out.append((key, [m])) }
        }
        return out
    }

    func row(_ m: Meeting) -> some View {
        let selected = model.libSelection == m.id
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return Button { model.libSelection = m.id } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(m.title).font(Theme.serif(18)).foregroundStyle(Theme.ink).lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(f.string(from: m.createdAt)) · \(formatTime(m.duration)) · \(m.speakers.count) speaker\(m.speakers.count == 1 ? "" : "s")")
                    if let b = model.busy[m.id] { Text(b).foregroundStyle(.orange).lineLimit(1) }
                    else if m.status != .ready { Text(m.status.rawValue) }
                }.font(Theme.ui(12)).foregroundStyle(Theme.ink3)
                if let b = model.busy[m.id], let pct = Double(b.split(separator: "(").last?.prefix(while: { $0.isNumber }) ?? "") {
                    ProgressView(value: pct / 100).tint(Theme.indigo)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(RowStyle(selected: selected))
    }
}
