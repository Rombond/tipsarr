import SwiftUI

/// One episode of the library: play it, or go on to its show.
struct EpisodeScreen: View {
    @State private var item: JFItem
    @State private var season: [JFItem] = []
    @State private var failure: String?
    @FocusState private var playFocused: Bool
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @Environment(PlaybackCenter.self) private var playback

    init(item: JFItem) { _item = State(initialValue: item) }

    var body: some View {
        ZStack {
            Backdrop { JellyfinImage(url: context?.jellyfin.imageURL(item, .backdrop, maxWidth: 1920)) { Color.clear } }
            ScrollView {
                VStack(alignment: .leading, spacing: TVLayout.sectionSpacing) {
                    hero
                    if season.count > 1 {
                        Rail(title: "tv.episodes", items: season, start: item.id) { episode in
                            LandscapeTile(title: "\(episode.indexNumber ?? 0). \(episode.name)", progress: episode.progress,
                                          watched: episode.userData?.played == true, action: { item = episode }) {
                                JellyfinImage(url: context?.jellyfin.imageURL(episode, .primary, maxWidth: 840)) {
                                    PosterPlaceholder(title: episode.name)
                                }
                            }
                        }
                    }
                    if let source = item.mediaSources?.first { FileFacts(source: source) }
                }
                .padding(.bottom, TVLayout.edge)
            }
            .scrollClipDisabled()
            .ignoresSafeArea()
        }
        .background(Tokens.palette.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .defaultFocus($playFocused, true, priority: .userInitiated)
        .task(id: playback.finishedCount) {
            // Jellyfin records the position just after the player closes.
            if playback.finishedCount > 0 { try? await Task.sleep(for: .seconds(1)) }
            await load()
        }
        .alert(Text(verbatim: failure ?? ""), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("common.dismiss", role: .cancel) {}
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(verbatim: item.headline)
                .font(.system(size: 76, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth: 1300, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: [item.episodeCode, item.name].compactMap { $0 }.joined(separator: " · ")).font(.title3.weight(.semibold))
            if let seconds = item.runtimeSeconds { Text(verbatim: TimeText.runtime(seconds)).font(.callout).foregroundStyle(.secondary) }
            if let badges = item.mediaSources?.first?.badges, !badges.isEmpty { FormatBadges(badges: badges) }
            if let overview = item.overview, !overview.isEmpty { ExpandableText(title: item.name, text: overview, lines: 3) }
            HStack(spacing: 28) {
                Button { playback.play(item.id) } label: {
                    Label { Text(verbatim: playTitle) } icon: { Image(systemName: "play.fill") }
                }
                .focused($playFocused)
                if item.resumeSeconds > 0 {
                    Button { playback.play(item.id, startAt: 0) } label: { Label("tv.restart", systemImage: "arrow.counterclockwise") }
                }
                Button { Task { await openShow() } } label: { Label("tv.episode.open_show", systemImage: "tv") }
                WatchedButton(watched: item.userData?.played == true) { Task { await toggleWatched() } }
            }
            .focusSection()
        }
        .padding(.horizontal, TVLayout.edge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerRelativeFrame(.vertical, alignment: .bottomLeading) { height, _ in height - 110 }
    }

    private var playTitle: String {
        item.resumeSeconds > 0 ? L10n.string("tv.resume_at", TimeText.position(item.resumeSeconds)) : L10n.string("tv.play")
    }

    private func load() async {
        guard let jellyfin = context?.jellyfin else { return }
        if let fresh = try? await jellyfin.item(item.id) { item = fresh }
        guard let series = item.seriesId, let all = try? await jellyfin.episodes(series, seasonID: item.seasonId) else { return }
        season = all.filter { $0.mediaSources?.isEmpty == false }
    }

    private func openShow() async {
        guard let jellyfin = context?.jellyfin, let series = item.seriesId else { return }
        do { openRoute(TVRoute(try await jellyfin.item(series))) } catch { failure = L10n.string("m.connect.unreachable") }
    }

    private func toggleWatched() async {
        guard let jellyfin = context?.jellyfin else { return }
        do {
            try await jellyfin.setPlayed(item.userData?.played != true, itemID: item.id)
            await load()
        } catch { failure = L10n.string("m.connect.unreachable") }
    }
}
