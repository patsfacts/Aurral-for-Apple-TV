import Observation
import PlaybackKit
import SwiftUI

/// Pauses the music later, for falling asleep to.
@Observable
final class SleepTimer {
    private(set) var ends: Date?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let player: Player

    init(player: Player) { self.player = player }

    var isOn: Bool { ends != nil || player.stopsAfterTrack }

    func start(minutes: Int) {
        cancel()
        ends = .now.addingTimeInterval(Double(minutes) * 60)
        waiting = Task {
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled else { return }
            player.pause()
            ends = nil
        }
    }

    func stopAfterTrack() {
        cancel()
        player.stopsAfterTrack = true
    }

    func cancel() {
        waiting?.cancel()
        ends = nil
        player.stopsAfterTrack = false
    }

    func label(at now: Date) -> String {
        if player.stopsAfterTrack { return "After this track" }
        guard let ends else { return "Off" }
        // A clock that ticks once a minute can be behind.
        return "\(max(1, Int((ends.timeIntervalSince(max(now, .now)) / 60).rounded(.up)))) min"
    }
}
