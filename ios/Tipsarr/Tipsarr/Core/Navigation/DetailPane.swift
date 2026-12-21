import SwiftUI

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

    /// Bumped each time the list beside the Duo pane settles at its half width with a title picked: the scroll view
    /// the title was picked in then scrolls it into view (`paneScroll`).
    private(set) var revealTick = 0
    /// Bumped when the list is back at full width after the pane closed: its scroll views return where they stood.
    private(set) var restoreTick = 0
    /// The scroll view the last title was picked in: only that one reveals it (a title can show in two rails).
    @ObservationIgnored private(set) weak var pickedIn: PaneScrollMemory?
    /// The list has its full width and no title open: only then do its scroll views remember where they stand, so
    /// closing the pane goes back to where they stood before the first pick, not to a half-width position.
    @ObservationIgnored private(set) var listAtFullWidth = true

    /// Opens a title in the Duo pane, picked in the scroll view `memory` (nil outside one).
    func open(_ route: MediaRoute, from memory: PaneScrollMemory?) {
        let wasOpen = content != nil
        listAtFullWidth = false
        pickedIn = memory
        content = .media(route)
        // The list already has its half width: nothing will settle, so reveal now.
        if wasOpen && !expanded { revealTick += 1 }
    }

    /// A title moved into the pane by unfolding the Duo: no pick, no width animation. The scroll view that shows
    /// it claims the reveal (`claimReveal`) once the half-width list has laid out.
    func revealHandedOver() {
        pickedIn = nil
        revealTick += 1
    }

    /// The first scroll view holding the handed-over title takes the reveal, so a title in two rails moves one.
    func claimReveal(_ memory: PaneScrollMemory) {
        if pickedIn == nil { pickedIn = memory }
    }

    /// The Duo hybrid's width animation has ended: reveal the picked title in the half-width list, or put the list
    /// back once it has its full width again.
    func listSettled() {
        if content != nil {
            if !expanded { revealTick += 1 }
        } else if !listAtFullWidth {
            restoreTick += 1
            listAtFullWidth = true
        }
    }
}

/// Where one scroll view of the list beside the Duo pane stood at full width (`paneScroll`). A class, so tracking the
/// offset on every scroll frame does not redraw the list.
final class PaneScrollMemory {
    var offset: CGPoint = .zero
    /// Scrolls this scroll view (the page) the least that shows the whole of a scroll view inside it (a rail), found
    /// by its `ObjectIdentifier`.
    var showNested: (ObjectIdentifier) -> Void = { _ in }
}

extension View {
    /// Keeps a scroll view of the list beside the Duo pane in step with it (`HybridSplitView`): a title picked in it
    /// scrolls back into view once the list has shrunk to its half (the posters move: a grid has fewer columns, a
    /// rail is narrower), and closing the pane puts it back exactly where it stood before the first pick. `id` maps a
    /// picked title to the identity of its cell in the scroll view's `ForEach`, so a cell the shrink pushed out of
    /// the lazy stack can still be reached. Does nothing outside the hybrid.
    func paneScroll<ID: Hashable & Sendable>(id: @escaping (MediaRoute) -> ID?) -> some View {
        modifier(PaneScroll(id: id))
    }
}

private struct PaneScroll<ID: Hashable & Sendable>: ViewModifier {
    let id: (MediaRoute) -> ID?
    @Environment(\.detailPane) private var pane
    /// The scroll view around this one (the page around a rail), if any.
    @Environment(\.paneScrollMemory) private var outer
    @State private var position = ScrollPosition()
    @State private var memory = PaneScrollMemory()

    func body(content: Content) -> some View {
        if let pane {
            // The reveal goes through a reader: `ScrollPosition.scrollTo(id:)` only finds cells of a
            // `scrollTargetLayout`, the reader any cell of a `ForEach`, built or not.
            ScrollViewReader { proxy in tracked(content, pane: pane, proxy: proxy) }
        } else {
            content
        }
    }

    private func tracked(_ content: Content, pane: DetailPane, proxy: ScrollViewProxy) -> some View {
        content
            // The links inside report this scroll view as the one a title was picked in.
            .environment(\.paneScrollMemory, memory)
            .scrollPosition($position)
            // In the content's own coordinates (insets under the bars added back), the ones `scrollTo(point:)` takes.
            .onScrollGeometryChange(for: CGPoint.self, of: {
                CGPoint(x: $0.contentOffset.x + $0.contentInsets.leading, y: $0.contentOffset.y + $0.contentInsets.top)
            }) { _, offset in
                // Not while a title is open or the list is growing back: the saved offset is the full-width one.
                if pane.listAtFullWidth { memory.offset = offset }
            }
            .onChange(of: pane.revealTick) {
                guard case .media(let route)? = pane.content, let target = id(route) else { return }
                pane.claimReveal(memory)
                guard pane.pickedIn === memory else { return }
                // No anchor: the least scrolling that shows the whole poster, so a rail only moves sideways, and the
                // page around it only as far as the rail is cut at its top or bottom.
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target) }
                outer?.showNested(ObjectIdentifier(memory))
            }
            .onChange(of: pane.restoreTick) {
                withAnimation(.easeInOut(duration: 0.3)) { position.scrollTo(point: memory.offset) }
            }
            .onAppear {
                memory.showNested = { nested in withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(nested) } }
            }
            // So the scroll view around this one can bring it into view (`showNested`).
            .id(ObjectIdentifier(memory))
    }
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

    /// Told the title a detail page shows each time one appears (nil when it goes), so folding or unfolding the Duo can move an open
    /// title between the pushed page (folded) and the pane (unfolded).
    @Entry var mediaShown: ((MediaRoute?) -> Void)? = nil

    /// The Duo unfolded in landscape: tab titles use the inline large style (`duoTitle()`).
    @Entry var duoUnfolded = false

    /// The scroll view of the Duo list a link sits in (`paneScroll`), told when its title is picked.
    @Entry var paneScrollMemory: PaneScrollMemory?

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
    @Environment(\.paneScrollMemory) private var scrollMemory

    var body: some View {
        Group {
            if let pane {
                // The Duo's right column (or the Settings detail column): the title opens there instead of pushing.
                Button { pane.open(route, from: scrollMemory) } label: { label }
                    .buttonStyle(.plain)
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
