import Foundation
import Observation

@MainActor @Observable
final class TVLibraryModel {
    enum Phase: Equatable { case loading, loaded, failed(APIError) }

    var filters = LibraryFilters()
    private(set) var phase = Phase.loading
    private(set) var items: [LibraryItem] = []
    private(set) var total = 0
    private(set) var genres: [GenreCount] = []

    private var page = 0
    private var hasMore = false
    private var loadingMore = false
    /// What the shown list was loaded for: coming back must not cut it back to page 1.
    private var loadedFilters: LibraryFilters?
    private var seenFinished = 0

    func loadFacets(_ api: TipsarrAPI) async {
        guard genres.isEmpty, let facets = try? await api.libraryFacets() else { return }
        genres = facets.genres
    }

    func reload(_ api: TipsarrAPI, force: Bool = false) async {
        let current = filters
        if !force, phase == .loaded, loadedFilters == current { return }
        if items.isEmpty { phase = .loading }
        do {
            let result = try await api.library(current, page: 1)
            guard current == filters, !Task.isCancelled else { return }
            items = result.items
            total = result.total
            page = result.page
            hasMore = result.hasMore
            loadedFilters = current
            phase = .loaded
        } catch {
            guard current == filters, !Task.isCancelled else { return }
            items = []
            phase = .failed(APIError.from(error))
        }
    }

    /// After playback: reads the loaded pages again, so watched marks change without moving the grid.
    func refreshWatched(_ api: TipsarrAPI, finishedCount: Int) async {
        guard finishedCount != seenFinished, phase == .loaded else { return }
        let current = filters
        var all: [LibraryItem] = []
        var last: LibraryPage?
        for number in 1...max(1, page) {
            guard let result = try? await api.library(current, page: number), current == filters, !Task.isCancelled else { return }
            all += result.items
            last = result
            if !result.hasMore { break }
        }
        guard let last else { return }
        seenFinished = finishedCount
        items = all
        total = last.total
        page = last.page
        hasMore = last.hasMore
    }

    func loadMore(_ api: TipsarrAPI, after item: LibraryItem) async {
        guard phase == .loaded, hasMore, !loadingMore,
              let index = items.firstIndex(of: item), index >= items.count - 18 else { return }
        loadingMore = true
        defer { loadingMore = false }
        let current = filters
        guard let next = try? await api.library(current, page: page + 1), current == filters else { return }
        let known = Set(items.map(\.id))
        items += next.items.filter { !known.contains($0.id) }
        page = next.page
        hasMore = next.hasMore
    }
}
