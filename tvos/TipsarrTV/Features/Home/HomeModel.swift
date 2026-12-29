import Foundation
import Observation

enum HomeRailKind: CaseIterable, Sendable {
    case resume, nextUp, movies, shows

    var title: LText {
        switch self {
        case .resume: "tv.home.resume"
        case .nextUp: "tv.home.next_up"
        case .movies: "tv.home.new_movies"
        case .shows: "tv.home.new_shows"
        }
    }
}

struct HomeRail: Identifiable, Equatable {
    var kind: HomeRailKind
    var items: [JFItem]
    var id: HomeRailKind { kind }
    /// Already being watched: above the watchlist.
    var isStarted: Bool { kind == .resume || kind == .nextUp }
}

/// What the header and the backdrop can show: a title of the library, or one of the watchlist.
enum HomeTitle: Equatable {
    case library(JFItem)
    case saved(MediaItem)

    var id: String {
        switch self {
        case .library(let item): item.id
        case .saved(let item): item.id
        }
    }
}

@MainActor @Observable
final class HomeModel {
    enum Phase { case loading, loaded, empty, failed }

    private(set) var phase = Phase.loading
    private(set) var rails: [HomeRail] = []
    /// Tipsarr's watchlist: also titles the library does not have.
    private(set) var watchlist: [MediaItem] = []
    /// The tile under focus, before the debounce.
    var focused: HomeTitle?
    /// The title the backdrop and the header show.
    var featured: HomeTitle?

    private var loadedAt: Date?
    private var seenFinished = 0

    /// Called each time the screen shows and after playback: reloads only when something may have changed.
    func refresh(_ jellyfin: JellyfinClient, finishedCount: Int) async {
        if finishedCount != seenFinished {
            // Gives Jellyfin the time to record where playback stopped.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            seenFinished = finishedCount
        } else if let loadedAt, Date.now.timeIntervalSince(loadedAt) < 60 {
            return
        }
        await load(jellyfin)
    }

    /// Read each time the screen shows: titles are added and removed on their own page.
    func loadWatchlist(_ api: TipsarrAPI) async {
        guard let items = try? await api.watchlist(), !Task.isCancelled else { return }
        var seen = Set<String>()
        watchlist = items.filter { seen.insert($0.id).inserted }
        if case .saved(let shown) = featured, !seen.contains(shown.id) { featured = nil }
        if featured == nil { featured = rails.first?.items.first.map(HomeTitle.library) ?? watchlist.first.map(HomeTitle.saved) }
    }

    func removeFromWatchlist(_ item: MediaItem, _ api: TipsarrAPI) async throws {
        try await api.setWatchlisted(false, item.type, id: item.tmdbId)
        watchlist.removeAll { $0.id == item.id }
    }

    func retry(_ jellyfin: JellyfinClient) async {
        phase = .loading
        await load(jellyfin)
    }

    func load(_ jellyfin: JellyfinClient) async {
        async let resume = Self.attempt { try await jellyfin.resume() }
        async let nextUp = Self.attempt { try await jellyfin.nextUp() }
        async let movies = Self.attempt { try await jellyfin.latest("Movie") }
        async let shows = Self.attempt { try await jellyfin.latest("Series") }
        let results = await [(HomeRailKind.resume, resume), (.nextUp, nextUp), (.movies, movies), (.shows, shows)]
        guard !Task.isCancelled else { return }

        var next: [HomeRail] = []
        var failed = false
        for (kind, items) in results {
            if let items {
                if !items.isEmpty { next.append(HomeRail(kind: kind, items: items)) }
            } else {
                // A rail that failed keeps what it showed.
                failed = true
                if let old = rails.first(where: { $0.kind == kind }) { next.append(old) }
            }
        }
        rails = next
        phase = !next.isEmpty ? .loaded : failed ? .failed : .empty
        loadedAt = failed ? nil : .now

        if case .saved = featured, phase == .loaded, focused != nil { return }
        let all = next.flatMap(\.items)
        featured = (all.first { $0.id == featured?.id } ?? all.first).map(HomeTitle.library) ?? watchlist.first.map(HomeTitle.saved)
    }

    private static func attempt(_ fetch: @Sendable () async throws -> [JFItem]) async -> [JFItem]? {
        try? await fetch()
    }
}
