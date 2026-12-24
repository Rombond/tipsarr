import Foundation
import SwiftUI

enum Availability: Sendable { case none, partial, available }

struct SeasonInfo: Sendable, Hashable, Identifiable {
    var number: Int
    var name: String
    var episodeCount: Int
    var airDate: String?
    /// Episodes of this season the library already holds.
    var libraryEpisodes: Int = 0
    /// Sonarr already monitors the season and fetches what is missing.
    var monitored: Bool = false
    /// An active request (anyone's) already covers the season.
    var requested: Bool = false
    /// The library holds every announced episode: nothing left to request.
    var isComplete: Bool { episodeCount > 0 && libraryEpisodes >= episodeCount }
    /// Badges of the season: in the library, partly in it, and/or tracked by Sonarr (shown like an approved request).
    var badges: [RequestState] {
        if isComplete { return [.available] }
        var out: [RequestState] = []
        if libraryEpisodes > 0 { out.append(.partial) }
        if monitored { out.append(.approved) } else if requested { out.append(.requested) }
        return out
    }
    var id: Int { number }
}

struct SeasonEpisodes: Sendable, Hashable {
    var episodes: [EpisodeInfo]
    /// TheTVDB lists the episodes: its terms ask for a credit with a link.
    var fromTVDB = false
}

struct EpisodeInfo: Sendable, Hashable, Identifiable {
    var number: Int
    var name: String
    var overview: String?
    var airDate: String?
    var runtimeMinutes: Int?
    var stillPath: String?
    var voteAverage: Double
    /// "available", "monitored" or "missing" as Sonarr knows it; nil when no Sonarr could tell.
    var state: String?
    /// A file exists, or Sonarr is looking for it; missing and unknown show no badge.
    var badge: RequestState? { state == "available" ? .available : state == "monitored" ? .approved : nil }
    var id: Int { number }
}

struct CastMember: Sendable, Hashable, Identifiable {
    var id: Int
    var name: String
    var character: String?
    var profilePath: String?
}

struct MediaDetail: Sendable {
    var type: MediaType
    var tmdbId: Int
    var title: String
    var tagline: String?
    var overview: String?
    var posterPath: String?
    var backdropPath: String?
    var releaseDate: String?
    var runtimeMinutes: Int?
    var voteAverage: Double
    var voteCount: Int
    var genres: [String]
    var status: String?
    var originalLanguage: String?
    var availability: Availability
    /// `pending` or `approved` while the signed-in user's (or anyone's) request is open.
    var requestOpen: Bool
    /// Radarr monitors the movie and looks for it.
    var monitored: Bool = false
    var seasons: [SeasonInfo]
    /// Numbering of `seasons`: "tvdb" (Sonarr's) or "tmdb" (fallback); sent back with a request.
    var seasonNumbering: String?
    /// TMDB splits the show's seasons differently from Sonarr (TVDB): the list follows Sonarr's.
    var seasonNumberingDiffers: Bool = false
    var numberOfSeasons: Int?
    var numberOfEpisodes: Int?
    var studios: [String]
    var cast: [CastMember]
    var recommendations: [MediaItem]
    var watchURL: URL?
    var jellyfinItemID: String?
    var jellyfinServerID: String?
    var trailerKey: String?
    var imdbId: String?
    /// The collection (saga) the movie belongs to; nil when the server knows no collection.
    var collectionId: Int?
    var collectionName: String?
    var collectionBackdropPath: String?

    var year: String? { releaseDate.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }
    var route: MediaRoute { MediaRoute(type: type, tmdbId: tmdbId, title: title) }
}

/// One movie of a collection, as the collection screen shows it.
struct CollectionPart: Sendable, Hashable, Identifiable {
    var item: MediaItem
    /// TMDB release date (`yyyy-MM-dd`); nil when the server has none.
    var releaseDate: String?
    var isAvailable: Bool
    /// Not in the library and an open request covers it.
    var isRequested: Bool

    var id: Int { item.tmdbId }
    var route: MediaRoute { item.route }

    /// Out today or before: only these start ticked in the request sheet (the web compares the same way).
    var isReleased: Bool {
        guard let releaseDate, !releaseDate.isEmpty else { return false }
        return releaseDate <= Self.today
    }

    /// `yyyy-MM-dd` in UTC, the day the web compares release dates to.
    private static var today: String {
        var style: Date.ISO8601FormatStyle = .iso8601
        style.timeZone = TimeZone.gmt
        return Date.now.formatted(style.year().month().day())
    }
}

/// A movie collection (saga): every part with what the library holds and what is asked.
struct CollectionDetail: Sendable {
    var id: Int
    var name: String
    var overview: String?
    var backdropPath: String?
    var posterPath: String?
    var parts: [CollectionPart]

    var availableCount: Int { parts.filter(\.isAvailable).count }
    var requestedCount: Int { parts.filter(\.isRequested).count }
    var missingParts: [CollectionPart] { parts.filter { !$0.isAvailable && !$0.isRequested } }
}

/// A part the server refused to request, with the reason (the same codes as a refused single request).
struct CollectionSkip: Sendable, Hashable, Identifiable {
    var tmdbId: Int
    var title: String
    var code: String
    var message: String

    var id: Int { tmdbId }
}

/// What the server did with a "request the missing parts" call.
struct CollectionRequestResult: Sendable {
    var requestedCount: Int
    var skipped: [CollectionSkip]
}

/// Scores out of their own scale: TMDB 0-10, IMDb 0-10, RT and Metacritic 0-100.
struct RatingsSummary: Sendable, Equatable {
    var tmdb: Double?
    var imdb: Double?
    var rottenTomatoes: Double?
    var metacritic: Double?
    /// Rotten Tomatoes' own page when the server found it.
    var rottenTomatoesURL: URL?
}

struct QualityProfile: Sendable, Hashable, Identifiable {
    var id: Int
    var name: String
    /// The profile allows 4K (2160p); false from a server without 4K requests.
    var uhd = false

    /// The menu label: 4K profiles say so.
    var label: String { uhd ? L10n.string("req.profile_uhd", name) : name }
}

struct RootFolderOption: Sendable, Hashable, Identifiable {
    var id: Int
    var path: String
    var freeSpace: Int64
}

struct RequestOptions: Sendable {
    var instanceName: String
    var profiles: [QualityProfile]
    var defaultProfileID: Int
    var rootFolders: [RootFolderOption]
    var defaultFolder: String
}

struct SeasonProgress: Sendable, Hashable {
    var season: Int
    var state: RequestState
}

/// A request as the apps show it.
struct RequestRecord: Sendable, Identifiable, Hashable {
    var id: String
    var type: MediaType
    var tmdbId: Int
    var title: String
    var posterPath: String?
    var state: RequestState
    var seasons: [Int]
    var progressPercent: Int?
    var etaSeconds: Int?
    /// Shows only: completion per season (season number to percent).
    var seasonProgress: [Int: Int] = [:]
    var declineReason: String?
    var error: String?
    var requestedBy: String?
    var decidedBy: String?
    var dryRun: Bool
    /// Chosen quality profile and root folder (0 / nil: the instance default). Admins only.
    var qualityProfileId: Int?
    var rootFolder: String?
    /// Imported from what Radarr/Sonarr already monitor.
    var imported = false
    /// The quality profile allows 4K (2160p).
    var uhd = false
    var createdAt: Date
    /// What happened to the request and when, oldest first; empty from a server older than 0.11.
    var events: [RequestEvent] = []

    /// The owner may still cancel until the title is available.
    var isOpen: Bool { state != .available && state != .declined && state != .failed }

    /// The latest time a step happened (a step repeats after a retry).
    func event(_ kind: RequestState) -> RequestEvent? { events.last { $0.kind == kind } }

    /// Requests made before 0.11 get an approximate history from the server: when it was asked, and the current step
    /// dated by its last change. Such a history skips the approval of a request already past it.
    var approximateHistory: Bool {
        [.searching, .downloading, .available, .partial].contains(state) && event(.approved) == nil
    }
}

/// One step in the history of a request. `by` is nil when the server did it; `note` is the decline reason or the error.
struct RequestEvent: Sendable, Hashable {
    var kind: RequestState
    var at: Date
    var by: String?
    var note: String?
}

struct TitleFlags: Sendable, Equatable {
    var watchlisted = false
    var blocklisted = false
}

enum IssueKind: String, CaseIterable, Sendable {
    case video, audio, subtitles, other

    var title: LText {
        switch self {
        case .video: "issue.kind.video"
        case .audio: "issue.kind.audio"
        case .subtitles: "issue.kind.subtitles"
        case .other: "issue.kind.other"
        }
    }
}

enum RequestFilter: String, CaseIterable, Sendable {
    case all, pending, approved, available, declined, failed

    var title: LText {
        switch self {
        case .all: "requests.tab.all"
        case .pending: "requests.tab.pending"
        case .approved: "requests.tab.approved"
        case .available: "requests.tab.available"
        case .declined: "requests.tab.declined"
        case .failed: "requests.tab.failed"
        }
    }
}

struct RequestCounts: Sendable, Equatable {
    var pending = 0, approved = 0, available = 0, declined = 0, failed = 0

    func count(_ filter: RequestFilter) -> Int {
        switch filter {
        case .all: pending + approved + available + declined + failed
        case .pending: pending
        case .approved: approved
        case .available: available
        case .declined: declined
        case .failed: failed
        }
    }
}

struct RequestPage: Sendable {
    var items: [RequestRecord]
    var total: Int
}
