import AurralKit
import PlaybackKit
import SwiftUI

/// The song's words, filling the screen. They scroll by themselves until the
/// listener moves to a line or asks for the controls.
struct LyricsScreen: View {
    private enum Phase: Equatable { case loading, found(Lyrics), none, failed }
    private struct Request: Equatable { let song: String?; let attempt: Int }

    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }
    @State private var phase = Phase.loading
    @State private var attempt = 0

    var body: some View {
        Group {
            if let item = player.current {
                switch phase {
                case .loading:
                    ZStack(alignment: .topLeading) {
                        LyricsHeader(item: item)
                        LateProgressView()
                    }
                    .ignoresSafeArea()
                case .found(let lyrics):
                    if lyrics.isTimed {
                        TimedLyrics(lyrics: lyrics, item: item).id(item.id)
                    } else {
                        PlainLyrics(lyrics: lyrics, item: item).id(item.id)
                    }
                case .none: noLyrics(item, "No lyrics for this song")
                case .failed: noLyrics(item, "Couldn’t load the lyrics", canRetry: true)
                }
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "waveform")
            }
        }
        .playerPage()
        .task(id: Request(song: player.current?.mediaKey, attempt: attempt)) { await load() }
        .onChange(of: player.isPlaying, initial: true) { keepAwake(player.isPlaying) }
        .onDisappear { keepAwake(false) }
    }

    private func noLyrics(_ item: PlaybackItem, _ message: String, canRetry: Bool = false) -> some View {
        HStack(spacing: 100) {
            Artwork(path: item.artworkPath, size: .large)
                .frame(width: 740)
                .ledge("artwork", depth: 54, radius: 14)
                .shadow(color: .black.opacity(0.4), radius: 40, y: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).titleStyle(76).lineLimit(2)
                Text(item.artist).font(.system(size: 38)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).padding(.top, 14)
                Text(item.album).font(.system(size: 29, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 6)
                Label(message, systemImage: "quote.bubble").font(.system(size: 29, weight: .medium)).foregroundStyle(.white.opacity(0.85)).padding(.top, 60)
                if canRetry { Button("Try again") { attempt += 1 }.padding(.top, 30) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() async {
        guard let item = player.current else { return }
        if !model.hasLyrics(for: item) { phase = .loading }
        do {
            let found = try await model.lyrics(for: item)
            // The song may have changed while waiting.
            try Task.checkCancellation()
            phase = found.map(Phase.found) ?? .none
            if let next = player.upNext.first { _ = try? await model.lyrics(for: next) }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { phase = .failed }
        }
    }

    /// Reading along isn't idle, so the screen saver should wait.
    private func keepAwake(_ on: Bool) { UIApplication.shared.isIdleTimerDisabled = on }
}

private enum Layout {
    static let side: CGFloat = 80
    /// Where the line being sung sits.
    static let lineTop: CGFloat = 372
}

/// Takes the lead singer down, so the room can do it.
private struct SingButton: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        if model.connect.remote == nil, player.engineKind == .custom {
            let isOn = player.settings.softensVocals
            Button { player.settings.softensVocals.toggle() } label: { Label(isOn ? "Singing" : "Sing", systemImage: isOn ? "music.mic.circle.fill" : "music.mic") }
                .accessibilityHint("Takes the lead vocal down.")
        }
    }
}

private struct LyricsHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let item: PlaybackItem
    var note: String?

    var body: some View {
        HStack(spacing: 24) {
            Artwork(path: item.artworkPath, size: .grid).frame(width: 96).ledge("small artwork", depth: 22, radius: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 31, weight: .semibold))
                Text(item.artist).font(.system(size: 25, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer()
            if player.settings.softensVocals, model.connect.remote == nil { Label("Your turn to sing", systemImage: "music.mic").font(.system(size: 25, weight: .semibold)) }
            if let note { Text(note).font(.system(size: 25, weight: .medium)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, Layout.side)
        .padding(.top, 60)
    }
}

/// Most lyrics arrive at once, and a spinner that flashes is worse than none.
private struct LateProgressView: View {
    @State private var isLate = false

    var body: some View {
        ProgressView()
            .opacity(isLate ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .milliseconds(600))
                isLate = true
            }
    }
}

/// Holds focus, unseen, while the words scroll by themselves.
private struct UnseenButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

// MARK: - Timed

private struct TimedLyrics: View {
    private enum Mode { case following, choosing, controls }
    private enum Focus: Hashable { case unseen, line(Int), controls }

    let lyrics: Lyrics
    let item: PlaybackItem

    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }
    @State private var mode = Mode.following
    @State private var active: Int?
    @State private var isScrubbing = false
    @FocusState private var focus: Focus?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button { mode = .controls } label: { Color.clear.contentShape(.rect) }
                .buttonStyle(UnseenButtonStyle())
                .focused($focus, equals: .unseen)
                .disabled(mode != .following)
                .onMoveCommand { if $0 == .up || $0 == .down { mode = .choosing } }
                .accessibilityLabel("Lyrics")
                .accessibilityHint("Select shows the controls.")
            words
            LyricsHeader(item: item)
            if mode == .choosing {
                Text("Select to play from this line. Back returns to the line being sung.")
                    .font(.system(size: 28, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                    .padding(.leading, Layout.side).padding(.bottom, 60)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
            }
            if mode == .controls {
                controls.frame(maxHeight: .infinity, alignment: .bottom).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.3), value: mode)
        .defaultFocus($focus, .unseen)
        // Back leaves the page only when there's nothing to put away.
        .onExitCommand(perform: mode == .following ? nil : { mode = .following })
        .onChange(of: mode) {
            switch mode {
            case .following: focus = .unseen
            case .choosing: focus = nearestLine.map(Focus.line)
            case .controls: focus = .controls
            }
        }
        .task { await follow() }
        // Someone who puts the remote down gets the moving words back.
        .task(id: idleKey) {
            guard mode != .following, !isScrubbing else { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { mode = .following }
        }
    }

    private var idleKey: [AnyHashable] { [mode, focus, isScrubbing] }

    private var words: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lyrics.lines) { line in
                        Group {
                            if line.isBreak {
                                BreakDots(line: line, isActive: line.id == active)
                            } else {
                                Button { play(from: line) } label: { EmptyView() }
                                    .buttonStyle(LineButtonStyle(line: line, active: active, isChoosing: mode == .choosing, isPlaying: player.isPlaying))
                                    .focused($focus, equals: .line(line.id))
                                    .disabled(mode != .choosing)
                                    .accessibilityLabel(line.text)
                            }
                        }
                        .id(line.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Layout.lineTop)
                .padding(.bottom, 1080 - Layout.lineTop)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(mode != .choosing)
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0.17), .init(color: .black, location: 0.23),
                    .init(color: .black, location: mode == .following ? 1 : mode == .choosing ? 0.8 : 0.62),
                    .init(color: mode == .following ? .black : .clear, location: mode == .following ? 1 : mode == .choosing ? 0.89 : 0.7),
                ], startPoint: .top, endPoint: .bottom)
            }
            .onChange(of: active, initial: true) { old, new in
                if mode != .choosing { center(new, with: scroll, animated: old != nil) }
            }
            .onChange(of: mode) { if mode != .choosing { center(active, with: scroll, animated: true) } }
        }
    }

    /// Puts the top of the line where the one being sung belongs.
    private func center(_ line: Int?, with scroll: ScrollViewProxy, animated: Bool) {
        withAnimation(animated ? .smooth(duration: 0.55) : nil) {
            scroll.scrollTo(line ?? 0, anchor: UnitPoint(x: 0, y: Layout.lineTop / 1080))
        }
    }

    private var controls: some View {
        VStack(spacing: 26) {
            Scrubber(isScrubbing: $isScrubbing)
            ZStack {
                HStack {
                    NavigationLink(value: Page.panel(.upNext)) { Label("Up next", systemImage: "list.bullet") }
                    SingButton()
                    Spacer()
                    QualityOrVolume()
                }
                .font(.system(size: 28, weight: .medium))
                TransportControls().focused($focus, equals: .controls)
            }
            .opacity(isScrubbing ? 0.4 : 1)
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 36)
        .glassEffect(.regular, in: .rect(cornerRadius: 48))
        .padding(.horizontal, Layout.side)
        .padding(.bottom, 60)
    }

    private var nearestLine: Int? {
        let from = active ?? 0
        return lyrics.lines.first { $0.id >= from && !$0.isBreak }?.id ?? lyrics.lines.last { !$0.isBreak }?.id
    }

    private func play(from line: Lyrics.Line) {
        player.seek(to: line.start)
        if !player.isPlaying { player.resume() }
        active = line.id
        mode = .following
    }

    private func follow() async {
        while !Task.isCancelled {
            // A touch early, so the line has lit up by the time it's sung.
            let index = lyrics.index(at: player.currentTime + 0.15)
            if index != active { active = index }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}

private struct LineButtonStyle: ButtonStyle {
    let line: Lyrics.Line
    let active: Int?
    let isChoosing: Bool
    let isPlaying: Bool

    func makeBody(configuration: Configuration) -> some View { Row(style: self) }

    private struct Row: View {
        let style: LineButtonStyle
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            let isActive = style.line.id == style.active
            HStack(spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(style.line.text).titleStyle(72)
                    ForEach(style.line.extras, id: \.self) { Text($0).font(.system(size: 38, weight: .semibold)) }
                }
                .multilineTextAlignment(.leading)
                .overlay(alignment: .topTrailing) {
                    if style.isChoosing, isActive, !isFocused {
                        PlayingBars(isPlaying: style.isPlaying).font(.system(size: 40)).padding(.top, 22).offset(x: 78)
                    }
                }
                .frame(maxWidth: 1560, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if isFocused {
                    Label(style.line.start.clock, systemImage: "play.fill").font(.system(size: 31, weight: .semibold)).monospacedDigit()
                }
            }
            .foregroundStyle(isFocused ? .black : .white)
            .opacity(isFocused || isActive ? 1 : 0.42)
            .padding(.vertical, 20)
            .padding(.horizontal, 32)
            .background(isFocused ? AnyShapeStyle(Color(white: 0.95)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 28))
            // Otherwise the text casts a shadow of its own.
            .compositingGroup()
            .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 20, y: 12)
            .padding(.horizontal, Layout.side - 32)
            .animation(.easeOut(duration: 0.15), value: isFocused)
            .animation(.easeInOut(duration: 0.3), value: isActive)
        }
    }
}

/// Three dots that fill as a stretch without singing runs out.
private struct BreakDots: View {
    let line: Lyrics.Line
    let isActive: Bool
    @Environment(AppModel.self) private var model
    private var player: any Deck { model.deck }

    var body: some View {
        HStack(spacing: 26) {
            ForEach(0..<3) { dot in
                Circle().frame(width: 34, height: 34).opacity(isActive ? 0.35 + 0.65 * fill(dot) : 0.35)
            }
        }
        .animation(.linear(duration: 0.25), value: player.position)
        .frame(height: 126)
        .padding(.leading, Layout.side + 4)
        .accessibilityLabel("Instrumental")
    }

    private func fill(_ dot: Int) -> Double {
        let length = (line.end ?? line.start) - line.start
        guard length > 0 else { return 0 }
        return min(max(0, (player.position - line.start) / length * 3 - Double(dot)), 1)
    }
}

// MARK: - Not timed

private struct PlainLyrics: View {
    let lyrics: Lyrics
    let item: PlaybackItem

    @State private var scroll = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var furthest: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(lyrics.lines) { line in
                        if line.text.isEmpty { Color.clear.frame(height: 16) } else { Text(line.text) }
                    }
                }
                .font(.system(size: 43, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(maxWidth: 1560, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Layout.side)
                .padding(.top, 240)
                .padding(.bottom, 100)
            }
            .scrollPosition($scroll)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentSize.height - $0.containerSize.height) } action: { furthest = $1 }
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0.17), .init(color: .black, location: 0.21),
                    .init(color: .black, location: 0.9), .init(color: offset < furthest ? .clear : .black, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            Button {} label: { Color.clear.contentShape(.rect) }
                .buttonStyle(UnseenButtonStyle())
                .onMoveCommand { direction in
                    if direction == .down { move(by: 430) }
                    if direction == .up { move(by: -430) }
                }
                .accessibilityLabel(lyrics.lines.map(\.text).joined(separator: "\n"))
            LyricsHeader(item: item, note: "Lyrics aren’t timed")
        }
        .ignoresSafeArea()
    }

    private func move(by distance: CGFloat) {
        offset = min(max(0, offset + distance), furthest)
        withAnimation(.smooth(duration: 0.5)) { scroll.scrollTo(y: offset) }
    }
}
