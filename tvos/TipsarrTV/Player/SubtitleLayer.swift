import SwiftUI

/// Draws the subtitle cues over the picture (the engine only hands them out).
struct SubtitleLayer: View {
    let model: PlayerModel

    var body: some View {
        GeometryReader { geometry in
            let picture = Self.picture(in: geometry.size, aspect: model.videoAspect)
            ZStack {
                ForEach(model.cues) { cue in
                    if case .image(let image, let position, let canvas) = cue.body {
                        bitmap(image, position: position, canvas: canvas, picture: picture)
                    }
                }
                VStack(spacing: 6) {
                    ForEach(model.cues) { cue in
                        if case .text(let text) = cue.body {
                            Text(text)
                                .font(.system(size: model.subtitleSize, weight: .semibold))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white)
                                .shadow(color: .black, radius: 2)
                                .shadow(color: .black.opacity(0.8), radius: 6, y: 2)
                        }
                    }
                }
                .padding(.horizontal, TVLayout.edge * 2)
                .padding(.bottom, max(model.controlsVisible ? 300 : 70, geometry.size.height - picture.maxY + 30))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func bitmap(_ image: CGImage, position: CGRect, canvas: CGSize, picture: CGRect) -> some View {
        // A canvas of another height than the video (cropped rip) keeps the video's width, centred.
        let height = canvas.width > 0 ? picture.width * canvas.height / canvas.width : picture.height
        let size = CGSize(width: position.width * picture.width, height: position.height * height)
        return Image(decorative: image, scale: 1)
            .resizable()
            .frame(width: size.width, height: size.height)
            .position(x: picture.minX + position.minX * picture.width + size.width / 2,
                      y: picture.midY - height / 2 + position.minY * height + size.height / 2)
    }

    private static func picture(in size: CGSize, aspect: Double) -> CGRect {
        guard size.width > 0, size.height > 0, aspect > 0 else { return .zero }
        let width = min(size.width, size.height * aspect), height = width / aspect
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
}
