import Foundation
import Observation

/// Everything the title screen shows: what Tipsarr knows (discovery, requests) and what Jellyfin has (playback).
@MainActor @Observable
final class MediaScreenModel {
    enum Phase: Equatable { case loading, loaded, failed(APIError) }

    /// The request part of the button row.
    enum OpenRequest: Equatable {
        case none
        /// `mine`: the person's own request, which can be opened.
        case state(RequestState, mine: Bool)
        case declined
        case failed
    }

    private(set) var phase: Phase = .loading
    /// Nil for a Jellyfin title without TMDB id: nothing to request then.
    private(set) var route: MediaRoute?
    private(set) var detail: MediaDetail?
    /// The movie or show in the library. Non-nil is what makes a title playable.
    private(set) var item: JFItem?
    /// The same movie as other titles in Jellyfin.
    private var twins: [JFItem] = []
    /// Goes up when another version is chosen.
    private var versionPicks = 0
    /// Tipsarr says the title is there but Jellyfin did not answer.
    private(set) var jellyfinFailed = false
    private(set) var episodes: [JFItem] = []
    /// Every episode the server knows, by season: also those the library does not have. Loaded when a season is shown.
    private(set) var announced: [Int: SeasonEpisodes] = [:]
    private(set) var seasonNames: [Int: String] = [:]
    /// The episode Jellyfin suggests.
    private(set) var upNext: JFItem?
    /// The episode the person came for or chose in the list.
    private var picked: JFItem?
    /// The other movies of the saga.
    private(set) var saga: CollectionDetail?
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

    /// An episode opens its show, on that episode.
    init(item: JFItem) {
        source = item
        if item.isEpisode, item.seriesId != nil { picked = item }
    }

    // MARK: Episode

    /// The chosen episode, with its latest state.
    var pickedEpisode: JFItem? { picked.map { choice in episodes.first { $0.id == choice.id } ?? choice } }
    /// The episode the main button plays, and where the lists below start.
    var target: JFItem? { pickedEpisode ?? upNext }

    func pick(_ episode: JFItem) { picked = episode }

    // MARK: Versions

    /// The files of what the main button plays, the best first.
    var versions: [TitleVersion] {
        let titles = item?.isSeries == true ? [target].compactMap { $0 } : [item].compactMap { $0 } + twins
        return VersionChoice.sorted(titles.flatMap(\.versions))
    }

    var version: TitleVersion? {
        _ = versionPicks
        return VersionChoice.current(versions)
    }

    func pick(_ version: TitleVersion) {
        VersionChoice.pick(version, among: versions)
        versionPicks += 1
    }

    /// After playback: an episode just finished gives way to the next one.
    func playbackEnded(_ context: TVContext) async {
        let before = pickedEpisode?.userData?.played == true
        await loadLibrary(context)
        if !before, pickedEpisode?.userData?.played == true { picked = nil }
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
            // Without an answer, the known ones stay.
            if let others = try? await jellyfin.twins(of: found) { twins = others }
            item = found
            jellyfinFailed = false
        } catch is CancellationError {
        } catch JellyfinError.http(404), JellyfinError.http(400) {
            item = nil
            twins = []
            episodes = []
            upNext = nil
            jellyfinFailed = false
        } catch {
            jellyfinFailed = true
        }
    }

    func loadSeason(_ number: Int, _ context: TVContext) async {
        // Specials are not listed by the server.
        guard number > 0, announced[number] == nil, let route, route.type == .tv,
              let found = try? await context.api.season(tmdbId: route.tmdbId, season: number) else { return }
        announced[number] = found
    }

    private static func fallbackEpisode(_ episodes: [JFItem]) -> JFItem? {
        let regular = episodes.filter { ($0.parentIndexNumber ?? 0) > 0 }
        return regular.first { $0.resumeSeconds > 0 } ?? regular.first { $0.userData?.played != true } ?? regular.first ?? episodes.first
    }

    private func loadMine(_ context: TVContext) async {
        guard let route, detail != nil else { return }
        async let titleFlags = try? context.api.flags(route.type, id: route.tmdbId)
        async let found = findRequests(route, context)
        if let titleFlags = await titleFlags { flags = titleFlags }
        apply(await found, context.profile)
        if route.type == .movie, saga == nil, let id = detail?.collectionId { saga = try? await context.api.collection(id: id) }
    }

    /// The known request is read again by its id: the list is only looked through when there is none.
    private func findRequests(_ route: MediaRoute, _ context: TVContext) async -> [RequestRecord] {
        var all = await RequestLookup.shared.requests(route.type, route.tmdbId, context)
        for index in all.indices where all[index].isOpen {
            do {
                all[index] = try await context.api.request(id: all[index].id)
            } catch {
                // Cancelled since.
                if APIError.from(error).code == "not_found" { all[index].state = .declined }
            }
        }
        return all
    }

    private func apply(_ all: [RequestRecord], _ profile: Profile) {
        // Someone else's refusal or failure says nothing to this person.
        request = all.first(where: \.isOpen) ?? all.first { $0.requestedBy == nil || $0.requestedBy == profile.name }
        coveredSeasons = Set(all.filter { $0.state != .declined && $0.state != .failed }.flatMap(\.seasons))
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
        apply(await findRequests(route, context), context.profile)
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
        if detail.availability == .available { return item == nil && !jellyfinFailed ? .state(.available, mine: false) : .none }
        if let request {
            if request.isOpen { return .state(request.state, mine: true) }
            if request.state == .declined { return .declined }
            if request.state == .failed { return .failed }
        }
        if detail.requestOpen { return .state(.requested, mine: false) }
        if nothingLeftToRequest, item == nil { return .state(.approved, mine: false) }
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
            RequestLookup.shared.reset()
            coveredSeasons.formUnion(record.seasons)
            detail?.requestOpen = true
            RequestMarks.shared.set(detail?.availability == .partial ? .partial : record.state, type: route.type, tmdbId: route.tmdbId)
            return record
        } catch {
            if APIError.from(error).code == "season_numbering_changed" { await refreshRequest(context) }
            throw error
        }
    }

    func toggleWatchlist(_ context: TVContext) async throws {
        guard let route else { return }
        let on = !flags.watchlisted
        try await context.api.setWatchlisted(on, route.type, id: route.tmdbId)
        flags.watchlisted = on
    }

    /// What the watched button is about: the chosen episode, else the movie or the whole show.
    private var marked: JFItem? { pickedEpisode ?? item }
    var watched: Bool { marked?.userData?.played == true }

    func toggleWatched(_ context: TVContext) async throws {
        guard let marked else { return }
        try await context.jellyfin.setPlayed(!watched, itemID: marked.id)
        await loadLibrary(context)
    }
}
