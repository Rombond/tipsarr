import Foundation
import Observation

enum JellyfinSort: String, CaseIterable, Codable, Sendable {
    case added, title, year, rating, runtime

    var title: LText {
        switch self {
        case .added: "library.sort_added"
        case .title: "library.sort_title"
        case .year: "library.sort_year"
        case .rating: "library.sort_rating"
        case .runtime: "library.sort_runtime"
        }
    }
}

/// How one library is shown. Kept per library, as Jellyfin does.
struct LibraryOptions: Codable, Equatable, Sendable {
    var sort = JellyfinSort.added
    var descending = true
    /// Movies of a saga show as one tile that opens it.
    var groupSagas = false
    var unwatchedOnly = false

    /// Titles read best from A to Z, everything else from the highest or newest.
    var sortWithNaturalDirection: JellyfinSort {
        get { sort }
        set {
            sort = newValue
            descending = newValue != .title
        }
    }

    private static func key(_ id: String) -> String { "library.\(id)" }

    static func load(_ library: JFLibrary) -> LibraryOptions {
        if let data = UserDefaults.standard.data(forKey: key(library.id)),
           let saved = try? JSONDecoder().decode(LibraryOptions.self, from: data) { return saved }
        // A saga reads in order of release.
        return library.kind == .saga ? LibraryOptions(sort: .year, descending: false) : LibraryOptions()
    }

    func save(_ library: JFLibrary) {
        // Sagas and folders are too many to remember.
        guard library.isTopLevel, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key(library.id))
    }
}

/// The titles of one library, saga or folder.
@MainActor @Observable
final class LibraryModel {
    enum Phase { case loading, loaded, failed }

    let library: JFLibrary
    var options: LibraryOptions {
        didSet { if options != oldValue { options.save(library) } }
    }
    private(set) var phase = Phase.loading
    private(set) var items: [JFItem] = []
    private(set) var total = 0

    @ObservationIgnored private var loadingMore = false
    /// What the shown list was loaded for.
    @ObservationIgnored private var loadedOptions: LibraryOptions?

    private static let pageSize = 60

    init(library: JFLibrary) {
        self.library = library
        options = LibraryOptions.load(library)
    }

    /// Coming back to the screen reads the loaded titles again in one go: watched marks change, the grid does not move.
    func load(_ jellyfin: JellyfinClient) async {
        let current = options
        let same = loadedOptions == current
        if !same, items.isEmpty { phase = .loading }
        do {
            let page = try await jellyfin.titles(in: library, current, start: 0, limit: same ? max(items.count, Self.pageSize) : Self.pageSize)
            guard current == options, !Task.isCancelled else { return }
            items = page.items
            total = page.totalRecordCount ?? page.items.count
            loadedOptions = current
            phase = .loaded
        } catch {
            guard current == options, !Task.isCancelled, !same else { return }
            items = []
            phase = .failed
        }
    }

    func loadMore(_ jellyfin: JellyfinClient, after item: JFItem) async {
        guard phase == .loaded, items.count < total, !loadingMore, loadedOptions == options,
              let index = items.firstIndex(where: { $0.id == item.id }), index >= items.count - 18 else { return }
        loadingMore = true
        defer { loadingMore = false }
        let current = options
        guard let page = try? await jellyfin.titles(in: library, current, start: items.count, limit: Self.pageSize),
              current == options else { return }
        let known = Set(items.map(\.id))
        let new = page.items.filter { !known.contains($0.id) }
        items += new
        // Nothing new: stop asking.
        total = new.isEmpty ? items.count : page.totalRecordCount ?? total
    }
}
