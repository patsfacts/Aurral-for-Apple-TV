import Foundation

public enum EngineKind: String, CaseIterable, Sendable, Identifiable {
    /// AVQueuePlayer: streams, and leaves everything to the system.
    case system
    /// AVAudioEngine: our own downloading, decoding, joining and resampling.
    case custom
    public var id: Self { self }
}

public enum EngineState: Equatable, Sendable {
    case idle, loading, playing, paused
}

enum EngineEvent {
    case state(EngineState)
    /// The item given to `setNext` is now the one playing.
    case advanced
    case finished
    case failed(Error)
}

@MainActor
protocol PlaybackEngine: AnyObject {
    var onEvent: ((EngineEvent) -> Void)? { get set }
    var currentTime: Double { get }
    var source: SourceInfo? { get }
    var isMuted: Bool { get set }
    func play(_ item: PlaybackItem, at seconds: Double, paused: Bool)
    /// Lines up what follows without a gap. Replaces any earlier choice.
    func setNext(_ item: PlaybackItem?)
    /// What follows after that, to have ready in case the server goes away.
    func setAhead(_ items: [PlaybackItem])
    func pause()
    func resume()
    func seek(to seconds: Double)
    func stop()
    /// Takes effect straight away. Engines that can't do these ignore them.
    func apply(_ settings: AudioSettings)
}

extension PlaybackEngine {
    func apply(_ settings: AudioSettings) {}
    func setAhead(_ items: [PlaybackItem]) {}
}
