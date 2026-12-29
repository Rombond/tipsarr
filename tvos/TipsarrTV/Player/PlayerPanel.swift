import SwiftUI

/// Audio, subtitles and speed, over the lower half of the picture. Plain buttons: a tvOS `Menu` blinks during playback.
struct PlayerPanel: View {
    let model: PlayerModel
    @FocusState private var focus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top, spacing: 60) {
                if !model.audio.isEmpty {
                    PanelColumn(title: "tv.player.audio") {
                        ForEach(model.audio) { track in
                            PanelRow(title: track.title, detail: track.detail, selected: model.audioIndex == track.id) {
                                model.selectAudio(track.id)
                            }
                            .focused($focus, equals: "audio-\(track.id)")
                        }
                    }
                }
                PanelColumn(title: "tv.player.subtitles") {
                    PanelRow(title: L10n.string("tv.player.subtitles_off"), selected: model.subtitleIndex == nil) {
                        model.selectSubtitle(nil)
                    }
                    ForEach(model.subtitles) { track in
                        PanelRow(title: track.title, detail: track.detail, selected: model.subtitleIndex == track.id) {
                            model.selectSubtitle(track.id)
                        }
                    }
                }
                PanelColumn(title: "tv.player.speed") {
                    ForEach(PlayerModel.speeds, id: \.self) { speed in
                        PanelRow(title: speed.formatted() + "×", selected: model.speed == speed) {
                            model.setSpeed(speed)
                        }
                    }
                }
            }
            // For checking on the real TV that HDR and Dolby Vision are really sent out.
            Text(verbatim: L10n.string("tv.player.output", model.outputRange.badge ?? "SDR"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, TVLayout.edge)
        .padding(.top, 40).padding(.bottom, 60)
        .frame(height: 620, alignment: .top)
        // Bright pictures would wash the material out.
        .background(.black.opacity(0.6))
        .background(.ultraThinMaterial)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .defaultFocus($focus, "audio-\(model.audioIndex ?? -1)")
    }
}

private struct PanelColumn<Rows: View>: View {
    var title: LText
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 12) { rows }
                    // Room for the focused row to grow.
                    .padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }
}

private struct PanelRow: View {
    var title: String
    var detail: String?
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.callout).lineLimit(1)
                    if let detail { Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
