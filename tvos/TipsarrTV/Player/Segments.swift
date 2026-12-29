import Foundation

/// A part of a video people often skip, marked in Jellyfin (by a plugin such as Intro Skipper).
struct VideoSegment: Sendable, Equatable {
    enum Kind: String, Sendable {
        case intro = "Intro", recap = "Recap", outro = "Outro", preview = "Preview", commercial = "Commercial"

        var title: LText {
            switch self {
            case .intro: "tv.player.skip_intro"
            case .recap: "tv.player.skip_recap"
            case .outro: "tv.player.skip_credits"
            case .preview: "tv.player.skip_preview"
            case .commercial: "tv.player.skip_ads"
            }
        }
    }

    var kind: Kind
    var start: Double
    var end: Double
}

extension JellyfinClient {
    /// Empty when nothing marked the video, or on servers before 10.10.
    func segments(_ id: String) async -> [VideoSegment] {
        struct Page: Decodable {
            struct Segment: Decodable {
                var type: String?
                var start: Int64
                var end: Int64
                enum CodingKeys: String, CodingKey { case type = "Type", start = "StartTicks", end = "EndTicks" }
            }
            var items: [Segment]
            enum CodingKeys: String, CodingKey { case items = "Items" }
        }
        #if DEBUG
        // `TV_SEGMENTS=1`: an intro and credits, for servers without the plugin.
        if ProcessInfo.processInfo.environment["TV_SEGMENTS"] != nil {
            return [VideoSegment(kind: .intro, start: 5, end: 40), VideoSegment(kind: .outro, start: 100, end: 100_000)]
        }
        #endif
        guard let page: Page = try? await get("MediaSegments/\(id)") else { return [] }
        return page.items.compactMap { segment in
            segment.type.flatMap(VideoSegment.Kind.init).map {
                VideoSegment(kind: $0, start: JFTicks.seconds(segment.start), end: JFTicks.seconds(segment.end))
            }
        }
    }
}
