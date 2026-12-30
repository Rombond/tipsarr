import Foundation

/// One file of a movie or an episode: Jellyfin can hold several, joined in one title or as titles of their own.
struct TitleVersion: Identifiable, Equatable, Sendable {
    var item: JFItem
    var source: JFMediaSource
    var id: String { source.id }
}

/// Which file plays when there are several: the one last chosen for the title on this Apple TV, else the best.
/// Kept per Apple TV: not every TV shows 4K.
enum VersionChoice {
    private static let key = "versions"

    static func pick(_ version: TitleVersion, among all: [TitleVersion]) {
        var saved = UserDefaults.standard.stringArray(forKey: key) ?? []
        let ids = Set(all.map(\.id))
        saved.removeAll { ids.contains($0) }
        saved.append(version.id)
        // The oldest choices go first.
        UserDefaults.standard.set(Array(saved.suffix(500)), forKey: key)
    }

    static func current(_ all: [TitleVersion]) -> TitleVersion? {
        guard all.count > 1 else { return all.first }
        let saved = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        return all.first { saved.contains($0.id) }
            // Titles of their own: the one already started.
            ?? all.first { $0.item.id != all[0].item.id && $0.item.resumeSeconds > 0 && all[0].item.resumeSeconds == 0 }
            ?? sorted(all).first
    }

    /// Best first.
    static func sorted(_ all: [TitleVersion]) -> [TitleVersion] {
        all.enumerated().sorted { a, b in
            let first = rank(a.element.source), second = rank(b.element.source)
            return first == second ? a.offset < b.offset : second.lexicographicallyPrecedes(first)
        }.map(\.element)
    }

    /// Definition, then HDR, then how much data the file has.
    private static func rank(_ source: JFMediaSource) -> [Int] {
        let width = source.video?.width ?? 0
        let range = source.video?.videoRangeType ?? ""
        return [width >= 3200 ? 3 : width >= 1800 ? 2 : width >= 1200 ? 1 : 0, range.isEmpty || range == "SDR" ? 0 : 1, source.bitrate ?? 0]
    }
}

extension JFItem {
    var versions: [TitleVersion] { (mediaSources ?? []).map { TitleVersion(item: self, source: $0) } }
    /// The file that plays without another choice.
    var preferredSource: JFMediaSource? { VersionChoice.current(versions)?.source }
}

extension JFMediaSource {
    /// "4K · Dolby Vision · Dolby Atmos"
    var formatTitle: String { badges.isEmpty ? name ?? fileName ?? id : badges.joined(separator: " · ") }
    /// "54 Mb/s", the average over the whole file.
    var bitrateText: String? {
        bitrate.flatMap(Self.bitrateText)
    }
    static func bitrateText(_ bitrate: Int) -> String? {
        guard bitrate > 0 else { return nil }
        if bitrate < 1_000_000 { return "\(bitrate / 1000) kb/s" }
        let megabits = Double(bitrate) / 1_000_000
        return "\(megabits.formatted(.number.precision(.fractionLength(0...(megabits < 10 ? 1 : 0))))) Mb/s"
    }
    var sizeText: String? { size.map { $0.formatted(.byteCount(style: .file)) } }
    /// "4K · 54 Mb/s", for a button: two versions can both be 4K.
    var shortTitle: String { [badges.first ?? name ?? formatTitle, bitrateText].compactMap { $0 }.joined(separator: " · ") }
}

extension JellyfinClient {
    /// The same movie kept as other titles, such as one library for 4K and one for the rest.
    func twins(of movie: JFItem) async throws -> [JFItem] {
        guard movie.type == "Movie", let tmdbId = movie.tmdbId else { return [] }
        let page: JFItems = try await get("Items", query: [
            "userId": userID, "recursive": "true", "includeItemTypes": "Movie", "searchTerm": movie.name, "limit": "20",
            "collapseBoxSetItems": "false", "fields": Self.fields])
        return page.items.filter { $0.id != movie.id && $0.tmdbId == tmdbId }
    }
}
