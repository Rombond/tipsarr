import Observation
import OSLog
import UIKit

/// What to play, and how.
struct PlaybackTarget: Sendable, Equatable {
    var itemID: String
    /// Seconds; nil resumes where Jellyfin says.
    var startAt: Double?
    /// Jellyfin stream indexes; -1 turns subtitles off, nil follows the person's Jellyfin preferences.
    var audioIndex: Int?
    var subtitleIndex: Int?
    /// The version of the title; nil plays the usual one.
    var sourceID: String?
    var quality = PlaybackQuality.original
}

extension PlaybackTarget {
    init(_ request: PlaybackRequest) {
        self.init(itemID: request.itemID, startAt: request.startAt, audioIndex: request.audioIndex,
                  subtitleIndex: request.subtitleIndex, sourceID: request.sourceID)
    }
}

/// The running playback: the engine, what Jellyfin is told about it, and the state of the controls.
/// One for the app, so the remote control and a new request drive the same player.
@MainActor @Observable
final class PlayerModel {
    static let shared = PlayerModel()
    private static let log = Logger(subsystem: "com.brebond.tipsarr-app", category: "player")
    static let speeds = [0.75, 1, 1.25, 1.5, 2]
    static let subtitleSizes: [Double] = [36, 46, 60]

    /// Kept from one title to the next.
    private struct Preferences: Codable {
        var sound = SoundOptions()
        var subtitleSize = 46.0

        static func load() -> Preferences {
            UserDefaults.standard.data(forKey: "player").flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        }

        func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "player") }
    }

    private var preferences = Preferences.load() { didSet { preferences.save() } }
    var sound: SoundOptions { preferences.sound }
    var subtitleSize: Double {
        get { preferences.subtitleSize }
        set { preferences.subtitleSize = newValue }
    }
    private(set) var quality = PlaybackQuality.original
    /// Seconds; positive shows the subtitles later. For this title only: a file is off, not the room.
    private(set) var subtitleDelay = 0.0
    private(set) var fills = false
    private(set) var chapters: [VideoChapter] = []
    /// The file is converted by the server: its sound cannot be reworked here.
    var isConverted: Bool { isTranscode }

    struct Track: Identifiable, Equatable {
        /// Jellyfin stream index.
        var id: Int
        var title: String
        var detail: String?
    }

    private(set) var state: VideoState = .idle
    private(set) var item: JFItem?
    private(set) var isBuffering = false
    private(set) var hasPicture = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var badges: [String] = []
    private(set) var received = ReceivedVideo()
    private(set) var outputRange: VideoRange = .sdr
    private(set) var audio: [Track] = []
    private(set) var subtitles: [Track] = []
    private(set) var audioIndex: Int?
    /// nil: subtitles off.
    private(set) var subtitleIndex: Int?
    private(set) var speed = 1.0
    /// The subtitle cues on screen now.
    private(set) var cues: [VideoCue] = []
    private(set) var videoAspect = 16.0 / 9
    private(set) var next: JFItem?
    /// Playback is over and there is nothing after it: the screen should close.
    private(set) var isOver = false
    private(set) var message: String?

    private(set) var controlsVisible = false
    /// Where the person is moving to, before they confirm.
    private(set) var scrub: Double?
    let preview = ScrubPreview()
    var panelVisible = false { didSet { if !panelVisible, oldValue { revealControls() } } }
    private var nextDismissed = false

    /// The screen showing the player, nil when there is none.
    private(set) var screenID: UUID?

    /// From the credits on when they run to the end, else in the last 30 seconds.
    var showsNext: Bool {
        guard next != nil, !nextDismissed, state != .failed, duration > 0, time > duration / 2 else { return false }
        return duration - time <= 30 || (segment?.kind == .outro && endsVideo(segment))
    }

    /// Marked by Jellyfin or, for the kinds it does not know, by the names of the chapters.
    var segments: [VideoSegment] {
        marked + VideoSegment.fromChapters(chapters, duration: duration).filter { found in !marked.contains { $0.kind == found.kind } }
    }

    private var marked: [VideoSegment] = []
    /// Where the person was when the current part was noticed: marks can arrive after its start.
    private var noticed: (segment: VideoSegment, at: Double)?
    private var skippedSegment: VideoSegment?
    /// The part being played now.
    private var segment: VideoSegment? { segments.first { $0.start <= time && time < $0.end - 1 } }

    /// What the skip button skips. It leaves after a while, so that Select pauses again, and comes back with the controls.
    var skippable: VideoSegment? {
        guard let segment, segment != skippedSegment, !endsVideo(segment), !showsNext, hasPicture, state != .failed else { return nil }
        let since = noticed?.segment == segment ? noticed?.at ?? time : time
        return controlsVisible || time < since + 15 ? segment : nil
    }

    /// Nothing worth seeing follows.
    private func endsVideo(_ segment: VideoSegment?) -> Bool { segment.map { duration > 0 && duration - $0.end < 10 } ?? false }

    @ObservationIgnored private let video = VideoEngine.shared
    @ObservationIgnored private var context: TVContext?
    @ObservationIgnored private var target: PlaybackTarget?
    /// Ids asked for by the remote control, played one after the other.
    @ObservationIgnored private var queue: [String] = []
    private(set) var source: JFMediaSource?
    @ObservationIgnored private var playSessionID: String?
    private var isTranscode = false
    /// Jellyfin indexes of the subtitle files handed to the engine, in that order.
    @ObservationIgnored private var sidecars: [Int] = []
    /// The engine holds the current title.
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isReporting = false
    @ObservationIgnored private var engineState: VideoState = .idle
    @ObservationIgnored private var allCues: [VideoCue] = []
    @ObservationIgnored private var pictureTime = 0.0
    @ObservationIgnored private var pendingSubtitle: Int?
    @ObservationIgnored private var seeks = 0
    @ObservationIgnored private var seeksRunning = 0
    @ObservationIgnored private var resumeAfterScrub = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    @ObservationIgnored private var reports: Task<Void, Never>?
    @ObservationIgnored private var lastToggle: (fromSystem: Bool, at: Date)?

    private init() {
        video.onState = { [weak self] in self?.engineChanged($0) }
        video.onBuffering = { [weak self] in self?.isBuffering = $0 }
        video.onTime = { [weak self] in self?.tick($0) }
        video.onDuration = { [weak self] in if $0 > 0 { self?.duration = $0 } }
        video.onPictureTime = { [weak self] in
            self?.pictureTime = $0
            self?.showCues()
        }
        video.onFirstFrame = { [weak self] in self?.hasPicture = $0 }
        video.onCues = { [weak self] in
            self?.allCues = $0
            self?.showCues()
        }
        video.onTracks = { [weak self] in self?.tracksChanged() }
        video.onRange = { [weak self] in self?.updateBadges() }
        video.onReceived = { [weak self] in
            guard let self else { return }
            received = video.received
            updateBadges()
        }
        video.onChapters = { [weak self] in self?.chapters = self?.video.chapters ?? [] }
        video.onCommand = { [weak self] in self?.perform($0) }
    }

    // MARK: Lifecycle

    /// The player screen appeared.
    func attach(screen: UUID, request: PlaybackRequest, context: TVContext) {
        guard screenID != screen else { return }
        screenID = screen
        open(PlaybackTarget(request), context: context)
    }

    /// The player screen went away without `end`.
    func detach(screen: UUID) {
        guard screenID == screen else { return }
        shutDown()
    }

    /// Leaves playback and waits (briefly) for Jellyfin to know, so the screens behind reload the right progress.
    func end() async {
        shutDown()
        let pending = reports
        // Whichever comes first: an unreachable server must not freeze the screen. A task group would wait for both.
        let (done, finish) = AsyncStream.makeStream(of: Void.self)
        Task { await pending?.value; finish.finish() }
        Task { try? await Task.sleep(for: .seconds(1.5)); finish.finish() }
        for await _ in done {}
    }

    private func shutDown() {
        screenID = nil
        generation += 1
        loadTask?.cancel()
        hideTask?.cancel()
        stopReporting()
        isLoaded = false
        video.stop()
        reset()
        state = .idle
        item = nil
        quality = .original
        setFill(false)
        queue = []
        target = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Replaces whatever plays.
    func open(_ target: PlaybackTarget, context: TVContext) {
        generation += 1
        let generation = generation
        loadTask?.cancel()
        stopReporting()
        isLoaded = false
        video.stop(leaving: false)
        self.context = context
        self.target = target
        if !queue.contains(target.itemID) { queue = [] }
        reset()
        state = .loading
        item = nil
        loadTask = Task { await load(target, context: context, generation: generation) }
    }

    /// The items the remote control asked for, the first one being opened by the caller.
    func setQueue(_ ids: [String]) { queue = ids }

    /// "Play next" and "add to queue" of the remote control, during playback.
    func enqueue(_ ids: [String], next first: Bool) {
        guard let item, let context else { return }
        if queue.isEmpty { queue = [item.id] }
        queue.insert(contentsOf: ids, at: first ? (queue.firstIndex(of: item.id) ?? 0) + 1 : queue.count)
        let generation = generation
        Task { await findNext(item, client: context.jellyfin, generation: generation) }
    }

    func retry() {
        guard var target, let context else { return }
        target.itemID = item?.id ?? target.itemID
        if time > 0 { target.startAt = time }
        open(target, context: context)
    }

    private func reset() {
        source = nil
        playSessionID = nil
        isBuffering = false
        hasPicture = false
        time = 0
        duration = 0
        badges = []
        outputRange = .sdr
        audio = []
        subtitles = []
        audioIndex = nil
        subtitleIndex = nil
        pendingSubtitle = nil
        sidecars = []
        speed = 1
        allCues = []
        cues = []
        next = nil
        marked = []
        noticed = nil
        skippedSegment = nil
        chapters = []
        subtitleDelay = 0
        video.setSubtitleDelay(0)
        nextDismissed = false
        isOver = false
        scrub = nil
        preview.close()
        seeksRunning = 0
        panelVisible = false
        controlsVisible = false
    }

    // MARK: Loading

    private func load(_ target: PlaybackTarget, context: TVContext, generation: Int) async {
        let client = context.jellyfin
        do {
            var item = try await client.item(target.itemID)
            // Only movies and episodes are playable.
            if item.isSeries || item.type == "Season" {
                let series = item.seriesId ?? item.id
                let upNext = try await client.nextUp(limit: 1, seriesID: series).first
                let first = upNext == nil ? try await client.episodes(series).first : nil
                guard let episode = upNext ?? first else { throw JellyfinError.invalidResponse }
                item = try await client.item(episode.id)
            }
            guard generation == self.generation else { return }
            self.item = item
            duration = item.runtimeSeconds ?? 0
            var start = target.startAt ?? item.resumeSeconds
            if duration > 0, start > duration * 0.95 { start = 0 }
            time = start
            updateNowPlaying(item, client: client, generation: generation)
            var target = target
            let wanted = target.sourceID.flatMap { id in item.mediaSources?.first { $0.id == id } } ?? item.preferredSource
            target.sourceID = wanted?.id
            // A version has marks of its own: its id is that of the file's title in Jellyfin.
            findSegments(wanted?.id ?? item.id, client: client, generation: generation)
            #if DEBUG
            // `TV_TRANSCODE=1` exercises the server-converted path, which real files rarely take.
            let converted = ProcessInfo.processInfo.environment["TV_TRANSCODE"] != nil
            #else
            let converted = false
            #endif
            do {
                try await mount(item, target: target, from: start, transcode: converted, client: client, generation: generation)
            } catch is CancellationError {
                return
            } catch let error where !(error is JellyfinError) && !isTranscode {
                // The engine could not open the file: ask the server to convert it.
                Self.log.warning("direct play failed: \(String(describing: error))")
                try await mount(item, target: target, from: start, transcode: true, client: client, generation: generation)
            }
            await findNext(item, client: client, generation: generation)
        } catch is CancellationError {
        } catch {
            guard generation == self.generation else { return }
            Self.log.error("cannot play: \(String(describing: error))")
            fail()
        }
    }

    private func mount(_ item: JFItem, target: PlaybackTarget, from start: Double, transcode: Bool,
                       client: JellyfinClient, generation: Int) async throws {
        let converts = transcode || target.quality != .original
        quality = target.quality
        isTranscode = converts
        let info = try await client.playbackInfo(item.id, source: target.sourceID, start: start, audio: target.audioIndex,
                                                 subtitle: target.subtitleIndex, transcode: converts, quality: target.quality)
        guard generation == self.generation else { throw CancellationError() }
        guard let source = info.mediaSources.first(where: { $0.id == target.sourceID }) ?? info.mediaSources.first else { throw JellyfinError.invalidResponse }
        let transcode = converts || (source.supportsDirectPlay == false && source.transcodingUrl != nil)
        let streams = source.mediaStreams ?? []
        let wantedAudio = target.audioIndex ?? source.defaultAudioStreamIndex
        let files = streams.filter { $0.type == "Subtitle" && $0.deliveryUrl != nil && (transcode || $0.isExternal == true) }
        let url: URL
        if transcode {
            guard let path = source.transcodingUrl, let found = client.serverURL(path) else { throw JellyfinError.invalidResponse }
            url = found
        } else {
            url = client.streamURL(item.id, source: source)
        }
        var video = VideoSource(url: url, headers: ["Authorization": client.authorization], start: start,
                                isTranscode: transcode, audioStream: nil, sound: sound)
        // Jellyfin counts the files next to the video in its indexes, the file itself does not.
        if !transcode, let wantedAudio, streams.contains(where: { $0.type == "Audio" && $0.index == wantedAudio }) {
            video.audioStream = wantedAudio - streams.filter { $0.isExternal == true && $0.index < wantedAudio }.count
        }
        sidecars = []
        for stream in files {
            guard let address = stream.deliveryUrl.flatMap(client.serverURL) else { continue }
            video.subtitles.append(.init(url: address, language: stream.language, name: stream.displayTitle))
            sidecars.append(stream.index)
        }

        self.source = source
        self.isTranscode = transcode
        playSessionID = info.playSessionId
        audioIndex = wantedAudio
        let wantedSubtitle = target.subtitleIndex ?? source.defaultSubtitleStreamIndex
        subtitleIndex = wantedSubtitle.flatMap { index in streams.contains { $0.type == "Subtitle" && $0.index == index } ? index : nil }
        audio = streams.filter { $0.type == "Audio" }.map(Self.track)
        subtitles = streams.filter { $0.type == "Subtitle" }.map(Self.track)
        if let stream = source.video, let width = stream.width, let height = stream.height, height > 0 {
            videoAspect = Double(width) / Double(height)
        }

        try await self.video.load(video)
        guard generation == self.generation else { throw CancellationError() }
        isLoaded = true
        let original = transcode ? client.streamURL(item.id, source: source) : nil
        preview.prepare { [weak self] in
            self?.video.frames(original: original, headers: ["Authorization": client.authorization])
        }
        pendingSubtitle = subtitleIndex
        tracksChanged()
        engineChanged(engineState)
        updateBadges()
        isReporting = true
        send(.start)
        startProgress()
        revealControls()
    }

    private func fail() {
        stopReporting()
        isLoaded = false
        video.stop()
        panelVisible = false
        scrub = nil
        preview.close()
        state = .failed
    }

    /// On its own: an intro can be the very first thing, before a long show's episodes are listed.
    private func findSegments(_ id: String, client: JellyfinClient, generation: Int) {
        Task {
            let found = await client.segments(id)
            if generation == self.generation { marked = found }
        }
    }

    private func findNext(_ item: JFItem, client: JellyfinClient, generation: Int) async {
        var found: JFItem?
        if let id = neighbour(1) {
            found = try? await client.item(id)
        } else if queue.isEmpty, let series = item.seriesId, let all = try? await client.episodes(series),
                  let index = all.firstIndex(where: { $0.id == item.id }) {
            found = all[(index + 1)...].first { $0.mediaSources?.isEmpty == false }
        }
        guard generation == self.generation else { return }
        next = found
    }

    private func neighbour(_ offset: Int) -> String? {
        guard let id = item?.id, let index = queue.firstIndex(of: id), queue.indices.contains(index + offset) else { return nil }
        return queue[index + offset]
    }

    // MARK: Engine

    private func engineChanged(_ new: VideoState) {
        engineState = new
        guard isLoaded else { return }
        let old = state
        switch new {
        case .idle: return
        case .ended: return finished()
        case .failed:
            if !isTranscode, var target, let context, let item {
                // The file opened but cannot be played through: try the server's conversion.
                target.itemID = item.id
                target.startAt = time
                target.sourceID = source?.id
                return reopenTranscoded(item, target: target, context: context)
            }
            return fail()
        case .loading: state = old == .idle ? .loading : old
        case .playing, .paused:
            state = new
            if old != new, old == .playing || old == .paused { send(.progress, event: new == .paused ? "Pause" : "Unpause") }
            if old != new { revealControls() }
        }
        UIApplication.shared.isIdleTimerDisabled = state == .playing
    }

    private func reopenTranscoded(_ item: JFItem, target: PlaybackTarget, context: TVContext) {
        stopReporting()
        isLoaded = false
        video.stop(leaving: false)
        state = .loading
        hasPicture = false
        let generation = generation
        loadTask = Task {
            do {
                try await mount(item, target: target, from: target.startAt ?? 0, transcode: true, client: context.jellyfin,
                                generation: generation)
            } catch is CancellationError {
            } catch {
                Self.log.error("converted stream failed: \(String(describing: error))")
                if generation == self.generation { fail() }
            }
        }
    }

    private func finished() {
        time = duration
        state = .ended
        stopReporting()
        isLoaded = false
        // Dismissing the "next episode" button also means not to chain.
        if next != nil, !nextDismissed { playNext() } else { isOver = true }
    }

    private func tick(_ seconds: Double) {
        guard isLoaded, seeksRunning == 0, seconds > 0 || hasPicture else { return }
        time = seconds
        let now = segment
        if now != noticed?.segment { noticed = now.map { ($0, seconds) } }
    }

    private func showCues() {
        let time = pictureTime - subtitleDelay
        let visible = subtitleIndex == nil ? [] : allCues.filter { $0.start <= time && time < $0.end }
        if visible != cues { cues = visible }
    }

    // MARK: Transport

    func togglePlayPause() { transport(nil, fromSystem: false) }

    func pause() { video.pause() }
    func resume() { video.play() }

    /// nil toggles.
    private func transport(_ play: Bool?, fromSystem: Bool) {
        // A press on the Siri Remote can also arrive as a system command: count it once.
        if let lastToggle, lastToggle.fromSystem != fromSystem, lastToggle.at.timeIntervalSinceNow > -0.4 { return }
        lastToggle = (fromSystem, Date())
        if play ?? (state != .playing) { video.play() } else { video.pause() }
        revealControls()
    }

    func perform(_ command: SystemCommand) {
        switch command {
        case .play: transport(true, fromSystem: true)
        case .pause: transport(false, fromSystem: true)
        case .toggle: transport(nil, fromSystem: true)
        case .skip(let seconds): skip(seconds)
        case .seek(let seconds): seek(to: seconds)
        case .next: playNext()
        case .previous: playPrevious()
        }
    }

    func skip(_ seconds: Double) { seek(to: time + seconds) }

    func seek(to seconds: Double) {
        guard isLoaded else { return }
        let destination = max(0, duration > 0 ? min(seconds, duration - 1) : seconds)
        time = destination
        seeks += 1
        seeksRunning += 1
        let seek = seeks, generation = generation
        revealControls()
        Task {
            await video.seek(to: destination)
            guard generation == self.generation else { return }
            seeksRunning -= 1
            if seek == seeks { send(.progress, event: "TimeUpdate") }
        }
    }

    func playNext() {
        guard let next, let context else { return }
        let ids = queue
        open(PlaybackTarget(itemID: next.id), context: context)
        queue = ids
    }

    func playPrevious() {
        guard time <= 5, let item, let context else { return seek(to: 0) }
        if let id = neighbour(-1) {
            let ids = queue
            open(PlaybackTarget(itemID: id), context: context)
            queue = ids
            return
        }
        guard let series = item.seriesId else { return seek(to: 0) }
        let generation = generation
        Task {
            guard let all = try? await context.jellyfin.episodes(series), generation == self.generation,
                  let index = all.firstIndex(where: { $0.id == item.id }),
                  let previous = all[..<index].last(where: { $0.mediaSources?.isEmpty == false }) else { return }
            open(PlaybackTarget(itemID: previous.id), context: context)
        }
    }

    func dismissNext() { nextDismissed = true }

    func skipSegment() {
        guard let segment = skippable else { return }
        seek(to: segment.end)
    }

    func dismissSegment() { skippedSegment = skippable }

    // MARK: Scrubbing

    func beginScrub() {
        guard isLoaded, scrub == nil, duration > 0 else { return }
        resumeAfterScrub = state == .playing
        video.pause()
        scrub = time
        preview.show(time)
        revealControls()
    }

    func moveScrub(by seconds: Double) {
        guard let scrub else { return }
        let position = max(0, min(scrub + seconds, duration - 1))
        self.scrub = position
        preview.show(position)
    }

    func endScrub(confirm: Bool) {
        guard let destination = scrub else { return }
        scrub = nil
        preview.hide()
        if confirm { seek(to: destination) }
        if resumeAfterScrub { video.play() }
        revealControls()
    }

    // MARK: Tracks and speed

    func selectAudio(_ index: Int) {
        guard isLoaded, index != audioIndex, audio.contains(where: { $0.id == index }) else { return }
        audioIndex = index
        if isTranscode { return reopen(audio: index, subtitle: subtitleIndex) }
        if let id = engineAudioID(index) { video.selectAudio(id) }
        updateBadges()
        send(.progress, event: "AudioTrackChange")
    }

    func selectSubtitle(_ index: Int?) {
        let index = index.flatMap { wanted in subtitles.contains { $0.id == wanted } ? wanted : nil }
        guard isLoaded, index != subtitleIndex else { return }
        let old = subtitleIndex
        subtitleIndex = index
        // A converted stream carries only the subtitle files: the others have to be burnt in by the server.
        if isTranscode, [old, index].compactMap({ $0 }).contains(where: { !sidecars.contains($0) }) {
            return reopen(audio: audioIndex, subtitle: index ?? -1)
        }
        pendingSubtitle = nil
        video.selectSubtitle(index.flatMap(engineSubtitleID))
        showCues()
        send(.progress, event: "SubtitleTrackChange")
    }

    func setSpeed(_ value: Double) {
        speed = value
        video.setRate(value)
        send(.progress, event: "PlaybackRateChange")
    }

    func setSound(_ sound: SoundOptions) {
        guard sound != self.sound else { return }
        preferences.sound = sound
        if isLoaded, !isTranscode { video.setSound(sound) }
    }

    func setSubtitleDelay(_ seconds: Double) {
        subtitleDelay = min(max(seconds, -30), 30)
        video.setSubtitleDelay(subtitleDelay)
        showCues()
    }

    func setFill(_ fill: Bool) {
        fills = fill
        video.setFill(fill)
    }

    /// Another file of the same title, from the same moment. Its tracks are not numbered the same.
    func setVersion(_ version: TitleVersion) {
        guard isLoaded, let context, version.id != source?.id else { return }
        VersionChoice.pick(version, among: version.item.versions)
        // A lighter file may not have the bitrate chosen for this one.
        let quality = PlaybackQuality.choices(for: version.source).contains(quality) ? quality : .original
        let ids = queue
        open(PlaybackTarget(itemID: version.item.id, startAt: time, sourceID: version.id, quality: quality), context: context)
        queue = ids
    }

    /// The server converts the file for anything but the original.
    func setQuality(_ quality: PlaybackQuality) {
        guard isLoaded, quality != self.quality else { return }
        self.quality = quality
        reopen(audio: audioIndex, subtitle: subtitleIndex ?? -1)
    }

    private func reopen(audio: Int?, subtitle: Int?) {
        guard let item, let context else { return }
        let ids = queue
        open(PlaybackTarget(itemID: item.id, startAt: time, audioIndex: audio, subtitleIndex: subtitle, sourceID: source?.id, quality: quality), context: context)
        queue = ids
    }

    private func engineAudioID(_ index: Int) -> Int? {
        let inside = (source?.mediaStreams ?? []).filter { $0.type == "Audio" && $0.isExternal != true }.map(\.index).sorted()
        let tracks = video.audioTracks.filter { !$0.isExternal }
        guard let position = inside.firstIndex(of: index), tracks.indices.contains(position) else { return nil }
        return tracks[position].id
    }

    private func engineSubtitleID(_ index: Int) -> Int? {
        let tracks = video.subtitleTracks
        if let position = sidecars.firstIndex(of: index) {
            let files = tracks.filter(\.isExternal)
            return files.indices.contains(position) ? files[position].id : nil
        }
        guard !isTranscode else { return nil }
        let inside = (source?.mediaStreams ?? []).filter { $0.type == "Subtitle" && $0.isExternal != true }.map(\.index).sorted()
        let embedded = tracks.filter { !$0.isExternal }
        guard let position = inside.firstIndex(of: index), embedded.indices.contains(position) else { return nil }
        return embedded[position].id
    }

    private func tracksChanged() {
        guard isLoaded else { return }
        if let pendingSubtitle, let id = engineSubtitleID(pendingSubtitle) {
            self.pendingSubtitle = nil
            video.selectSubtitle(id)
        }
        updateBadges()
    }

    private func updateBadges() {
        guard let source else { return }
        outputRange = video.outputRange
        var found = source.badges
        // What is on screen: of a converted video, nothing is taken from the file.
        let resolution = isTranscode ? receivedResolution : found.first { ["4K", "1080p", "720p"].contains($0) }
        let range = video.sourceRange.badge ?? (isTranscode ? [] : found).first { ["Dolby Vision", "HDR10+", "HDR10", "HLG"].contains($0) }
        let stream = source.mediaStreams?.first { $0.type == "Audio" && $0.index == audioIndex }
        let engineTrack = receivedAudio
        let atmos = engineTrack?.isAtmos == true || (!isTranscode && Self.isAtmos(stream))
        let channels = (isTranscode ? engineTrack?.channels : stream?.channels) ?? 0
        found = [resolution, range, atmos ? "Dolby Atmos" : channels >= 8 ? "7.1" : channels >= 6 ? "5.1" : nil].compactMap { $0 }
        if found != badges { badges = found }
    }

    var receivedResolution: String? { JFMediaStream.resolution(width: received.width, height: received.height) }

    /// The server sends one track, not numbered like those of the file.
    private var receivedAudio: VideoTrack? {
        let tracks = video.audioTracks
        let id = isTranscode ? video.activeAudioID : audioIndex.flatMap(engineAudioID)
        return tracks.first { $0.id == id } ?? (isTranscode ? tracks.first { !$0.isExternal } : nil)
    }

    struct DataRow: Identifiable {
        var id: String
        var file: String?
        var received: String?
    }

    /// The file on the server next to what reaches the TV. A row with nothing known is left out.
    func dataRows() -> [DataRow] {
        let file = source?.video
        let sound = source?.mediaStreams?.first { $0.type == "Audio" && $0.index == audioIndex }
        let track = receivedAudio
        func size(_ width: Int?, _ height: Int?) -> String? {
            guard let width, let height else { return nil }
            return "\(width) × \(height)"
        }
        func rate(_ value: Double?) -> String? { value.map { $0.formatted(.number.precision(.fractionLength(0...3))) } }
        func audio(_ codec: String?, _ profile: String?, _ channels: Int?, _ atmos: Bool) -> String? {
            let parts = [codec.map { Self.codecName($0, profile: profile) }, Self.channelsText(channels ?? 0), atmos ? "Atmos" : nil]
            let text = parts.compactMap { $0 }.joined(separator: " ")
            return text.isEmpty ? nil : text
        }
        let rows = [
            DataRow(id: "tv.player.data_playback", received: L10n.string(isTranscode ? "tv.player.data_converted" : "tv.player.data_direct")),
            DataRow(id: "tv.player.data_resolution", file: size(file?.width, file?.height), received: size(received.width, received.height)),
            DataRow(id: "tv.player.data_codec", file: file?.codec?.uppercased(), received: received.codec?.uppercased()),
            DataRow(id: "tv.player.data_bitrate", file: source?.bitrateText.map { L10n.string("tv.player.data_average", $0) },
                    received: video.receivedBitrate.flatMap(JFMediaSource.bitrateText)
                        .map { L10n.string(isTranscode ? "tv.player.data_announced" : "tv.player.data_now", $0) }),
            DataRow(id: "tv.player.data_fps", file: rate(file?.frameRate), received: rate(received.frameRate)),
            DataRow(id: "tv.player.data_range", file: file.map { $0.rangeName ?? "SDR" }, received: received.width == nil ? nil : video.sourceRange.badge ?? "SDR"),
            DataRow(id: "tv.player.data_sound", file: audio(sound?.codec, sound?.profile, sound?.channels, Self.isAtmos(sound)),
                    received: audio(track?.codec, isTranscode ? nil : sound?.profile, track?.channels, track?.isAtmos == true)),
            DataRow(id: "tv.player.data_ahead", received: video.secondsAhead.map { "\(Int($0)) s" }),
        ]
        return rows.filter { $0.file != nil || $0.received != nil }
    }

    private static func channelsText(_ channels: Int) -> String? {
        switch channels {
        case 8...: "7.1"
        case 6...: "5.1"
        case 2: "2.0"
        default: nil
        }
    }

    private static func isAtmos(_ stream: JFMediaStream?) -> Bool {
        [stream?.profile, stream?.displayTitle].contains { $0?.localizedCaseInsensitiveContains("atmos") == true }
    }

    private static func track(_ stream: JFMediaStream) -> Track {
        let locale = Locale(identifier: AppLanguage.bundle.preferredLocalizations.first ?? "en")
        let language = stream.language.flatMap { locale.localizedString(forLanguageCode: $0) }
        let title = language.map { $0.prefix(1).uppercased() + $0.dropFirst() }
            ?? stream.title ?? stream.displayTitle ?? "\(stream.index)"
        var detail: [String] = []
        if let name = stream.title, name != title { detail.append(name) }
        if stream.type == "Audio" {
            if isAtmos(stream) { detail.append("Dolby Atmos") } else if let codec = stream.codec { detail.append(codecName(codec, profile: stream.profile)) }
            if let channels = channelsText(stream.channels ?? 0) { detail.append(channels) }
        } else if stream.isForced == true {
            detail.append(L10n.string("tv.player.forced"))
        }
        return Track(id: stream.index, title: title, detail: detail.isEmpty ? nil : detail.joined(separator: " · "))
    }

    private static func codecName(_ codec: String, profile: String?) -> String {
        switch codec.lowercased() {
        case "eac3": "Dolby Digital+"
        case "ac3": "Dolby Digital"
        case "truehd": "Dolby TrueHD"
        case "dts", "dca": profile ?? "DTS"
        default: codec.uppercased()
        }
    }

    // MARK: Controls

    func revealControls() {
        controlsVisible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, state == .playing, scrub == nil, !panelVisible else { return }
            controlsVisible = false
        }
    }

    func hideControls() {
        hideTask?.cancel()
        controlsVisible = false
    }

    /// A message sent to this Apple TV from Jellyfin.
    func show(message: String) {
        self.message = message
        messageTask?.cancel()
        messageTask = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self.message = nil }
        }
    }

    // MARK: Now Playing

    private func updateNowPlaying(_ item: JFItem, client: JellyfinClient, generation: Int) {
        let subtitle = item.isEpisode ? [item.episodeCode, item.name].compactMap { $0 }.joined(separator: " · ") : nil
        video.setNowPlaying(title: item.headline, subtitle: subtitle, artwork: nil)
        guard let url = client.posterURL(item) else { return }
        Task {
            guard let image = try? await ImageLoader.shared.image(url: url, token: ""), generation == self.generation else { return }
            video.setNowPlaying(title: item.headline, subtitle: subtitle, artwork: image)
        }
    }

    // MARK: Reports

    private func startProgress() {
        progressTask?.cancel()
        progressTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { send(.progress, event: "TimeUpdate") }
            }
        }
    }

    private func stopReporting() {
        progressTask?.cancel()
        if isReporting { send(.stopped) }
        isReporting = false
    }

    /// Reports leave in order: a late progress must not follow the stop.
    private func send(_ kind: PlaybackReport.Kind, event: String? = nil) {
        guard isReporting, let item, let source, let context else { return }
        let report = PlaybackReport(
            kind: kind, itemID: item.id, sourceID: source.id, playSessionID: playSessionID, position: time,
            isPaused: state == .paused, rate: speed, isTranscode: isTranscode, audioIndex: audioIndex,
            subtitleIndex: subtitleIndex, event: event)
        let client = context.jellyfin
        let previous = reports
        // Leaving the app must not cut the last report.
        let background = kind == .stopped ? UIApplication.shared.beginBackgroundTask() : .invalid
        reports = Task {
            await previous?.value
            await client.report(report)
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }
}
