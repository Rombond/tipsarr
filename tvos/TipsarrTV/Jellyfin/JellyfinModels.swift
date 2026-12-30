import Foundation

/// One title, season or episode as Jellyfin sends it. Only the fields the app reads.
struct JFItem: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var type: String
    var overview: String?
    var productionYear: Int?
    var runTimeTicks: Int64?
    var communityRating: Double?
    var officialRating: String?
    var genres: [String]?
    var indexNumber: Int?
    var parentIndexNumber: Int?
    var seriesId: String?
    var seriesName: String?
    var seasonId: String?
    var imageTags: [String: String]?
    var backdropImageTags: [String]?
    var parentBackdropItemId: String?
    var parentBackdropImageTags: [String]?
    var seriesPrimaryImageTag: String?
    var providerIds: [String: String]?
    var userData: JFUserData?
    var mediaSources: [JFMediaSource]?

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", type = "Type", overview = "Overview", productionYear = "ProductionYear"
        case runTimeTicks = "RunTimeTicks", communityRating = "CommunityRating", officialRating = "OfficialRating"
        case genres = "Genres", indexNumber = "IndexNumber", parentIndexNumber = "ParentIndexNumber"
        case seriesId = "SeriesId", seriesName = "SeriesName", seasonId = "SeasonId", imageTags = "ImageTags"
        case backdropImageTags = "BackdropImageTags", parentBackdropItemId = "ParentBackdropItemId"
        case parentBackdropImageTags = "ParentBackdropImageTags", seriesPrimaryImageTag = "SeriesPrimaryImageTag"
        case providerIds = "ProviderIds", userData = "UserData", mediaSources = "MediaSources"
    }

    var isEpisode: Bool { type == "Episode" }
    var isSeries: Bool { type == "Series" }
    var tmdbId: Int? { providerIds?.first { $0.key.lowercased() == "tmdb" }.flatMap { Int($0.value) } }
    var runtimeSeconds: Double? { runTimeTicks.map(JFTicks.seconds) }
    var resumeSeconds: Double { JFTicks.seconds(userData?.playbackPositionTicks ?? 0) }
    /// 0 to 1, nil when never started.
    var progress: Double? {
        guard let total = runtimeSeconds, total > 0, resumeSeconds > 0 else { return nil }
        return min(1, resumeSeconds / total)
    }
    /// What the corner of a tile says.
    var watchMark: WatchMark {
        // For a show, Jellyfin gives the share of its episodes that were watched.
        let share = isSeries ? (userData?.playedPercentage ?? 0) / 100 : progress ?? 0
        if share > 0, share < 1 { return .started(share) }
        return userData?.played == true ? .none : .unwatched
    }
    /// "S1 E4" for an episode.
    var episodeCode: String? {
        guard isEpisode, let season = parentIndexNumber, let episode = indexNumber else { return nil }
        return "S\(season) E\(episode)"
    }
    /// The title to show first: the show for an episode.
    var headline: String { isEpisode ? (seriesName ?? name) : name }
}

enum WatchMark: Equatable, Sendable {
    /// Watched, or nothing to say.
    case none
    case unwatched
    /// 0 to 1.
    case started(Double)

    /// Never "0 %" nor "100 %" for something started and not finished.
    static func percent(_ share: Double) -> String {
        min(0.99, max(0.01, share)).formatted(.percent.precision(.fractionLength(0)))
    }
}

struct JFUserData: Codable, Sendable, Hashable {
    var playbackPositionTicks: Int64?
    var played: Bool?
    var isFavorite: Bool?
    var unplayedItemCount: Int?
    var playedPercentage: Double?

    enum CodingKeys: String, CodingKey {
        case playbackPositionTicks = "PlaybackPositionTicks", played = "Played", isFavorite = "IsFavorite"
        case unplayedItemCount = "UnplayedItemCount", playedPercentage = "PlayedPercentage"
    }
}

struct JFMediaSource: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String?
    var container: String?
    var path: String?
    var size: Int64?
    var bitrate: Int?
    var supportsDirectPlay: Bool?
    var supportsDirectStream: Bool?
    var transcodingUrl: String?
    var eTag: String?
    var defaultAudioStreamIndex: Int?
    var defaultSubtitleStreamIndex: Int?
    var mediaStreams: [JFMediaStream]?

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", container = "Container", path = "Path", size = "Size", bitrate = "Bitrate"
        case supportsDirectPlay = "SupportsDirectPlay", supportsDirectStream = "SupportsDirectStream"
        case transcodingUrl = "TranscodingUrl", eTag = "ETag", mediaStreams = "MediaStreams"
        case defaultAudioStreamIndex = "DefaultAudioStreamIndex", defaultSubtitleStreamIndex = "DefaultSubtitleStreamIndex"
    }

    /// The file's name on the server.
    var fileName: String? { path.flatMap { $0.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) } }
    var video: JFMediaStream? { mediaStreams?.first { $0.type == "Video" } }
    /// Short technical badges: "4K", "Dolby Vision", "Atmos"...
    var badges: [String] {
        var out: [String] = []
        if let video {
            if let resolution = video.resolution, (video.width ?? 0) >= 1200 { out.append(resolution) }
            if let range = video.rangeName { out.append(range) }
        }
        let audio = mediaStreams?.filter { $0.type == "Audio" } ?? []
        if audio.contains(where: { ($0.profile ?? "").localizedCaseInsensitiveContains("atmos") || ($0.displayTitle ?? "").localizedCaseInsensitiveContains("atmos") }) {
            out.append("Dolby Atmos")
        } else if let channels = audio.compactMap(\.channels).max(), channels >= 6 {
            out.append(channels >= 8 ? "7.1" : "5.1")
        }
        return out
    }
}

struct JFMediaStream: Codable, Sendable, Hashable {
    var index: Int
    var type: String
    var codec: String?
    var language: String?
    var displayTitle: String?
    var title: String?
    var profile: String?
    var width: Int?
    var height: Int?
    var channels: Int?
    var frameRate: Double?
    var videoRangeType: String?
    var isDefault: Bool?
    var isForced: Bool?
    var isExternal: Bool?
    var deliveryUrl: String?

    /// "Dolby Vision", "HDR10"...; nil in SDR.
    var rangeName: String? {
        switch videoRangeType ?? "" {
        case let range where range.hasPrefix("DOVI"): "Dolby Vision"
        case "HDR10Plus": "HDR10+"
        case "HDR10": "HDR10"
        case "HLG": "HLG"
        default: nil
        }
    }

    var resolution: String? { Self.resolution(width: width, height: height) }

    /// "4K", "1080p", "540p"... A wide film has fewer lines: it counts as the full picture of its width.
    static func resolution(width: Int?, height: Int?) -> String? {
        guard let width, let height else { return nil }
        return width >= 3200 ? "4K" : width >= 1800 ? "1080p" : width >= 1200 ? "720p" : "\(max(height, width * 9 / 16))p"
    }

    enum CodingKeys: String, CodingKey {
        case index = "Index", type = "Type", codec = "Codec", language = "Language", displayTitle = "DisplayTitle"
        case title = "Title", profile = "Profile", width = "Width", height = "Height", channels = "Channels", frameRate = "RealFrameRate"
        case videoRangeType = "VideoRangeType", isDefault = "IsDefault", isForced = "IsForced"
        case isExternal = "IsExternal", deliveryUrl = "DeliveryUrl"
    }
}

struct JFPlaybackInfo: Codable, Sendable {
    var mediaSources: [JFMediaSource]
    var playSessionId: String?
    var errorCode: String?

    enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources", playSessionId = "PlaySessionId", errorCode = "ErrorCode"
    }
}

struct JFItems: Codable, Sendable {
    var items: [JFItem]
    var totalRecordCount: Int?

    enum CodingKeys: String, CodingKey { case items = "Items", totalRecordCount = "TotalRecordCount" }
}

/// Jellyfin counts time in ticks of 100 ns.
enum JFTicks {
    static func seconds(_ ticks: Int64) -> Double { Double(ticks) / 10_000_000 }
    static func ticks(_ seconds: Double) -> Int64 { seconds.isFinite ? Int64(max(0, seconds) * 10_000_000) : 0 }
}
