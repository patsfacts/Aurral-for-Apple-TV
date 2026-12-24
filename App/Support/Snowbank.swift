import SwiftUI

/// The snow along the bottom of the screen. It gets deep, never flat, and a
/// wind takes most of it when the song changes.
struct Snowbank {
    private static let column: CGFloat = 8
    /// How long the wind blows, and how long its front takes to cross.
    private static let blowing: CGFloat = 2.8, crossing: CGFloat = 2.2
    /// What the wind leaves. Lower than the lowest words of any visualizer.
    private static let leftover: CGFloat = 54

    private struct Powder { var x, y, dx, dy, radius, age, life: CGFloat }

    private(set) var depths: [CGFloat] = []
    private var powder: [Powder] = []
    private var clock: CGFloat = 0
    private var songs = 0
    /// Since the wind began.
    private var gust: CGFloat?
    private var melting: CGFloat = 0

    var isEmpty: Bool { powder.isEmpty && !depths.contains { $0 > 0.5 } }
    /// What the wind adds to a flake's sideways speed.
    var wind: CGFloat { gust.map { 520 * sin(.pi * min(1, $0 / Self.blowing)) } ?? 0 }

    mutating func blow() {
        songs += 1
        gust = 0
    }

    /// `step` slows down with the music, and `real` doesn't.
    mutating func advance(real: CGFloat, step: CGFloat, size: CGSize, isFalling: Bool) {
        let count = Int(size.width / Self.column) + 1
        if depths.count != count { depths = Array(repeating: depths.isEmpty ? 0 : depths.reduce(0, +) / CGFloat(depths.count), count: count) }
        clock += step
        blow(real, size)
        for index in powder.indices {
            powder[index].age += real
            powder[index].x += powder[index].dx * real
            powder[index].y += powder[index].dy * real
            powder[index].dy += 190 * real
            powder[index].dx *= 1 - real * 0.5
        }
        powder.removeAll { $0.age >= $0.life || $0.y >= size.height }
        if isFalling {
            melting = 0
            // The limits move, and what's over them sinks.
            for place in depths.indices {
                let over = depths[place] - limit(at: CGFloat(place) * Self.column)
                if over > 0 { depths[place] -= over * min(1, step * 0.05) }
            }
        } else {
            // Gone in about ten seconds, however deep.
            if melting == 0 { melting = max(11, (depths.max() ?? 0) / 10) }
            for place in depths.indices { depths[place] = max(0, depths[place] - melting * real) }
        }
        let share = min(0.12, real * 7.2)
        for place in depths.indices.dropLast() {
            let gap = depths[place] - depths[place + 1]
            if abs(gap) > 5.5 {
                depths[place] -= gap * share
                depths[place + 1] += gap * share
            }
        }
    }

    /// Less stays as it gets deep.
    mutating func land(at x: CGFloat, area: CGFloat) {
        let place = Int(x / Self.column)
        for (offset, share) in [(-2, 0.1), (-1, 0.22), (0, 0.36), (1, 0.22), (2, 0.1)] as [(Int, CGFloat)] where depths.indices.contains(place + offset) {
            let limit = limit(at: CGFloat(place + offset) * Self.column)
            depths[place + offset] += area * (1.4 + 1.9 * limit / 340) * share / Self.column * max(0, 1 - depths[place + offset] / limit)
        }
    }

    /// How high it stands where a flake comes down.
    func height(at x: CGFloat, below cap: CGFloat?) -> CGFloat {
        let place = Int(x / Self.column)
        guard depths.indices.contains(place) else { return 0 }
        return min(depths[place], Self.cap(cap, at: x))
    }

    /// Hills that wander, so a full pile still changes.
    private func limit(at x: CGFloat) -> CGFloat {
        let hills = 0.55 * sin(x / 310 + clock * 0.014) + 0.3 * sin(x / 170 - clock * 0.022 + 1.3) + 0.15 * sin(x / 95 + clock * 0.027 + 4)
        return 340 + 100 * hills
    }

    private static func cap(_ cap: CGFloat?, at x: CGFloat) -> CGFloat {
        guard let cap else { return .infinity }
        return cap * (0.74 + 0.17 * sin(x / 230 + 0.6) + 0.09 * sin(x / 96 + 2))
    }

    private mutating func blow(_ real: CGFloat, _ size: CGSize) {
        guard let since = gust.map({ $0 + real }) else { return }
        gust = since < Self.blowing ? since : nil
        let speed = (size.width + 300) / Self.crossing, front = since * speed - 150
        for place in depths.indices {
            let x = CGFloat(place) * Self.column, age = (front - x) / speed
            guard age > 0, age < 0.7 else { continue }
            if depths[place] > 30, powder.count < 1600, CGFloat.random(in: 0...1) < real * 16 {
                powder.append(Powder(x: x, y: size.height - depths[place] * .random(in: 0.3...1), dx: .random(in: 420...900), dy: .random(in: -260 ... -40), radius: .random(in: 1.4...5.4), age: 0, life: .random(in: 0.8...1.8)))
            }
            let left = min(depths[place], Self.leftover * (0.55 + 0.4 * sin(x / 140 + CGFloat(songs))))
            depths[place] = left + (depths[place] - left) * pow(0.004, real / 0.7)
        }
    }

    /// With a cap it's only drawn lower, so it's as deep as ever afterwards.
    func draw(in context: GraphicsContext, size: CGSize, below cap: CGFloat?) {
        guard let deepest = depths.max() else { return }
        if deepest > 0.6 {
            let back = bank().enumerated().map { min($1, Self.cap(cap, at: CGFloat($0) * Self.column + 420) * 1.12) }
            context.fill(outline(back, size), with: .linearGradient(Gradient(colors: [Color(red: 0.561, green: 0.651, blue: 0.784), Color(red: 0.424, green: 0.518, blue: 0.667)]),
                                                                    startPoint: CGPoint(x: 0, y: size.height - (back.max() ?? 0)), endPoint: CGPoint(x: 0, y: size.height)))
            let front = depths.indices.map { min(smooth($0), Self.cap(cap, at: CGFloat($0) * Self.column)) }
            context.fill(outline(front, size), with: .linearGradient(Gradient(stops: [.init(color: .white, location: 0), .init(color: Color(red: 0.933, green: 0.957, blue: 0.988), location: 0.35), .init(color: Color(red: 0.663, green: 0.741, blue: 0.859), location: 1)]),
                                                                     startPoint: CGPoint(x: 0, y: size.height - (front.max() ?? 0)), endPoint: CGPoint(x: 0, y: size.height)))
        }
        // In a few groups, since each would be drawn on its own otherwise.
        for group in 0..<5 {
            var path = Path()
            for grain in powder where Int(grain.age / grain.life * 5) == group { path.addEllipse(in: CGRect(x: grain.x - grain.radius, y: grain.y - grain.radius, width: grain.radius * 2, height: grain.radius * 2)) }
            if !path.isEmpty { context.fill(path, with: .color(.white.opacity(0.85 * (1 - (Double(group) + 0.5) / 5)))) }
        }
    }

    private func smooth(_ place: Int) -> CGFloat {
        var sum: CGFloat = 0, weights: CGFloat = 0
        for offset in -3...3 where depths.indices.contains(place + offset) {
            let weight = CGFloat(4 - abs(offset))
            sum += depths[place + offset] * weight
            weights += weight
        }
        return sum / weights
    }

    /// A darker one behind, following the same snow averaged widely.
    private func bank() -> [CGFloat] {
        var sums: [CGFloat] = [0]
        for depth in depths { sums.append(sums[sums.count - 1] + depth) }
        return depths.indices.map { place in
            let low = max(0, place - 16), high = min(depths.count, place + 17), x = CGFloat(place) * Self.column
            let mean = (sums[high] - sums[low]) / CGFloat(high - low)
            return max(0, mean + min(1, mean / 220) * (26 + 52 * sin(x / 250 + 2.1 - clock * 0.006) + 16 * sin(x / 110 + clock * 0.008)))
        }
    }

    private func outline(_ heights: [CGFloat], _ size: CGSize) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height + 2))
        path.addLine(to: CGPoint(x: 0, y: size.height - heights[0]))
        for place in 1..<max(2, heights.count - 1) {
            let x = CGFloat(place) * Self.column, y = size.height - heights[place]
            path.addQuadCurve(to: CGPoint(x: x + Self.column / 2, y: (y + size.height - heights[place + 1]) / 2), control: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height - heights[heights.count - 1]))
        path.addLine(to: CGPoint(x: size.width, y: size.height + 2))
        path.closeSubpath()
        return path
    }
}
