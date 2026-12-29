import SwiftUI

/// What can be watched now, in the rows the person chose.
struct HomeScreen: View {
    @Environment(\.tvContext) private var context
    @Environment(PlaybackCenter.self) private var playback
    @Environment(HomeLayoutStore.self) private var home
    @State private var model = HomeModel()

    private struct Trigger: Equatable {
        var finished: Int
        var layout: HomeLayout
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed:
                MessageView(symbol: "wifi.exclamationmark", title: "m.connect.unreachable", retry: retry)
            case .empty:
                MessageView(symbol: "play.tv", title: "tv.home.empty", message: "tv.home.empty_hint", retry: retry)
            case .loaded:
                content
            }
        }
        .task(id: Trigger(finished: playback.finishedCount, layout: home.layout)) {
            guard let context else { return }
            await model.refresh(context, home.layout, finishedCount: playback.finishedCount)
        }
    }

    private var content: some View {
        ZStack {
            HomeBackdrop(model: model)
            VStack(alignment: .leading, spacing: 0) {
                HomeHeader(model: model)
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(model.rails) { HomeRailView(rail: $0, model: model) }
                    }
                    .scrollTargetLayout()
                }
                // A rail always rests at the top, title included.
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
            .ignoresSafeArea(edges: [.horizontal, .bottom])
        }
    }

    private func retry() {
        guard let context else { return }
        Task { await model.retry(context, home.layout) }
    }
}

/// Crossfades to the featured title's artwork. Its own view: focus moves must not redraw the rails.
private struct HomeBackdrop: View {
    let model: HomeModel
    @Environment(\.tvContext) private var context
    @State private var shown: Artwork?

    private struct Artwork {
        var url: URL
        var image: UIImage
    }

    private func image() async -> Artwork? {
        guard let context else { return nil }
        switch model.featured {
        case .library(let item):
            return await load(context.jellyfin.imageURL(item, .backdrop, maxWidth: 1920), token: "")
        case .tipsarr(let item):
            // The watchlist comes without backdrops: the title's page has it.
            var path = item.backdropPath
            if path == nil { path = try? await context.api.detail(item.type, id: item.tmdbId).backdropPath }
            // Only Tipsarr's own images need its token: it must not go to Jellyfin.
            return await load(path.flatMap { context.imageSource.tmdbURL(size: .w1280, path: $0) }, token: context.imageSource.token)
        case nil:
            return nil
        }
    }

    private func load(_ url: URL?, token: String) async -> Artwork? {
        guard let url, let image = try? await ImageLoader.shared.image(url: url, token: token) else { return nil }
        return Artwork(url: url, image: image)
    }

    var body: some View {
        Backdrop {
            ZStack {
                Color.clear
                if let shown {
                    Color.clear
                        .overlay { Image(uiImage: shown.image).resizable().scaledToFill() }
                        .clipped()
                        .id(shown.url)
                        .transition(.opacity)
                }
            }
        }
        .task(id: model.featured?.id) {
            let next = await image()
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.5)) { shown = next }
        }
    }
}

/// Name, one line of facts and the formats of the title under focus.
private struct HomeHeader: View {
    let model: HomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title = model.featured {
                Text(verbatim: headline(title))
                    .font(.title.weight(.bold))
                    .lineLimit(2)
                Text(verbatim: facts(title))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if case .library(let item) = title { FormatBadges(badges: item.mediaSources?.first?.badges ?? []) }
            }
        }
        .frame(maxWidth: 1000, alignment: .leading)
        .frame(maxWidth: .infinity, minHeight: 250, maxHeight: 250, alignment: .bottomLeading)
        .padding(.horizontal, TVLayout.edge)
        .padding(.bottom, 28)
        .accessibilityElement(children: .combine)
        .task(id: model.focused?.id) {
            guard let item = model.focused else { return }
            // Browsing fast must not load every backdrop on the way.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            model.featured = item
        }
    }

    private func headline(_ title: HomeTitle) -> String {
        switch title {
        case .library(let item): item.headline
        case .tipsarr(let item): item.title
        }
    }

    private func facts(_ title: HomeTitle) -> String {
        switch title {
        case .library(let item): facts(item)
        case .tipsarr(let item): [item.releaseYear, item.state.map { $0.title.resolved }].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private func facts(_ item: JFItem) -> String {
        let runtime = item.runtimeSeconds.map {
            Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
        }
        let parts: [String?] = item.isEpisode
            ? [item.episodeCode, item.name, runtime]
            : [item.productionYear.map(String.init), runtime, item.genres?.first]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

private struct HomeRailView: View {
    let rail: HomeRail
    let model: HomeModel
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @Environment(PlaybackCenter.self) private var playback
    @Environment(HomeLayoutStore.self) private var home
    @State private var failed = false

    var body: some View {
        Rail(title: rail.row.title, items: rail.items, onFocus: { model.focused = $0 }) { title in
            switch title {
            case .library(let item): tile(item).contextMenu { menu(item) }
            case .tipsarr(let item): tile(item)
            }
        }
        .alert(Text("m.connect.unreachable"), isPresented: $failed) {}
    }

    /// Wide tiles where the next thing to watch matters more than the title, and for home videos.
    private var isWide: Bool {
        switch rail.row {
        case .resume, .nextUp: true
        case .library(let library): library.isWide
        default: false
        }
    }

    @ViewBuilder private func tile(_ item: JFItem) -> some View {
        if isWide {
            LandscapeTile(title: item.headline, subtitle: subtitle(item), progress: item.progress, mark: mark(item)) {
                openRoute(TVRoute(item))
            } artwork: {
                JellyfinImage(url: context?.jellyfin.wideURL(item)) { PosterPlaceholder(title: item.headline) }
            }
        } else {
            PosterTile(title: item.headline, subtitle: item.episodeCode ?? item.productionYear.map(String.init), progress: item.progress,
                       mark: item.isSaga ? .none : item.watchMark) {
                openRoute(TVRoute(item))
            } artwork: {
                JellyfinImage(url: context?.jellyfin.posterURL(item)) { PosterPlaceholder(title: item.headline) }
            }
        }
    }

    /// Nothing in Next up was watched: a band on every tile would say nothing.
    private func mark(_ item: JFItem) -> WatchMark { rail.row == .nextUp && item.watchMark == .unwatched ? .none : item.watchMark }

    @ViewBuilder private func tile(_ item: MediaItem) -> some View {
        let poster = PosterTile(title: item.title, subtitle: item.releaseYear, state: RequestMarks.shared.state(of: item)) {
            openRoute(.media(item.route))
        } artwork: {
            RemoteImage(path: item.posterPath, size: .w500) { PosterPlaceholder(title: item.title) }
        }
        if rail.row == .watchlist {
            poster.contextMenu {
                Button { remove(item) } label: { Label("watchlist.remove", systemImage: "bookmark.slash") }
            }
        } else {
            poster
        }
    }

    @ViewBuilder private func menu(_ item: JFItem) -> some View {
        if !item.isSeries, !item.isSaga {
            Button { playback.play(item.id) } label: { Label { Text("tv.play") } icon: { Image(systemName: "play") } }
        }
        if item.progress != nil {
            Button { playback.play(item.id, startAt: 0) } label: {
                Label { Text("tv.restart") } icon: { Image(systemName: "gobackward") }
            }
        }
        let watched = item.userData?.played == true
        Button { setWatched(!watched, item) } label: {
            Label { Text(choose(watched, "tv.mark_unwatched", "tv.mark_watched")) } icon: {
                Image(systemName: watched ? "eye.slash" : "checkmark.circle")
            }
        }
    }

    private func subtitle(_ item: JFItem) -> String? {
        if let code = item.episodeCode { return "\(code) · \(item.name)" }
        guard let total = item.runtimeSeconds, item.progress != nil else { return item.productionYear.map(String.init) }
        return L10n.string("tv.minutes_left", max(1, Int(((total - item.resumeSeconds) / 60).rounded())))
    }

    private func setWatched(_ watched: Bool, _ item: JFItem) {
        guard let context else { return }
        Task {
            do {
                try await context.jellyfin.setPlayed(watched, itemID: item.id)
                await model.load(context, home.layout)
            } catch {
                failed = true
            }
        }
    }

    private func remove(_ item: MediaItem) {
        guard let api = context?.api else { return }
        Task {
            do { try await model.removeFromWatchlist(item, api) } catch { failed = true }
        }
    }
}
