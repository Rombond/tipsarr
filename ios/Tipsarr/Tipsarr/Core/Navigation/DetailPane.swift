import SwiftUI
import UIKit

/// The detail column of the two-column Settings sheet (wide windows). When it exists, a tap on a Settings row shows
/// its screen there, beside the list, instead of pushing it.
@MainActor @Observable
final class DetailPane {
    enum Content: Hashable {
        case profile(ProfileRoute)
        case media(MediaRoute)
    }

    var content: Content?
    /// The pane expanded to the whole window (the Duo's right column): the list column hides while it is.
    var expanded = false

    /// Where the list's scroll views stood before the pane opened, so closing it puts the list back.
    @ObservationIgnored private var savedScroll: [(view: WeakScrollView, offset: CGPoint)] = []

    /// Scrolls every scroll view around `view` (a rail, then the page) so the picked poster stays in sight once the
    /// list has shrunk to its half. The first reveal remembers where they stood.
    func reveal(_ view: UIView) {
        var scrolls: [UIScrollView] = []
        var parent = view.superview
        while let current = parent {
            if let scroll = current as? UIScrollView { scrolls.append(scroll) }
            parent = current.superview
        }
        if savedScroll.isEmpty { savedScroll = scrolls.map { (WeakScrollView(view: $0), $0.contentOffset) } }
        for scroll in scrolls {
            scroll.scrollRectToVisible(view.convert(view.bounds, to: scroll).insetBy(dx: -16, dy: -16), animated: true)
        }
    }

    /// Puts the list's scroll views back where they stood before the pane opened.
    func restoreScroll() {
        for saved in savedScroll { saved.view.view?.setContentOffset(saved.offset, animated: true) }
        savedScroll = []
    }
}

struct WeakScrollView {
    weak var view: UIScrollView?
}

/// A zero-size UIKit view behind a link: on each new `tick`, asks the pane to bring it into view.
private struct RevealAnchor: UIViewRepresentable {
    let pane: DetailPane
    let tick: Int

    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {
        guard tick > 0, context.coordinator.tick != tick else { return }
        context.coordinator.tick = tick
        pane.reveal(view)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var tick = 0 }
}

private struct DetailPaneKey: EnvironmentKey {
    static let defaultValue: DetailPane? = nil
}

private struct PaneHostKey: EnvironmentKey {
    static let defaultValue: DetailPane? = nil
}

extension EnvironmentValues {
    var detailPane: DetailPane? {
        get { self[DetailPaneKey.self] }
        set { self[DetailPaneKey.self] = newValue }
    }

    /// The Duo unfolded in landscape: tab titles use the inline large style (`duoTitle()`).
    @Entry var duoUnfolded = false

    /// Width of the bar column the Duo pane runs under on its right; zero outside the pane.
    @Entry var paneTrailingInset: CGFloat = 0

    /// The Duo pane a detail page is shown in: its bar then carries the pane's close and expand buttons.
    var paneHost: DetailPane? {
        get { self[PaneHostKey.self] }
        set { self[PaneHostKey.self] = newValue }
    }
}

/// Opens a title: pushed on the current stack.
struct MediaLink<Label: View>: View {
    let route: MediaRoute
    /// Show "Request" in the long-press menu (the title has no request yet).
    var requestable = false
    @ViewBuilder var label: Label
    @Environment(\.appContext) private var context
    @Environment(ToastCenter.self) private var toast
    @Environment(\.detailPane) private var pane
    /// Bumped once the pane has opened on this link's title, so the link scrolls back into view.
    @State private var revealTick = 0

    var body: some View {
        Group {
            if let pane {
                // The Duo's right column (or the Settings detail column): the title opens there instead of pushing.
                Button {
                    pane.content = .media(route)
                    // After the list has shrunk (0.3 s), so the poster is revealed where it now sits.
                    Task { try? await Task.sleep(for: .milliseconds(350)); revealTick += 1 }
                } label: { label }
                    .buttonStyle(.plain)
                    .background(RevealAnchor(pane: pane, tick: revealTick).allowsHitTesting(false))
                    // The row whose title is in the pane stays highlighted (list rows).
                    .listRowBackground(pane.content == .media(route) ? Tokens.palette.muted : nil)
            } else {
                NavigationLink(value: route) { label }
            }
        }
        .contextMenu {
            if requestable, context?.profile.mayRequest(route.type) == true {
                Button { run("m.menu.requested") { _ = try await $0.createRequest(route.type, tmdbId: route.tmdbId, seasons: nil, profileID: nil, folder: nil) } } label: {
                    SwiftUI.Label { Text("media.request") } icon: { Image(systemName: "plus") }
                }
            }
            Button { run("m.menu.watchlisted") { try await $0.setWatchlisted(true, route.type, id: route.tmdbId) } } label: {
                SwiftUI.Label { Text("actions.watchlist") } icon: { Image(systemName: "bookmark") }
            }
            Button { run("m.menu.hidden") { try await $0.setBlocklisted(true, route.type, id: route.tmdbId) } } label: {
                SwiftUI.Label { Text("media.not_interested") } icon: { Image(systemName: "eye.slash") }
            }
        }
    }

    /// Long-press actions: done with the title's defaults, the result shown as a toast.
    private func run(_ done: LText, _ action: @escaping (TipsarrAPI) async throws -> Void) {
        guard let api = context?.api else { return }
        Task {
            do {
                try await action(api)
                toast.show(done.resolved)
            } catch {
                toast.show(APIError.from(error).localizedMessage, kind: .error)
            }
        }
    }
}

/// Opens a request the same way.
struct RequestLink<Label: View>: View {
    let record: RequestRecord
    @ViewBuilder var label: Label

    var body: some View {
        NavigationLink(value: record) { label }
    }
}

/// Opens a Profile or Settings screen: pushed on the current stack, or shown in the detail column of the Settings sheet.
/// `chevron` adds the disclosure arrow that a list row gets from a NavigationLink.
struct ProfileLink<Label: View>: View {
    let route: ProfileRoute
    var chevron = false
    @ViewBuilder var label: Label
    @Environment(\.detailPane) private var pane

    var body: some View {
        if let pane {
            Button { pane.content = .profile(route) } label: {
                HStack(spacing: Tokens.Spacing.sm) {
                    label
                    if chevron { Spacer(minLength: 0); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Tokens.palette.mutedFg) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // The row whose screen is in the pane stays highlighted (Settings rows).
            .listRowBackground(pane.content == .profile(route) ? Tokens.palette.muted : nil)
        } else {
            NavigationLink(value: route) { label }
        }
    }
}

/// Pickers push a list on iPhone; next to the Settings detail column they open a menu in place instead.
struct AdaptivePickerStyle: ViewModifier {
    @Environment(\.detailPane) private var pane

    func body(content: Content) -> some View {
        if pane != nil { content.pickerStyle(.menu) } else { content.pickerStyle(.navigationLink) }
    }
}
