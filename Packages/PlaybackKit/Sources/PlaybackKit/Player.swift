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
    /// Once the music has ended for want of songs, that's what matters.
    public var errorMessage: String? { isWaitingForMore ? supply?.message : problem }
    private var problem: String?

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
        didSet { if engineIsActive, stopsAfterTrack != oldValue { lineUp() } }
    }
    /// How many of the next songs the custom player keeps on this device, so the
    /// music plays on without the server. The next one always is.
    public var songsReady: Int {
        didSet {
            guard songsReady != oldValue else { return }
            defaults.set(songsReady, forKey: "songsReady")
            if engineIsActive { lineUp() }
        }
    }
    /// The next one first.
    private var upcoming: [PlaybackItem] { stopsAfterTrack ? [] : queue.following(max(1, songsReady)) }

    private func lineUp() {
        let songs = upcoming
        engine?.setNext(songs.first)
        engine?.setAhead(Array(songs.dropFirst()))
        onComingUp?(songs)
    }

    /// The last song ended or was skipped, and nobody asked for the music to stop.
    private var ranOut = false

    /// Loads artwork for the system's Now Playing display.
    @ObservationIgnored public var artworkLoader: ((String) async -> CGImage?)?

    /// A song has started, or carried on after a pause.
    @ObservationIgnored public var onListening: ((PlaybackItem) -> Void)?
    /// Enough of a song has been heard for it to count as played.
    @ObservationIgnored public var onPlayed: ((PlaybackItem) -> Void)?
    /// Fewer than ten songs are left, so a longer list can add more.
    @ObservationIgnored public var onRunningLow: (() -> Void)?
    /// These play next, in case there's more to have ready for them than the file.
    @ObservationIgnored public var onComingUp: (([PlaybackItem]) -> Void)?
    /// Play was pressed after the music ended for want of songs. Asks for more right away.
    @ObservationIgnored public var onWantsMore: (() -> Void)?
    /// What keeps new songs from coming, for whoever adds them to say.
    public var supply: Supply?

    /// The server no longer accepts this session.
    @ObservationIgnored public var onSignedOut: (() -> Void)?
    /// Whether the server answers at all. Tells a song that won't play from a
    /// server that's still starting.
    @ObservationIgnored public var isServerUp: (() async -> Bool)?

    /// Waiting for the server before trying the same song again.
    public private(set) var isReconnecting = false

    /// A song that broke off, and where, until it plays again.
    private struct Setback {
        var position: Double
        /// Where it first broke off. Getting well past there means it's over.
        let origin: Double
        var tries = 0
        /// How many of those the server was there for.
        var hiccups = 0
        let since = ContinuousClock.now
        /// Being tried again, rather than waiting.
        var isTrying = false
    }
    @ObservationIgnored private var setback: Setback?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var wantsPause = false
    /// Where to begin, while the system gets the audio ready.
    @ObservationIgnored private var opening: (position: Double, start: Task<Void, Never>)?
    @ObservationIgnored private var resuming: Task<Void, Never>?
    /// How long to wait for the server before leaving it to the listener, and
    /// between tries. Changed for tests.
    @ObservationIgnored public var patience = Duration.seconds(300)
    @ObservationIgnored var retryDelays = [1.0, 2, 4, 8]

    /// For tests, which shouldn't be heard.
    @ObservationIgnored public var isMuted = false
    /// Not private, so a test can be slow to get the audio ready.
    @ObservationIgnored let output = AudioOutput()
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
        songsReady = defaults.object(forKey: "songsReady") as? Int ?? 3
        settings = defaults.data(forKey: "audioSettings").flatMap { try? JSONDecoder().decode(AudioSettings.self, from: $0) } ?? AudioSettings()
        output.onInterrupted = { [weak self] in
            guard let self, isPlaying else { return }
            pause()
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
    public var currentTime: Double { state == .idle ? 0 : waitingPosition ?? engine?.currentTime ?? position }
    /// Where to carry on from, while nothing is loaded.
    private var waitingPosition: Double? { opening?.position ?? setback.flatMap { $0.isTrying ? nil : $0.position } }
    /// The music ended only because no more songs could be had, so it goes on once
    /// there are. Pausing or choosing something else ends that.
    public var isWaitingForMore: Bool { ranOut && supply != nil }
    /// The engine has something to follow on from.
    private var engineIsActive: Bool { state != .idle && waitingPosition == nil }

    // MARK: Commands

    public func play(_ items: [PlaybackItem], startingAt index: Int = 0, shuffled: Bool = false) {
        guard !items.isEmpty else { return }
        failures = 0
        queue.replace(with: items, startingAt: index, shuffled: shuffled)
        playCurrent()
    }

    /// Adds to the end, without disturbing what's playing. If the queue ran out
    /// before they came, `carryingOn` starts them.
    public func append(_ items: [PlaybackItem], carryingOn: Bool = false) {
        guard !items.isEmpty, current != nil else { return }
        let before = upcoming
        queue.append(items)
        if carryingOn, ranOut { return next() }
        if engineIsActive, upcoming != before { lineUp() }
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
        let before = upcoming
        defer { if engineIsActive, upcoming != before { lineUp() } }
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
        wantsPause = true
        ranOut = false
        guard waitingPosition == nil else { return waitForListener() }
        if resuming != nil {
            stopResuming()
            state = .paused
            return updateNowPlaying()
        }
        engine?.pause()
    }

    public func resume() {
        guard current != nil else { return }
        pausedByInterruption = false
        // After the queue has ended there's nothing loaded to resume.
        guard state != .idle else {
            if isWaitingForMore, let onWantsMore { onWantsMore() } else { playCurrent() }
            return
        }
        wantsPause = false
        if let waitingPosition { return playCurrent(at: waitingPosition, isNew: false) }
        guard resuming == nil else { return }
        guard state == .paused else { return engine?.resume() ?? () }
        // The audio may have been taken away while paused.
        state = .loading
        resuming = Task { [weak self, output] in
            try? await output.activate()
            guard let self, !Task.isCancelled else { return }
            resuming = nil
            engine?.resume()
        }
        updateNowPlaying()
    }

    private func stopResuming() {
        resuming?.cancel()
        resuming = nil
    }

    /// For sound that isn't in the queue, such as the music quiz.
    public static func prepareAudio() async { try? await AudioOutput.takeAudio() }

    public func next() {
        failures = 0
        if queue.skipForward() { playCurrent() } else {
            endReached()
            ranOut = true
        }
    }

    /// Restarts the track, or goes back one when it has only just begun.
    public func previous() {
        failures = 0
        // The one that ended, as Play asks for more.
        if isWaitingForMore { return playCurrent() }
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
        opening?.position = target
        if waitingPosition != nil { setback?.position = target } else { engine?.seek(to: target) }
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
        if engineIsActive { lineUp() }
    }

    public func stop() {
        engine?.stop()
        problem = nil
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
        let moment = currentTime
        engine?.onEvent = nil
        engine?.stop()
        engine = nil
        output.request(rate: nil)
        if !wasIdle { playCurrent(at: moment, paused: wasPaused, isNew: false) }
    }

    // MARK: Engine

    private func playCurrent(at seconds: Double = 0, paused: Bool = false, isNew: Bool = true, isRetry: Bool = false) {
        guard let item = current else { return }
        ranOut = false
        if isNew { startedSong() }
        if isRetry { setback?.isTrying = true } else {
            forgetSetback()
            problem = nil
        }
        wantsPause = paused
        position = seconds
        source = nil
        stopResuming()
        opening?.start.cancel()
        opening = nil
        // While something plays, the audio is still ours.
        guard state != .playing else { return begin(item, at: seconds) }
        opening = (seconds, Task { [weak self, output] in
            do {
                try await output.activate()
            } catch {
                if !Task.isCancelled { self?.waitForListener("Apple TV’s audio isn’t available right now.") }
                return
            }
            // The listener may have moved to another place by now.
            guard let self, !Task.isCancelled, let place = opening?.position else { return }
            opening = nil
            begin(item, at: place)
        })
        // Whatever it was still busy with.
        engine?.pause()
        state = .loading
        startTicker()
        updateNowPlaying()
    }

    private func begin(_ item: PlaybackItem, at seconds: Double) {
        let engine = engine ?? makeEngine()
        self.engine = engine
        engine.play(item, at: seconds, paused: wantsPause)
        lineUp()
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
        // About the song before.
        guard opening == nil else { return }
        switch event {
        case .state(let new):
            state = new
            if new == .paused { hasAnnounced = false }
            if new == .playing { failures = 0 }
            if new != .loading, isReconnecting {
                isReconnecting = false
                problem = nil
            }
        case .advanced:
            guard queue.advance() else { return }
            problem = nil
            position = 0
            forgetSetback()
            startedSong()
            lineUp()
        case .finished:
            endReached()
            if stopsAfterTrack {
                stopsAfterTrack = false
                _ = queue.skipForward()
            } else {
                ranOut = true
            }
        case .failed(let error): failed(error)
        }
        refresh()
        updateNowPlaying()
    }

    private func failed(_ error: Error) {
        switch Trouble(error) {
        case .away: comeBack(isAway: true)
        case .hiccup: comeBack(isAway: false)
        case .signedOut:
            setback = Setback(position: position, origin: position)
            waitForListener((error as? PlaybackError)?.errorDescription)
            onSignedOut?()
        case .song: skip(error)
        }
    }

    // MARK: When the server is away

    /// Keeps the song and the place in it, and tries again in a moment.
    private func comeBack(isAway: Bool) {
        var setback = setback ?? Setback(position: position, origin: position)
        setback.position = position
        setback.isTrying = false
        setback.tries += 1
        self.setback = setback
        guard !wantsPause else { return waitForListener("Can’t reach the server. Press Play to try again.") }
        state = .loading
        isReconnecting = true
        problem = "Can’t reach the server. Trying again…"
        retry?.cancel()
        retry = Task { [weak self, tries = setback.tries, retryDelays] in
            try? await Task.sleep(for: .seconds(retryDelays[min(tries, retryDelays.count) - 1]))
            guard let self, !Task.isCancelled else { return }
            if !isAway {
                let isUp = await isServerUp?() ?? true
                guard !Task.isCancelled else { return }
                if isUp { self.setback?.hiccups += 1 }
                // The server is fine but this song isn't.
                if let setback = self.setback, setback.hiccups > 3 { return skip(PlaybackError.unreadable) }
            }
            guard ContinuousClock.now - setback.since < patience || tries == 1 else {
                return waitForListener("Can’t reach the server. Press Play to try again.")
            }
            playCurrent(at: self.setback?.position ?? 0, isNew: false, isRetry: true)
        }
    }

    /// Paused in place, with nothing loaded. Play tries again.
    private func waitForListener(_ message: String? = nil) {
        retry?.cancel()
        opening?.start.cancel()
        isReconnecting = false
        setback?.isTrying = false
        problem = message
        state = .paused
        hasAnnounced = false
        updateNowPlaying()
    }

    private func forgetSetback() {
        retry?.cancel()
        retry = nil
        setback = nil
        if isReconnecting { problem = nil }
        isReconnecting = false
    }

    /// Skips a bad file, but doesn't race through a queue that can't play.
    private func skip(_ error: Error) {
        failures += 1
        let failed = current
        let message = failed?.isPreview == true ? "No preview found for \(failed?.title ?? "this track")" : Self.describe(error, for: failed?.title ?? "")
        if failures < min(3, queue.items.count), queue.skipForward() {
            playCurrent()
        } else {
            endReached()
        }
        problem = message
    }

    /// By the time it's read, another song is on, so it says which one it's about.
    static func describe(_ error: Error, for title: String) -> String {
        let error = error as? PlaybackError ?? .unreadable, title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return error.errorDescription ?? "" }
        // Short enough for one line.
        let name = "“\(title.count > 40 ? title.prefix(39).trimmingCharacters(in: .whitespaces) + "…" : title)”"
        return switch error {
        case .http(404): "Aurral couldn’t find \(name)."
        case .http(let status): "The server couldn’t send \(name) (\(status))."
        case .unreadable: "\(name) couldn’t be played."
        }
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
        ranOut = false
        forgetSetback()
        stopResuming()
        opening?.start.cancel()
        opening = nil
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
            position = currentTime
            if state == .playing {
                listen()
                // About a song that was skipped, and this one plays fine.
                if problem != nil, setback == nil, counter.heard >= 10 { problem = nil }
                if let setback, position > setback.origin + 5 || position < setback.origin { forgetSetback() }
            }
            if opening == nil, source != engine.source { source = engine.source }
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
