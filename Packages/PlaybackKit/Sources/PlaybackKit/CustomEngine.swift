import AVFAudio

/// Our own playback path: files in, one continuous stream out.
///
/// A song starts while its file is still arriving. The next one is only fetched
/// once that's done, so they don't compete, and is whole before it's joined on.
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
    /// Not private, so a test can freeze them.
    let engine: AVAudioEngine
    let node: AVAudioPlayerNode
    private let equalizer = AVAudioUnitEQ(numberOfBands: Equalizer.frequencies.count)
    private var settings = AudioSettings()
    private var isEqualizerConnected = false
    private var pump: RenderPump?
    private var current: PlaybackItem?
    private var currentFile: SongDownload?
    private var next: PlaybackItem?
    private var nextFile: SongDownload?
    private var loading: Task<Void, Never>?
    private var loadingNext: Task<Void, Never>?
    /// What follows after `next`, and what loads it.
    private var ahead: [PlaybackItem] = []
    private var loadingAhead: Task<Void, Never>?
    /// Keeps the rest of the current song coming.
    private var loadingRest: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var configurationObserver: NSObjectProtocol?
    private var markerIndex = 0
    private var heldTime = 0.0
    private var isPaused = false
    private var renderRate = 0.0
    /// How far the sound got, and when it last moved. See `checkForStall`.
    private var heardFrames: AVAudioFramePosition = 0
    private var heardAt = ContinuousClock.now
    private var stalls = 0
    /// Paused because nothing would play, so Play has to begin from scratch.
    private var hasLostOutput = false
    /// Speakers on the network can take a while to begin, so each try waits twice as long.
    private static let longestStall = 3.0, mostStalls = 2
    /// Since when there's been nothing to play on. See `waitForOutput`.
    private var outputLostAt: ContinuousClock.Instant?
    /// For tests, which shouldn't be heard.
    var isMuted = false { didSet { engine.mainMixerNode.outputVolume = isMuted ? 0 : 1 } }
    private var cleanups = 0

    init(output: AudioOutput, matchesSourceRate: @escaping () -> Bool, engine: AVAudioEngine = AVAudioEngine(), node: AVAudioPlayerNode = AVAudioPlayerNode()) {
        self.engine = engine
        self.node = node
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
        outputLostAt = nil
        heldTime = seconds
        isPaused = paused
        onEvent?(.state(.loading))
        load(item, at: seconds)
        // What it was busy with has made way.
        loadAhead()
    }

    func setAhead(_ items: [PlaybackItem]) {
        guard items != ahead else { return }
        ahead = items
        keepFiles()
        loadAhead()
    }

    /// One at a time, once what's playing and what's next are here. If the server
    /// is away, there's all the time until they're needed.
    private func loadAhead() {
        loadingAhead?.cancel()
        guard !ahead.isEmpty else { return }
        loadingAhead = Task { [files, ahead] in
            var room = TrackFileStore.room
            for item in ahead where item.mediaKey != current?.mediaKey && item.mediaKey != next?.mediaKey {
                while !Task.isCancelled {
                    guard currentFile?.isFinished == true, next == nil || nextFile != nil else {
                        try? await Task.sleep(for: .milliseconds(500))
                        continue
                    }
                    do {
                        // Without this one, those after it are no use.
                        guard let size = try await files.keepReady(item, within: room) else { return }
                        room -= size
                        break
                    } catch {
                        // Playing it will fail again, and report the error then.
                        guard !Task.isCancelled, [.away, .hiccup].contains(Trouble(error)) else { break }
                        try? await Task.sleep(for: .seconds(5))
                    }
                }
            }
        }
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
                // First what's playing now, which needs the connection more.
                guard currentFile?.isFinished == true else {
                    try? await Task.sleep(for: .milliseconds(200))
                    continue
                }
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
        if hasLostOutput {
            engine.stop()
            renderRate = 0
            return seek(to: heldTime)
        }
        guard pump != nil else {
            onEvent?(.state(.loading))
            return
        }
        do {
            try engine.start()
            try node.playAudio()
            onEvent?(.state(.playing))
        } catch {
            waitForOutput(at: heldTime)
        }
    }

    func seek(to seconds: Double) {
        guard let currentFile, !currentFile.isUseless else {
            // Still loading, or the system cleared the cache. Start there instead.
            guard let current else { return }
            let following = next
            play(current, at: seconds, paused: isPaused)
            setNext(following)
            return
        }
        begin(currentFile, at: seconds)
    }

    func stop() {
        loadingAhead?.cancel()
        ahead = []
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
                let file = try await files.open(item)
                guard !Task.isCancelled, current?.id == item.id else { return }
                currentFile = file
                begin(file, at: seconds)
            } catch {
                guard !Task.isCancelled, current?.id == item.id else { return }
                onEvent?(.failed(error))
            }
        }
    }

    private func begin(_ track: SongDownload, at seconds: Double) {
        halt()
        heldTime = seconds
        if track.isFinished { return startWhole(track, at: seconds) }
        onEvent?(.state(.loading))
        loading = Task {
            do {
                // Nothing to go by without its size.
                if track.size == nil { try await track.wait { $0.isFinished } }
                if !track.isFinished, let file = try await arriving(track, at: seconds) {
                    guard !Task.isCancelled else { return file.cancel() }
                    return start(file, of: track, at: seconds)
                }
                try await track.wait { $0.isFinished }
                guard !Task.isCancelled else { return }
                startWhole(track, at: seconds)
            } catch {
                guard !Task.isCancelled else { return }
                onEvent?(.failed(error))
            }
        }
    }

    /// The song as it comes in, once there's enough to play on without stopping.
    /// Nil when it can't be played before all of it is here.
    private func arriving(_ track: SongDownload, at seconds: Double) async throws -> StreamingFile? {
        let file = StreamingFile(track, at: seconds)
        do {
            // Its own wait doesn't end when the server goes away, so watch for that too.
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await file.open()
                    let length = Double(file.length) / file.processingFormat.sampleRate, left = max(0, length - seconds)
                    try await track.wait { now in
                        guard let total = now.total, length > 0 else { return false }
                        // Apple's decoder takes 64 KB at a time, which is seconds of a small file.
                        let ahead = Double(now.received - 150_000) / Double(total) * length - seconds
                        // It has to arrive before it's needed, with some to spare.
                        return ahead > min(1, left) && Double(total - now.received) / now.speed < left * 0.8
                    }
                    try await file.fill(1)
                }
                group.addTask { try await track.wait { $0.isFinished } }
                // The whole file arriving first is fine too.
                defer { group.cancelAll() }
                try await group.next()
            }
        } catch PlaybackError.unreadable {
            file.cancel()
            return nil
        } catch {
            file.cancel()
            guard !Task.isCancelled, [.away, .hiccup].contains(Trouble(error)), let file = await arrived(track, at: seconds) else { throw error }
            return file
        }
        if track.isFinished {
            file.cancel()
            return nil
        }
        return file
    }

    /// The server went away, but there may be enough here to play until it's back.
    private func arrived(_ track: SongDownload, at seconds: Double) async -> StreamingFile? {
        let file = StreamingFile(track, at: seconds)
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await file.open()
                    let length = Double(file.length) / file.processingFormat.sampleRate
                    guard let size = track.size, Double(track.received) / Double(size) * length - seconds > 5 else { throw PlaybackError.unreadable }
                    try await file.fill(1)
                }
                // It would wait forever for a part that isn't here.
                group.addTask {
                    try await Task.sleep(for: .seconds(1))
                    throw PlaybackError.unreadable
                }
                defer { group.cancelAll() }
                try await group.next()
            }
            return file
        } catch {
            file.cancel()
            return nil
        }
    }

    private func startWhole(_ track: SongDownload, at seconds: Double) {
        guard let url = track.url, let file = try? AVAudioFile(forReading: url) else { return onEvent?(.failed(PlaybackError.unreadable)) ?? () }
        start(file, of: track, at: seconds)
    }

    private func start(_ file: any AudioSource, of track: SongDownload, at seconds: Double) {
        do {
            try prepareOutput(for: file.processingFormat.sampleRate)
            source = file.info
            markerIndex = 0
            let pump = RenderPump(node: node, sampleRate: renderRate, crossfades: settings.crossfade > 0, softensVocals: settings.softensVocals)
            pump.onDrained = { [weak self, weak pump] error in
                Task { @MainActor in
                    guard let self, let pump, pump === self.pump else { return }
                    self.drained(error)
                }
            }
            pump.onStarved = { [weak self, weak pump] position in
                Task { @MainActor in
                    guard let self, let pump, pump === self.pump else { return }
                    self.starved(at: position)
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
            outputLostAt = nil
            heardFrames = 0
            heardAt = .now
            startTicker()
            if !track.isFinished { fetchRest(of: track) }
        } catch {
            // The file is open by now, so it's not the song's fault.
            (file as? StreamingFile)?.cancel()
            waitForOutput(at: seconds)
        }
    }

    /// There's nothing to play on, such as when headphones have gone and the sound
    /// hasn't moved yet. Keeps the place, and tries again until there is.
    private func waitForOutput(at seconds: Double) {
        halt()
        engine.stop()
        renderRate = 0
        heldTime = seconds
        let lostAt = outputLostAt ?? .now
        guard !isPaused, ContinuousClock.now - lostAt < .seconds(20) else { return giveUp(at: seconds) }
        outputLostAt = lostAt
        onEvent?(.state(.loading))
        loading = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if isPaused { giveUp(at: seconds) } else { seek(to: seconds) }
        }
    }

    /// Pauses instead of pretending. Play tries again.
    private func giveUp(at seconds: Double) {
        stalls = 0
        outputLostAt = nil
        if isPaused { onEvent?(.state(.paused)) } else { pause() }
        heldTime = seconds
        hasLostOutput = true
    }

    /// Losing the server for a moment goes unnoticed, as long as it's back before
    /// what's already here has been heard.
    private func fetchRest(of track: SongDownload) {
        loadingRest = Task {
            while !Task.isCancelled, !track.isFinished {
                do {
                    try await track.wait { $0.isFinished }
                } catch {
                    guard !Task.isCancelled, [.away, .hiccup].contains(Trouble(error)), !track.isUseless else { return }
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    track.start()
                }
            }
        }
    }

    /// Everything that has arrived has been heard.
    private func starved(at seconds: Double) {
        guard let currentFile else { return }
        if let error = currentFile.failure {
            halt()
            heldTime = seconds
            onEvent?(.failed(error))
        } else {
            begin(currentFile, at: seconds)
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
        guard let nextFile, let pump, let url = nextFile.url, let file = try? AVAudioFile(forReading: url) else {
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
                self?.checkForStall()
                self?.checkForAdvance()
            }
        }
    }

    /// The engine can stop without saying so, such as when the sound moves to
    /// other speakers. Then it's still "playing", but nothing moves.
    private func checkForStall() {
        guard !isPaused, let pump else { return heardAt = .now }
        let frames = playedFrames
        if frames > heardFrames {
            heardFrames = frames
            heardAt = .now
            // It has really recovered once it's played for a while.
            if Double(frames) > renderRate * Self.longestStall { stalls = 0 }
            return
        }
        guard ContinuousClock.now - heardAt > .seconds(Self.longestStall * pow(2, Double(stalls))) else { return }
        stalls += 1
        // Nothing to play on, so don't pretend.
        guard stalls <= Self.mostStalls else {
            return giveUp(at: pump.position(at: heardFrames, in: markerIndex)?.time ?? heldTime)
        }
        startOver()
    }

    /// Connects everything to the output again, and carries on from what was heard last.
    private func startOver() {
        let place = pump?.position(at: max(heardFrames, playedFrames), in: markerIndex)?.time ?? heldTime
        engine.stop()
        renderRate = 0
        seek(to: place)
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
                begin(wasLoaded, at: 0)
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
        guard pump != nil else { return }
        guard !engine.isRunning || hardware != renderRate else {
            // It says it's still running. See soon whether that's so, unless it's only just begun.
            if heardFrames > 0 { heardAt = min(heardAt, .now - .seconds(Self.longestStall - 1)) }
            return
        }
        if isPaused && hardware == renderRate { return }
        // By now the place can be lost, with the engine stopped.
        if isPaused { seek(to: heldTime) } else { startOver() }
    }

    private func halt() {
        hasLostOutput = false
        loading?.cancel()
        loading = nil
        loadingRest?.cancel()
        loadingRest = nil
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
        // Not until whoever is changing things is done, or a song that's still wanted would go.
        Task { [files] in
            let keys = Set(([current, next] + ahead).compactMap { $0?.mediaKey })
            cleanups += 1
            await files.keepOnly(keys, order: cleanups)
        }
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
    /// Called once instead, with the place in the song, when the rest of the file is late.
    var onStarved: ((Double) -> Void)?

    private static let framesPerBuffer: AVAudioFrameCount = 16384
    private static let secondsAhead = 2.0

    private let queue = DispatchQueue(label: "PlaybackKit.render", qos: .userInitiated)
    private let node: AVAudioPlayerNode
    private let renderer: any Renderer
    private var reducer: VocalReducer?
    private let sampleRate: Double
    private var scheduled = 0
    private var framesScheduled: AVAudioFramePosition = 0
    private var streaming: StreamingFile?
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

    func append(_ file: any AudioSource, at seconds: Double, gain: Float, overlap: Double = 0) {
        queue.async { [self] in
            if let file = file as? StreamingFile {
                streaming = file
                file.onData = { [weak self] in self?.queue.async { self?.fill() } }
                if isStopped { file.cancel() }
            }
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
    func stop() {
        queue.sync {
            isStopped = true
            streaming?.cancel()
            streaming = nil
        }
    }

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
                framesScheduled += AVAudioFramePosition(buffer.frameLength)
                // Not when it's been heard: with AirPlay that's seconds later, and by then it would have run dry.
                node.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { [weak self] _ in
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
            finishOnceHeard()
        }
    }

    /// Stopping now would cut off what's still on its way to the speakers. A last
    /// moment of silence says when that's been heard.
    private func finishOnceHeard() {
        // By the time it's heard, the next song may have joined and look like the end.
        let failure = failure
        let place = failure == nil && renderer.isStarving ? position(at: framesScheduled)?.time ?? 0 : nil
        let silence = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!, frameCapacity: 64)!
        silence.frameLength = 64
        for channel in 0..<Int(silence.format.channelCount) { silence.floatChannelData![channel].update(repeating: 0, count: 64) }
        node.scheduleBuffer(silence, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.queue.async {
                guard let self, !self.isStopped else { return }
                if let place { self.onStarved?(place) } else { self.onDrained?(failure) }
            }
        }
    }
}
