import Foundation
import Observation

@MainActor @Observable
final class TVSearchModel {
    enum Phase: Equatable { case loading, loaded, failed(APIError) }

    private(set) var phase = Phase.loading
    private(set) var items: [MediaItem] = []
    private(set) var people: [PersonSummary] = []
    /// The text the shown results answer; empty means this week's trending titles.
    private(set) var shownQuery = ""

    private var query = ""
    private var page = 0
    private var hasMore = false
    private var loadingMore = false

    func search(_ api: TipsarrAPI, _ raw: String, force: Bool = false) async {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        query = text
        if !force, phase == .loaded, text == shownQuery { return }
        if !text.isEmpty {
            // Typing cancels this task before the request starts.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
        }
        if items.isEmpty && people.isEmpty { phase = .loading }
        do {
            let result = try await Self.fetch(api, text, page: 1)
            guard query == text, !Task.isCancelled else { return }
            items = Self.unique(result.items)
            people = result.people
            page = result.page
            hasMore = result.hasMore
            shownQuery = text
            phase = .loaded
        } catch {
            guard query == text, !Task.isCancelled else { return }
            items = []
            people = []
            phase = .failed(APIError.from(error))
        }
    }

    func loadMore(_ api: TipsarrAPI, after item: MediaItem) async {
        guard phase == .loaded, hasMore, !loadingMore, query == shownQuery,
              let index = items.firstIndex(of: item), index >= items.count - 12 else { return }
        loadingMore = true
        defer { loadingMore = false }
        let text = shownQuery
        guard let next = try? await Self.fetch(api, text, page: page + 1), text == shownQuery else { return }
        let known = Set(items.map(\.id))
        items += Self.unique(next.items).filter { !known.contains($0.id) }
        page = next.page
        hasMore = next.hasMore
    }

    private static func fetch(_ api: TipsarrAPI, _ text: String, page: Int) async throws -> SearchPage {
        if !text.isEmpty { return try await api.search(text, page: page) }
        let trending = try await api.trending(page: page)
        return SearchPage(items: trending.items, people: [], page: trending.page, totalPages: trending.totalPages)
    }

    private static func unique(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
