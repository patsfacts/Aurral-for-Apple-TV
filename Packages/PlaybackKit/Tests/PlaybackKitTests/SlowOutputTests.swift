import AVFAudio
import Foundation
import Synchronization
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// AirPlay speakers are heard about two seconds after the sound is sent.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(2)), .fewAtOnce)
struct SlowOutputTests {
    private func item(_ path: String) -> PlaybackItem {
        let url = URL(string: "\(server!)/api/library/stream/\(path)?token=demo-session")!
        return PlaybackItem(mediaKey: path, title: path, artist: "", album: "", albumID: "", artworkPath: nil, duration: nil, sampleRate: nil, fileExtension: "flac", fileRequest: URLRequest(url: url), streamURL: url)
    }

    @Test(arguments: [0.0, 2, 4]) func playsWithoutGaps(delay: Double) async throws {
        let custom = CustomEngine(output: AudioOutput(), matchesSourceRate: { false }, node: LateNode(delay))
        custom.isMuted = true
        defer { custom.stop() }
        let gaps = Gaps()
        custom.play(item("1/1-2"), at: 5, paused: false)
        while custom.currentTime < 6 { try await Task.sleep(for: .milliseconds(20)) }
        custom.node.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in gaps.look(at: buffer) }
        try await Task.sleep(for: .seconds(10))
        custom.node.removeTap(onBus: 0)
        #expect(gaps.seen > 400_000, "it only saw \(gaps.seen) samples")
        #expect(gaps.count == 0, "\(gaps.count) gaps, \(gaps.silent) silent samples")
    }

    /// The end is only over once it's been heard, or the last seconds would be cut off.
    @Test func hearsTheSongOut() async throws {
        let custom = CustomEngine(output: AudioOutput(), matchesSourceRate: { false }, node: LateNode(2))
        custom.isMuted = true
        defer { custom.stop() }
        var began: ContinuousClock.Instant?, ended: ContinuousClock.Instant?
        custom.onEvent = { event in
            if case .state(.playing) = event { began = began ?? .now }
            if case .finished = event { ended = .now }
        }
        custom.play(item("1/1-0"), at: 9, paused: false)
        while ended == nil { try await Task.sleep(for: .milliseconds(20)) }
        let took = (ended! - began!) / .seconds(1)
        #expect(took > 4.8 && took < 6, "it took \(took) seconds")
    }
}

/// Says that something has been heard later than it really was.
private final class LateNode: AVAudioPlayerNode, @unchecked Sendable {
    private let delay: Double

    init(_ delay: Double) {
        self.delay = delay
        super.init()
    }

    override func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completionCallbackType type: AVAudioPlayerNodeCompletionCallbackType, completionHandler: AVAudioPlayerNodeCompletionHandler? = nil) {
        super.scheduleBuffer(buffer, completionCallbackType: type) { [delay] kind in
            guard type == .dataPlayedBack, delay > 0 else { completionHandler?(kind); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { completionHandler?(kind) }
        }
    }
}

/// Counts silences. The songs themselves have none.
private final class Gaps: Sendable {
    private let state = Mutex((seen: 0, count: 0, silent: 0, run: 0))
    var seen: Int { state.withLock { $0.seen } }
    var count: Int { state.withLock { $0.count } }
    var silent: Int { state.withLock { $0.silent } }

    func look(at buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        state.withLock { state in
            for index in 0..<Int(buffer.frameLength) {
                state.seen += 1
                state.run = samples[index] == 0 ? state.run + 1 : 0
                if state.run == 100 { state.count += 1 }
                if state.run >= 100 { state.silent += 1 }
            }
        }
    }
}
