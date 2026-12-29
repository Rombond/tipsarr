import SwiftUI

/// Lets Jellyfin (other apps, Jarvis) start and drive playback on this Apple TV.
struct RemoteControl: ViewModifier {
    let context: TVContext

    @Environment(\.scenePhase) private var scenePhase
    @Environment(PlaybackCenter.self) private var playback
    @Environment(TVSession.self) private var session

    func body(content: Content) -> some View {
        content
            .onAppear { RemoteLink.shared.start(context, playback: playback) }
            // Only signing out stops listening: the player covering this screen must not.
            .onDisappear {
                if session.account?.jellyfinToken != context.account.jellyfinToken { RemoteLink.shared.stop() }
            }
            // A renamed room is a new device name.
            .onChange(of: context) { RemoteLink.shared.start(context, playback: playback) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { RemoteLink.shared.start(context, playback: playback) }
                if phase == .background { RemoteLink.shared.stop() }
            }
    }
}

/// The websocket Jellyfin sends its orders through. Kept open while the app is on screen.
@MainActor
private final class RemoteLink {
    static let shared = RemoteLink()

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 90
        return URLSession(configuration: configuration)
    }()

    private var context: TVContext?
    private var playback: PlaybackCenter?
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var keepAlive: Task<Void, Never>?
    private var lastReceived = Date()

    func start(_ context: TVContext, playback: PlaybackCenter) {
        self.playback = playback
        guard loop == nil || context.jellyfin != self.context?.jellyfin else { return }
        stop()
        self.context = context
        let client = context.jellyfin
        loop = Task { await run(client) }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        keepAlive?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func run(_ client: JellyfinClient) async {
        var delay = 1.0
        while !Task.isCancelled {
            guard let request = Self.request(client) else { return }
            let socket = Self.session.webSocketTask(with: request)
            // Episodes queued by the dozen make long messages.
            socket.maximumMessageSize = 4 << 20
            self.socket = socket
            socket.resume()
            lastReceived = Date()
            startKeepAlive(socket, every: 30)
            do {
                try await Self.announce(client)
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard !Task.isCancelled else { break }
                    lastReceived = Date()
                    delay = 1
                    if case .string(let text) = message { handle(text, socket: socket) }
                }
            } catch {}
            guard !Task.isCancelled else { return }
            keepAlive?.cancel()
            socket.cancel()
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 15)
        }
    }

    /// The token goes in the header: addresses end up in server logs.
    private static func request(_ client: JellyfinClient) -> URLRequest? {
        guard var parts = URLComponents(url: client.url("socket", ["deviceId": client.device.id]), resolvingAgainstBaseURL: false)
        else { return nil }
        parts.scheme = parts.scheme?.lowercased() == "https" ? "wss" : "ws"
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue(client.authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    /// Tells Jellyfin this device can be chosen as a target.
    private static func announce(_ client: JellyfinClient) async throws {
        let body: [String: Any] = [
            "PlayableMediaTypes": ["Video"],
            "SupportsMediaControl": true,
            "SupportsPersistentIdentifier": true,
            "SupportedCommands": ["Play", "PlayState", "SetAudioStreamIndex", "SetSubtitleStreamIndex", "DisplayMessage"],
        ]
        _ = try await client.send("POST", "Sessions/Capabilities/Full", body: JSONSerialization.data(withJSONObject: body))
    }

    private func startKeepAlive(_ socket: URLSessionWebSocketTask, every seconds: Double) {
        keepAlive?.cancel()
        keepAlive = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                // The server answers each one: silence means the link is dead.
                if lastReceived.timeIntervalSinceNow < -(seconds * 2 + 10) { return socket.cancel() }
                do { try await socket.send(.string(#"{"MessageType":"KeepAlive"}"#)) } catch { return socket.cancel() }
            }
        }
    }

    // MARK: Orders

    private struct Message: Decodable {
        var MessageType: String
    }

    private struct Envelope<Payload: Decodable>: Decodable {
        var Data: Payload
    }

    private struct PlayOrder: Decodable {
        var PlayCommand: String?
        var ItemIds: [String]?
        var StartIndex: Int?
        var StartPositionTicks: Int64?
        var AudioStreamIndex: Int?
        var SubtitleStreamIndex: Int?
        var MediaSourceId: String?
    }

    private struct StateOrder: Decodable {
        var Command: String
        var SeekPositionTicks: Int64?
    }

    private struct GeneralOrder: Decodable {
        var Name: String
        var Arguments: [String: String]?
    }

    private func handle(_ text: String, socket: URLSessionWebSocketTask) {
        let data = Data(text.utf8)
        func payload<T: Decodable>() -> T? { try? JSONDecoder().decode(Envelope<T>.self, from: data).Data }
        switch (try? JSONDecoder().decode(Message.self, from: data))?.MessageType {
        case "ForceKeepAlive":
            if let timeout: Int = payload(), timeout > 1 { startKeepAlive(socket, every: Double(timeout) / 2) }
        case "Play":
            if let order: PlayOrder = payload() { play(order) }
        case "Playstate":
            if let order: StateOrder = payload() { apply(order) }
        case "GeneralCommand":
            if let order: GeneralOrder = payload() { apply(order) }
        default:
            break
        }
    }

    private func play(_ order: PlayOrder) {
        guard let context, let playback else { return }
        var ids = (order.ItemIds ?? []).map { $0.replacingOccurrences(of: "-", with: "").lowercased() }
        guard !ids.isEmpty else { return }
        let model = PlayerModel.shared
        let playing = model.screenID != nil
        if playing, order.PlayCommand == "PlayNext" || order.PlayCommand == "PlayLast" {
            return model.enqueue(ids, next: order.PlayCommand == "PlayNext")
        }
        if order.PlayCommand == "PlayShuffle" { ids.shuffle() }
        let index = order.StartIndex.flatMap { ids.indices.contains($0) ? $0 : nil } ?? 0
        let target = PlaybackTarget(
            itemID: ids[index], startAt: order.StartPositionTicks.map(JFTicks.seconds),
            audioIndex: order.AudioStreamIndex, subtitleIndex: order.SubtitleStreamIndex,
            sourceID: order.MediaSourceId)
        // A single title (or show) keeps its own "next episode".
        model.setQueue(ids.count > 1 ? ids : [])
        if playing {
            model.open(target, context: context)
        } else {
            playback.play(target.itemID, startAt: target.startAt, audioIndex: target.audioIndex,
                          subtitleIndex: target.subtitleIndex, sourceID: target.sourceID)
        }
    }

    private func apply(_ order: StateOrder) {
        let model = PlayerModel.shared
        guard let playback, model.screenID != nil else { return }
        switch order.Command {
        case "PlayPause": model.togglePlayPause()
        case "Pause": model.pause()
        case "Unpause": model.resume()
        case "Stop":
            Task {
                await model.end()
                playback.finished()
            }
        case "Seek": if let ticks = order.SeekPositionTicks { model.seek(to: JFTicks.seconds(ticks)) }
        case "Rewind": model.skip(-10)
        case "FastForward": model.skip(10)
        case "NextTrack": model.playNext()
        case "PreviousTrack": model.playPrevious()
        default: break
        }
    }

    private func apply(_ order: GeneralOrder) {
        let model = PlayerModel.shared
        guard model.screenID != nil else { return }
        let index = order.Arguments?["Index"].flatMap(Int.init)
        switch order.Name {
        case "SetAudioStreamIndex": if let index { model.selectAudio(index) }
        case "SetSubtitleStreamIndex": if let index { model.selectSubtitle(index < 0 ? nil : index) }
        case "DisplayMessage": if let text = order.Arguments?["Text"] { model.show(message: text) }
        default: break
        }
    }
}
