import SwiftUI

/// Picture only; the controls appear on a press or a touch.
struct PlayerScreen: View {
    let request: PlaybackRequest

    @Environment(\.tvContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PlaybackCenter.self) private var playback
    @State private var screen = UUID()
    @State private var closing = false
    private let model = PlayerModel.shared

    var body: some View {
        ZStack {
            Color.black
            VideoSurface()
            SubtitleLayer(model: model).opacity(model.scrub == nil ? 1 : 0)
            if model.state == .failed {
                PlayerFailure(retry: model.retry, close: close)
            } else {
                if !model.panelVisible {
                    RemoteInput(onEvent: handle)
                        .accessibilityLabel(Text(verbatim: model.item?.headline ?? ""))
                        .accessibilityAction(.magicTap) { model.togglePlayPause() }
                        .accessibilityAction(.escape) { back() }
                }
                PlayerStatus(model: model)
                if model.controlsVisible, !model.panelVisible {
                    PlayerControls(model: model).transition(.opacity)
                }
                if model.showsNext, !model.panelVisible, model.scrub == nil, let next = model.next {
                    NextEpisodeHint(next: next, raised: model.controlsVisible)
                } else if let segment = model.skippable, !model.panelVisible, model.scrub == nil {
                    SkipHint(title: segment.kind.title, raised: model.controlsVisible)
                }
                if model.panelVisible {
                    PlayerPanel(model: model).transition(.move(edge: .top))
                }
            }
            if let message = model.message {
                Text(verbatim: message).font(.headline)
                    .padding(.horizontal, 40).padding(.vertical, 24)
                    .background(.regularMaterial, in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, TVLayout.edge)
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: Tokens.Motion.normal), value: model.controlsVisible)
        .animation(.smooth(duration: 0.45), value: model.panelVisible)
        .onExitCommand(perform: back)
        .onAppear {
            guard let context else { return }
            model.attach(screen: screen, request: request, context: context)
            #if DEBUG
            debugOverlay()
            #endif
        }
        .onDisappear { model.detach(screen: screen) }
        .onChange(of: model.isOver) { _, over in if over { close() } }
        // Jellyfin is told playback stopped as soon as the app leaves the screen.
        .onChange(of: scenePhase) { _, phase in if phase == .background { close() } }
    }

    #if DEBUG
    /// `TV_PLAYER=controls|panel|scrub` holds an overlay open, for screenshots.
    private func debugOverlay() {
        guard let wanted = ProcessInfo.processInfo.environment["TV_PLAYER"] else { return }
        Task {
            try? await Task.sleep(for: .seconds(4))
            switch wanted {
            case "panel": model.panelVisible = true
            case "scrub":
                model.beginScrub()
                model.moveScrub(by: 60)
            default: model.pause()
            }
        }
    }
    #endif

    private func close() {
        guard !closing else { return }
        closing = true
        Task {
            await model.end()
            if playback.request?.id == request.id { playback.finished() }
        }
    }

    /// Menu closes what is open first, then leaves.
    private func back() {
        if model.panelVisible {
            model.panelVisible = false
        } else if model.scrub != nil {
            model.endScrub(confirm: false)
        } else if model.controlsVisible {
            model.hideControls()
        } else if model.showsNext {
            model.dismissNext()
        } else if model.skippable != nil {
            model.dismissSegment()
        } else {
            close()
        }
    }

    private func handle(_ event: RemoteInput.Event) {
        switch event {
        case .touch:
            model.revealControls()
        case .select:
            if model.scrub != nil {
                model.endScrub(confirm: true)
            } else if model.showsNext, model.state == .playing {
                model.playNext()
            } else if model.skippable != nil, model.state == .playing {
                model.skipSegment()
            } else {
                model.togglePlayPause()
            }
        case .playPause:
            if model.scrub != nil { model.endScrub(confirm: true) } else { model.togglePlayPause() }
        case .skip(let seconds):
            if model.scrub != nil { model.moveScrub(by: seconds) } else { model.skip(seconds) }
        case .scrubStart:
            model.beginScrub()
        case .scrub(let fraction, let seconds):
            // A swipe across the whole surface covers a quarter of the title.
            model.moveScrub(by: seconds + fraction * max(90, model.duration / 4))
        case .up:
            model.revealControls()
        case .down:
            if model.scrub == nil, model.item != nil { model.panelVisible = true }
        }
    }
}
