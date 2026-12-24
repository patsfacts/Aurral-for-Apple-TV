import AVFAudio

/// The shared audio session: asks for a sample rate, and reports what we got.
@MainActor
final class AudioOutput {
    /// Something else took the audio.
    var onInterrupted: (() -> Void)?
    /// The system suggests carrying on after an interruption.
    var onShouldResume: (() -> Void)?
    private(set) var requestedRate: Double?
    private var observers: [NSObjectProtocol] = []

    #if os(macOS)
    // macOS has no audio session. This exists so the package can be tested there.
    var actualRate: Double { 48000 }
    var routeName: String { "" }
    func activate() throws {}
    func request(rate: Double?) { requestedRate = rate }
    #else
    private let session = AVAudioSession.sharedInstance()
    var actualRate: Double { session.sampleRate }
    var routeName: String { session.currentRoute.outputs.first?.portName ?? "" }

    func activate() throws {
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try session.setActive(true)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onInterrupted?() }
            },
            center.addObserver(forName: AVAudioSession.resumptionRecommendationNotification, object: nil, queue: .main) { [weak self] note in
                let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
                guard context?.recommendation == .shouldResume else { return }
                MainActor.assumeIsolated { self?.onShouldResume?() }
            },
        ]
    }

    /// A request, not a command: the system may keep its own rate. Nil clears it.
    func request(rate: Double?) {
        requestedRate = rate
        try? session.setPreferredSampleRate(rate ?? 0)
    }
    #endif
}
