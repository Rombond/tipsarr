import SwiftUI

/// Season picker and the episodes Jellyfin has; seasons it does not have say so.
struct EpisodesSection: View {
    let model: MediaScreenModel
    let context: TVContext

    @Environment(PlaybackCenter.self) private var playback
    @State private var picked: Int?

    private struct Season: Identifiable {
        var number: Int
        var name: String
        var episodes: [JFItem]
        var info: SeasonInfo?
        var id: Int { number }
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
            ?? seasons.first { $0.number == model.upNext?.parentIndexNumber }
            ?? seasons.first { !$0.episodes.isEmpty }
            ?? seasons.first
        VStack(alignment: .leading, spacing: 16) {
            Text("tv.episodes").font(.title3.weight(.semibold)).padding(.horizontal, TVLayout.edge)
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    ForEach(seasons) { season in seasonButton(season, selected: season.number == current?.number) }
                }
                .padding(.horizontal, TVLayout.edge)
                .padding(.vertical, 16)
            }
            .scrollClipDisabled()
            .focusSection()
            if let current { content(current) }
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

    @ViewBuilder private func content(_ season: Season) -> some View {
        if season.episodes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    Text("tv.detail.season_missing")
                    ForEach(season.info?.badges ?? [], id: \.self) { state in
                        Label { Text(state.title) } icon: { Image(systemName: state.symbol) }.foregroundStyle(state.color)
                    }
                    if season.info?.badges.isEmpty != false, model.coveredSeasons.contains(season.number) {
                        Label { Text(RequestState.requested.title) } icon: { Image(systemName: RequestState.requested.symbol) }
                            .foregroundStyle(RequestState.requested.color)
                    }
                }
                if let count = season.info?.episodeCount, count > 0 {
                    Text(verbatim: Plural.text("seasons.episodes", count: count)).foregroundStyle(Tokens.palette.mutedFg)
                }
            }
            .font(.callout)
            .padding(.horizontal, TVLayout.edge)
            .frame(height: 200, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: TVLayout.railSpacing) {
                        ForEach(season.episodes) { episode in tile(episode) }
                    }
                    .padding(.horizontal, TVLayout.edge)
                    .padding(.vertical, 24)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                if let total = season.info?.episodeCount, season.episodes.count < total {
                    Text(verbatim: L10n.string("tv.detail.season_partial", season.episodes.count, total))
                        .font(.callout)
                        .foregroundStyle(Tokens.palette.mutedFg)
                        .padding(.horizontal, TVLayout.edge)
                }
            }
            .focusSection()
            .id(season.number)
        }
    }

    private func tile(_ episode: JFItem) -> some View {
        LandscapeTile(title: [episode.indexNumber.map { "\($0)." }, episode.name].compactMap { $0 }.joined(separator: " "),
                      subtitle: subtitle(episode), progress: episode.progress, watched: episode.userData?.played == true,
                      action: { playback.play(episode.id) }) {
            JellyfinImage(url: context.jellyfin.imageURL(episode, .primary, maxWidth: 840)) {
                PosterPlaceholder(title: episode.episodeCode ?? episode.name)
            }
        }
    }

    private func subtitle(_ episode: JFItem) -> String? {
        guard let total = episode.runtimeSeconds, total >= 60 else { return nil }
        if episode.progress != nil {
            return L10n.string("tv.minutes_left", max(1, Int(((total - episode.resumeSeconds) / 60).rounded())))
        }
        return TimeText.runtime(total)
    }
}
