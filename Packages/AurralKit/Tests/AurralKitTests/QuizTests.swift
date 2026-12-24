import Testing
@testable import AurralKit

@Suite struct QuizTests {
    private func song(_ n: Int, _ title: String, artist: String = "Someone", path: String? = "/library/stream/1/1", seconds: Double = 200) -> Song {
        Song(id: "\(n)", title: title, artist: artist, album: "", duration: seconds, format: "flac", streamPath: path, artworkPath: nil)
    }

    private func quiz(_ songs: [Song], players: Int = 1) -> Quiz? {
        var random = SystemRandomNumberGenerator()
        return Quiz(songs: songs, players: players, using: &random)
    }

    @Test(arguments: 1...4) func givesEveryoneTheSameTurns(players: Int) throws {
        let quiz = try #require(quiz((0..<60).map { song($0, "Song \($0)", artist: "Band \($0 % 20)") }, players: players))
        #expect(quiz.rounds.count == (players == 1 ? 10 : 12))
        #expect(Set(quiz.rounds.map(\.song.id)).count == quiz.rounds.count)
        #expect(Set(quiz.rounds.map(\.song.artist)).count == quiz.rounds.count)
        for round in quiz.rounds {
            #expect(round.choices.count == 4 && Set(round.choices.map(\.title)).count == 4 && round.choices.count(where: \.isRight) == 1 && round.answer?.title == round.song.title)
        }
    }

    @Test func hasOnlyOneRightAnswer() {
        let same = ["Hello", "Hello (Live)", "Hello - 2011 Remaster", "HELLO [Demo]", "Héllo"].enumerated().map { song($0, $1) }
        #expect(quiz(same + [song(8, "Two"), song(9, "Three")]) == nil)
        #expect(quiz(same + [song(8, "Two"), song(9, "Three"), song(10, "(Four)")])?.rounds.count == 4)
    }

    @Test func leavesOutWhatCannotBePlayed() {
        let songs = [song(1, "One"), song(2, "Two"), song(3, "Three")]
        #expect(quiz(songs + [song(4, "Four", path: nil)]) == nil)
        #expect(quiz(songs + [song(4, "Four", path: "/previews?trackName=Four")]) == nil)
        #expect(quiz(songs + [song(4, "Four", seconds: 8)]) == nil)
        #expect(quiz(songs + [song(4, "Four")]) != nil)
    }

    private func lyrics(_ lines: [String], every gap: Double = 3) throws -> Lyrics {
        try #require(Lyrics(LyricsWire.Content(synced: true, lines: lines.enumerated().map { .init(start: Double($0) * gap * 1000, value: $1) })))
    }

    @Test func stopsBeforeALine() throws {
        var random = SystemRandomNumberGenerator()
        let song = try lyrics((1...12).map { "This is line \($0)" })
        for _ in 0..<50 {
            let phrase = try #require(Quiz.Phrase(song, using: &random))
            #expect(phrase.lead.count == 3 && phrase.lead.last!.start == phrase.cut - 3 && phrase.start < phrase.cut)
            #expect(Set(phrase.others + [phrase.answer] + phrase.lead.map(\.text)).count == 7)
        }
        #expect(Quiz.Phrase(try lyrics((1...6).map { "This is line \($0)" }), using: &random) == nil)
        #expect(Quiz.Phrase(try lyrics((1...12).map { "This is line \($0)" }, every: 20), using: &random) == nil)
        #expect(Quiz.Phrase(try #require(Lyrics(LyricsWire.Content(synced: false, lines: (1...12).map { .init(start: nil, value: "This is line \($0)") }))), using: &random) == nil)
    }

    /// "Same old line" is followed by two different ones, so neither can be a
    /// wrong answer to the other.
    @Test func neverOffersASecondRightLine() throws {
        var random = SystemRandomNumberGenerator()
        let song = try lyrics(["One for this", "Two for this", "Same old line", "Goes this way", "Five for this", "Six for this", "Same old line!", "Goes that way", "Nine for this", "Ten for this", "Eleven for this", "Twelve for this"])
        for _ in 0..<100 {
            let phrase = try #require(Quiz.Phrase(song, using: &random))
            #expect(!(phrase.answer.hasPrefix("Goes") && phrase.others.contains { $0.hasPrefix("Goes") }))
        }
    }

    @Test func rewardsSpeed() {
        #expect(Quiz.points(after: 0) == 1000 && Quiz.points(after: Quiz.seconds) == 100 && Quiz.points(after: 99) == 100 && Quiz.points(after: 10) == 550)
    }
}
