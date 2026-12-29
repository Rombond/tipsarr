import SwiftUI

/// Title, thin scrubber and formats, at the bottom.
struct PlayerControls: View {
    let model: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .bottom, spacing: 40) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: model.item?.headline ?? "").font(.title2.weight(.semibold))
                    if let item = model.item, item.isEpisode {
                        Text(verbatim: [item.episodeCode, item.name].compactMap { $0 }.joined(separator: " · "))
                            .font(.headline).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                FormatBadges(badges: model.badges)
            }
            // The preview takes their place.
            .opacity(model.scrub == nil ? 1 : 0)
            Scrubber(model: model)
        }
        .padding(.horizontal, TVLayout.edge)
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .frame(height: 420)
        }
        .allowsHitTesting(false)
    }
}

/// Reads the ticking clock: kept apart so the rest does not redraw with it.
private struct Scrubber: View {
    let model: PlayerModel

    var body: some View {
        let position = model.scrub ?? model.time
        let fraction = model.duration > 0 ? min(1, position / model.duration) : 0
        VStack(spacing: 14) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.3))
                    Capsule().fill(.white).frame(width: geometry.size.width * fraction)
                    if model.scrub != nil {
                        Circle().fill(.white).frame(width: 26, height: 26)
                            .offset(x: geometry.size.width * fraction - 13)
                    }
                }
            }
            .frame(height: model.scrub == nil ? 8 : 12)
            .overlay(alignment: .bottomLeading) {
                if model.scrub != nil, let image = model.preview.image { ScrubPicture(image: image, fraction: fraction) }
            }
            HStack(spacing: 16) {
                if model.state == .paused { Image(systemName: "pause.fill") }
                Text(verbatim: Self.clock(position))
                Spacer()
                Text(verbatim: "-" + Self.clock(max(0, model.duration - position)))
            }
            .font(.callout.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text(verbatim: "\(Self.clock(position)) / \(Self.clock(model.duration))"))
    }

    private static func clock(_ seconds: Double) -> String {
        let duration = Duration.seconds(seconds.isFinite ? seconds : 0)
        return duration.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// Follows the handle, and stops at the ends of the timeline.
private struct ScrubPicture: View {
    let image: CGImage
    let fraction: Double
    private let width: CGFloat = 440

    var body: some View {
        GeometryReader { geometry in
            Image(decorative: image, scale: 1).resizable()
                .frame(width: width, height: width * CGFloat(image.height) / CGFloat(max(1, image.width)))
                .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                .overlay { RoundedRectangle(cornerRadius: Tokens.Radius.lg).strokeBorder(.white.opacity(0.6), lineWidth: 2) }
                .shadow(color: .black.opacity(0.5), radius: 16)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .offset(x: min(max(0, geometry.size.width * fraction - width / 2), geometry.size.width - width), y: -36)
        }
        .frame(height: 600)
    }
}

/// Shown near the end of an episode: Select plays it.
struct NextEpisodeHint: View {
    let next: JFItem
    let raised: Bool

    var body: some View {
        HStack(spacing: 20) {
            Image(systemName: "forward.end.fill")
            VStack(alignment: .leading, spacing: 2) {
                if next.isEpisode {
                    Text("tv.player.next_episode").font(.callout.weight(.semibold))
                    Text(verbatim: [next.episodeCode, next.name].compactMap { $0 }.joined(separator: " · ")).font(.caption)
                } else {
                    Text(verbatim: next.name).font(.callout.weight(.semibold))
                }
            }
            .lineLimit(1)
        }
        .modifier(CornerHint(raised: raised))
    }
}

/// Shown during an intro, a recap or credits: Select skips them.
struct SkipHint: View {
    let title: LText
    let raised: Bool

    var body: some View {
        HStack(spacing: 20) {
            Image(systemName: "forward.fill")
            Text(title).font(.callout.weight(.semibold))
        }
        .modifier(CornerHint(raised: raised))
    }
}

private struct CornerHint: ViewModifier {
    let raised: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(.black)
            .padding(.horizontal, 32).padding(.vertical, 18)
            .background(.white, in: .rect(cornerRadius: 20))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, TVLayout.edge)
            .padding(.bottom, raised ? 300 : TVLayout.edge)
            .allowsHitTesting(false)
    }
}

/// Spinner until there is a picture, and while it stalls.
struct PlayerStatus: View {
    let model: PlayerModel

    var body: some View {
        if model.state == .loading || (model.isBuffering && model.state != .paused) {
            VStack(spacing: 24) {
                ProgressView().accessibilityLabel(Text("tv.player.loading"))
                if !model.hasPicture, let item = model.item {
                    Text(verbatim: item.headline).font(.headline)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

struct PlayerFailure: View {
    var retry: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 72)).foregroundStyle(Tokens.palette.mutedFg)
            Text("tv.player.failed").font(.title3.weight(.semibold))
            HStack(spacing: 32) {
                Button(action: retry) { Text("common.retry") }
                Button(action: close) { Text("tv.player.close") }
            }
        }
        .focusSection()
    }
}
