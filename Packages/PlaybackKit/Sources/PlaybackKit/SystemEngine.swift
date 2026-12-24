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
                    self.clearNext()
                    self.onEvent?(.advanced)
                    self.onEvent?(.failed(error))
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
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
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
                }
            }
        }
    }

    private func clearNext() {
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
        currentItem = nil
        itemObservation = nil
        source = nil
        wantsToPlay = false
        player.pause()
        player.removeAllItems()
    }

    private func currentItemChanged() {
        guard let next, player.currentItem === next.media else { return }
        currentItem = next.media
        fallback = nextFallback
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
            onEvent?(.failed(media.error ?? PlaybackError.unreadable))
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
    }
}
