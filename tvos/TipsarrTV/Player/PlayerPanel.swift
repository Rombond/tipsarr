import SwiftUI

/// What the film is and every setting, one tab each, on a page that comes down over the picture.
/// Plain buttons: a tvOS `Menu` blinks during playback.
struct PlayerPanel: View {
    let model: PlayerModel
    @Environment(\.tvContext) private var context
    @State private var tab = Tab.info
    @FocusState private var focusedTab: Tab?
    @State private var tabsReached = Date.now

    private enum Tab: Hashable, CaseIterable {
        case info, video, audio, subtitles, data

        var title: LText {
            switch self {
            case .info: "tv.player.info"
            case .video: "tv.player.video"
            case .audio: "tv.player.audio"
            case .subtitles: "tv.player.subtitles"
            case .data: "tv.player.data"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: { Text(item.title) }
                    .buttonStyle(PanelTabStyle(selected: tab == item))
                    .focused($focusedTab, equals: item)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
            .padding(6)
            .glassEffect(.regular, in: .capsule)
            // As wide as the screen: up from any setting finds the tabs.
            .frame(maxWidth: .infinity)
            .focusSection()
            // Down opened the page, up from the tabs closes it. Not in the same swipe that came up from the settings.
            .onMoveCommand { direction in
                if direction == .up, Date.now.timeIntervalSince(tabsReached) > 0.4 { model.panelVisible = false }
            }
            // Coming back up from the settings lands on the open tab.
            .defaultFocus($focusedTab, tab, priority: .userInitiated)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // Where the app's own tab bar is.
        .padding(.top, 46)
        .frame(height: 680, alignment: .top)
        // Bright pictures would wash the material out.
        .background(.black.opacity(0.6))
        .background(.ultraThinMaterial)
        .clipShape(.rect(bottomLeadingRadius: 48, bottomTrailingRadius: 48))
        .frame(maxHeight: .infinity, alignment: .top)
        .defaultFocus($focusedTab, .info)
        // Moving over a tab opens it.
        .onChange(of: focusedTab) { before, now in
            if let now { tab = now }
            if before == nil { tabsReached = .now }
        }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .info: info
        case .video: columns { video }
        case .audio: columns { audio }
        case .subtitles: columns { subtitles }
        case .data: data
        }
    }

    private func columns(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 60) { content() }.padding(.horizontal, TVLayout.edge)
    }

    // MARK: Info

    private var info: some View {
        HStack(alignment: .top, spacing: 48) {
            if let item = model.item {
                JellyfinImage(url: context?.jellyfin.posterURL(item)) { PosterPlaceholder(title: item.headline) }
                    .frame(width: 270, height: 405)
                    .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: item.headline).font(.title2.weight(.bold)).lineLimit(1)
                    if item.isEpisode {
                        Text(verbatim: [item.episodeCode, item.name].compactMap { $0 }.joined(separator: " · ")).font(.headline).lineLimit(1)
                    }
                    Text(verbatim: facts(item)).font(.callout).foregroundStyle(.secondary)
                    // A converted stream has another bitrate than the file.
                    FormatBadges(badges: model.badges + (model.isConverted ? [] : [model.source?.bitrateText].compactMap { $0 }))
                    if let overview = item.overview { Text(verbatim: overview).font(.callout).lineLimit(3) }
                    if let file = model.source?.fileName {
                        Text(verbatim: file).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    // Says why there is no skip button.
                    if item.isEpisode || !model.segments.isEmpty {
                        Text(verbatim: VideoSegment.summary(model.segments)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Button {
                        model.seek(to: 0)
                        model.panelVisible = false
                    } label: { Label("tv.restart", systemImage: "arrow.counterclockwise").font(.callout) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, TVLayout.edge)
        .focusSection()
    }

    private func facts(_ item: JFItem) -> String {
        let left = max(0, model.duration - model.time) / max(model.speed, 0.1)
        let end = L10n.string("tv.player.ends_at", Date.now.addingTimeInterval(left).formatted(date: .omitted, time: .shortened))
        let parts: [String?] = [item.productionYear.map(String.init), item.runtimeSeconds.map(TimeText.runtime), item.officialRating,
                                item.genres?.prefix(2).joined(separator: ", "), model.duration > 0 ? end : nil]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Video

    @ViewBuilder private var video: some View {
        if let versions = model.item?.versions, versions.count > 1 {
            PanelColumn(title: "tv.version") {
                ForEach(VersionChoice.sorted(versions)) { version in
                    PanelRow(title: version.source.formatTitle, detail: detail(version.source), titleLines: 2,
                             selected: model.source?.id == version.id) { model.setVersion(version) }
                }
            }
        }
        PanelColumn(title: "tv.player.quality") {
            ForEach(PlaybackQuality.choices(for: model.source), id: \.self) { quality in
                PanelRow(title: quality.label ?? L10n.string("tv.player.quality_original"),
                         detail: detail(quality), selected: model.quality == quality) { model.setQuality(quality) }
            }
        }
        PanelColumn(title: "tv.player.speed") {
            ForEach(PlayerModel.speeds, id: \.self) { speed in
                PanelRow(title: speed.formatted() + "×", selected: model.speed == speed) { model.setSpeed(speed) }
            }
        }
        PanelColumn(title: "tv.player.picture") {
            PanelRow(title: L10n.string("tv.player.picture_fit"), selected: !model.fills) { model.setFill(false) }
            PanelRow(title: L10n.string("tv.player.picture_fill"), selected: model.fills) { model.setFill(true) }
            // For checking on the real TV that HDR and Dolby Vision are really sent out.
            PanelNote(text: L10n.string("tv.player.output", model.outputRange.badge ?? "SDR"))
        }
    }

    private func detail(_ source: JFMediaSource) -> String? {
        let parts = [source.bitrateText, source.sizeText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The file's own figures, and on the quality in use the definition the server sends.
    private func detail(_ quality: PlaybackQuality) -> String? {
        let received = model.isConverted && quality == model.quality
            ? model.receivedResolution.map { L10n.string("tv.player.received_in", $0) } : nil
        let parts = [quality == .original ? original : nil, received].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var original: String? {
        let parts = [model.source?.video?.resolution, model.source?.video?.codec?.uppercased(), model.source?.bitrateText]
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    // MARK: Data

    private var data: some View {
        // The bitrate and what is loaded ahead move.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Grid(alignment: .leading, horizontalSpacing: 80, verticalSpacing: 14) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]).accessibilityHidden(true)
                    Text("tv.player.data_file")
                    Text("tv.player.data_received")
                }
                .font(.headline).foregroundStyle(.secondary)
                ForEach(model.dataRows()) { row in
                    GridRow {
                        Text(verbatim: L10n.string(row.id)).foregroundStyle(.secondary)
                        Text(verbatim: row.file ?? "").frame(minWidth: 380, alignment: .leading)
                        Text(verbatim: row.received ?? "").frame(minWidth: 380, alignment: .leading)
                    }
                    .font(.callout).monospacedDigit().lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, TVLayout.edge)
    }

    // MARK: Audio

    @ViewBuilder private var audio: some View {
        PanelColumn(title: "tv.player.track") {
            ForEach(model.audio) { track in
                PanelRow(title: track.title, detail: track.detail, selected: model.audioIndex == track.id) { model.selectAudio(track.id) }
            }
        }
        PanelColumn(title: "tv.player.dialogue") {
            ForEach([0.0, 4, 8], id: \.self) { gain in
                let title = gain == 0 ? "tv.player.normal" : gain == 4 ? "tv.player.dialogue_more" : "tv.player.dialogue_most"
                PanelRow(title: L10n.string(title), selected: model.sound.dialogue == gain) { change { $0.dialogue = gain } }
            }
            if model.isConverted {
                PanelNote(text: L10n.string("tv.player.sound_converted"))
            } else if model.sound.reworks {
                PanelNote(text: L10n.string("tv.player.sound_no_atmos"))
            }
        }
        .disabled(model.isConverted)
        VStack(alignment: .leading, spacing: 12) {
            PanelColumn(title: "tv.player.loud") {
                PanelRow(title: L10n.string("tv.player.normal"), selected: !model.sound.night) { change { $0.night = false } }
                PanelRow(title: L10n.string("tv.player.loud_less"), selected: model.sound.night) { change { $0.night = true } }
                PanelDelay(value: model.sound.delay, step: 0.05) { value in change { $0.delay = min(max(value, -2), 2) } }
            }
        }
        .disabled(model.isConverted)
    }

    private func change(_ edit: (inout SoundOptions) -> Void) {
        var sound = model.sound
        edit(&sound)
        model.setSound(sound)
    }

    // MARK: Subtitles

    @ViewBuilder private var subtitles: some View {
        PanelColumn(title: "tv.player.track") {
            PanelRow(title: L10n.string("tv.player.subtitles_off"), selected: model.subtitleIndex == nil) { model.selectSubtitle(nil) }
            ForEach(model.subtitles) { track in
                PanelRow(title: track.title, detail: track.detail, selected: model.subtitleIndex == track.id) { model.selectSubtitle(track.id) }
            }
        }
        PanelColumn(title: "tv.player.size") {
            ForEach(PlayerModel.subtitleSizes, id: \.self) { size in
                let title = size < 40 ? "tv.player.size_small" : size < 50 ? "tv.player.normal" : "tv.player.size_large"
                PanelRow(title: L10n.string(title), selected: model.subtitleSize == size) { model.subtitleSize = size }
            }
        }
        PanelColumn(title: "tv.player.timing") {
            PanelDelay(value: model.subtitleDelay, step: 0.25) { model.setSubtitleDelay($0) }
        }
    }
}

/// The look of the app's tab bar: a white capsule on the focused tab, a faint one on the open tab.
private struct PanelTabStyle: ButtonStyle {
    var selected: Bool

    func makeBody(configuration: Configuration) -> some View { Content(configuration: configuration, selected: selected) }

    private struct Content: View {
        let configuration: Configuration
        let selected: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 32)
                .frame(height: 56)
                .background(isFocused ? .white : .white.opacity(selected ? 0.2 : 0), in: .capsule)
                .animation(.easeOut(duration: Tokens.Motion.fast), value: isFocused)
        }
    }
}

private struct PanelColumn<Rows: View>: View {
    var title: LText
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { rows }
                    // Room for the focused row to grow.
                    .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .padding(.horizontal, -20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }
}

private struct PanelNote: View {
    var text: String
    var body: some View { Text(verbatim: text).font(.caption2).foregroundStyle(.secondary).padding(.top, 8) }
}

private struct PanelRow: View {
    var title: String
    var detail: String?
    var titleLines = 1
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.callout).lineLimit(titleLines).multilineTextAlignment(.leading)
                    if let detail { Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Earlier, later, and the value in between.
private struct PanelDelay: View {
    var value: Double
    var step: Double
    var set: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: L10n.string("tv.player.delay", value.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false)))))
                .font(.callout)
            HStack(spacing: 20) {
                Button { set(value - step) } label: { Image(systemName: "minus") }.accessibilityLabel(Text("tv.player.earlier"))
                Button { set(value + step) } label: { Image(systemName: "plus") }.accessibilityLabel(Text("tv.player.later"))
                Button { set(0) } label: { Image(systemName: "arrow.counterclockwise") }.disabled(value == 0)
                    .accessibilityLabel(Text("library.reset"))
            }
        }
        .padding(.top, 12)
    }
}
