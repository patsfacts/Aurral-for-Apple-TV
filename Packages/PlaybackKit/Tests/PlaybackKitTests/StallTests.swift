import AVFAudio
import Foundation
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// When the sound moves to other speakers, the engine can stop without saying so.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(1)), .fewAtOnce)
struct StallTests {
    enum Freeze: CaseIterable { case engine, song, both }

    private func item(_ path: String) -> PlaybackItem {
        let url = URL(string: "\(server!)/api/library/stream/\(path)?token=demo-session")!
        return PlaybackItem(mediaKey: path, title: path, artist: "", album: "", albumID: "", artworkPath: nil, duration: nil, sampleRate: nil, fileExtension: "flac", fileRequest: URLRequest(url: url), streamURL: url)
    }

    private func wait(for limit: Double, until condition: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(limit)
        while !condition() {
            guard ContinuousClock.now < end else { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    @Test(arguments: Freeze.allCases, [0.0, 4]) func carriesOnFromTheSamePlace(freeze: Freeze, crossfade: Double) async throws {
        let custom = CustomEngine(output: AudioOutput(), matchesSourceRate: { false })
        custom.isMuted = true
        defer { custom.stop() }
        var settings = AudioSettings(), problems = 0, advances = 0
        settings.crossfade = crossfade
        custom.apply(settings)
        custom.onEvent = { event in
            if case .failed = event { problems += 1 }
            if case .advanced = event { advances += 1 }
        }
        custom.play(item("1/1-2"), at: 5, paused: false)
        custom.setNext(item("5/5-0"))
        #expect(try await wait(for: 8) { custom.currentTime > 7 })
        if freeze != .song { custom.engine.pause() }
        if freeze != .engine { custom.node.stop() }
        #expect(try await wait(for: 8) { custom.currentTime > 8.5 }, "it stays frozen at \(custom.currentTime)")
        #expect(custom.currentTime < 10 && problems == 0 && advances == 0)
        // Really playing, not only counting.
        let from = custom.currentTime
        try await Task.sleep(for: .seconds(1.5))
        #expect(abs(custom.currentTime - from - 1.5) < 0.4 && custom.engine.isRunning && custom.node.isPlaying)
    }

    /// With nothing to play on it pauses, and Play works once there is.
    @Test func givesUpHonestly() async throws {
        let custom = CustomEngine(output: AudioOutput(), matchesSourceRate: { false })
        custom.isMuted = true
        defer { custom.stop() }
        var state = EngineState.idle
        custom.onEvent = { if case .state(let new) = $0 { state = new } }
        custom.play(item("1/1-2"), at: 5, paused: false)
        #expect(try await wait(for: 8) { custom.currentTime > 6 })
        let freezing = Task { while !Task.isCancelled { custom.engine.pause(); try? await Task.sleep(for: .milliseconds(5)) } }
        #expect(try await wait(for: 30) { state == .paused })
        freezing.cancel()
        #expect(custom.currentTime > 5.5 && custom.currentTime < 8)
        let place = custom.currentTime
        custom.resume()
        #expect(try await wait(for: 4) { state == .playing && custom.currentTime > place + 0.5 })
    }

    /// Some speakers take a while to begin. Starting over each time would never let them.
    @Test func waitsForSlowSpeakers() async throws {
        let custom = CustomEngine(output: AudioOutput(), matchesSourceRate: { false })
        custom.isMuted = true
        defer { custom.stop() }
        var states: [EngineState] = []
        custom.onEvent = { if case .state(let state) = $0 { states.append(state) } }
        custom.play(item("1/1-2"), at: 5, paused: false)
        #expect(try await wait(for: 8) { custom.currentTime > 6 })
        // Silent until it's been left alone for 4.5 seconds.
        custom.engine.pause()
        var began = ContinuousClock.now, restarts = 0
        #expect(try await wait(for: 25) {
            if custom.engine.isRunning {
                custom.engine.pause()
                began = .now
                restarts += 1
            }
            return ContinuousClock.now - began > .seconds(4.5)
        }, "it starts over before they can begin")
        try custom.engine.start()
        let place = custom.currentTime
        #expect(try await wait(for: 4) { custom.currentTime > place + 1 })
        #expect(restarts == 1 && place > 5.5 && place < 8 && states.last != .paused)
    }

    @Test func aPauseIsLeftAlone() async throws {
        let custom = CustomEngine(output: AudioOutput(), matchesSourceRate: { false })
        custom.isMuted = true
        defer { custom.stop() }
        var states: [EngineState] = []
        custom.onEvent = { if case .state(let state) = $0 { states.append(state) } }
        custom.play(item("1/1-2"), at: 5, paused: false)
        #expect(try await wait(for: 8) { custom.currentTime > 5.5 })
        custom.pause()
        let place = custom.currentTime
        try await Task.sleep(for: .seconds(4.5))
        #expect(custom.currentTime == place && states.last == .paused)
        custom.resume()
        #expect(try await wait(for: 3) { custom.currentTime > place + 0.5 })
    }
}
