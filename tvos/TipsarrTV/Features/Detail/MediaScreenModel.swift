import Foundation
import Observation

/// Everything the title screen shows: what Tipsarr knows (discovery, requests) and what Jellyfin has (playback).
@MainActor @Observable
final class MediaScreenModel {
    enum Phase: Equatable { case loading, loaded, failed(APIError) }

    /// The request part of the button row.
    enum OpenRequest: Equatable {
        case none
        case state(RequestState, cancellable: Bool)
        case declined
        case failed
    }

    private(set) var phase: Phase = .loading
    /// Nil for a Jellyfin title without TMDB id: nothing to request then.
    private(set) var route: MediaRoute?
    private(set) var detail: MediaDetail?
    /// The movie or show in the library. Non-nil is what makes a title playable.
    private(set) var item: JFItem?
    /// Tipsarr says the title is there but Jellyfin did not answer.
    private(set) var jellyfinFailed = false
    private(set) var episodes: [JFItem] = []
    private(set) var seasonNames: [Int: String] = [:]
    /// The episode the main button plays.
    private(set) var upNext: JFItem?
    private(set) var ratings = RatingsSummary()
    private(set) var flags = TitleFlags()
    private(set) var request: RequestRecord?
    private(set) var coveredSeasons: Set<Int> = []
    private(set) var busy = false

    @ObservationIgnored private let source: JFItem?

    init(route: MediaRoute) {
        self.route = route
        source = nil
    }

    init(item: JFItem) {
        source = item
    }

    // MARK: Loading

    func load(_ context: TVContext) async {
        if phase != .loaded { phase = .loading }
        if detail == nil, item == nil, let source { await adopt(source, context) }
        if let route {
            do {
                let loaded = try await context.api.detail(route.type, id: route.tmdbId)
                detail = loaded
                ratings.tmdb = loaded.voteAverage > 0 ? loaded.voteAverage : nil
            } catch {
                guard !Task.isCancelled else { return }
                // A library title stays usable without Tipsarr.
                if detail == nil, item == nil {
                    phase = .failed(APIError.from(error))
                    return
                }
            }
        }
        async let library: Void = loadLibrary(context)
        async let mine: Void = loadMine(context)
        _ = await (library, mine)
        guard !Task.isCancelled else { return }
        phase = .loaded
        await loadScores(context)
    }

    /// An episode or a season is shown as its show: their TMDB ids are not the show's.
    private func adopt(_ source: JFItem, _ context: TVContext) async {
        var title = source
        if let seriesID = source.seriesId, let series = try? await context.jellyfin.item(seriesID) { title = series }
        item = title
        if let tmdbId = title.tmdbId, title.isSeries || title.type == "Movie" {
            route = MediaRoute(type: title.isSeries ? .tv : .movie, tmdbId: tmdbId, title: title.name)
        }
    }

    func loadLibrary(_ context: TVContext) async {
        guard let id = item?.id ?? detail?.jellyfinItemID, !id.isEmpty else { return }
        let jellyfin = context.jellyfin
        do {
            let found = try await jellyfin.item(id)
            if found.isSeries {
                async let allEpisodes = jellyfin.episodes(found.id)
                async let allSeasons = jellyfin.seasons(found.id)
                async let next = jellyfin.nextUp(limit: 1, seriesID: found.id)
                // Episodes Jellyfin only announces have no file.
                let files = try await allEpisodes.filter { $0.mediaSources?.isEmpty != true }
                seasonNames = Dictionary((try await allSeasons).compactMap { season in season.indexNumber.map { ($0, season.name) } },
                                         uniquingKeysWith: { first, _ in first })
                let suggested = (try? await next)?.first
                episodes = files
                upNext = files.first { $0.id == suggested?.id } ?? Self.fallbackEpisode(files)
            }
            item = found
            jellyfinFailed = false
        } catch is CancellationError {
        } catch JellyfinError.http(404), JellyfinError.http(400) {
            item = nil
            episodes = []
            upNext = nil
            jellyfinFailed = false
        } catch {
            jellyfinFailed = true
        }
    }

    private static func fallbackEpisode(_ episodes: [JFItem]) -> JFItem? {
        let regular = episodes.filter { ($0.parentIndexNumber ?? 0) > 0 }
        return regular.first { $0.resumeSeconds > 0 } ?? regular.first { $0.userData?.played != true } ?? regular.first ?? episodes.first
    }

    private func loadMine(_ context: TVContext) async {
        guard let route, detail != nil else { return }
        async let titleFlags = try? context.api.flags(route.type, id: route.tmdbId)
        async let mine = try? context.api.myRequests()
        if let titleFlags = await titleFlags { flags = titleFlags }
        if let mine = await mine { apply(requests: mine) }
    }

    private func apply(requests all: [RequestRecord]) {
        guard let route else { return }
        let forTitle = all.filter { $0.type == route.type && $0.tmdbId == route.tmdbId }
        request = forTitle.max { $0.createdAt < $1.createdAt }
        coveredSeasons = Set(forTitle.filter { $0.state != .declined && $0.state != .failed }.flatMap(\.seasons))
    }

    private func loadScores(_ context: TVContext) async {
        // TV scores other than TMDB need Radarr data that only exists for movies.
        guard let route, route.type == .movie, ratings.imdb == nil,
              let scores = try? await context.api.ratings(.movie, id: route.tmdbId) else { return }
        ratings.imdb = scores.imdb
        ratings.rottenTomatoes = scores.rottenTomatoes
        ratings.metacritic = scores.metacritic
    }

    /// Progress of the request while the screen is open.
    func refreshRequest(_ context: TVContext) async {
        guard let route else { return }
        if let mine = try? await context.api.myRequests() { apply(requests: mine) }
        if let loaded = try? await context.api.detail(route.type, id: route.tmdbId) {
            detail = loaded
            if item == nil { await loadLibrary(context) }
        }
    }

    var isTracking: Bool { request.map { [.approved, .searching, .downloading].contains($0.state) } ?? false }

    // MARK: Request rules (the same as on iOS)

    var regularSeasons: [SeasonInfo] { (detail?.seasons ?? []).filter { $0.number > 0 } }

    /// Missing, not monitored and not covered by an open request.
    func isRequestable(_ season: SeasonInfo) -> Bool {
        !season.isComplete && !season.monitored && !season.requested && !coveredSeasons.contains(season.number)
    }

    var requestableSeasons: [SeasonInfo] { regularSeasons.filter(isRequestable) }

    private var nothingLeftToRequest: Bool {
        guard let detail else { return false }
        if detail.type == .movie { return detail.monitored }
        return !regularSeasons.isEmpty && requestableSeasons.isEmpty
    }

    /// Whether the Request button shows.
    func canRequest(_ profile: Profile) -> Bool {
        guard let route, let detail, profile.mayRequest(route.type), detail.availability != .available else { return false }
        if route.type == .movie, item != nil { return false }
        // A show with seasons nobody asked for can be requested again, whatever the open request.
        if route.type == .tv, !requestableSeasons.isEmpty, request?.isOpen == true || detail.requestOpen { return true }
        if request?.isOpen == true || detail.requestOpen { return false }
        if request?.state == .failed { return false }
        return !nothingLeftToRequest
    }

    var openRequest: OpenRequest {
        guard let route, let detail else { return .none }
        if route.type == .movie, item != nil { return .none }
        if detail.availability == .available { return item == nil && !jellyfinFailed ? .state(.available, cancellable: false) : .none }
        if let request {
            if request.isOpen { return .state(request.state, cancellable: true) }
            if request.state == .declined { return .declined }
            if request.state == .failed { return .failed }
        }
        if detail.requestOpen { return .state(.requested, cancellable: false) }
        if nothingLeftToRequest, item == nil { return .state(.approved, cancellable: false) }
        return .none
    }

    // MARK: Actions

    func submit(_ context: TVContext, seasons: [Int]?, profileID: Int?, folder: String?) async throws -> RequestRecord {
        guard let route else { throw APIError.unexpected }
        busy = true
        defer { busy = false }
        do {
            let record = try await context.api.createRequest(route.type, tmdbId: route.tmdbId, seasons: seasons, profileID: profileID, folder: folder,
                                                             seasonNumbering: route.type == .tv ? detail?.seasonNumbering : nil)
            request = record
            coveredSeasons.formUnion(record.seasons)
            detail?.requestOpen = true
            RequestMarks.shared.set(detail?.availability == .partial ? .partial : record.state, type: route.type, tmdbId: route.tmdbId)
            return record
        } catch {
            if APIError.from(error).code == "season_numbering_changed" { await refreshRequest(context) }
            throw error
        }
    }

    func cancelRequest(_ context: TVContext) async throws {
        guard let request, let route else { return }
        busy = true
        defer { busy = false }
        try await context.api.deleteRequest(id: request.id)
        self.request = nil
        coveredSeasons.subtract(request.seasons)
        detail?.requestOpen = false
        RequestMarks.shared.set(detail?.availability == .partial ? .partial : nil, type: route.type, tmdbId: route.tmdbId)
        // Someone else's request may still cover the title.
        await refreshRequest(context)
    }

    func retryRequest(_ context: TVContext) async throws {
        guard let request else { return }
        busy = true
        defer { busy = false }
        self.request = try await context.api.retryRequest(id: request.id)
    }

    func toggleWatchlist(_ context: TVContext) async throws {
        guard let route else { return }
        let on = !flags.watchlisted
        try await context.api.setWatchlisted(on, route.type, id: route.tmdbId)
        flags.watchlisted = on
    }

    var watched: Bool { item?.userData?.played == true }

    func toggleWatched(_ context: TVContext) async throws {
        guard let item else { return }
        try await context.jellyfin.setPlayed(!watched, itemID: item.id)
        await loadLibrary(context)
    }
}
