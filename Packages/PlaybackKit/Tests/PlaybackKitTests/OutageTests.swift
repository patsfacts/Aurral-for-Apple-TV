import Foundation
import Testing
@testable import PlaybackKit

/// What the player does when the server misbehaves. Each test gets a way into
/// the mock server of its own, so they can run together. See `Door` there.
private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

struct Door {
    let port: Int

    init(_ mode: String = "ok") async throws { port = try await Self.ask("mode=\(mode)") }

    /// `over` is how many seconds a whole file takes to arrive.
    init(_ mode: String = "ok", over: Double) async throws { port = try await Self.ask("mode=\(mode)&over=\(over)") }

    func become(_ mode: String, over: Double = 0) async throws { _ = try await Self.ask("port=\(port)&mode=\(mode)&over=\(over)") }

    private static func ask(_ query: String) async throws -> Int {
        struct Answer: Decodable { let port: Int }
        let url = URL(string: "\(server!)/api/mock/door?token=demo-session&\(query)")!
        return try await JSONDecoder().decode(Answer.self, from: URLSession.shared.data(from: url).0).port
    }

    /// Two songs of 12 seconds, then longer ones.
    func album(token: String = "demo-session", patience: Double = 30) -> [PlaybackItem] {
        [("1/1-0", "A", 12.0), ("1/1-1", "B", 12), ("1/1-2", "C", 60), ("5/5-0", "D", 30)].map { path, title, seconds in
            let base = "http://127.0.0.1:\(port)/api/library/stream/\(path)?token=\(token)"
            return PlaybackItem(mediaKey: path, title: title, artist: "", album: "", albumID: "", artworkPath: nil, duration: seconds, sampleRate: 44100, fileExtension: "flac",
                                fileRequest: URLRequest(url: URL(string: base)!, timeoutInterval: patience), streamURL: URL(string: base + "&format=mp4")!)
        }
    }
}

@MainActor private func makePlayer(_ kind: EngineKind) -> Player {
    let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    player.isMuted = true
    player.use(kind)
    player.retryDelays = [0.3, 0.5]
    return player
}

@MainActor private func wait(_ what: Comment, for limit: Double = 8, until condition: () -> Bool,
                             sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let deadline = ContinuousClock.now + .seconds(limit)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record(what, sourceLocation: sourceLocation)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(2)), .fewAtOnce)
struct OutageTests {
    @Test(arguments: EngineKind.allCases, ["gone", "dropped", "503", "cut"])
    func waitsForTheServerAndPlaysTheSameSong(kind: EngineKind, trouble: String) async throws {
        // Half a file is enough for the custom player to begin with. See `StreamingTests`.
        if kind == .custom, trouble == "cut" { return }
        let door = try await Door(trouble), player = makePlayer(kind)
        defer { player.stop() }
        // As the app does it. A server that sends half a file is still up.
        player.isServerUp = { trouble == "cut" }
        player.play(door.album())
        try await wait("says so") { player.isReconnecting && player.errorMessage != nil }
        #expect(player.isPlaying)
        try await Task.sleep(for: .seconds(trouble == "cut" ? 0.2 : 2))
        #expect(player.current?.title == "A" && player.isReconnecting)
        try await door.become("ok")
        try await wait("plays A") { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "A" && player.errorMessage == nil && !player.isReconnecting)
    }

    /// The server can come back between a try that failed and asking whether it's
    /// there. What went wrong while it was away says nothing about the song.
    @Test(arguments: EngineKind.allCases)
    func doesntBlameTheSongForAnOutage(kind: EngineKind) async throws {
        let door = try await Door("dropped"), player = makePlayer(kind)
        defer { player.stop() }
        var isUp = false
        player.isServerUp = { isUp }
        player.play(door.album())
        try await Task.sleep(for: .seconds(4))
        #expect(player.current?.title == "A" && player.isReconnecting)
        isUp = true
        try await Task.sleep(for: .seconds(0.7))
        try await door.become("ok")
        try await wait("plays") { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "A" && player.errorMessage == nil)
    }

    @Test(arguments: EngineKind.allCases)
    func carriesOnFromTheSamePlace(kind: EngineKind) async throws {
        let door = try await Door(), player = makePlayer(kind)
        defer { player.stop() }
        player.play(door.album(), startingAt: 2)
        try await wait("starts") { player.state == .playing }
        player.seek(to: 40)
        try await wait("gets going") { player.state == .playing && player.position > 41 }
        try await door.become("gone")
        // The custom engine has the whole song, and shouldn't notice.
        if kind == .custom {
            try await Task.sleep(for: .seconds(3))
            #expect(player.state == .playing && player.errorMessage == nil && player.position > 43)
        } else {
            // Apple's player may have it all by now too. Going back makes it ask again.
            player.seek(to: 20)
            try await Task.sleep(for: .seconds(3))
            #expect(player.current?.title == "C")
        }
        try await door.become("ok")
        try await wait("plays C", for: 12) { player.state == .playing && player.position > (kind == .custom ? 43 : 20.5) }
        #expect(player.current?.title == "C" && player.errorMessage == nil)
    }

    @Test(arguments: EngineKind.allCases)
    func waitsBetweenSongs(kind: EngineKind) async throws {
        let door = try await Door(), player = makePlayer(kind)
        defer { player.stop() }
        let album = door.album()
        player.play([album[0]])
        try await wait("starts") { player.state == .playing }
        player.seek(to: 8)
        try await wait("gets going") { player.state == .playing && player.position > 8.2 }
        try await door.become("gone")
        player.append([album[1], album[2]])
        try await wait("reaches B") { player.current?.title == "B" && player.isReconnecting }
        #expect(player.position < 0.1)
        try await door.become("ok")
        try await wait("plays B") { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "B" && player.errorMessage == nil)
    }

    /// The next song couldn't be had at first, but arrives while this one plays.
    @Test(arguments: EngineKind.allCases)
    func getsTheNextSongInTime(kind: EngineKind) async throws {
        let door = try await Door(), player = makePlayer(kind)
        defer { player.stop() }
        let album = door.album()
        player.play([album[0]])
        try await wait("starts") { player.state == .playing && player.position > 0.2 }
        try await door.become("gone")
        player.append([album[1], album[2]])
        try await Task.sleep(for: .seconds(1))
        try await door.become("ok")
        var sawLoading = false
        try await wait("reaches B", for: 15) {
            if player.state != .playing || player.errorMessage != nil { sawLoading = true }
            return player.current?.title == "B" && player.position > 0.5
        }
        #expect(!sawLoading)
    }

    @Test(arguments: EngineKind.allCases)
    func leavesABrokenSongBehind(kind: EngineKind) async throws {
        let door = try await Door("broken"), good = try await Door(), player = makePlayer(kind)
        defer { player.stop() }
        player.play([door.album()[0], good.album()[2]])
        try await wait("skips to C", for: 15) { player.current?.title == "C" && player.state == .playing && player.position > 0.3 }
        #expect(player.errorMessage != nil)
    }

    @Test(arguments: EngineKind.allCases)
    func stopsForAnEndedSession(kind: EngineKind) async throws {
        let door = try await Door(), player = makePlayer(kind)
        defer { player.stop() }
        var asked = 0
        player.onSignedOut = { asked += 1 }
        player.play(door.album(token: "old"))
        try await wait("asks") { asked > 0 }
        #expect(player.current?.title == "A" && player.state == .paused && asked == 1)
    }

    @Test(arguments: EngineKind.allCases)
    func handsOverToTheListenerInTheEnd(kind: EngineKind) async throws {
        let door = try await Door("gone"), player = makePlayer(kind)
        defer { player.stop() }
        player.patience = .seconds(1)
        player.play(door.album())
        try await wait("stops trying") { player.state == .paused }
        #expect(player.current?.title == "A" && player.errorMessage != nil && !player.isPlaying)
        try await door.become("ok")
        try await Task.sleep(for: .seconds(1))
        #expect(player.state == .paused)
        player.togglePlayPause()
        try await wait("plays A") { player.state == .playing && player.position > 0.3 }
        #expect(player.current?.title == "A" && player.errorMessage == nil)
    }

    @Test(arguments: EngineKind.allCases)
    func theRemoteStillWorksWhileWaiting(kind: EngineKind) async throws {
        let door = try await Door("gone"), player = makePlayer(kind)
        defer { player.stop() }
        player.play(door.album())
        try await wait("waits") { player.isReconnecting }
        player.next()
        player.next()
        try await wait("waits for C") { player.isReconnecting && player.current?.title == "C" }
        player.seek(to: 30)
        player.pause()
        #expect(!player.isPlaying)
        try await door.become("ok")
        try await Task.sleep(for: .seconds(1.5))
        #expect(player.state == .paused)
        player.resume()
        try await wait("plays C from there") { player.state == .playing && player.position > 30.3 }
        #expect(player.current?.title == "C" && player.position < 33)
    }

    @Test(arguments: EngineKind.allCases)
    func givesUpOnASilentServer(kind: EngineKind) async throws {
        let door = try await Door("silent"), player = makePlayer(kind)
        defer { player.stop() }
        player.play(door.album(patience: 2))
        // Apple's player is asked about separately, which takes 15 seconds more.
        try await wait("says so", for: 22) { player.isReconnecting }
        #expect(player.current?.title == "A")
        try await door.become("gone")
        try await door.become("ok")
        try await wait("plays A", for: 22) { player.state == .playing && player.position > 0.3 }
    }
}
