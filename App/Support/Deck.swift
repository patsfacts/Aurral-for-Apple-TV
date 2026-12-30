import AurralKit
import PlaybackKit

/// Whatever the player's screens are showing and controlling: this Apple TV,
/// or another device through Aurral Connect.
protocol Deck: AnyObject {
    var current: PlaybackItem? { get }
    var upNext: [PlaybackItem] { get }
    var isIdle: Bool { get }
    var isPlaying: Bool { get }
    var isShuffled: Bool { get }
    var repeatMode: RepeatMode { get }
    /// Refreshed a few times a second.
    var position: Double { get }
    /// Exact to the moment, but not observable.
    var currentTime: Double { get }
    var duration: Double { get }
    var isClip: Bool { get }
    var errorMessage: String? { get }

    func togglePlayPause()
    func resume()
    func next()
    func previous()
    func seek(to seconds: Double)
    func jump(to id: PlaybackItem.ID)
    func remove(_ id: PlaybackItem.ID)
    /// Every song still to come, in their new order. False when it's not all of them.
    @discardableResult func reorderUpcoming(_ ids: [PlaybackItem.ID]) -> Bool
    func toggleShuffle()
    func cycleRepeat()
}

extension Player: Deck {
    var upNext: [PlaybackItem] { Array(queue.upNext) }
    var isIdle: Bool { state == .idle }
    var isShuffled: Bool { queue.isShuffled }
    var repeatMode: RepeatMode { queue.repeatMode }
}

extension RepeatMode {
    /// Aurral's own players can also repeat part of a song, which is closest to one.
    init(connect: String) { self = connect == "smart" ? .one : RepeatMode(rawValue: connect) ?? .off }
}
