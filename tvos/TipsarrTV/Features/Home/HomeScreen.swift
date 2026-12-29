import SwiftUI

/// What can be watched now, from Jellyfin only.
struct HomeScreen: View {
    @Environment(\.tvContext) private var context
    @Environment(PlaybackCenter.self) private var playback
    @State private var model = HomeModel()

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
        .task(id: playback.finishedCount) {
            guard let jellyfin = context?.jellyfin else { return }
            await model.refresh(jellyfin, finishedCount: playback.finishedCount)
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
        guard let jellyfin = context?.jellyfin else { return }
        Task { await model.retry(jellyfin) }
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

    private var url: URL? {
        model.featured.flatMap { context?.jellyfin.imageURL($0, .backdrop, maxWidth: 1920) }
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
        .task(id: url) {
            var next: Artwork?
            if let url, let image = try? await ImageLoader.shared.image(url: url, token: "") {
                next = Artwork(url: url, image: image)
            }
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
            if let item = model.featured {
                Text(verbatim: item.headline)
                    .font(.title.weight(.bold))
                    .lineLimit(2)
                Text(verbatim: facts(item))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                FormatBadges(badges: item.mediaSources?.first?.badges ?? [])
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
    @FocusState private var focused: String?
    @State private var failed = false

    var body: some View {
        Rail(title: rail.kind.title) {
            ForEach(rail.items) { item in
                tile(item)
                    .focused($focused, equals: item.id)
                    .contextMenu { menu(item) }
            }
        }
        .onChange(of: focused) { _, id in
            if let item = rail.items.first(where: { $0.id == id }) { model.focused = item }
        }
        .alert(Text("m.connect.unreachable"), isPresented: $failed) {}
    }

    @ViewBuilder private func tile(_ item: JFItem) -> some View {
        switch rail.kind {
        case .resume:
            LandscapeTile(title: item.headline, subtitle: subtitle(item), progress: item.progress) {
                playback.play(item.id)
            } artwork: {
                JellyfinImage(url: wideURL(item)) { PosterPlaceholder(title: item.headline) }
            }
        case .nextUp:
            // The show's poster says more than a still of an episode not seen yet.
            PosterTile(title: item.headline, subtitle: item.episodeCode) {
                playback.play(item.id)
            } artwork: {
                JellyfinImage(url: context?.jellyfin.posterURL(item)) { PosterPlaceholder(title: item.headline) }
            }
        case .movies, .shows:
            PosterTile(title: item.name, subtitle: item.productionYear.map(String.init), progress: item.progress,
                       watched: item.userData?.played == true) {
                open(item)
            } artwork: {
                JellyfinImage(url: context?.jellyfin.posterURL(item)) { PosterPlaceholder(title: item.name) }
            }
        }
    }

    @ViewBuilder private func menu(_ item: JFItem) -> some View {
        Button { open(item) } label: {
            Label { Text("tv.more_info") } icon: { Image(systemName: "info.circle") }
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

    /// The wide artwork of the movie or of the show: a still of the episode does not say which show it is.
    private func wideURL(_ item: JFItem) -> URL? {
        guard let jellyfin = context?.jellyfin else { return nil }
        return (item.isEpisode ? nil : jellyfin.imageURL(item, .thumb, maxWidth: 840))
            ?? jellyfin.imageURL(item, .backdrop, maxWidth: 840) ?? jellyfin.imageURL(item, .primary, maxWidth: 840)
    }

    /// An episode has its own ids: its page is the show's.
    private func open(_ item: JFItem) {
        guard item.isEpisode, let seriesID = item.seriesId else { return push(item) }
        guard let jellyfin = context?.jellyfin else { return }
        Task {
            do { push(try await jellyfin.item(seriesID)) } catch { failed = true }
        }
    }

    private func push(_ item: JFItem) { openRoute(TVRoute(item)) }

    private func setWatched(_ watched: Bool, _ item: JFItem) {
        guard let jellyfin = context?.jellyfin else { return }
        Task {
            do {
                try await jellyfin.setPlayed(watched, itemID: item.id)
                await model.load(jellyfin)
            } catch {
                failed = true
            }
        }
    }
}
