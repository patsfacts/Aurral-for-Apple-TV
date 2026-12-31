import AVFAudio
import Foundation
import Synchronization
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// Playing a song while it's still being downloaded.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(2)), .fewAtOnce)
struct StreamingTests {
    private func makePlayer() -> Player {
        let player = Player(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        player.isMuted = true
        player.use(.custom)
        player.retryDelays = [0.3, 0.5]
        return player
    }

    private func wait(_ what: Comment, for limit: Double = 8, until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(limit)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("\(what)", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Whether it plays on for this long without a break.
    private func playsOn(_ player: Player, for seconds: Double) async throws -> Bool {
        let from = player.position, end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            guard player.state == .playing, player.errorMessage == nil else { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return abs(player.position - from - seconds) < 0.5
    }

    @Test func startsLongBeforeTheFileIsHere() async throws {
        let door = try await Door(over: 30), player = makePlayer()
        defer { player.stop() }
        player.play([door.album()[2]])
        try await wait("starts", for: 8) { player.state == .playing && player.position > 0.3 }
        #expect(player.source?.codec == "FLAC" && abs((player.source?.seconds ?? 0) - 60) < 0.1)
        #expect(try await playsOn(player, for: 6))
    }

    @Test func aShortOutageGoesUnnoticed() async throws {
        let door = try await Door(over: 15), player = makePlayer()
        defer { player.stop() }
        player.play([door.album()[2]])
        try await wait("gets ahead") { player.state == .playing && player.position > 2 }
        try await door.become("gone")
        #expect(try await playsOn(player, for: 1.5))
        try await door.become("ok", over: 15)
        // Past everything that was here when it broke off.
        #expect(try await playsOn(player, for: 14))
    }

    @Test func aLongOutageKeepsThePlace() async throws {
        let door = try await Door(over: 30), player = makePlayer()
        defer { player.stop() }
        player.isServerUp = { false }
        player.play([door.album()[2]])
        try await wait("gets going") { player.state == .playing && player.position > 2 }
        try await door.become("gone")
        try await wait("runs out", for: 20) { player.isReconnecting }
        let place = player.position
        #expect(place > 3 && place < 20)
        try await door.become("ok", over: 30)
        try await wait("carries on") { player.state == .playing && player.errorMessage == nil && player.position > place + 0.3 }
        #expect(player.position < place + 2.5)
        #expect(try await playsOn(player, for: 3))
    }

    /// Too slow to keep up, so it waits until it can play to the end.
    @Test func aSlowConnectionDoesntStopHalfway() async throws {
        let door = try await Door(over: 18), player = makePlayer()
        defer { player.stop() }
        player.play([door.album()[0]])
        // More than half of a file this small has to be here first, which takes 13 seconds. All of it takes at least 18.
        try await wait("starts before it's all here", for: 17) { player.state == .playing && player.position > 0.1 }
        #expect(try await playsOn(player, for: 10.5))
    }

    @Test func seeksPastWhatIsHere() async throws {
        let door = try await Door(over: 12), player = makePlayer()
        defer { player.stop() }
        player.play([door.album()[2]])
        try await wait("starts") { player.state == .playing && player.position > 0.5 }
        player.seek(to: 40)
        try await wait("gets there", for: 14) { player.state == .playing && player.position > 40.3 }
        #expect(player.position < 42)
        player.seek(to: 5)
        try await wait("and back") { player.state == .playing && player.position > 5.3 && player.position < 7 }
        player.pause()
        player.seek(to: 20)
        try await Task.sleep(for: .seconds(1))
        #expect(player.state == .paused && abs(player.position - 20) < 0.1)
        player.resume()
        try await wait("carries on from there") { player.state == .playing && player.position > 20.3 && player.position < 22 }
    }

    @Test(arguments: [0.0, 3]) func runsIntoTheNextSong(crossfade: Double) async throws {
        let door = try await Door(over: 5), player = makePlayer()
        defer { player.stop() }
        player.settings.crossfade = crossfade
        player.play(Array(door.album()[0...2]))
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        var stopped = false
        try await wait("reaches B", for: 16) {
            if player.state != .playing || player.errorMessage != nil { stopped = true }
            return player.current?.title == "B" && player.position > 1
        }
        #expect(!stopped)
    }

    /// The first song is still being decoded when the next fades in over its end, so
    /// its file has to stay until then. With a long fade it was thrown away too soon.
    @Test(arguments: [(over: 10.0, crossfade: 4.0), (10, 8), (0, 8)]) func fadesOutASongThatStartedWhileDownloading(over: Double, crossfade: Double) async throws {
        let door = try await Door(over: over), player = makePlayer()
        defer { player.stop() }
        player.settings.crossfade = crossfade
        player.play(Array(door.album()[2...3]))
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        player.seek(to: 34)
        try await wait("fades into D", for: 32) { player.current?.title == "D" }
        try await wait("gets past the fade", for: 15) { player.current?.title != "D" || player.errorMessage != nil || player.position > crossfade + 3 }
        #expect(player.current?.title == "D" && player.errorMessage == nil && player.state == .playing)
    }

    /// Skipping on before the next song is here doesn't wait for all of it either.
    @Test func skipsToASongThatIsOnItsWay() async throws {
        let door = try await Door(over: 9), player = makePlayer()
        defer { player.stop() }
        let album = door.album()
        player.play([album[2], album[0], album[3]])
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        player.next()
        player.next()
        try await wait("plays D", for: 6) { player.current?.title == "D" && player.state == .playing && player.position > 0.3 }
    }

    /// A server that always breaks off halfway gets asked for the rest.
    @Test func picksUpAFileThatBreaksOff() async throws {
        // Bit by bit: what arrives in the same instant as the break is thrown away before the app sees it.
        let door = try await Door("cut", over: 6), player = makePlayer()
        defer { player.stop() }
        player.isServerUp = { true }
        player.play([door.album()[2]])
        try await wait("starts") { player.state == .playing && player.position > 0.3 }
        #expect(try await playsOn(player, for: 20))
    }
}

/// The samples, compared with those from the whole file.
@Suite(.serialized) struct StreamingFileTests {
    enum Kind: String, CaseIterable { case flac, aac, alac, wav }

    private func write(_ kind: Kind, channels: AVAudioChannelCount = 2) throws -> URL {
        let rate = kind == .aac ? 44100.0 : 96000, url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).\(kind == .aac || kind == .alac ? "m4a" : kind.rawValue)")
        var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
        switch kind {
        case .flac: settings[AVFormatIDKey] = kAudioFormatFLAC; settings[AVEncoderBitDepthHintKey] = 24
        case .alac: settings[AVFormatIDKey] = kAudioFormatAppleLossless; settings[AVEncoderBitDepthHintKey] = 24
        case .aac: settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
        case .wav: settings[AVFormatIDKey] = kAudioFormatLinearPCM; settings[AVLinearPCMBitDepthKey] = 24
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!, count = Int(rate) / 10
        let file = try AVAudioFile(forWriting: url, settings: settings)
        // Noise, so it stays big and no two places are the same.
        for _ in 0..<60 {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            for channel in 0..<Int(channels) { for frame in 0..<count { buffer.floatChannelData![channel][frame] = .random(in: -0.3...0.3) } }
            try file.write(from: buffer)
        }
        return url
    }

    private func difference(_ url: URL, from start: Double, takesRanges: Bool, breaksOff: Bool = false) async throws -> (matches: Bool, count: Int, wasEarly: Bool) {
        let session = Shelf.session(try Data(contentsOf: url), takesRanges: takesRanges, breaksOff: breaksOff)
        let store = TrackFileStore(session: session), address = URL(string: "https://shelf.test/song")!
        let item = PlaybackItem(mediaKey: "x", title: "", artist: "", album: "", albumID: "", artworkPath: nil, duration: nil, sampleRate: nil, fileExtension: url.pathExtension, fileRequest: URLRequest(url: address), streamURL: address)
        let download = try await store.open(item)
        let rest = Task { while !download.isFinished { do { try await download.wait { $0.isFinished } } catch { download.start() } } }
        let file = StreamingFile(download, at: start)
        try await file.open()
        let wasEarly = !download.isFinished
        let whole = try AVAudioFile(forReading: url)
        #expect(file.processingFormat == whole.processingFormat && file.length == whole.length && file.info == whole.info)
        var ours: [[Float]] = [], theirs: [[Float]] = []
        for (source, isOurs) in [(file as any AudioSource, true), (whole, false)] {
            let channels = Int(source.processingFormat.channelCount)
            var all = [[Float]](repeating: [], count: channels)
            source.begin(at: AVAudioFramePosition(start * source.processingFormat.sampleRate))
            reading: while true {
                switch try source.next(5000) {
                case .audio(let buffer): for channel in 0..<channels { all[channel] += UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength)) }
                case .later: try await Task.sleep(for: .milliseconds(5))
                case .end: break reading
                }
            }
            if isOurs { ours = all } else { theirs = all }
        }
        rest.cancel()
        withExtendedLifetime(store) {}
        return (ours == theirs, ours[0].count, wasEarly)
    }

    @Test(arguments: Kind.allCases, [0, 2.7]) func givesTheSameSamples(kind: Kind, start: Double) async throws {
        let url = try write(kind)
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try await difference(url, from: start, takesRanges: true)
        #expect(result.matches && result.count > 100_000)
        // The AAC one is so small that it arrives in one go.
        #expect(result.wasEarly || kind == .aac, "had to wait for the whole file")
    }

    /// Without ranges, some formats have to be here in full before they open.
    @Test(arguments: Kind.allCases) func worksWithoutRanges(kind: Kind) async throws {
        let url = try write(kind, channels: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try await difference(url, from: 0, takesRanges: false).matches)
    }

    /// The connection breaks a few times, and the server may or may not send only the rest.
    @Test(arguments: [true, false]) func joinsThePiecesUp(takesRanges: Bool) async throws {
        let url = try write(.flac)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try await difference(url, from: 0, takesRanges: takesRanges, breaksOff: true).matches)
    }
}

/// Hands out one file, a bit at a time.
private final class Shelf: URLProtocol, @unchecked Sendable {
    private struct Contents { var data = Data(), takesRanges = true, breaks = 0 }
    private static let contents = Mutex(Contents())
    private var isStopped = false

    static func session(_ data: Data, takesRanges: Bool, breaksOff: Bool) -> URLSession {
        contents.withLock { $0 = Contents(data: data, takesRanges: takesRanges, breaks: breaksOff ? 3 : 0) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Shelf.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { isStopped = true }

    override func startLoading() {
        let found = Self.contents.withLock { $0 }, whole = found.data
        var first = 0, last = whole.count - 1, headers = ["ETag": "\"1\""]
        let range = found.takesRanges ? request.value(forHTTPHeaderField: "Range") : nil
        if let parts = range?.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false) {
            first = Int(parts[0])!
            last = Int(parts[1]) ?? last
            headers["Content-Range"] = "bytes \(first)-\(last)/\(whole.count)"
        }
        headers["Content-Length"] = "\(last - first + 1)"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: range == nil ? 200 : 206, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        let data = whole[first...last], isPiece = data.count <= 1 << 19
        Thread.detachNewThread { [self] in
            var sent = 0
            let step = 100_000, breakAt = found.breaks > 0 && !isPiece ? data.count / 3 : .max
            while sent < data.count, !isStopped {
                if sent >= breakAt {
                    Self.contents.withLock { $0.breaks -= 1 }
                    client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                    return
                }
                client?.urlProtocol(self, didLoad: data.dropFirst(sent).prefix(step))
                sent += step
                usleep(isPiece ? 100 : 20000)
            }
            if !isStopped { client?.urlProtocolDidFinishLoading(self) }
        }
    }
}
