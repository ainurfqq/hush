import Foundation

/// Records a meeting. Call mode = mic + system audio; room mode = mic only.
/// Audio goes to disk continuously (crash-safe); speech chunks go to the live transcriber.
final class Recorder {
    enum Mode: String { case call, room }

    let meetingID: String
    let mode: Mode
    private let tap = SystemAudioTap()
    private let mic = MicCapture()
    private var micWriter: WAVStreamWriter?, sysWriter: WAVStreamWriter?
    private var micDS: Downsampler?, sysDS: Downsampler?
    private var micChunker = Chunker(), sysChunker = Chunker()
    private let q = DispatchQueue(label: "hush.recorder")
    private let live = LiveASR()
    private(set) var started = Date()
    /// The disk is full (or the file broke): the audio so far is safe, but nothing new is saved.
    var writeFailed: Bool { micWriter?.failed == true || sysWriter?.failed == true }

    var onLine: ((LiveLine) -> Void)? { didSet { live.onLine = onLine } }
    var onLevels: ((Float, Float) -> Void)?   // mic, system (RMS of last buffer)
    private var micLevel: Float = 0, sysLevel: Float = 0

    init(mode: Mode, title: String) throws {
        self.mode = mode
        meetingID = Store.newID(title: title)
        let files = mode == .call ? ["mic.wav", "system.wav"] : ["mic.wav"]
        _ = try Store.create(Meeting(id: meetingID, title: title, source: mode == .call ? "live" : "mic", audioFiles: files, status: .recording))
    }

    func start(echoCancel: Bool = true, warmASR: Bool = true) throws {
        let dir = Store.folder(meetingID)
        micWriter = try WAVStreamWriter(url: dir.appendingPathComponent("mic.wav"))
        mic.echoCancel = echoCancel && mode == .call && ProcessInfo.processInfo.environment["HUSH_NO_AEC"] != "1"
        mic.onSamples = { [weak self] s, rate in self?.q.async { self?.ingest(s, system: false, rate: rate) } }
        try mic.start()
        micDS = Downsampler(inRate: mic.sampleRate)
        if mode == .call {
            sysWriter = try WAVStreamWriter(url: dir.appendingPathComponent("system.wav"))
            tap.onSamples = { [weak self] s in self?.q.async { self?.ingest(s, system: true) } }
            do { try tap.start(); sysDS = Downsampler(inRate: tap.sampleRate) }
            catch { mic.stop(); throw error }
        }
        started = Date()
        if warmASR { DispatchQueue.global().async { _ = try? WhisperServer.shared.ensureRunning(live: true) } }
    }

    private func ingest(_ s: [Float], system: Bool, rate: Double = 0) {
        if system {
            guard var ds = sysDS else { return }
            let x = ds.process(s); sysDS = ds
            sysWriter?.append(x); sysLevel = WAV.rms(x[...])
            let done = sysChunker.push(x)
            live.feed(who: "them", finished: done, chunker: sysChunker)
        } else {
            // A new input device (headset) can bring a new rate: the file stays 16 kHz, so resample from the new rate.
            if let old = micDS, rate > 0, old.inRate != rate { micDS = Downsampler(inRate: rate) }
            guard var ds = micDS else { return }
            let x = ds.process(s); micDS = ds
            micWriter?.append(x); micLevel = WAV.rms(x[...])
            let done = micChunker.push(x)
            live.feed(who: mode == .room ? "room" : "me", finished: done, chunker: micChunker)
        }
        onLevels?(micLevel, sysLevel)
    }

    /// Appends one line to the meeting's live log (live.md): what Hush heard and what the prompter did.
    func liveLog(_ text: String) {
        let url = Store.folder(meetingID).appendingPathComponent("live.md")
        let line = "[\(formatTime(Date().timeIntervalSince(started)))] \(text)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(("# Live log\n\n" + line).utf8).write(to: url) }
    }

    /// Stops capture and returns the stored meeting (status .recorded).
    func stop() -> Meeting? {
        mic.stop(); tap.stop()
        q.sync {}
        micWriter?.close(); sysWriter?.close()
        guard var m = try? Store.load(meetingID) else { return nil }
        m.duration = Date().timeIntervalSince(started)
        m.status = .recorded
        try? Store.save(m)
        return m
    }
}

/// Feeds a WAV file through the same live path (chunker → async ASR queue → question detector) in real time.
/// Used by `Hush --simulate <file>` for repeatable prompter tests without a live call.
final class FileFeeder {
    var onLine: ((LiveLine) -> Void)? { didSet { live.onLine = onLine } }
    private var stopped = false
    let live = LiveASR()
    func run(_ url: URL, who: String = "them") {
        DispatchQueue.global().async { [self] in
            guard let s = try? WAV.read(url).samples else { return }
            var ch = Chunker(); var i = 0; let block = 1600   // 100 ms blocks, like a live tap
            let t0 = Date()
            while i < s.count && !stopped {
                let end = min(s.count, i + block)
                let done = ch.push(Array(s[i..<end]))
                live.feed(who: who, finished: done, chunker: ch)
                i = end
                let due = Double(i) / 16000, now = Date().timeIntervalSince(t0)
                if due > now { usleep(UInt32((due - now) * 1_000_000)) }
            }
        }
    }
    func stop() { stopped = true }
}
