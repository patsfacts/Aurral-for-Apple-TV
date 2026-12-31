import Foundation
import Testing
@testable import PlaybackKit

/// Plays real files through both engines, muted. Needs the mock server:
///
///     python3 Tools/mock_server.py 3901 &
///     MOCK_SERVER=http://localhost:3901 swift test --package-path Packages/PlaybackKit
private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

private func item(_ path: String, title: String, seconds: Double, rate: Double = 44100, album: String = "") -> PlaybackItem {
    let base = "\(server ?? "http://localhost")/api/library/stream/\(path)?token=demo-session"
    return PlaybackItem(mediaKey: path, title: title, artist: "", album: "", albumID: album, artworkPath: nil, duration: seconds,
                        sampleRate: rate, fileExtension: "flac", fileRequest: URLRequest(url: URL(string: base)!),
                        streamURL: URL(string: base + "&format=mp4")!)
}

private let seamless = [item("1/1-0", title: "A", seconds: 12), item("1/1-1", title: "B", seconds: 12), item("1/1-2", title: "C", seconds: 60)]
private let mixed = [item("3/3-0", title: "44", seconds: 8), item("3/3-1", title: "96", seconds: 8, rate: 96000), item("3/3-2", title: "48", seconds: 8, rate: 48000)]

@MainActor private func makePlayer(_ kind: EngineKind) -> Player {
    let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    player.isMuted = true
    player.use(kind)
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

@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(5)), .fewAtOnce)
struct PlayerTests {
    @Test(arguments: EngineKind.allCases)
    func playsInRealTimeAndReadsTheSource(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(seamless)
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        try await wait("reads the source") { player.source != nil }
        let source = try #require(player.source)
        #expect(source.codec == "FLAC" && source.sampleRate == 44100 && source.bitDepth == 16 && source.channels == 2)
        #expect(abs((source.seconds ?? 0) - 12) < 0.1)
        let before = player.position
        let clock = ContinuousClock.now
        try await Task.sleep(for: .seconds(2))
        let elapsed = (ContinuousClock.now - clock) / .seconds(1)
        #expect(abs(player.position - before - elapsed) < 0.4)
    }

    /// The vocal reducer mustn't be thrown away before the file arrives. The
    /// test tone sits mostly in the middle, so it gets quieter.
    @Test func softensVocalsWithNothingUpNext() async throws {
        let player = makePlayer(.custom)
        defer { player.stop() }
        player.play([seamless[0]])
        try await wait("starts") { player.position > 0.5 && (player.levels?.max() ?? 0) > 0.3 }
        let before = player.levels?.max() ?? 0
        player.settings.softensVocals = true
        try await wait("gets quieter") { player.position > 1 && player.levels.map { ($0.max() ?? 1) < before - 0.05 } == true }
    }

    @Test func crossfadesAndLevelsAndEqualizes() async throws {
        let player = makePlayer(.custom)
        defer { player.stop() }
        player.settings.crossfade = 3
        player.settings.levelsVolume = true
        player.play(seamless)
        try await wait("starts") { player.position > 0.3 && player.levelingGain != nil }
        #expect(abs((player.levelingGain ?? 0) + 4) < 0.01)
        player.settings.isEqualizerOn = true
        player.settings.equalizer = Equalizer.presets[1].equalizer
        try await wait("carries on with the equalizer") { player.state == .playing && player.position > 0.5 && player.position < 4 }
        player.seek(to: 7.5)
        try await wait("the next one comes in early") { player.current?.title == "B" }
        #expect(player.position < 1 && player.state == .playing)
        player.settings = AudioSettings()
        try await wait("carries on untouched") { player.current?.title == "B" && player.state == .playing && player.position > 1 }
        #expect(player.levelingGain == nil && player.errorMessage == nil)
    }

    /// With the album's next song already lined up, one from elsewhere comes first.
    @Test(arguments: [0.0, 4]) func playsAnotherChoiceWithoutAGap(crossfade: Double) async throws {
        let player = makePlayer(.custom)
        defer { player.stop() }
        player.settings.crossfade = crossfade
        player.play([item("1/1-0", title: "A", seconds: 12, album: "1"), item("1/1-1", title: "B", seconds: 12, album: "1")])
        try await wait("starts") { player.position > 0.3 }
        player.seek(to: 4)
        // Time for the next one to be fetched and joined on.
        try await wait("goes on") { player.position > 5.5 }
        player.playNext([item("5/5-0", title: "D", seconds: 30, album: "5")])
        try await wait("comes in before A would have ended", for: 7) { player.current?.title == "D" }
        try await wait("is heard") { player.position > crossfade + 0.5 && (player.levels?.max() ?? 0) > 0.3 }
    }

    @Test(arguments: [EngineKind.custom, .system]) func stopsAfterTheTrack(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(seamless)
        try await wait("starts") { player.position > 0.3 }
        if kind == .custom { #expect(player.levels?.contains { $0 > 0.3 } == true) }
        player.stopsAfterTrack = true
        player.seek(to: 9)
        try await wait("stops, with the next one ready") { player.state == .idle && player.current?.title == "B" }
        #expect(!player.stopsAfterTrack)
        player.resume()
        try await wait("carries on") { player.current?.title == "B" && player.position > 0.2 }
    }

    /// First and following songs both turn to their clip, and one with neither is skipped.
    @Test(arguments: EngineKind.allCases)
    func playsAClipWhenTheSongCannotBeFound(kind: EngineKind) async throws {
        func preview(_ title: String) -> PlaybackItem {
            func url(_ path: String) -> URL { URL(string: "\(server!)/api/\(path)&token=demo-session")! }
            func request(_ path: String) -> URLRequest {
                var request = URLRequest(url: URL(string: "\(server!)/api/\(path)")!)
                request.setValue("Bearer demo-session", forHTTPHeaderField: "Authorization")
                return request
            }
            let whole = "previews?artistName=X&trackName=\(title)", clip = "deezer/preview?artist=X&track=\(title)"
            return PlaybackItem(mediaKey: title, title: title, artist: "X", album: "", albumID: "", artworkPath: nil, duration: 241, sampleRate: nil, fileExtension: "audio",
                                fileRequest: request(whole), streamURL: url(whole), fallback: .init(request: request(clip), url: url(clip)), isPreview: true)
        }
        let player = makePlayer(kind)
        defer { player.stop() }
        var played = 0
        player.onPlayed = { _ in played += 1 }
        player.play([preview("One"), preview("Two"), preview("Nobody"), preview("Four")])
        try await wait("starts") { player.position > 0.3 && player.source != nil }
        #expect(player.current?.title == "One" && player.isClip && abs(player.duration - 30) < 0.5)
        player.seek(to: 29)
        try await wait("goes on to the next clip") { player.current?.title == "Two" && player.position > 0.3 && player.position < 5 && player.source != nil }
        #expect(player.isClip && player.errorMessage == nil)
        player.next()
        try await wait("skips the missing one") { player.current?.title == "Four" && player.position > 0.3 }
        #expect(player.errorMessage == "No preview found for Nobody" && played == 0)
        let (leaks, _) = try await URLSession.shared.data(from: URL(string: "\(server!)/api/mock/leaks?token=demo-session")!)
        #expect(String(decoding: leaks, as: UTF8.self) == "[]")
    }

    @Test(arguments: EngineKind.allCases)
    func movesOnByItselfThenStopsAtTheEnd(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(Array(seamless.prefix(2)))
        try await wait("starts") { player.position > 0.3 }
        player.seek(to: 11)
        try await wait("advances") { player.current?.title == "B" }
        try await wait("position restarts") { player.position > 0.3 && player.position < 3 }
        #expect(player.state == .playing)
        player.seek(to: 11)
        try await wait("ends") { player.state == .idle }
        #expect(player.current?.title == "B" && player.errorMessage == nil)
        player.resume()
        try await wait("plays again") { player.state == .playing && player.position > 0.2 }
    }

    /// The title and the time change together, never one before the other.
    @Test(arguments: [0.0, 4])
    func neverShowsTheNextSongsTime(crossfade: Double) async throws {
        let player = makePlayer(.custom)
        defer { player.stop() }
        player.settings.crossfade = crossfade
        player.play(seamless)
        try await wait("starts") { player.state == .playing }
        player.seek(to: 6)
        try await wait("gets there") { player.state == .playing && player.currentTime > 6.2 }
        let end = ContinuousClock.now + .seconds(8)
        while player.current?.title == "A", ContinuousClock.now < end {
            #expect(player.currentTime > 6 || player.current?.title != "A")
            try await Task.sleep(for: .milliseconds(3))
        }
        #expect(player.current?.title == "B" && player.currentTime < 5)
    }

    @Test(arguments: EngineKind.allCases)
    func changesSampleRateBetweenTracks(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(mixed)
        for (title, rate) in [("44", 44100.0), ("96", 96000), ("48", 48000)] {
            try await wait("reaches \(title)") { player.current?.title == title && player.position > 0.3 && player.position < 4 }
            try await wait("source is \(title)") { player.source?.sampleRate == rate }
            #expect(player.requestedRate == rate)
            player.seek(to: 7)
        }
        try await wait("ends") { player.state == .idle }
    }

    @Test(arguments: EngineKind.allCases)
    func pausesSeeksAndResumesInPlace(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(seamless, startingAt: 2)
        try await wait("starts") { player.position > 0.3 }
        player.pause()
        try await wait("pauses") { player.state == .paused }
        try await Task.sleep(for: .milliseconds(300))
        let held = player.position
        try await Task.sleep(for: .milliseconds(700))
        #expect(abs(player.position - held) < 0.05)
        player.seek(to: 30)
        try await Task.sleep(for: .milliseconds(700))
        #expect(player.state == .paused && abs(player.position - 30) < 0.1)
        player.resume()
        try await wait("resumes from the new place") { player.state == .playing && player.position > 30.3 && player.position < 33 }
    }

    @Test(arguments: EngineKind.allCases)
    func saysWhatIsBeingHeardAndAsksForMore(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        var listening: [String] = [], played: [String] = [], requests = 0
        player.onListening = { listening.append($0.title) }
        player.onPlayed = { played.append($0.title) }
        player.onRunningLow = {
            requests += 1
            if requests == 1 { player.append([seamless[1]]) }
        }
        player.play([seamless[0]])
        try await wait("starts") { player.position > 0.3 }
        #expect(listening == ["A"] && player.queue.items.count == 2)
        player.pause()
        try await wait("pauses") { player.state == .paused }
        player.resume()
        try await wait("says so again") { listening == ["A", "A"] }
        player.seek(to: 11)
        try await wait("plays what was added") { player.current?.title == "B" && listening.last == "B" }
        // Twelve seconds is too short to count, and neither was heard in full.
        #expect(played.isEmpty && requests == 2)
    }

    @Test func switchingEnginesKeepsTheMoment() async throws {
        let player = makePlayer(.custom)
        defer { player.stop() }
        player.play(seamless, startingAt: 2)
        try await wait("starts") { player.position > 0.3 }
        player.seek(to: 20)
        try await wait("seeks") { player.position > 20.2 }
        for kind in [EngineKind.system, .custom] {
            player.use(kind)
            try await wait("carries on with \(kind)") { player.state == .playing && player.position > 20.4 && player.position < 27 }
        }
        #expect(player.current?.title == "C")
    }

    @Test(arguments: EngineKind.allCases)
    func queueChangesTakeEffectAfterTheNextSongIsLinedUp(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(seamless)
        try await wait("starts") { player.position > 0.3 }
        // Close enough to the end that B is already part of the output.
        player.seek(to: 10.8)
        try await wait("near the end") { player.position > 11 }
        player.cycleRepeat()
        player.cycleRepeat()
        #expect(player.queue.repeatMode == .one)
        try await wait("repeats A") { player.position < 5 && player.position > 0.2 }
        #expect(player.current?.title == "A")
        player.cycleRepeat()
        player.next()
        try await wait("plays B") { player.current?.title == "B" && player.position > 0.3 }
    }

    @Test(arguments: EngineKind.allCases)
    func skipsAFileThatCannotBePlayed(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play([item("99/none", title: "Bad", seconds: 10), seamless[2]])
        try await wait("skips to C") { player.current?.title == "C" && player.state == .playing && player.position > 0.3 }
        #expect(player.errorMessage != nil)
    }

    /// It stayed for as long as nobody picked another song.
    @Test(arguments: EngineKind.allCases)
    func stopsSayingWhatItSkipped(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        let bad = item("99/none", title: "Bad", seconds: 10)
        player.play([bad, seamless[2]])
        try await wait("skips to C") { player.current?.title == "C" && player.position > 0.5 }
        // Jumping ahead isn't hearing it.
        player.seek(to: 30)
        try await wait("plays from there") { player.position > 35 }
        #expect(player.errorMessage != nil)
        try await wait("has played for a while") { player.position > 41 }
        #expect(player.errorMessage == nil && player.current?.title == "C")
        // Or as soon as the next song starts, after a short one.
        player.play([bad, mixed[0], seamless[2]])
        try await wait("skips to the short one") { player.current?.title == "44" && player.position > 0.3 && player.errorMessage != nil }
        player.seek(to: 6)
        try await wait("plays C") { player.current?.title == "C" && player.position > 0.3 }
        #expect(player.errorMessage == nil)
    }

    @Test func saysWhichSongItSkipped() {
        #expect(Player.describe(PlaybackError.unreadable, for: "Teardrop") == "“Teardrop” couldn’t be played.")
        #expect(Player.describe(URLError(.badURL), for: "Teardrop") == "“Teardrop” couldn’t be played.")
        #expect(Player.describe(PlaybackError.unreadable, for: " ") == "This file couldn’t be played.")
        #expect(Player.describe(PlaybackError.http(404), for: "Teardrop") == "Aurral couldn’t find “Teardrop”.")
        #expect(Player.describe(PlaybackError.http(403), for: "Teardrop") == "The server couldn’t send “Teardrop” (403).")
        #expect(Player.describe(PlaybackError.http(404), for: "") == "Aurral couldn’t find this track.")
        #expect(Player.describe(PlaybackError.http(403), for: "") == "The server couldn’t send this file (403).")
        let long = Player.describe(PlaybackError.unreadable, for: String(repeating: "Long title ", count: 10))
        #expect(long.hasSuffix("…” couldn’t be played.") && long.count <= 63)
    }

    @Test(arguments: EngineKind.allCases)
    func givesUpWhenNothingPlays(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play((0..<6).map { item("99/none\($0)", title: "\($0)", seconds: 10) })
        try await wait("stops") { player.state == .idle && player.errorMessage != nil }
        #expect(player.queue.index < 4)
    }

    @Test(arguments: EngineKind.allCases)
    func rapidSkippingLandsOnTheLastChoice(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(seamless)
        player.next()
        player.next()
        player.previous()
        player.next()
        try await wait("plays C") { player.current?.title == "C" && player.state == .playing && player.position > 0.5 }
        #expect(player.errorMessage == nil)
    }

    @Test(arguments: EngineKind.allCases)
    func seekingBeforeItLoadsKeepsTheNextSong(kind: EngineKind) async throws {
        let player = makePlayer(kind)
        defer { player.stop() }
        player.play(seamless)
        player.seek(to: 11)
        try await wait("advances") { player.current?.title == "B" && player.position > 0.3 }
    }
}
