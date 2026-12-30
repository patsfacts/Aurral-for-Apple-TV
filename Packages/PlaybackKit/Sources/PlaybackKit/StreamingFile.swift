import AudioToolbox
import AVFAudio
import Synchronization

/// Something a renderer can pull samples from.
protocol AudioSource: AnyObject {
    var processingFormat: AVAudioFormat { get }
    /// In frames, from the start of the file.
    var length: AVAudioFramePosition { get }
    var info: SourceInfo { get }
    /// Call once, before the first `next`.
    func begin(at frame: AVAudioFramePosition)
    func next(_ count: AVAudioFrameCount) throws -> Samples
}

extension AudioSource {
    /// How many frames the rest of it becomes at another rate.
    func frames(from seconds: Double, at rate: Double) -> AVAudioFramePosition {
        AVAudioFramePosition(max(0, Double(length) / processingFormat.sampleRate - seconds) * rate)
    }
}

enum Samples {
    case audio(AVAudioPCMBuffer)
    /// Nothing yet, but the file goes on.
    case later
    case end
}

extension AVAudioFile: AudioSource {
    var info: SourceInfo { SourceInfo(file: self) }

    func begin(at frame: AVAudioFramePosition) { framePosition = frame }

    func next(_ count: AVAudioFrameCount) throws -> Samples {
        guard framePosition < length, let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: count) else { return .end }
        try read(into: buffer, frameCount: count)
        return buffer.frameLength > 0 ? .audio(buffer) : .end
    }
}

/// Decodes a file that's still being downloaded. Apple's decoder reads the bytes
/// as they arrive, on a thread of its own that can wait for them, so nobody
/// else has to. The samples are the same as `AVAudioFile` gives.
final class StreamingFile: AudioSource, @unchecked Sendable {
    /// Set before the first `next`. Called from another thread when there are samples again after `later`.
    var onData: (() -> Void)?
    private(set) var processingFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    private(set) var length: AVAudioFramePosition = 0
    private(set) var info = SourceInfo(codec: "", sampleRate: 0, bitDepth: nil, channels: 0)

    private static let chunk: AVAudioFrameCount = 8192
    private static let secondsAhead = 4.0

    private let download: SongDownload
    private let start: Double
    private let queue = DispatchQueue(label: "PlaybackKit.decode", qos: .userInitiated)
    /// Guards what's below. It can be held while asking the download something, so
    /// never take it in what the download calls: that's why `cancelled` is apart.
    private let condition = NSCondition()
    private let cancelled = Atomic(false)
    private var isCancelled: Bool { cancelled.load(ordering: .relaxed) }
    private var chunks: [AVAudioPCMBuffer] = []
    private var offset: AVAudioFrameCount = 0
    private var framesReady = 0
    private var isOpen = false
    private var isStarving = false
    private var hasEnded = false
    private var problem: Error?
    private var waiters: [(isReady: () -> Bool, continuation: CheckedContinuation<Void, Error>)] = []

    init(_ download: SongDownload, at seconds: Double) {
        self.download = download
        start = seconds
    }

    /// Until this returns, there's no format or length.
    func open() async throws {
        queue.async { self.run() }
        try await wait { self.isOpen }
    }

    /// Until there's enough to begin with.
    func fill(_ seconds: Double) async throws {
        try await wait { self.hasEnded || Double(self.framesReady) >= min(seconds, Self.secondsAhead / 2) * self.processingFormat.sampleRate }
    }

    func cancel() {
        let left = condition.withLock {
            cancelled.store(true, ordering: .relaxed)
            condition.broadcast()
            defer { waiters = [] }
            return waiters
        }
        for waiter in left { waiter.continuation.resume(throwing: CancellationError()) }
        download.wake()
    }

    func begin(at frame: AVAudioFramePosition) {}

    func next(_ count: AVAudioFrameCount) throws -> Samples {
        condition.lock()
        defer { condition.unlock() }
        // With the whole file here, decoding takes no time worth mentioning.
        while chunks.isEmpty, !hasEnded, problem == nil, !isCancelled, download.isFinished { condition.wait(until: .now + 0.25) }
        guard let first = chunks.first else {
            if let problem { throw problem }
            if hasEnded || isCancelled { return .end }
            isStarving = true
            return .later
        }
        let amount = min(count, first.frameLength - offset)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: amount), let input = first.floatChannelData, let output = buffer.floatChannelData else { throw PlaybackError.unreadable }
        for channel in 0..<Int(processingFormat.channelCount) { output[channel].update(from: input[channel] + Int(offset), count: Int(amount)) }
        buffer.frameLength = amount
        offset += amount
        framesReady -= Int(amount)
        if offset == first.frameLength {
            chunks.removeFirst()
            offset = 0
        }
        condition.broadcast()
        return .audio(buffer)
    }

    private func wait(until isReady: @escaping () -> Bool) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let answer: Result<Void, Error>? = condition.withLock {
                    if isCancelled { return .failure(CancellationError()) }
                    if let problem { return .failure(problem) }
                    if isReady() { return .success(()) }
                    waiters.append((isReady, continuation))
                    return nil
                }
                if let answer { continuation.resume(with: answer) }
            }
        } onCancel: { cancel() }
    }

    /// Changes something, and tells everybody who's waiting.
    private func update(_ change: () -> Void) {
        // Never wake a task with the lock held. See `SongDownload.change`.
        let (wasStarving, problem, left) = condition.withLock {
            change()
            condition.broadcast()
            let left = waiters.filter { self.problem != nil || $0.isReady() }
            if !left.isEmpty { waiters.removeAll { self.problem != nil || $0.isReady() } }
            defer { isStarving = false }
            return (isStarving, self.problem, left)
        }
        for waiter in left {
            if let problem { waiter.continuation.resume(throwing: problem) } else { waiter.continuation.resume() }
        }
        if wasStarving { onData?() }
    }

    // MARK: Decoding

    private func run() {
        do {
            try decode()
        } catch {
            update { problem = isCancelled ? CancellationError() : error }
        }
    }

    private func decode() throws {
        var id: AudioFileID?, handle: ExtAudioFileRef?
        defer {
            if let handle { ExtAudioFileDispose(handle) }
            if let id { AudioFileClose(id) }
        }
        let hints = ["flac": kAudioFileFLACType, "mp3": kAudioFileMP3Type, "m4a": kAudioFileM4AType, "wav": kAudioFileWAVEType, "aiff": kAudioFileAIFFType, "aif": kAudioFileAIFFType, "aac": kAudioFileAAC_ADTSType]
        try check(AudioFileOpenWithCallbacks(Unmanaged.passUnretained(self).toOpaque(), { user, position, count, target, actual in
            let file = Unmanaged<StreamingFile>.fromOpaque(user).takeUnretainedValue()
            guard let length = file.download.read(Int(count), at: Int(position), into: target, isCancelled: { file.isCancelled }) else {
                actual.pointee = 0
                return kAudioFileUnspecifiedError
            }
            actual.pointee = UInt32(length)
            return length < Int(count) ? kAudioFileEndOfFileError : noErr
        }, nil, { Int64(Unmanaged<StreamingFile>.fromOpaque($0).takeUnretainedValue().download.size ?? 0) }, nil, hints[download.url?.pathExtension.lowercased() ?? ""] ?? 0, &id))
        try check(ExtAudioFileWrapAudioFileID(id!, false, &handle))
        let file = handle!
        var description = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &description))
        // More than two need to be told apart, which the whole file is left to do.
        guard (1...2).contains(description.mChannelsPerFrame), let format = AVAudioFormat(standardFormatWithSampleRate: description.mSampleRate, channels: description.mChannelsPerFrame) else { throw PlaybackError.unreadable }
        var client = format.streamDescription.pointee
        try check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, size, &client))
        var frames: Int64 = 0
        size = 8
        try check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &frames))
        guard frames > 0 else { throw PlaybackError.unreadable }
        update {
            processingFormat = format
            length = frames
            info = SourceInfo(description, bitDepth: SourceInfo.bitDepth(description), seconds: Double(frames) / description.mSampleRate)
            isOpen = true
        }
        var position = min(max(0, AVAudioFramePosition(start * format.sampleRate)), frames)
        if position > 0 { try check(ExtAudioFileSeek(file, position)) }
        while position < frames {
            let isWanted = condition.withLock {
                while Double(framesReady) >= Self.secondsAhead * format.sampleRate, !isCancelled { condition.wait() }
                return !isCancelled
            }
            guard isWanted, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.chunk) else { return }
            var count = UInt32(min(AVAudioFramePosition(Self.chunk), frames - position))
            buffer.frameLength = count
            try check(ExtAudioFileRead(file, &count, buffer.mutableAudioBufferList))
            guard count > 0 else { break }
            buffer.frameLength = count
            position += AVAudioFramePosition(count)
            update {
                chunks.append(buffer)
                framesReady += Int(count)
            }
        }
        update { hasEnded = true }
    }

    private func check(_ status: OSStatus) throws {
        if isCancelled { throw CancellationError() }
        guard status == noErr else { throw PlaybackError.unreadable }
    }
}
