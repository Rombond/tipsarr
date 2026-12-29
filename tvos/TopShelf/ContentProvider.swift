import TVServices

/// What the Apple TV home screen shows above the apps while Tipsarr is focused in the top row.
/// Without content, tvOS shows the banner of the app.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping ((any TVTopShelfContent)?) -> Void) {
        nonisolated(unsafe) let done = completionHandler
        Task { done(await Self.content()) }
    }

    private static func content() async -> sending TVTopShelfSectionedContent? {
        guard let access = TopShelfAccess.load() else { return nil }
        let jellyfin = access.jellyfin
        async let started = try? jellyfin.resume(limit: 10)
        async let following = try? jellyfin.nextUp(limit: 10)
        var rows = [("tv.home.resume", await started ?? []), ("tv.home.next_up", await following ?? [])]
        // About what fits on the screen.
        if rows.reduce(0, { $0 + $1.1.count }) < 5 { rows.append(("tv.home.recent", await recent(jellyfin))) }
        let sections = rows.filter { !$0.1.isEmpty }.map { title, items in
            let section = TVTopShelfItemCollection(items: items.map { tile($0, access) })
            section.title = NSLocalizedString(title, comment: "")
            return section
        }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }

    /// A movie, a show, a movie...: Jellyfin has no date that compares a new movie with a new episode.
    private static func recent(_ jellyfin: JellyfinClient) async -> [JFItem] {
        async let latestMovies = try? jellyfin.latest("Movie", limit: 8)
        async let latestShows = try? jellyfin.latest("Series", limit: 8)
        let movies = await latestMovies ?? [], shows = await latestShows ?? []
        return (0..<max(movies.count, shows.count)).flatMap { index in
            [movies, shows].compactMap { $0.indices.contains(index) ? $0[index] : nil }
        }
    }

    private static func tile(_ item: JFItem, _ access: TopShelfAccess) -> TVTopShelfSectionedItem {
        let tile = TVTopShelfSectionedItem(identifier: item.id)
        tile.title = [item.headline, item.episodeCode].compactMap { $0 }.joined(separator: " · ")
        tile.imageShape = .hdtv
        tile.setImageURL(access.jellyfin.wideURL(item), for: [.screenScale1x, .screenScale2x])
        tile.playbackProgress = item.progress ?? 0
        // The center button opens the page, like on Home; the play button plays.
        tile.displayAction = action(item, access, plays: false)
        // A show is not playable itself: its page knows the episode.
        tile.playAction = action(item, access, plays: !item.isSeries)
        return tile
    }

    private static func action(_ item: JFItem, _ access: TopShelfAccess, plays: Bool) -> TVTopShelfAction? {
        TopShelfLink(itemID: item.id, profileID: access.profileID, plays: plays).url.map(TVTopShelfAction.init)
    }
}
