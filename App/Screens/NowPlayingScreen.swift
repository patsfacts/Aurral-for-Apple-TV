import AurralKit
import PlaybackKit
import SwiftUI

enum PlayerPanel: Hashable { case upNext, signalPath }

struct NowPlayingScreen: View {
    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }
    @Environment(\.openPage) private var openPage
    @State private var isScrubbing = false
    @FocusState private var transportIsFocused: Bool
    /// Snow doesn't stay on what has focus.
    @FocusState private var ledge: String?

    var body: some View {
        Group {
            if let item = player.current {
                HStack(spacing: 80) {
                    Artwork(path: item.artworkPath, size: .large)
                        .id(item.artworkPath)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.92)), removal: .opacity.combined(with: .scale(scale: 1.06))))
                        .frame(width: 720)
                        .animation(.smooth(duration: 0.55), value: item.artworkPath)
                        .ledge("artwork", depth: 54, radius: 14)
                        .shadow(color: .black.opacity(0.4), radius: 40, y: 24)
                    controls(item)
                }
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "waveform")
            }
        }
        .playerPage()
        .modifier(OpensVisualizer(isScrubbing: isScrubbing))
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
            if let remote = model.connect.remote {
                HStack(spacing: 14) {
                    Image(systemName: remote.device.symbol)
                    Text("\(remote.isPlaying ? "Playing" : "Paused") on \(remote.device.shortName)").lineLimit(1)
                    PlayingBars(isPlaying: remote.isPlaying)
                }
                .font(.system(size: 31, weight: .semibold)).padding(.bottom, 14)
            }
            Text(item.title).titleStyle(57).lineLimit(2).contentTransition(.opacity).animation(.smooth(duration: 0.4), value: item.title)
            Text((item.isPreview ? "Preview · " : "") + item.artist).font(.system(size: 38)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).padding(.top, 14)
            Text(item.album).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 6)
            Scrubber(isScrubbing: $isScrubbing).padding(.top, 60)
            Group {
                TransportControls()
                    .focused($transportIsFocused)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 34)
                HStack(spacing: 12) {
                    NavigationLink(value: Page.lyrics) { Label("Lyrics", systemImage: "quote.bubble").fixedSize() }.focused($ledge, equals: "lyrics").ledge("lyrics", depth: 13, radius: .infinity, isShaken: ledge == "lyrics")
                    NavigationLink(value: Page.panel(.upNext)) { Label("Up next", systemImage: "list.bullet").fixedSize() }.focused($ledge, equals: "upnext").ledge("upnext", depth: 13, radius: .infinity, isShaken: ledge == "upnext")
                    if let id = model.favorites.id(for: model.song(for: item)) { FavoriteButton(id: id, isRound: true) }
                    if !model.connect.others.isEmpty {
                        NavigationLink(value: Page.devices) { RoundIcon(symbol: "laptopcomputer.and.iphone") }
                            .buttonBorderShape(.circle).accessibilityLabel("Devices")
                    }
                    if let song = model.song(for: item) { SongPages(song: song) }
                    Spacer()
                    // The volume needs the room.
                    if model.connect.remote?.canSetVolume != true {
                        Button { openPage(.visualizer) } label: { RoundIcon(symbol: "sparkles.tv") }.buttonBorderShape(.circle).accessibilityLabel("Visualizer")
                    }
                    QualityOrVolume()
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

/// The way to the album and artist of the song that's on, and whether it counts for recommendations.
private struct SongPages: View {
    let song: Song
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    var body: some View {
        let album = model.albumPage(of: song), hasArtist = song.artistID != nil || song.artistMBID != nil
        if album != nil || hasArtist || model.taste.isExcluded(.track(song)) != nil {
            Menu {
                if let album { Button("Go to album", systemImage: "square.stack") { openPage(album) } }
                if hasArtist {
                    Button("Go to artist", systemImage: "music.microphone") { Task { if let page = await model.artistPage(of: song) { openPage(page) } } }
                }
                Section { TasteButton(subject: .track(song)) }
            } label: {
                RoundIcon(symbol: "ellipsis")
            }
            .buttonBorderShape(.circle).accessibilityLabel("More")
        }
    }
}

/// Shuffle, Previous, Play, Next and Repeat. Focus starts on Play.
struct TransportControls: View {
    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }
    @FocusState private var playIsFocused: Bool

    var body: some View {
        HStack(spacing: 32) {
            round("Shuffle", "shuffle", isOn: player.isShuffled) { player.toggleShuffle() }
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
            round("Repeat", player.repeatMode == .one ? "repeat.1" : "repeat", isOn: player.repeatMode != .off) { player.cycleRepeat() }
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

/// The way to Signal path. For another device, its volume if it has one.
struct QualityOrVolume: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @FocusState private var ledge: String?

    var body: some View {
        if let remote = model.connect.remote {
            if remote.canSetVolume {
                HStack(spacing: 12) {
                    Button { remote.changeVolume(by: -0.05) } label: { RoundIcon(symbol: "speaker.minus.fill") }.buttonBorderShape(.circle).accessibilityLabel("Quieter")
                        .focused($ledge, equals: "quieter").ledge("quieter", depth: 13, radius: .infinity, isShaken: ledge == "quieter")
                    VStack(spacing: 0) {
                        Text(remote.volume.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                        Text("\(remote.device.shortName) volume").font(.system(size: 20)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: 130)
                    Button { remote.changeVolume(by: 0.05) } label: { RoundIcon(symbol: "speaker.plus.fill") }.buttonBorderShape(.circle).accessibilityLabel("Louder")
                        .focused($ledge, equals: "louder").ledge("louder", depth: 13, radius: .infinity, isShaken: ledge == "louder")
                }
            }
        } else {
            NavigationLink(value: Page.panel(.signalPath)) { Text(player.quality).fixedSize().accessibilityLabel("Signal path, \(player.quality)") }
                .focused($ledge, equals: "quality").ledge("quality", depth: 13, radius: .infinity, isShaken: ledge == "quality")
        }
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

    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }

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
            Artwork(path: item.artworkPath, size: .large).ledge("artwork", depth: 54, radius: 14).shadow(color: .black.opacity(0.4), radius: 40, y: 24)
            Text(item.title).titleStyle(46).lineLimit(1).padding(.top, 36)
            Text(item.artist).font(.system(size: 29)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 4)
            ProgressBar(fraction: fraction).padding(.top, 36)
        }
    }

    private var fraction: Double { player.duration > 0 ? player.position / player.duration : 0 }
}

private struct PlayerPage: ViewModifier {
    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }

    func body(content: Content) -> some View {
        // A stack, so the page stays one view while what's in it changes.
        // Otherwise the backdrop fades in from black each time.
        ZStack { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .connectNotices()
            .surprises(groundCap: 96)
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
    private enum Row: Hashable { case song(PlaybackItem.ID), sleep, autoplay }

    @FocusState private var row: Row?
    /// Kept when its song goes, which takes the focus with it.
    @State private var lastRow: Row?
    @State private var choosesSleep = false
    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }

    var body: some View {
        let queued = player.upNext.filter { !$0.isAutoplay }, autoplayed = player.upNext.filter(\.isAutoplay)
        VStack(alignment: .leading, spacing: 24) {
            Text("Up next").titleStyle(46)
            ScrollView {
                LazyVStack(spacing: 4) {
                    if queued.isEmpty { Text(nothingNext).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.bottom, 20) }
                    ForEach(queued) { item in
                        Button { player.jump(to: item.id) } label: { row(item) }.buttonStyle(RowButtonStyle()).focused($row, equals: .song(item.id)).contextMenu { removal(item) }
                    }
                    if model.connect.remote == nil {
                        TimelineView(.everyMinute) { time in
                            Button { choosesSleep = true } label: {
                                HStack {
                                    Text("Sleep timer").font(.system(size: 29, weight: .semibold))
                                    Spacer()
                                    Text(model.sleepTimer.label(at: time.date)).font(.system(size: 29, weight: .medium)).opacity(0.65)
                                }
                                .frame(height: 76)
                            }
                            .buttonStyle(RowButtonStyle())
                            .focused($row, equals: .sleep)
                            .padding(.top, queued.isEmpty ? 0 : 20)
                        }
                    }
                    Button { if let remote = model.connect.remote { remote.setAutoplay(!isAutoplayOn) } else { model.isAutoplayOn.toggle() } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Autoplay").font(.system(size: 29, weight: .semibold))
                                Text("Similar music when the queue ends").font(.system(size: 24)).opacity(0.65)
                            }
                            Spacer()
                            Text(isAutoplayOn ? "On" : "Off").font(.system(size: 29, weight: .medium)).opacity(0.65)
                        }
                        .frame(height: 96)
                    }
                    .buttonStyle(RowButtonStyle())
                    .focused($row, equals: .autoplay)
                    ForEach(autoplayed) { item in
                        Button { player.jump(to: item.id) } label: { row(item).opacity(0.8) }.buttonStyle(RowButtonStyle()).focused($row, equals: .song(item.id)).contextMenu { removal(item) }
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -40)
        }
        .onChange(of: row) { if let row { lastRow = row } }
        .onChange(of: player.upNext.map(\.id)) { old, new in
            guard case .song(let id) = lastRow, !new.contains(id) else { return }
            // Played or removed. The one that followed takes its place.
            let follower = old.drop { $0 != id }.first(where: new.contains) ?? new.first
            let next = follower.map(Row.song) ?? .sleep
            lastRow = next
            Task {
                // Once the row has gone, or the focus goes with it. Until it's
                // cleared, it still says the old one.
                try? await Task.sleep(for: .milliseconds(100))
                guard row == nil || row == .song(id) else { return }
                row = nil
                try? await Task.sleep(for: .milliseconds(50))
                row = next
            }
        }
        .confirmationDialog("Stop playing after", isPresented: $choosesSleep, titleVisibility: .visible) {
            ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in Button("\(minutes) minutes") { model.sleepTimer.start(minutes: minutes) } }
            Button("This track") { model.sleepTimer.stopAfterTrack() }
            if model.sleepTimer.isOn { Button("Turn off the timer", role: .destructive) { model.sleepTimer.cancel() } }
        }
    }

    private var isAutoplayOn: Bool { model.connect.remote?.isAutoplayOn ?? model.isAutoplayOn }

    private var nothingNext: String {
        switch player.repeatMode {
        case .off: "Nothing else in the queue."
        case .one: "This track is repeating."
        case .all: "The queue starts again after this track."
        }
    }

    private func removal(_ item: PlaybackItem) -> some View {
        Button("Remove from queue", systemImage: "text.badge.minus", role: .destructive) { player.remove(item.id) }
    }

    private func row(_ item: PlaybackItem) -> some View {
        HStack(spacing: 24) {
            Artwork(path: item.artworkPath, size: .grid).frame(width: 64)
            VStack(alignment: .leading) {
                Text(item.title).font(.system(size: 29, weight: .medium)).lineLimit(1)
                Text(item.artist).font(.system(size: 24)).opacity(0.6).lineLimit(1)
            }
            Spacer()
            RowEnd(duration: item.duration, isPreview: item.isPreview)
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
            if let output = player.route.text(rates: player.rates, matchesRate: player.matchesSourceRate) { step("Output", output.title, output.details) }
            Spacer(minLength: 0)
            // Here so the two players can be compared mid-song.
            HStack(spacing: 14) {
                Button("Player: \(player.engineKind == .custom ? "Custom" : "Apple’s")") { player.use(player.engineKind == .custom ? .system : .custom) }
                Button("Match rate: \(player.matchesSourceRate ? "On" : "Off")") { player.setMatchesSourceRate(!player.matchesSourceRate) }
                NavigationLink(value: Page.equalizer) { Text("Equalizer") }
            }
            .font(.system(size: 25, weight: .medium))
            .fixedSize()
        }
    }

    private func step(_ label: String, _ value: String, _ detail: String) -> some View { step(label, value, [detail]) }

    private func step(_ label: String, _ value: String, _ details: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 23)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 34, weight: .semibold))
            ForEach(Array(details.enumerated()), id: \.offset) { Text($1).font(.system(size: 24)).foregroundStyle(.secondary) }
        }
    }

    private var source: String {
        guard let source = player.source else { return "Reading file…" }
        return source.codec + (source.bitDepth.map { " \($0)-bit" } ?? "") + ", " + source.sampleRate.kilohertz
    }
}
