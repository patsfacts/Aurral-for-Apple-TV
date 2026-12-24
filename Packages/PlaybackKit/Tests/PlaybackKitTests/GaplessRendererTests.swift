import AVFAudio
import Testing
@testable import PlaybackKit

private func tone(_ rate: Double, frames: Int, offset: Int = 0, channels: AVAudioChannelCount = 2, hz: Double = 440) throws -> AVAudioFile {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    for channel in 0..<Int(channels) {
        for frame in 0..<frames {
            let phase = 2 * Double.pi * hz * Double(frame + offset) / rate
            buffer.floatChannelData![channel][frame] = Float(0.5 * sin(phase + Double(channel)))
        }
    }
    do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
    return try AVAudioFile(forReading: url)
}

private func drain(_ renderer: GaplessRenderer, frames: AVAudioFrameCount = 4096) throws -> [[Float]] {
    var output: [[Float]] = [[], []]
    while case .audio(let buffer) = try renderer.render(frames: frames) {
        for channel in 0..<2 {
            output[channel] += UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength))
        }
    }
    return output
}

private func difference(_ a: [Float], _ b: [Float]) -> Float {
    zip(a, b).map { abs($0 - $1) }.max() ?? 0
}

@Suite struct GaplessRendererTests {
    @Test func matchingRatePassesSamplesThroughUntouched() throws {
        let renderer = GaplessRenderer(sampleRate: 96000)
        let file = try tone(96000, frames: 50_000)
        renderer.append(file)
        let output = try drain(renderer)

        let original = try AVAudioFile(forReading: file.url)
        let expected = AVAudioPCMBuffer(pcmFormat: original.processingFormat, frameCapacity: 50_000)!
        try original.read(into: expected)
        for channel in 0..<2 {
            #expect(output[channel] == Array(UnsafeBufferPointer(start: expected.floatChannelData![channel], count: 50_000)))
        }
    }

    /// Two halves of one recording must come out the same as the whole.
    @Test(arguments: [44100.0, 48000.0])
    func joinedFilesMatchTheUncutRecording(rate: Double) throws {
        let whole = GaplessRenderer(sampleRate: 48000)
        whole.append(try tone(rate, frames: 60_000))
        let joined = GaplessRenderer(sampleRate: 48000)
        joined.append(try tone(rate, frames: 25_123))
        joined.append(try tone(rate, frames: 60_000 - 25_123, offset: 25_123))

        let expected = try drain(whole), actual = try drain(joined)
        #expect(actual[0].count == expected[0].count)
        #expect(difference(actual[0], expected[0]) < 1e-5)
        #expect(joined.markers.count == 2)
        #expect(joined.markers[1].outputFrame == AVAudioFramePosition((25_123 * 48000 / rate).rounded()))
    }

    @Test func aFileThatArrivesLateStillJoinsWithoutAGap() throws {
        let renderer = GaplessRenderer(sampleRate: 48000)
        renderer.expectsMore = true
        renderer.append(try tone(44100, frames: 20_000))
        var output = try drain(renderer)
        guard case .waiting = try renderer.render(frames: 4096) else { Issue.record("should wait"); return }
        renderer.append(try tone(44100, frames: 20_000, offset: 20_000))
        renderer.expectsMore = false
        output[0] += try drain(renderer)[0]

        let whole = GaplessRenderer(sampleRate: 48000)
        whole.append(try tone(44100, frames: 40_000))
        let expected = try drain(whole)
        #expect(output[0].count == expected[0].count)
        #expect(difference(output[0], expected[0]) < 1e-5)
    }

    @Test func changingRateKeepsTheFullLengthOfBothFiles() throws {
        let renderer = GaplessRenderer(sampleRate: 48000)
        renderer.append(try tone(44100, frames: 44_100))
        renderer.append(try tone(96000, frames: 96_000))
        let output = try drain(renderer)
        #expect(abs(output[0].count - 96_000) <= 4)
        #expect(renderer.markers.map(\.source.sampleRate) == [44100, 96000])
        #expect(abs(renderer.markers[1].outputFrame - 48_000) <= 2)
    }

    @Test func monoPlaysFromBothSpeakers() throws {
        let renderer = GaplessRenderer(sampleRate: 48000)
        renderer.append(try tone(48000, frames: 10_000, channels: 1))
        let output = try drain(renderer)
        #expect(output[0] == output[1])
        #expect(output[0].contains { abs($0) > 0.4 })
    }

    @Test func startsPartWayIn() throws {
        let renderer = GaplessRenderer(sampleRate: 48000)
        renderer.append(try tone(48000, frames: 48_000), at: 0.25)
        #expect(try drain(renderer)[0].count == 36_000)
        #expect(renderer.markers.first?.trackTime == 0.25)
    }

    @Test func onlyUnstartedFilesCanBeRemoved() throws {
        let renderer = GaplessRenderer(sampleRate: 48000)
        renderer.append(try tone(48000, frames: 48_000))
        _ = try renderer.render(frames: 100)
        #expect(!renderer.removePending())
        renderer.append(try tone(48000, frames: 100))
        #expect(renderer.removePending())
        #expect(renderer.markers.count == 1)
    }
}
