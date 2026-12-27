import AurralKit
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
    @AppStorage("visualizerScene") private var sceneIndex = VisualizerView.Scene.drift.rawValue
    @State private var colors: [SIMD3<Float>] = []
    /// Moves every minute, so nothing stays on one part of the screen for long.
    @State private var spot = 0
    private enum Hint { case full, short }
    @State private var hint: Hint?
    @State private var hints = 0

    private var deck: any Deck { model.deck }
    private var scene: VisualizerView.Scene { .init(rawValue: sceneIndex) ?? .drift }

    var body: some View {
        ZStack {
            Color.black
            let levels = { [model] in model.connect.remote == nil ? model.player.levels : nil }
            if scene == .wall {
                CoverWall(playing: deck.current?.artworkPath, isPlaying: deck.isPlaying, isCalm: reducesMotion || dimsFlashes, levels: levels).transition(.opacity)
            } else if scene == .drift {
                DriftingSong(item: deck.current).transition(.opacity)
            } else {
                VisualizerView(scene: scene, colors: colors, center: center, isPlaying: deck.isPlaying, isCalm: reducesMotion || dimsFlashes, levels: levels).transition(.opacity)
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
                .accessibilityLabel((deck.current.map { "\($0.title), \($0.artist). " } ?? "") + "Visualizer. Left and right change the picture.")
        }
        .frame(width: 1920, height: 1080)
        .ignoresSafeArea()
        // One of them is for keeping calm.
        .surprises(inFront: true, isHidden: scene == .drift)
        // Bottom right, where none of the pictures have words, and over the snow.
        .overlay(alignment: .bottomTrailing) {
            if let hint {
                VisualizerHint(scene: scene, saysHow: hint == .full)
                    .padding(.trailing, 80).padding(.bottom, 60)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let error = deck.errorMessage, model.player.isReconnecting || !deck.isPlaying {
                Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 26)).foregroundStyle(.orange)
                    .padding(80).offset(offset).allowsHitTesting(false).transition(.opacity)
            }
        }
        .ignoresSafeArea()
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
        .task(id: hints) {
            withAnimation(.easeOut(duration: 0.4)) { hint = hints == 0 ? .full : .short }
            try? await Task.sleep(for: .seconds(hints == 0 ? 6 : 3))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.4)) { hint = nil } }
        }
        // Moving pictures aren't idle, but a paused one is.
        .keepsAwake(deck.isPlaying)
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
        case .wall:
            title(item, size: 60).frame(maxWidth: 1100, maxHeight: .infinity, alignment: .bottomLeading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(80).offset(offset)
                .background { LinearGradient(stops: [.init(color: .clear, location: 0.6), .init(color: .black.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom) }
        case .words:
            SungLine(item: item).offset(offset)
            HStack(spacing: 28) {
                Artwork(path: item.artworkPath, size: .grid).frame(width: 110)
                title(item, size: 38)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(80).offset(offset)
        case .drift: EmptyView()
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
        let order = VisualizerView.Scene.order, next = order[((order.firstIndex(of: scene) ?? 0) + by + order.count) % order.count]
        withAnimation(.easeInOut(duration: 0.6)) { sceneIndex = next.rawValue }
        hints += 1
        AccessibilityNotification.Announcement(next.name).post()
    }
}

private struct UnseenStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Just the line being sung, as large as it fits.
private struct SungLine: View {
    let item: PlaybackItem
    @Environment(AppModel.self) private var model
    @State private var lyrics: Lyrics?
    @State private var hasLoaded = false
    @State private var active: Int?

    var body: some View {
        ZStack {
            if let line = active.flatMap({ index in lyrics?.lines.first { $0.id == index } }), !line.isBreak {
                VStack(spacing: 18) {
                    Text(line.text).titleStyle(118).lineLimit(3).minimumScaleFactor(0.5)
                    ForEach(line.extras, id: \.self) { Text($0).font(.system(size: 44, weight: .semibold)).opacity(0.75) }
                }
                .multilineTextAlignment(.center)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
                .id(line.id)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94)).combined(with: .offset(y: 46)), removal: .opacity.combined(with: .offset(y: -46))))
            } else if hasLoaded, lyrics?.isTimed != true {
                Text("No timed lyrics for this song").font(.system(size: 34, weight: .medium)).opacity(0.6)
            }
        }
        .foregroundStyle(.white)
        .frame(width: 1560, height: 620)
        .animation(.smooth(duration: 0.45), value: active)
        .task(id: item.mediaKey) {
            lyrics = nil
            active = nil
            hasLoaded = false
            let found = try? await model.lyrics(for: item)
            guard !Task.isCancelled else { return }
            lyrics = found ?? nil
            hasLoaded = true
            guard let lyrics, lyrics.isTimed else { return }
            while !Task.isCancelled {
                // A touch early, as on the Lyrics page.
                let index = lyrics.index(at: model.deck.currentTime + 0.15).map { lyrics.lines[$0].id }
                if index != active { active = index }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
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
