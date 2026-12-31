import AVFAudio
import Foundation
import Testing
@testable import PlaybackKit

private let server = ProcessInfo.processInfo.environment["MOCK_SERVER"]

/// When headphones leave, there can be nothing to play on for a moment. That's not the song's fault.
@MainActor @Suite(.enabled(if: server != nil), .timeLimit(.minutes(5)), .fewAtOnce)
struct LostOutputTests {
    private let engine = FussyEngine()
    private let custom: CustomEngine
    private let log = Log()

    init() {
        custom = CustomEngine(output: AudioOutput(), matchesSourceRate: { false }, engine: engine)
        custom.isMuted = true
        custom.onEvent = { [log] event in
            switch event {
            case .state(let state): log.state = state
            case .failed, .advanced, .finished: log.surprises += 1
            }
        }
    }

    private func wait(for limit: Double, until condition: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(limit)
        while !condition() {
            guard ContinuousClock.now < end else { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// Plays a song of a minute, with another after it. `over` is how long it takes to arrive.
    private func begin(over: Double) async throws {
        let album = try await Door(over: over).album()
        custom.play(album[2], at: 0, paused: false)
        custom.setNext(album[3])
        #expect(try await wait(for: 15) { custom.currentTime > 2 })
    }

    /// What the system does when the output goes.
    private func loseOutput() {
        engine.hasOutput = false
        engine.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
    }

    @Test(arguments: [0.0, 30], [0.0, 8]) func carriesOnWhenItsBack(over: Double, crossfade: Double) async throws {
        defer { custom.stop() }
        var settings = AudioSettings()
        settings.crossfade = crossfade
        custom.apply(settings)
        try await begin(over: over)
        loseOutput()
        #expect(try await wait(for: 5) { engine.refusals > 1 })
        let place = custom.currentTime
        #expect(place > 1.5 && place < 4 && log.state == .loading)
        engine.hasOutput = true
        #expect(try await wait(for: 8) { log.state == .playing && custom.currentTime > place + 1 }, "it's \(log.state) at \(custom.currentTime)")
        #expect(custom.currentTime < place + 2 && log.surprises == 0)
    }

    /// With nothing to play on it pauses, and Play works once there is.
    @Test func pausesWhenItStaysAway() async throws {
        defer { custom.stop() }
        try await begin(over: 0)
        loseOutput()
        #expect(try await wait(for: 30) { log.state == .paused })
        let place = custom.currentTime
        #expect(place > 1.5 && place < 4)
        engine.hasOutput = true
        custom.resume()
        #expect(try await wait(for: 5) { log.state == .playing && custom.currentTime > place + 0.5 })
        #expect(log.surprises == 0)
    }

    /// Play before there's anything to play on.
    @Test func resumesOnceThereIsOne() async throws {
        defer { custom.stop() }
        try await begin(over: 0)
        custom.pause()
        let place = custom.currentTime
        engine.hasOutput = false
        custom.resume()
        #expect(try await wait(for: 5) { engine.refusals > 1 })
        #expect(custom.currentTime == place)
        engine.hasOutput = true
        #expect(try await wait(for: 5) { log.state == .playing && custom.currentTime > place + 0.5 })
        #expect(log.surprises == 0)
    }

    /// Losing it while paused, or pausing while it's gone, doesn't start the music when it's back.
    @Test(arguments: [true, false]) func staysPaused(pausesFirst: Bool) async throws {
        defer { custom.stop() }
        try await begin(over: 0)
        if pausesFirst { custom.pause() }
        loseOutput()
        if pausesFirst { custom.seek(to: 10) } else {
            #expect(try await wait(for: 5) { engine.refusals > 0 })
            custom.pause()
        }
        let place = custom.currentTime
        try await Task.sleep(for: .seconds(1))
        engine.hasOutput = true
        try await Task.sleep(for: .seconds(1))
        #expect(log.state == .paused && custom.currentTime == place)
        custom.resume()
        #expect(try await wait(for: 5) { log.state == .playing && custom.currentTime > place + 0.5 })
        #expect(log.surprises == 0)
    }
}

@MainActor private final class Log {
    var state = EngineState.idle, surprises = 0
}

/// Won't start without an output, like the real one.
private final class FussyEngine: AVAudioEngine, @unchecked Sendable {
    var hasOutput = true
    private(set) var refusals = 0

    override func start() throws {
        guard hasOutput else {
            refusals += 1
            throw NSError(domain: "com.apple.coreaudio.avfaudio", code: -10851)
        }
        try super.start()
    }
}
