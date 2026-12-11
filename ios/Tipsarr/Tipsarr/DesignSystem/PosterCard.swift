import SwiftUI

/// Poster with title, year and request state. The image is loaded with the
/// active account's token (see `RemoteImage`).
struct PosterCard: View {
    let title: String
    var subtitle: String?
    var posterPath: String?
    var posterSize: TMDBSize = .w342
    /// Poster served by the Tipsarr server itself (library titles come from Jellyfin); wins over `posterPath`.
    var serverPosterPath: String?
    var watched = false
    /// Movie or show: a small label on the poster's top-left corner.
    var kind: MediaType?
    var rating: RatingInput?
    var state: RequestState?
    /// Chart position, drawn on the poster's bottom-left corner.
    var rank: Int?
    /// Flagged adult on TMDB: an "18+" label next to the kind.
    var adult = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            poster
                .aspectRatio(1 / Tokens.Size.posterRatio, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if let state {
                        StatusBadge(state: state, compact: true, solid: true).padding(Tokens.Spacing.sm)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let rank {
                        Text(verbatim: String(rank))
                            .font(.headline.weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, Tokens.Spacing.sm)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.6), in: .capsule)
                            .padding(Tokens.Spacing.sm)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    // Bottom right: the top corners already hold the kind and the request state.
                    if adult {
                        Text("search.adult_badge")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, Tokens.Spacing.sm)
                            .padding(.vertical, 2)
                            .background(Tokens.palette.destructive.opacity(0.85), in: .capsule)
                            .padding(Tokens.Spacing.sm)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: Tokens.Spacing.xs) {
                        if let kind {
                            Text(choose(kind == .tv, "m.poster.tv", "m.poster.movie"))
                                .font(.system(size: 10, weight: .semibold))
                                .textCase(.uppercase)
                                .foregroundStyle(.white)
                                .padding(.horizontal, Tokens.Spacing.sm)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.7), in: .capsule)
                                .accessibilityHidden(true)
                        }
                        if watched {
                            Image(systemName: "eye.fill")
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .padding(Tokens.Spacing.xs + 2)
                                .background(.black.opacity(0.55), in: .circle)
                        }
                    }
                    .padding(Tokens.Spacing.sm)
                }
                .clipShape(.rect(cornerRadius: Tokens.Radius.md))
            VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(Tokens.palette.fg)
            if subtitle != nil || rating != nil {
                HStack(spacing: Tokens.Spacing.xs) {
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(Tokens.palette.mutedFg)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let rating { RatingLabel(input: rating) }
                }
            }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(.hoverEffect, .rect(cornerRadius: Tokens.Radius.md))
        .hoverEffect(.lift)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    init(title: String, subtitle: String? = nil, posterPath: String? = nil, posterSize: TMDBSize = .w342,
         serverPosterPath: String? = nil, watched: Bool = false, kind: MediaType? = nil, rating: RatingInput? = nil, state: RequestState? = nil, rank: Int? = nil, adult: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.posterPath = posterPath
        self.posterSize = posterSize
        self.serverPosterPath = serverPosterPath
        self.watched = watched
        self.kind = kind
        self.rating = rating
        self.state = state
        self.rank = rank
        self.adult = adult
    }

    /// Standard card for a list item: year, score and request state.
    init(item: MediaItem, posterSize: TMDBSize = .w342) {
        self.init(title: item.title, subtitle: item.releaseYear, posterPath: item.posterPath, posterSize: posterSize,
                  kind: item.type, rating: RatingInput(type: item.type, tmdbId: item.tmdbId, tmdb: item.voteAverage), state: item.state, adult: item.adult)
    }

    private var poster: some View {
        Group {
            if let serverPosterPath {
                RemoteImage(serverPath: serverPosterPath) { placeholder }
            } else {
                RemoteImage(path: posterPath, size: posterSize) { placeholder }
            }
        }
        .background(Tokens.palette.muted)
    }

    private var placeholder: some View {
        ZStack {
            Tokens.palette.muted
            Image(systemName: "film")
                .font(.title2)
                .foregroundStyle(Tokens.palette.mutedFg)
        }
    }

    private var accessibilityText: Text {
        var text = Text(verbatim: title)
        if let kind { text = text + Text(verbatim: ", ") + Text(choose(kind == .tv, "type.tv", "type.movie")) }
        if let subtitle { text = text + Text(verbatim: ", \(subtitle)") }
        if adult { text = text + Text(verbatim: ", ") + Text("search.adult_badge") }
        if let state { text = text + Text(verbatim: ", ") + Text(state.title) }
        return text
    }
}

#Preview {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.Spacing.md), count: 3), spacing: Tokens.Spacing.lg) {
        PosterCard(title: "Blade Runner 2049", subtitle: "2017", state: .available)
        PosterCard(title: "Severance", subtitle: "2022", state: .requested)
        PosterCard(title: "A very long title that gets truncated", subtitle: "1999")
    }
    .padding()
}
