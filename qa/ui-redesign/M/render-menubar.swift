// Renders MenuBarGlyph.image(recording:) on a light and a dark menu bar, 4x, into one PNG: argv[1] (QA for ticket M).
// swiftc -target arm64-apple-macos14.4 -parse-as-library Sources/App/Theme.swift qa/ui-redesign/M/render-menubar.swift -o build/render-menubar && build/render-menubar out.png
// Each cell draws with the menu bar's appearance as the current drawing appearance, as the status button does,
// so the recording image runs its real code path. Template images get the menu bar's label color (as macOS does).
// The light cells are drawn after the dark ones too, so a glyph cached from the first appearance would show.
import AppKit
@main enum Render { static func main() {
let scale: CGFloat = 4, cellW: CGFloat = 70, cellH: CGFloat = 24, labelH: CGFloat = 14
let cells: [(String, Bool, Bool)] = [("light · idle", false, false), ("light · recording", false, true), ("dark · idle", true, false),
                                     ("dark · recording", true, true), ("light again · rec", false, true)]
let W = cellW * CGFloat(cells.count), H = cellH + labelH
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.white.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
let idle = MenuBarGlyph.image(recording: false), recording = MenuBarGlyph.image(recording: true)   // one image each, as the app keeps
for (i, (label, dark, rec)) in cells.enumerated() {
    let x = CGFloat(i) * cellW
    let bar = NSRect(x: x, y: labelH, width: cellW, height: cellH)
    (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill(); bar.fill()
    let img = rec ? recording : idle
    let r = NSRect(x: bar.midX - img.size.width / 2, y: bar.midY - img.size.height / 2, width: img.size.width, height: img.size.height)
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
        if img.isTemplate {
            let tinted = NSImage(size: img.size, flipped: false) { rr in
                img.draw(in: rr); (dark ? NSColor.white : NSColor.black).set(); rr.fill(using: .sourceAtop); return true }
            tinted.draw(in: r)
        } else { img.draw(in: r) }
    }
    (label as NSString).draw(at: NSPoint(x: x + 4, y: 2), withAttributes: [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.darkGray])
}
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}}
