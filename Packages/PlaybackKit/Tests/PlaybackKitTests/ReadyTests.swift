import Foundation
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// The next songs are here before the server goes away.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(5)), .fewAtOnce)
struct ReadyTests {
    private func makePlayer(ready: Int) -> Player {
        let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        player.isMuted = true
        player.use(.custom)
        player.retryDelays = [0.3, 0.5]
        player.songsReady = ready
        return player
    }

    private func wait(_ what: Comment, for limit: Double = 10, until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let end = ContinuousClock.now + .seconds(limit)
        while !condition() {
            guard ContinuousClock.now < end else {
                Issue.record("\(what)", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func plays(_ title: String, _ player: Player) async throws {
        try await wait("plays \(title)") { player.current?.title == title && player.state == .playing && player.position > 0.3 }
        #expect(player.errorMessage == nil)
    }

    @Test func playsOnWithoutTheServer() async throws {
        let door = try await Door(), player = makePlayer(ready: 3)
        defer { player.stop() }
        player.play(door.album())
        try await plays("A", player)
        // They're small, and come one after another.
        try await Task.sleep(for: .seconds(4))
        try await door.become("gone")
        player.seek(to: 11)
        try await plays("B", player)
        player.next()
        try await plays("C", player)
        // The ones that were passed don't go before there's something to replace them.
        player.seek(to: 58.5)
        try await plays("D", player)
    }

    /// Then waits for the first that isn't here, and carries on once it can.
    @Test func waitsAfterTheLastThatIsReady() async throws {
        let door = try await Door(), player = makePlayer(ready: 2)
        defer { player.stop() }
        player.play(door.album())
        try await plays("A", player)
        try await Task.sleep(for: .seconds(4))
        try await door.become("gone")
        player.next()
        player.next()
        try await plays("C", player)
        player.next()
        try await wait("waits") { player.isReconnecting && player.errorMessage != nil }
        #expect(player.current?.title == "D")
        try await door.become("ok")
        try await plays("D", player)
    }

    /// A new order counts for what's kept ready too.
    @Test func followsTheQueue() async throws {
        let door = try await Door(), player = makePlayer(ready: 2), songs = door.album()
        defer { player.stop() }
        player.play(songs)
        try await plays("A", player)
        #expect(player.reorderUpcoming([songs[3], songs[2], songs[1]].map(\.id)))
        try await Task.sleep(for: .seconds(4))
        try await door.become("gone")
        player.next()
        try await plays("D", player)
        player.next()
        try await plays("C", player)
        player.next()
        try await wait("doesn’t have B") { player.isReconnecting }
    }

    @Test func makesWayAndCarriesOn() async throws {
        let door = try await Door(over: 6), files = TrackFileStore(), songs = door.album()
        let slow = Task { try await files.keepReady(songs[2], within: .max) }
        try await Task.sleep(for: .seconds(1.5))
        let first = try await files.open(songs[0]), held = try await files.open(songs[0])
        #expect(first === held)
        let other = try await files.received(songs[2])
        try await Task.sleep(for: .seconds(1))
        let later = try await files.received(songs[2])
        #expect(other > 0 && later == other)
        // Somebody asks for it again once there's time.
        let size = try await files.keepReady(songs[2], within: .max)
        let same = try await slow.value
        #expect(size ?? 0 > other && same == size)
    }

    @Test func leavesRoom() async throws {
        let door = try await Door(), files = TrackFileStore(), song = door.album()[2]
        let big = try await files.keepReady(song, within: 1000), left = await files.known(song)
        #expect(big == nil && left == nil)
        let size = try await files.keepReady(song, within: 1_000_000_000)
        #expect(size ?? 0 > 1000)
    }
}

extension TrackFileStore {
    /// Without asking for it.
    fileprivate func received(_ item: PlaybackItem) throws -> Int {
        guard let download = known(item) else { throw CancellationError() }
        return download.received
    }
}
