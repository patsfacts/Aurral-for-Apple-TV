import Foundation
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// Getting the next songs ready never gets in the way of the one that's on, and
/// what's ready is always what really comes next.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(5)), .fewAtOnce)
struct ReadyRiskTests {
    enum Change: CaseIterable { case shuffle, repeatAll, repeatOne, remove, playNext, previous, crossfade }

    private func makePlayer() -> Player {
        let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        player.isMuted = true
        player.use(.custom)
        player.retryDelays = [0.3, 0.5]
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

    /// Nothing stops, and the place moves as fast as the time.
    private func playsOn(_ player: Player, for seconds: Double, _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let from = player.position, song = player.current?.id, end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            guard player.state == .playing, player.errorMessage == nil, player.current?.id == song else {
                Issue.record("\(what): \(player.current?.title ?? "nothing") is \(player.state) at \(player.position), \(player.errorMessage ?? "no message")", sourceLocation: sourceLocation)
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(abs(player.position - from - seconds) < 0.5, what, sourceLocation: sourceLocation)
    }

    /// Longer ones to choose from: C of a minute, D of half, and so on, each with a file of its own.
    private func long(_ door: Door) -> [PlaybackItem] {
        [(5, "V"), (6, "W"), (7, "X"), (8, "Y"), (9, "Z")].map { album, title in
            let base = "http://127.0.0.1:\(door.port)/api/library/stream/\(album)/\(album)-0?token=demo-session"
            return PlaybackItem(mediaKey: "\(album)", title: title, artist: "", album: "", albumID: "", artworkPath: nil, duration: 30, sampleRate: 44100, fileExtension: "flac",
                                fileRequest: URLRequest(url: URL(string: base)!, timeoutInterval: 30), streamURL: URL(string: base + "&format=mp4")!)
        }
    }

    /// Each song takes six seconds to arrive, and is left at any moment of that.
    @Test(arguments: [0.0, 8]) func skipsAboutWhileSongsArrive(crossfade: Double) async throws {
        let door = try await Door(over: 6), player = makePlayer()
        defer { player.stop() }
        player.settings.crossfade = crossfade
        player.play(long(door))
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        for (step, pause) in [0.4, 2.5, 7, 0.1, 5, 1.2].enumerated() {
            if step % 3 == 2 { player.previous() } else if step == 4 { player.jump(to: player.queue.items[4].id) } else { player.next() }
            let title = player.current?.title ?? ""
            try await wait("\(title) starts, step \(step)", for: 8) { player.state == .playing && player.position > 0.1 }
            try await playsOn(player, for: pause, "step \(step), \(title)")
        }
    }

    /// Changed with everything ready, and a little later the server is gone.
    @Test(arguments: Change.allCases) func hasReadyWhatReallyComesNext(change: Change) async throws {
        let door = try await Door(), player = makePlayer(), songs = long(door)
        defer { player.stop() }
        player.play(songs)
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        try await Task.sleep(for: .seconds(3))
        switch change {
        case .shuffle: player.setShuffled(true)
        case .repeatAll:
            player.jump(to: songs[4].id)
            player.cycleRepeat()
        case .repeatOne:
            player.cycleRepeat()
            player.cycleRepeat()
        case .remove: player.remove(songs[1].id)
        case .playNext: player.playNext([door.album()[3]])
        case .previous:
            player.next()
            try await wait("next") { player.current?.title == "W" && player.state == .playing }
            player.previous()
        case .crossfade: player.settings.crossfade = 6
        }
        try await wait("plays") { player.state == .playing && player.position > 0.2 }
        try await Task.sleep(for: .seconds(4))
        try await door.become("gone")
        let count = change == .repeatOne ? 1 : 3
        for number in 1...count {
            let before = player.current?.id
            let expected = change == .repeatOne ? player.current?.title : player.queue.repeatMode == .all ? player.queue.items[(player.queue.index + 1) % player.queue.items.count].title : player.queue.upNext.first?.title
            // By itself, as skipping turns the repeat into something else.
            player.seek(to: 28.5 - player.settings.crossfade)
            try await wait("\(number) follows after \(change)") { (player.current?.id != before || change == .repeatOne) && player.position < 8 && player.position > 0.3 && player.state == .playing }
            #expect(player.current?.title == expected && player.errorMessage == nil, "song \(number) after \(change)")
        }
    }

    /// Longer than a song, with what's ready in between. Apple's player only has the next one.
    @Test(arguments: EngineKind.allCases) func comesBackAfterALongOutage(kind: EngineKind) async throws {
        let door = try await Door(), player = makePlayer()
        defer { player.stop() }
        player.use(kind)
        player.isServerUp = { false }
        player.play(long(door))
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        try await Task.sleep(for: .seconds(4))
        try await door.become("gone")
        var heard = [player.current?.title ?? ""]
        for _ in 0..<4 where !player.isReconnecting {
            player.next()
            try await wait("next, or waiting", for: 14) { player.isReconnecting || player.state == .playing && player.position > 0.3 }
            if !player.isReconnecting { heard.append(player.current?.title ?? "") }
        }
        print("READY \(kind): heard \(heard) without the server")
        if kind == .custom { #expect(heard == ["V", "W", "X", "Y"]) }
        #expect(player.isReconnecting)
        let waiting = player.current?.title
        try await door.become("ok")
        try await wait("carries on", for: 14) { player.state == .playing && player.position > 0.3 && player.errorMessage == nil }
        #expect(player.current?.title == waiting)
    }
}
