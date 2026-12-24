import Testing
@testable import PlaybackKit

@Suite struct PlayCounterTests {
    /// Listens from `start` to `end`, and says where it counted.
    private func listen(_ counter: inout PlayCounter, from start: Double, to end: Double, duration: Double) -> [Double] {
        stride(from: start, through: end, by: 0.25).filter { counter.hear(position: $0, duration: duration) }
    }

    @Test func countsOnceAtHalfway() {
        var counter = PlayCounter()
        #expect(listen(&counter, from: 0, to: 200, duration: 200) == [100])
    }

    @Test func longSongsCountAfterFourMinutes() {
        var counter = PlayCounter()
        #expect(listen(&counter, from: 0, to: 600, duration: 1200) == [240])
    }

    @Test func seekingIsNotListening() {
        var counter = PlayCounter()
        #expect(listen(&counter, from: 0, to: 10, duration: 200).isEmpty)
        #expect(listen(&counter, from: 150, to: 200, duration: 200).isEmpty)
        #expect(listen(&counter, from: 0, to: 50, duration: 200) == [40])
    }

    @Test func veryShortSongsNeverCount() {
        var counter = PlayCounter()
        #expect(listen(&counter, from: 0, to: 30, duration: 30).isEmpty)
    }
}
