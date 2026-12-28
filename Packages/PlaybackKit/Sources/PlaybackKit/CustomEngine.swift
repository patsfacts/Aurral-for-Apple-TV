import AVFAudio

/// Our own playback path: whole files in, one continuous stream out.
///
/// Tracks are joined sample for sample while the output rate stays put. When
/// matching the source rate, a track at a different rate waits for the last one
/// to finish, because the output can only change rate while it's stopped.
@MainActor
final class CustomEngine: PlaybackEngine {
    var onEvent: ((EngineEvent) -> Void)?
    private(set) var source: SourceInfo?

    private let output: AudioOutput
    private let matchesSourceRate: () -> Bool
    private let files = TrackFileStore()
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let equalizer = AVAudioUnitEQ(numberOfBands: Equalizer.frequencies.count)
    private var settings = AudioSettings()
    private var isEqualizerConnected = false
    private var pump: RenderPump?
    private var current: PlaybackItem?
    private var currentFile: TrackFile?
    private var next: PlaybackItem?
    private var nextFile: TrackFile?
    private var loading: Task<Void, Never>?
    private var loadingNext: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var configurationObserver: NSObjectProtocol?
    private var markerIndex = 0
    private var heldTime = 0.0
    private var isPaused = false
    private var renderRate = 0.0
    /// For tests, which shouldn't be heard.
    var isMuted = false { didSet { engine.mainMixerNode.outputVolume = isMuted ? 0 : 1 } }
    private var cleanups = 0

    init(output: AudioOutput, matchesSourceRate: @escaping () -> Bool) {
        self.output = output
        self.matchesSourceRate = matchesSourceRate
        engine.attach(node)
        engine.attach(equalizer)
        for (band, frequency) in zip(equalizer.bands, Equalizer.frequencies) {
            band.filterType = .parametric
            band.frequency = Float(frequency)
            band.bandwidth = 1
            band.bypass = false
        }
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.configurationChanged() }
        }
    }

    deinit {
        ticker?.cancel()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    var currentTime: Double {
        // The next song can have begun a moment before anybody has been told.
        guard !isPaused, let pump, let position = pump.position(at: playedFrames, in: markerIndex) else { return heldTime }
        return position.time
    }

    func play(_ item: PlaybackItem, at seconds: Double, paused: Bool) {
        cancelNext()
        halt()
        current = item
        currentFile = nil
        source = nil
        heldTime = seconds
        isPaused = paused
        onEvent?(.state(.loading))
        load(item, at: seconds)
    }

    func setNext(_ item: PlaybackItem?) {
        if let item, item.id == next?.id { return }
        let wasJoined = nextFile != nil && pump?.expectsMore == false
        cancelNext()
        if wasJoined, let pump, !pump.removePending(), pump.markerCount > markerIndex + 1 {
            // Part of the old choice is already queued up, so start again from here.
            seek(to: currentTime)
        }
        next = item
        keepFiles()
        guard let item else {
            pump?.expectMore(false)
            return
        }
        pump?.expectMore(true)
        loadingNext = Task { [files] in
            while !Task.isCancelled, next?.id == item.id {
                do {
                    let file = try await files.file(for: item)
                    guard !Task.isCancelled, next?.id == item.id else { return }
                    nextFile = file
                    return joinNext()
                } catch {
                    // Playing it will fail again, and report the error then.
                    guard !Task.isCancelled, next?.id == item.id, [.away, .hiccup].contains(Trouble(error)) else {
                        if !Task.isCancelled, next?.id == item.id { pump?.expectMore(false) }
                        return
                    }
                    // There's a whole song's time to get it, so the join can still be seamless.
                    try? await Task.sleep(for: .seconds(4))
                }
            }
        }
    }

    func pause() {
        guard !isPaused else { return }
        heldTime = currentTime
        isPaused = true
        node.pause()
        engine.pause()
        if current != nil { onEvent?(.state(.paused)) }
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        guard pump != nil else {
            onEvent?(.state(.loading))
            return
        }
        do {
            try engine.start()
            try node.playAudio()
            onEvent?(.state(.playing))
        } catch {
            onEvent?(.failed(error))
        }
    }

    func seek(to seconds: Double) {
        guard let currentFile, FileManager.default.fileExists(atPath: currentFile.url.path) else {
            // Still loading, or the system cleared the cache. Start there instead.
            guard let current else { return }
            let following = next
            play(current, at: seconds, paused: isPaused)
            setNext(following)
            return
        }
        start(currentFile, at: seconds)
    }

    func stop() {
        cancelNext()
        halt()
        engine.stop()
        current = nil
        currentFile = nil
        source = nil
        heldTime = 0
        keepFiles()
    }

    // MARK: Starting

    private func load(_ item: PlaybackItem, at seconds: Double) {
        keepFiles()
        loading = Task { [files] in
            do {
                let file = try await files.file(for: item)
                guard !Task.isCancelled, current?.id == item.id else { return }
                currentFile = file
                start(file, at: seconds)
            } catch {
                guard !Task.isCancelled, current?.id == item.id else { return }
                onEvent?(.failed(error))
            }
        }
    }

    private func start(_ track: TrackFile, at seconds: Double) {
        halt()
        heldTime = seconds
        do {
            let file = try AVAudioFile(forReading: track.url)
            try prepareOutput(for: file.processingFormat.sampleRate)
            source = SourceInfo(file: file)
            markerIndex = 0
            let pump = RenderPump(node: node, sampleRate: renderRate, crossfades: settings.crossfade > 0, softensVocals: settings.softensVocals)
            pump.onDrained = { [weak self, weak pump] error in
                Task { @MainActor in
                    guard let self, let pump, pump === self.pump else { return }
                    self.drained(error)
                }
            }
            self.pump = pump
            pump.expectMore(next != nil)
            pump.append(file, at: seconds, gain: settings.gain(forLoudness: track.loudness))
            joinNext()
            try engine.start()
            if isPaused {
                engine.pause()
                onEvent?(.state(.paused))
            } else {
                try node.playAudio()
                onEvent?(.state(.playing))
            }
            startTicker()
        } catch {
            onEvent?(.failed(error is PlaybackError ? error : PlaybackError.unreadable))
        }
    }

    private func prepareOutput(for sourceRate: Double) throws {
        let wanted = matchesSourceRate() ? sourceRate : nil
        if wanted != output.requestedRate {
            engine.stop()
            output.request(rate: wanted)
        }
        let hardware = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let rate = hardware > 0 ? hardware : output.actualRate
        guard rate != renderRate || isEqualizerConnected != settings.equalizerIsActive else { return }
        engine.stop()
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
        // Only in the way when it's in use.
        isEqualizerConnected = settings.equalizerIsActive
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(equalizer)
        if isEqualizerConnected {
            try engine.connectNode(node, to: equalizer, format: format)
            try engine.connectNode(equalizer, to: engine.mainMixerNode, format: format)
        } else {
            try engine.connectNode(node, to: engine.mainMixerNode, format: format)
        }
        try engine.connectNode(engine.mainMixerNode, to: engine.outputNode, format: nil)
        renderRate = rate
        engine.prepare()
    }

    /// Hands the next file to the renderer, unless it needs another output rate.
    private func joinNext() {
        guard let nextFile, let pump, let file = try? AVAudioFile(forReading: nextFile.url) else {
            if nextFile != nil { pump?.expectMore(false) }
            return
        }
        let overlap = next.map { fades(into: $0) } == true ? settings.crossfade : 0
        // Tracks that overlap have to share a rate, so the second is converted.
        if overlap == 0, matchesSourceRate(), file.processingFormat.sampleRate != output.requestedRate {
            pump.expectMore(false)
        } else {
            pump.append(file, at: 0, gain: settings.gain(forLoudness: nextFile.loudness), overlap: overlap)
            pump.expectMore(false)
        }
    }

    /// Tracks in album order were made to run together.
    private func fades(into next: PlaybackItem) -> Bool {
        guard settings.crossfade > 0, let current, !current.isPreview, !next.isPreview else { return false }
        return next.albumID.isEmpty || next.albumID != current.albumID
    }

    func apply(_ new: AudioSettings) {
        let old = settings
        settings = new
        equalizer.globalGain = Float(new.equalizer.headroom)
        for (band, gain) in zip(equalizer.bands, new.equalizer.gains) { band.gain = Float(gain) }
        // The bands move while it plays. Anything else means rendering again.
        guard pump != nil, old.levelsVolume != new.levelsVolume || old.crossfade != new.crossfade || old.equalizerIsActive != new.equalizerIsActive || old.softensVocals != new.softensVocals else { return }
        seek(to: currentTime)
    }

    private let spectrum = Spectrum()

    /// What's being heard this instant, from low to high.
    var levels: [Float]? {
        guard !isPaused, let samples = pump?.samples(before: playedFrames, count: Spectrum.sampleCount) else { return nil }
        return spectrum.levels(samples, sampleRate: renderRate)
    }

    /// What volume leveling does to the current track, in dB.
    var levelingGain: Double? {
        guard settings.levelsVolume, let loudness = currentFile?.loudness else { return nil }
        return 20 * log10(Double(settings.gain(forLoudness: loudness)))
    }

    // MARK: Running

    private var playedFrames: AVAudioFramePosition {
        guard let time = node.lastRenderTime, time.isSampleTimeValid, time.sampleTime >= 0,
              let played = node.playerTime(forNodeTime: time) else { return 0 }
        return max(0, played.sampleTime)
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.checkForAdvance()
            }
        }
    }

    private func checkForAdvance() {
        guard !isPaused, let pump, let position = pump.position(at: playedFrames), position.index > markerIndex else { return }
        markerIndex = position.index
        source = position.source
        moveToNext()
        onEvent?(.advanced)
    }

    private func moveToNext() {
        current = next
        currentFile = nextFile
        next = nil
        nextFile = nil
        loadingNext = nil
    }

    /// Everything scheduled has been heard.
    private func drained(_ error: Error?) {
        if let error {
            halt()
            onEvent?(.failed(error))
        } else if pump.map({ $0.markerCount > markerIndex + 1 }) == true {
            // A track shorter than the ticker's interval ended unseen.
            checkForAdvanceAfterDrain()
        } else if next != nil {
            let wasLoaded = nextFile
            moveToNext()
            onEvent?(.advanced)
            guard let current else { return }
            if let wasLoaded {
                start(wasLoaded, at: 0)
            } else {
                halt()
                heldTime = 0
                onEvent?(.state(.loading))
                load(current, at: 0)
            }
        } else {
            halt()
            onEvent?(.finished)
        }
    }

    private func checkForAdvanceAfterDrain() {
        markerIndex += 1
        moveToNext()
        halt()
        onEvent?(.advanced)
        if next != nil { drained(nil) } else { onEvent?(.finished) }
    }

    /// The route or the hardware rate changed underneath us, and the engine stopped.
    private func configurationChanged() {
        let hardware = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard pump != nil, !engine.isRunning || hardware != renderRate else { return }
        if isPaused && hardware == renderRate { return }
        seek(to: currentTime)
    }

    private func halt() {
        loading?.cancel()
        loading = nil
        ticker?.cancel()
        ticker = nil
        pump?.stop()
        pump = nil
        node.stop()
    }

    private func cancelNext() {
        loadingNext?.cancel()
        loadingNext = nil
        next = nil
        nextFile = nil
    }

    private func keepFiles() {
        let keys = Set([current?.mediaKey, next?.mediaKey].compactMap { $0 })
        cleanups += 1
        Task { [files, cleanups] in await files.keepOnly(keys, order: cleanups) }
    }
}

/// Keeps the player node a couple of seconds ahead, off the main thread.
private final class RenderPump: @unchecked Sendable {
    struct Position {
        let index: Int
        let time: Double
        let source: SourceInfo
    }

    /// Called once, when all audio has been heard or decoding failed.
    var onDrained: ((Error?) -> Void)?

    private static let framesPerBuffer: AVAudioFrameCount = 16384
    private static let secondsAhead = 2.0

    private let queue = DispatchQueue(label: "PlaybackKit.render", qos: .userInitiated)
    private let node: AVAudioPlayerNode
    private let renderer: any Renderer
    private var reducer: VocalReducer?
    private let sampleRate: Double
    private var scheduled = 0
    private var isStopped = false
    /// Nothing can run out before the first file arrives.
    private var hasInput = false
    private var hasDrained = false
    private var failure: Error?

    private let lock = NSLock()
    private var markers: [GaplessRenderer.Marker] = []
    private var promisedMore = false
    private var history: SampleHistory

    init(node: AVAudioPlayerNode, sampleRate: Double, crossfades: Bool, softensVocals: Bool) {
        self.node = node
        self.sampleRate = sampleRate
        history = SampleHistory(seconds: 4, sampleRate: sampleRate)
        reducer = softensVocals ? VocalReducer(format: AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!) : nil
        renderer = crossfades ? CrossfadeRenderer(sampleRate: sampleRate) : GaplessRenderer(sampleRate: sampleRate)
    }

    func samples(before frame: AVAudioFramePosition, count: Int) -> [Float]? { lock.withLock { history.read(before: Int(frame), count: count) } }

    var markerCount: Int { lock.withLock { markers.count } }
    var expectsMore: Bool { lock.withLock { promisedMore } }

    func append(_ file: AVAudioFile, at seconds: Double, gain: Float, overlap: Double = 0) {
        queue.async { [self] in
            renderer.append(file, at: seconds, gain: gain, overlap: overlap)
            hasInput = true
            fill()
        }
    }

    func expectMore(_ expected: Bool) {
        lock.withLock { promisedMore = expected }
        queue.async { [self] in
            renderer.expectsMore = expected
            fill()
        }
    }

    func removePending() -> Bool { queue.sync { renderer.removePending() } }

    /// Call before stopping the node, whose callbacks would otherwise refill it.
    func stop() { queue.sync { isStopped = true } }

    /// Looks no further than the song with number `last`.
    func position(at frame: AVAudioFramePosition, in last: Int = .max) -> Position? {
        lock.withLock {
            guard let index = markers.prefix(last < .max ? last + 1 : .max).lastIndex(where: { $0.outputFrame <= frame }) else { return nil }
            let marker = markers[index]
            return Position(index: index, time: marker.trackTime + Double(frame - marker.outputFrame) / sampleRate,
                            source: marker.source)
        }
    }

    /// Nil when there's nothing to play for now.
    private func nextBuffer() throws -> AVAudioPCMBuffer? {
        // Before the first file, having nothing isn't the same as being finished.
        guard hasInput else { return nil }
        while true {
            switch try renderer.render(frames: Self.framesPerBuffer) {
            case .audio(let buffer):
                guard let reducer else { return buffer }
                if let ready = reducer.process(buffer) { return ready }
            case .waiting: return nil
            case .finished:
                // What it was still holding. Anything after that starts afresh.
                guard let reducer else { return nil }
                self.reducer = VocalReducer(format: AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!)
                return reducer.finish()
            }
        }
    }

    private func fill() {
        let target = Int((Self.secondsAhead * sampleRate / Double(Self.framesPerBuffer)).rounded(.up))
        while !isStopped, !hasDrained, failure == nil, scheduled < target {
            do {
                guard let buffer = try nextBuffer() else { break }
                lock.withLock {
                    markers = renderer.markers
                    if let channels = buffer.floatChannelData { history.append(channels[0], channels[1], count: Int(buffer.frameLength)) }
                }
                scheduled += 1
                node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    self?.queue.async {
                        self?.scheduled -= 1
                        self?.fill()
                    }
                }
            } catch {
                failure = error
            }
        }
        if hasInput, !isStopped, !hasDrained, scheduled == 0 {
            hasDrained = true
            onDrained?(failure)
        }
    }
}
