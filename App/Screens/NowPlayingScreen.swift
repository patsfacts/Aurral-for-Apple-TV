import PlaybackKit
import SwiftUI

enum PlayerPanel: Hashable { case upNext, signalPath }

struct NowPlayingScreen: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    @State private var isScrubbing = false
    @FocusState private var transportIsFocused: Bool

    var body: some View {
        Group {
            if let item = player.current {
                HStack(spacing: 100) {
                    Artwork(path: item.artworkPath, size: .large)
                        .frame(width: 740)
                        .shadow(color: .black.opacity(0.4), radius: 40, y: 24)
                    controls(item)
                }
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "waveform")
            }
        }
        .playerPage()
        .defaultFocus($transportIsFocused, true)
        // Fetched ahead, so Lyrics opens at once.
        .task(id: player.current?.mediaKey) {
            guard let item = player.current else { return }
            await model.favorites.lookUp(model.song(for: item))
            _ = try? await model.lyrics(for: item)
        }
    }

    private func controls(_ item: PlaybackItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.title).titleStyle(57).lineLimit(2)
            Text((item.isPreview ? "Preview · " : "") + item.artist).font(.system(size: 38)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).padding(.top, 14)
            Text(item.album).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 6)
            Scrubber(isScrubbing: $isScrubbing).padding(.top, 60)
            Group {
                TransportControls()
                    .focused($transportIsFocused)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 34)
                HStack(spacing: 20) {
                    NavigationLink(value: Page.lyrics) { Label("Lyrics", systemImage: "quote.bubble") }
                    NavigationLink(value: Page.panel(.upNext)) { Label("Up next", systemImage: "list.bullet") }
                    if let id = model.favorites.id(for: model.song(for: item)) { FavoriteButton(id: id) }
                    Spacer()
                    NavigationLink(value: Page.panel(.signalPath)) { Label(player.quality, systemImage: "waveform") }
                }
                .font(.system(size: 28, weight: .medium))
                .padding(.top, 50)
                .focusSection()
            }
            .opacity(isScrubbing ? 0.4 : 1)
            if let error = player.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 26)).foregroundStyle(.orange).padding(.top, 30)
            }
        }
    }
}

/// Shuffle, Previous, Play, Next and Repeat. Focus starts on Play.
struct TransportControls: View {
    @Environment(Player.self) private var player
    @FocusState private var playIsFocused: Bool

    var body: some View {
        HStack(spacing: 32) {
            round("Shuffle", "shuffle", isOn: player.queue.isShuffled) { player.toggleShuffle() }
            round("Previous", "backward.fill") { player.previous() }
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 46))
                    .frame(width: 70, height: 70)
            }
            .buttonBorderShape(.circle)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .focused($playIsFocused)
            round("Next", "forward.fill") { player.next() }
            round("Repeat", player.queue.repeatMode == .one ? "repeat.1" : "repeat", isOn: player.queue.repeatMode != .off) { player.cycleRepeat() }
        }
        .focusSection()
        .defaultFocus($playIsFocused, true)
    }

    private func round(_ label: String, _ symbol: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundIcon(symbol: symbol, isOn: isOn)
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension Player {
    /// Such as "FLAC 24/96", or "MP3" for formats with no bit depth.
    var quality: String {
        guard let source else { return "Audio" }
        guard let depth = source.bitDepth else { return source.codec }
        return "\(source.codec) \(depth)/\((source.sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1))))"
    }
}

/// The playing song beside Up next or Signal path.
struct PlayerPanelScreen: View {
    let panel: PlayerPanel

    @Environment(Player.self) private var player

    var body: some View {
        Group {
            if let item = player.current {
                HStack(alignment: .top, spacing: 100) {
                    compact(item).frame(width: 640)
                    Group {
                        switch panel {
                        case .upNext: UpNextPanel()
                        case .signalPath: SignalPathPanel()
                        }
                    }
                    .padding(50)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .glassEffect(.regular, in: .rect(cornerRadius: 48))
                    .focusSection()
                }
            }
        }
        .playerPage()
    }

    private func compact(_ item: PlaybackItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(path: item.artworkPath, size: .large).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
            Text(item.title).titleStyle(46).lineLimit(1).padding(.top, 36)
            Text(item.artist).font(.system(size: 29)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 4)
            ProgressBar(fraction: fraction).padding(.top, 36)
        }
    }

    private var fraction: Double { player.duration > 0 ? player.position / player.duration : 0 }
}

private struct PlayerPage: ViewModifier {
    @Environment(Player.self) private var player

    func body(content: Content) -> some View {
        // A stack, so the page stays one view while what's in it changes.
        // Otherwise the backdrop fades in from black each time.
        ZStack { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ArtworkBackdrop(path: player.current?.artworkPath) }
    }
}

extension View {
    /// Fills the screen, over the song's own colors.
    func playerPage() -> some View { modifier(PlayerPage()) }
}

struct RoundIcon: View {
    let symbol: String
    var isOn = false

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Image(systemName: symbol).font(.system(size: 28, weight: isOn ? .bold : .regular)).frame(width: 40, height: 40)
            .foregroundStyle(isOn ? AnyShapeStyle(isFocused ? Color.brandOnLight : .brand) : AnyShapeStyle(.foreground))
    }
}

private struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        Capsule().fill(.white.opacity(0.3))
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * min(max(0, fraction), 1)) }
            }
            .frame(height: 10)
    }
}

private struct UpNextPanel: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model

    var body: some View {
        let queued = player.queue.upNext.filter { !$0.isAutoplay }, autoplayed = player.queue.upNext.filter(\.isAutoplay)
        VStack(alignment: .leading, spacing: 24) {
            Text("Up next").titleStyle(46)
            ScrollView {
                LazyVStack(spacing: 4) {
                    if queued.isEmpty { Text(nothingNext).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.bottom, 20) }
                    ForEach(queued) { item in
                        Button { player.jump(to: item.id) } label: { row(item) }.buttonStyle(RowButtonStyle())
                    }
                    Button { model.isAutoplayOn.toggle() } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Autoplay").font(.system(size: 29, weight: .semibold))
                                Text("Similar music when the queue ends").font(.system(size: 24)).opacity(0.65)
                            }
                            Spacer()
                            Text(model.isAutoplayOn ? "On" : "Off").font(.system(size: 29, weight: .medium)).opacity(0.65)
                        }
                        .frame(height: 96)
                    }
                    .buttonStyle(RowButtonStyle())
                    .padding(.top, queued.isEmpty ? 0 : 20)
                    ForEach(autoplayed) { item in
                        Button { player.jump(to: item.id) } label: { row(item).opacity(0.8) }.buttonStyle(RowButtonStyle())
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -40)
        }
    }

    private var nothingNext: String {
        switch player.queue.repeatMode {
        case .off: "Nothing else in the queue."
        case .one: "This track is repeating."
        case .all: "The queue starts again after this track."
        }
    }

    private func row(_ item: PlaybackItem) -> some View {
        HStack(spacing: 24) {
            Artwork(path: item.artworkPath, size: .grid).frame(width: 64)
            VStack(alignment: .leading) {
                Text(item.title).font(.system(size: 29, weight: .medium)).lineLimit(1)
                Text(item.artist).font(.system(size: 24)).opacity(0.6).lineLimit(1)
            }
            Spacer()
            if let duration = item.duration { Text(duration.clock).font(.system(size: 25)).opacity(0.6).monospacedDigit() }
        }
        .frame(height: 96)
    }
}

private struct SignalPathPanel: View {
    @Environment(Player.self) private var player

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Signal path").titleStyle(46)
            step("Source", source, player.isClip ? "A 30-second preview, not the whole track." : player.current?.isPreview == true ? "A preview, found online by Aurral." : "Original file from your server.")
            step("Player", player.engineKind.label, player.engineKind.detail + ".")
            step("Processing", player.processing.title, player.processing.detail)
            step("Output", player.outputRate > 0 ? player.outputRate.kilohertz : "–", output.text, isWarning: output.isWarning)
            Spacer(minLength: 0)
            NavigationLink(value: Page.equalizer) { Label("Equalizer", systemImage: "slider.vertical.3") }
            Text("This is what the app sends and what Apple TV reports. It can’t see what your TV, receiver or DAC does next.")
                .font(.system(size: 22)).foregroundStyle(.secondary)
        }
    }

    private func step(_ label: String, _ value: String, _ detail: String, isWarning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 23)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 34, weight: .semibold))
            Text(detail).font(.system(size: 24)).foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
    }

    private var source: String {
        guard let source = player.source else { return "Reading file…" }
        return source.codec + (source.bitDepth.map { " \($0)-bit" } ?? "") + ", " + source.sampleRate.kilohertz
    }

    private var output: (text: String, isWarning: Bool) {
        guard let source = player.source, player.outputRate > 0 else { return ("", false) }
        let route = player.routeName.isEmpty ? "" : " Playing through \(player.routeName)."
        if source.sampleRate == player.outputRate { return ("Same rate as the source.\(route)", false) }
        return ("Converted from \(source.sampleRate.kilohertz).\(route)", true)
    }
}
