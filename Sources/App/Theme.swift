import SwiftUI
import AppKit
import CoreText

/// Hush look: warm paper, ink, one indigo accent, red only for recording.
/// The design tokens of the Cape theme "Default" (`~/Cape/hush-redesign-2026-12/design-system/foundations-*`):
/// each `--color-*`, `--radius-*`, `--space-*` and `--text-*` there has one constant here. Views use these, never literals.
/// Type: Figtree for UI text, EB Garamond for serif headlines (both bundled, SIL OFL 1.1, Resources/Fonts).
enum Theme {
    static func rgb(_ hex: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: a)
    }

    // MARK: color: ground, surface, lines
    static let paper = rgb(0xF4F1EA)       // --color-paper: window ground
    static let panel = rgb(0xFFFDF9)       // --color-panel: content panel
    static let card = rgb(0xFFFFFF)        // --color-card: cards, fields, outline buttons
    static let line = rgb(0xE8E3D9)        // --color-line: borders
    static let chip = rgb(0xEFECE5)        // --color-chip: segmented controls, chips
    // ink
    static let ink = rgb(0x1E1E22)         // --color-ink
    static let ink2 = rgb(0x4C483F)        // --color-ink-2: secondary text (7:1 on paper)
    static let ink3 = rgb(0x5F5B53)        // --color-ink-3: captions (5.6:1 on paper)
    static let inkHover = rgb(0x1B1B1F)    // --color-ink-hover
    static let inkPressed = rgb(0x19191C)  // --color-ink-pressed
    static let onFill = rgb(0xFFFFFF)      // --color-on-fill: text and marks on filled buttons
    // accent (indigo)
    static let indigo = rgb(0x4B4BC8)      // --color-accent
    static let accent = indigo
    static let accentHover = rgb(0x4444B4) // --color-accent-hover
    static let accentPressed = rgb(0x3E3EA4) // --color-accent-pressed
    static let indigoSoft = rgb(0xF1F0FC)  // --color-accent-soft
    static let accentTint = rgb(0xE6E6FB)  // --color-accent-tint: speaker 1 and owner pills
    static let accentDeep = rgb(0x2B2B8A)  // --color-accent-deep: text on accent tint
    static let lilac = rgb(0x858CEE)       // --color-lilac
    // status
    static let rec = rgb(0xD93A3F)         // --color-rec: the one recording red on light surfaces (and the menu bar)
    static let ok = rgb(0x1E6B3A)          // --color-success
    static let okSoft = rgb(0xE3F4E8)      // --color-success-soft
    static let warningBg = rgb(0xFFF7EB)   // --color-warning-bg
    static let warningLine = rgb(0xF3DDB6) // --color-warning-line
    static let warningTitle = rgb(0x6B4205) // --color-warning-title
    static let warningText = rgb(0x4D3A1F) // --color-warning-text
    static let speaker2 = rgb(0x7A3E06)    // --color-speaker-2
    static let speaker2Bg = rgb(0xFCEBD9)  // --color-speaker-2-bg
    static let catchupBg = rgb(0xF7F6FE)   // --color-catchup-bg
    static let catchupLine = rgb(0xE2DFF7) // --color-catchup-line
    // interaction fills
    static let rowHover = rgb(0xF0ECE4)    // --color-row-hover
    static let rowSelected = rgb(0xE9E5DC) // --color-row-selected
    static let outlineHover = rgb(0xFAF7F1) // --color-outline-hover
    static let overlayHover = rgb(0x000000, 0.10)   // --overlay-hover: darkens a filled button
    static let overlayPressed = rgb(0x000000, 0.18) // --overlay-pressed
    static let segmentShadow = rgb(0x000000, 0.08)  // --shadow-segment: 0 1px 1px
    static let disabledOpacity = 0.5       // --opacity-disabled
    static let night = rgb(0x16161C)       // --color-night
    // notch and prompter (dark surfaces only)
    static let notch = rgb(0x0B0B0D)       // --color-notch
    static let notchText = rgb(0xFFFFFF)   // --color-notch-text
    static let notchText2 = rgb(0xFFFFFF, 0.6)      // --color-notch-text-2
    static let notchLine = rgb(0xFFFFFF, 0.18)      // --color-notch-line
    static let notchDivider = rgb(0xFFFFFF, 0.12)   // --color-notch-divider
    static let notchChip = rgb(0xFFFFFF, 0.08)      // --color-notch-chip
    static let notchChipOn = rgb(0xFFFFFF, 0.22)    // --color-notch-chip-on
    static let notchRec = rgb(0xFF595E)    // --color-notch-rec: the recording red on the dark notch and prompter only
    static let notchMeter = rgb(0x9BE3B5)  // --color-notch-meter (also the "Hidden ✓" text)
    static let notchOkBg = rgb(0x2E9E5C, 0.25)      // --color-notch-ok-bg
    static let notchSpeaker = rgb(0xF2C28C) // --color-notch-speaker
    static let notchStop = rgb(0x383838)   // --color-notch-stop

    // MARK: radius (--radius-*)
    enum Radius {
        static let tag: CGFloat = 2
        static let segment: CGFloat = 7
        static let input: CGFloat = 8
        static let control: CGFloat = 9
        static let button: CGFloat = 10
        static let card: CGFloat = 12
        static let callout: CGFloat = 14
        static let prompter: CGFloat = 16
        static let panel: CGFloat = 18
        static let notchClosed: CGFloat = 14
        static let notchOpen: CGFloat = 22
        static let pill: CGFloat = 999
    }

    // MARK: spacing (--space-*)
    enum Space {
        static let s2: CGFloat = 2, s3: CGFloat = 3, s4: CGFloat = 4, s6: CGFloat = 6, s8: CGFloat = 8
        static let s10: CGFloat = 10, s12: CGFloat = 12, s14: CGFloat = 14, s16: CGFloat = 16, s18: CGFloat = 18
        static let s20: CGFloat = 20, s22: CGFloat = 22, s24: CGFloat = 24, s32: CGFloat = 32
    }

    // MARK: type scale (--text-*, --weight-*, --leading-*, --tracking-*)
    enum TextSize {
        static let displayXL: CGFloat = 36, displayL: CGFloat = 32, displayM: CGFloat = 28, displayS: CGFloat = 22, displayXS: CGFloat = 18
        static let caption: CGFloat = 11, small: CGFloat = 12, bodyS: CGFloat = 13, body: CGFloat = 14, bodyL: CGFloat = 15
        static let title: CGFloat = 17, answer: CGFloat = 18
    }
    enum Leading { static let display = 1.1, ui = 1.35, body = 1.55 }   // line height as a multiple of the size
    enum Tracking { static let caps = 0.05, title = -0.02 }             // em

    /// Registers the bundled fonts once per process.
    static func registerFonts() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "ttf" { CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil) }
    }

    /// UI text in Figtree (the variable font's named instances 400/500/600/700); the system sans if it is missing.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        face("Figtree", size, weight, italic: false) ?? .system(size: size, weight: weight)
    }

    /// Symbol glyphs (●, ■, ✎, •, ⌃⌥) keep the system font, so their shape and size stay as they were.
    static func symbol(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }

    /// Serif headlines in EB Garamond; the system serif if it is missing.
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular, italic: Bool = false) -> Font {
        if let f = face("EBGaramond", size, weight, italic: italic) { return f }
        let f = Font.system(size: size, weight: weight, design: .serif)
        return italic ? f.italic() : f
    }

    private static func face(_ family: String, _ size: CGFloat, _ weight: Font.Weight, italic: Bool) -> Font? {
        let w: String
        switch weight {
        case .medium: w = "Medium"
        case .semibold: w = "SemiBold"
        case .bold, .heavy, .black: w = "Bold"
        default: w = ""
        }
        let name = "\(family)-" + (w.isEmpty ? (italic ? "Italic" : "Regular") : w + (italic ? "Italic" : ""))
        return NSFont(name: name, size: size) != nil ? .custom(name, size: size) : nil
    }
}

/// The Hush symbol: three bars, a glass crossbar over the first two, and a dot.
/// Geometry from the Figma master (viewBox 318 × 288).
struct HushGlyph: View {
    var bars: Color = Theme.ink
    var glass: Color = Theme.indigo
    var glassOpacity: Double = 0.42
    var dot: Color = Theme.indigo
    var dotScale: CGFloat = 1

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / 318, g.size.height / 288)
            ZStack(alignment: .topLeading) {
                bar(24, 58, 42, 172, s).fill(bars)
                bar(107, 4, 43, 280, s).fill(bars)
                bar(190, 80, 43, 126, s).fill(bars)
                bar(3, 121, 165, 42, s).fill(glass.opacity(glassOpacity))
                let r = 23 * dotScale
                Circle().fill(dot).frame(width: 2 * r * s, height: 2 * r * s).offset(x: (290 - r) * s, y: (143 - r) * s)
            }
            .frame(width: 318 * s, height: 288 * s)
        }
        .aspectRatio(318 / 288, contentMode: .fit)
        .accessibilityLabel("Hush")
    }

    private func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ s: CGFloat) -> some Shape {
        RoundedRectangle(cornerRadius: min(w, h) / 2 * s).path(in: CGRect(x: x * s, y: y * s, width: w * s, height: h * s))
    }
}

extension HushGlyph {
    static var onLight: HushGlyph { HushGlyph() }
    static var onDark: HushGlyph { HushGlyph(bars: .white, glass: Theme.rgb(0x858CE8), glassOpacity: 0.6, dot: Theme.lilac) }
}

/// Menu bar image: one-color template when idle, red dot while recording.
/// The recording image cannot be a template (a template is tinted in one color, so the dot would lose its red).
/// Its bars take the menu bar's own color instead: the drawing handler runs again for each appearance it is drawn in,
/// so they are black on a light menu bar and white on a dark one. Only the dot is red (`Theme.rec`).
enum MenuBarGlyph {
    /// The bar color for the appearance being drawn (the status button's, not the app's: the app forces light).
    static func barColor(_ appearance: NSAppearance) -> NSColor {
        appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { $0 == .darkAqua || $0 == .vibrantDark } == true ? .white : .black
    }

    static func image(recording: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let img = NSImage(size: size, flipped: true) { rect in
            let s = min(rect.width / 318, rect.height / 288)
            let ox = (rect.width - 318 * s) / 2, oy = (rect.height - 288 * s) / 2
            func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath {
                let r = NSRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
                return NSBezierPath(roundedRect: r, xRadius: min(r.width, r.height) / 2, yRadius: min(r.width, r.height) / 2)
            }
            // Idle: black, and macOS tints the template. Recording: the menu bar's color, drawn as it is.
            let bars = recording ? barColor(NSAppearance.currentDrawing()) : .black
            bars.setFill()
            rr(24, 58, 42, 172).fill(); rr(107, 4, 43, 280).fill(); rr(190, 80, 43, 126).fill()
            bars.withAlphaComponent(0.45).setFill(); rr(3, 121, 165, 42).fill()
            let r: CGFloat = recording ? 34 : 23
            (recording ? NSColor(Theme.rec) : bars).setFill()
            NSBezierPath(ovalIn: NSRect(x: ox + (290 - r) * s, y: oy + (143 - r) * s, width: 2 * r * s, height: 2 * r * s)).fill()
            return true
        }
        img.isTemplate = !recording
        img.accessibilityDescription = recording ? "Hush, recording" : "Hush"
        return img
    }
}

/// Small rounded label.
struct Pill: View {
    let text: String
    var glyph = ""          // trailing symbol, drawn in the system font
    var fg: Color = Theme.ink2
    var bg: Color = Theme.chip
    var body: some View {
        (Text(text).font(Theme.ui(11, .semibold)) + Text(glyph).font(Theme.symbol(11, .semibold))).foregroundStyle(fg)
            .padding(.horizontal, 8).padding(.vertical, 3).background(bg, in: Capsule())
    }
}

/// Warm content card used across windows.
struct PanelCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel).stroke(Theme.line))
    }
}
