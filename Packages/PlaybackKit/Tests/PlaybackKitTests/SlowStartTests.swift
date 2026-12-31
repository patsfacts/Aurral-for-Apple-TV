import Foundation
import Synchronization
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// The system can take a while to get the audio ready. What's pressed meanwhile still counts.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(5)), .fewAtOnce)
struct SlowStartTests {
    private func makePlayer(_ kind: EngineKind, _ audio: SlowAudio) async throws -> (Player, [PlaybackItem]) {
        let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        player.isMuted = true
        player.use(kind)
        player.output.getReady = { try await audio.getReady() }
        return (player, try await Door().album())
    }

    private func wait(_ what: Comment, for limit: Double = 8, until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let end = ContinuousClock.now + .seconds(limit)
        while !condition() {
            guard ContinuousClock.now < end else {
                Issue.record(what, sourceLocation: sourceLocation)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test(arguments: EngineKind.allCases) func pauseBeforeItBegins(kind: EngineKind) async throws {
        let audio = SlowAudio(), (player, songs) = try await makePlayer(kind, audio)
        defer { player.stop() }
        player.play(songs)
        #expect(player.state == .loading)
        player.pause()
        #expect(player.state == .paused)
        try await Task.sleep(for: .seconds(2))
        #expect(player.state == .paused && player.position == 0)
        player.resume()
        #expect(player.state == .loading)
        try await wait("plays after all") { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "A" && player.errorMessage == nil)
    }

    /// The last choice counts, and the ones before it are never heard.
    @Test(arguments: EngineKind.allCases) func skipAndSeekBeforeItBegins(kind: EngineKind) async throws {
        let audio = SlowAudio(), (player, songs) = try await makePlayer(kind, audio)
        defer { player.stop() }
        var heard: [String] = []
        player.onListening = { heard.append($0.title) }
        player.play(songs)
        player.next()
        player.next()
        player.seek(to: 20)
        #expect(player.position == 20 && player.currentTime == 20)
        try await wait("plays from there") { player.state == .playing && player.position > 20.3 }
        #expect(player.position < 22 && player.current?.title == "C" && heard == ["C"])
    }

    /// Chosen while another is paused, which mustn't come back or get in the way.
    @Test(arguments: EngineKind.allCases) func anotherSongAfterAPause(kind: EngineKind) async throws {
        let audio = SlowAudio(), (player, songs) = try await makePlayer(kind, audio)
        defer { player.stop() }
        player.play(songs, startingAt: 2)
        try await wait("starts") { player.position > 1 }
        player.pause()
        player.jump(to: songs[3].id)
        #expect(player.state == .loading && player.position == 0)
        try await Task.sleep(for: .milliseconds(500))
        #expect(player.state == .loading && player.position == 0 && player.source == nil)
        try await wait("plays the other") { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "D" && player.position < 2)
    }

    @Test(arguments: EngineKind.allCases) func pauseWhileResuming(kind: EngineKind) async throws {
        let audio = SlowAudio(), (player, songs) = try await makePlayer(kind, audio)
        defer { player.stop() }
        player.play(songs, startingAt: 2)
        try await wait("starts") { player.state == .playing && player.position > 0.5 }
        player.pause()
        let place = player.currentTime
        player.togglePlayPause()
        #expect(player.state == .loading)
        player.togglePlayPause()
        #expect(player.state == .paused)
        try await Task.sleep(for: .seconds(2))
        #expect(player.state == .paused && abs(player.currentTime - place) < 0.1)
        player.togglePlayPause()
        try await wait("carries on") { player.state == .playing && player.currentTime > place + 0.3 }
        #expect(player.currentTime < place + 1.5)
    }

    /// Nothing is skipped, and Play tries again.
    @Test func waitsWhenThereIsNoAudio() async throws {
        let audio = SlowAudio(), (player, songs) = try await makePlayer(.custom, audio)
        defer { player.stop() }
        audio.fails.store(true, ordering: .relaxed)
        player.play(songs, startingAt: 1)
        try await wait("says so") { player.state == .paused && player.errorMessage != nil }
        audio.fails.store(false, ordering: .relaxed)
        player.resume()
        try await wait("plays") { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "B" && player.errorMessage == nil)
    }

    /// It's already there while something plays, so the next song needn't wait.
    @Test(arguments: EngineKind.allCases) func onlyAsksWhenSilent(kind: EngineKind) async throws {
        let audio = SlowAudio(), (player, songs) = try await makePlayer(kind, audio)
        defer { player.stop() }
        player.play(songs)
        try await wait("starts") { player.state == .playing }
        player.next()
        try await wait("plays the next") { player.current?.title == "B" && player.state == .playing && player.position > 0.3 }
        #expect(audio.asked.load(ordering: .relaxed) == 1)
    }
}

private final class SlowAudio: Sendable {
    let asked = Atomic(0), fails = Atomic(false)

    func getReady() async throws {
        asked.add(1, ordering: .relaxed)
        try await Task.sleep(for: .seconds(1))
        if fails.load(ordering: .relaxed) { throw CancellationError() }
    }
}
