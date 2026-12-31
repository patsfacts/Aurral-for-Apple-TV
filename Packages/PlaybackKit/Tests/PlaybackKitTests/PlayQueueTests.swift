import Foundation
import Testing
@testable import PlaybackKit

private func items(_ count: Int) -> [PlaybackItem] {
    let url = URL(string: "http://localhost/x")!
    return (0..<count).map {
        PlaybackItem(mediaKey: "\($0)", title: "\($0)", artist: "", album: "", albumID: "", artworkPath: nil, duration: nil,
                     sampleRate: nil, fileExtension: "flac", fileRequest: URLRequest(url: url), streamURL: url)
    }
}

@Suite struct PlayQueueTests {
    @Test func stopsAtTheEnd() {
        var queue = PlayQueue()
        queue.replace(with: items(2), startingAt: 1)
        #expect(queue.following == nil)
        let moved1 = queue.advance()
        #expect(!moved1)
        #expect(queue.current?.title == "1")
    }

    @Test func repeatAllWraps() {
        var queue = PlayQueue()
        queue.replace(with: items(2), startingAt: 1)
        queue.repeatMode = .all
        let moved2 = queue.advance()
        #expect(moved2)
        #expect(queue.current?.title == "0")
        let moved3 = queue.skipBack()
        #expect(moved3)
        #expect(queue.current?.title == "1")
    }

    @Test func knowsWhatFollows() {
        var queue = PlayQueue()
        #expect(queue.following(3).isEmpty)
        queue.replace(with: items(4), startingAt: 1)
        #expect(queue.following(1) == [queue.items[2]] && queue.following(5) == Array(queue.items[2...3]))
        queue.repeatMode = .all
        #expect(queue.following(3) == [queue.items[2], queue.items[3], queue.items[0]] && queue.following(9).count == 4)
        queue.repeatMode = .one
        #expect(queue.following(3) == [queue.items[1]])
        for mode in RepeatMode.allCases {
            queue.repeatMode = mode
            #expect(queue.following(1).first == queue.following)
        }
    }

    @Test func repeatOneHoldsUntilSkipped() {
        var queue = PlayQueue()
        queue.replace(with: items(3))
        queue.repeatMode = .one
        let moved4 = queue.advance()
        #expect(moved4)
        #expect(queue.current?.title == "0")
        let moved5 = queue.skipForward()
        #expect(moved5)
        #expect(queue.current?.title == "1")
    }

    @Test func shuffleKeepsTheCurrentTrackAndUnshuffleRestoresOrder() {
        var queue = PlayQueue()
        queue.replace(with: items(20), startingAt: 7)
        queue.setShuffled(true)
        #expect(queue.current?.title == "7" && queue.index == 0 && queue.items.count == 20)
        #expect(Set(queue.items.map(\.title)).count == 20)
        queue.setShuffled(false)
        #expect(queue.items.map(\.title) == (0..<20).map(String.init) && queue.index == 7)
    }

    @Test func addedSongsSurviveUnshuffling() {
        var queue = PlayQueue()
        let all = items(6)
        queue.replace(with: Array(all.prefix(3)), startingAt: 2)
        #expect(queue.following == nil)
        queue.append(Array(all.suffix(3)))
        #expect(queue.following?.title == "3")
        queue.setShuffled(true)
        queue.setShuffled(false)
        #expect(queue.items.map(\.title) == (0..<6).map(String.init) && queue.index == 2)
    }

    @Test func emptyQueueIsSafe() {
        var queue = PlayQueue()
        queue.repeatMode = .all
        let moved6 = queue.advance()
        #expect(!moved6)
        let moved7 = queue.skipForward()
        #expect(!moved7)
        let moved8 = queue.skipBack()
        #expect(!moved8)
        queue.setShuffled(true)
        #expect(queue.current == nil)
    }
}

struct AutoplayTests {
    private func item(_ title: String, isAutoplay: Bool = false) -> PlaybackItem {
        PlaybackItem(mediaKey: title, title: title, artist: "", album: "", albumID: "", artworkPath: nil, duration: nil, sampleRate: nil, fileExtension: "",
                     fileRequest: URLRequest(url: URL(string: "x:")!), streamURL: URL(string: "x:")!, isAutoplay: isAutoplay)
    }

    @Test func dropsOnlyWhatIsStillToCome() {
        var queue = PlayQueue()
        queue.replace(with: [item("A")])
        queue.append([item("B", isAutoplay: true), item("C", isAutoplay: true)])
        let moved = queue.advance()
        #expect(moved)
        queue.append([item("D")])
        queue.removeUpcoming(where: \.isAutoplay)
        #expect(queue.items.map(\.title) == ["A", "B", "D"] && queue.current?.title == "B")
        queue.setShuffled(true)
        queue.setShuffled(false)
        #expect(queue.items.map(\.title) == ["A", "B", "D"])
    }

    @Test func playsNextAndReorders() {
        let all = items(6)
        var queue = PlayQueue()
        queue.replace(with: Array(all[0..<4]), startingAt: 1)
        queue.insertNext(Array(all[4...]))
        #expect(queue.items.map(\.title) == ["0", "1", "4", "5", "2", "3"])
        let moved = queue.reorderUpcoming([all[3], all[2], all[5], all[4]].map(\.id))
        #expect(moved && queue.items.map(\.title) == ["0", "1", "3", "2", "5", "4"])
        let refused = queue.reorderUpcoming([all[3].id])
        #expect(!refused && queue.items.count == 6)
        queue.setShuffled(true)
        queue.setShuffled(false)
        #expect(queue.items.map(\.title) == ["0", "1", "3", "2", "5", "4"])
    }

    @Test func picksUpAShuffledQueue() {
        let all = items(3)
        var queue = PlayQueue([all[2], all[0], all[1]], original: all, index: 1, isShuffled: true, repeatMode: .all)
        #expect(queue.current?.title == "0" && queue.following?.title == "1")
        queue.setShuffled(false)
        #expect(queue.items.map(\.title) == ["0", "1", "2"] && queue.current?.title == "0")
    }
}
