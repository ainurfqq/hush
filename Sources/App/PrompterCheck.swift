import AppKit
import SwiftUI
import ScreenCaptureKit

/// Self-test: "Is the prompter hidden from screen capture on THIS Mac?"
/// Captures the panel's screen area with ScreenCaptureKit (what Zoom/Meet/OBS use on modern macOS) in three states:
///   B1, B2: panel removed (background noise between two frames)
///   A:      panel shown as normal (sharingType .none)
///   C:      control, panel made capturable (.readOnly) — proves the check can see the panel at all
/// Hidden = diff(A, B) is within background noise AND diff(C, B) is clearly larger.
enum PrompterCheck {
    struct Result { var hidden: Bool; var valid: Bool; var noise: Double; var shown: Double; var control: Double
        var summary: String {
            guard valid else { return String(format: "Check inconclusive: the control capture did not differ from the background (%.1f). Try again on a still screen.", control) }
            return hidden ? String(format: "Hidden ✓  ScreenCaptureKit did not see the prompter (difference %.1f vs noise %.1f; control %.1f).", shown, noise, control)
                          : String(format: "VISIBLE ✗  ScreenCaptureKit captured the prompter (difference %.1f vs noise %.1f). Share a single window, not the whole screen.", shown, noise)
        }
        /// The capture numbers, shown behind "Details" in Settings.
        var details: String {
            String(format: "ScreenCaptureKit test pictures: prompter area %.1f, background noise %.1f, visible control %.1f (mean pixel difference, 0–255).", shown, noise, control)
        }
    }

    static let needsPermission = "needs-screen-recording-permission"

    static func run(panel: NSPanel, completion: @escaping (Result?, String?) -> Void) {
        // The check takes screenshots, so it needs Screen Recording (separate from the audio permission).
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()      // shows the macOS prompt the first time, or adds Hush to the list
            completion(nil, needsPermission); return
        }
        guard let screen = panel.screen ?? NSScreen.main,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            completion(nil, "No screen found"); return
        }
        // Panel rect in top-left display coordinates (points).
        let f = panel.frame, sf = screen.frame
        let rect = CGRect(x: f.minX - sf.minX, y: sf.maxY - f.maxY, width: f.width, height: f.height)
        let original = panel.sharingType
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw HushError.engine("display not shareable") }
                func grab() async throws -> CGImage {
                    let cfg = SCStreamConfiguration()
                    cfg.sourceRect = rect; cfg.width = Int(rect.width * 2); cfg.height = Int(rect.height * 2)
                    cfg.showsCursor = false
                    return try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg)
                }
                func onMain(_ b: @escaping () -> Void) async { await MainActor.run { b() }; try? await Task.sleep(nanoseconds: 350_000_000) }

                // B1 hidden · A shown (real setting) · C shown and made capturable (control) · B2 hidden again.
                await onMain { panel.orderOut(nil) }
                let b1 = try await grab()
                await onMain { panel.orderFrontRegardless() }
                let a = try await grab()
                await onMain { panel.sharingType = .readOnly }
                let c = try await grab()
                await onMain { panel.sharingType = original; panel.orderOut(nil) }
                let b2 = try await grab()
                await onMain { panel.orderFrontRegardless() }

                // The screen behind can change (a ticking clock, scrolling text), so do not compare A with a
                // single background frame. Ask instead: does A look like the background, or like the panel (C)?
                let noise = diff(b1, b2)
                let shown = min(diff(a, b1), diff(a, b2))
                let toPanel = diff(a, c)
                let control = min(diff(c, b1), diff(c, b2))
                let valid = control > noise + 4
                let hidden = shown * 2 < toPanel
                await MainActor.run { completion(Result(hidden: hidden, valid: valid, noise: noise, shown: shown, control: control), nil) }
            } catch {
                let denied = (error as NSError).code == -3801
                await MainActor.run { panel.sharingType = original; completion(nil, denied ? needsPermission : "The check could not run: \(error.localizedDescription)") }
            }
        }
    }

    /// Mean absolute difference per channel (0–255) between two same-size images.
    static func diff(_ x: CGImage, _ y: CGImage) -> Double {
        let w = min(x.width, y.width), h = min(x.height, y.height)
        func pixels(_ img: CGImage) -> [UInt8] {
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return buf
        }
        let p = pixels(x), q = pixels(y)
        var acc = 0
        for i in stride(from: 0, to: p.count, by: 4) {
            acc += abs(Int(p[i]) - Int(q[i])) + abs(Int(p[i + 1]) - Int(q[i + 1])) + abs(Int(p[i + 2]) - Int(q[i + 2]))
        }
        return Double(acc) / Double(w * h * 3)
    }
}

// MARK: the check in Settings and the menu bar (Cape row "Prompter, screen-share check")

/// Settings → Prompter → "Hidden from screen sharing": the title, one plain line, and "Details" with the capture numbers.
struct ShareCheckLabel: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var open = ToggleBox()
    var body: some View {
        let c = model.shareCheck
        VStack(alignment: .leading, spacing: Theme.Space.s3) {
            Text("Hidden from screen sharing").font(Theme.ui(Theme.TextSize.bodyS)).foregroundStyle(Theme.ink)
            // One text with "Details" inline, so the link stays at the end of the sentence when it wraps.
            Text(line(c)).font(Theme.ui(Theme.TextSize.small)).fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { _ in open.on.toggle(); return .handled })
            if open.on, let d = model.hiddenDetails {
                Text(d).font(Theme.ui(Theme.TextSize.caption)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension ShareCheckLabel {
    func line(_ c: ShareCheck) -> AttributedString {
        var s = AttributedString(c.detail); s.foregroundColor = Theme.ink3
        guard model.hiddenDetails != nil, c != .checking, c != .needsPermission else { return s }
        var link = AttributedString("Details"); link.link = URL(string: "hush-settings:share-check-details"); link.foregroundColor = Theme.indigo
        return s + AttributedString(" ") + link
    }
}

/// The right side of that row: spinner, dated chip, and the one action.
struct ShareCheckActions: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let c = model.shareCheck
        HStack(spacing: Theme.Space.s10) {
            if c == .checking { ProgressView().controlSize(.small) }
            if let chip = c.chip { ShareCheckChip(check: c, text: chip) }
            if let a = c.action {
                switch c {
                case .hidden, .visible:
                    Button(a) { model.checkPrompterHidden() }.buttonStyle(LinkStyle()).font(Theme.ui(Theme.TextSize.bodyS))
                case .needsPermission:
                    Button(a) { model.openScreenRecordingSettings() }.buttonStyle(OutlineButton())
                default:
                    Button(a) { model.checkPrompterHidden() }.buttonStyle(OutlineButton())
                }
            }
        }
    }
}

/// "Hidden · 15 Dec" green, "Visible · 15 Dec" red, "Not sure" amber.
struct ShareCheckChip: View {
    let check: ShareCheck
    let text: String
    var body: some View {
        switch check {
        case .hidden: Pill(text: text, fg: Theme.ok, bg: Theme.okSoft)
        case .visible: Pill(text: text, fg: Theme.rec, bg: Theme.rec.opacity(0.1))
        default: Pill(text: text, fg: Theme.warningTitle, bg: Theme.warningBg).overlay(Capsule().stroke(Theme.warningLine))
        }
    }
}

/// The menu bar popover line under "Prompter": a short status with the same words as Settings.
struct ShareCheckMenuLine: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let c = model.shareCheck
        let line = c.menuLine
        let color: Color = { switch c { case .hidden: return Theme.ok; case .visible: return Theme.rec; default: return Theme.ink3 } }()
        // One text with the link inline, so a wrap keeps the link after the status.
        let text: AttributedString = {
            var s = AttributedString(line.text); s.foregroundColor = color
            guard let l = line.link else { return s }
            var link = AttributedString(l); link.link = URL(string: "hush-menu:share-check"); link.foregroundColor = Theme.indigo
            return s + link
        }()
        Text(text).font(Theme.ui(Theme.TextSize.small)).fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { _ in
                if c == .needsPermission { model.openScreenRecordingSettings() } else { model.checkPrompterHidden() }
                return .handled
            })
    }
}
