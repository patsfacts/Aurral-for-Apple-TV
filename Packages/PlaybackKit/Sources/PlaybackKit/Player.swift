import Foundation
import MediaPlayer
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// The app's player: a queue on top of whichever engine is chosen.
@MainActor @Observable
public final class Player {
    public private(set) var queue = PlayQueue() {
        didSet { if queue.items != oldValue.items { revision += 1 } }
    }
    /// Changes when the songs in the queue, or their order, do.
    public private(set) var revision = 0
    public private(set) var state = EngineState.idle
    public private(set) var position = 0.0
    public private(set) var source: SourceInfo?
    /// What the sound is going to, and the rate the system is really running at.
    public private(set) var route = OutputRoute()
    /// Whether that rate is the song's own.
    public private(set) var rates = RateMatch.unknown
    public private(set) var requestedRate: Double?
    public var routeName: String { route.name ?? "" }
    public private(set) var errorMessage: String?

    public private(set) var engineKind: EngineKind
    public private(set) var matchesSourceRate: Bool
    /// Only heard with the custom engine.
    public var settings: AudioSettings {
        didSet {
            guard settings != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(settings), forKey: "audioSettings")
            engine?.apply(settings)
        }
    }
    /// What volume leveling does to this track, in dB.
    public private(set) var levelingGain: Double?

    /// How loud each part of the sound is right now, from low to high, each from
    /// 0 to 1. For drawing, so ask every frame. Nil with Apple's player.
    public var levels: [Float]? { (engine as? CustomEngine)?.levels }

    /// Stops when this track ends, with the next one ready.
    public var stopsAfterTrack = false {
        didSet { if state != .idle, stopsAfterTrack != oldValue { engine?.setNext(upcoming) } }
    }
    private var upcoming: PlaybackItem? { stopsAfterTrack ? nil : queue.following }

    /// Loads artwork for the system's Now Playing display.
    @ObservationIgnored public var artworkLoader: ((String) async -> CGImage?)?

    /// A song has started, or carried on after a pause.
    @ObservationIgnored public var onListening: ((PlaybackItem) -> Void)?
    /// Enough of a song has been heard for it to count as played.
    @ObservationIgnored public var onPlayed: ((PlaybackItem) -> Void)?
    /// Fewer than ten songs are left, so a longer list can add more.
    @ObservationIgnored public var onRunningLow: (() -> Void)?

    /// For tests, which shouldn't be heard.
    @ObservationIgnored var isMuted = false
    @ObservationIgnored private let output = AudioOutput()
    @ObservationIgnored private var rateWatch = RateWatch()
    @ObservationIgnored private var engine: (any PlaybackEngine)?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var counter = PlayCounter()
    @ObservationIgnored private var hasAnnounced = false
    @ObservationIgnored private var pausedByInterruption = false
    @ObservationIgnored private var artwork: (path: String, image: MPMediaItemArtwork)?
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        engineKind = defaults.string(forKey: "engine").flatMap(EngineKind.init) ?? .custom
        matchesSourceRate = defaults.object(forKey: "matchesSourceRate") as? Bool ?? true
        settings = defaults.data(forKey: "audioSettings").flatMap { try? JSONDecoder().decode(AudioSettings.self, from: $0) } ?? AudioSettings()
        output.onInterrupted = { [weak self] in
            guard let self, isPlaying else { return }
            engine?.pause()
            pausedByInterruption = true
        }
        output.onShouldResume = { [weak self] in
            if self?.pausedByInterruption == true { self?.resume() }
        }
        connectRemote()
    }

    public var current: PlaybackItem? { queue.current }
    public var isPlaying: Bool { state == .playing || state == .loading }
    /// A preview can be shorter than the song, so there the file has the last word.
    public var duration: Double { (current?.isPreview == true ? source?.seconds : nil) ?? current?.duration ?? source?.seconds ?? 0 }
    /// Playing a short piece of the song, rather than all of it.
    public var isClip: Bool {
        guard current?.isPreview == true, let seconds = source?.seconds, seconds < 45 else { return false }
        return current?.duration.map { $0 > seconds + 5 } ?? true
    }
    /// Exact to the moment, where `position` is refreshed four times a second.
    /// Not observable, so ask for it on a timer.
    public var currentTime: Double { state == .idle ? 0 : engine?.currentTime ?? position }

    // MARK: Commands

    public func play(_ items: [PlaybackItem], startingAt index: Int = 0, shuffled: Bool = false) {
        guard !items.isEmpty else { return }
        failures = 0
        queue.replace(with: items, startingAt: index, shuffled: shuffled)
        playCurrent()
    }

    /// Adds to the end, without disturbing what's playing.
    public func append(_ items: [PlaybackItem]) {
        guard !items.isEmpty, current != nil else { return }
        let following = queue.following?.id
        queue.append(items)
        if state != .idle, queue.following?.id != following { engine?.setNext(upcoming) }
    }

    /// Forgets songs that were added to keep the music going.
    public func removeAutoplay() { edit { $0.removeUpcoming(where: \.isAutoplay) } }

    /// After the current song, ahead of the rest.
    public func playNext(_ items: [PlaybackItem]) { edit { $0.insertNext(items) } }

    /// Songs still to come only.
    public func remove(_ id: PlaybackItem.ID) { edit { $0.removeUpcoming { $0.id == id } } }

    public func clearUpcoming() { edit { $0.removeUpcoming { _ in true } } }

    public func reorderUpcoming(_ ids: [PlaybackItem.ID]) -> Bool { edit { $0.reorderUpcoming(ids) } }

    /// Changes the queue, and tells the engine only if that affects what's next.
    @discardableResult private func edit<Result>(_ change: (inout PlayQueue) -> Result) -> Result {
        let following = queue.following?.id
        defer { if state != .idle, queue.following?.id != following { engine?.setNext(upcoming) } }
        return change(&queue)
    }

    /// Picks up a whole queue at a moment in one of its songs.
    public func restore(_ queue: PlayQueue, at seconds: Double, paused: Bool = false) {
        guard queue.current != nil else { return }
        failures = 0
        self.queue = queue
        playCurrent(at: seconds, paused: paused)
    }

    public func togglePlayPause() { isPlaying ? pause() : resume() }

    public func pause() {
        pausedByInterruption = false
        engine?.pause()
    }

    public func resume() {
        guard current != nil else { return }
        pausedByInterruption = false
        // After the queue has ended there's nothing loaded to resume.
        guard state != .idle else { return playCurrent() }
        // The session may have been taken away while paused.
        try? output.activate()
        engine?.resume()
    }

    public func next() {
        failures = 0
        if queue.skipForward() { playCurrent() } else { endReached() }
    }

    /// Restarts the track, or goes back one when it has only just begun.
    public func previous() {
        failures = 0
        if position < 3, queue.skipBack() { playCurrent() } else { seek(to: 0) }
    }

    public func jump(to id: PlaybackItem.ID) {
        failures = 0
        if queue.jump(to: id) { playCurrent() }
    }

    public func seek(to seconds: Double) {
        guard current != nil, state != .idle else { return }
        let target = min(max(0, seconds), max(0, duration - 0.5))
        position = target
        engine?.seek(to: target)
        updateNowPlaying()
    }

    public func toggleShuffle() { setShuffled(!queue.isShuffled) }

    public func setShuffled(_ on: Bool) { edit { $0.setShuffled(on) } }

    public func cycleRepeat() {
        queue.repeatMode = switch queue.repeatMode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        if state != .idle { engine?.setNext(upcoming) }
    }

    public func stop() {
        engine?.stop()
        queue = PlayQueue()
        endReached()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Audio settings

    /// Swaps engines in place, so the same moment can be compared on both.
    public func use(_ kind: EngineKind) {
        guard kind != engineKind else { return }
        engineKind = kind
        defaults.set(kind.rawValue, forKey: "engine")
        rebuildEngine()
    }

    public func setMatchesSourceRate(_ on: Bool) {
        guard on != matchesSourceRate else { return }
        matchesSourceRate = on
        defaults.set(on, forKey: "matchesSourceRate")
        rebuildEngine()
    }

    private func rebuildEngine() {
        let wasIdle = state == .idle, wasPaused = state == .paused
        let moment = engine?.currentTime ?? 0
        engine?.onEvent = nil
        engine?.stop()
        engine = nil
        output.request(rate: nil)
        if !wasIdle { playCurrent(at: moment, paused: wasPaused, isNew: false) }
    }

    // MARK: Engine

    private func playCurrent(at seconds: Double = 0, paused: Bool = false, isNew: Bool = true) {
        guard let item = current else { return }
        if isNew { startedSong() }
        errorMessage = nil
        position = seconds
        source = nil
        do {
            try output.activate()
        } catch {
            errorMessage = "Apple TV’s audio isn’t available right now."
            return
        }
        let engine = engine ?? makeEngine()
        self.engine = engine
        engine.play(item, at: seconds, paused: paused)
        engine.setNext(upcoming)
        startTicker()
        updateNowPlaying()
    }

    private func makeEngine() -> any PlaybackEngine {
        let matches: () -> Bool = { [weak self] in self?.matchesSourceRate ?? false }
        let engine: any PlaybackEngine = switch engineKind {
        case .system: SystemEngine(output: output, matchesSourceRate: matches)
        case .custom: CustomEngine(output: output, matchesSourceRate: matches)
        }
        if isMuted { engine.isMuted = true }
        engine.apply(settings)
        engine.onEvent = { [weak self] in self?.handle($0) }
        return engine
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .state(let new):
            state = new
            if new == .paused { hasAnnounced = false }
            if new == .playing { failures = 0 }
        case .advanced:
            guard queue.advance() else { return }
            position = 0
            startedSong()
            engine?.setNext(upcoming)
        case .finished:
            endReached()
            if stopsAfterTrack {
                stopsAfterTrack = false
                _ = queue.skipForward()
            }
        case .failed(let error):
            failures += 1
            let failed = current
            let message = failed?.isPreview == true ? "No preview found for \(failed?.title ?? "this track")"
                : (error as? PlaybackError)?.errorDescription ?? "This track couldn’t be played."
            // Skip a bad file, but don't race through a queue that can't play.
            if failures < min(3, queue.items.count), queue.skipForward() {
                playCurrent()
            } else {
                endReached()
            }
            errorMessage = message
        }
        refresh()
        updateNowPlaying()
    }

    private func startedSong() {
        counter = PlayCounter()
        hasAnnounced = false
        if queue.upNext.count < 10 { onRunningLow?() }
    }

    private func listen() {
        guard let item = current else { return }
        if !hasAnnounced {
            hasAnnounced = true
            onListening?(item)
        }
        // A clip isn't the song, so hearing one isn't playing it.
        if counter.hear(position: position, duration: duration), !isClip { onPlayed?(item) }
    }

    private func endReached() {
        engine?.stop()
        ticker?.cancel()
        state = .idle
        position = 0
        updateNowPlaying()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func refresh() {
        if let engine, state != .idle {
            position = engine.currentTime
            if state == .playing { listen() }
            if source != engine.source { source = engine.source }
            let gain = (engine as? CustomEngine)?.levelingGain
            if gain != levelingGain { levelingGain = gain }
        }
        let newRoute = output.route
        if route != newRoute { route = newRoute }
        let newRates = rateWatch.check(source: source?.sampleRate, output: newRoute.rate, at: .now)
        if rates != newRates { rates = newRates }
        if requestedRate != output.requestedRate { requestedRate = output.requestedRate }
    }

    // MARK: System Now Playing

    private func connectRemote() {
        let remote = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.addTarget { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        on(remote.playCommand) { $0.resume() }
        on(remote.pauseCommand) { $0.pause() }
        on(remote.togglePlayPauseCommand) { $0.togglePlayPause() }
        on(remote.nextTrackCommand) { $0.next() }
        on(remote.previousTrackCommand) { $0.previous() }
        remote.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let item = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPMediaItemPropertyAlbumTitle: item.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let duration = item.duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork, artwork.path == item.artworkPath { info[MPMediaItemPropertyArtwork] = artwork.image }
        center.nowPlayingInfo = info
        center.playbackState = switch state {
        case .playing, .loading: .playing
        case .paused: .paused
        case .idle: .stopped
        }
        loadArtwork(for: item)
    }

    private func loadArtwork(for item: PlaybackItem) {
        #if !os(macOS)
        guard let path = item.artworkPath, artwork?.path != path, let artworkLoader else { return }
        Task {
            guard let image = await artworkLoader(path), current?.artworkPath == path, artwork?.path != path else { return }
            artwork = (path, Self.artwork(from: UIImage(cgImage: image)))
            updateNowPlaying()
        }
        #endif
    }

    #if !os(macOS)
    // The system asks for the image on its own queue, so the closure can't be
    // tied to the main actor.
    nonisolated private static func artwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    #endif
}
