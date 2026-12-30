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

private func drain(_ renderer: any Renderer, frames: AVAudioFrameCount = 4096) throws -> [[Float]] {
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

/// A steady level, so a fade is easy to read.
private func level(_ value: Float, frames: Int, rate: Double = 48000) throws -> AVAudioFile {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    for channel in 0..<2 { for frame in 0..<frames { buffer.floatChannelData![channel][frame] = value } }
    do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }
    return try AVAudioFile(forReading: url)
}

@Suite struct CrossfadeRendererTests {
    @Test func overlapsWithEqualPower() throws {
        let renderer = CrossfadeRenderer(sampleRate: 48000)
        renderer.append(try level(0.5, frames: 96_000), at: 0, gain: 1, overlap: 0)
        renderer.append(try level(0.25, frames: 96_000), at: 0, gain: 1, overlap: 0.5)
        let output = try drain(renderer)[0]
        #expect(output.count == 96_000 * 2 - 24_000)
        #expect(output[..<72_000].allSatisfy { $0 == 0.5 })
        let middle = output[72_000 + 12_000], half = Float(0.5).squareRoot()
        #expect(abs(middle - (0.5 + 0.25) * half) < 1e-3)
        #expect(output[96_000...].allSatisfy { $0 == 0.25 })
        #expect(renderer.markers.map(\.outputFrame) == [0, 72_000])
    }

    /// Tracks of one album keep their exact joins, even with crossfade on.
    @Test func leavesAlbumsGapless() throws {
        let plain = GaplessRenderer(sampleRate: 48000), fading = CrossfadeRenderer(sampleRate: 48000)
        for renderer in [plain, fading] as [any Renderer] {
            renderer.append(try tone(44100, frames: 25_123), at: 0, gain: 1, overlap: 0)
            renderer.append(try tone(44100, frames: 34_877, offset: 25_123), at: 0, gain: 1, overlap: 0)
        }
        #expect(try drain(plain) == drain(fading))
    }

    @Test func shortensTheFadeWhenTheNextTrackIsLateOrShort() throws {
        let renderer = CrossfadeRenderer(sampleRate: 48000)
        renderer.append(try level(0.5, frames: 48_000), at: 0, gain: 1, overlap: 0)
        renderer.expectsMore = true
        var played = 0
        while played < 40_960, case .audio(let buffer) = try renderer.render(frames: 4096) { played += Int(buffer.frameLength) }
        // 0.3 s would have started at 33,600, which has gone by.
        renderer.append(try level(0.5, frames: 48_000), at: 0, gain: 1, overlap: 0.3)
        renderer.expectsMore = false
        #expect(renderer.markers.count >= 1)
        let rest = try drain(renderer)[0]
        #expect(rest.count == 48_000 && renderer.markers[1].outputFrame == 40_960)
        #expect(rest.allSatisfy { $0 >= 0.49 && $0 < 0.72 })
    }

    @Test func forgetsATrackThatHasNotStarted() throws {
        let renderer = CrossfadeRenderer(sampleRate: 48000)
        renderer.append(try level(0.5, frames: 48_000), at: 0, gain: 1, overlap: 0)
        renderer.append(try level(0.1, frames: 48_000), at: 0, gain: 1, overlap: 0.2)
        #expect(renderer.removePending())
        #expect(try drain(renderer)[0] == Array(repeating: 0.5, count: 48_000))
    }

    /// The next song of the album was lined up, but another one comes first after all.
    @Test(arguments: [0.0, 0.2]) func fadesIntoAnotherChoiceInTime(overlap: Double) throws {
        let renderer = CrossfadeRenderer(sampleRate: 48000)
        renderer.append(try level(0.5, frames: 48_000), at: 0, gain: 1, overlap: 0)
        _ = try renderer.render(frames: 4096)
        for _ in 0..<2 {
            renderer.append(try level(0.1, frames: 96_000, rate: 44100), at: 0.5, gain: 1, overlap: 0)
            #expect(renderer.removePending())
        }
        renderer.append(try level(0.5, frames: 48_000), at: 0, gain: 1, overlap: overlap)
        let fade = Int(overlap * 48000), rest = try drain(renderer)[0]
        #expect(rest.count == 96_000 - 4096 - fade && renderer.markers.map(\.outputFrame) == [0, 48_000 - AVAudioFramePosition(fade)])
        #expect(rest.allSatisfy { $0 >= 0.49 && $0 < 0.72 })
    }

    @Test func levelsDownButNeverUp() throws {
        var settings = AudioSettings()
        #expect(settings.gain(forLoudness: -8) == 1)
        settings.levelsVolume = true
        #expect(settings.gain(forLoudness: -20) == 1 && settings.gain(forLoudness: nil) == 1)
        let gain = settings.gain(forLoudness: -8)
        #expect(abs(gain - 0.501) < 0.001)
        let renderer = GaplessRenderer(sampleRate: 48000)
        renderer.append(try level(0.5, frames: 1000), gain: gain)
        renderer.append(try level(0.5, frames: 1000), gain: 1)
        let output = try drain(renderer)[0]
        #expect(abs(output[500] - 0.5 * gain) < 1e-6 && output[1500] == 0.5)
    }

    @Test func boostingLeavesRoom() {
        #expect(Equalizer([6, 20, -30]).gains.prefix(3) == [6, 12, -12] && Equalizer([6]).headroom == -6 && Equalizer.flat.headroom == 0)
        #expect(Equalizer.presets[1].equalizer.presetName == "Bass boost" && Equalizer([1]).presetName == nil)
    }
}

@Suite struct SpectrumTests {
    @Test func findsATone() {
        let rate = 48000.0
        for (hz, loud) in [(100.0, Float(1)), (1000, 1), (8000, 0.1)] {
            let samples = (0..<Spectrum.sampleCount).map { loud * Float(sin(2 * .pi * hz * Double($0) / rate)) }
            let levels = Spectrum().levels(samples, sampleRate: rate)
            let expected = Int(log(hz / 40) / log(14000.0 / 40) * Double(Spectrum.bandCount))
            let peak = levels.indices.max { levels[$0] < levels[$1] }!
            #expect(levels.count == Spectrum.bandCount && abs(peak - expected) <= 1 && levels[peak] > 0.6)
        }
        #expect(Spectrum().levels(Array(repeating: 0, count: Spectrum.sampleCount), sampleRate: rate).allSatisfy { $0 == 0 })
    }

    @Test func remembersWhatWasSent() {
        var history = SampleHistory(seconds: 1, sampleRate: 100)
        let ramp = (0..<250).map(Float.init)
        ramp.withUnsafeBufferPointer { samples in
            for start in stride(from: 0, to: 250, by: 50) { history.append(samples.baseAddress! + start, samples.baseAddress! + start, count: 50) }
        }
        #expect(history.read(before: 200, count: 3) == [197, 198, 199])
        #expect(history.read(before: 251, count: 3) == nil && history.read(before: 152, count: 10) == nil && history.read(before: 2, count: 3) == nil)
    }
}

@Suite struct VocalReducerTests {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!

    private func run(_ sound: (Int) -> (Float, Float), frames: Int = 60_000) -> [[Float]] {
        let reducer = VocalReducer(format: format)
        var output: [[Float]] = [[], []]
        func add(_ buffer: AVAudioPCMBuffer?) {
            guard let buffer else { return }
            for side in 0..<2 { output[side] += UnsafeBufferPointer(start: buffer.floatChannelData![side], count: Int(buffer.frameLength)) }
        }
        for start in stride(from: 0, to: frames, by: 7000) {
            let count = min(7000, frames - start), buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 7000)!
            buffer.frameLength = AVAudioFrameCount(count)
            for frame in 0..<count { (buffer.floatChannelData![0][frame], buffer.floatChannelData![1][frame]) = sound(start + frame) }
            add(reducer.process(buffer))
        }
        add(reducer.finish())
        return output
    }

    private func tone(_ hz: Double, _ frame: Int) -> Float { 0.4 * Float(sin(2 * .pi * hz * Double(frame) / 48000)) }
    /// How much of one tone is in there.
    private func amount(of hz: Double, in samples: [Float]) -> Double {
        let part = samples[10_000..<50_000]
        let (a, b) = part.enumerated().reduce((0.0, 0.0)) { total, next in
            let turn = 2 * .pi * hz * Double(next.offset) / 48000
            return (total.0 + Double(next.element) * cos(turn), total.1 + Double(next.element) * sin(turn))
        }
        return (a * a + b * b).squareRoot() * 2 / Double(part.count)
    }

    @Test func takesOutTheMiddleAndKeepsTheRest() {
        // A singer in the middle, a guitar on the left, and a bass in the middle.
        let output = run { frame in
            let middle = tone(1000, frame) + tone(60, frame) * 0.5
            return (middle + tone(3000, frame), middle)
        }
        #expect(output[0].count == 60_000 && output[1].count == 60_000)
        #expect(amount(of: 1000, in: output[0]) < 0.02 && amount(of: 1000, in: output[1]) < 0.02)
        #expect(abs(amount(of: 3000, in: output[0]) - 0.4) < 0.01 && amount(of: 3000, in: output[1]) < 0.01)
        #expect(abs(amount(of: 60, in: output[1]) - 0.2) < 0.01)
    }

    /// Where there's nothing in the middle, it has to come out as it went in,
    /// and at the same moment.
    @Test func staysInTime() {
        let output = run { (tone(700, $0), -tone(700, $0)) }
        for frame in stride(from: 0, to: 60_000, by: 613) { #expect(abs(output[0][frame] - tone(700, frame)) < 0.001) }
    }

    @Test func leavesMonoAlone() {
        let output = run { (tone(700, $0), tone(700, $0)) }
        #expect(abs(amount(of: 700, in: output[0]) - 0.4) < 0.01)
    }
}
