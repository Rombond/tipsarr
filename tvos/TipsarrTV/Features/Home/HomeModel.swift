import Foundation
import Observation

/// A title on a Home row: from Jellyfin, or known by Tipsarr only.
enum HomeTitle: Equatable, Sendable, Identifiable {
    case library(JFItem)
    case tipsarr(MediaItem)

    var id: String {
        switch self {
        case .library(let item): item.id
        case .tipsarr(let item): item.id
        }
    }
}

struct HomeRail: Identifiable, Equatable {
    var row: HomeRow
    var items: [HomeTitle]
    var id: String { row.id }
}

@MainActor @Observable
final class HomeModel {
    enum Phase { case loading, loaded, empty, failed }

    private(set) var phase = Phase.loading
    private(set) var rails: [HomeRail] = []
    /// The tile under focus, before the debounce.
    var focused: HomeTitle?
    /// The title the backdrop and the header show.
    var featured: HomeTitle?

    private var loadedAt: Date?
    private var loadedLayout: HomeLayout?
    private var seenFinished = 0

    /// Called each time the screen shows, after playback and when the layout changes: reloads only what may have changed.
    func refresh(_ context: TVContext, _ layout: HomeLayout, finishedCount: Int) async {
        if finishedCount != seenFinished {
            // Gives Jellyfin the time to record where playback stopped.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            seenFinished = finishedCount
        } else if layout == loadedLayout, let loadedAt, Date.now.timeIntervalSince(loadedAt) < 60 {
            // Titles are added to the watchlist and removed on their own page.
            guard layout.isShown(.watchlist), let items = try? await Self.items(.watchlist, context), !Task.isCancelled else { return }
            return show(items, in: .watchlist, layout)
        }
        await load(context, layout)
    }

    func retry(_ context: TVContext, _ layout: HomeLayout) async {
        phase = .loading
        await load(context, layout)
    }

    func load(_ context: TVContext, _ layout: HomeLayout) async {
        let libraries = layout.usesLibraries ? try? await context.jellyfin.libraries() : []
        let rows = layout.rows(libraries ?? []).filter(layout.isShown)
        let results = await withTaskGroup(of: (HomeRow, [HomeTitle]?).self) { group in
            for row in rows { group.addTask { (row, try? await Self.items(row, context)) } }
            var found: [HomeRow: [HomeTitle]] = [:]
            for await (row, items) in group { found[row] = items }
            return found
        }
        guard !Task.isCancelled else { return }

        var failed = libraries == nil
        rails = rows.compactMap { row in
            if let items = results[row] { return items.isEmpty ? nil : HomeRail(row: row, items: items) }
            // A row that failed keeps what it showed.
            failed = true
            return rails.first { $0.row == row }
        }
        phase = !rails.isEmpty ? .loaded : failed ? .failed : .empty
        loadedAt = failed ? nil : .now
        loadedLayout = layout
        keepFeatured()
    }

    func removeFromWatchlist(_ item: MediaItem, _ api: TipsarrAPI) async throws {
        try await api.setWatchlisted(false, item.type, id: item.tmdbId)
        guard let index = rails.firstIndex(where: { $0.row == .watchlist }) else { return }
        rails[index].items.removeAll { $0.id == item.id }
        if rails[index].items.isEmpty { rails.remove(at: index) }
        if rails.isEmpty { phase = .empty }
        keepFeatured()
    }

    /// Replaces one row; it may appear or go.
    private func show(_ items: [HomeTitle], in row: HomeRow, _ layout: HomeLayout) {
        if let index = rails.firstIndex(where: { $0.row == row }) {
            if items.isEmpty { rails.remove(at: index) } else { rails[index].items = items }
        } else if !items.isEmpty {
            let before = Set(layout.order.prefix { $0 != row.id })
            rails.insert(HomeRail(row: row, items: items), at: rails.lastIndex { before.contains($0.id) }.map { $0 + 1 } ?? 0)
        }
        phase = rails.isEmpty ? .empty : .loaded
        keepFeatured()
    }

    private func keepFeatured() {
        let all = rails.flatMap(\.items)
        featured = all.first { $0.id == featured?.id } ?? all.first
    }

    private nonisolated static func items(_ row: HomeRow, _ context: TVContext) async throws -> [HomeTitle] {
        let jellyfin = context.jellyfin
        let found: [JFItem]
        switch row {
        case .resume: found = try await jellyfin.resume()
        case .nextUp: found = try await jellyfin.nextUp()
        case .movies: found = try await jellyfin.latest("Movie")
        case .shows: found = try await jellyfin.latest("Series")
        case .library(let library): found = try await jellyfin.latest(library.latestKinds, in: library.id)
        case .favorites: found = try await jellyfin.favorites()
        case .sagas: found = try await jellyfin.latest("BoxSet")
        case .watchlist: return unique(try await context.api.watchlist())
        case .trending: return unique(try await context.api.trending(page: 1).items)
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }.map(HomeTitle.library)
    }

    private nonisolated static func unique(_ items: [MediaItem]) -> [HomeTitle] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }.map(HomeTitle.tipsarr)
    }
}
