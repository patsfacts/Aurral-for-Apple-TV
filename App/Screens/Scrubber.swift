import PlaybackKit
import SwiftUI
import UIKit

/// The song's progress. Swiping previews a new place, which Select jumps to and
/// Back gives up. Clicking left or right moves ten seconds and jumps by itself.
struct Scrubber: View {
    /// True while a new place is being chosen, so the page can dim the rest.
    @Binding var isScrubbing: Bool

    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }
    @State private var target: Double?
    @State private var isFocused = false
    @State private var jump: Task<Void, Never>?

    private let barHeight: CGFloat = 24
    private let markerHeight: CGFloat = 52

    var body: some View {
        VStack(spacing: 22) {
            bar
            HStack {
                Text(player.position.clock)
                Spacer()
                Text("−" + max(0, player.duration.rounded() - player.position.rounded(.down)).clock)
            }
            .overlay {
                if target != nil, jump == nil {
                    Text("Select to jump. Back returns to \(player.position.clock).").foregroundStyle(.white)
                }
            }
            .font(.system(size: 25, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
        }
        .animation(.easeOut(duration: 0.15), value: isFocused)
        .onChange(of: target != nil) { isScrubbing = target != nil }
        .onChange(of: player.current?.id) { cancel() }
        .onDisappear { cancel() }
    }

    private var bar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = isFocused ? barHeight : 10
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.3))
                    if let target {
                        Rectangle().fill(.white.opacity(0.6)).frame(width: width * fraction(max(target, player.position)))
                    }
                    Rectangle().fill(.white).frame(width: width * fraction(min(target ?? .infinity, player.position)))
                }
                .frame(height: height)
                .clipShape(.capsule)
                if let target {
                    Capsule().fill(.white).frame(width: 8, height: markerHeight)
                        .overlay(alignment: .bottom) {
                            Text(target.clock)
                                .font(.system(size: 38, weight: .bold)).monospacedDigit().foregroundStyle(.black)
                                .fixedSize()
                                .padding(.horizontal, 28).frame(height: 70)
                                .background(Color(white: 0.95), in: .rect(cornerRadius: 20))
                                .offset(y: -66)
                        }
                        .offset(x: width * fraction(target) - 4)
                } else if isFocused {
                    Circle().fill(.white).shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                        .frame(width: 38, height: 38)
                        .offset(x: width * fraction(player.position) - 19)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: markerHeight)
        // Room for the marker, without pushing anything else around.
        .padding(.vertical, (barHeight - markerHeight) / 2)
        .overlay {
            RemoteSurface(
                isScrubbing: target != nil,
                value: "\(player.position.clock) of \(player.duration.clock)",
                onFocus: { isFocused = $0 },
                onSwipe: { swipe($0) },
                onStep: { step($0) },
                onSelect: { commit() },
                onCancel: { cancel() }
            )
        }
    }

    private func fraction(_ seconds: Double) -> Double {
        player.duration > 0 ? min(max(0, seconds / player.duration), 1) : 0
    }

    private func move(by seconds: Double) {
        guard player.duration > 0, !player.isIdle else { return }
        target = min(max(0, (target ?? player.position) + seconds), player.duration)
    }

    /// `amount` is a share of the whole bar.
    private func swipe(_ amount: Double) {
        jump?.cancel()
        jump = nil
        move(by: amount * player.duration)
    }

    /// Several clicks in a row add up to one jump.
    private func step(_ seconds: Double) {
        // While choosing by swipe, a click only nudges.
        let jumpsByItself = target == nil || jump != nil
        move(by: seconds)
        guard jumpsByItself, target != nil else { return }
        jump?.cancel()
        jump = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { commit() }
        }
    }

    private func commit() {
        if let target { player.seek(to: target) }
        cancel()
    }

    private func cancel() {
        jump?.cancel()
        jump = nil
        target = nil
    }
}

/// Reads the Siri Remote directly, because SwiftUI on tvOS only reports a swipe
/// as a single step.
private struct RemoteSurface: UIViewRepresentable {
    let isScrubbing: Bool
    let value: String
    let onFocus: (Bool) -> Void
    let onSwipe: (Double) -> Void
    let onStep: (Double) -> Void
    let onSelect: () -> Void
    let onCancel: () -> Void

    func makeUIView(context: Context) -> RemoteView { RemoteView() }

    func updateUIView(_ view: RemoteView, context: Context) {
        view.actions = self
        view.back.isEnabled = isScrubbing
        view.accessibilityValue = value
    }

    final class RemoteView: UIView, UIGestureRecognizerDelegate {
        var actions: RemoteSurface?
        /// Takes Back only while there's something to give up.
        let back = UITapGestureRecognizer()
        private let pan = UIPanGestureRecognizer()
        private var lastX = 0.0
        private var repeating: Task<Void, Never>?

        override init(frame: CGRect) {
            super.init(frame: frame)
            pan.allowedTouchTypes = [UITouch.TouchType.indirect.rawValue as NSNumber]
            pan.addTarget(self, action: #selector(panned))
            pan.delegate = self
            back.allowedPressTypes = [UIPress.PressType.menu.rawValue as NSNumber]
            back.addTarget(self, action: #selector(backPressed))
            back.isEnabled = false
            addGestureRecognizer(pan)
            addGestureRecognizer(back)
            isAccessibilityElement = true
            accessibilityLabel = "Position"
            accessibilityTraits = .adjustable
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override var canBecomeFocused: Bool { true }

        override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
            actions?.onFocus(isFocused)
            if !isFocused { stopRepeating() }
        }

        /// A sideways swipe is rarely perfectly level, so it mustn't move focus away.
        override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
            if context.previouslyFocusedView !== self { return true }
            return actions?.isScrubbing != true && pan.state != .began && pan.state != .changed
        }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === pan else { return true }
            let velocity = pan.velocity(in: self)
            return isFocused && abs(velocity.x) > abs(velocity.y)
        }

        @objc private func panned() {
            let x = pan.translation(in: self).x
            if pan.state == .began { lastX = 0 }
            guard pan.state == .began || pan.state == .changed else { return }
            // Slow swipes are for precision, fast ones for distance.
            let gain = 0.12 + 0.38 * min(1, abs(pan.velocity(in: self).x) / 6000)
            actions?.onSwipe((x - lastX) / 1920 * gain)
            lastX = x
        }

        @objc private func backPressed() { actions?.onCancel() }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            switch presses.first?.type {
            case .leftArrow: startRepeating(-10)
            case .rightArrow: startRepeating(10)
            case .select: break
            default: super.pressesBegan(presses, with: event)
            }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            switch presses.first?.type {
            case .leftArrow, .rightArrow: stopRepeating()
            case .select: actions?.onSelect()
            default: super.pressesEnded(presses, with: event)
            }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            stopRepeating()
            super.pressesCancelled(presses, with: event)
        }

        private func startRepeating(_ seconds: Double) {
            stopRepeating()
            actions?.onStep(seconds)
            repeating = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                while !Task.isCancelled {
                    self?.actions?.onStep(seconds)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }

        private func stopRepeating() {
            repeating?.cancel()
            repeating = nil
        }

        override func accessibilityIncrement() { actions?.onStep(10) }
        override func accessibilityDecrement() { actions?.onStep(-10) }
    }
}
