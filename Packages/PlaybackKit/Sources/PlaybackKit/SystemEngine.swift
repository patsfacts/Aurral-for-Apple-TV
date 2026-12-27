import AVFoundation

/// Apple's player. The baseline the custom engine has to beat.
@MainActor
final class SystemEngine: PlaybackEngine {
    var onEvent: ((EngineEvent) -> Void)?
    private(set) var source: SourceInfo?
    /// For tests, which shouldn't be heard.
    var isMuted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }

    private let output: AudioOutput
    private let matchesSourceRate: () -> Bool
    private let player = AVQueuePlayer()
    private var observations: [NSKeyValueObservation] = []
    private var itemObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var currentItem: AVPlayerItem?
    private var next: (media: AVPlayerItem, item: PlaybackItem)?
    private var nextObservation: NSKeyValueObservation?
    /// Set when `next` can't be played. The queue player would stop there.
    private var nextError: Error?
    private var wantsToPlay = false
    /// Where to turn if the current item can't be fetched. Nil once it's been tried.
    private var fallback: URL?
    private var nextFallback: URL?
    private var patience = 30.0
    /// The last moment heard, which a failed item forgets.
    private var lastTime = 0.0
    private var watchdog: Task<Void, Never>?
    private var retryingNext: Task<Void, Never>?

    init(output: AudioOutput, matchesSourceRate: @escaping () -> Bool) {
        self.output = output
        self.matchesSourceRate = matchesSourceRate
        player.actionAtItemEnd = .advance
        observations = [
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                Task { @MainActor in self?.reportState() }
            },
            player.observe(\.currentItem) { [weak self] _, _ in
                Task { @MainActor in self?.currentItemChanged() }
            },
        ]
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let ended = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, let ended, ended === self.currentItem else { return }
                if let error = self.nextError {
                    let missed = self.next
                    self.clearNext()
                    self.currentItem = missed?.media
                    self.source = nil
                    self.lastTime = 0
                    self.onEvent?(.advanced)
                    if let missed { self.report(error, on: missed.media, from: missed.item.streamURL) }
                } else if self.next == nil {
                    self.onEvent?(.finished)
                }
            }
        }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    var currentTime: Double {
        guard let currentItem, currentItem.status == .readyToPlay, player.currentItem === currentItem else { return lastTime }
        let seconds = player.currentTime().seconds
        if seconds.isFinite { lastTime = max(0, seconds) }
        return lastTime
    }

    func play(_ item: PlaybackItem, at seconds: Double, paused: Bool) {
        clearNext()
        currentItem = nil
        player.pause()
        player.removeAllItems()
        if matchesSourceRate(), let rate = item.sampleRate { output.request(rate: rate) }
        let media = AVPlayerItem(url: item.streamURL)
        currentItem = media
        source = nil
        wantsToPlay = !paused
        fallback = item.fallback?.url
        patience = item.fileRequest.timeoutInterval
        lastTime = seconds
        player.insert(media, after: nil)
        observe(media)
        if seconds > 0 { player.seek(to: CMTime(seconds: seconds, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) }
        if !paused { player.play() }
        reportState()
    }

    func setNext(_ item: PlaybackItem?) {
        if let item, next?.item.id == item.id { return }
        if let next { player.remove(next.media) }
        clearNext()
        guard let item else { return }
        lineUp(item, from: item.streamURL, fallback: item.fallback?.url)
    }

    private func lineUp(_ item: PlaybackItem, from url: URL, fallback: URL?) {
        guard let currentItem else { return }
        let media = AVPlayerItem(url: url)
        next = (media, item)
        nextFallback = fallback
        player.insert(media, after: currentItem)
        nextObservation = media.observe(\.status, options: [.new]) { [weak self] media, _ in
            Task { @MainActor in
                guard let self, media.status == .failed, media === self.next?.media, media !== self.player.currentItem else { return }
                self.player.remove(media)
                if let fallback = self.nextFallback {
                    self.lineUp(item, from: fallback, fallback: nil)
                } else {
                    self.nextError = media.error ?? PlaybackError.unreadable
                    self.retryNext(item, media)
                }
            }
        }
    }

    /// There's a whole song's time to get it, if the server is only away.
    private func retryNext(_ item: PlaybackItem, _ media: AVPlayerItem) {
        retryingNext = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                let problem = await Trouble.check(item.streamURL)
                guard let self, !Task.isCancelled, media === self.next?.media else { return }
                if let problem {
                    guard [.away, .hiccup].contains(Trouble(problem)) else { return }
                    continue
                }
                guard Self.isFromNetwork(self.nextError) else { return }
                self.clearNext()
                return self.lineUp(item, from: item.streamURL, fallback: item.fallback?.url)
            }
        }
    }

    private static func isFromNetwork(_ error: Error?) -> Bool {
        var error = error as NSError?
        while let found = error {
            if found.domain == NSURLErrorDomain { return true }
            error = found.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// Finds out what's behind a failure before passing it on.
    private func report(_ error: Error, on media: AVPlayerItem, from url: URL) {
        watchdog?.cancel()
        onEvent?(.state(.loading))
        Task { [weak self] in
            let problem = await Trouble.check(url)
            guard let self, media === self.currentItem else { return }
            self.currentItem = nil
            self.itemObservation = nil
            self.onEvent?(.failed(problem ?? (Self.isFromNetwork(error) ? URLError(.networkConnectionLost) : PlaybackError.unreadable)))
        }
    }

    /// AVPlayer can wait for a silent server forever.
    private func watchForSilence() {
        watchdog?.cancel()
        guard wantsToPlay, player.timeControlStatus != .playing, let media = currentItem else { return }
        watchdog = Task { [weak self, patience] in
            try? await Task.sleep(for: .seconds(patience))
            guard let self, !Task.isCancelled, media === self.currentItem, self.wantsToPlay, self.player.timeControlStatus != .playing else { return }
            self.failed(media)
        }
    }

    private func clearNext() {
        retryingNext?.cancel()
        retryingNext = nil
        next = nil
        nextObservation = nil
        nextFallback = nil
        nextError = nil
    }

    func pause() {
        wantsToPlay = false
        player.pause()
        reportState()
    }

    func resume() {
        wantsToPlay = true
        player.play()
        reportState()
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        clearNext()
        watchdog?.cancel()
        currentItem = nil
        itemObservation = nil
        source = nil
        lastTime = 0
        wantsToPlay = false
        player.pause()
        player.removeAllItems()
    }

    private func currentItemChanged() {
        guard let next, player.currentItem === next.media else { return }
        // A song that broke off is dropped by the queue. It isn't over.
        if let broken = currentItem, broken.status == .failed { return failed(broken) }
        currentItem = next.media
        fallback = nextFallback
        patience = next.item.fileRequest.timeoutInterval
        lastTime = 0
        if matchesSourceRate(), let rate = next.item.sampleRate { output.request(rate: rate) }
        clearNext()
        source = nil
        observe(next.media)
        onEvent?(.advanced)
    }

    private func observe(_ media: AVPlayerItem) {
        itemObservation = media.observe(\.status, options: [.initial, .new]) { [weak self] media, _ in
            Task { @MainActor in
                guard let self, media === self.currentItem else { return }
                switch media.status {
                case .failed: self.failed(media)
                case .readyToPlay: await self.readSource(of: media)
                default: break
                }
            }
        }
    }

    private func failed(_ media: AVPlayerItem) {
        guard let url = fallback else {
            let address = (media.asset as? AVURLAsset)?.url
            let error = media.error ?? URLError(.timedOut)
            _ = currentTime
            clearNext()
            itemObservation = nil
            player.removeAllItems()
            if let address { report(error, on: media, from: address) } else { onEvent?(.failed(error)) }
            return
        }
        fallback = nil
        // The queue may have dropped the failed one already, along with what follows it.
        let following = next?.item
        clearNext()
        player.removeAllItems()
        let media = AVPlayerItem(url: url)
        currentItem = media
        player.insert(media, after: nil)
        observe(media)
        setNext(following)
        if wantsToPlay { player.play() }
        reportState()
    }

    private func readSource(of media: AVPlayerItem) async {
        guard let track = try? await media.asset.loadTracks(withMediaType: .audio).first,
              let description = try? await track.load(.formatDescriptions).first?.audioStreamBasicDescription,
              media === currentItem
        else { return }
        let seconds = (try? await media.asset.load(.duration).seconds).flatMap { $0.isFinite ? $0 : nil }
        guard media === currentItem else { return }
        source = SourceInfo(description, bitDepth: SourceInfo.bitDepth(description), seconds: seconds)
    }

    private func reportState() {
        guard currentItem != nil else { return }
        if !wantsToPlay {
            onEvent?(.state(.paused))
        } else {
            onEvent?(.state(player.timeControlStatus == .playing ? .playing : .loading))
        }
        watchForSilence()
    }
}
