import AppKit
import SwiftUI
import Combine

/// App-wide state: recording, live transcript, prompter, library.
final class AppModel: ObservableObject {
    @Published var config = Config.load()
    @Published var meetings: [Meeting] = Store.all()
    @Published var isRecording = false
    /// Remembered across launches, so the mode on screen is the mode the last meeting used.
    @Published var recordingMode: Recorder.Mode = Recorder.Mode(rawValue: UserDefaults.standard.string(forKey: "recordingMode") ?? "") ?? .call {
        didSet { UserDefaults.standard.set(recordingMode.rawValue, forKey: "recordingMode") }
    }
    @Published var liveLines: [LiveLine] = []
    /// Final lines only: rough (partial) text never goes to the prompter, the AI or the logs.
    var finalLines: [LiveLine] { liveLines.filter { !$0.isPartial } }
    private var finalizedPhrases: Set<String> = []
    @Published var micLevel: Float = 0
    @Published var sysLevel: Float = 0
    @Published var silentWarning = false
    @Published var callSilentWarning = false   // online call, mic hears you, but the call audio is silent (permission off?)
    @Published var busy: [String: String] = [:]          // meeting id → progress text
    @Published var prompterVisible = false
    @Published var prompterQuestion: String?
    @Published var prompterAnswer = ""
    @Published var prompterStatus = "Ready"
    @Published var lastError: ErrorNote?
    @Published var elapsed: TimeInterval = 0
    @Published var libSelection: String?
    @Published var libQuery = ""
    @Published var settingsKey = ""
    @Published var settingsTest = ""
    // Live meeting window
    @Published var liveNotes = ""
    @Published var catchUp: [String] = []
    @Published var catchUpBusy = false
    @Published var askText = ""
    @Published var catchUpNote: String?        // Hush's own hint under the bullets (no AI, nothing said)
    @Published var catchUpError: String?
    @Published var askAnswer: String?
    @Published var askQuestion: String?
    @Published var askNote: String?            // how a no-AI answer was found
    @Published var askError: String?
    @Published var askBusy = false
    @Published var liveTitle = ""
    @Published var prompterAskedAt: Date?
    /// The other people in the Calendar event of this recording (empty without the Calendar setting or an event).
    @Published var liveAttendees: [String] = []
    /// No AI answer and no answers file: the prompter offers "Add my answers file".
    @Published var prompterNeedsFile = false
    var recentQuestions: [LiveLine] { Array(liveLines.filter { $0.question != nil }.suffix(3)) }
    /// Set by a SwiftUI view that has `openWindow` in its environment.
    var openWindowAction: ((String) -> Void)?

    private var recorder: Recorder?
    private var panel: PrompterPanel?
    lazy var notch = NotchController(model: self)
    var notchStyle: Bool { config.prompterStyle == "notch" }
    private lazy var styleWatch: AnyCancellable = $config.map(\.prompterStyle).removeDuplicates().dropFirst()
        .receive(on: RunLoop.main).sink { [weak self] _ in self?.applyPrompterStyle() }

    /// The prompter style can change mid-meeting (Settings): move the answer to the notch bar or the panel right away.
    func applyPrompterStyle() {
        guard isRecording else { return }
        if notchStyle {
            let wasOpen = prompterVisible
            hidePrompter(); notch.show()
            if wasOpen && prompterQuestion != nil { notch.showQuestion() }
        } else {
            let wasOpen = notch.isVisible && notch.state.mode == .question
            notch.hide()
            if wasOpen || !prompterAnswer.isEmpty { showPrompter() }
        }
    }

    /// Shows the answer UI the user picked: the notch bar (while recording) or the floating prompter.
    func presentAnswer() {
        if notchStyle && isRecording { notch.showQuestion() } else if !prompterVisible { showPrompter() }
    }
    private var feeder: FileFeeder?
    var simStart: Date?
    private var lastQuestionAt = Date.distantPast
    private var answering = false
    private var timer: Timer?
    private var lastSound = Date()
    private var lastCallSound = Date()
    let answerQ = DispatchQueue(label: "hush.answer")
    static let pipelineQ = DispatchQueue(label: "hush.pipeline", qos: .userInitiated)

    // MARK: recording

    func toggleRecording() { isRecording ? stopRecording() : startRecording(mode: recordingMode) }

    func startRecording(mode: Recorder.Mode, title: String? = nil) {
        guard !isRecording else { return }
        MicCapture.requestAccess { ok in
            guard ok else { self.lastError = .micOff; return }
            var made: Recorder?
            do {
                let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"
                let r = try Recorder(mode: mode, title: title ?? "Meeting \(f.string(from: Date()))")
                made = r
                r.onLine = { [weak self] line in DispatchQueue.main.async { self?.addLive(line) } }
                r.onLevels = { [weak self] m, s in DispatchQueue.main.async { self?.levels(m, s) } }
                try r.start()
                self.recorder = r; self.isRecording = true; self.recordingMode = mode
                if QA.on, CommandLine.arguments.contains("--record") { self.simStart = r.started; print("RECORD_STARTED"); fflush(stdout) }   // QA: audio-clock lines
                self.liveLines = []; self.finalizedPhrases = []; self.prompterAnswer = ""; self.prompterQuestion = nil
                // Notes typed before Start (the Live window prepares the next meeting) join this meeting. The window
                // opens only from "Open notes" (menu, notch), not by itself.
                self.clearLiveHelp()
                self.liveTitle = (try? Store.load(r.meetingID).title) ?? "Meeting"
                self.liveAttendees = self.config.calendarNames ? CalendarService.shared.attendees(from: r.started, to: r.started.addingTimeInterval(60)) : []
                if self.notchStyle { self.notch.show() }
                _ = self.styleWatch
                self.lastSound = Date(); self.silentWarning = false
                self.lastCallSound = Date(); self.callSilentWarning = false
                self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
                self.prompterStatus = "Listening"
                self.reload()
            } catch {
                if let r = made { try? Store.delete(r.meetingID); self.reload() }   // no empty "recording" left in the Library
                Log.write("start recording failed: \(error)")
                self.lastError = .startFailed(error)
                self.openWindowAction?("library")
            }
        }
    }

    func stopRecording() {
        guard let r = recorder else { return }
        timer?.invalidate(); timer = nil
        isRecording = false; recorder = nil
        notch.hide(); hidePrompter()
        prompterStatus = "Processing last meeting"
        var m = r.stop()
        if var mm = m {
            if !liveNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { mm.userNotes = liveNotes }
            if !liveTitle.isEmpty { mm.title = liveTitle }
            try? Store.save(mm); m = mm
        }
        liveNotes = ""; clearLiveHelp()
        reload()
        if let m { libSelection = m.id; process(m.id) }
    }

    private func tick() {
        guard let r = recorder else { return }
        if r.writeFailed {
            let id = r.meetingID
            stopRecording()
            lastError = .diskFull(meetingID: id)
            return
        }
        elapsed = Date().timeIntervalSince(r.started)
        silentWarning = Date().timeIntervalSince(lastSound) > 30
        callSilentWarning = recordingMode == .call && !silentWarning && elapsed > 45 && Date().timeIntervalSince(lastCallSound) > 45
    }

    private func levels(_ m: Float, _ s: Float) {
        micLevel = m; sysLevel = s
        if max(m, s) > 0.01 { lastSound = Date() }
        if s > 0.002 { lastCallSound = Date() }
    }

    // MARK: live transcript + prompter

    func addLive(_ incoming: LiveLine) {
        var line = incoming
        if line.who != "me", !line.isPartial { line.question = QuestionDetector.question(in: line.text) }
        guard LiveLine.merge(line, into: &liveLines, finalized: &finalizedPhrases) else { return }   // a partial that came too late
        if let s0 = simStart, !line.text.isEmpty {
            let at = Date().timeIntervalSince(s0), keys = line.phrases.joined(separator: ",")
            if line.isPartial { if QA.on { print(String(format: "PARTIAL_AT %.2f (audio clock) chunk@%.2f end=%.2f keys=%@: %@", at, line.t, line.end, keys, line.text)) } }
            else { print(String(format: "LINE_AT %.2f (audio clock) chunk@%.2f end=%.2f keys=%@: %@", at, line.t, line.end, keys, line.text)) }
            fflush(stdout)
        }
        guard !line.isPartial, !line.text.isEmpty else { return }
        if liveLines.count > 400 { liveLines.removeFirst(100) }
        recorder?.liveLog("\(line.who == "me" ? "Me" : line.who == "room" ? "Room" : "Them"): \(line.text)")
        guard line.who != "me", config.prompterAutoAnswer,
              (config.prompterProvider ?? config.provider) != .none || !notesText.isEmpty,
              var q = line.question else { return }
        // A short or cut-off question gets the line before it as context ("…for the launch. What do you think?").
        let others = finalLines.filter { $0.who != "me" }
        if q.split(separator: " ").count < 7, others.count >= 2 { q = others[others.count - 2].text + " " + q }
        answer(q)
    }

    /// QA only: add a line without triggering the AI.
    func addLiveForDemo(_ incoming: LiveLine) {
        var l = incoming
        if l.who != "me" { l.question = QuestionDetector.question(in: l.text) }
        liveLines.append(l)
    }

    func answerLastQuestion() {
        guard let last = liveLines.last(where: { $0.who != "me" && !$0.isPartial }) else { prompterStatus = "No question heard yet"; return }
        answer(QuestionDetector.question(in: last.text) ?? last.text)
    }

    func answer(_ question: String) {
        guard !answering, Date().timeIntervalSince(lastQuestionAt) > 2 else { return }
        guard let provider = AI.provider(config, forPrompter: true) else { answerFromNotes(question, aiFailed: false); return }
        answering = true; liveASR?.holdPartials = true; lastQuestionAt = Date(); prompterAskedAt = liveLines.last(where: { $0.question != nil })?.heardAt ?? Date()
        recorder?.liveLog("QUESTION caught: \(question)")
        prompterQuestion = question; prompterAnswer = ""; prompterStatus = "Drafting answer…"; prompterNeedsFile = false
        presentAnswer()
        let recent = finalLines.suffix(40).map { "\($0.who == "me" ? (config.userName.isEmpty ? "Me" : config.userName) : "Them"): \($0.text)" }.joined(separator: "\n")
        let ctxPath = (config.contextFile as NSString).expandingTildeInPath
        let ctx = config.contextFile.isEmpty ? "" : ((try? String(contentsOfFile: ctxPath, encoding: .utf8)) ?? "")
        let sys = Answerer.system(userName: config.userName, language: NotesLanguage.rule(config.notesLanguage)), user = Answerer.prompt(question: question, recent: recent, context: ctx)
        let t0 = Date()
        answerQ.async {
            var firstLogged = false
            let result = Result { try provider.stream(system: sys, user: user, fast: true) { soFar in
                DispatchQueue.main.async {
                    guard self.answering else { return }
                    if !firstLogged { firstLogged = true; Log.write(String(format: "prompter first words %.2f s via %@", Date().timeIntervalSince(t0), provider.name)) }
                    self.prompterAnswer = soFar; self.prompterStatus = "Answering…"
                }
            } }
            DispatchQueue.main.async {
                self.answering = false; self.liveASR?.holdPartials = false
                let dt = Date().timeIntervalSince(t0)
                switch result {
                case .success(let a):
                    self.prompterAnswer = a
                    self.prompterStatus = String(format: "Answered in %.1f s · %@", dt, provider.name)
                    Log.write(String(format: "prompter answer %.2f s via %@", dt, provider.name))
                    self.recorder?.liveLog(String(format: "ANSWER after %.1f s (%@): ", dt, provider.name) + a.replacingOccurrences(of: "\n", with: " / "))
                    NotificationCenter.default.post(name: .hushAnswerShown, object: dt)
                    if let s0 = self.simStart {
                        print(String(format: "ANSWER_SHOWN_AT %.2f (audio clock) | AI %.2f s | Q: %@", Date().timeIntervalSince(s0), dt, question)); fflush(stdout)
                    }
                case .failure(let e):
                    self.recorder?.liveLog("ANSWER failed: \(e)")
                    self.answerFromNotes(question, aiFailed: true)   // the raw error stays in the log above
                }
            }
        }
    }

    /// The user's notes file (CV, prepared answers, product facts), read fresh each time.
    var notesText: String {
        guard !config.contextFile.isEmpty else { return "" }
        return (try? String(contentsOfFile: (config.contextFile as NSString).expandingTildeInPath, encoding: .utf8)) ?? ""
    }

    /// Notes mode: no AI needed. Shows the best matching pieces of the user's notes file.
    func answerFromNotes(_ question: String, aiFailed: Bool) {
        prompterQuestion = question; prompterAskedAt = Date()
        presentAnswer()
        let notes = notesText
        let t = PrompterFallback.text(aiFailed: aiFailed, hasFile: !notes.isEmpty,
                                      match: notes.isEmpty ? nil : Retrieval.notesAnswer(question: question, notes: notes))
        prompterAnswer = t.answer; prompterStatus = t.status; prompterNeedsFile = t.needsFile
        recorder?.liveLog("NOTES ANSWER: " + prompterAnswer.replacingOccurrences(of: "\n", with: " / "))
        if let s0 = simStart { print(String(format: "NOTES_ANSWER_AT %.2f | Q: %@ | A: %@", Date().timeIntervalSince(s0), question, prompterAnswer.replacingOccurrences(of: "\n", with: " / "))); fflush(stdout) }
    }

    private func liveTranscript(since: Date? = nil) -> String {
        let me = config.userName.isEmpty ? "Me" : config.userName
        return finalLines.filter { since == nil || $0.heardAt >= since! }
            .map { "\($0.who == "me" ? me : "Them"): \($0.text)" }.joined(separator: "\n")
    }

    func clearLiveHelp() {
        catchUp = []; catchUpNote = nil; catchUpError = nil
        askText = ""; askQuestion = nil; askAnswer = nil; askNote = nil; askError = nil
    }

    /// "What did I miss?": bullets for the last 5 minutes, in the notes language.
    /// Hush's own hints (no AI, nothing said) go in `catchUpNote`, a separate quiet line under the bullets.
    func whatDidIMiss() {
        guard !catchUpBusy else { return }
        catchUp = []; catchUpNote = nil; catchUpError = nil
        guard let p = AI.provider(config, forPrompter: true) else {
            let cutoff = Date().addingTimeInterval(-300)
            let lines = finalLines.filter { $0.heardAt >= cutoff }.map { (who: $0.who == "me" ? "You" : $0.who == "room" ? "Room" : "Them", text: $0.text) }
            catchUp = Retrieval.catchUp(lines)
            catchUpNote = catchUp.isEmpty ? "Nothing important was said in the last 5 minutes." : "Key lines picked without AI. Set up AI in Settings for a real summary."
            return
        }
        let recent = liveTranscript(since: Date().addingTimeInterval(-300))
        guard !recent.isEmpty else { catchUpNote = "Nothing was said in the last 5 minutes."; return }
        catchUpBusy = true
        let sys = LiveHelp.catchUpSystem(language: NotesLanguage.rule(config.notesLanguage))
        DispatchQueue.global().async {
            let r = Result { try p.complete(system: sys, user: recent, fast: true) }
            DispatchQueue.main.async {
                self.catchUpBusy = false
                switch r {
                case .success(let t):
                    self.catchUp = t.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-•* ").union(.whitespaces)) }.filter { !$0.isEmpty }
                    self.recorder?.liveLog("CATCH-UP: " + self.catchUp.joined(separator: " / "))
                case .failure(let e): self.catchUpError = "\(e)"
                }
            }
        }
    }

    /// "Ask anything" about the meeting so far. The answer follows the notes language; without AI, matching lines
    /// and a quiet `askNote` that says how they were found.
    func askLive() {
        let q = askText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !askBusy else { return }
        askQuestion = q; askText = ""; askAnswer = nil; askNote = nil; askError = nil
        guard let p = AI.provider(config, forPrompter: true) else {
            let hits = Retrieval.best(q, in: finalLines.map { ($0.who == "me" ? "You: " : $0.who == "room" ? "Room: " : "Them: ") + $0.text }, k: 3)
            askAnswer = hits.isEmpty ? "No line mentions that yet." : hits.joined(separator: "\n")
            askNote = "Without AI, Hush searches the transcript by words."
            return
        }
        askBusy = true
        let t = liveTranscript()
        let sys = LiveHelp.askSystem(language: NotesLanguage.rule(config.notesLanguage))
        DispatchQueue.global().async {
            let r = Result { try p.complete(system: sys, user: "Transcript so far:\n\(t.suffix(12000))\n\nQuestion: \(q)", fast: true) }
            DispatchQueue.main.async {
                self.askBusy = false
                switch r { case .success(let a): self.askAnswer = a; case .failure(let e): self.askError = "\(e)" }
            }
        }
    }

    func showPrompter() {
        if panel == nil { panel = PrompterPanel(model: self) }
        panel?.orderFrontRegardless(); prompterVisible = true
    }
    func hidePrompter() { panel?.orderOut(nil); prompterVisible = false }
    func togglePrompter() {
        if notchStyle && isRecording { notch.toggleQuestion(); return }
        prompterVisible ? hidePrompter() : showPrompter()
    }
    func setOpacity(_ v: Double) { config.prompterOpacity = v; panel?.alphaValue = CGFloat(v); try? config.save() }
    var prompterWindowNumber: Int? { panel?.windowNumber }

    @Published var hiddenCheck: String?
    @Published var needsScreenPermission = false
    @Published var hiddenRunning = false
    /// The last run in this session could not tell (inconclusive or failed); such a run is never saved.
    @Published var hiddenNotSure = false
    /// The capture numbers of the last run, behind "Details".
    @Published var hiddenDetails: String?
    var shareCheck: ShareCheck {
        .state(saved: config.lastHiddenCheck, running: hiddenRunning, notSure: hiddenNotSure, needsPermission: needsScreenPermission)
    }
    @Published var aiDetect: String?

    /// First run: pick the AI that is actually on this Mac (Claude Code, Codex, Ollama) or none.
    func detectAI() {
        DispatchQueue.global().async {
            let f = AIDetect.run()
            DispatchQueue.main.async {
                self.config.provider = f.kind
                if f.kind == .openAICompatible { self.config.model = f.model; self.config.openAIBaseURL = "http://127.0.0.1:11434/v1" }
                self.aiDetect = f.detail
                self.saveConfig()
                Log.write("AI detect: \(f.detail)")
            }
        }
    }
    func openScreenRecordingSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    /// Runs the self-test that proves (or disproves) the prompter is hidden from ScreenCaptureKit on this Mac.
    func checkPrompterHidden(_ done: ((PrompterCheck.Result?) -> Void)? = nil) {
        showPrompter()
        guard let p = panel else { return }
        hiddenCheck = "Checking… (the prompter blinks twice)"; hiddenRunning = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            PrompterCheck.run(panel: p) { r, err in
                self.hiddenRunning = false
                self.hiddenNotSure = err != nil ? err != PrompterCheck.needsPermission : r?.valid == false
                self.hiddenDetails = r?.details
                if err == PrompterCheck.needsPermission {
                    self.hiddenCheck = "Hush needs Screen Recording permission for this check (only to take the test screenshots). Turn on Hush in System Settings, then run the check again."
                    self.needsScreenPermission = true
                } else {
                    self.hiddenCheck = r?.summary ?? err
                    self.needsScreenPermission = false
                }
                // QA runs (deliberately capturable panel) must never overwrite the user's saved result.
                if let r, r.valid, QA.env("HUSH_QA_CAPTURABLE") != "1" {
                    let f = DateFormatter(); f.dateFormat = "d MMM yyyy"
                    self.config.lastHiddenCheck = (r.hidden ? "hidden" : "visible") + "|" + f.string(from: Date())
                    self.saveConfig()
                }
                Log.write("prompter hidden check: \(self.hiddenCheck ?? "")")
                done?(r)
            }
        }
    }

    var simStats: String { feeder?.live.summary ?? "" }
    /// The live speech scheduler of the running recording or simulation.
    private var liveASR: LiveASR? { recorder?.live ?? feeder?.live }

    func simulate(_ url: URL) {
        _ = try? WhisperServer.shared.ensureRunning(config: config, live: true)   // a real recording warms it at start, too
        let f = FileFeeder()
        f.onLine = { [weak self] l in DispatchQueue.main.async { self?.addLive(l) } }
        if QA.on { print("LIVE_PARTIALS \(f.live.partials ? "on" : "off") model \(Engines.asrModel(config, live: true).lastPathComponent)"); fflush(stdout) }
        liveLines = []; finalizedPhrases = []
        feeder = f; isRecording = true; prompterStatus = "Simulating from \(url.lastPathComponent)"; simStart = Date()
        if notchStyle { notch.show() }   // as a real recording does
        f.run(url)
    }

    // MARK: library

    func reload() { meetings = Store.all() }

    func process(_ id: String) {
        guard busy[id] == nil else { return }   // one pipeline per meeting
        busy[id] = "Starting…"
        let cfg = config
        // One meeting at a time: two pipelines at once can run an 8 GB Mac out of memory.
        Self.pipelineQ.async {
            do {
                var m = try Pipeline.process(id, config: cfg) { s, f in
                    DispatchQueue.main.async { self.busy[id] = "\(s) (\(Int(f * 100))%)" }
                }
                DispatchQueue.main.async { self.busy[id] = "Summarizing…" }
                let (s, title) = try Summarizer.summarize(m, provider: AI.provider(cfg), notesLanguage: cfg.notesLanguage)
                // Re-read: names, notes or a title typed while the summary was written must not be lost.
                var cur = (try? Store.load(id)) ?? m
                cur.summary = s
                if let title, cur.title.hasPrefix("Meeting ") || cur.source == "import" { cur.title = title }
                try Store.saveExisting(cur)
                try Pipeline.finish(id)
                if let raw = Summarizer.aiFailure(s) {
                    DispatchQueue.main.async { self.lastError = .summaryFailed(provider: cfg.provider, raw: raw, meetingID: id) }
                }
            } catch {
                Log.write("process/summary failed for \(id): \(error)")
                // The transcript is saved but the summary step failed: the meeting still opens, as before.
                if (try? Store.load(id))?.status == .processing { _ = try? Pipeline.finish(id) }
                // Deleted while it was processed: nothing to tell the user.
                if let m = try? Store.load(id) {
                    DispatchQueue.main.async { self.lastError = .notesFailed(error, title: m.title, meetingID: id) }
                }
            }
            DispatchQueue.main.async {
                self.busy[id] = nil; self.reload()
                if !self.isRecording {
                    self.prompterStatus = "Ready"
                    // Free ~600-800 MB between meetings; the next recording reloads it in a few seconds.
                    if self.busy.isEmpty { WhisperServer.shared.stop(); Log.write("speech model unloaded (idle)") }
                }
            }
        }
    }

    func summarize(_ id: String) {
        guard busy[id] == nil, let m = try? Store.load(id) else { return }
        busy[id] = "Summarizing…"
        let cfg = config
        DispatchQueue.global().async {
            do {
                let (s, _) = try Summarizer.summarize(m, provider: AI.provider(cfg), notesLanguage: cfg.notesLanguage)
                var cur = (try? Store.load(id)) ?? m; cur.summary = s; try Store.saveExisting(cur)
                if let raw = Summarizer.aiFailure(s) {
                    DispatchQueue.main.async { self.lastError = .summaryFailed(provider: cfg.provider, raw: raw, meetingID: id) }
                }
            }
            catch {
                Log.write("summary failed for \(id): \(error)")
                if Store.exists(id) { DispatchQueue.main.async { self.lastError = .summaryFailed(provider: cfg.provider, raw: "\(error)", meetingID: id) } }
            }
            DispatchQueue.main.async { self.busy[id] = nil; self.reload() }
        }
    }

    func importAudio() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio, .movie, .mpeg4Movie]
        p.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        do { let m = try Pipeline.importFile(url); reload(); process(m.id) }
        catch { lastError = .importFailed(file: url.lastPathComponent, error) }
    }

    private var detailStates: [String: DetailState] = [:]
    func detailState(_ m: Meeting) -> DetailState {
        if let d = detailStates[m.id] { return d }
        let d = DetailState(m); detailStates[m.id] = d; return d
    }

    func save(_ m: Meeting) { try? Store.save(m); reload() }

    /// Ticks or unticks one task from the Library home; an open meeting page shows the change too.
    /// The task must still say `task` on disk; if not (the notes were made again), nothing is written and the lists reload.
    @discardableResult func setTask(_ meetingID: String, index: Int, task: String, done: Bool) -> Bool {
        guard var m = try? Store.load(meetingID) else { return false }
        let ok = m.setTask(index: index, task: task, done: done)
        if ok { try? Store.save(m) }
        reload()
        detailStates[meetingID]?.refresh()
        return ok
    }
    func delete(_ id: String) { try? Store.delete(id); reload() }

    /// "Delete meeting": a macOS alert first (Cancel = Return, Delete has no key). Returns true when the meeting was deleted.
    @discardableResult func confirmDelete(_ m: Meeting) -> Bool {
        let a = NSAlert()
        a.messageText = DeleteConfirm.message(title: m.title)
        a.informativeText = DeleteConfirm.info
        DeleteConfirm.buttons.forEach { a.addButton(withTitle: $0) }
        a.buttons.last?.hasDestructiveAction = true
        a.buttons.first?.keyEquivalent = "\r"   // Cancel is the default (Cape row "Alerts and errors", B)
        if QA.on {   // QA: which key presses which button
            print("DELETE_BUTTONS " + a.buttons.map { "\($0.title)=\($0.keyEquivalent == "\r" ? "Return" : $0.keyEquivalent == "\u{1b}" ? "Escape" : "none")" }
                .joined(separator: ", ")); fflush(stdout)
        }
        NSApp.activate(ignoringOtherApps: true)
        let clicked = a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard DeleteConfirm.shouldDelete(clicked: clicked) else { return false }
        if libSelection == m.id { libSelection = nil }
        delete(m.id)
        return true
    }

    /// The one action of the error banner. The banner closes after it.
    func perform(_ action: ErrorNote.Action) {
        lastError = nil
        switch action {
        case .openMicSettings:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        case .openMeeting(let id): libSelection = id; openWindowAction?("library")
        case .finishDownload(let id):
            SetupState.shared.downloadModels { [weak self] in if let id { self?.process(id) } }
        case .summarizeAgain(let id): summarize(id)
        case .transcribeAgain(let id): process(id)
        case .chooseAnotherFile: importAudio()
        case .none: break
        }
    }

    func export(_ m: Meeting) {
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(m.id).md"
        p.allowedContentTypes = [.init(filenameExtension: "md")!]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        try? Markdown.export(m).write(to: url, atomically: true, encoding: .utf8)
    }

    func saveConfig() { try? config.save() }

    var consentMessage: String {
        config.aiStaysOnMac
            ? "Heads-up: I'm using Hush to take notes of this meeting. It transcribes locally on my Mac, and nothing is uploaded or shared. Tell me if you'd rather I didn't."
            : "Heads-up: I'm using Hush to take notes of this meeting. It transcribes locally, so the audio stays on my Mac; the transcript text may go to an AI service for the summary. Tell me if you'd rather I didn't."
    }
    func copyConsent() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(consentMessage, forType: .string)
    }
}

extension Notification.Name { static let hushAnswerShown = Notification.Name("hushAnswerShown") }
