import Foundation
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// More music can arrive after the queue has ended.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(5)), .fewAtOnce)
struct RanOutTests {
    /// Plays the last seconds of one song, with nothing after it.
    private func playToTheEnd(_ kind: EngineKind, stopsAfterTrack: Bool = false, skips: Bool = false) async throws -> (Player, [PlaybackItem]) {
        let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!), songs = try await Door().album()
        player.isMuted = true
        player.use(kind)
        player.play([songs[0]])
        try await wait { player.state == .playing && player.position > 0.2 }
        player.stopsAfterTrack = stopsAfterTrack
        if skips { player.next() } else { player.seek(to: 10.5) }
        try await wait { player.state == .idle }
        return (player, songs)
    }

    private func wait(sourceLocation: SourceLocation = #_sourceLocation, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < end else {
                Issue.record("took too long", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test(arguments: EngineKind.allCases, [true, false]) func carriesOn(kind: EngineKind, skips: Bool) async throws {
        let (player, songs) = try await playToTheEnd(kind, skips: skips)
        defer { player.stop() }
        player.append(Array(songs[1...2]), carryingOn: true)
        try await wait { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "B" && player.queue.upNext.map(\.title) == ["C"])
    }

    /// It ended for want of songs, so it says so, and Play asks for more.
    @Test func waitsForMore() async throws {
        let (player, songs) = try await playToTheEnd(.custom)
        defer { player.stop() }
        var asked = 0
        player.onWantsMore = { asked += 1 }
        #expect(player.errorMessage == nil && !player.isWaitingForMore)
        player.supply = .asking
        #expect(player.isWaitingForMore && player.errorMessage == "Can’t reach the server. Trying again…")
        player.supply = .gaveUp
        #expect(player.errorMessage == "Can’t reach the server. Press Play to try again.")
        player.supply = .reached
        #expect(player.errorMessage == nil)
        player.togglePlayPause()
        #expect(asked == 1 && player.state == .idle)
        // The one that ended can still be heard again.
        player.previous()
        try await wait { player.state == .playing && player.current?.title == "A" }
        // Nobody needs to know while there's music.
        #expect(!player.isWaitingForMore && player.errorMessage == nil && asked == 1)
        player.seek(to: 10.5)
        try await wait { player.state == .idle }
        player.supply = .asking
        #expect(player.isWaitingForMore)
        // As the sleep timer does, and moving the music to another device.
        player.pause()
        #expect(!player.isWaitingForMore && player.errorMessage == nil)
        player.append([songs[1]], carryingOn: true)
        #expect(player.state == .idle)
        player.resume()
        #expect(asked == 1)
    }

    /// Only when that's what they're for, and not once the music was to stop.
    @Test func staysQuiet() async throws {
        let (player, songs) = try await playToTheEnd(.custom)
        defer { player.stop() }
        player.append([songs[1]])
        #expect(player.state == .idle && player.current?.title == "A")

        let (sleepy, others) = try await playToTheEnd(.custom, stopsAfterTrack: true)
        defer { sleepy.stop() }
        sleepy.append([others[1]], carryingOn: true)
        #expect(sleepy.state == .idle)

        let (paused, rest) = try await playToTheEnd(.custom)
        defer { paused.stop() }
        paused.pause()
        paused.append([rest[1]], carryingOn: true)
        #expect(paused.state == .idle)

        let (stopped, more) = try await playToTheEnd(.custom)
        stopped.stop()
        stopped.append([more[1]], carryingOn: true)
        #expect(stopped.state == .idle && stopped.current == nil)
    }
}
