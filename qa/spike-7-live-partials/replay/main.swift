// Replays the whisper requests of one --simulate run (its "asr lang=… ctx=… bytes=…" QA log lines, HUSH_QA_ASR_LOG=1)
// in the same order, with the same audio cut by the app's own code, against a fresh whisper-server.
// Build: swiftc -O -module-name Replay Sources/Core/*.swift qa/spike-7-live-partials/replay/main.swift -o build/replay
// Run:   HUSH_HOME=<throwaway home> build/replay <run.log> <clip.wav> <chunks.tsv> [all|finals] [skip-from-request-index]
// Prints one line per final: index, phrase start, text.
import Foundation
let args = CommandLine.arguments
let runLog = try String(contentsOfFile: args[1], encoding: .utf8), clip = try WAV.read(URL(fileURLWithPath: args[2])).samples
let chunks = try String(contentsOfFile: args[3], encoding: .utf8).split(separator: "\n").map { l -> (Int, Int) in
    let p = l.split(separator: "\t"); return (Int((Double(p[0])! * 16000).rounded()), Int((Double(p[1])! * 16000).rounded()))
}
let mode = args.count > 4 ? args[4] : "all", skipFrom = args.count > 5 ? Int(args[5])! : Int.max
struct Req { var lang: String; var ctx: Int; var n: Int; var det: String; var final: Bool }
var reqs: [Req] = []
for l in runLog.split(separator: "\n") where l.contains(" asr lang=") {
    func f(_ k: String) -> String { String(l.components(separatedBy: k + "=")[1].split(separator: " ")[0]) }
    // Older logs have ctx=N (0 = final); newer ones pass=final|partial.
    let ctx = l.contains(" ctx=") ? Int(f("ctx"))! : 0
    reqs.append(Req(lang: f("lang"), ctx: ctx, n: (Int(f("bytes"))! - 44) / 2, det: f("det"), final: l.contains(" pass=") ? f("pass") == "final" : ctx == 0))
}
let listed = ["indonesian", "english"]
var cur = 0, finals = 0
let cfg = Config.load()
for (i, r) in reqs.enumerated() {
    // A redo (guess outside the list) is made by Transcriber itself after the request before it.
    if i > 0, r.lang != "auto", reqs[i - 1].lang == "auto", reqs[i - 1].n == r.n, reqs[i - 1].ctx == r.ctx, !listed.contains(reqs[i - 1].det) { continue }
    let isFinal = r.final
    var start = 0
    if isFinal {
        guard let j = (cur..<chunks.count).first(where: { abs(chunks[$0].1 - chunks[$0].0 - r.n) <= 1 }) else { print("NO CHUNK for request \(i)"); continue }
        start = chunks[j].0; cur = j + 1
    } else {
        if mode == "finals" || i >= skipFrom { continue }
        start = chunks[min(cur, chunks.count - 1)].0
    }
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("replay-\(i).wav")
    try WAV.write(clip[start..<min(clip.count, start + r.n)], to: f)
    // Variants for finding the cause: REPLAY_PARTIAL_CTX0=1 sends partials with the full window,
    // REPLAY_PARTIAL_AUTO=1 sends them with language detection (no lock).
    let env = ProcessInfo.processInfo.environment
    // Since the fix the app sends no audio_ctx, so a logged ctx is replayed by a direct request.
    let ctx = !isFinal && env["REPLAY_PARTIAL_CTX0"] == "1" ? 0 : r.ctx
    let lang = !isFinal && env["REPLAY_PARTIAL_AUTO"] == "1" ? "auto" : r.lang
    if ctx > 0 {
        _ = try WhisperServer.shared.ensureRunning(config: cfg, live: true)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-s", "-o", "/dev/null", "-F", "file=@\(f.path)", "-F", "language=\(lang)", "-F", "audio_ctx=\(ctx)",
                       "-F", "temperature=0", "-F", "response_format=verbose_json", "http://127.0.0.1:\(WhisperServer.shared.port)/inference"]
        try p.run(); p.waitUntilExit(); try? FileManager.default.removeItem(at: f); continue
    }
    let p = try Transcriber.transcribe(f, language: lang, config: cfg, live: true, partial: !isFinal)
    try? FileManager.default.removeItem(at: f)
    if isFinal { finals += 1; print(String(format: "FINAL %d %.2f %@", i, Double(start) / 16000, p.text)); fflush(stdout) }
}
WhisperServer.shared.stop()
