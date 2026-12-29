import SwiftUI
import UIKit

/// The whole screen as one focusable target: clicks, holds and swipes of the Siri Remote, which SwiftUI
/// cannot tell apart. Menu is left to `onExitCommand`.
struct RemoteInput: UIViewRepresentable {
    enum Event {
        case touch, select, playPause, up, down, scrubStart
        /// Seconds to jump.
        case skip(Double)
        /// Move while scrubbing: part of the surface's width swiped, and seconds from a held click.
        case scrub(fraction: Double, seconds: Double)
    }

    var onEvent: (Event) -> Void

    func makeUIView(context: Context) -> InputView { InputView() }
    func updateUIView(_ view: InputView, context: Context) { view.onEvent = onEvent }

    final class InputView: UIView {
        var onEvent: (Event) -> Void = { _ in }
        private var hold: Task<Void, Never>?
        private var held = false
        private var swipe: Swipe?
        private var panned = 0.0

        private enum Swipe { case horizontal, down, ignored }

        override init(frame: CGRect) {
            super.init(frame: frame)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            pan.cancelsTouchesInView = false
            addGestureRecognizer(pan)
            isAccessibilityElement = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var canBecomeFocused: Bool { true }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            onEvent(.touch)
            super.touchesBegan(touches, with: event)
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let type = presses.first?.type else { return super.pressesBegan(presses, with: event) }
            switch type {
            case .select: onEvent(.select)
            case .playPause: onEvent(.playPause)
            case .upArrow: onEvent(.up)
            case .downArrow: onEvent(.down)
            case .leftArrow: startHold(-1)
            case .rightArrow: startHold(1)
            default: super.pressesBegan(presses, with: event)
            }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            switch presses.first?.type {
            case .leftArrow: endHold(-1)
            case .rightArrow: endHold(1)
            case .select, .playPause, .upArrow, .downArrow: break
            default: super.pressesEnded(presses, with: event)
            }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            hold?.cancel()
            super.pressesCancelled(presses, with: event)
        }

        /// A short click skips; a held one scrubs, faster the longer it is held.
        private func startHold(_ direction: Double) {
            hold?.cancel()
            held = false
            hold = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                held = true
                onEvent(.scrubStart)
                var step = 5.0
                while !Task.isCancelled {
                    onEvent(.scrub(fraction: 0, seconds: direction * step))
                    step = min(step * 1.12, 60)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }

        private func endHold(_ direction: Double) {
            hold?.cancel()
            if !held { onEvent(.skip(direction * 10)) }
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard bounds.width > 0 else { return }
            let move = pan.translation(in: self)
            switch pan.state {
            case .began:
                swipe = nil
                panned = 0
            case .changed:
                if swipe == nil {
                    // Far enough that resting a thumb does nothing.
                    if abs(move.x) > 150, abs(move.x) > abs(move.y) * 1.5 {
                        swipe = .horizontal
                        panned = move.x
                        onEvent(.scrubStart)
                    } else if move.y > 300, move.y > abs(move.x) * 1.5 {
                        swipe = .down
                        onEvent(.down)
                    } else if abs(move.y) > 300 {
                        swipe = .ignored
                    }
                } else if swipe == .horizontal {
                    onEvent(.scrub(fraction: (move.x - panned) / bounds.width, seconds: 0))
                    panned = move.x
                }
            default:
                swipe = nil
            }
        }
    }
}
