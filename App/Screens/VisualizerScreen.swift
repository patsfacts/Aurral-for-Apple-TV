import PlaybackKit
import SwiftUI

/// The song as a moving picture. Opens by itself when the player is left alone,
/// and any button but left and right goes back.
struct VisualizerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ImageStore.self) private var images
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.accessibilityDimFlashingLights) private var dimsFlashes
    @AppStorage("visualizerScene") private var sceneIndex = 0
    @State private var colors: [SIMD3<Float>] = []
    /// Moves every minute, so nothing stays on one part of the screen for long.
    @State private var spot = 0

    private var deck: any Deck { model.deck }
    private var scene: VisualizerView.Scene { .init(rawValue: sceneIndex) ?? .halo }

    var body: some View {
        ZStack {
            Color.black
            VisualizerView(scene: scene, colors: colors, center: center, isPlaying: deck.isPlaying, isCalm: reducesMotion || dimsFlashes) { [model] in
                model.connect.remote == nil ? model.player.levels : nil
            }
            if let item = deck.current { words(item).animation(.easeInOut(duration: 0.8), value: item.id) }
            Button { dismiss() } label: { Color.clear.contentShape(.rect) }
                .buttonStyle(UnseenStyle())
                .onMoveCommand { direction in
                    switch direction {
                    case .left: change(-1)
                    case .right: change(1)
                    default: dismiss()
                    }
                }
                .accessibilityLabel("Visualizer. Left and right change the picture.")
        }
        .frame(width: 1920, height: 1080)
        .ignoresSafeArea()
        .surprises(inFront: true)
        .task(id: deck.current?.artworkPath) {
            guard let path = deck.current?.artworkPath else { return }
            let image = await images.image(path, size: .tiny)
            if !Task.isCancelled { colors = Palette.colors(of: image) }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                withAnimation(reducesMotion ? .easeInOut(duration: 1) : .easeInOut(duration: 20)) { spot += 1 }
            }
        }
        // Moving pictures aren't idle, but a paused one is.
        .onChange(of: deck.isPlaying, initial: true) { UIApplication.shared.isIdleTimerDisabled = deck.isPlaying }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var center: SIMD2<Float> { SIMD2(Float(0.5 + offset.width / 1920), Float(0.5 + offset.height / 1080)) }
    private var offset: CGSize { [CGSize(width: 0, height: 0), CGSize(width: 36, height: -18), CGSize(width: -30, height: 16), CGSize(width: 18, height: 22)][spot % 4] }

    @ViewBuilder private func words(_ item: PlaybackItem) -> some View {
        switch scene {
        case .halo:
            Artwork(path: item.artworkPath, size: .large).clipShape(.circle).frame(width: 610)
                .modifier(Turning(isTurning: deck.isPlaying && !reducesMotion))
                .offset(offset)
            title(item, size: 46).frame(maxWidth: 560, maxHeight: .infinity, alignment: .bottomLeading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(80)
        case .aurora:
            HStack(alignment: .bottom, spacing: 80) {
                Artwork(path: item.artworkPath, size: .large).frame(width: 640).shadow(color: .black.opacity(0.5), radius: 60, y: 30)
                title(item, size: 64).frame(maxWidth: 700, alignment: .leading)
            }
            .offset(x: offset.width * 2, y: offset.height * 2)
        case .skyline:
            HStack(spacing: 28) {
                Artwork(path: item.artworkPath, size: .grid).frame(width: 130)
                title(item, size: 46)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(80).offset(offset)
        }
    }

    private func title(_ item: PlaybackItem, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title).titleStyle(size).lineLimit(2)
            Text(item.artist).font(.system(size: size * 0.6, weight: .medium)).opacity(0.7).lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.85))
        .shadow(color: .black.opacity(0.5), radius: 12)
    }

    private func change(_ by: Int) {
        let count = VisualizerView.Scene.allCases.count
        withAnimation(.easeInOut(duration: 0.6)) { sceneIndex = (sceneIndex + by + count) % count }
    }
}

private struct UnseenStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Turns like a record, and stops where it is.
private struct Turning: ViewModifier {
    let isTurning: Bool
    @State private var angle = 0.0
    @State private var since: Date?

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: !isTurning)) { time in
            content.rotationEffect(.degrees(angle + (since.map { time.date.timeIntervalSince($0) * 12 } ?? 0)))
        }
        .onChange(of: isTurning, initial: true) {
            if isTurning { since = .now } else if let since {
                angle += Date.now.timeIntervalSince(since) * 12
                self.since = nil
            }
        }
    }
}

/// Opens the visualizer once nobody has touched the remote for a while.
struct OpensVisualizer: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @AppStorage("visualizerWhenIdle") private var isOn = true
    @State private var touched = 0

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)) { _ in touched += 1 }
            .task(id: [touched, isOn ? 1 : 0, model.deck.isPlaying ? 1 : 0, model.surprise == nil ? 1 : 0]) {
                // Snow piling up is worth staying for.
                guard isOn, model.deck.isPlaying, model.surprise == nil else { return }
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { openPage(.visualizer) }
            }
    }
}
