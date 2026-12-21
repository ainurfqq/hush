// Prints the phrase cuts the live path makes for a WAV (Chunker fed 100 ms blocks, as --simulate does).
// Build: swiftc -O -module-name Chunks Sources/Core/*.swift qa/spike-7-live-partials/chunks/main.swift -o build/chunks
// Output: start<TAB>end<TAB>rms
import Foundation
let s = try WAV.read(URL(fileURLWithPath: CommandLine.arguments[1])).samples
var ch = Chunker(), i = 0
while i < s.count {
    let j = min(s.count, i + 1600)
    for (t, c) in ch.push(Array(s[i..<j])) { print(String(format: "%.2f\t%.2f\t%.4f", t, t + Double(c.count) / 16000, WAV.rms(c[...]))) }
    i = j
}
