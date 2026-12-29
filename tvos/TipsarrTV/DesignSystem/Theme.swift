import SwiftUI

/// Sizes for a screen seen from the sofa. Colours come from `Tokens`.
enum TVLayout {
    static let edge: CGFloat = 80
    static let railSpacing: CGFloat = 40
    static let sectionSpacing: CGFloat = 56
    static let posterWidth: CGFloat = 240
    static let landscapeWidth: CGFloat = 420
}

/// Loads an image from an absolute address (Jellyfin). `RemoteImage` does the same for Tipsarr paths.
struct JellyfinImage<Placeholder: View>: View {
    let url: URL?
    @ViewBuilder var placeholder: Placeholder
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } else { placeholder }
            }
            .clipped()
            .animation(.easeOut(duration: Tokens.Motion.normal), value: image)
            .task(id: url) {
                guard let url else { return image = nil }
                // Jellyfin serves images without a session: no token is sent.
                image = try? await ImageLoader.shared.image(url: url, token: "")
            }
    }
}

struct PosterPlaceholder: View {
    var title: String
    var body: some View {
        Tokens.palette.card.overlay {
            Text(verbatim: title).font(.caption).foregroundStyle(Tokens.palette.mutedFg)
                .multilineTextAlignment(.center).padding()
        }
    }
}

/// A 2:3 poster with its title, focusable. The artwork is the caller's (`RemoteImage` or `JellyfinImage`).
struct PosterTile<Artwork: View>: View {
    var title: String
    var subtitle: String?
    var state: RequestState?
    var progress: Double?
    var unwatched = false
    var width: CGFloat = TVLayout.posterWidth
    var action: () -> Void
    @ViewBuilder var artwork: Artwork

    var body: some View {
        Button(action: action) {
            artwork
                .frame(width: width, height: width * Tokens.Size.posterRatio)
                .overlay(alignment: .topTrailing) { TileBadge(state: state, watched: false) }
                .overlay(alignment: .topTrailing) { if unwatched { UnwatchedBand() } }
                .overlay(alignment: .bottom) { TileProgress(value: progress) }
                // Keeps the corners round once the focus effect lifts the artwork.
                .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                .hoverEffect(.highlight)
            TileCaption(title: title, subtitle: subtitle, width: width)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: [title, subtitle, state?.title.resolved, unwatched ? L10n.string("m.library.unwatched") : nil].compactMap { $0 }.joined(separator: ", ")))
    }
}

/// A 16:9 tile (continue watching, episodes).
struct LandscapeTile<Artwork: View>: View {
    var title: String
    var subtitle: String?
    var progress: Double?
    var watched = false
    var width: CGFloat = TVLayout.landscapeWidth
    var action: () -> Void
    @ViewBuilder var artwork: Artwork

    var body: some View {
        Button(action: action) {
            artwork
                .frame(width: width, height: width * 9 / 16)
                .overlay(alignment: .topTrailing) { TileBadge(state: nil, watched: watched) }
                .overlay(alignment: .bottom) { TileProgress(value: progress) }
                // Keeps the corners round once the focus effect lifts the artwork.
                .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                .hoverEffect(.highlight)
            TileCaption(title: title, subtitle: subtitle, width: width)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: [title, subtitle].compactMap { $0 }.joined(separator: ", ")))
    }
}

private struct TileCaption: View {
    var title: String
    var subtitle: String?
    var width: CGFloat
    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: title).font(.callout).lineLimit(1)
            if let subtitle { Text(verbatim: subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(width: width)
    }
}

private struct TileBadge: View {
    var state: RequestState?
    var watched: Bool
    var body: some View {
        if let state {
            mark(state.solidSymbol, state.color)
        } else if watched {
            mark("checkmark", .black.opacity(0.6))
        }
    }
    private func mark(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
            .frame(width: 38, height: 38).background(color, in: .circle).padding(10)
    }
}

private struct TileProgress: View {
    var value: Double?
    var body: some View {
        if let value {
            Capsule().fill(.white.opacity(0.3)).frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * value) }
                }
                .padding(.horizontal, 14).padding(.bottom, 14)
                .background(alignment: .bottom) { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 60) }
        }
    }
}

/// A titled horizontal row. It starts on its first tile and, coming back to it, on the one left last:
/// left to the system, moving between rows lands in the middle of the screen.
struct Rail<Item: Identifiable, Tile: View>: View {
    var title: LText?
    var items: [Item]
    /// Where the row starts instead of its first tile.
    var start: Item.ID?
    var onFocus: (Item) -> Void = { _ in }
    @ViewBuilder var tile: (Item) -> Tile

    @FocusState private var focused: Item.ID?
    @State private var last: Item.ID?

    private var entry: Item.ID? {
        for id in [last, start].compactMap({ $0 }) where items.contains(where: { $0.id == id }) { return id }
        return items.first?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let title {
                Text(title).font(.title3.weight(.semibold)).padding(.horizontal, TVLayout.edge).accessibilityAddTraits(.isHeader)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: TVLayout.railSpacing) {
                    ForEach(items) { item in tile(item).focused($focused, equals: item.id) }
                }
                .padding(.horizontal, TVLayout.edge)
                // Room for the focused tile to grow.
                .padding(.vertical, 24)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .focusSection()
        .defaultFocus($focused, entry, priority: .userInitiated)
        .onChange(of: focused) { _, id in
            guard let id else { return }
            last = id
            if let item = items.first(where: { $0.id == id }) { onFocus(item) }
        }
    }
}

/// A thin diagonal band in the corner: not watched yet.
private struct UnwatchedBand: View {
    var body: some View {
        Rectangle().fill(Tokens.Status.requested)
            .frame(width: 130, height: 16)
            .rotationEffect(.degrees(45))
            .offset(x: 40, y: 22)
            .shadow(color: .black.opacity(0.4), radius: 3)
            .accessibilityHidden(true)
    }
}

/// "4K", "Dolby Vision"...
struct FormatBadges: View {
    var badges: [String]
    var body: some View {
        HStack(spacing: 12) {
            ForEach(badges, id: \.self) { badge in
                Text(verbatim: badge).font(.caption2.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.5), lineWidth: 1.5) }
            }
        }
    }
}

/// Full-screen artwork behind a screen, darkened where text sits.
struct Backdrop<Artwork: View>: View {
    @ViewBuilder var artwork: Artwork
    var body: some View {
        artwork
            .overlay { LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing) }
            .overlay { LinearGradient(colors: [.clear, Tokens.palette.bg], startPoint: .center, endPoint: .bottom) }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// Error or empty screen with an optional retry.
struct MessageView: View {
    var symbol: String
    var title: LText
    var message: LText?
    var retry: (() -> Void)?
    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: symbol).font(.system(size: 72)).foregroundStyle(Tokens.palette.mutedFg)
            Text(title).font(.title3.weight(.semibold))
            if let message { Text(message).foregroundStyle(Tokens.palette.mutedFg).multilineTextAlignment(.center) }
            if let retry { Button(action: retry) { Text("common.retry") } }
        }
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
