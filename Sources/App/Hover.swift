import SwiftUI
import AppKit

/// Hover state holder (`@State` is a macro this toolchain cannot expand; `@StateObject` works).
final class HoverBox: ObservableObject { @Published var on = false }

/// Respects System Settings → Accessibility → Display → Reduce motion: color changes stay, movement goes.
var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
let hoverAnim = Animation.easeOut(duration: 0.14)

/// Tracks hover and shows the pointing-hand cursor over clickable things. Keeps push/pop balanced.
struct HoverTracker: ViewModifier {
    @ObservedObject var box: HoverBox
    var cursor = true
    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { on in
                guard on != box.on else { return }
                if ProcessInfo.processInfo.environment["HUSH_DEBUG_HOVER"] == "1" { Log.write("hover \(on)") }
                box.on = on
                if cursor { on ? NSCursor.pointingHand.push() : NSCursor.pop() }
            }
            .onDisappear { if box.on { box.on = false; if cursor { NSCursor.pop() } } }
            .animation(hoverAnim, value: box.on)
    }
}

extension View {
    func tracksHover(_ box: HoverBox, cursor: Bool = true) -> some View { modifier(HoverTracker(box: box, cursor: cursor)) }
}

// MARK: buttons

/// Save button that answers the click: turns green with a check and "Saved" for 1.6 s, then goes back.
final class FlashBox: ObservableObject { @Published var done = false; var work: DispatchWorkItem? }

struct SaveButton: View {
    var title = "Save"
    var outline = false
    var action: () -> Void
    @StateObject private var f = FlashBox()

    private var button: some View {
        Button {
            action()
            f.work?.cancel()
            withAnimation(.easeOut(duration: 0.15)) { f.done = true }
            let w = DispatchWorkItem { withAnimation(.easeOut(duration: 0.25)) { f.done = false } }
            f.work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: w)
        } label: {
            HStack(spacing: 6) {
                if f.done {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
                Text(f.done ? "Saved" : title)
            }
            .frame(minWidth: 72)
        }
        .accessibilityLabel(f.done ? "Saved" : title)
    }

    var body: some View {
        if f.done { button.buttonStyle(FilledButton(bg: Theme.ok)) }
        else if outline { button.buttonStyle(OutlineButton()) }
        else { button.buttonStyle(FilledButton(bg: Theme.indigo)) }
    }
}

struct FilledButton: ButtonStyle {
    var bg: Color
    func makeBody(configuration: Configuration) -> some View { FilledBody(c: configuration, bg: bg) }
}

private struct FilledBody: View {
    let c: ButtonStyleConfiguration
    let bg: Color
    @StateObject var h = HoverBox()
    @Environment(\.isEnabled) var enabled
    var body: some View {
        let hot = h.on && enabled
        c.label.font(Theme.ui(14, .semibold)).foregroundStyle(Theme.onFill)
            .padding(.horizontal, 12).padding(.vertical, 6)
            // Plain and flat: a little darker on hover, darker again while pressed. No glow, no lift.
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button).fill(bg)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).fill(c.isPressed ? Theme.overlayPressed : (hot ? Theme.overlayHover : .clear)))
            )
            .opacity(enabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.09), value: c.isPressed)
            .tracksHover(h, cursor: enabled)
    }
}

struct OutlineButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { OutlineBody(c: configuration) }
}

private struct OutlineBody: View {
    let c: ButtonStyleConfiguration
    @StateObject var h = HoverBox()
    @Environment(\.isEnabled) var enabled
    var body: some View {
        c.label.font(Theme.ui(13, .medium)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button).fill(c.isPressed ? Theme.chip : (h.on ? Theme.outlineHover : Theme.card)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(h.on ? Theme.ink3.opacity(0.55) : Theme.line))
            .opacity(enabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.09), value: c.isPressed)
            .tracksHover(h, cursor: enabled)
    }
}

/// Text link: indigo, underline on hover, darker while pressed.
struct LinkStyle: ButtonStyle {
    var color: Color = Theme.indigo
    func makeBody(configuration: Configuration) -> some View { LinkBody(c: configuration, color: color) }
}

private struct LinkBody: View {
    let c: ButtonStyleConfiguration
    let color: Color
    @StateObject var h = HoverBox()
    var body: some View {
        c.label.foregroundStyle(color.opacity(c.isPressed ? 0.6 : 1))
            .underline(h.on, color: color.opacity(0.6))
            .tracksHover(h)
    }
}

/// List rows (meetings, recent): soft background on hover, stronger when selected.
struct RowStyle: ButtonStyle {
    var selected = false
    var radius: CGFloat = Theme.Radius.input
    func makeBody(configuration: Configuration) -> some View { RowBody(c: configuration, selected: selected, radius: radius) }
}

private struct RowBody: View {
    let c: ButtonStyleConfiguration
    let selected: Bool
    let radius: CGFloat
    @StateObject var h = HoverBox()
    var body: some View {
        c.label
            .background(RoundedRectangle(cornerRadius: radius).fill(
                selected ? Theme.rowSelected : c.isPressed ? Theme.rowSelected : h.on ? Theme.rowHover : .clear))
            .tracksHover(h)
    }
}

/// Tabs: label darkens and the underline previews on hover.
struct TabStyle: ButtonStyle {
    var selected: Bool
    func makeBody(configuration: Configuration) -> some View { TabBody(c: configuration, selected: selected) }
}

private struct TabBody: View {
    let c: ButtonStyleConfiguration
    let selected: Bool
    @StateObject var h = HoverBox()
    var body: some View {
        VStack(spacing: 8) {
            c.label.foregroundStyle(selected || h.on ? Theme.ink : Theme.ink2)
            Rectangle().fill(selected ? Theme.indigo : (h.on ? Theme.line : .clear)).frame(height: 2)
        }
        .fixedSize()
        .tracksHover(h)
    }
}

/// Small clickable chips (speaker pills, prompter question chips): lift + brighten on hover.
struct ChipStyle: ButtonStyle {
    var dark = false
    func makeBody(configuration: Configuration) -> some View { ChipBody(c: configuration, dark: dark) }
}

private struct ChipBody: View {
    let c: ButtonStyleConfiguration
    let dark: Bool
    @StateObject var h = HoverBox()
    var body: some View {
        c.label
            .brightness(c.isPressed ? (dark ? 0.18 : -0.08) : (h.on ? (dark ? 0.10 : -0.04) : 0))
            .animation(.easeOut(duration: 0.09), value: c.isPressed)
            .tracksHover(h)
    }
}

/// An on/off flag a view owns (like `HoverBox`; `@State` cannot be expanded by this toolchain).
final class ToggleBox: ObservableObject { @Published var on = false }
