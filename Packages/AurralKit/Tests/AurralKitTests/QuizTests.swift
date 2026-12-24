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
        #expect(Set(quiz.rounds.map(\.answer.id)).count == quiz.rounds.count)
        #expect(Set(quiz.rounds.map(\.answer.artist)).count == quiz.rounds.count)
        for round in quiz.rounds {
            #expect(round.choices.count == 4 && Set(round.choices.map(\.title)).count == 4 && round.choices.contains(round.answer))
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

    @Test func rewardsSpeed() {
        #expect(Quiz.points(after: 0) == 1000 && Quiz.points(after: Quiz.seconds) == 100 && Quiz.points(after: 99) == 100 && Quiz.points(after: 10) == 550)
    }
}
