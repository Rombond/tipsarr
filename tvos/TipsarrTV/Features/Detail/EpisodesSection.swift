import SwiftUI

/// Season picker and all the episodes of a season. Only those Jellyfin has can be played; the others open their summary.
struct EpisodesSection: View {
    let model: MediaScreenModel
    let context: TVContext
    /// The episode the Play button above plays: seasons and episodes start on it.
    var target: JFItem?
    var open: (JFItem) -> Void

    @Environment(PlaybackCenter.self) private var playback
    @State private var picked: Int?
    @FocusState private var focusedSeason: Int?
    /// The episode last reached in the row: its description shows above.
    @State private var shown: String?
    @State private var loading = false
    @State private var reading: EpisodeInfo?

    private struct Season: Identifiable {
        var number: Int
        var name: String
        var episodes: [JFItem]
        var info: SeasonInfo?
        var id: Int { number }
    }

    private struct Episode: Identifiable {
        var number: Int
        var file: JFItem?
        var info: EpisodeInfo?
        var id: String { file?.id ?? "announced-\(number)" }
    }

    /// The files and the server's list, by episode number.
    private func episodes(_ season: Season) -> [Episode] {
        let listed = model.announced[season.number]?.episodes ?? []
        let info = Dictionary(listed.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        let files = season.episodes.map { file in Episode(number: file.indexNumber ?? 0, file: file, info: file.indexNumber.flatMap { info[$0] }) }
        let owned = Set(files.map(\.number))
        let others = listed.filter { !owned.contains($0.number) }.map { Episode(number: $0.number, info: $0) }
        return (files + others).sorted { $0.number < $1.number }
    }

    /// The library's seasons and Tipsarr's, by number; specials last.
    private var seasons: [Season] {
        let files = Dictionary(grouping: model.episodes) { $0.parentIndexNumber ?? 0 }
        let announced = Dictionary(model.regularSeasons.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(files.keys).union(announced.keys)
            .sorted { ($0 == 0 ? Int.max : $0) < ($1 == 0 ? Int.max : $1) }
            .map { number in
                Season(number: number,
                       // Tipsarr's name is in the person's language, Jellyfin's in the server's.
                       name: announced[number]?.name ?? model.seasonNames[number] ?? L10n.string("tv.season", number),
                       episodes: (files[number] ?? []).sorted { ($0.indexNumber ?? 0) < ($1.indexNumber ?? 0) },
                       info: announced[number])
            }
    }

    var body: some View {
        let seasons = seasons
        let current = seasons.first { $0.number == picked }
            ?? seasons.first { $0.number == target?.parentIndexNumber }
            ?? seasons.first { !$0.episodes.isEmpty }
            ?? seasons.first
        VStack(alignment: .leading, spacing: 16) {
            Text("tv.episodes").font(.title3.weight(.semibold)).padding(.horizontal, TVLayout.edge)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(seasons) { season in
                            seasonButton(season, selected: season.number == current?.number).focused($focusedSeason, equals: season.number)
                        }
                    }
                    .padding(.horizontal, TVLayout.edge)
                    .padding(.vertical, 16)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                // The list grows when Tipsarr's seasons join Jellyfin's.
                .task(id: [current?.number, seasons.count]) {
                    guard let number = current?.number, focusedSeason == nil else { return }
                    proxy.scrollTo(number, anchor: .center)
                    try? await Task.sleep(for: .milliseconds(100))
                    if !Task.isCancelled, focusedSeason == nil { proxy.scrollTo(number, anchor: .center) }
                }
            }
            .focusSection()
            .defaultFocus($focusedSeason, current?.number, priority: .userInitiated)
            if let current { content(current) }
        }
        .task(id: current?.number) {
            guard let current else { return }
            loading = true
            await model.loadSeason(current.number, context)
            if !Task.isCancelled { loading = false }
        }
        .onChange(of: target?.id) {
            picked = nil
            shown = nil
        }
        .fullScreenCover(item: $reading) { episode in
            FullTextScreen(title: "\(episode.number). \(episode.name)", text: episode.overview ?? "")
        }
    }

    private func seasonButton(_ season: Season, selected: Bool) -> some View {
        Button { picked = season.number } label: {
            HStack(spacing: 10) {
                if season.episodes.isEmpty { Image(systemName: "circle.dashed") }
                Text(verbatim: season.name)
            }
            .font(.callout.weight(selected ? .bold : .regular))
            .underline(selected)
            .foregroundStyle(season.episodes.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        }
        .accessibilityLabel(Text(verbatim: season.episodes.isEmpty ? "\(season.name), \(L10n.string("tv.detail.season_missing"))" : season.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func content(_ season: Season) -> some View {
        let episodes = episodes(season)
        return VStack(alignment: .leading, spacing: 8) {
            summary(season, count: max(season.info?.episodeCount ?? 0, episodes.count))
            if episodes.isEmpty {
                Text(loading ? "seasons.loading" : "seasons.no_episodes")
                    .foregroundStyle(Tokens.palette.mutedFg)
                    .padding(.horizontal, TVLayout.edge)
                    .frame(height: 200, alignment: .topLeading)
            } else {
                if let episode = episodes.first(where: { $0.id == shown }) ?? episodes.first(where: { $0.id == target?.id }) ?? episodes.first {
                    details(episode)
                }
                Rail(title: nil, items: episodes, start: target?.id, onFocus: { shown = $0.id }) { episode in
                    tile(episode, partial: !season.episodes.isEmpty).contextMenu {
                        if let file = episode.file {
                            Button { playback.play(file.id) } label: { Label("tv.play", systemImage: "play") }
                        }
                    }
                }
                .id(season.number)
            }
            if model.announced[season.number]?.fromTVDB == true {
                Text("seasons.tvdb_credit").font(.caption2).foregroundStyle(Tokens.palette.mutedFg).padding(.horizontal, TVLayout.edge)
            }
        }
        .font(.callout)
        .focusSection()
    }

    /// Same height whatever the episode: the row below must not move.
    private func details(_ episode: Episode) -> some View {
        let name = episode.file?.name ?? episode.info?.name ?? ""
        let source = episode.file?.mediaSources?.first
        let overview = [episode.info?.overview, episode.file?.overview].compactMap { $0 }.first { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "\(episode.number). \(name)").font(.headline).lineLimit(1)
            Text(verbatim: overview ?? L10n.string("tv.detail.no_overview"))
                .foregroundStyle(overview == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(3, reservesSpace: true)
                .frame(maxWidth: 1300, alignment: .leading)
            Text(verbatim: source.map { source in [source.fileName ?? source.name, FileFacts.text(source)].compactMap { $0 }.joined(separator: "\n") } ?? "")
                .font(.caption).foregroundStyle(Tokens.palette.mutedFg)
                .lineLimit(2, reservesSpace: true).truncationMode(.middle)
        }
        .padding(.horizontal, TVLayout.edge)
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
    }

    /// Number of episodes, year, and what of it is in the library or on its way.
    private func summary(_ season: Season, count: Int) -> some View {
        let badges = season.info?.badges ?? []
        let year = season.info?.airDate.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil }
        let owned = season.episodes.count
        let library: String? = owned == 0 ? L10n.string("tv.detail.season_missing")
            : owned < count ? L10n.string("tv.detail.season_partial", owned, count) : nil
        let facts = [count > 0 ? Plural.text("seasons.episodes", count: count) : nil, year, library].compactMap { $0 }
        return HStack(spacing: 24) {
            Text(verbatim: facts.joined(separator: " · ")).foregroundStyle(Tokens.palette.mutedFg)
            ForEach(badges.filter { $0 != .available && $0 != .partial }, id: \.self) { mark($0) }
            if badges.isEmpty, model.coveredSeasons.contains(season.number) { mark(.requested) }
        }
        .padding(.horizontal, TVLayout.edge)
    }

    private func mark(_ state: RequestState) -> some View {
        Label { Text(state.title) } icon: { Image(systemName: state.symbol) }.foregroundStyle(state.color)
    }

    @ViewBuilder private func tile(_ episode: Episode, partial: Bool) -> some View {
        let title = "\(episode.number). \(episode.file?.name ?? episode.info?.name ?? "")"
        if let file = episode.file {
            LandscapeTile(title: title, subtitle: subtitle(file), progress: file.progress, watched: file.userData?.played == true,
                          action: { open(file) }) {
                if let url = context.jellyfin.imageURL(file, .primary, maxWidth: 840) {
                    JellyfinImage(url: url) { PosterPlaceholder(title: title) }
                } else {
                    RemoteImage(path: episode.info?.stillPath, size: .w500) { PosterPlaceholder(title: title) }
                }
            }
        } else if let info = episode.info {
            LandscapeTile(title: title, subtitle: subtitle(info), action: { if info.overview != nil { reading = info } }) {
                RemoteImage(path: info.stillPath, size: .w500) { PosterPlaceholder(title: L10n.string("seasons.no_preview")) }
                    // Next to playable episodes, the missing ones step back.
                    .opacity(partial ? 0.4 : 1)
                    .overlay(alignment: .topTrailing) {
                        if info.state == "monitored" {
                            Image(systemName: RequestState.approved.symbol).foregroundStyle(RequestState.approved.color).padding(16)
                        }
                    }
            }
        }
    }

    private func subtitle(_ info: EpisodeInfo) -> String? {
        let parts = [info.airDate.flatMap(TimeText.date), info.runtimeMinutes.flatMap { $0 > 0 ? TimeText.runtime(Double($0 * 60)) : nil }]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private func subtitle(_ episode: JFItem) -> String? {
        guard let total = episode.runtimeSeconds, total >= 60 else { return nil }
        if episode.progress != nil {
            return L10n.string("tv.minutes_left", max(1, Int(((total - episode.resumeSeconds) / 60).rounded())))
        }
        return TimeText.runtime(total)
    }
}
