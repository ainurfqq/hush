import SwiftUI
import AppKit
import AVFoundation

final class DetailState: ObservableObject {
    @Published var meeting: Meeting
    @Published var tab = 0
    /// A time chip in the summary was clicked: the Transcript tab marks this line and offers a way back.
    struct Jump: Equatable { var index: Int; var quote: String }
    @Published var jump: Jump?
    /// When "My notes" were last saved: the quiet "Saved · 10:46" line.
    @Published var notesSavedAt: Date?
    /// The raw error behind "Show details" on the failed card.
    @Published var showDetails = false
    /// The Calendar event at the time of the recording (Settings → Calendar names on, access allowed), read once.
    @Published var event: CalendarEvent?
    private var eventRead = false
    private var base: Meeting          // the copy last read from disk: tells which fields the user changed
    init(_ m: Meeting) { meeting = m; base = m; DetailQA.apply(self) }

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
        if meeting.userNotes != base.userNotes { cur.userNotes = meeting.userNotes; changed = true; notesSavedAt = Date() }
        if meeting.speakerNames != base.speakerNames { cur.speakerNames = meeting.speakerNames; changed = true }
        if changed { try? Store.save(cur) }
        base.title = meeting.title; base.userNotes = meeting.userNotes; base.speakerNames = meeting.speakerNames
    }
    /// A newer copy arrived (processing finished, reload): keep pending edits, then show what is on disk.
    func refresh() {
        saveEdits()
        if let d = try? Store.load(meeting.id) { meeting = d; base = d }
    }

    /// Reads the Calendar event once. Never asks for access: Settings does that when the user turns the feature on.
    func readEvent(calendarOn: Bool) {
        guard !eventRead, calendarOn, CalendarService.shared.access == .allowed else { return }
        eventRead = true
        let start = meeting.createdAt
        event = CalendarService.shared.event(from: start, to: start.addingTimeInterval(max(meeting.duration, 60)))
    }

    func jump(to t: Double, quote: String) {
        guard let i = Stamp.segmentIndex(meeting.segments, at: t) else { return }
        jump = Jump(index: i, quote: quote); tab = 1
    }
}

struct MeetingDetail: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var st: DetailState
    var meeting: Meeting { st.meeting }
    var busy: String? { model.busy[meeting.id] }
    let tabs = ["Summary", "Transcript", "Tasks", "My notes", "Speakers"]
    static let chipColors: [(fg: Color, bg: Color)] = [(Theme.accentDeep, Theme.accentTint), (Theme.speaker2, Theme.speaker2Bg), (Theme.ok, Theme.okSoft), (Theme.ink2, Theme.chip)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, Theme.Space.s32).padding(.top, Theme.Space.s24)
            Divider().overlay(Theme.line)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.s10) {
                        switch st.tab {
                        case 0: summaryTab
                        case 1: transcriptTab
                        case 2: tasksTab
                        case 3: notesTab
                        default: speakersTab
                        }
                    }.padding(.horizontal, Theme.Space.s32).padding(.vertical, Theme.Space.s22).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: st.jump) { j in scroll(proxy, j) }
                .onAppear { scroll(proxy, st.jump) }
            }
        }
        .onAppear { st.readEvent(calendarOn: model.config.calendarNames) }
        .onChange(of: model.meetings) { ms in if ms.contains(where: { $0.id == st.meeting.id }) { st.refresh() } }
        .onChange(of: st.meeting.title) { _ in st.scheduleSave() }
        .onChange(of: st.meeting.userNotes) { _ in st.scheduleSave() }
        .onChange(of: st.meeting.speakerNames) { _ in st.scheduleSave() }
        .onDisappear { st.saveEdits() }
    }

    func scroll(_ proxy: ScrollViewProxy, _ j: DetailState.Jump?) {
        guard let j else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(j.index, anchor: .center) } }
    }

    // MARK: header

    var hasContent: Bool { meeting.summary != nil || !meeting.segments.isEmpty }

    var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s10) {
            HStack(alignment: .top, spacing: Theme.Space.s12) {
                TextField("Title", text: $st.meeting.title, axis: .vertical)
                    .lineLimit(1...4).onSubmit { st.saveEdits(); model.reload() }
                    .textFieldStyle(.plain).font(Theme.serif(Theme.TextSize.displayL))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if hasContent {
                    CopyButton(title: "Copy as Markdown", qaDone: DetailQA.has("copied")) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Markdown.export(meeting), forType: .string)
                    }
                }
                moreMenu
            }
            Text(meta).font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
            speakerRow
            HStack(spacing: Theme.Space.s22) {
                ForEach(Array(tabs.enumerated()), id: \.offset) { i, t in
                    Button { st.tab = i; st.jump = nil } label: {
                        HStack(spacing: Theme.Space.s6) {
                            Text(t).font(Theme.ui(Theme.TextSize.body, st.tab == i ? .semibold : .medium))
                            if t == "Tasks", openTasks > 0 { Pill(text: "\(openTasks) open") }
                        }.lineLimit(1).fixedSize()
                    }.buttonStyle(TabStyle(selected: st.tab == i))
                }
            }.padding(.top, Theme.Space.s6)
        }
    }

    var openTasks: Int { meeting.summary?.actionItems.filter { !$0.done }.count ?? 0 }

    var moreMenu: some View {
        Menu {
            Button("Export Markdown…") { model.export(meeting) }.disabled(!hasContent)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.folder(meeting.id)]) }
            Divider()
            Button(RetryLabel.summary) { model.summarize(meeting.id) }.disabled(busy != nil || meeting.segments.isEmpty)
            Button(RetryLabel.transcript) { model.process(meeting.id) }.disabled(busy != nil)
            Divider()
            Button("Delete meeting…", role: .destructive) { model.confirmDelete(meeting) }.disabled(!DeleteConfirm.allowed(meeting, busy: busy != nil))
        } label: {
            Image(systemName: "ellipsis").font(Theme.symbol(Theme.TextSize.bodyS, .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 32, height: 32)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More")
    }

    var meta: String {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM · HH:mm"
        let spoken = meeting.segments.compactMap(\.language)
        let counts = Dictionary(grouping: spoken, by: { $0 }).mapValues(\.count)   // most spoken first
        let langs = counts.keys.sorted { (counts[$0]!, $1) > (counts[$1]!, $0) }.map { NotesLanguage.name($0) ?? $0 }
        var parts = [f.string(from: meeting.createdAt), formatTime(meeting.duration)]
        if !langs.isEmpty { parts.append(langs.joined(separator: " + ")) }
        if !meeting.segments.isEmpty || busy != nil, let n = DetailText.notesLanguage(model.config.notesLanguage, spoken: spoken) { parts.append("notes in \(n)") }
        if let s = meeting.summary { parts.append("summary by \(s.provider)") }
        return parts.joined(separator: " · ")
    }

    func fromCalendar(_ spk: String) -> Bool {
        guard let e = st.event else { return false }
        return CalendarNames.fromCalendar(speaker: spk, name: meeting.displayName(spk), attendees: e.attendees, me: model.config.userName)
    }

    /// Speakers with their turn counts; before the transcript, the guests of the Calendar event.
    @ViewBuilder var speakerRow: some View {
        if !meeting.speakers.isEmpty {
            let fromCal = meeting.speakers.contains(where: fromCalendar)
            HStack(spacing: Theme.Space.s8) {
                Text("Speakers").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
                ForEach(Array(meeting.speakers.enumerated()), id: \.offset) { i, spk in
                    Button { st.tab = 4; st.jump = nil } label: {
                        SpeakerChip(text: chipName(spk) + " · \(meeting.segments.filter { $0.speaker == spk }.count)",
                                    calendar: fromCalendar(spk), color: Self.chipColors[i % 4])
                    }.buttonStyle(ChipStyle()).help("Rename speakers")
                }
                if fromCal, let e = st.event {
                    Text("from calendar event “\(e.title)”").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
            }
        } else if let guests = calendarGuests, !guests.isEmpty {
            HStack(spacing: Theme.Space.s8) {
                Text("From calendar").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
                ForEach(Array(guests.enumerated()), id: \.offset) { i, g in SpeakerChip(text: g, calendar: false, color: Self.chipColors[i % 4]) }
            }
        }
    }

    /// "Rina (you)", "Daniel", "Speaker 2".
    func chipName(_ spk: String) -> String {
        let n = meeting.displayName(spk)
        return spk == "me" && n != "Me" ? "\(n) (you)" : n
    }

    /// The event's people as the chips and the empty Speakers tab name them: you first, then the guests.
    var calendarGuests: [String]? {
        guard let e = st.event else { return nil }
        let me = CalendarNames.firstName(model.config.userName)
        return (me.isEmpty ? [] : ["\(me) (you)"]) + e.attendees.map(CalendarNames.firstName)
    }

    // MARK: summary

    func heading(_ s: String) -> some View {
        Text(s.uppercased()).font(Theme.ui(Theme.TextSize.small, .bold)).kerning(Theme.TextSize.small * Theme.Tracking.caps)
            .foregroundStyle(Theme.ink2).padding(.top, Theme.Space.s10)
    }

    /// One bullet; with a time chip that opens its transcript line.
    func bullet(_ text: String, at t: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s10) {
            Text("•").font(Theme.symbol(Theme.TextSize.body)).foregroundStyle(Theme.ink3)
            Text(text).font(Theme.ui(Theme.TextSize.body)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let t { timeChip(t, quote: text) }
        }
    }

    func timeChip(_ t: Double, quote: String) -> some View {
        Button { st.jump(to: t, quote: quote) } label: {
            Text(formatTime(t)).font(Theme.ui(Theme.TextSize.caption, .semibold).monospacedDigit()).foregroundStyle(Theme.accent)
                .padding(.horizontal, Theme.Space.s6).padding(.vertical, Theme.Space.s2)
                .background(Theme.indigoSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.input))
        }.buttonStyle(ChipStyle()).help("Open this line in the transcript").disabled(meeting.segments.isEmpty)
    }

    @ViewBuilder var summaryTab: some View {
        if let b = busy { progressCard(b) }
        if let s = meeting.summary {
            if let tldr = s.tldr, !tldr.isEmpty {
                heading("TL;DR").padding(.top, -Theme.Space.s10)
                ForEach(tldr.indices, id: \.self) { i in bullet(tldr[i], at: s.time(of: tldr[i])) }
                if s.summary.contains(Summarizer.cutNote) { Text(Summarizer.cutNote).font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3) }
            } else {
                // Summaries made before 2026-12 (and the no-AI local rules) are one paragraph.
                Text(s.summary).font(Theme.ui(Theme.TextSize.bodyL)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if s.provider == "local rules" && model.config.provider == .none { setUpAI }
            }
            if !s.decisions.isEmpty { heading("Decisions"); ForEach(s.decisions, id: \.self) { bullet($0, at: s.time(of: $0)) } }
            if !s.actionItems.isEmpty {
                heading("Action items")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Space.s8, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: Theme.Space.s8) {
                    ForEach(Array(s.actionItems.enumerated()), id: \.offset) { i, a in taskCard(i, a).frame(maxHeight: .infinity, alignment: .top) }
                }
            }
            if !s.openQuestions.isEmpty { heading("Open questions"); ForEach(s.openQuestions, id: \.self) { bullet($0, at: s.time(of: $0)) } }
        } else if busy != nil {
            EmptyView()
        } else if meeting.segments.isEmpty {
            if meeting.status == .failed { failedCard } else { neverProcessed }
        } else {
            Text("No summary yet. The transcript is ready.").font(Theme.ui(Theme.TextSize.body)).foregroundStyle(Theme.ink)
            Button("Write the summary") { model.summarize(meeting.id) }.buttonStyle(OutlineButton()).fixedSize()
            if model.config.provider == .none { setUpAI }
        }
    }

    /// No AI set: the summary is the local rules' paragraph. One way forward.
    var setUpAI: some View {
        HStack(spacing: Theme.Space.s4) {
            Text("Set up AI for a written summary. Transcript, tasks and search work without it.").foregroundStyle(Theme.ink3)
            Button("Set up AI…") { model.openWindowAction?("settings") }.buttonStyle(LinkStyle())
        }.font(Theme.ui(Theme.TextSize.bodyS)).padding(.top, Theme.Space.s4)
    }

    /// "Writing your notes": three plain steps, one bar.
    func progressCard(_ b: String) -> some View {
        let p = NotesProgress.pick(busy: [meeting.id: b], order: [meeting.id]).map(DetailText.step) ?? (index: 0, percent: nil)
        return VStack(alignment: .leading, spacing: Theme.Space.s12) {
            (Text("Writing your ") + Text("notes").italic()).font(Theme.serif(Theme.TextSize.displayS))
            ForEach(Array(DetailText.steps.enumerated()), id: \.offset) { i, label in
                VStack(alignment: .leading, spacing: Theme.Space.s8) {
                    HStack(spacing: Theme.Space.s10) {
                        stepMark(done: i < p.index, now: i == p.index)
                        Text(i == p.index && p.percent != nil ? "\(label) · \(p.percent!)%" : label)
                            .font(Theme.ui(Theme.TextSize.bodyS, i == p.index ? .medium : .regular))
                            .foregroundStyle(i > p.index ? Theme.ink3 : Theme.ink)
                    }
                    if i == p.index, let pc = p.percent {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.line)
                                Capsule().fill(Theme.indigo).frame(width: g.size.width * CGFloat(min(pc, 100)) / 100)
                            }
                        }.frame(height: Theme.Space.s4).padding(.leading, Theme.Space.s24 + Theme.Space.s4)
                        .accessibilityLabel("\(pc) percent")
                    }
                }
            }
            Text("You can close this window. Hush keeps going, on this Mac.").font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
        }
        .padding(Theme.Space.s18).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.line))
    }

    @ViewBuilder func stepMark(done: Bool, now: Bool) -> some View {
        if done {
            Image(systemName: "checkmark.circle.fill").font(Theme.symbol(Theme.TextSize.title)).foregroundStyle(Theme.ok)
        } else {
            Circle().stroke(now ? Theme.indigo : Theme.line, lineWidth: 2).frame(width: Theme.Space.s16, height: Theme.Space.s16).padding(1)
        }
    }

    /// The transcript step failed: what happened, that nothing is lost, one action. The raw error sits behind "Show details".
    var failedCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            Text("The notes could not be made").font(Theme.ui(Theme.TextSize.body, .semibold)).foregroundStyle(Theme.warningTitle)
            Text(DetailText.failedBody(meeting.error)).font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.warningText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Space.s12) {
                Button("Try again") { model.process(meeting.id) }.buttonStyle(FilledButton(bg: Theme.indigo))
                Button(st.showDetails ? "Hide details" : "Show details") { st.showDetails.toggle() }
                    .buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.bodyS))
            }.padding(.top, Theme.Space.s4)
            if st.showDetails {
                Text(meeting.error ?? "No details were saved.").font(Theme.ui(Theme.TextSize.small).monospaced()).foregroundStyle(Theme.warningText)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Space.s16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warningBg, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.warningLine))
    }

    @ViewBuilder var neverProcessed: some View {
        Text("This recording has no notes yet.").font(Theme.ui(Theme.TextSize.body))
        Button("Make the notes") { model.process(meeting.id) }.buttonStyle(FilledButton(bg: Theme.indigo)).fixedSize()
    }

    // MARK: transcript

    /// The live captions saved during the call (live.md): shown when there is no full transcript yet, or it failed.
    var captions: [DetailText.Caption] {
        let url = Store.folder(meeting.id).appendingPathComponent("live.md")
        return (try? String(contentsOf: url, encoding: .utf8)).map(DetailText.captions) ?? []
    }

    @ViewBuilder var transcriptTab: some View {
        if let j = st.jump {
            HStack(spacing: Theme.Space.s8) {
                Pill(text: "From the summary", fg: Theme.accent, bg: Theme.indigoSoft)
                Text("“\(j.quote.count > 32 ? j.quote.prefix(30) + "…" : j.quote)”").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).lineLimit(1)
                Spacer()
                Button("Back to Summary") { st.tab = 0; st.jump = nil }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.bodyS))
            }.padding(.bottom, Theme.Space.s4)
        }
        if meeting.segments.isEmpty {
            let caps = captions
            if !caps.isEmpty {
                HStack(spacing: Theme.Space.s4) {
                    Text(meeting.status == .failed ? "Rough captions from the call. The full transcript failed."
                                                   : "Rough captions from the call. The full transcript replaces them when it is made.")
                        .foregroundStyle(Theme.ink3)
                    if meeting.status == .failed && busy == nil {
                        Button("Try again") { model.process(meeting.id) }.buttonStyle(LinkStyle())
                    }
                }.font(Theme.ui(Theme.TextSize.bodyS)).padding(.bottom, Theme.Space.s4)
                ForEach(Array(caps.enumerated()), id: \.offset) { _, c in
                    line(who: c.who, whoColor: c.who == "You" ? Theme.ink : Theme.speaker2, text: c.text, time: nil, marked: false)
                }
            } else {
                Text("The transcript appears here when the notes are made.").font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
            }
        }
        ForEach(Array(meeting.segments.enumerated()), id: \.offset) { i, s in
            line(who: meeting.displayName(s.speaker), whoColor: Theme.ink, text: s.text, time: formatTime(s.start), marked: st.jump?.index == i).id(i)
        }
    }

    func line(who: String, whoColor: Color, text: String, time: String?, marked: Bool) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.s12) {
            if let time { Text(time).font(Theme.ui(Theme.TextSize.small).monospacedDigit()).foregroundStyle(Theme.ink3).frame(width: 46, alignment: .leading) }
            Text(who).font(Theme.ui(Theme.TextSize.bodyS, .semibold)).foregroundStyle(whoColor).frame(width: time == nil ? 56 : 90, alignment: .leading)
            Text(text).font(Theme.ui(Theme.TextSize.body)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.s8).padding(.vertical, Theme.Space.s6)
        .background(marked ? Theme.indigoSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.input))
        .overlay(alignment: .leading) { if marked { Rectangle().fill(Theme.indigo).frame(width: Theme.Space.s3) } }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.input))
    }

    // MARK: tasks

    func taskCard(_ i: Int, _ a: ActionItem) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.s12) {
            Toggle("", isOn: Binding(get: { a.done }, set: { v in
                st.meeting.summary?.actionItems[i].done = v
                model.setTask(meeting.id, index: i, task: a.task, done: v)
            })).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: Theme.Space.s6) {
                Text(a.task).font(Theme.ui(Theme.TextSize.body)).strikethrough(a.done).foregroundStyle(a.done ? Theme.ink3 : Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Space.s6) {
                    if let o = a.owner { Pill(text: o, fg: Theme.accentDeep, bg: Theme.accentTint) } else { Pill(text: "No owner said", fg: Theme.ink3) }
                    if let d = a.due { Pill(text: d) }
                    if let t = a.at { timeChip(t, quote: a.task) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.s12).padding(.vertical, Theme.Space.s10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
        .opacity(a.done ? 0.75 : 1)
    }

    @ViewBuilder var tasksTab: some View {
        let items = meeting.summary?.actionItems ?? []
        if meeting.summary == nil {
            Text("Tasks appear here when the summary is written.").font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
        } else if items.isEmpty {
            Text("No tasks in this meeting").font(Theme.ui(Theme.TextSize.bodyL, .semibold))
            Text("Hush lists a task when someone agrees to do something. Spotted one Hush missed? Add it in My notes, then ⋯ → Write the summary again.")
                .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
        } else {
            ForEach(Array(items.enumerated()), id: \.offset) { i, a in taskCard(i, a) }
            CopyButton(title: "Copy open tasks for WhatsApp") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(DetailText.whatsApp(title: meeting.title, items: items), forType: .string)
            }.disabled(openTasks == 0).padding(.top, Theme.Space.s4)
        }
    }

    // MARK: my notes

    @ViewBuilder var notesTab: some View {
        Text("Your own notes. The summary uses them as hints.").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
        TextEditor(text: Binding(get: { st.meeting.userNotes ?? "" }, set: { st.meeting.userNotes = $0 }))
            .font(Theme.ui(Theme.TextSize.body)).scrollContentBackground(.hidden).frame(minHeight: 220).padding(Theme.Space.s8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line))
        if let t = st.notesSavedAt {
            HStack(spacing: Theme.Space.s6) {
                Image(systemName: "checkmark").font(Theme.symbol(Theme.TextSize.caption, .bold))
                Text("Saved · \(Self.clock.string(from: t))").font(Theme.ui(Theme.TextSize.small))
            }.foregroundStyle(Theme.ok).accessibilityElement(children: .combine)
        }
    }
    static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()

    // MARK: speakers

    @ViewBuilder var speakersTab: some View {
        if meeting.speakers.isEmpty {
            let guests = calendarGuests ?? []
            Text("Names appear after the transcript is made." + (guests.isEmpty ? "" : " From the calendar: \(guests.joined(separator: ", "))."))
                .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
            if busy == nil && meeting.status != .processing {
                Button("Make the notes") { model.process(meeting.id) }.buttonStyle(OutlineButton()).fixedSize()
            }
        } else {
            let sug = st.event.map { CalendarNames.suggest(speakers: meeting.speakers, attendees: $0.attendees, me: model.config.userName) } ?? [:]
            if let e = st.event, !sug.isEmpty { calendarBanner(e, sug) }
            Text(sug.isEmpty ? "Give speakers real names. The transcript and export use these names."
                             : "Hush can match the guests to the voices. Check them, or type a name yourself.")
                .font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink3)
            ForEach(meeting.speakers, id: \.self) { spk in speakerField(spk, sug[spk]) }
            HStack(spacing: Theme.Space.s12) {
                SaveButton(title: "Save names", outline: true) { st.saveEdits(); model.reload() }.fixedSize()
                Text("Names update the transcript, export and live view.").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
            }.padding(.top, Theme.Space.s4)
        }
    }

    func calendarBanner(_ e: CalendarEvent, _ sug: [String: CalendarNames.Suggestion]) -> some View {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM, HH:mm"
        let applied = sug.allSatisfy { meeting.speakerNames[$0.key] == $0.value.name }
        return HStack(spacing: Theme.Space.s12) {
            Image(systemName: "calendar").font(Theme.symbol(Theme.TextSize.title)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: Theme.Space.s2) {
                Text("Calendar event at the same time").font(Theme.ui(Theme.TextSize.bodyS, .semibold))
                Text("\(e.title) · \(f.string(from: e.start)) · \(e.attendees.map(CalendarNames.firstName).joined(separator: ", "))")
                    .font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3).lineLimit(2)
            }
            Spacer(minLength: Theme.Space.s8)
            Button(applied ? "Names filled in" : "Use calendar names") {
                for (spk, s) in sug { st.meeting.speakerNames[spk] = s.name }
            }.buttonStyle(FilledButton(bg: Theme.indigo)).disabled(applied).fixedSize()
        }
        .padding(Theme.Space.s14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.catchupBg, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.catchupLine))
    }

    func speakerField(_ spk: String, _ s: CalendarNames.Suggestion?) -> some View {
        let name = meeting.speakerNames[spk] ?? ""
        return VStack(alignment: .leading, spacing: Theme.Space.s6) {
            HStack(spacing: Theme.Space.s12) {
                Text(spk == "me" ? "Me" : spk.replacingOccurrences(of: "spk", with: "Speaker ")).font(Theme.ui(Theme.TextSize.bodyS)).frame(width: 90, alignment: .leading)
                TextField("Name", text: Binding(get: { name }, set: { st.meeting.speakerNames[spk] = $0 }), onCommit: { st.saveEdits(); model.reload() })
                    .textFieldStyle(.plain).font(Theme.ui(Theme.TextSize.bodyS))
                    .padding(.horizontal, Theme.Space.s10).padding(.vertical, Theme.Space.s8)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.input))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.input).stroke(Theme.line))
                Text("\(meeting.segments.filter { $0.speaker == spk }.count) turns").font(Theme.ui(Theme.TextSize.small)).foregroundStyle(Theme.ink3)
                    .frame(width: 60, alignment: .leading)
            }
            if let s, name.isEmpty || s.name == name {
                HStack(spacing: Theme.Space.s4) {
                    Image(systemName: "calendar").font(Theme.symbol(Theme.TextSize.caption))
                    Text(name.isEmpty ? "Suggested: \(s.name). \(s.note)" : s.note).font(Theme.ui(Theme.TextSize.small))
                }.foregroundStyle(s.certain ? Theme.accent : Theme.warningTitle).padding(.leading, 90 + Theme.Space.s12)
            }
        }
    }
}

/// Speaker chip in the header: name and turn count; a calendar mark when the name came from the Calendar event.
struct SpeakerChip: View {
    let text: String
    let calendar: Bool
    let color: (fg: Color, bg: Color)
    var body: some View {
        HStack(spacing: Theme.Space.s4) {
            if calendar { Image(systemName: "calendar").font(Theme.symbol(Theme.TextSize.caption, .semibold)) }
            Text(text).font(Theme.ui(Theme.TextSize.small, .semibold))
        }
        .foregroundStyle(color.fg).padding(.horizontal, Theme.Space.s10).padding(.vertical, Theme.Space.s4)
        .background(color.bg, in: Capsule())
    }
}

/// Outline button that answers a copy with "✓ Copied" in green for 1.6 s.
struct CopyButton: View {
    let title: String
    var qaDone = false
    let action: () -> Void
    @StateObject private var f = FlashBox()
    var body: some View {
        let done = f.done || qaDone
        Button {
            action()
            f.work?.cancel()
            withAnimation(.easeOut(duration: 0.15)) { f.done = true }
            let w = DispatchWorkItem { withAnimation(.easeOut(duration: 0.25)) { f.done = false } }
            f.work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: w)
        } label: {
            HStack(spacing: Theme.Space.s6) {
                if done { Image(systemName: "checkmark").font(Theme.symbol(Theme.TextSize.caption, .bold)) }
                Text(done ? "Copied" : title)
            }
        }
        .buttonStyle(CopiedStyle(done: done)).fixedSize()
        .accessibilityLabel(done ? "Copied" : title)
    }
}

private struct CopiedStyle: ButtonStyle {
    let done: Bool
    func makeBody(configuration: Configuration) -> some View {
        if done {
            configuration.label.font(Theme.ui(Theme.TextSize.bodyS, .medium)).foregroundStyle(Theme.ok)
                .padding(.horizontal, Theme.Space.s12).padding(.vertical, Theme.Space.s6)
                .background(Theme.okSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        } else {
            OutlineButton().makeBody(configuration: configuration)
        }
    }
}

// MARK: QA

/// QA only (`--qa`): put the meeting page in a state for screenshots.
///   HUSH_QA_DETAIL=jump:<seconds>,copied,saved,details    the Transcript tab marks the line at <seconds> (from the summary),
///                                                          "Copy as Markdown" shows Copied, My notes shows Saved, the failed card shows details
enum DetailQA {
    static var flags: [String] { (QA.env("HUSH_QA_DETAIL") ?? "").split(separator: ",").map(String.init) }
    static func has(_ f: String) -> Bool { flags.contains(f) }
    static func apply(_ st: DetailState) {
        for f in flags {
            if f.hasPrefix("jump:"), let t = Double(f.dropFirst(5)) {
                let quote = st.meeting.summary.flatMap { s in (s.tldr ?? []).first { s.time(of: $0) == t } } ?? ""
                st.jump(to: t, quote: quote)
            }
            if f == "saved" { st.notesSavedAt = Date() }
            if f == "details" { st.showDetails = true }
        }
    }
}
