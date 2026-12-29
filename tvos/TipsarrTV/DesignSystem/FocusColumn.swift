import SwiftUI

/// Where the focus is across the screen, so that up and down go straight up and down.
/// Only a move to the side changes it: crossing a row of wider tiles does not shift the column.
@MainActor @Observable
final class FocusColumn {
    static let shared = FocusColumn()

    private(set) var x: CGFloat = 0
    /// The last move was up or down, not to the side nor to another screen.
    @ObservationIgnored private(set) var movedVertically = false
    @ObservationIgnored private weak var item: (any UIFocusItem)?
    @ObservationIgnored private weak var current: (any UIFocusItem)?
    /// The focused item when it is a tile of a row.
    @ObservationIgnored private weak var tile: (any UIFocusItem)?
    @ObservationIgnored private var cameFromTile = false
    @ObservationIgnored private var settling: Task<Void, Never>?

    private init() {
        let key = UIFocusSystem.focusUpdateContextUserInfoKey
        NotificationCenter.default.addObserver(forName: UIFocusSystem.didUpdateNotification, object: nil, queue: .main) { [weak self] note in
            guard let update = note.userInfo?[key] as? UIFocusUpdateContext else { return }
            MainActor.assumeIsolated { self?.follow(update) }
        }
    }

    private func follow(_ update: UIFocusUpdateContext) {
        settling?.cancel()
        movedVertically = !update.focusHeading.isDisjoint(with: [.up, .down])
        cameFromTile = tile != nil && update.previouslyFocusedItem === tile
        current = update.nextFocusedItem
        guard let next = current else { return }
        if movedVertically {
            // A row that is reached says so with `reached()`.
            return
        }
        follow(next)
    }

    /// A row got the focus. Coming from another row the column stays; from buttons or tabs, it is the one of this tile.
    func reached() {
        defer { tile = current }
        if movedVertically, !cameFromTile, let current { follow(current) }
    }

    private func follow(_ next: any UIFocusItem) {
        settling?.cancel()
        item = next
        // Tabs are no column: a page starts on the left.
        if (next as? UIView)?.isInTabBar == true {
            x = 0
            return
        }
        read()
        // The row may still be scrolling to the tile.
        settling = Task {
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(120))
                if Task.isCancelled { return }
                read()
            }
        }
    }

    private func read() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let item, let screen = scenes.first?.screen, let space = item.parentFocusEnvironment?.focusItemContainer?.coordinateSpace else { return }
        let middle = space.convert(item.frame, to: screen.coordinateSpace).midX
        if middle.isFinite, abs(middle - x) > 1 { x = middle }
    }
}

private extension UIView {
    var isInTabBar: Bool { sequence(first: self, next: \.superview).contains { $0 is UITabBar } }
}

/// Where the tiles of a row are on screen. Apart from the row, so that scrolling does not build it again.
@MainActor @Observable
final class RowGeometry {
    /// Left side of the first tile.
    var origin: CGFloat = 0
    var tileWidth: CGFloat = 0
}

/// Entering a row from above or below lands on the tile in the same column; coming back from another screen, on the tile left.
private struct ColumnFocus<ID: Hashable>: ViewModifier {
    var ids: [ID]
    var start: ID?
    var spacing: CGFloat
    var geometry: RowGeometry
    var focused: FocusState<ID?>.Binding

    @State private var last: ID?
    @State private var resumes = false
    private let column = FocusColumn.shared

    private var entry: ID? {
        // A row that starts further on (next episode) does so the first time.
        if last == nil, let start, ids.contains(start) { return start }
        if resumes, let last, ids.contains(last) { return last }
        let pitch = geometry.tileWidth + spacing
        guard geometry.tileWidth > 0, !ids.isEmpty else { return ids.first }
        let position = { (x: CGFloat) in (x - geometry.origin - geometry.tileWidth / 2) / pitch }
        let half = geometry.tileWidth / 2
        // Only tiles wholly on screen: another would scroll the row away from the column.
        let first = position(half).rounded(.up), final = position(1920 - half).rounded(.down)
        let index = min(max(position(column.x).rounded(), first), max(first, final))
        return ids[min(max(Int(index), 0), ids.count - 1)]
    }

    func body(content: Content) -> some View {
        content
            .focusSection()
            .defaultFocus(focused, entry, priority: .userInitiated)
            // The row now belongs to another episode: it starts there again.
            .onChange(of: start) {
                last = nil
                resumes = false
            }
            .onChange(of: focused.wrappedValue) { _, id in
                if let id {
                    last = id
                    column.reached()
                    resumes = false
                } else {
                    resumes = !column.movedVertically
                }
            }
    }
}

extension View {
    func columnFocus<ID: Hashable>(_ focused: FocusState<ID?>.Binding, ids: [ID], start: ID? = nil, spacing: CGFloat,
                                   geometry: RowGeometry) -> some View {
        modifier(ColumnFocus(ids: ids, start: start, spacing: spacing, geometry: geometry, focused: focused))
    }

    /// On each tile of a row.
    func reportsWidth(to geometry: RowGeometry) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.width } action: { geometry.tileWidth = $0 }
    }

    /// On the content of a row, first tile at its left side.
    func reportsOrigin(to geometry: RowGeometry) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { geometry.origin = $0 }
    }
}

/// A grid made of full-width rows. In a `LazyVGrid`, down finds nothing under the end of a line when the next one is shorter.
struct TileGrid<Item: Identifiable, Tile: View>: View {
    var items: [Item]
    var columns = 6
    var spacing: CGFloat = 64
    var rowSpacing: CGFloat = 48
    @ViewBuilder var tile: (Item) -> Tile

    private struct Line: Identifiable {
        var id: Int
        var items: [Item]
    }

    private var lines: [Line] {
        stride(from: 0, to: items.count, by: columns).map { Line(id: $0, items: Array(items[$0..<min($0 + columns, items.count)])) }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(lines) { TileLine(items: $0.items, spacing: spacing, tile: tile) }
        }
    }
}

private struct TileLine<Item: Identifiable, Tile: View>: View {
    var items: [Item]
    var spacing: CGFloat
    var tile: (Item) -> Tile
    @FocusState private var focused: Item.ID?
    @State private var geometry = RowGeometry()

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(items) { item in tile(item).focused($focused, equals: item.id).reportsWidth(to: geometry) }
        }
        .reportsOrigin(to: geometry)
        .frame(maxWidth: .infinity, alignment: .leading)
        .columnFocus($focused, ids: items.map(\.id), spacing: spacing, geometry: geometry)
    }
}
