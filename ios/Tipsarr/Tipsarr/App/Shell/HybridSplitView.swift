import SwiftUI

/// The unfolded iPhone Duo in landscape: Discover or Library fills the screen until a title is picked.
/// A picked title opens in the right half, animated; picking another replaces it. The pane carries a button
/// to expand to the full screen (and back to the split) and one to close it, which returns the list to
/// full width. The columns are the tab's own two columns: the system tab bar stays the system's.
struct HybridSplitView<Content: View>: View {
    @Environment(\.detailPane) private var pane
    @ViewBuilder var content: Content

    /// Width of the right column: none until a title is picked, half the window once it is, and the
    /// whole window when the pane is expanded. The list column takes what is left, so the two swap
    /// smoothly when the width changes.
    @State private var width: CGFloat = 0
    /// The bar column on the right (status icons, toolbar), measured here on the shell, which does not move: a
    /// page measuring it under its own padding would loop.
    @State private var trailingInset: CGFloat = 0
    @State private var leadingInset: CGFloat = 0

    private var mediaRoute: MediaRoute? {
        if let pane, case .media(let route) = pane.content { return route }
        return nil
    }

    /// The pane is shown expanded when its button asks for it and a title is picked.
    private var isExpanded: Bool { pane?.expanded ?? false }

    var body: some View {
        HStack(spacing: 0) {
            content
            paneColumn
                .frame(width: columnWidth)
                .opacity(columnWidth > 0 ? 1 : 0)
                // Not clipped: the page runs under the bar column on the right (status icons, buttons), as Discover does.
        }
        // The swap between the three widths animates: the list shrinks or grows, the pane fades in.
        .animation(.easeInOut(duration: 0.3), value: columnWidth)
        // Once it has, the list's scroll views reveal the picked poster or go back where they stood (`paneScroll`):
        // only then are the posters where the new width puts them.
        .transaction(value: columnWidth) { transaction in
            transaction.addAnimationCompletion { pane?.listSettled() }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.trailing }) { trailingInset = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.leading }) { leadingInset = $0 }
    }

    /// Half the screen with a title picked, all of it expanded, nothing before a pick. The split sits at the middle
    /// of the screen, not of the safe area: the bar column on the right would push it left, and the pane runs under
    /// that column anyway.
    private var columnWidth: CGFloat {
        guard mediaRoute != nil else { return 0 }
        if isExpanded { return width }
        let screenMiddle = (leadingInset + width + trailingInset) / 2
        return max(0, width - (screenMiddle - leadingInset))
    }

    /// The right column: the picked title on its own stack, so links inside it push there (with a back
    /// button) instead of opening in the pane. Close and expand live on its bar.
    @ViewBuilder private var paneColumn: some View {
        if let route = mediaRoute {
            NavigationStack {
                MediaDetailScreen(route: route)
                    .mediaDestinations()
            }
            .columnBackground(.secondary)
            // Links inside the detail push on this stack instead of replacing the pane.
            .environment(\.detailPane, nil)
            // The detail's own bar carries close and expand, next to its share button: on the unfolded Duo the
            // system draws the trailing items of this right-hand bar under the status icons.
            .environment(\.paneHost, pane)
            .environment(\.paneTrailingInset, trailingInset)
        } else {
            EmptyView()
        }
    }
}

