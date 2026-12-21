import SwiftUI
import AppKit
import AVFoundation

// MARK: notes window

struct LibraryView: View {
    @EnvironmentObject var model: AppModel

    var query: String { model.libQuery.trimmingCharacters(in: .whitespaces) }
    var searching: Bool { !query.isEmpty }
    var filtered: [Meeting] {
        searching ? Store.search(query, in: model.meetings).map(\.meeting) : model.meetings
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 280)
            PanelCard {
                Group {
                    if let id = model.libSelection, let m = model.meetings.first(where: { $0.id == id }) { MeetingDetail(st: model.detailState(m)).id(m.id) }
                    else { LibraryHome() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding([.top, .bottom, .trailing], Theme.Space.s12)
        }
        .background(Theme.paper)
        .tint(Theme.indigo)
        .frame(minWidth: 960, minHeight: 600)
        .onAppear { model.reload() }
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s14) {
            HStack(spacing: Theme.Space.s8) {
                HushGlyph.onLight.frame(width: 28, height: 25)
                Text("Hush").font(Theme.ui(Theme.TextSize.title, .semibold)).kerning(-0.3)
                Spacer()
                Button { model.toggleRecording() } label: {
                    Text(model.isRecording ? "■" : "●").font(Theme.symbol(Theme.TextSize.small, .semibold)) + Text(model.isRecording ? "  Stop" : "  Record")
                }.buttonStyle(FilledButton(bg: model.isRecording ? Theme.ink : Theme.indigo))
            }
            HStack(spacing: Theme.Space.s8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
                TextField("Search words, people, tasks", text: $model.libQuery).textFieldStyle(.plain)
            }
            .font(Theme.ui(Theme.TextSize.bodyS)).padding(.horizontal, Theme.Space.s10).frame(minHeight: 34)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.input))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.input).stroke(searching ? Theme.indigo : Theme.line))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.s4) {
                        if searching {
                            caps("\(filtered.count) meeting\(filtered.count == 1 ? "" : "s")")
                            if filtered.isEmpty {
                                Text("No meeting mentions “\(query)”.")
                                    .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink2).padding(.horizontal, Theme.Space.s8).padding(.top, Theme.Space.s4)
                            }
                            ForEach(filtered, id: \.id) { m in row(m).id(m.id) }
                        } else if model.meetings.isEmpty {
                            Text("Your meetings appear here after you record or import one.")
                                .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, Theme.Space.s8).padding(.top, Theme.Space.s8)
                        } else {
                            ForEach(groups, id: \.0) { g in
                                caps(g.0)
                                ForEach(g.1, id: \.id) { m in row(m).id(m.id) }
                            }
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
            }.font(Theme.ui(Theme.TextSize.small))
        }
        .padding(.horizontal, Theme.Space.s14).padding(.vertical, Theme.Space.s18)
    }

    func caps(_ s: String) -> some View {
        Text(s.uppercased()).font(Theme.ui(Theme.TextSize.caption, .semibold)).kerning(0.6).foregroundStyle(Theme.ink3)
            .padding(.top, Theme.Space.s8).padding(.horizontal, Theme.Space.s8)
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
        let time = f.string(from: m.createdAt)
        return Button { model.libSelection = m.id } label: {
            VStack(alignment: .leading, spacing: Theme.Space.s3) {
                Text(m.title).font(Theme.serif(Theme.TextSize.displayXS)).foregroundStyle(Theme.ink).lineLimit(2)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if searching {
                    if let hit = LibraryText.searchLine(m, query: query) { searchLine(hit) }
                    Text(meta(dayName(m.createdAt), time, LibraryText.people(m)))
                        .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
                } else {
                    Text(meta(time, formatTime(m.duration), LibraryText.people(m)))
                        .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                status(m)
            }
            .padding(Theme.Space.s10).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(RowStyle(selected: selected))
    }

    /// One step line in plain words while notes are made, never cut off; a failed meeting says what to do.
    @ViewBuilder func status(_ m: Meeting) -> some View {
        if let b = model.busy[m.id], let p = NotesProgress.pick(busy: [m.id: b], order: [m.id]) {
            Text(LibraryText.stepLine(p))
                .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.indigo).fixedSize(horizontal: false, vertical: true)
            if let pct = p.percent {   // drawn, not a ProgressView: that one turns grey when the window is not in front
                GeometryReader { g in
                    Capsule().fill(Theme.indigo).frame(width: g.size.width * CGFloat(min(pct, 100)) / 100)
                }.frame(height: 3).background(Capsule().fill(Theme.line)).padding(.top, Theme.Space.s2)
            }
        } else if m.status == .failed {
            Text("Notes not made. Open to try again.").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.rec)
        } else if m.status == .recording {
            Text("Recording…").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.rec)
        } else if m.status != .ready {
            Text("Waiting to make notes…").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
        }
    }

    /// `Daniel: "…words around the match…"` with the match marked.
    func searchLine(_ hit: (who: String?, text: String)) -> some View {
        var s = AttributedString(hit.text)
        var from = s.startIndex
        while let r = s[from...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            s[r].backgroundColor = Theme.accentTint; s[r].foregroundColor = Theme.accentDeep
            from = r.upperBound
        }
        let quoted = Text("“") + Text(s) + Text("”")
        return (hit.who.map { Text("\($0): ") + quoted } ?? quoted)
            .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink2).lineLimit(3).fixedSize(horizontal: false, vertical: true)
    }

    func meta(_ parts: String...) -> String { parts.filter { !$0.isEmpty }.joined(separator: " · ") }

    func dayName(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        let f = DateFormatter(); f.dateFormat = "EEE d MMM"; return f.string(from: d)
    }
}

// MARK: home (nothing selected)

/// The Library with no meeting open: today's date, the next meetings from Calendar and the open tasks of past meetings.
struct LibraryHome: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var st = HomeState()

    var calendarOn: Bool { model.config.calendarNames && CalendarService.shared.access == .allowed }
    var now: Date { LibraryQA.now }

    var body: some View {
        let tasks = LibraryText.openTasks(model.meetings)
        let left = calendarOn ? st.events.filter { Calendar.current.isDate($0.start, inSameDayAs: now) }.count : nil
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s24) {
                VStack(alignment: .leading, spacing: Theme.Space.s4) {
                    headline
                    Text(LibraryText.homeSubline(meetingsLeft: left, openTasks: tasks.count, hasNotes: !model.meetings.isEmpty))
                        .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink2)
                }
                if model.meetings.isEmpty {
                    firstNotes
                    nextMeetings
                } else {
                    HStack(alignment: .top, spacing: Theme.Space.s24) {
                        nextMeetings.frame(maxWidth: .infinity, alignment: .leading)
                        openTasks(tasks).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.s32).padding(.vertical, Theme.Space.s32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: loadEvents)
        .onChange(of: model.config.calendarNames) { _ in loadEvents() }
        // Again when a window comes to the front: Calendar access may have been given since, and the hour moves on.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in loadEvents() }
    }

    /// Read when the home appears, not on every redraw: EventKit reads are synchronous. Never asks for access.
    func loadEvents() { st.events = calendarOn ? CalendarService.shared.upcoming(now: now) : [] }

    var headline: some View {
        let f = DateFormatter(); f.dateFormat = "EEEE, d "
        let m = DateFormatter(); m.dateFormat = "MMMM"
        return (Text(f.string(from: now)) + Text(m.string(from: now)).font(Theme.serif(Theme.TextSize.displayXL, italic: true)))
            .font(Theme.serif(Theme.TextSize.displayXL)).foregroundStyle(Theme.ink)
    }

    func caps(_ s: String, _ tail: String = "") -> some View {
        (Text(s.uppercased()).font(Theme.ui(Theme.TextSize.caption, .semibold)).kerning(0.6) + Text(tail).font(Theme.ui(Theme.TextSize.caption)))
            .foregroundStyle(Theme.ink3)
    }

    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
    }

    func note(_ s: String) -> some View {
        Text(s).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: first day

    var firstNotes: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s10) {
            Text("Your first notes").font(Theme.ui(Theme.TextSize.body, .semibold))
            Text("When a meeting starts, click Record or press ⌃⌥R. Hush stays out of the call and writes the notes after you stop.")
                .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Space.s8) {
                Button { model.toggleRecording() } label: {
                    Text("●").font(Theme.symbol(Theme.TextSize.small, .semibold)) + Text("  Record")
                }.buttonStyle(FilledButton(bg: Theme.indigo)).fixedSize()
                Button("Import an audio file…") { model.importAudio() }.buttonStyle(OutlineButton()).frame(width: 170, height: 32)
            }.padding(.top, Theme.Space.s4)
        }
        .padding(Theme.Space.s16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(Theme.ink3, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    // MARK: next meetings

    var nextMeetings: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s10) {
            caps("Next meetings", " from calendar")
            if !model.config.calendarNames {
                calendarOff("Turn on Calendar in Settings to see your next meetings here. Hush reads it on this Mac only.")
            } else if CalendarService.shared.access != .allowed {
                calendarOff("Hush cannot read Calendar. Turn it on again in Settings.")
            } else if st.events.isEmpty {
                note("No more meetings today or tomorrow.")
            } else {
                ForEach(Array(st.events.prefix(3).enumerated()), id: \.offset) { _, e in event(e) }
                note("Read from Calendar on this Mac. Names fill in after you record.")
            }
        }
    }

    func calendarOff(_ text: String) -> some View {
        card {
            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                Text(text).font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                Button("Open Settings") { model.openWindowAction?("settings") }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.bodyS))
            }
        }
    }

    func event(_ e: CalendarEvent) -> some View {
        let t = DateFormatter(); t.dateFormat = "HH:mm"
        let d = DateFormatter(); d.dateFormat = "EEE"
        let day = Calendar.current.isDate(e.start, inSameDayAs: now) ? "today" : d.string(from: e.start)
        let people = e.attendees.map { $0.split(separator: " ").first.map(String.init) ?? $0 }.joined(separator: ", ")
        return card {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s16) {
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    Text(t.string(from: e.start)).font(Theme.ui(Theme.TextSize.bodyS, .semibold).monospacedDigit())
                    Text(day).font(Theme.ui(Theme.TextSize.caption)).foregroundStyle(Theme.ink3)
                }.frame(width: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    Text(e.title).font(Theme.serif(Theme.TextSize.displayXS)).fixedSize(horizontal: false, vertical: true)
                    if !people.isEmpty { Text(people).font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3) }
                }
            }
        }
    }

    // MARK: open tasks

    func openTasks(_ open: [OpenTask]) -> some View {
        // Ticked here stay visible (struck through) until the window shows the home again.
        let all = LibraryText.openTasks(model.meetings.map { m in
            var m = m
            if let items = m.summary?.actionItems {
                for i in items.indices where st.ticked.contains("\(m.id)#\(i)") { m.summary?.actionItems[i].done = false }
            }
            return m
        })
        let shown = st.showAll ? all : Array(all.prefix(3))
        return VStack(alignment: .leading, spacing: Theme.Space.s10) {
            caps("Open tasks")
            if all.isEmpty { note("No open tasks. Tasks from your meetings show up here.") }
            ForEach(shown, id: \.key) { t in task(t, done: st.ticked.contains(t.key)) }
            if all.count > 3 {
                Button(st.showAll ? "Show fewer" : "See all \(open.count) tasks") { st.showAll.toggle() }
                    .buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.bodyS))
            }
        }
        .onDisappear { st.ticked = [] }
    }

    func task(_ t: OpenTask, done: Bool) -> some View {
        card {
            HStack(alignment: .top, spacing: Theme.Space.s10) {
                Toggle("", isOn: Binding(get: { done }, set: { v in
                    let ok = model.setTask(t.meetingID, index: t.index, task: t.item.task, done: v)
                    if v && ok { st.ticked.insert(t.key) } else { st.ticked.remove(t.key) }
                })).toggleStyle(.checkbox).labelsHidden()
                VStack(alignment: .leading, spacing: Theme.Space.s6) {
                    Text(t.item.task).font(Theme.ui(Theme.TextSize.body)).strikethrough(done).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Theme.Space.s6) {
                        if let o = t.item.owner { Pill(text: o, fg: Theme.accentDeep, bg: Theme.accentTint) }
                        if let d = t.item.due { Pill(text: d) }
                        Button(t.meetingTitle) { model.libSelection = t.meetingID }.buttonStyle(LinkStyle(color: Theme.ink3))
                            .font(Theme.ui(Theme.TextSize.small)).lineLimit(1)
                    }
                }
            }
        }
        .opacity(done ? 0.6 : 1)
    }
}

extension OpenTask { var key: String { "\(meetingID)#\(index)" } }

/// The home's own state (`@State` is a macro this toolchain cannot expand).
final class HomeState: ObservableObject {
    @Published var events: [CalendarEvent] = []
    @Published var showAll = false
    @Published var ticked: Set<String> = []   // ticked here: stay on screen, struck through, so a slip can be undone
}

// MARK: QA

/// QA only (`--qa`): put the Library in a state for screenshots.
///   HUSH_QA_SEARCH=<text>                     the sidebar search field holds this text
///   HUSH_QA_BUSY=<id>=<text>;<id>=<text>      these meetings show notes being made ("Transcribing 2/5 (53%)", "Summarizing…")
///   HUSH_QA_CLOCK=HH:mm                       the home reads Calendar as if it were this time today
enum LibraryQA {
    static func run(_ m: AppModel) {
        if let q = QA.env("HUSH_QA_SEARCH") { m.libQuery = q }
        for pair in (QA.env("HUSH_QA_BUSY") ?? "").split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { m.busy[kv[0]] = kv[1] }
        }
    }

    static var now: Date {
        guard let c = QA.env("HUSH_QA_CLOCK"), let h = Int(c.prefix(2)), let mm = Int(c.suffix(2)) else { return Date() }
        return Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(h * 3600 + mm * 60))
    }
}
