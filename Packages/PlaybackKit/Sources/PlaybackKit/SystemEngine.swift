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
    private var wantsToPlay = false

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
                guard let self, let ended, ended === self.currentItem, self.next == nil else { return }
                self.onEvent?(.finished)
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
        next = nil
        currentItem = nil
        player.pause()
        player.removeAllItems()
        if matchesSourceRate(), let rate = item.sampleRate { output.request(rate: rate) }
        let media = AVPlayerItem(url: item.streamURL)
        currentItem = media
        source = nil
        wantsToPlay = !paused
        player.insert(media, after: nil)
        observe(media)
        if seconds > 0 { player.seek(to: CMTime(seconds: seconds, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) }
        if !paused { player.play() }
        reportState()
    }

    func setNext(_ item: PlaybackItem?) {
        if let item, next?.item.id == item.id { return }
        if let next { player.remove(next.media) }
        next = nil
        guard let item, let currentItem else { return }
        let media = AVPlayerItem(url: item.streamURL)
        next = (media, item)
        player.insert(media, after: currentItem)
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
        next = nil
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
        if matchesSourceRate(), let rate = next.item.sampleRate { output.request(rate: rate) }
        self.next = nil
        source = nil
        observe(next.media)
        onEvent?(.advanced)
    }

    private func observe(_ media: AVPlayerItem) {
        itemObservation = media.observe(\.status, options: [.initial, .new]) { [weak self] media, _ in
            Task { @MainActor in
                guard let self, media === self.currentItem else { return }
                switch media.status {
                case .failed: self.onEvent?(.failed(media.error ?? PlaybackError.unreadable))
                case .readyToPlay: await self.readSource(of: media)
                default: break
                }
            }
        }
    }

    private func readSource(of media: AVPlayerItem) async {
        guard let track = try? await media.asset.loadTracks(withMediaType: .audio).first,
              let description = try? await track.load(.formatDescriptions).first?.audioStreamBasicDescription,
              media === currentItem
        else { return }
        source = SourceInfo(description, bitDepth: SourceInfo.bitDepth(description))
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
