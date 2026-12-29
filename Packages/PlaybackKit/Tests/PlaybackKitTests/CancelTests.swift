import Foundation
import Synchronization
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// Giving up on a song at the very moment more of it arrives, as when skipping
/// quickly. That once froze the app for good, about one time in five.
@MainActor @Suite(.timeLimit(.minutes(1)), .fewAtOnce)
struct CancelTests {
    /// Does it over and over from several threads, and says whether they all came back.
    private func survives(_ rounds: Int, pause: ClosedRange<UInt32>, _ wait: @escaping @Sendable () async -> Void) async throws -> Bool {
        let left = Counter(4)
        for _ in 0..<4 {
            Task.detached {
                for _ in 0..<rounds {
                    let waiting = Task.detached { await wait() }
                    usleep(.random(in: pause))
                    waiting.cancel()
                    await waiting.value
                }
                left.value.subtract(1, ordering: .relaxed)
            }
        }
        // Without asking the download, which would freeze here too.
        let end = ContinuousClock.now + .seconds(25)
        while left.value.load(ordering: .relaxed) > 0 {
            guard ContinuousClock.now < end else { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    @Test func whileMoreArrives() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Drip.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let request = URLRequest(url: URL(string: "http://drip.test/song.flac")!)
        let item = PlaybackItem(mediaKey: "drip", title: "", artist: "", album: "", albumID: "", artworkPath: nil, duration: nil, sampleRate: nil, fileExtension: "flac", fileRequest: request, streamURL: request.url!)
        let download = SongDownload(item, folder: .temporaryDirectory.appending(path: UUID().uuidString), session: session)
        download.start()
        let isAlive = try await survives(3000, pause: 0...200) {
            // Ready as soon as anything new is here.
            let first = Counter(-1)
            try? await download.wait { progress in
                if first.value.load(ordering: .relaxed) < 0 { first.value.store(progress.received, ordering: .relaxed) }
                return progress.received > first.value.load(ordering: .relaxed)
            }
        }
        #expect(isAlive, "it froze")
        // This would freeze as well.
        if isAlive { download.drop() }
    }

    @Test(.enabled(if: server != nil)) func whileTheDecoderOpensIt() async throws {
        let request = URLRequest(url: URL(string: "\(server!)/api/library/stream/1/1-0?token=demo-session")!)
        let item = PlaybackItem(mediaKey: "1/1-0", title: "", artist: "", album: "", albumID: "", artworkPath: nil, duration: nil, sampleRate: nil, fileExtension: "flac", fileRequest: request, streamURL: request.url!)
        let download = SongDownload(item, folder: .temporaryDirectory.appending(path: UUID().uuidString), session: .shared)
        download.start()
        try await download.wait { $0.isFinished }
        #expect(try await survives(800, pause: 0...3000) {
            let file = StreamingFile(download, at: 0)
            try? await file.open()
            try? await file.fill(2)
            file.cancel()
        }, "it froze")
    }
}

private final class Counter: Sendable {
    let value: Atomic<Int>
    init(_ value: Int) { self.value = Atomic(value) }
}

/// A server that sends a file in very many small pieces.
private final class Drip: URLProtocol, @unchecked Sendable {
    private let isStopped = Atomic(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Thread.detachNewThread { [self] in
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "\(1 << 30)"])!, cacheStoragePolicy: .notAllowed)
            while !isStopped.load(ordering: .relaxed) {
                client?.urlProtocol(self, didLoad: Data(count: 64))
                usleep(50)
            }
        }
    }

    override func stopLoading() { isStopped.store(true, ordering: .relaxed) }
}
