import AVFAudio
import os

/// The shared audio session: asks for a sample rate, and reports what we got.
@MainActor
final class AudioOutput {
    /// Something else took the audio.
    var onInterrupted: (() -> Void)?
    /// The system suggests carrying on after an interruption.
    var onShouldResume: (() -> Void)?
    private(set) var requestedRate: Double?
    private var observers: [NSObjectProtocol] = []
    /// Changed for tests.
    var getReady: @Sendable () async throws -> Void = AudioOutput.takeAudio

    #if os(macOS)
    // macOS has no audio session. This exists so the package can be tested there.
    var actualRate: Double { 48000 }
    var route: OutputRoute { OutputRoute(rate: actualRate, channels: 2) }
    func activate() async throws { try await getReady() }
    @concurrent static func takeAudio() async throws {}
    func request(rate: Double?) { requestedRate = rate }
    #else
    private let session = AVAudioSession.sharedInstance()
    var actualRate: Double { session.sampleRate }
    private var logged = ""

    /// What's connected now. Writes it to the log when it's new, to find out
    /// what each kind of connection really reports.
    var route: OutputRoute {
        let ports = session.currentRoute.outputs
        let route = OutputRoute(rate: session.sampleRate, channels: session.outputNumberOfChannels, ports: ports.map { .init(name: $0.portName, connection: Self.connection($0.portType)) })
        let names = ports.map { "\($0.portType.rawValue) “\($0.portName)” spatial \($0.isSpatialAudioEnabled)" }.joined(separator: ", ")
        let summary = "\(names); \(session.sampleRate) Hz, \(session.outputNumberOfChannels) of \(session.maximumOutputNumberOfChannels) channels, rendering mode \(session.renderingMode.rawValue)"
        if summary != logged {
            logged = summary
            Logger(subsystem: "xyz.patmcd.aurral-tv", category: "output").notice("Output: \(summary, privacy: .public), latency \(self.session.outputLatency, privacy: .public) s")
        }
        return route
    }

    private static func connection(_ type: AVAudioSession.Port) -> String? {
        switch type {
        case .HDMI: "HDMI"
        case .airPlay: "AirPlay"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: "Bluetooth"
        case .usbAudio: "USB"
        case .displayPort: "DisplayPort"
        case .thunderbolt: "Thunderbolt"
        default: nil
        }
    }

    /// The system can take a while over this, so the screen mustn't wait for it.
    @concurrent static func takeAudio() async throws {
        let session = AVAudioSession.sharedInstance(), began = ContinuousClock.now
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        _ = try await session.activate(options: [])
        Logger(subsystem: "xyz.patmcd.aurral-tv", category: "output").notice("Audio ready in \((ContinuousClock.now - began) / .milliseconds(1), format: .fixed(precision: 0), privacy: .public) ms")
    }

    func activate() async throws {
        try await getReady()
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
