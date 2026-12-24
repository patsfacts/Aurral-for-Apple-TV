import AurralKit
import AVFoundation
import SwiftUI

/// Guess the song, alone or passing the remote around.
struct GuessScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @Environment(\.scenePhase) private var phase
    @AppStorage("guessBest") private var bestSong = 0
    @AppStorage("guessBestLyric") private var bestLyric = 0
    @AppStorage("guessKind") private var kind = Quiz.Kind.song
    @State private var game = GuessGame()
    @State private var isNewBest = false
    @State private var resumesPlayer = false
    @State private var moving: Task<Void, Never>?
    @FocusState private var focus: Focus?
    private enum Focus: Hashable { case players(Int), choice(String), next, again }

    private var best: Int { kind == .song ? bestSong : bestLyric }

    static let colors = [Color(red: 1, green: 0.55, blue: 0.2), Color(red: 0.25, green: 0.78, blue: 0.95), Color(red: 1, green: 0.42, blue: 0.65), Color(red: 0.98, green: 0.82, blue: 0.25)]

    var body: some View {
        ZStack {
            switch game.stage {
            case .setup: setup.transition(.opacity)
            case .playing, .revealed: if let round = game.round { playing(round).transition(.opacity) }
            case .finished: finished.transition(.opacity)
            }
        }
        .frame(width: 1920, height: 1080)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.08, blue: 0.4), Color(red: 0.36, green: 0.07, blue: 0.26)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let backdrop { ArtworkBackdrop(path: backdrop, shade: 0.5).transition(.opacity) }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: game.stage)
        // Nothing else should start while there's a song to guess.
        .onPlayPauseCommand {}
        .onChange(of: phase) { if phase == .background, game.stage != .finished { game.reset() } }
        .onChange(of: game.stage) { moved(to: game.stage) }
        .onChange(of: game.isListening) { if !game.isListening, game.stage == .playing { focusFirst() } }
        .onChange(of: game.index) { if game.stage == .playing { focusFirst() } }
        .onAppear {
            resumesPlayer = model.player.isPlaying
            model.player.pause()
        }
        .onDisappear {
            moving?.cancel()
            game.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            if resumesPlayer { model.player.resume() }
        }
    }

    /// The cover's colors would be a clue, so they wait for the answer.
    private var backdrop: String? {
        switch game.stage {
        case .revealed: game.round?.song.artworkPath
        case .playing: game.round?.phrase == nil ? nil : game.round?.song.artworkPath
        case .finished: game.quiz?.rounds.last?.song.artworkPath
        default: nil
        }
    }

    private func moved(to stage: GuessGame.Stage) {
        UIApplication.shared.isIdleTimerDisabled = stage == .playing
        switch stage {
        case .setup: move(to: .players(game.players))
        case .playing: focusFirst()
        case .revealed: move(to: .next)
        case .finished:
            move(to: .again)
            isNewBest = game.players == 1 && game.scores[0] > best
            if isNewBest { if kind == .song { bestSong = game.scores[0] } else { bestLyric = game.scores[0] } }
        }
    }

    private func focusFirst() { if let first = game.round?.choices.first { move(to: .choice(first.id)) } }

    /// Asks until it's there, since a button can't take focus until it's drawn.
    private func move(to target: Focus) {
        moving?.cancel()
        moving = Task {
            for _ in 0..<20 where !Task.isCancelled {
                focus = target
                try? await Task.sleep(for: .milliseconds(50))
                if focus == target { return }
            }
        }
    }

    // MARK: Before

    private var setup: some View {
        VStack(spacing: 0) {
            Picker("Game", selection: $kind) {
                Text("Guess the song").tag(Quiz.Kind.song)
                Text("Finish the lyric").tag(Quiz.Kind.lyric)
            }
            .pickerStyle(.segmented).frame(width: 760).frame(maxWidth: .infinity).focusSection().padding(.bottom, 50)
            Text(kind == .song ? "Guess the song" : "Finish the lyric").titleStyle(120)
            Text(kind == .song ? "Music from your Library, and four songs it could be. The faster you answer, the more it’s worth." : "The song stops, and you choose the next line. The faster you answer, the more it’s worth.")
                .font(.system(size: 32, weight: .medium)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 1000).padding(.top, 16)
            HStack(spacing: 40) {
                ForEach(1...4, id: \.self) { count in
                    Button { game.start(kind, players: count, model: model) } label: {
                        VStack(spacing: 22) {
                            HStack(spacing: -16) {
                                ForEach(0..<count, id: \.self) { player in
                                    Circle().fill(Self.colors[player]).frame(width: 72).overlay { Image(systemName: "person.fill").font(.system(size: 32)).foregroundStyle(.black.opacity(0.75)) }
                                        .overlay { Circle().stroke(Color(red: 0.26, green: 0.17, blue: 0.42), lineWidth: 5) }
                                }
                            }
                            Text(count == 1 ? "Just me" : "\(count) players").font(.system(size: 31, weight: .semibold))
                        }
                        .frame(width: 320, height: 230)
                        .background(Color(red: 0.26, green: 0.17, blue: 0.42))
                    }
                    .buttonStyle(.card)
                    .focused($focus, equals: .players(count))
                }
            }
            .disabled(game.isLoading)
            .padding(.top, 60)
            Group {
                if game.isLoading { HStack(spacing: 20) { ProgressView(); if kind == .lyric { Text("Finding songs with timed lyrics") } } }
                else if let error = game.error { Text(error) }
                else { Text(best > 0 ? "Your best alone is \(best.formatted())" : "Players take turns, so pass the remote around.") }
            }
            .font(.system(size: 27, weight: .medium)).foregroundStyle(.secondary).frame(height: 60).padding(.top, 50)
        }
        .defaultFocus($focus, .players(1))
    }

    // MARK: During

    private func playing(_ round: Quiz.Round) -> some View {
        let isRevealed = game.stage == .revealed, turn = game.turn, color = Self.colors[turn]
        return HStack(spacing: 100) {
            VStack(spacing: 34) {
                if round.phrase == nil {
                    HiddenCover(path: round.song.artworkPath, game: game).id(round.id).frame(width: 640, height: 640)
                } else {
                    Artwork(path: round.song.artworkPath, size: .large, cornerRadius: 24).frame(width: 560).shadow(color: .black.opacity(0.4), radius: 40, y: 20)
                    VStack(spacing: 4) {
                        Text(round.song.title).font(.system(size: 34, weight: .bold))
                        Text(round.song.artist).font(.system(size: 28, weight: .medium)).opacity(0.7)
                    }
                    .lineLimit(1)
                }
                TimeLeft(game: game).frame(width: 640, height: 12)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    if game.players > 1 {
                        Circle().fill(color).frame(width: 34)
                        Text("Player \(turn + 1)").font(.system(size: 34, weight: .bold))
                    }
                    Text("Song \(round.id + 1) of \(game.quiz?.rounds.count ?? 0)").foregroundStyle(.secondary)
                    Spacer()
                    Text(game.scores[turn].formatted()).font(.system(size: 40, weight: .bold)).monospacedDigit().contentTransition(.numericText(value: Double(game.scores[turn])))
                }
                .font(.system(size: 29, weight: .medium))
                .frame(height: 60)
                Text(heading).titleStyle(64).lineLimit(round.phrase == nil ? 1 : 2).minimumScaleFactor(0.5).frame(height: 84).padding(.bottom, 28)
                    .foregroundStyle(isRevealed && game.isRight ? Color.brand : .white)
                VStack(spacing: 18) {
                    ForEach(round.choices) { item in
                        Button { game.answer(item) } label: { choice(item, isRevealed) }
                            .buttonStyle(ChoiceStyle(mark: isRevealed ? item.isRight ? .right : item == game.picked ? .wrong : .other : .none))
                            .focused($focus, equals: .choice(item.id))
                    }
                }
                // Still there to hold the focus while the words go by.
                .opacity(game.isListening ? 0.011 : 1)
                .accessibilityHidden(game.isListening)
                .overlay(alignment: .topLeading) { if game.isListening, let phrase = round.phrase { LeadLines(phrase: phrase, game: game).transition(.opacity) } }
                .animation(.easeInOut(duration: 0.25), value: game.isListening)
                .disabled(isRevealed)
                .focusSection()
                Button(nextLabel, systemImage: "arrow.right") { game.next() }
                    .font(.system(size: 29, weight: .semibold))
                    .focused($focus, equals: .next)
                    .disabled(!isRevealed)
                    .opacity(isRevealed ? 1 : 0)
                    .padding(.top, 40)
            }
            .frame(width: 860)
        }
        .animation(.snappy, value: isRevealed)
    }

    private var heading: String {
        guard game.stage == .revealed else {
            if let phrase = game.round?.phrase { return game.isListening ? "Listen" : "“\(phrase.lead.last?.text ?? "")”" }
            return game.hasSound ? "What’s this one?" : "Get ready"
        }
        if game.isUnplayable { return "That one wouldn’t play" }
        return game.isRight ? "Yes! +\(game.gained)" : game.picked == nil ? "Out of time" : "Not that one"
    }

    private var nextLabel: String {
        if game.isLast { return "See the score" }
        return game.players > 1 ? "Pass to Player \(game.nextTurn + 1)" : "Next song"
    }

    private func choice(_ item: Quiz.Choice, _ isRevealed: Bool) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 33, weight: .semibold)).lineLimit(item.detail.isEmpty ? 2 : 1).minimumScaleFactor(0.8)
                if !item.detail.isEmpty { Text(item.detail).font(.system(size: 26, weight: .medium)).opacity(0.65).lineLimit(1) }
            }
            Spacer()
            if isRevealed, item.isRight { Image(systemName: "checkmark.circle.fill").font(.system(size: 40)) }
            else if isRevealed, item == game.picked { Image(systemName: "xmark.circle").font(.system(size: 40)) }
        }
        .frame(height: 112)
    }

    // MARK: After

    private var finished: some View {
        let isTeam = game.players > 1, right = game.results.count { $0 }
        let ranked = game.scores.enumerated().sorted { ($1.element, $0.offset) < ($0.element, $1.offset) }
        let top = ranked.first?.element ?? 0, winners = ranked.filter { $0.element == top }
        return ZStack {
            if isTeam ? top > 0 : isNewBest || right >= 7 { Fireworks() }
            VStack(spacing: 0) {
                if isTeam {
                    Text(top == 0 ? "Nobody got one" : winners.count > 1 ? "It’s a draw" : "Player \(winners[0].offset + 1) wins").titleStyle(110)
                    VStack(spacing: 22) {
                        ForEach(ranked, id: \.offset) { player, score in
                            HStack(spacing: 28) {
                                Circle().fill(Self.colors[player]).frame(width: 44)
                                Text("Player \(player + 1)").frame(width: 170, alignment: .leading)
                                Capsule().fill(.white.opacity(0.12)).frame(height: 26).overlay(alignment: .leading) {
                                    GeometryReader { Capsule().fill(Self.colors[player]).frame(width: max(26, $0.size.width * Double(score) / Double(max(top, 1)))) }
                                }
                                Text(score.formatted()).monospacedDigit().frame(width: 130, alignment: .trailing)
                            }
                            .font(.system(size: 34, weight: .semibold))
                        }
                    }
                    .frame(width: 1100).padding(.top, 50)
                } else {
                    Text(game.scores[0].formatted()).titleStyle(190).monospacedDigit()
                    Text("\(right) of \(game.results.count) right" + (isNewBest ? ", and your best yet" : best > 0 ? ". Your best is \(best.formatted())" : ""))
                        .font(.system(size: 34, weight: .semibold)).foregroundStyle(.secondary)
                }
                HStack(spacing: 18) {
                    ForEach(Array((game.quiz?.rounds ?? []).enumerated()), id: \.offset) { index, round in
                        let isRight = game.results.indices.contains(index) && game.results[index]
                        Artwork(path: round.song.artworkPath, size: .grid, cornerRadius: 10).frame(width: 120).opacity(isRight ? 1 : 0.35)
                            .overlay(alignment: .bottomTrailing) {
                                if isRight { Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(.black, Color.brand).offset(x: 9, y: 9) }
                            }
                    }
                }
                .padding(.top, 64)
                HStack(spacing: 24) {
                    Button("Play again", systemImage: "arrow.counterclockwise") { game.start(kind, players: game.players, model: model) }.focused($focus, equals: .again)
                    Button("Play these songs", systemImage: "play.fill") {
                        resumesPlayer = false
                        game.stop()
                        model.play(game.quiz?.rounds.map(\.song) ?? [])
                        openPage.instead(.player)
                    }
                    Button("Change players", systemImage: "person.2") { game.reset() }
                }
                .font(.system(size: 29, weight: .semibold))
                .disabled(game.isLoading)
                .padding(.top, 64)
                if let error = game.error { Text(error).font(.system(size: 27)).foregroundStyle(.secondary).padding(.top, 20) }
            }
        }
    }
}

/// The words as they're sung, up to the one that's missing.
private struct LeadLines: View {
    let phrase: Quiz.Phrase
    let game: GuessGame

    var body: some View {
        let current = phrase.lead.lastIndex { $0.start <= game.heard + 0.15 }
        VStack(alignment: .leading, spacing: 26) {
            ForEach(phrase.lead.indices, id: \.self) { index in
                Text(phrase.lead[index].text).titleStyle(52).lineLimit(2).minimumScaleFactor(0.7)
                    .opacity(index == current ? 1 : index < current ?? 0 ? 0.45 : 0.15)
            }
        }
        .animation(.easeOut(duration: 0.25), value: current)
        .padding(.top, 10)
    }
}

private struct ChoiceStyle: ButtonStyle {
    enum Mark { case none, right, wrong, other }
    let mark: Mark

    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, mark: mark) }

    private struct Row: View {
        let configuration: Configuration
        let mark: Mark
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            let isLit = mark == .right || (mark == .none && isFocused)
            configuration.label
                .foregroundStyle(isLit ? .black : .white)
                .padding(.horizontal, 32)
                .background(mark == .right ? Color.brand : isLit ? Color(white: 0.95) : .white.opacity(0.1), in: .rect(cornerRadius: 22))
                .compositingGroup()
                .opacity(mark == .other ? 0.35 : mark == .wrong ? 0.7 : 1)
                .scaleEffect(configuration.isPressed ? 0.98 : isLit ? 1.02 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

/// The cover in a few big squares, which get smaller as time runs out.
private struct HiddenCover: View {
    let path: String?
    let game: GuessGame
    @Environment(ImageStore.self) private var images
    @State private var steps: [CGImage] = []
    private static let grids = [2, 3, 4, 6, 8, 11, 15, 20]

    var body: some View {
        let step = min(Self.grids.count - 1, Int(game.elapsed / Quiz.seconds * Double(Self.grids.count)))
        ZStack {
            Color(white: 0.14)
            if game.stage == .revealed {
                Artwork(path: path, size: .large, cornerRadius: 0).transition(.opacity)
            } else if steps.indices.contains(step) {
                Image(decorative: steps[step], scale: 1).resizable().interpolation(.none)
            } else {
                Image(systemName: "questionmark").font(.system(size: 220, weight: .bold)).foregroundStyle(.white.opacity(0.2))
            }
        }
        .clipShape(.rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.4), radius: 40, y: 20)
        .accessibilityHidden(true)
        .task {
            guard let path, let image = await images.image(path, size: .grid) else { return }
            steps = Self.grids.compactMap { Self.squares(image, $0) }
        }
    }

    private static func squares(_ image: CGImage, _ count: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: count, height: count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: count, height: count))
        return context.makeImage()
    }
}

private struct TimeLeft: View {
    let game: GuessGame

    var body: some View {
        let left = max(0, 1 - game.elapsed / Quiz.seconds)
        Capsule().fill(.white.opacity(0.15)).overlay(alignment: .leading) {
            GeometryReader { Capsule().fill(left < 0.25 ? Color(red: 1, green: 0.4, blue: 0.3) : .white).frame(width: $0.size.width * left) }
        }
        .accessibilityLabel("Time left")
        .accessibilityValue("\(Int((left * Quiz.seconds).rounded())) seconds")
    }
}

/// One game. Plays outside the queue, so none of it counts as listening.
@Observable
final class GuessGame {
    enum Stage { case setup, playing, revealed, finished }

    private(set) var stage = Stage.setup
    private(set) var quiz: Quiz?
    private(set) var index = 0
    private(set) var scores = [0]
    private(set) var results: [Bool] = []
    private(set) var picked: Quiz.Choice?
    /// Before the song stops, when there's a line to finish.
    private(set) var isListening = false
    /// How far into the song that is.
    private(set) var heard = 0.0
    private(set) var gained = 0
    private(set) var elapsed = 0.0
    /// The clock waits for the music.
    private(set) var hasSound = false
    private(set) var isUnplayable = false
    private(set) var isLoading = false
    private(set) var error: String?
    @ObservationIgnored private var client: AurralClient?
    @ObservationIgnored private var player: AVPlayer?
    /// Ready early, so nobody waits between songs.
    @ObservationIgnored private var following: (index: Int, player: AVPlayer)?
    @ObservationIgnored private var running: Task<Void, Never>?

    var players: Int { quiz?.players ?? 1 }
    var round: Quiz.Round? { quiz.flatMap { $0.rounds.indices.contains(index) ? $0.rounds[index] : nil } }
    var turn: Int { quiz?.player(for: index) ?? 0 }
    var nextTurn: Int { quiz?.player(for: index + 1) ?? 0 }
    var isLast: Bool { index + 1 >= quiz?.rounds.count ?? 0 }
    var isRight: Bool { picked?.isRight == true }

    func start(_ kind: Quiz.Kind, players: Int, model: AppModel) {
        guard !isLoading else { return }
        stop()
        isLoading = true
        error = nil
        client = model.client
        running = Task {
            defer { isLoading = false }
            do {
                let new = try await model.load { try await kind == .song ? $0.quiz(players: players) : $0.lyricQuiz(players: players) }
                guard !Task.isCancelled else { return }
                quiz = new
                scores = Array(repeating: 0, count: players)
                results = []
                begin(0)
            } catch { if !Task.isCancelled { self.error = error.explanation } }
        }
    }

    func reset() {
        stop()
        error = nil
        stage = .setup
    }

    func answer(_ choice: Quiz.Choice) {
        // A press meant for the page before isn't an answer.
        guard stage == .playing, hasSound, !isListening, elapsed > 0.4 else { return }
        picked = choice
        gained = isRight ? Quiz.points(after: elapsed) : 0
        reveal()
    }

    func next() {
        guard stage == .revealed else { return }
        if isLast {
            fadeOut()
            stage = .finished
        } else { begin(index + 1) }
    }

    func stop() {
        running?.cancel()
        running = nil
        isLoading = false
        player?.pause()
        player = nil
        following = nil
    }

    private func reveal() {
        scores[turn] += gained
        results.append(isRight)
        stage = .revealed
        // On with the song, to hear how it goes.
        if round?.phrase != nil { player?.play() }
        if !isLast { following = prepare(index + 1).map { (index + 1, $0) } }
    }

    private func begin(_ new: Int) {
        fadeOut()
        index = new
        picked = nil
        gained = 0
        elapsed = 0
        hasSound = false
        isUnplayable = false
        isListening = round?.phrase != nil
        heard = 0
        stage = .playing
        let next = following?.index == new ? following?.player : prepare(new)
        following = nil
        player = next
        running = Task {
            var next = next
            await play(next)
            if !hasSound, !Task.isCancelled {
                // Once more from the start, in case it only got stuck.
                next?.pause()
                next = prepare(new)
                player = next
                await play(next)
            }
            guard !Task.isCancelled else { return }
            if hasSound, let phrase = round?.phrase, let next { await listen(to: next, until: phrase.cut) }
            guard !Task.isCancelled else { return }
            isListening = false
            guard hasSound else {
                isUnplayable = true
                return reveal()
            }
            let started = Date.now
            while stage == .playing, elapsed < Quiz.seconds {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                if stage == .playing { elapsed = Date.now.timeIntervalSince(started) }
            }
            if stage == .playing { reveal() }
        }
    }

    private func prepare(_ index: Int) -> AVPlayer? {
        guard let round = quiz?.rounds[index], case let song = round.song, let path = song.streamPath, let url = client?.playerURL(path, format: song.format) else { return nil }
        let player = AVPlayer(url: url)
        // Past the introduction, where it's more itself.
        if let phrase = round.phrase { player.seek(to: CMTime(seconds: phrase.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        else if let length = song.duration, length > 75 { player.seek(to: CMTime(seconds: length * 0.3, preferredTimescale: 600)) }
        return player
    }

    /// Stops just before the line, so none of it is given away.
    private func listen(to player: AVPlayer, until cut: Double) async {
        let limit = Date.now + 45
        while !Task.isCancelled, Date.now < limit {
            heard = player.currentTime().seconds
            if heard >= cut - 0.12 { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        player.pause()
    }

    private func play(_ player: AVPlayer?) async {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        for _ in 0..<160 {
            if player.timeControlStatus == .playing { return hasSound = true }
            if player.currentItem?.status == .failed || Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func fadeOut() {
        guard let old = player else { return }
        player = nil
        Task {
            for step in 1...10 {
                old.volume = 1 - Float(step) / 10
                try? await Task.sleep(for: .milliseconds(40))
            }
            old.pause()
        }
    }
}

/// The way in, from the Library.
struct GuessBanner: View {
    let covers: [String]
    @Environment(\.openPage) private var openPage

    var body: some View {
        Button { openPage(.guess) } label: {
            HStack(spacing: 40) {
                Image(systemName: "questionmark").font(.system(size: 92, weight: .black)).frame(width: 110)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Guess the song").titleStyle(52)
                    Text("Or finish the lyric. Quizzes made from your Library, for one to four players").font(.system(size: 28, weight: .medium)).opacity(0.8)
                }
                Spacer()
                HStack(spacing: -40) {
                    ForEach(Array(covers.prefix(4).enumerated()), id: \.offset) { place, cover in
                        Artwork(path: cover, size: .grid).frame(width: 150).rotationEffect(.degrees([-6, 5, -3, 8][place])).shadow(radius: 10, y: 5)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 50)
            .frame(maxWidth: .infinity).frame(height: 210)
            .background { LinearGradient(colors: [Color(red: 0.36, green: 0.2, blue: 0.78), Color(red: 0.78, green: 0.2, blue: 0.5)], startPoint: .leading, endPoint: .trailing) }
            .clipShape(.rect(cornerRadius: 32))
        }
        .buttonStyle(.card)
        .focusSection()
    }
}
