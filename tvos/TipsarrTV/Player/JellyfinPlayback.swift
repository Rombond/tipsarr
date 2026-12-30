import Foundation

/// Picture quality asked for. Anything but the original is converted by the server, which picks the resolution for the bitrate.
struct PlaybackQuality: Hashable, Sendable {
    /// Bits per second, sound included; nil for the original file.
    var bitrate: Int?

    static let original = PlaybackQuality()
    /// The bitrates Jellyfin's own web player offers.
    private static let steps = [120_000_000, 80_000_000, 60_000_000, 40_000_000, 20_000_000, 15_000_000, 10_000_000, 8_000_000,
                                6_000_000, 4_000_000, 3_000_000, 1_500_000, 720_000, 420_000]

    /// The original, then what is lighter than the file: a conversion to more would only lose quality.
    static func choices(for source: JFMediaSource?) -> [PlaybackQuality] {
        let limit = source?.bitrate.flatMap { $0 > 0 ? $0 : nil } ?? .max
        return [.original] + steps.filter { $0 < limit }.map { PlaybackQuality(bitrate: $0) }
    }

    /// "6 Mb/s", "720 kb/s"; nil for the original.
    var label: String? {
        guard let bitrate else { return nil }
        return bitrate < 1_000_000 ? "\(bitrate / 1000) kb/s" : "\((Double(bitrate) / 1_000_000).formatted()) Mb/s"
    }
}

/// The Jellyfin calls of one playback: what to open, and what to tell the server while it runs.
extension JellyfinClient {
    /// `transcode` asks for the server's HLS stream instead of the original file.
    func playbackInfo(_ itemID: String, source: String?, start: Double, audio: Int?, subtitle: Int?, transcode: Bool,
                      quality: PlaybackQuality = .original) async throws -> JFPlaybackInfo {
        var body: [String: Any] = [
            "UserId": userID,
            "StartTimeTicks": JFTicks.ticks(start),
            "MaxStreamingBitrate": quality.bitrate ?? Self.maxBitrate,
            "EnableDirectPlay": !transcode,
            "EnableDirectStream": !transcode,
            "EnableTranscoding": true,
            "AutoOpenLiveStream": true,
            "DeviceProfile": Self.deviceProfile,
        ]
        if let source { body["MediaSourceId"] = source }
        if let audio { body["AudioStreamIndex"] = audio }
        if let subtitle { body["SubtitleStreamIndex"] = subtitle }
        return try await post("Items/\(itemID)/PlaybackInfo", json: body)
    }

    private static var maxBitrate: Int { 400_000_000 }

    /// The engine reads nearly everything, so the server has no reason to transcode.
    private static var deviceProfile: [String: Any] {
        let text = ["srt", "subrip", "ass", "ssa", "vtt", "webvtt", "mov_text"]
        let bitmap = ["pgssub", "pgs", "dvdsub", "dvbsub", "sup"]
        let subtitles = (text + bitmap).map { ["Format": $0, "Method": "Embed"] }
            // Files next to the video.
            + ["srt", "ass", "ssa", "vtt", "pgssub", "sup"].map { ["Format": $0, "Method": "External"] }
        return [
            "Name": JellyfinClient.clientName,
            "MaxStreamingBitrate": maxBitrate,
            "MaxStaticBitrate": maxBitrate,
            // No container or codec list: anything may be played as it is.
            "DirectPlayProfiles": [["Type": "Video"]],
            "TranscodingProfiles": [[
                "Type": "Video", "Context": "Streaming", "Protocol": "hls", "Container": "mp4",
                "VideoCodec": "hevc,h264", "AudioCodec": "eac3,ac3,aac", "MaxAudioChannels": "8",
                "BreakOnNonKeyFrames": true,
            ]],
            "SubtitleProfiles": subtitles,
            "CodecProfiles": [[String: Any]](),
        ]
    }

    /// The original file, untouched.
    func streamURL(_ itemID: String, source: JFMediaSource) -> URL {
        var query = ["static": "true", "mediaSourceId": source.id, "deviceId": device.id]
        if let tag = source.eTag { query["Tag"] = tag }
        return url("Videos/\(itemID)/stream", query)
    }

    /// A path Jellyfin hands out (transcode, subtitle file), without the token it puts in the query:
    /// the `Authorization` header carries it.
    func serverURL(_ path: String) -> URL? {
        guard var parts = URLComponents(string: path) else { return nil }
        parts.queryItems = parts.queryItems?.filter { !["apikey", "api_key"].contains($0.name.lowercased()) }
        guard var base = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        // The token is sent along: never to another server.
        if parts.host != nil {
            return parts.scheme == base.scheme && parts.host == base.host && parts.port == base.port ? parts.url : nil
        }
        let prefix = base.percentEncodedPath.hasSuffix("/") ? String(base.percentEncodedPath.dropLast()) : base.percentEncodedPath
        base.percentEncodedPath = prefix + parts.percentEncodedPath
        base.percentEncodedQuery = parts.percentEncodedQuery
        return base.url
    }

    func report(_ report: PlaybackReport) async {
        var body: [String: Any] = [
            "ItemId": report.itemID, "MediaSourceId": report.sourceID, "PositionTicks": JFTicks.ticks(report.position),
        ]
        if let session = report.playSessionID { body["PlaySessionId"] = session }
        let path: String
        if report.kind == .stopped {
            path = "Sessions/Playing/Stopped"
            body["Failed"] = false
        } else {
            path = report.kind == .start ? "Sessions/Playing" : "Sessions/Playing/Progress"
            body["IsPaused"] = report.isPaused
            body["CanSeek"] = true
            body["IsMuted"] = false
            body["PlaybackRate"] = report.rate
            body["PlayMethod"] = report.isTranscode ? "Transcode" : "DirectPlay"
            body["SubtitleStreamIndex"] = report.subtitleIndex ?? -1
            if let audio = report.audioIndex { body["AudioStreamIndex"] = audio }
            if let event = report.event { body["EventName"] = event }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        _ = try? await send("POST", path, body: data)
        if report.kind == .stopped, report.isTranscode, let session = report.playSessionID {
            _ = try? await send("DELETE", "Videos/ActiveEncodings", query: ["deviceId": device.id, "playSessionId": session])
        }
    }
}

struct PlaybackReport: Sendable {
    enum Kind: Sendable { case start, progress, stopped }
    var kind: Kind
    var itemID: String
    var sourceID: String
    var playSessionID: String?
    var position: Double
    var isPaused = false
    var rate = 1.0
    var isTranscode = false
    var audioIndex: Int?
    var subtitleIndex: Int?
    var event: String?
}
