import Foundation

/// A game made from the library: which song this is, or how its next line goes.
public struct Quiz: Sendable {
    public struct Round: Identifiable, Hashable, Sendable {
        public let id: Int
        public let song: Song
        /// Four, with the right one somewhere among them.
        public let choices: [Choice]
        /// When it's the words that have to be guessed.
        public let phrase: Phrase?
        public var answer: Choice? { choices.first(where: \.isRight) }
    }

    public struct Choice: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let detail: String
        public let isRight: Bool
    }

    /// Part of a song that stops just before a line.
    public struct Phrase: Hashable, Sendable {
        public struct Line: Hashable, Sendable { public let start: Double; public let text: String }
        /// What's heard first.
        public let lead: [Line]
        /// When the line to guess begins.
        public let cut: Double
        public let answer: String
        public let others: [String]
        public var start: Double { max(0, (lead.first?.start ?? cut) - 0.4) }
    }

    public enum Kind: String, CaseIterable, Sendable { case song, lyric }

    /// How long there is to answer.
    public static let seconds = 20.0
    public let rounds: [Round]
    public let players: Int

    /// Nil when there aren't enough different songs to choose from.
    public init?(songs: [Song], players: Int = 1, using random: inout some RandomNumberGenerator) {
        let pool = Self.usable(songs, using: &random)
        guard pool.count >= 4 else { return nil }
        // One from each artist before a second from anyone.
        var heard: [String: Int] = [:]
        let turns = pool.map { song -> (Int, Song) in
            defer { heard[song.artist.lowercased(), default: 0] += 1 }
            return (heard[song.artist.lowercased(), default: 0], song)
        }
        let answers = turns.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1).prefix(Self.length(players: players))
        self.players = players
        rounds = answers.enumerated().map { index, answer in
            let others = pool.filter { $0.id != answer.id }.shuffled(using: &random).prefix(3)
            let choices = ([answer] + others).map { Choice(id: $0.id, title: $0.title, detail: $0.artist, isRight: $0.id == answer.id) }
            return Round(id: index, song: answer, choices: choices.shuffled(using: &random), phrase: nil)
        }
    }

    /// Nil when there are too few for everyone to have the same turns.
    init?(phrases: [(song: Song, phrase: Phrase)], players: Int, using random: inout some RandomNumberGenerator) {
        let count = min(phrases.count, Self.length(players: players)) / players * players
        guard count >= 3 else { return nil }
        self.players = players
        rounds = phrases.prefix(count).enumerated().map { index, item in
            let choices = ([item.phrase.answer] + item.phrase.others).enumerated().map { Choice(id: "\(index)-\($0)", title: $1, detail: "", isRight: $0 == 0) }
            return Round(id: index, song: item.song, choices: choices.shuffled(using: &random), phrase: item.phrase)
        }
    }

    /// Mixed up, and without the same song twice: on another album it would be
    /// a second right answer.
    static func usable(_ songs: [Song], using random: inout some RandomNumberGenerator) -> [Song] {
        var titles = Set<String>()
        return songs.shuffled(using: &random).filter { song in
            guard song.isPlayable, !song.isPreview, (song.duration ?? 60) >= 20 else { return false }
            let name = Self.plain(song.title)
            return !name.isEmpty && titles.insert(name).inserted
        }
    }

    /// The same number of turns each.
    public static func length(players: Int) -> Int { players == 1 ? 10 : max(1, 12 / players) * players }

    public func player(for round: Int) -> Int { round % players }

    /// A thousand straight away, falling to a hundred as time runs out.
    public static func points(after elapsed: Double) -> Int {
        let left = 1 - min(max(elapsed / seconds, 0), 1)
        return Int(((100 + 900 * left) / 10).rounded()) * 10
    }

    /// A title without "(Live)", "- 2011 Remaster" and the like.
    static func plain(_ title: String) -> String {
        var text = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if let dash = text.range(of: " - ") { text = String(text[..<dash.lowerBound]) }
        let cut = text.replacing(/\s*[\(\[].*?[\)\]]/, with: "")
        // Some titles are nothing but brackets.
        if cut.contains(where: \.isLetter) { text = cut }
        return text.filter { $0.isLetter || $0.isNumber }
    }
}

extension Quiz.Phrase {
    /// A line worth guessing, from anywhere in the song. Nil when nothing fits.
    init?(_ lyrics: Lyrics, using random: inout some RandomNumberGenerator) {
        guard lyrics.isTimed else { return nil }
        let lines = lyrics.lines, names = lines.map { Quiz.words($0.text) }
        let long = lines.indices.filter { names[$0].split(separator: " ").count >= 3 }
        for place in long.shuffled(using: &random) where place >= 3 {
            let before = place - 3 ..< place
            guard before.allSatisfy({ !names[$0].isEmpty }), !before.contains(where: { names[$0] == names[place] }),
                  (1...10).contains(lines[place].start - lines[place - 1].start), (4...26).contains(lines[place].start - lines[place - 3].start) else { continue }
            // A chorus can go on differently each time, and both would be right.
            let follows = Set(lines.indices.dropFirst().filter { names[$0 - 1] == names[place - 1] }.map { names[$0] })
            var used = follows.union([names[place]]).union(before.map { names[$0] })
            let others = long.shuffled(using: &random).filter { used.insert(names[$0]).inserted }.prefix(3)
            guard others.count == 3 else { continue }
            self.init(lead: before.map { .init(start: lines[$0].start, text: lines[$0].text) }, cut: lines[place].start, answer: lines[place].text, others: others.map { lines[$0].text })
            return
        }
        return nil
    }
}

extension Quiz {
    /// A line as it sounds, whatever its punctuation.
    static func words(_ line: String) -> String {
        line.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber || $0 == " " }
            .split(separator: " ").joined(separator: " ")
    }
}

extension AurralClient {
    /// Looks through songs from all over the library until enough have timed
    /// words. Aurral may have to look each one up, so this can take a while.
    public func lyricQuiz(players: Int) async throws -> Quiz {
        var random = SystemRandomNumberGenerator()
        let pool = Quiz.usable(try await songs(SongQuery(sort: .random), limit: 100, shuffled: true).songs, using: &random)
        let wanted = Quiz.length(players: players)
        var found: [(song: Song, phrase: Quiz.Phrase)] = []
        for start in stride(from: 0, to: min(pool.count, 60), by: 6) where found.count < wanted {
            await withTaskGroup(of: (Song, Quiz.Phrase)?.self) { group in
                for song in pool.dropFirst(start).prefix(6) {
                    group.addTask {
                        var random = SystemRandomNumberGenerator()
                        guard let lyrics = try? await lyrics(for: song), let phrase = Quiz.Phrase(lyrics, using: &random) else { return nil }
                        return (song, phrase)
                    }
                }
                for await item in group { if let item { found.append(item) } }
            }
            try Task.checkCancellation()
        }
        guard let quiz = Quiz(phrases: found, players: players, using: &random) else {
            throw AurralError.server(status: 404, message: "Not enough tracks with timed lyrics turned up. Try again for a different mix.")
        }
        return quiz
    }

    /// Songs from all over the library. Fails when there are too few.
    public func quiz(players: Int) async throws -> Quiz {
        let songs = try await songs(SongQuery(sort: .random), limit: 100, shuffled: true).songs
        var random = SystemRandomNumberGenerator()
        guard let quiz = Quiz(songs: songs, players: players, using: &random) else {
            throw AurralError.server(status: 404, message: "Your Library needs at least four different tracks to play this.")
        }
        return quiz
    }
}
