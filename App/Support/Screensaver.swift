import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// How long Now Playing is left alone before a visualizer opens.
enum Screensaver {
    static let key = "screensaverAfter"
    /// In seconds. Zero is never.
    static let standard = 30
    static let choices = [30, 60, 120, 300, 600, 0]

    static func label(_ seconds: Int) -> String {
        if seconds == 0 { return "Never" }
        if seconds < 60 { return "\(seconds) seconds" }
        return seconds == 60 ? "1 minute" : "\(seconds / 60) minutes"
    }

    /// It used to be a switch.
    static func bringOver(_ defaults: UserDefaults = .standard) {
        let old = "visualizerWhenIdle"
        guard defaults.object(forKey: old) != nil else { return }
        if !defaults.bool(forKey: old), defaults.object(forKey: key) == nil { defaults.set(0, forKey: key) }
        defaults.removeObject(forKey: old)
    }
}

/// Opens the visualizer once nobody has touched the remote for a while.
struct OpensVisualizer: ViewModifier {
    let isScrubbing: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @AppStorage(Screensaver.key) private var seconds = Screensaver.standard
    @State private var touched = 0

    func body(content: Content) -> some View {
        let isPlaying = model.deck.isPlaying
        // Otherwise it would cover up why there's no sound.
        let opens = isPlaying && !model.player.isReconnecting
        content
            .background { RemotePresses { touched += 1 } }
            // A swipe moves the focus without a press.
            .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)) { _ in touched += 1 }
            // The next song starting is no sign of anybody, so it isn't here.
            .task(id: [touched, seconds, isScrubbing ? 1 : 0, opens ? 1 : 0]) {
                guard seconds > 0, !isScrubbing, opens else { return }
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled { openPage(.visualizer) }
            }
            // The Apple TV's own could come first.
            .keepsAwake(seconds > 0 && isPlaying)
    }
}

/// Hears every press of the remote, and leaves it to whatever it's for.
private struct RemotePresses: UIViewRepresentable {
    let heard: () -> Void

    func makeUIView(context: Context) -> Listener { Listener() }
    func updateUIView(_ view: Listener, context: Context) { view.recognizer.heard = heard }

    final class Listener: UIView {
        let recognizer = Recognizer()

        override func willMove(toWindow window: UIWindow?) {
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }
    }

    final class Recognizer: UIGestureRecognizer {
        var heard: () -> Void = {}

        init() {
            super.init(target: nil, action: nil)
            allowedPressTypes = [UIPress.PressType.select, .playPause, .menu, .upArrow, .downArrow, .leftArrow, .rightArrow].map { NSNumber(value: $0.rawValue) }
            cancelsTouchesInView = false
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            heard()
            state = .failed
        }
    }
}

extension View {
    /// Holds off the Apple TV's own screen saver while this is on screen.
    func keepsAwake(_ isOn: Bool = true) -> some View { modifier(KeepsAwake(isOn: isOn)) }
}

private struct KeepsAwake: ViewModifier {
    /// Pages overlap as one replaces another, so each only speaks for itself.
    private static var reasons: Set<UUID> = [] {
        didSet { UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty }
    }

    let isOn: Bool
    @State private var id = UUID()
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .onAppear { isVisible = true }
            .onDisappear {
                isVisible = false
                Self.reasons.remove(id)
            }
            .onChange(of: isOn && isVisible) { if isOn, isVisible { Self.reasons.insert(id) } else { Self.reasons.remove(id) } }
    }
}
