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
    private enum Row: Hashable { case clear, song(PlaybackItem.ID), sleep, autoplay }
    private static let wholeList = "whole list"

    /// The song being moved, the order on screen, and the one to go back to.
    /// The queue stays as it is until it's placed.
    private struct Move {
        let id: PlaybackItem.ID
        var order: [PlaybackItem.ID]
        var before: [PlaybackItem.ID]
    }

    @FocusState private var row: Row?
    /// Kept when its song goes, which takes the focus with it.
    @State private var lastRow: Row?
    /// What was selected when the queue was cleared, for when that's undone. Forgotten
    /// once the listener does anything else.
    @State private var beforeClear: Row?
    @State private var moving: Move?
    @State private var choosesSleep = false
    @State private var confirmsClear = false
    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }

    private var queued: [PlaybackItem] {
        let queued = player.upNext.filter { !$0.isAutoplay }
        guard let moving else { return queued }
        let items = Dictionary(queued.map { ($0.id, $0) }) { first, _ in first }
        return moving.order.compactMap { items[$0] }
    }

    var body: some View {
        let queued = queued, autoplayed = player.upNext.filter(\.isAutoplay)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Up next").titleStyle(46)
                Spacer()
                if !player.upNext.isEmpty {
                    PillButton("Clear", systemImage: "text.badge.xmark") { confirmsClear = true }
                        .accessibilityLabel("Clear Up next")
                        .focused($row, equals: .clear)
                        .disabled(moving != nil)
                }
            }
            .frame(minHeight: 66)
            // In line with the rows below.
            .padding(.horizontal, 8)
            .focusSection()
            ScrollViewReader { list in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        if queued.isEmpty { Text(nothingNext).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.bottom, 20) }
                        ForEach(queued) { item in
                            Button { if moving != nil { place() } else { player.jump(to: item.id) } } label: { row(item) }
                                .buttonStyle(RowButtonStyle()).focused($row, equals: .song(item.id))
                                .disabled(moving != nil && moving?.id != item.id)
                                // Always there, as a row whose menu goes loses the focus.
                                .contextMenu { edits(item, in: queued, list) }
                        }
                        others(isFirst: queued.isEmpty).disabled(moving != nil)
                        ForEach(autoplayed) { item in
                            Button { player.jump(to: item.id) } label: { row(item).opacity(0.8) }.buttonStyle(RowButtonStyle()).focused($row, equals: .song(item.id)).contextMenu { removal(item) }
                        }
                        .disabled(moving != nil)
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 20)
                    .id(Self.wholeList)
                }
                .padding(.horizontal, -40)
                .onMoveCommand { step($0, list) }
                .onChange(of: player.upNext.map(\.id)) { old, new in queueChanged(from: old, to: new, list) }
            }
        }
        .defaultFocus($row, queued.first.map { .song($0.id) } ?? firstOther, priority: .userInitiated)
        .overlay(alignment: .bottom) { if moving != nil { MoveHint().padding(.bottom, -22) } }
        .animation(.smooth(duration: 0.25), value: moving?.id)
        .onExitCommand(perform: moving == nil ? nil : { withAnimation(.smooth(duration: 0.25)) { moving = nil } })
        .onChange(of: row) {
            // Nothing else can have the focus until it's placed.
            if let moving, row != .song(moving.id) { row = .song(moving.id) }
            if let row { lastRow = row }
            if let row, row != firstOther { beforeClear = nil }
        }
        .confirmationDialog("Stop playing after", isPresented: $choosesSleep, titleVisibility: .visible) {
            ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in Button("\(minutes) minutes") { model.sleepTimer.start(minutes: minutes) } }
            Button("This track") { model.sleepTimer.stopAfterTrack() }
            if model.sleepTimer.isOn { Button("Turn off the timer", role: .destructive) { model.sleepTimer.cancel() } }
        }
        .confirmationDialog("Clear Up next?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { if let remote = model.connect.remote { remote.clearUpcoming() } else { model.clearUpNext() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The track that’s playing carries on." + (musicFollows ? " Similar music follows, because Autoplay is on." : ""))
        }
    }

    /// Between the queue and what Autoplay added.
    @ViewBuilder private func others(isFirst: Bool) -> some View {
        if model.connect.remote == nil {
            TimelineView(.everyMinute) { time in
                Button {
                    beforeClear = nil
                    choosesSleep = true
                } label: {
                    HStack {
                        Text("Sleep timer").font(.system(size: 29, weight: .semibold))
                        Spacer()
                        Text(model.sleepTimer.label(at: time.date)).font(.system(size: 29, weight: .medium)).opacity(0.65)
                    }
                    .frame(height: 76)
                }
                .buttonStyle(RowButtonStyle())
                .focused($row, equals: .sleep)
                .padding(.top, isFirst ? 0 : 20)
            }
            .id(Row.sleep)
        }
        Button {
            beforeClear = nil
            if let remote = model.connect.remote { remote.setAutoplay(!isAutoplayOn) } else { model.isAutoplayOn.toggle() }
        } label: {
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
        .id(Row.autoplay)
    }

    /// The first row after the queue.
    private var firstOther: Row { model.connect.remote == nil ? .sleep : .autoplay }
    private var isAutoplayOn: Bool { model.connect.remote?.isAutoplayOn ?? model.isAutoplayOn }
    private var musicFollows: Bool { model.connect.remote.map { $0.isAutoplayOn && $0.repeatMode == .off } ?? model.willAutoplay }
    private var isWholeQueue: Bool { model.connect.remote.map { !$0.isPartOfQueue } ?? !model.hasMoreToQueue }

    private var nothingNext: String {
        switch player.repeatMode {
        case .off: "Nothing else in the queue."
        case .one: "This track is repeating."
        case .all: "The queue starts again after this track."
        }
    }

    private func queueChanged(from old: [PlaybackItem.ID], to new: [PlaybackItem.ID], _ list: ScrollViewProxy) {
        if let id = moving?.id {
            if new.contains(id) {
                // What has played goes, and what was added comes last.
                let queued = player.upNext.filter { !$0.isAutoplay }.map(\.id)
                for order in [\Move.order, \.before] {
                    let known = moving![keyPath: order]
                    moving![keyPath: order] = known.filter(queued.contains) + queued.filter { !known.contains($0) }
                }
            } else {
                moving = nil
            }
        }
        // The button for it has gone.
        if new.isEmpty, lastRow == .clear {
            select(firstOther, list)
            return remember(.clear)
        }
        guard let lastRow, moving == nil else { return }
        guard case .song(let id) = lastRow else {
            guard lastRow != .clear, new.count != old.count else { return }
            // The clear was undone.
            if old.isEmpty, !new.isEmpty, let back = beforeClear {
                beforeClear = nil
                switch back {
                case .song(let id) where new.contains(id): return select(back, list)
                case .clear: return select(back, list)
                default: break
                }
            }
            // With its choices open, it gets the selection back when they close.
            return choosesSleep ? show(lastRow, list) : hold(lastRow, list)
        }
        if let place = new.firstIndex(of: id) {
            // Songs that come or go above it push it out of sight, and the selection
            // with it. One, as when the next song starts, only moves it a little.
            let moved = abs(place - (old.firstIndex(of: id) ?? place))
            if moved == 1 { list.scrollTo(id) } else if moved > 1 { hold(lastRow, list) }
            return
        }
        if new.isEmpty { remember(lastRow) }
        // Played or removed. The one that followed takes its place.
        let follower = old.drop { $0 != id }.first(where: new.contains) ?? new.first
        select(follower.map(Row.song) ?? firstOther, list, insteadOf: .song(id))
    }

    /// Once the row has gone, or the focus goes with it. Until it's cleared, it
    /// still says the old one.
    private func select(_ next: Row, _ list: ScrollViewProxy, insteadOf old: Row? = nil) {
        lastRow = next
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard old == nil || row == nil || row == old || row == next else { return }
            row = nil
            // A shorter list can leave it scrolled past its end, where nothing is drawn.
            show(next, list)
            try? await Task.sleep(for: .milliseconds(50))
            row = next
        }
    }

    private func show(_ row: Row, _ list: ScrollViewProxy) {
        // Rows that aren't drawn yet can only be found if they're songs.
        if player.upNext.isEmpty { list.scrollTo(Self.wholeList, anchor: .top) } else if case .song(let id) = row { list.scrollTo(id) } else { list.scrollTo(row) }
    }

    /// Once the selection has settled on the row that's left.
    private func remember(_ row: Row) {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if player.upNext.isEmpty, self.row == firstOther, !choosesSleep { beforeClear = row }
        }
    }

    /// Keeps a row selected and in view while the list around it changes. The
    /// focus leaves a row that's out of sight, even for a moment.
    private func hold(_ target: Row, _ list: ScrollViewProxy) {
        Task {
            for turn in 0..<10 {
                show(target, list)
                try? await Task.sleep(for: .milliseconds(50))
                if row == target, turn > 3 { return }
                row = target
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    // MARK: Changing it

    @ViewBuilder private func edits(_ item: PlaybackItem, in queued: [PlaybackItem], _ list: ScrollViewProxy) -> some View {
        let ids = queued.map(\.id), rest = ids.filter { $0 != item.id }
        if !rest.isEmpty { Button("Move", systemImage: "arrow.up.arrow.down") { if moving == nil { moving = Move(id: item.id, order: ids, before: ids) } } }
        if ids.first != item.id { Button("Move to top", systemImage: "arrow.up.to.line") { reorder([item.id] + rest, showing: item.id, list) } }
        if ids.last != item.id, isWholeQueue { Button("Move to bottom", systemImage: "arrow.down.to.line") { reorder(rest + [item.id], showing: item.id, list) } }
        removal(item)
    }

    private func removal(_ item: PlaybackItem) -> some View {
        Button("Remove from queue", systemImage: "text.badge.minus", role: .destructive) { player.remove(item.id) }
    }

    private func step(_ direction: MoveCommandDirection, _ list: ScrollViewProxy) {
        guard let id = moving?.id, let at = moving?.order.firstIndex(of: id) else { return }
        let to = switch direction { case .up: at - 1; case .down: at + 1; default: at }
        guard to != at, moving?.order.indices.contains(to) == true else { return }
        withAnimation(.smooth(duration: 0.2)) {
            moving?.order.swapAt(at, to)
            list.scrollTo(id, anchor: .center)
        }
    }

    private func place() {
        guard let done = moving else { return }
        if done.order != done.before { reorder(done.order) }
        moving = nil
    }

    private func reorder(_ order: [PlaybackItem.ID]) {
        // What Autoplay added stays behind it.
        player.reorderUpcoming(order + player.upNext.map(\.id).filter { !order.contains($0) })
    }

    private func reorder(_ order: [PlaybackItem.ID], showing id: PlaybackItem.ID, _ list: ScrollViewProxy) {
        moving = nil
        withAnimation(.smooth(duration: 0.3)) {
            reorder(order)
            list.scrollTo(id, anchor: .center)
        }
        // While the menu closes, the focus can go elsewhere.
        Task {
            for _ in 0..<15 {
                row = .song(id)
                try? await Task.sleep(for: .milliseconds(100))
            }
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
            MovingMark(isOn: moving?.id == item.id)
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
