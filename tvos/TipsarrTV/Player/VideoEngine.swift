// The only file that knows the playback engine. Everything else sees the types declared here.
import AetherEngine
import AVKit
import Combine
import MediaPlayer
import SwiftUI

enum VideoState: Equatable, Sendable { case idle, loading, playing, paused, ended, failed }

enum VideoRange: Equatable, Sendable {
    case sdr, hdr10, hdr10Plus, dolbyVision, hlg
    var badge: String? {
        switch self {
        case .sdr: nil
        case .hdr10: "HDR10"
        case .hdr10Plus: "HDR10+"
        case .dolbyVision: "Dolby Vision"
        case .hlg: "HLG"
        }
    }
}

/// The video that reaches the player: another one than the file when the server converts it.
struct ReceivedVideo: Equatable, Sendable {
    var width: Int?
    var height: Int?
    var codec: String?
    var frameRate: Double?
}

struct VideoTrack: Equatable, Sendable {
    var id: Int
    var codec: String
    var channels: Int
    var isExternal: Bool
    var isAtmos: Bool
}

struct VideoCue: Identifiable, Equatable {
    enum Body {
        case text(AttributedString)
        /// `position` is 0...1 against `canvas` (in pixels, zero when the canvas is the video).
        case image(CGImage, position: CGRect, canvas: CGSize)
    }
    var id: Int
    var start: Double
    var end: Double
    var body: Body
    static func == (lhs: VideoCue, rhs: VideoCue) -> Bool { lhs.id == rhs.id && lhs.start == rhs.start && lhs.end == rhs.end }
}

/// What the system (Control Center, iPhone remote, HDMI-CEC) asks of the running video.
enum SystemCommand: Sendable { case play, pause, toggle, skip(Double), seek(Double), next, previous }

struct VideoSource {
    var url: URL
    var headers: [String: String]
    var start: Double
    /// Server-side HLS: AVPlayer reads it as it is.
    var isTranscode: Bool
    /// Position of the wanted audio stream inside the file.
    var audioStream: Int?
    var subtitles: [Subtitle] = []
    var sound = SoundOptions()

    struct Subtitle {
        var url: URL
        var language: String?
        var name: String?
    }
}

/// How the sound is reworked. Kept from one title to the next: it depends on the room, not on the film.
struct SoundOptions: Codable, Equatable, Sendable {
    /// Decibels added to the voices.
    var dialogue = 0.0
    /// Loud scenes come down, quiet ones come up.
    var night = false
    /// Seconds; positive plays the sound later.
    var delay = 0.0
    /// The engine has to decode the track itself: no Dolby Atmos then.
    var reworks: Bool { dialogue > 0 || night }
}

struct VideoChapter: Identifiable, Equatable, Sendable {
    var id: Int
    var title: String?
    var start: Double
}

/// One engine for the life of the app: rebuilding it would reset the audio session and the TV's mode switching.
@MainActor
final class VideoEngine {
    static let shared = VideoEngine()

    var onState: ((VideoState) -> Void)?
    var onBuffering: ((Bool) -> Void)?
    var onTime: ((Double) -> Void)?
    var onDuration: ((Double) -> Void)?
    /// The time of the picture on screen, in the file's own timestamps (subtitles are stamped with it).
    var onPictureTime: ((Double) -> Void)?
    var onFirstFrame: ((Bool) -> Void)?
    var onTracks: (() -> Void)?
    var onCues: (([VideoCue]) -> Void)?
    var onRange: (() -> Void)?
    var onReceived: (() -> Void)?
    var onChapters: (() -> Void)?
    var onCommand: ((SystemCommand) -> Void)?

    private let engine: AetherEngine?
    private var subscriptions: Set<AnyCancellable> = []

    private init() {
        engine = try? AetherEngine()
        guard let engine else { return }
        // No AVPlayerViewController: the engine activates the audio session after the TV's mode switch.
        engine.nativeAudioSessionActivationEnabled = true
        // Released on stop, or a receiver can keep looping the last Atmos frame.
        engine.deactivatesAudioSessionOnStop = true
        engine.ownsVideoNowPlayingSession = true
        engine.ownsVideoNowPlayingCommands = true
        engine.ownsSoftwareNowPlaying = true
        engine.nowPlayingCommandInterceptor = { [weak self] command in
            self?.onCommand?(Self.command(command))
            return true
        }
        observe(engine)
    }

    private func observe(_ engine: AetherEngine) {
        engine.$state.sink { [weak self] state in
            self?.onState?(Self.state(state))
        }.store(in: &subscriptions)
        engine.$playbackPhase.sink { [weak self] phase in
            switch phase {
            case .loading, .rebuffering, .stalled, .seeking: self?.onBuffering?(true)
            default: self?.onBuffering?(false)
            }
        }.store(in: &subscriptions)
        engine.clock.$currentTime.sink { [weak self] in self?.onTime?($0) }.store(in: &subscriptions)
        engine.clock.$sourceTime.sink { [weak self] in self?.onPictureTime?($0) }.store(in: &subscriptions)
        engine.$duration.sink { [weak self] in self?.onDuration?($0) }.store(in: &subscriptions)
        engine.$hasFirstFrameReadyForDisplay.sink { [weak self] in self?.onFirstFrame?($0) }.store(in: &subscriptions)
        engine.$subtitleCues.sink { [weak self] in self?.onCues?($0.map(Self.cue)) }.store(in: &subscriptions)
        // `@Published` fires before the value is stored: read on the next turn.
        Publishers.Merge(engine.$audioTracks.map { _ in () }, engine.$subtitleTracks.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.onTracks?() }.store(in: &subscriptions)
        engine.$mediaChapters.map { _ in () }.receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.onChapters?() }.store(in: &subscriptions)
        Publishers.Merge(engine.$videoFormat.map { _ in () }, engine.$sourceVideoFormat.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.onRange?() }.store(in: &subscriptions)
        Publishers.Merge4(engine.$sourceVideoWidth.map { _ in () }, engine.$sourceVideoHeight.map { _ in () },
                          engine.$sourceVideoCodecName.map { _ in () }, engine.$sourceVideoFrameRate.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.onReceived?() }.store(in: &subscriptions)
    }

    // MARK: Session

    func load(_ source: VideoSource) async throws {
        guard let engine else { throw VideoEngineError.unavailable }
        var options = LoadOptions(httpHeaders: source.headers)
        options.matchContentEnabled = Self.matchContentEnabled
        options.nativeRemoteHLS = source.isTranscode
        // Three times the engine's own 10: rides out a short network cut. In pieces of the file, about 4 s each or more.
        // No effect on a converted video, which AVPlayer loads by itself.
        options.forwardBufferSegments = 30
        options.externalSubtitles = source.subtitles.map {
            ExternalSubtitleTrack(url: $0.url, name: $0.name, language: $0.language, httpHeaders: source.headers)
        }
        options.audioShaping = Self.shaping(source.sound)
        options.audioDelaySeconds = source.sound.delay
        try await engine.load(url: source.url, startPosition: source.start > 0 ? source.start : nil, options: options,
                              audioSourceStreamIndex: source.audioStream.map(Int32.init))
    }

    /// `leaving` gives the TV back its own picture mode; false keeps it for the next title.
    func stop(leaving: Bool = true) { engine?.stop(resetDisplayCriteria: leaving) }
    func play() { engine?.play() }
    func pause() { engine?.pause() }
    func seek(to seconds: Double) async { await engine?.seek(to: seconds) }
    func setRate(_ rate: Double) { engine?.setRate(Float(rate)) }

    // MARK: Tracks

    var audioTracks: [VideoTrack] { engine?.audioTracks.map(Self.track) ?? [] }
    var subtitleTracks: [VideoTrack] { engine?.subtitleTracks.map(Self.track) ?? [] }
    var activeAudioID: Int? { engine?.activeAudioTrackIndex }
    func selectAudio(_ id: Int) { engine?.selectAudioTrack(index: id) }
    func selectSubtitle(_ id: Int?) {
        if let id { engine?.selectSubtitleTrack(index: id) } else { engine?.clearSubtitle() }
    }

    // MARK: Sound, subtitles, picture

    func setSound(_ sound: SoundOptions) {
        engine?.setAudioShaping(Self.shaping(sound))
        engine?.setAudioDelay(sound.delay)
    }

    private static func shaping(_ sound: SoundOptions) -> AudioShaping {
        AudioShaping(dialogueGainDB: sound.dialogue, compressor: sound.night ? .night : nil)
    }

    /// Only tells the engine how far to read: the app shifts the cues it draws.
    func setSubtitleDelay(_ seconds: Double) { engine?.setSoftwareSubtitleDelay(seconds) }

    /// Fills the screen, cutting the black bars and the edges of the picture.
    func setFill(_ fill: Bool) { engine?.videoGravity = fill ? .resizeAspectFill : .resizeAspect }

    var chapters: [VideoChapter] {
        (engine?.mediaChapters ?? []).map { VideoChapter(id: $0.id, title: $0.name.isEmpty ? nil : $0.name, start: $0.startSeconds) }
    }

    // MARK: Pictures

    /// Pictures of the running video, or of the original file when the server converts it.
    func frames(original: URL?, headers: [String: String]) -> VideoFrames? {
        guard let engine else { return nil }
        let extractor = original.map { engine.makeFrameExtractor(url: $0, httpHeaders: headers) } ?? engine.makeFrameExtractor()
        return extractor.map { VideoFrames(engine: engine, extractor: $0, usesLoaded: original == nil) }
    }

    // MARK: Dynamic range

    /// What the file carries.
    var sourceRange: VideoRange { engine.map { Self.range($0.sourceVideoFormat) } ?? .sdr }
    /// What is sent to the TV.
    var outputRange: VideoRange { engine.map { Self.range($0.videoFormat) } ?? .sdr }

    // MARK: Received

    var received: ReceivedVideo {
        guard let engine else { return ReceivedVideo() }
        let width = Int(engine.sourceVideoWidth), height = Int(engine.sourceVideoHeight)
        return ReceivedVideo(width: width > 0 ? width : nil, height: height > 0 ? height : nil,
                             codec: engine.sourceVideoCodecName, frameRate: engine.sourceVideoFrameRate)
    }
    /// Bits per second over the last seconds played; of a converted stream, what the server announces.
    var receivedBitrate: Int? { engine?.liveTelemetry?.instantBitrateMbps.map { Int($0 * 1_000_000) } }
    /// Seconds loaded ahead of the picture.
    var secondsAhead: Double? { engine.map { max(0, $0.clock.bufferedPosition - $0.clock.sourceTime) } }

    // MARK: Now Playing

    func setNowPlaying(title: String, subtitle: String?, artwork: UIImage?) {
        var info: [String: Any] = [MPMediaItemPropertyTitle: title]
        if let subtitle { info[MPMediaItemPropertyArtist] = subtitle }
        if let artwork { info[MPMediaItemPropertyArtwork] = Self.artwork(artwork) }
        engine?.setNowPlayingInfo(info)
    }

    /// Nonisolated: the system calls the artwork handler off the main actor.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    // MARK: Mapping

    private static var matchContentEnabled: Bool {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        return window?.avDisplayManager.isDisplayCriteriaMatchingEnabled ?? true
    }

    private static func state(_ state: PlaybackState) -> VideoState {
        switch state {
        case .idle: .idle
        case .loading, .seeking: .loading
        case .playing: .playing
        case .paused: .paused
        case .ended: .ended
        case .error: .failed
        }
    }

    private static func command(_ command: NowPlayingRemoteCommand) -> SystemCommand {
        switch command {
        case .play: .play
        case .pause: .pause
        case .togglePlayPause: .toggle
        case .skip(let seconds): .skip(seconds)
        case .changePosition(let position): .seek(position)
        case .nextTrack: .next
        case .previousTrack: .previous
        }
    }

    private static func range(_ format: VideoFormat) -> VideoRange {
        switch format {
        case .sdr: .sdr
        case .hdr10: .hdr10
        case .hdr10Plus: .hdr10Plus
        case .dolbyVision: .dolbyVision
        case .hlg: .hlg
        }
    }

    private static func track(_ track: TrackInfo) -> VideoTrack {
        VideoTrack(id: track.id, codec: track.codec, channels: track.channels, isExternal: track.isExternal, isAtmos: track.isAtmos)
    }

    private static func cue(_ cue: SubtitleCue) -> VideoCue {
        let body: VideoCue.Body
        switch cue.body {
        case .text(let text):
            body = .text(AttributedString(text))
        case .richText(let runs):
            body = .text(runs.reduce(into: AttributedString()) { result, run in
                var part = AttributedString(run.text)
                var intent: InlinePresentationIntent = []
                if run.isBold { intent.insert(.stronglyEmphasized) }
                if run.isItalic { intent.insert(.emphasized) }
                if !intent.isEmpty { part.inlinePresentationIntent = intent }
                if run.isUnderlined { part.underlineStyle = .single }
                result += part
            })
        case .image(let image):
            body = .image(image.cgImage, position: image.position, canvas: image.canvasSize)
        }
        return VideoCue(id: cue.id, start: cue.startTime, end: cue.endTime, body: body)
    }
}

enum VideoEngineError: Error { case unavailable }

/// The picture.
struct VideoSurface: View {
    var body: some View { VideoEngine.shared.surface }
}

private extension VideoEngine {
    @ViewBuilder var surface: some View {
        if let engine { AetherPlayerSurface(engine: engine) }
    }
}

/// Still pictures read from a video.
@MainActor struct VideoFrames {
    fileprivate let engine: AetherEngine
    fileprivate let extractor: FrameExtractor
    fileprivate let usesLoaded: Bool

    func picture(at seconds: Double) async -> CGImage? {
        // What the player already holds needs no download.
        if usesLoaded, let loaded = await engine.vodScrubThumbnail(atSeconds: seconds, maxWidth: 480) { return loaded }
        return await extractor.thumbnail(at: seconds, maxWidth: 480)
    }

    func close() async { await extractor.shutdown() }
}
