import Foundation
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// What can happen while a song that started before all of it was here fades out.
/// Its file is no longer kept by then, and still being read.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(3)), .fewAtOnce)
struct LongFadeTests {
    enum Moment: CaseIterable { case skip, jumpBack, pause, changeNext, clearNext, crossfadeOff, serverGone }

    private func wait(_ what: Comment, for limit: Double = 10, until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(limit)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("\(what)", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func makePlayer(_ crossfade: Double) -> Player {
        let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        player.isMuted = true
        player.use(.custom)
        player.retryDelays = [0.3, 0.5]
        player.settings.crossfade = crossfade
        return player
    }

    /// The song of a minute, which is the only one that begins while it's arriving, up to where the next fades in.
    private func fade(_ player: Player, _ songs: [PlaybackItem]) async throws {
        player.play(songs)
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        player.seek(to: 33)
        try await wait("fades into the next", for: 32) { player.current?.title == songs[1].title }
    }

    /// No break and no message, and the place moves as fast as the time.
    private func playsOn(_ player: Player, _ title: String, for seconds: Double, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let from = player.position, end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            guard player.current?.title == title, player.state == .playing, player.errorMessage == nil else {
                Issue.record("\(player.current?.title ?? "nothing") is \(player.state) at \(player.position): \(player.errorMessage ?? "no message")", sourceLocation: sourceLocation)
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(abs(player.position - from - seconds) < 0.6, sourceLocation: sourceLocation)
    }

    @Test(arguments: [8.0, 12]) func fadesTimeAfterTime(crossfade: Double) async throws {
        let door = try await Door(over: 10), player = makePlayer(crossfade), album = door.album()
        defer { player.stop() }
        for _ in 0..<2 {
            try await fade(player, [album[2], album[3]])
            try await playsOn(player, "D", for: 11)
            player.stop()
        }
    }

    @Test(arguments: Moment.allCases) func carriesOn(after moment: Moment) async throws {
        let door = try await Door(over: 10), player = makePlayer(8), album = door.album()
        defer { player.stop() }
        try await fade(player, [album[2], album[3], album[1]])
        try await playsOn(player, "D", for: 1.5)
        switch moment {
        case .skip:
            player.next()
            try await wait("plays B") { player.current?.title == "B" && player.state == .playing && player.position > 0.3 }
            return try await playsOn(player, "B", for: 5)
        case .jumpBack:
            player.seek(to: 0.2)
            try await wait("starts over") { player.state == .playing && player.position > 0.4 }
        case .pause:
            player.pause()
            let place = player.position
            try await Task.sleep(for: .seconds(4))
            #expect(player.state == .paused && abs(player.position - place) < 0.3)
            player.resume()
            try await wait("goes on") { player.state == .playing && player.position > place + 0.3 }
        case .changeNext: player.playNext([album[0]])
        case .clearNext: player.clearUpcoming()
        case .crossfadeOff:
            player.settings.crossfade = 0
            try await wait("goes on") { player.state == .playing && player.position > 1.7 }
        case .serverGone: try await door.become("gone")
        }
        try await playsOn(player, "D", for: 9)
    }

    /// All of both songs is here before the fade can begin.
    @Test func losesTheServerJustBefore() async throws {
        let door = try await Door(over: 6), player = makePlayer(8), album = door.album()
        defer { player.stop() }
        player.play([album[2], album[3]])
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        player.seek(to: 30)
        try await wait("nearly there", for: 30) { player.position > 50 }
        try await door.become("gone")
        try await wait("fades into D", for: 6) { player.current?.title == "D" }
        try await playsOn(player, "D", for: 11)
    }
}
