import AVFAudio

/// What the pump pulls audio from.
protocol Renderer: AnyObject {
    var markers: [GaplessRenderer.Marker] { get }
    var expectsMore: Bool { get set }
    var isStarving: Bool { get }
    func append(_ file: any AudioSource, at seconds: Double, gain: Float, overlap: Double)
    func removePending() -> Bool
    func render(frames: AVAudioFrameCount) throws -> GaplessRenderer.Output
}

/// Overlaps tracks. Each run of gapless tracks is one `GaplessRenderer`, and
/// these are mixed where one run fades into the next. Not thread safe.
final class CrossfadeRenderer: Renderer {
    private final class Voice {
        let renderer: GaplessRenderer
        let start: AVAudioFramePosition
        /// How long it takes to fade in, over the end of the one before.
        let fade: AVAudioFramePosition
        /// Where it ends, as far as is known.
        var end: AVAudioFramePosition
        var leftover: AVAudioPCMBuffer?
        var leftoverOffset: AVAudioFrameCount = 0
        var isFinished = false

        init(renderer: GaplessRenderer, start: AVAudioFramePosition, fade: AVAudioFramePosition) {
            self.renderer = renderer
            self.start = start
            self.fade = fade
            end = start
        }
    }

    private let format: AVAudioFormat
    private var voices: [Voice] = []
    private var ended: [GaplessRenderer.Marker] = []
    private var position: AVAudioFramePosition = 0
    var expectsMore = false { didSet { voices.last?.renderer.expectsMore = expectsMore } }

    init(sampleRate: Double) {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    }

    var markers: [GaplessRenderer.Marker] {
        ended + voices.flatMap { voice in
            voice.renderer.markers.map { .init(outputFrame: $0.outputFrame + voice.start, trackTime: $0.trackTime, source: $0.source) }
        }
    }

    /// Only the last song can still be arriving: the next isn't fetched before that's done.
    var isStarving: Bool { voices.last?.renderer.isStarving ?? false }

    func append(_ file: any AudioSource, at seconds: Double, gain: Float, overlap: Double) {
        let length = file.frames(from: seconds, at: format.sampleRate)
        if let last = voices.last, overlap <= 0 || last.isFinished {
            last.renderer.append(file, at: seconds, gain: gain)
            last.end += length
            last.isFinished = false
            return
        }
        let voice: Voice
        if let last = voices.last {
            last.renderer.expectsMore = false
            // Short tracks fade for less, so there's something left of them.
            let wanted = min(AVAudioFramePosition(overlap * format.sampleRate), length / 3, (last.end - last.start) / 3)
            // It can arrive late, once some of the fade has already gone by.
            let start = max(position, last.end - wanted)
            voice = Voice(renderer: GaplessRenderer(sampleRate: format.sampleRate), start: start, fade: max(0, last.end - start))
        } else {
            voice = Voice(renderer: GaplessRenderer(sampleRate: format.sampleRate), start: position, fade: 0)
        }
        voice.renderer.append(file, at: seconds, gain: gain)
        voice.renderer.expectsMore = expectsMore
        voice.end += length
        voices.append(voice)
    }

    func removePending() -> Bool {
        guard let last = voices.last else { return false }
        if last.start > position, voices.count > 1 {
            voices.removeLast()
            voices.last?.renderer.expectsMore = expectsMore
            return true
        }
        // Or a song that fades in later would wait for the end of these.
        last.end -= last.renderer.pendingFrames
        return last.renderer.removePending()
    }

    func render(frames: AVAudioFrameCount) throws -> GaplessRenderer.Output {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let output = buffer.floatChannelData else { throw CocoaError(.fileReadUnknown) }
        while let first = voices.first, voices.count > 1, first.isFinished || first.end <= position {
            ended += first.renderer.markers.map { .init(outputFrame: $0.outputFrame + first.start, trackTime: $0.trackTime, source: $0.source) }
            voices.removeFirst()
        }
        guard let only = voices.first else { return expectsMore ? .waiting : .finished }
        if voices.count == 1, position >= only.start + only.fade {
            // Nothing to mix, so what comes out is exactly what went in.
            if let rest = takeLeftover(of: only, into: buffer) {
                position += AVAudioFramePosition(rest.frameLength)
                return .audio(rest)
            }
            let result = try only.renderer.render(frames: frames)
            if case .audio(let audio) = result { position += AVAudioFramePosition(audio.frameLength) }
            if case .finished = result { only.isFinished = true }
            return result
        }
        // Up to where the next one comes in, so each piece has one set of voices.
        let end = voices.first { $0.start > position }?.start ?? voices.last!.end
        let count = Int(min(AVAudioFramePosition(frames), max(1, end - position)))
        for channel in 0..<2 { output[channel].update(repeating: 0, count: count) }
        for (index, voice) in voices.enumerated() where voice.start <= position && !voice.isFinished {
            try mix(voice, followedBy: voices.indices.contains(index + 1) ? voices[index + 1] : nil, into: output, count: count, capacity: frames)
        }
        buffer.frameLength = AVAudioFrameCount(count)
        position += AVAudioFramePosition(count)
        return .audio(buffer)
    }

    /// Equal power, so the middle of a fade is as loud as either side of it.
    private func mix(_ voice: Voice, followedBy next: Voice?, into output: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, capacity: AVAudioFrameCount) throws {
        var done = 0
        while done < count {
            if voice.leftover == nil {
                guard case .audio(let audio) = try voice.renderer.render(frames: capacity) else {
                    voice.isFinished = !voice.renderer.expectsMore
                    return
                }
                voice.leftover = audio
                voice.leftoverOffset = 0
            }
            guard let audio = voice.leftover, let input = audio.floatChannelData else { return }
            let offset = Int(voice.leftoverOffset), amount = min(count - done, Int(audio.frameLength) - offset)
            for frame in 0..<amount {
                let time = position + AVAudioFramePosition(done + frame)
                var gain: Float = 1
                if voice.fade > 0, time < voice.start + voice.fade { gain *= sin(Float(time - voice.start) / Float(voice.fade) * .pi / 2) }
                if let next, next.fade > 0, time >= next.start { gain *= cos(min(1, Float(time - next.start) / Float(next.fade)) * .pi / 2) }
                output[0][done + frame] += input[0][offset + frame] * gain
                output[1][done + frame] += input[1][offset + frame] * gain
            }
            done += amount
            voice.leftoverOffset += AVAudioFrameCount(amount)
            if voice.leftoverOffset >= audio.frameLength { voice.leftover = nil }
        }
    }

    private func takeLeftover(of voice: Voice, into buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let rest = voice.leftover, let input = rest.floatChannelData, let output = buffer.floatChannelData else { return nil }
        let count = min(rest.frameLength - voice.leftoverOffset, buffer.frameCapacity)
        for channel in 0..<2 { output[channel].update(from: input[channel] + Int(voice.leftoverOffset), count: Int(count)) }
        voice.leftoverOffset += count
        if voice.leftoverOffset >= rest.frameLength { voice.leftover = nil }
        buffer.frameLength = count
        return count > 0 ? buffer : nil
    }
}
