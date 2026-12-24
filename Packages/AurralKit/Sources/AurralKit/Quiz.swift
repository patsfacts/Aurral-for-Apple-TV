import Foundation

/// Guess the song: a few seconds of music, and four songs it could be.
public struct Quiz: Sendable {
    public struct Round: Identifiable, Hashable, Sendable {
        public let id: Int
        public let answer: Song
        /// Four, with the answer somewhere among them.
        public let choices: [Song]
    }

    /// How long there is to answer.
    public static let seconds = 20.0
    public let rounds: [Round]
    public let players: Int

    /// Nil when there aren't enough different songs to choose from.
    public init?(songs: [Song], players: Int = 1, using random: inout some RandomNumberGenerator) {
        var titles = Set<String>()
        // The same song on another album would be a second right answer.
        let pool = songs.shuffled(using: &random).filter { song in
            guard song.isPlayable, !song.isPreview, (song.duration ?? 60) >= 20 else { return false }
            let name = Self.plain(song.title)
            return !name.isEmpty && titles.insert(name).inserted
        }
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
            return Round(id: index, answer: answer, choices: ([answer] + others).shuffled(using: &random))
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

extension AurralClient {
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
