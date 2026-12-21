import SwiftUI
import UIKit

extension View {
    /// Tab root titles on the unfolded Duo: large and bold on the bar's own row, so no empty band sits above the
    /// page and the title keeps its look when the pane opens; once the page scrolls, the bar shows no title and no
    /// band (`clearsScrolledBar`; Search keeps both: its field stays in the bar and needs the band to stay legible).
    /// Other devices keep `fallback`.
    func duoTitle(_ fallback: ToolbarTitleDisplayMode = .automatic, clearsScrolledBar: Bool = true) -> some View {
        modifier(DuoTitle(fallback: fallback, clearsScrolledBar: clearsScrolledBar))
    }
}

private struct DuoTitle: ViewModifier {
    let fallback: ToolbarTitleDisplayMode
    let clearsScrolledBar: Bool
    @Environment(\.duoUnfolded) private var duo

    func body(content: Content) -> some View {
        content
            .toolbarTitleDisplayMode(duo ? .inlineLarge : fallback)
            // No blurred band under the bar once the page scrolls: the title scrolls away with the page and nothing
            // takes its place (`LargeTitleFont` clears the bar's scrolled title), at any width.
            .scrollEdgeEffectHidden(duo && clearsScrolledBar, for: .top)
            .background {
                if duo { LargeTitleFont(clearsScrolledBar: clearsScrolledBar).frame(width: 0, height: 0).accessibilityHidden(true) }
            }
    }
}

/// The system sizes an inline large title from the bar's width: 34 pt in a half-width column (Requests' list, the
/// list beside the Duo pane) but 28 pt across the whole screen, so Discover shrank when the pane closed. This pins
/// the system title of the page it sits on to the large title font. Only the font of the native label changes, and
/// only on this page's own navigation item: pages pushed after it and the pane's bar keep the system's appearance.
private struct LargeTitleFont: UIViewControllerRepresentable {
    let clearsScrolledBar: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.clearsScrolledBar = clearsScrolledBar
        controller.apply()
    }

    final class Controller: UIViewController {
        var clearsScrolledBar = true
        /// The item that got the font, cleared when the page leaves the unfolded Duo (folded, the system title returns).
        private weak var item: UINavigationItem?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            // Dynamic Type: the pinned font follows the text size like the system's does.
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.apply() }
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func willMove(toParent parent: UIViewController?) {
            if parent == nil, let item {
                item.standardAppearance = nil
                item.scrollEdgeAppearance = nil
                item.compactAppearance = nil
                item.compactScrollEdgeAppearance = nil
            }
            super.willMove(toParent: parent)
        }

        /// The page's own controller (the child of the navigation controller this view is hosted in) owns the item
        /// the bar shows while the page is on top.
        private var pageItem: UINavigationItem? {
            var page: UIViewController = self
            while let parent = page.parent {
                if parent is UINavigationController { return page.navigationItem }
                page = parent
            }
            return nil
        }

        func apply() {
            guard let item = pageItem, let bar = navigationController?.navigationBar else { return }
            self.item = item
            let size = UIFont.preferredFont(forTextStyle: .largeTitle, compatibleWith: traitCollection).pointSize
            let font = UIFont.systemFont(ofSize: size, weight: .bold)
            // Copies of what the bar shows now, so its background and scroll edge effect stay the system's.
            let standard = bar.standardAppearance
            let scrollEdge = bar.scrollEdgeAppearance ?? {
                let edge = standard.copy()
                edge.configureWithTransparentBackground()
                return edge
            }()
            let scrolled = { (appearance: UINavigationBarAppearance) in self.clearsScrolledBar ? Self.scrolled(appearance) : appearance }
            item.standardAppearance = scrolled(Self.withFont(font, standard))
            item.scrollEdgeAppearance = Self.withFont(font, scrollEdge)
            item.compactAppearance = scrolled(Self.withFont(font, bar.compactAppearance ?? standard))
            item.compactScrollEdgeAppearance = Self.withFont(font, bar.compactScrollEdgeAppearance ?? scrollEdge)
        }

        /// The bar once the page has scrolled under it: no band and no title. The system otherwise pins a copy of the
        /// title in the bar over a band (small and centred in a half-width column, large across the whole screen), and
        /// keeps it after the width changes; the page's title scrolls away with the page instead.
        private static func scrolled(_ appearance: UINavigationBarAppearance) -> UINavigationBarAppearance {
            appearance.configureWithTransparentBackground()
            appearance.titleTextAttributes[.foregroundColor] = UIColor.clear
            appearance.largeTitleTextAttributes[.foregroundColor] = UIColor.clear
            return appearance
        }

        private static func withFont(_ font: UIFont, _ appearance: UINavigationBarAppearance) -> UINavigationBarAppearance {
            let copy = appearance.copy()
            copy.largeTitleTextAttributes[.font] = font
            return copy
        }
    }
}
