import CoreGraphics
import Observation

/// The picture above the timeline while the person moves through the video, read from the video itself.
@MainActor @Observable
final class ScrubPreview {
    private(set) var image: CGImage?

    /// Opened at the first use: it reads the video over a connection of its own.
    private var frames: VideoFrames?
    private var makeFrames: (() -> VideoFrames?)?
    private var wanted: Double?
    private var work: Task<Void, Never>?

    func prepare(_ frames: @escaping () -> VideoFrames?) {
        close()
        makeFrames = frames
    }

    /// Only the last position asked for matters: the ones passed over while a picture loads are skipped.
    func show(_ seconds: Double) {
        wanted = seconds
        guard work == nil else { return }
        if frames == nil { frames = makeFrames?() }
        guard let frames else { return }
        work = Task {
            while let seconds = wanted, !Task.isCancelled {
                wanted = nil
                let found = await frames.picture(at: seconds)
                guard !Task.isCancelled else { return }
                if let found { image = found }
            }
            if !Task.isCancelled { work = nil }
        }
    }

    /// The person let go of the timeline.
    func hide() {
        work?.cancel()
        work = nil
        wanted = nil
        image = nil
    }

    func close() {
        hide()
        makeFrames = nil
        if let frames { Task { await frames.close() } }
        frames = nil
    }
}
