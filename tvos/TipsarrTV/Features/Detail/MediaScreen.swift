import SwiftUI

/// One title, in the library or not. Play only shows for what Jellyfin really has.
struct MediaScreen: View {
    @State private var model: MediaScreenModel
    @Environment(\.tvContext) private var context
    @Environment(PlaybackCenter.self) private var playback

    init(route: MediaRoute) { _model = State(initialValue: MediaScreenModel(route: route)) }
    init(item: JFItem) { _model = State(initialValue: MediaScreenModel(item: item)) }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                // Holds the focus: without any, Menu leaves the app instead of going back.
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).focusable()
            case .failed(let error):
                MessageView(symbol: "exclamationmark.triangle", title: .verbatim(error.localizedMessage)) {
                    Task { await reload() }
                }
            case .loaded:
                if let context { MediaContent(model: model, context: context) }
            }
        }
        .background(Tokens.palette.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        // Runs again on the way back from a pushed screen, without a spinner.
        .task { await reload() }
        .task(id: model.isTracking) {
            guard model.isTracking, let context else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { return }
                await model.refreshRequest(context)
            }
        }
        .onChange(of: playback.finishedCount) {
            guard let context else { return }
            Task {
                // Jellyfin records the position just after the player closes.
                try? await Task.sleep(for: .seconds(1))
                await model.playbackEnded(context)
            }
        }
    }

    private func reload() async {
        if let context { await model.load(context) }
    }
}

private struct MediaContent: View {
    let model: MediaScreenModel
    let context: TVContext

    @Environment(PlaybackCenter.self) private var playback
    @Environment(\.openRoute) private var openRoute
    @State private var choosingVersion = false
    @FocusState private var focus: HeroFocus?
    @State private var scrolled = false
    @State private var focusPlaced = false
    @State private var requesting = false
    @State private var message: String?
    @State private var failure: String?

    private enum HeroFocus: Hashable { case overview, play, restart, request, state, version, trailer, watchlist, watched, retry }

    private var detail: MediaDetail? { model.detail }
    private var item: JFItem? { model.item }
    private var title: String { detail?.title ?? item?.name ?? model.route?.title ?? "" }
    private var isShow: Bool { detail.map { $0.type == .tv } ?? item?.isSeries ?? false }
    /// What the Play button plays: the movie, or the chosen or next episode of the show.
    private var playable: JFItem? { isShow ? model.target : model.version?.item ?? item }
    private var overview: String? { model.pickedEpisode?.overview.flatMap { $0.isEmpty ? nil : $0 } ?? detail?.overview ?? item?.overview }

    var body: some View {
        ZStack {
            Backdrop { artwork }
            Tokens.palette.bg.opacity(scrolled ? 0.75 : 0).ignoresSafeArea()
                .animation(.easeInOut(duration: Tokens.Motion.slow), value: scrolled)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: TVLayout.sectionSpacing) {
                        hero.id("hero")
                        sections
                    }
                    .padding(.bottom, TVLayout.edge)
                }
                .scrollClipDisabled()
                .ignoresSafeArea()
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 120 } action: { _, now in scrolled = now }
                // Back on the buttons, the whole first page shows again, title included.
                .onChange(of: focus) { _, now in
                    if now != nil { withAnimation { proxy.scrollTo("hero", anchor: .top) } }
                }
            }
        }
        .defaultFocus($focus, firstButton, priority: .userInitiated)
        // The content replaces a spinner after the screen is already there: the default alone is not applied.
        .task {
            // Only once: on the way back from a pushed screen the focus stays where it was.
            if !focusPlaced { focus = firstButton }
            focusPlaced = true
        }
        .overlay(alignment: .topTrailing) { toast }
        // The remote control starts a video: nothing may stay in front of the player.
        .onChange(of: playback.request) { _, request in
            guard request != nil else { return }
            requesting = false
            choosingVersion = false
        }
        .fullScreenCover(isPresented: $choosingVersion) {
            VersionScreen(title: model.pickedEpisode?.name ?? title, versions: model.versions, current: model.version) { version in
                model.pick(version)
                choosingVersion = false
            }
        }
        .fullScreenCover(isPresented: $requesting) {
            RequestPanel(model: model, context: context) { record in
                requesting = false
                announce(record)
            }
        }
        .alert(Text(verbatim: failure ?? ""), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("common.dismiss", role: .cancel) {}
        }
    }

    @ViewBuilder private var artwork: some View {
        if let item, let url = context.jellyfin.imageURL(item, .backdrop, maxWidth: 1920) {
            JellyfinImage(url: url) { Color.clear }
        } else {
            RemoteImage(path: detail?.backdropPath, size: .w1280) { Color.clear }
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(verbatim: title)
                .font(.system(size: 76, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: 1300, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            facts
            if let episode = model.pickedEpisode {
                Text(verbatim: [episode.episodeCode, episode.name, episode.runtimeSeconds.map(TimeText.runtime)].compactMap { $0 }.joined(separator: " · "))
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
            }
            if let source = model.version?.source {
                let badges = source.badges + [source.bitrateText].compactMap { $0 }
                if !badges.isEmpty { FormatBadges(badges: badges) }
            }
            if let overview, !overview.isEmpty {
                ExpandableText(title: model.pickedEpisode?.name ?? title, text: overview, lines: 3)
                    .focused($focus, equals: .overview)
            }
            if let note {
                Text(verbatim: note).font(.callout).foregroundStyle(Tokens.palette.mutedFg)
            }
            buttons
        }
        .padding(.horizontal, TVLayout.edge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerRelativeFrame(.vertical, alignment: .bottomLeading) { height, _ in height - 110 }
        .overlay(alignment: .topTrailing) { scoreStrip }
    }

    private var facts: some View {
        HStack(spacing: 32) {
            if !factsText.isEmpty { Text(verbatim: factsText) }
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.white.opacity(0.85))
    }

    private var scoreStrip: some View {
        HStack(spacing: 32) {
            ForEach(scores, id: \.source) { score in
                HStack(spacing: 10) {
                    ProviderMark(source: score.source, value: score.value, height: 24)
                    Text(verbatim: score.text)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout.weight(.semibold))
        .padding(.horizontal, 32)
        .padding(.vertical, 18)
        // One plate behind them all: the picture can be any colour.
        .background(.black.opacity(0.65), in: .capsule)
        .opacity(scores.isEmpty ? 0 : 1)
        .padding(.top, 56)
        .padding(.trailing, TVLayout.edge)
    }

    private var factsText: String {
        var parts: [String] = []
        if let year = detail?.year ?? item?.productionYear.map(String.init) { parts.append(year) }
        if isShow {
            let count = model.regularSeasons.isEmpty ? Set(model.episodes.compactMap(\.parentIndexNumber).filter { $0 > 0 }).count : model.regularSeasons.count
            if count > 0 { parts.append(Plural.text("m.detail.seasons_count", count: count)) }
            if let item, case .started(let share) = item.watchMark { parts.append(L10n.string("tv.watched_share", WatchMark.percent(share))) }
        } else if let seconds = item?.runtimeSeconds ?? detail?.runtimeMinutes.map({ Double($0 * 60) }), seconds >= 60 {
            parts.append(TimeText.runtime(seconds))
        }
        // The same genre can come twice (movie and show names merged by the server).
        var seen = Set<String>()
        let genres = (detail?.genres ?? item?.genres ?? []).filter { seen.insert($0).inserted }
        if !genres.isEmpty { parts.append(genres.prefix(3).joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private struct Score {
        var source: RatingSource
        var value: Double
        var text: String
    }

    private var scores: [Score] {
        var all: [(RatingSource, Double?)] = [(.tmdb, model.ratings.tmdb), (.imdb, model.ratings.imdb),
                                              (.rottenTomatoes, model.ratings.rottenTomatoes), (.metacritic, model.ratings.metacritic)]
        if detail == nil { all = [(.tmdb, item?.communityRating)] }
        return all.compactMap { source, value in
            guard let value, let text = RatingProvider.format(value, as: source) else { return nil }
            return Score(source: source, value: value, text: text)
        }
    }

    /// One line under the overview when something needs saying.
    private var note: String? {
        if model.jellyfinFailed { return L10n.string("tv.detail.jellyfin_failed") }
        switch model.openRequest {
        case .declined: return model.request?.declineReason.map { L10n.string("req.reason", $0) } ?? L10n.string("m.detail.declined")
        case .failed: return L10n.string("req.failed_generic")
        default: return nil
        }
    }

    // MARK: Buttons

    private var firstButton: HeroFocus {
        if playable != nil { .play }
        else if model.jellyfinFailed { .retry }
        else if model.canRequest(context.profile) || model.openRequest == .declined { .request }
        else if case .state(_, true) = model.openRequest { .state }
        else if model.openRequest == .failed { .state }
        else { .watchlist }
    }

    private var buttons: some View {
        HStack(spacing: 28) {
            if let playable { playButtons(playable) }
            if playable != nil, model.versions.count > 1, let version = model.version { versionMenu(version) }
            if model.jellyfinFailed {
                Button { Task { await model.loadLibrary(context) } } label: { Label("common.retry", systemImage: "arrow.clockwise") }
                    .focused($focus, equals: .retry)
            }
            requestButtons
            if let key = detail?.trailerKey, !key.isEmpty {
                Button { Task { await playTrailer(key) } } label: {
                    Label("actions.trailer", systemImage: "movieclapper")
                }
                    .focused($focus, equals: .trailer)
            }
            if detail != nil {
                iconButton(model.flags.watchlisted ? "bookmark.fill" : "bookmark",
                           label: choose(model.flags.watchlisted, "actions.on_watchlist", "actions.watchlist")) {
                    run { try await model.toggleWatchlist(context) }
                }
                .focused($focus, equals: .watchlist)
            }
            if item != nil {
                WatchedButton(watched: model.watched) { run { try await model.toggleWatched(context) } }
                .focused($focus, equals: .watched)
            }
        }
        // As wide as the screen: up from any season or tile below finds the buttons.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        // Coming down from the overview lands on the main button, not on whatever is nearest.
        .defaultFocus($focus, firstButton, priority: .userInitiated)
    }

    @ViewBuilder private func playButtons(_ playable: JFItem) -> some View {
        let resume = playable.resumeSeconds > 0 ? playable.resumeSeconds : nil
        Button { playback.play(playable.id, startAt: resume, sourceID: model.version?.id) } label: {
            Label { Text(verbatim: playTitle(playable, resume: resume)) } icon: { Image(systemName: "play.fill") }
        }
        .focused($focus, equals: .play)
        if resume != nil {
            iconButton("arrow.counterclockwise", label: "tv.restart") { playback.play(playable.id, startAt: 0, sourceID: model.version?.id) }
                .focused($focus, equals: .restart)
        }
    }

    private func versionMenu(_ current: TitleVersion) -> some View {
        Button { choosingVersion = true } label: {
            Label { Text(verbatim: current.source.shortTitle) } icon: { Image(systemName: "square.stack") }
        }
        .focused($focus, equals: .version)
        .accessibilityLabel(Text("tv.version"))
        .accessibilityValue(Text(verbatim: current.source.formatTitle))
    }

    private func playTitle(_ playable: JFItem, resume: Double?) -> String {
        if isShow, let code = playable.episodeCode {
            return L10n.string(resume == nil ? "tv.play_episode" : "tv.resume_episode", code)
        }
        return resume.map { L10n.string("tv.resume_at", TimeText.position($0)) } ?? L10n.string("tv.play")
    }

    @ViewBuilder private var requestButtons: some View {
        if model.canRequest(context.profile) {
            Button { requesting = true } label: {
                Label(model.openRequest == .declined ? "m.detail.request_again" : "media.request", systemImage: "plus")
            }
            .focused($focus, equals: .request)
        }
        switch model.openRequest {
        case .state(let state, let mine):
            if mine {
                requestLink(state)
            } else {
                // Same look as the others; without a request to open, it says why.
                Button { failure = L10n.string(state == .requested ? "tv.detail.requested_elsewhere" : "tv.detail.tracked") } label: {
                    stateLabel(state)
                }
                .focused($focus, equals: .state)
            }
        case .failed:
            requestLink(.failed)
        case .declined, .none:
            EmptyView()
        }
    }

    /// Opens the request: its progress, and cancelling or retrying it.
    private func requestLink(_ state: RequestState) -> some View {
        Button {
            if let request = model.request { openRoute(.request(request, linksToTitle: false)) }
        } label: {
            stateLabel(state)
        }
        .focused($focus, equals: .state)
    }

    private func stateLabel(_ state: RequestState) -> some View {
        Label {
            if state == .downloading, let percent = model.request?.progressPercent {
                Text(verbatim: L10n.string("req.stage.downloading_pct", percent))
            } else {
                Text(state.title)
            }
        } icon: {
            Image(systemName: state.symbol)
        }
    }

    private func iconButton(_ symbol: String, label: LText, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(minWidth: 40, minHeight: 34) }
            .accessibilityLabel(Text(label))
    }

    // MARK: Below the fold

    @ViewBuilder private var sections: some View {
        if isShow, item != nil || !model.regularSeasons.isEmpty {
            EpisodesSection(model: model, context: context, target: model.target) { episode in
                model.pick(episode)
                focus = .play
            }
        }
        if let detail, !detail.cast.isEmpty {
            Rail(title: "detail.cast", items: Array(detail.cast.prefix(20))) { member in
                PersonTile(name: member.name, detail: member.character, photoPath: member.profilePath) { openRoute(.person(PersonRoute(id: member.id, name: member.name))) }
            }
        }
        if let saga = model.saga, saga.parts.count > 1 {
            Rail(title: .verbatim(saga.name), items: saga.parts, start: model.route?.tmdbId) { part in
                PosterTile(title: part.item.title, subtitle: part.item.releaseYear,
                           state: part.isAvailable ? .available : part.isRequested ? .requested : nil) {
                    if part.item.tmdbId != model.route?.tmdbId { openRoute(.media(part.route)) }
                } artwork: {
                    RemoteImage(path: part.item.posterPath, size: .w500) { PosterPlaceholder(title: part.item.title) }
                }
            }
        }
        if let detail, !detail.recommendations.isEmpty {
            Rail(title: "detail.more_like", items: detail.recommendations) { other in
                PosterTile(title: other.title, subtitle: other.releaseYear, state: RequestMarks.shared.state(of: other),
                           action: { openRoute(.media(other.route)) }) {
                    RemoteImage(path: other.posterPath, size: .w500) { PosterPlaceholder(title: other.title) }
                }
            }
        }
        if !isShow, let source = model.version?.source { FileFacts(source: source) }
    }

    // MARK: Actions

    /// The trailer kept next to the movie in Jellyfin, else the YouTube app (tvOS has no browser).
    private func playTrailer(_ key: String) async {
        if let item, let local = try? await context.jellyfin.localTrailers(item.id).first { return playback.play(local.id) }
        await openYouTube(key)
    }

    private func openYouTube(_ key: String) async {
        if !(await Trailer.openYouTube(key)) {
            failure = L10n.string("tv.detail.no_youtube")
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch is CancellationError {
            } catch let error as JellyfinError {
                failure = L10n.string(error == .unreachable ? "tv.detail.jellyfin_failed" : "error.status_500")
            } catch {
                failure = APIError.from(error).localizedMessage
            }
        }
    }

    private func announce(_ record: RequestRecord) {
        let key = record.state == .requested ? "media.toast_requested" : record.dryRun ? "media.toast_approved_dry" : "media.toast_approved"
        message = L10n.string(key, title)
        focus = firstButton
    }

    private var toast: some View {
        Group {
            if let message {
                Label { Text(verbatim: message) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Tokens.Status.available) }
                    .font(.headline)
                    .padding(.horizontal, 36).padding(.vertical, 22)
                    .background(.regularMaterial, in: .capsule)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: message) {
                        AccessibilityNotification.Announcement(message).post()
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { self.message = nil }
                    }
            }
        }
        .animation(.easeInOut(duration: Tokens.Motion.slow), value: message)
    }
}
