import AVKit
import SwiftUI

/// A trailer: the file the server keeps for Teasers when it has it, else the YouTube app (tvOS has no browser).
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
