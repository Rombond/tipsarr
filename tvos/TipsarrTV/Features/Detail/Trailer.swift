import AVKit
import SwiftUI

/// A trailer, played inside the app: the server fetches the file when asked (the resolver behind Teasers).
/// Without that, the YouTube app opens it (tvOS has no browser).
struct Trailer: Identifiable {
    var id: String
    var url: URL
    var token: String

    /// Nil when the server has no file for this trailer.
    @concurrent static func onServer(_ key: String, _ context: TVContext) async -> Trailer? {
        let url = context.account.serverURL.appending(path: "api/v1/teasers/video/\(key)")
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Bearer \(context.account.token)", forHTTPHeaderField: "Authorization")
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 206, http.mimeType == "video/mp4" else { return nil }
        return Trailer(id: key, url: url, token: context.account.token)
    }

    private struct Prepared: Decodable {
        var status: String
        var videoUrl: String?
    }

    /// Asks the server to fetch it and waits, a minute at most. Nil when it cannot.
    @concurrent static func prepared(_ key: String, _ route: MediaRoute, _ context: TVContext) async -> Trailer? {
        var request = URLRequest(url: context.account.serverURL.appending(path: "api/v1/media/\(route.type.rawValue)/\(route.tmdbId)/trailer"),
                                 timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(context.account.token)", forHTTPHeaderField: "Authorization")
        let end = Date.now.addingTimeInterval(60)
        while Date.now < end, !Task.isCancelled {
            guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
                  let answer = try? JSONDecoder().decode(Prepared.self, from: data) else { return nil }
            if answer.status == "ready" { return await onServer(key, context) }
            if answer.status == "failed" { return nil }
            try? await Task.sleep(for: .seconds(1.5))
        }
        return nil
    }

    /// False when the YouTube app is not installed.
    @MainActor static func openYouTube(_ key: String) async -> Bool {
        guard let url = URL(string: "youtube://www.youtube.com/watch?v=\(key)") else { return false }
        return await UIApplication.shared.open(url)
    }
}

struct TrailerScreen: View {
    let trailer: Trailer
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VideoPlayer(player: player)
            .ignoresSafeArea()
            .task {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let asset = AVURLAsset(url: trailer.url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer \(trailer.token)"]])
                let item = AVPlayerItem(asset: asset)
                let player = AVPlayer(playerItem: item)
                self.player = player
                player.play()
                for await _ in NotificationCenter.default.notifications(named: .AVPlayerItemDidPlayToEndTime, object: item) { return dismiss() }
            }
            .onDisappear { player?.pause() }
    }
}
