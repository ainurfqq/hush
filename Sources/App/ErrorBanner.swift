import SwiftUI

final class BannerState: ObservableObject { @Published var showDetails = false }

/// The error banner at the top of the menu bar popover: what happened, what is safe, one action, Dismiss,
/// and the raw error text behind Details (for support).
struct ErrorBanner: View {
    @EnvironmentObject var model: AppModel
    let note: ErrorNote
    @StateObject private var st = BannerState()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            Text(note.title).font(Theme.ui(13, .semibold)).foregroundStyle(Theme.warningTitle)
                .fixedSize(horizontal: false, vertical: true)
            Text(note.body).font(Theme.ui(12)).foregroundStyle(Theme.warningText)
                .fixedSize(horizontal: false, vertical: true)
            // One row; a long action ("Write the summary again") gets its own row instead of being cut.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.s12) { action; links }
                VStack(alignment: .leading, spacing: Theme.Space.s8) { action; HStack(spacing: Theme.Space.s12) { links } }
            }
            .padding(.top, Theme.Space.s4)
            if st.showDetails, let d = note.details {
                Text(d).font(Theme.ui(11)).foregroundStyle(Theme.warningText).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Theme.Space.s12).padding(.vertical, Theme.Space.s10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warningBg, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.warningLine))
        .onChange(of: note) { _, _ in st.showDetails = false }
    }

    @ViewBuilder var action: some View {
        if let label = note.action.label {
            Button(label) { model.perform(note.action) }.buttonStyle(FilledButton(bg: Theme.indigo))
        }
    }

    @ViewBuilder var links: some View {
        Button("Dismiss") { model.lastError = nil }.buttonStyle(LinkStyle(color: Theme.ink3)).font(Theme.ui(12))
        Spacer(minLength: 0)
        if note.details != nil {
            Button(st.showDetails ? "Hide details" : "Details") { st.showDetails.toggle() }
                .buttonStyle(LinkStyle(color: Theme.ink3)).font(Theme.ui(12))
        }
    }
}
