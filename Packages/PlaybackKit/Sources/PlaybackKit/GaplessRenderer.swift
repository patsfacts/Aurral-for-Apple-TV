import AVFAudio

/// Decodes a run of files into one continuous stream at a fixed output rate.
///
/// Consecutive files in the same format share one converter, so no samples are
/// lost or added where they join, even when resampling. Not thread safe: use it
/// from one queue.
final class GaplessRenderer: Renderer {
    enum Output {
        case audio(AVAudioPCMBuffer)
        /// Out of audio for now. More was promised with `expectsMore`.
        case waiting
        case finished
    }

    /// Where a file starts in the output stream.
    struct Marker: Equatable {
        let outputFrame: AVAudioFramePosition
        let trackTime: Double
        let source: SourceInfo
    }

    let format: AVAudioFormat
    private(set) var markers: [Marker] = []
    /// Set while another file is on its way, so the last one's tail isn't
    /// flushed before the next can join it.
    var expectsMore = false
    /// Out of audio because the rest of a file hasn't arrived yet.
    private(set) var isStarving = false

    private struct Input {
        let file: any AudioSource
        let startFrame: AVAudioFramePosition
        let outputFrames: AVAudioFramePosition
        /// 1 leaves the samples alone.
        let gain: Float
    }
    private var pending: [Input] = []
    /// How much the files that haven't started will add to the output.
    var pendingFrames: AVAudioFramePosition { pending.reduce(0) { $0 + $1.outputFrames } }
    private var current: (any AudioSource)?
    private var gain: Float = 1
    private var converter: AVAudioConverter?
    private var converterStart: AVAudioFramePosition = 0
    private var framesFed: AVAudioFramePosition = 0
    private var framesRendered: AVAudioFramePosition = 0
    private var readError: Error?

    init(sampleRate: Double) {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    }

    func append(_ file: any AudioSource, at seconds: Double, gain: Float, overlap: Double) { append(file, at: seconds, gain: gain) }

    func append(_ file: any AudioSource, at seconds: Double = 0, gain: Float = 1) {
        let frame = AVAudioFramePosition(seconds * file.processingFormat.sampleRate)
        pending.append(Input(file: file, startFrame: min(max(0, frame), file.length), outputFrames: file.frames(from: seconds, at: format.sampleRate), gain: gain))
    }

    /// Drops files that haven't started. Returns false if there were none, which
    /// means the last one appended is already part of the output.
    func removePending() -> Bool {
        defer { pending.removeAll() }
        return !pending.isEmpty
    }

    func render(frames: AVAudioFrameCount) throws -> Output {
        while true {
            if converter == nil {
                guard let next = pending.first else { return expectsMore ? .waiting : .finished }
                try makeConverter(from: next.file.processingFormat)
                begin(pending.removeFirst())
            }
            guard let converter, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
                throw CocoaError(.fileReadUnknown)
            }
            var conversionError: NSError?
            let status = converter.convert(to: buffer, error: &conversionError) { [unowned self] count, inputStatus in
                read(count, status: inputStatus)
            }
            if let error = readError ?? conversionError { throw error }
            if status == .endOfStream { self.converter = nil }
            if buffer.frameLength > 0 {
                framesRendered += AVAudioFramePosition(buffer.frameLength)
                return .audio(buffer)
            }
            if status == .inputRanDry { return .waiting }
        }
    }

    private func makeConverter(from input: AVAudioFormat) throws {
        guard let converter = AVAudioConverter(from: input, to: format) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        switch input.channelCount {
        case 1: converter.channelMap = [0, 0]
        case 2: break
        default: converter.downmix = true
        }
        self.converter = converter
        converterStart = framesRendered
        framesFed = 0
    }

    private func begin(_ input: Input) {
        let rate = input.file.processingFormat.sampleRate
        input.file.begin(at: input.startFrame)
        current = input.file
        gain = input.gain
        markers.append(Marker(
            outputFrame: converterStart + AVAudioFramePosition((Double(framesFed) * format.sampleRate / rate).rounded()),
            trackTime: Double(input.startFrame) / rate,
            source: input.file.info
        ))
    }

    private func read(_ count: AVAudioPacketCount, status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        isStarving = false
        while let file = current {
            do {
                switch try file.next(max(count, 1)) {
                case .audio(let buffer):
                    if gain != 1 { buffer.multiply(by: gain) }
                    framesFed += AVAudioFramePosition(buffer.frameLength)
                    status.pointee = .haveData
                    return buffer
                case .later:
                    isStarving = true
                    status.pointee = .noDataNow
                    return nil
                case .end: break
                }
            } catch {
                readError = error
                status.pointee = .endOfStream
                return nil
            }
            guard let next = pending.first else {
                status.pointee = expectsMore ? .noDataNow : .endOfStream
                return nil
            }
            guard next.file.processingFormat == file.processingFormat else { break }
            begin(pending.removeFirst())
        }
        // The next file needs its own converter, so let this one finish.
        status.pointee = .endOfStream
        return nil
    }
}

private extension AVAudioPCMBuffer {
    func multiply(by gain: Float) {
        guard let channels = floatChannelData else { return }
        for channel in 0..<Int(format.channelCount) {
            for frame in 0..<Int(frameLength) { channels[channel][frame] *= gain }
        }
    }
}

extension SourceInfo {
    init(file: AVAudioFile) {
        let description = file.fileFormat.streamDescription.pointee
        self.init(description, bitDepth: Self.bitDepth(description), seconds: Double(file.length) / file.processingFormat.sampleRate)
    }
}
