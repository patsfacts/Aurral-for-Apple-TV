import Foundation

public enum RepeatMode: String, CaseIterable, Sendable {
    case off, all, one
}

/// The play order. Pure value logic, so it can be tested without audio.
public struct PlayQueue: Equatable, Sendable {
    public private(set) var items: [PlaybackItem] = []
    public private(set) var index = 0
    public private(set) var isShuffled = false
    public var repeatMode = RepeatMode.off
    private var originalOrder: [PlaybackItem] = []

    public init() {}

    /// A queue from somewhere else, picked up where it was. `original` is the
    /// order to return to when shuffle is turned off.
    public init(_ items: [PlaybackItem], original: [PlaybackItem]? = nil, index: Int, isShuffled: Bool = false, repeatMode: RepeatMode = .off) {
        self.items = items
        self.index = items.indices.contains(index) ? index : 0
        self.isShuffled = isShuffled
        self.repeatMode = repeatMode
        originalOrder = original ?? items
    }

    public var current: PlaybackItem? { items.indices.contains(index) ? items[index] : nil }
    public var upNext: ArraySlice<PlaybackItem> { items.dropFirst(index + 1) }

    /// What plays when the current item ends by itself.
    public var following: PlaybackItem? {
        guard let current else { return nil }
        if repeatMode == .one { return current }
        if index + 1 < items.count { return items[index + 1] }
        return repeatMode == .all ? items.first : nil
    }

    /// What plays after the current item, up to `count` of them.
    func following(_ count: Int) -> [PlaybackItem] {
        guard repeatMode == .off else {
            guard repeatMode == .all else { return current.map { [$0] } ?? [] }
            return Array((items.dropFirst(index + 1) + items.prefix(index + 1)).prefix(count))
        }
        return Array(upNext.prefix(count))
    }

    public mutating func replace(with newItems: [PlaybackItem], startingAt start: Int = 0, shuffled: Bool = false) {
        originalOrder = newItems
        items = newItems
        index = newItems.indices.contains(start) ? start : 0
        isShuffled = false
        if shuffled {
            items.shuffle()
            index = 0
            isShuffled = true
        }
    }

    public mutating func append(_ newItems: [PlaybackItem]) {
        items += newItems
        originalOrder += newItems
    }

    /// Straight after the current song.
    public mutating func insertNext(_ newItems: [PlaybackItem]) {
        guard let current else { return }
        items.insert(contentsOf: newItems, at: index + 1)
        originalOrder.insert(contentsOf: newItems, at: (originalOrder.firstIndex { $0.id == current.id } ?? index) + 1)
    }

    /// Everything still to come, in a new order. Nothing happens if the lists
    /// don't hold the same songs.
    public mutating func reorderUpcoming(_ ids: [PlaybackItem.ID]) -> Bool {
        let known = Dictionary(uniqueKeysWithValues: upNext.map { ($0.id, $0) })
        let ordered = ids.compactMap { known[$0] }
        guard Set(ids).count == known.count, ordered.count == known.count else { return false }
        items.replaceSubrange((index + 1)..., with: ordered)
        if !isShuffled { originalOrder = items }
        return true
    }

    /// Drops songs that haven't been reached yet.
    public mutating func removeUpcoming(where matches: (PlaybackItem) -> Bool) {
        let gone = Set(upNext.filter(matches).map(\.id))
        guard !gone.isEmpty else { return }
        items.removeAll { gone.contains($0.id) }
        originalOrder.removeAll { gone.contains($0.id) }
    }

    /// Moves to `following`. Returns false, and stays put, at the end.
    public mutating func advance() -> Bool {
        guard following != nil else { return false }
        if repeatMode != .one { index = index + 1 < items.count ? index + 1 : 0 }
        return true
    }

    /// The Next button, which leaves the current item even when repeating one.
    public mutating func skipForward() -> Bool {
        if index + 1 < items.count {
            index += 1
        } else if repeatMode != .off, !items.isEmpty {
            index = 0
        } else {
            return false
        }
        return true
    }

    public mutating func skipBack() -> Bool {
        if index > 0 {
            index -= 1
        } else if repeatMode != .off, !items.isEmpty {
            index = items.count - 1
        } else {
            return false
        }
        return true
    }

    public mutating func jump(to id: PlaybackItem.ID) -> Bool {
        guard let target = items.firstIndex(where: { $0.id == id }) else { return false }
        index = target
        return true
    }

    /// The current item keeps playing. Turning shuffle off carries on from its
    /// place in the original order.
    public mutating func setShuffled(_ on: Bool) {
        guard on != isShuffled, let current else { return }
        isShuffled = on
        if on {
            items = [current] + items.filter { $0.id != current.id }.shuffled()
            index = 0
        } else {
            items = originalOrder
            index = items.firstIndex { $0.id == current.id } ?? 0
        }
    }
}
