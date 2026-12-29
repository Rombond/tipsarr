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
    var mark = WatchMark.none
    var width: CGFloat = TVLayout.posterWidth
    var action: () -> Void
    @ViewBuilder var artwork: Artwork

    var body: some View {
        Button(action: action) {
            artwork
                .frame(width: width, height: width * Tokens.Size.posterRatio)
                .overlay(alignment: .topTrailing) { TileBadge(state: state) }
                .overlay(alignment: .topTrailing) { WatchBand(mark: mark) }
                .overlay(alignment: .bottom) { TileProgress(value: progress) }
                // Keeps the corners round once the focus effect lifts the artwork.
                .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                .hoverEffect(.highlight)
            TileCaption(title: title, subtitle: subtitle, width: width)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: [title, subtitle, state?.title.resolved, mark.spoken].compactMap { $0 }.joined(separator: ", ")))
    }
}

/// A 16:9 tile (continue watching, episodes).
struct LandscapeTile<Artwork: View>: View {
    var title: String
    var subtitle: String?
    var progress: Double?
    var mark = WatchMark.none
    var width: CGFloat = TVLayout.landscapeWidth
    var action: () -> Void
    @ViewBuilder var artwork: Artwork

    var body: some View {
        Button(action: action) {
            artwork
                .frame(width: width, height: width * 9 / 16)
                .overlay(alignment: .topTrailing) { WatchBand(mark: mark) }
                .overlay(alignment: .bottom) { TileProgress(value: progress) }
                // Keeps the corners round once the focus effect lifts the artwork.
                .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                .hoverEffect(.highlight)
            TileCaption(title: title, subtitle: subtitle, width: width)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: [title, subtitle, mark.spoken].compactMap { $0 }.joined(separator: ", ")))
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
    var body: some View {
        if let state {
            Image(systemName: state.solidSymbol).font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                .frame(width: 38, height: 38).background(state.color, in: .circle).padding(10)
        }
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

/// A titled horizontal row. Up and down keep the column (`FocusColumn`).
struct Rail<Item: Identifiable, Tile: View>: View {
    var title: LText?
    var items: [Item]
    /// Where the row starts instead of its first tile.
    var start: Item.ID?
    var onFocus: (Item) -> Void = { _ in }
    @ViewBuilder var tile: (Item) -> Tile

    @FocusState private var focused: Item.ID?
    @State private var geometry = RowGeometry()
    @State private var visited = false

    private struct Place: Equatable {
        var start: Item.ID?
        var index: Int?
    }

    var body: some View {
        ScrollViewReader { proxy in
            row
                // Before anyone moves in the row, its start is on screen: a tile that is not cannot take the focus.
                .task(id: Place(start: start, index: items.firstIndex { $0.id == start })) {
                    guard let start, !visited, items.contains(where: { $0.id == start }) else { return }
                    proxy.scrollTo(start, anchor: .center)
                    // Again once the row is laid out.
                    try? await Task.sleep(for: .milliseconds(100))
                    if !Task.isCancelled, !visited { proxy.scrollTo(start, anchor: .center) }
                }
        }
        .onChange(of: start) { visited = false }
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let title {
                Text(title).font(.title3.weight(.semibold)).padding(.horizontal, TVLayout.edge).accessibilityAddTraits(.isHeader)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: TVLayout.railSpacing) {
                    ForEach(items) { item in tile(item).focused($focused, equals: item.id).reportsWidth(to: geometry) }
                }
                .reportsOrigin(to: geometry)
                .padding(.horizontal, TVLayout.edge)
                // Room for the focused tile to grow.
                .padding(.vertical, 24)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .columnFocus($focused, ids: items.map(\.id), start: start, spacing: TVLayout.railSpacing, geometry: geometry)
        .onChange(of: focused) { _, id in
            if id != nil { visited = true }
            if let id, let item = items.first(where: { $0.id == id }) { onFocus(item) }
        }
    }
}

/// A person: round photo that grows and gets a white ring with the focus. The system's own effect hardly shows on a circle.
struct PersonTile: View {
    var name: String
    var detail: String?
    var photoPath: String?
    var action: () -> Void

    var body: some View {
        RoundTile(name: name, detail: detail, action: action) {
            RemoteImage(path: photoPath, size: .w342) {
                Tokens.palette.card.overlay { Image(systemName: "person.fill").font(.system(size: 60)).foregroundStyle(Tokens.palette.mutedFg) }
            }
        }
    }
}

/// A round picture with a name under it: actors, profiles.
struct RoundTile<Picture: View>: View {
    var name: String
    var detail: String?
    var action: () -> Void
    @ViewBuilder var picture: Picture

    var body: some View {
        Button(action: action) { picture }
            .buttonStyle(RoundTileStyle(name: name, detail: detail))
            .accessibilityLabel(Text(verbatim: [name, detail].compactMap { $0 }.joined(separator: ", ")))
    }
}

private struct RoundTileStyle: ButtonStyle {
    var name: String
    var detail: String?

    func makeBody(configuration: Configuration) -> some View { Content(configuration: configuration, name: name, detail: detail) }

    private struct Content: View {
        let configuration: Configuration
        let name: String
        let detail: String?
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            VStack(spacing: 6) {
                configuration.label
                    .frame(width: 190, height: 190)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(.white, lineWidth: isFocused ? 7 : 0) }
                    .shadow(color: .black.opacity(isFocused ? 0.6 : 0), radius: 20, y: 12)
                    .scaleEffect(isFocused ? 1.18 : 1)
                    .scaleEffect(configuration.isPressed ? 0.95 : 1)
                    .padding(.bottom, 18)
                Text(verbatim: name).font(.callout.weight(isFocused ? .bold : .regular)).lineLimit(1)
                    .foregroundStyle(isFocused ? .primary : .secondary)
                if let detail, !detail.isEmpty { Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(width: 210)
            .animation(.easeOut(duration: Tokens.Motion.fast), value: isFocused)
        }
    }
}

/// A diagonal band in the corner: thin when not watched yet, with the percentage once started. Nothing when watched.
private struct WatchBand: View {
    var mark: WatchMark
    var body: some View {
        switch mark {
        case .none: EmptyView()
        case .unwatched: band(16, distance: 25)
        case .started(let share): band(34, distance: 36) {
            Text(verbatim: WatchMark.percent(share)).font(.system(size: 21, weight: .heavy)).foregroundStyle(.black).fixedSize()
        }
        }
    }

    /// `distance`: from the corner to the middle of the band, along each edge.
    private func band(_ thickness: CGFloat, distance: CGFloat, @ViewBuilder _ text: () -> some View = { EmptyView() }) -> some View {
        Rectangle().fill(Tokens.Status.requested)
            .frame(width: 200, height: thickness)
            .overlay(content: text)
            .rotationEffect(.degrees(45))
            .shadow(color: .black.opacity(0.4), radius: 3)
            .position(x: 200 - distance, y: distance)
            .frame(width: 200, height: 200)
            .accessibilityHidden(true)
    }
}

extension WatchMark {
    fileprivate var spoken: String? {
        switch self {
        case .none: nil
        case .unwatched: L10n.string("m.library.unwatched")
        case .started(let share): L10n.string("tv.watched_share", Self.percent(share))
        }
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
