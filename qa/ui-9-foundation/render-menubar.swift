// Renders MenuBarGlyph.image(recording:) on a light and a dark menu bar into one PNG (QA for #9).
// swiftc -target arm64-apple-macos14.4 -parse-as-library Sources/App/Theme.swift qa/ui-9-foundation/render-menubar.swift -o build/render-menubar && build/render-menubar out.png
import AppKit
// Renders MenuBarGlyph.image(recording:) on a light and a dark menu bar, 4x, into one PNG: argv[1].
// Template images get the menu bar's label color (as macOS does); the recording image is drawn as-is.
@main enum Render { static func main() {
let scale: CGFloat = 4, cellW: CGFloat = 70, cellH: CGFloat = 24, labelH: CGFloat = 14
let cells: [(String, Bool, Bool)] = [("light · idle", false, false), ("light · recording", false, true), ("dark · idle", true, false), ("dark · recording", true, true)]
let W = cellW * CGFloat(cells.count), H = cellH + labelH
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.white.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
for (i, (label, dark, rec)) in cells.enumerated() {
    let x = CGFloat(i) * cellW
    let bar = NSRect(x: x, y: labelH, width: cellW, height: cellH)
    (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill(); bar.fill()
    let img = MenuBarGlyph.image(recording: rec)
    let r = NSRect(x: bar.midX - img.size.width / 2, y: bar.midY - img.size.height / 2, width: img.size.width, height: img.size.height)
    if img.isTemplate {
        let tinted = NSImage(size: img.size, flipped: false) { rr in
            img.draw(in: rr); (dark ? NSColor.white : NSColor.black).set(); rr.fill(using: .sourceAtop); return true }
        tinted.draw(in: r)
    } else { img.draw(in: r) }
    (label as NSString).draw(at: NSPoint(x: x + 4, y: 2), withAttributes: [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.darkGray])
}
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}}

