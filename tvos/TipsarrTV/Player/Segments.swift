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

    /// "intro, credits", for the info panel.
    static func summary(_ segments: [VideoSegment]) -> String {
        let names: [(Kind, String)] = [(.recap, "recap"), (.intro, "intro"), (.outro, "credits"), (.preview, "preview"), (.commercial, "ads")]
        let found = names.filter { name in segments.contains { $0.kind == name.0 } }.map { L10n.string("tv.player.mark_\($0.1)") }
        return found.isEmpty ? L10n.string("tv.player.no_marks") : L10n.string("tv.player.marks", found.joined(separator: ", "))
    }

    var kind: Kind
    var start: Double
    var end: Double
}

extension JellyfinClient {
    /// Empty when nothing marked the video.
    func segments(_ id: String) async -> [VideoSegment] {
        #if DEBUG
        // `TV_SEGMENTS=1`: an intro and credits, for servers without the plugin.
        if ProcessInfo.processInfo.environment["TV_SEGMENTS"] != nil {
            return [VideoSegment(kind: .intro, start: 0, end: 40), VideoSegment(kind: .outro, start: 100, end: 100_000)]
        }
        #endif
        let standard = await standardSegments(id)
        return standard.isEmpty ? await introSkipperSegments(id) : standard
    }

    /// Jellyfin 10.10 and later, whatever plugin found them.
    private func standardSegments(_ id: String) async -> [VideoSegment] {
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
        guard let page: Page = try? await get("MediaSegments/\(id)") else { return [] }
        return page.items.compactMap { segment in
            segment.type.flatMap(VideoSegment.Kind.init).map {
                VideoSegment(kind: $0, start: JFTicks.seconds(segment.start), end: JFTicks.seconds(segment.end))
            }
        }
    }

    /// Intro Skipper's own list, which it may not have handed to Jellyfin.
    private func introSkipperSegments(_ id: String) async -> [VideoSegment] {
        struct Segment: Decodable {
            var Start: Double
            var End: Double
        }
        guard let found: [String: Segment] = try? await get("Episode/\(id)/Timestamps") else { return [] }
        let kinds: [String: VideoSegment.Kind] = ["Introduction": .intro, "Credits": .outro, "Recap": .recap, "Preview": .preview, "Commercial": .commercial]
        return found.compactMap { name, segment in
            guard let kind = kinds[name], segment.End > segment.Start else { return nil }
            return VideoSegment(kind: kind, start: segment.Start, end: segment.End)
        }
    }
}

extension VideoSegment {
    /// From the names of the chapters ("Opening", "OP", "Ending"...), which many anime files have.
    static func fromChapters(_ chapters: [VideoChapter], duration: Double) -> [VideoSegment] {
        chapters.enumerated().compactMap { index, chapter in
            guard let title = chapter.title?.lowercased(), let kind = kind(ofChapter: title) else { return nil }
            let end = index + 1 < chapters.count ? chapters[index + 1].start : duration
            // A whole part of the story can be called "Intro".
            guard (10...300).contains(end - chapter.start) else { return nil }
            return VideoSegment(kind: kind, start: chapter.start, end: end)
        }
    }

    private static func kind(ofChapter title: String) -> Kind? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ words: String) -> Bool {
            name.range(of: "^(\\w+ )?(\(words))( ?\\d+)?( (credits|theme|song|titles?|sequence))?$", options: .regularExpression) != nil
        }
        // First: "Opening Credits" is an intro.
        if matches("opening|op|intro|introduction|générique") { return .intro }
        if matches("ending|ed|outro|credits|closing|générique de fin") { return .outro }
        if matches("recap|previously|résumé") { return .recap }
        if matches("preview|next episode") { return .preview }
        return nil
    }
}
