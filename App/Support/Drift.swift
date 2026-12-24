import CoreGraphics
import Foundation

/// Where something that glides around the screen is. It turns around at the
/// edges, so nothing stays lit in one place for long.
final class Drift {
    /// What a TV may cut off stays empty.
    private static let area = CGRect(x: 80, y: 60, width: 1760, height: 960)

    private(set) var position: CGPoint?
    private var velocity = CGVector(dx: Bool.random() ? 22 : -22, dy: Bool.random() ? 13 : -13)
    /// How fast it's being brought back inside.
    private var pull = CGVector.zero
    private var last: Date?

    /// Moves on to `now`, for something of this size.
    func advance(to now: Date, size: CGSize) -> CGPoint {
        // After a pause it carries on from where it was.
        let elapsed = min(0.1, max(0, now.timeIntervalSince(last ?? now)))
        last = now
        guard size != .zero else { return position ?? Self.area.origin }
        guard let from = position else { return jump(size: size) }
        let to = CGPoint(x: Self.step(from.x, &velocity.dx, &pull.dx, Self.area.minX, Self.area.maxX - size.width, elapsed),
                         y: Self.step(from.y, &velocity.dy, &pull.dy, Self.area.minY, Self.area.maxY - size.height, elapsed))
        position = to
        return to
    }

    /// Somewhere else, at random.
    @discardableResult func jump(size: CGSize) -> CGPoint {
        let to = CGPoint(x: .random(in: Self.area.minX...max(Self.area.minX, Self.area.maxX - size.width)),
                         y: .random(in: Self.area.minY...max(Self.area.minY, Self.area.maxY - size.height)))
        position = to
        return to
    }

    private static func step(_ from: CGFloat, _ speed: inout CGFloat, _ pull: inout CGFloat, _ low: CGFloat, _ high: CGFloat, _ elapsed: Double) -> CGFloat {
        // A longer title can leave it outside. It gathers speed and slows again.
        if from > high + 1 {
            speed = -abs(speed)
            pull = min(pull + 500 * elapsed, (from - high) * 2.5 - speed)
            return max(high, from - pull * elapsed)
        }
        pull = 0
        let to = from + speed * elapsed
        if to >= high { speed = -abs(speed); return min(from, high) }
        if to <= low { speed = abs(speed); return low }
        return to
    }
}
