import Foundation
import Observation

/// One row of Discover. Rows with a `next` load further pages as the person reaches their end.
@MainActor @Observable
final class DiscoverRail: Identifiable {
    struct Entry: Identifiable {
        var item: MediaItem
        var subtitle: String?
        var id: String { item.id }
    }

    let id: String
    let title: LText
    private(set) var entries: [Entry]
    @ObservationIgnored private var page = 1
    @ObservationIgnored private var hasMore: Bool
    @ObservationIgnored private var loading = false
    @ObservationIgnored private let next: (@Sendable (Int) async throws -> MediaPage)?

    init(id: String, title: LText, items: [MediaItem]) {
        self.id = id
        self.title = title
        entries = Self.unique(items)
        hasMore = false
        next = nil
    }

    init(id: String, title: LText, entries: [Entry]) {
        self.id = id
        self.title = title
        self.entries = entries
        hasMore = false
        next = nil
    }

    init(id: String, title: LText, first: MediaPage, next: @escaping @Sendable (Int) async throws -> MediaPage) {
        self.id = id
        self.title = title
        entries = Self.unique(first.items)
        hasMore = first.hasMore
        self.next = next
    }

    func loadMore(after entry: Entry) async {
        guard hasMore, !loading, let next,
              let index = entries.firstIndex(where: { $0.id == entry.id }), index >= entries.count - 8 else { return }
        loading = true
        defer { loading = false }
        // A failed page is tried again on the next approach of the end.
        guard let loaded = try? await next(page + 1) else { return }
        let known = Set(entries.map(\.id))
        entries += Self.unique(loaded.items).filter { !known.contains($0.id) }
        page += 1
        hasMore = loaded.hasMore
    }

    private static func unique(_ items: [MediaItem]) -> [Entry] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
            .map { Entry(item: $0, subtitle: $0.releaseYear) }
    }
}

@MainActor @Observable
final class DiscoverModel {
    private(set) var rails: [DiscoverRail] = []
    /// Set only when nothing at all could be read.
    private(set) var error: APIError?
    private(set) var loaded = false
    @ObservationIgnored private var loadedAt = Date.distantPast

    /// Posters move under the focus when rows are replaced: only after a while, or when there is nothing to lose.
    func loadIfStale(_ api: TipsarrAPI) async {
        guard rails.isEmpty || Date.now.timeIntervalSince(loadedAt) > 900 else { return }
        await load(api)
    }

    func load(_ api: TipsarrAPI) async {
        if rails.isEmpty {
            loaded = false
            error = nil
        }
        async let suggestions = attempt { try await api.suggestions() }
        async let trending = attempt { try await api.trending(page: 1) }
        async let movies = attempt { try await api.popularMovies(page: 1) }
        async let shows = attempt { try await api.popularTV(page: 1) }
        async let upcoming = attempt { try await api.upcoming(page: 1) }
        async let chart = attempt { try await api.boxOfficeEntries() }

        var found: [DiscoverRail] = []
        var failure: Error?
        var titles = Set<String>()

        switch await suggestions {
        case .success(let result):
            for row in result.rows where !row.items.isEmpty {
                titles.insert(row.title)
                found.append(DiscoverRail(id: "suggestion-\(row.id)", title: .verbatim(row.title), items: row.items))
            }
        case .failure(let error): failure = error
        }
        func add(_ result: Result<MediaPage, Error>, id: String, title: LText, next: @escaping @Sendable (Int) async throws -> MediaPage) {
            switch result {
            case .success(let page) where !page.items.isEmpty:
                found.append(DiscoverRail(id: id, title: title, first: page, next: next))
            case .success: break
            case .failure(let error): failure = error
            }
        }
        // The server's own suggestions may already be the trending row.
        let trendingResult = await trending
        if !titles.contains(L10n.string("suggest.trending")) {
            add(trendingResult, id: "trending", title: "discover.trending") { try await api.trending(page: $0) }
        }
        add(await movies, id: "movies", title: "discover.popular_movies") { try await api.popularMovies(page: $0) }
        add(await shows, id: "shows", title: "discover.popular_tv") { try await api.popularTV(page: $0) }
        add(await upcoming, id: "upcoming", title: "discover.upcoming") { try await api.upcoming(page: $0) }
        switch await chart {
        case .success(let entries) where !entries.isEmpty:
            // As on iOS, right after the first row.
            found.insert(DiscoverRail(id: "boxoffice", title: "nav.boxoffice", entries: entries), at: min(1, found.count))
        case .success: break
        case .failure: break
        }

        guard !Task.isCancelled else { return }
        if !found.isEmpty {
            rails = found
            // The new lists already carry the current states (and marks of another account must not stay).
            RequestMarks.shared.reset()
            error = nil
            loadedAt = .now
        } else if rails.isEmpty {
            error = failure.map(APIError.from)
        }
        loaded = true
    }

    private func attempt<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }
}

extension TipsarrAPI {
    /// The latest box office of the person's region: matched titles with the weekend's takings.
    fileprivate func boxOfficeEntries() async throws -> [DiscoverRail.Entry] {
        try await load { client in
            guard case .ok(let ok) = try await client.boxOffice(query: .init()) else { throw APIError.unexpected }
            let body = try ok.body.json
            let currency = Locale(identifier: "und_\(body.region)").currency?.identifier ?? "USD"
            var seen = Set<String>()
            return body.entries.compactMap { entry in
                guard let item = entry.item.map(MediaItem.init), seen.insert(item.id).inserted else { return nil }
                let gross = Int(entry.weekendGross).formatted(.currency(code: currency).notation(.compactName).precision(.fractionLength(0...1)))
                return DiscoverRail.Entry(item: item, subtitle: "\(entry.position). \(gross)")
            }
        }
    }
}
