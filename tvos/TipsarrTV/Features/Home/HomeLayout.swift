import Foundation
import Observation

/// One row the Home screen can show.
enum HomeRow: Hashable, Sendable, Identifiable {
    case resume, nextUp, watchlist, movies, shows, favorites, sagas, trending
    /// What was added lately to one library.
    case library(JFLibrary)

    var id: String {
        switch self {
        case .resume: "resume"
        case .nextUp: "nextUp"
        case .watchlist: "watchlist"
        case .movies: "movies"
        case .shows: "shows"
        case .favorites: "favorites"
        case .sagas: "sagas"
        case .trending: "trending"
        case .library(let library): HomeLayout.libraryPrefix + library.id
        }
    }

    var title: LText {
        switch self {
        case .resume: "tv.home.resume"
        case .nextUp: "tv.home.next_up"
        case .watchlist: "watchlist.title"
        case .movies: "tv.home.new_movies"
        case .shows: "tv.home.new_shows"
        case .favorites: "tv.home.favorites"
        case .sagas: "tv.home.sagas"
        case .trending: "discover.trending"
        case .library(let library): .verbatim(L10n.string("tv.home.new_in", library.name))
        }
    }

    /// In the settings, "all movies" must not read like a library called Movies.
    var settingsTitle: LText {
        switch self {
        case .movies: "tv.home_settings.all_movies"
        case .shows: "tv.home_settings.all_shows"
        default: title
        }
    }
}

/// The order of the Home rows and which ones show. Every library has a row of its own, hidden until chosen.
struct HomeLayout: Codable, Equatable, Sendable {
    static let libraryPrefix = "library:"
    private static let fixed: [HomeRow] = [.resume, .nextUp, .watchlist, .movies, .shows, .favorites, .sagas, .trending]

    private(set) var order = Self.fixed.map(\.id)
    private(set) var hidden: Set<String> = [HomeRow.favorites.id, HomeRow.sagas.id, HomeRow.trending.id]
    /// Library rows chosen by the person. Optional: layouts saved by earlier versions do not have it.
    private var chosen: Set<String>?

    var usesLibraries: Bool { chosen?.isEmpty == false }

    /// Every row that exists, in order. A library not seen before goes with the other recent titles.
    func rows(_ libraries: [JFLibrary]) -> [HomeRow] {
        let recent = libraries.filter { $0.kind != .sagas }.map(HomeRow.library)
        let known = Dictionary((Self.fixed + recent).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return complete(recent.map(\.id)).compactMap { known[$0] }
    }

    func isShown(_ row: HomeRow) -> Bool {
        if case .library = row { chosen?.contains(row.id) == true } else { !hidden.contains(row.id) }
    }

    mutating func setShown(_ shown: Bool, _ row: HomeRow) {
        if case .library = row {
            var rows = chosen ?? []
            if shown { rows.insert(row.id) } else { rows.remove(row.id) }
            chosen = rows
        } else if shown {
            hidden.remove(row.id)
        } else {
            hidden.insert(row.id)
        }
    }

    /// Swaps places with the next (or previous) row that shows.
    mutating func move(_ row: HomeRow, by step: Int, _ libraries: [JFLibrary]) {
        let shown = rows(libraries).filter(isShown)
        guard let index = shown.firstIndex(of: row), shown.indices.contains(index + step) else { return }
        order = complete(libraries.map { HomeRow.library($0).id })
        order.removeAll { $0 == row.id }
        guard let neighbour = order.firstIndex(of: shown[index + step].id) else { return }
        order.insert(row.id, at: step > 0 ? neighbour + 1 : neighbour)
    }

    private func complete(_ libraries: [String]) -> [String] {
        var all = order
        // A row added by a later version.
        for row in Self.fixed where !all.contains(row.id) { all.append(row.id) }
        for id in libraries where !all.contains(id) {
            let place = all.lastIndex { $0 == HomeRow.movies.id || $0 == HomeRow.shows.id || $0.hasPrefix(Self.libraryPrefix) }
            all.insert(id, at: place.map { $0 + 1 } ?? all.endIndex)
        }
        return all
    }
}

/// The Home layout of the profile in use, the same on the person's other Apple TVs.
@MainActor @Observable
final class HomeLayoutStore {
    private static let key = "home"

    var layout: HomeLayout {
        didSet { if layout != oldValue, !reading { SyncedStore.set(layout, Self.key) } }
    }
    @ObservationIgnored private var reading = false

    init() { layout = SyncedStore.value(Self.key) ?? HomeLayout() }

    func followCloud() async {
        for await _ in SyncedStore.changes {
            reading = true
            layout = SyncedStore.value(Self.key) ?? HomeLayout()
            reading = false
        }
    }
}
