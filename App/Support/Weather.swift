import AurralKit
import PlaybackKit
import SwiftUI

// Hidden extras: snow that settles on the player for Christmas music, and a few
// others. `Surprise` decides which songs get one.

/// Something snow can land on.
struct Ledge {
    let id: String
    /// How deep it gets.
    let depth: CGFloat
    /// Has focus, which knocks the snow off and keeps it off.
    let isShaken: Bool
    /// Of its corners. Half the height or more makes a capsule or a circle.
    let radius: CGFloat
    let bounds: Anchor<CGRect>
}

/// A ledge, once its place on the screen is known.
struct Landing {
    let id: String
    let depth: CGFloat
    let frame: CGRect
    var radius: CGFloat = 0

    init(id: String, depth: CGFloat, frame: CGRect, radius: CGFloat = 0) {
        self.id = id
        self.depth = depth
        self.frame = frame
        self.radius = min(radius, frame.width / 2, frame.height / 2)
    }

    /// How far into a rounded corner this is: 0 on the flat, 1 at the very edge.
    private func turn(at x: CGFloat) -> CGFloat {
        radius > 0 ? min(1, max(0, radius - min(x, frame.width - x)) / radius) : 0
    }

    /// Where the surface is, with `x` counted from the left end.
    func surface(at x: CGFloat) -> CGFloat {
        let turn = turn(at: x)
        return frame.minY + radius * (1 - sqrt(1 - turn * turn))
    }

    /// Deep snow is uneven along the top.
    func limit(at x: CGFloat) -> CGFloat { depth > 30 ? depth * (0.8 + 0.2 * sin(x / 58 + 1)) : depth }

    /// The most snow that stays put here: less towards the ends, and none where
    /// a corner gets too steep.
    func hold(at x: CGFloat) -> CGFloat {
        let steepest = 0.8, start = radius * (1 - steepest), edge = min(x, frame.width - x) - max(start, 2)
        let lean = turn(at: x) / steepest
        return edge > 0 ? min(limit(at: x), sqrt(edge) * 6.5) * sqrt(max(0, 1 - lean * lean)) : 0
    }
}

private struct LedgeKey: PreferenceKey {
    static var defaultValue: [Ledge] { [] }
    static func reduce(value: inout [Ledge], nextValue: () -> [Ledge]) { value += nextValue() }
}

extension View {
    func ledge(_ id: String, depth: CGFloat, radius: CGFloat, isShaken: Bool = false) -> some View {
        anchorPreference(key: LedgeKey.self, value: .bounds) { [Ledge(id: id, depth: depth, isShaken: isShaken, radius: radius, bounds: $0)] }
    }

    /// Things fall behind the words and settle in front. Where there's no gap
    /// behind the content, everything goes in front.
    /// Snow on the ground stays below `groundCap`, where there are controls.
    func surprises(inFront: Bool = false, isHidden: Bool = false, groundCap: CGFloat? = nil) -> some View { modifier(Surprises(isAllInFront: inFront, isHidden: isHidden, groundCap: groundCap)) }
}

private struct Surprises: ViewModifier {
    let isAllInFront: Bool
    let isHidden: Bool
    let groundCap: CGFloat?
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @AppStorage("surprises") private var isOn = true
    @State private var isClear = !Weather.shared.isBusy

    func body(content: Content) -> some View {
        let item = model.deck.current, kind = isOn && !reducesMotion ? model.surprise : nil
        func layer(_ ledges: [Ledge], falling: Bool, settled: Bool) -> some View {
            GeometryReader { area in
                // Stays while anything is left to melt.
                if !isHidden, kind != nil || !isClear {
                    WeatherLayer(kind: kind, isPlaying: model.deck.isPlaying, song: item?.mediaKey, ledges: ledges.map { Landing(id: $0.id, depth: $0.isShaken ? 0 : $0.depth, frame: area[$0.bounds], radius: $0.radius) },
                                 groundCap: groundCap, falling: falling, settled: settled)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        return content
            .overlayPreferenceValue(LedgeKey.self) { layer($0, falling: isAllInFront, settled: true) }
            .backgroundPreferenceValue(LedgeKey.self) { if !isAllInFront { layer($0, falling: true, settled: false) } }
            .task(id: item?.mediaKey) { await model.lookForSurprise(in: item) }
            .task(id: kind) {
                isClear = false
                while kind == nil, Weather.shared.isBusy { do { try await Task.sleep(for: .seconds(1)) } catch { return } }
                isClear = kind == nil
            }
    }
}

private struct WeatherLayer: View {
    let kind: Surprise?
    let isPlaying: Bool
    let song: String?
    let ledges: [Landing]
    let groundCap: CGFloat?
    let falling: Bool
    let settled: Bool

    var body: some View {
        TimelineView(.animation) { time in
            Canvas { context, size in
                if settled { Weather.shared.advance(to: time.date, size: size, kind: kind, isPlaying: isPlaying, song: song, ledges: ledges, groundCap: groundCap) }
                if falling { Weather.shared.drawFalling(in: context, size: size) }
                if settled { Weather.shared.drawSettled(in: context, size: size, ledges: ledges, groundCap: groundCap) }
            }
        }
    }
}

/// For winning something.
struct Fireworks: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var sky = Weather()

    var body: some View {
        if !reducesMotion {
            TimelineView(.animation) { time in
                Canvas { context, size in
                    sky.advance(to: time.date, size: size, kind: .fireworks, isPlaying: true, song: nil, ledges: [])
                    sky.drawFalling(in: context, size: size)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// One sky for every screen, so the snow is still there when Lyrics opens.
final class Weather {
    static let shared = Weather()
    private static let column: CGFloat = 8

    private struct Flake { var x, y, radius, speed, phase: CGFloat; var isNear: Bool }
    private struct Drop { var x, y, speed, length: CGFloat }
    private struct Splash { var x, y, age: CGFloat }
    private struct Star { var x, y, z: CGFloat }
    private struct Bat { var x, y, speed, scale, phase: CGFloat }
    private struct Balloon { var x, y, speed, scale, phase: CGFloat }
    /// A light, a bubble, a firefly or an ember, depending.
    private struct Mote { var x, y, size, speed, phase: CGFloat }
    private struct Spark { var x, y, dx, dy, age, life: CGFloat; var hue: Double }

    private var last = Date.distantPast
    private var clock: CGFloat = 0
    private var kind: Surprise?
    private var song: String?
    /// Slows almost to a stop when the music does.
    private var pace: CGFloat = 1
    private var strength: CGFloat = 0
    private var flakes: [Flake] = []
    /// Knocked off something, on the way down in front of it.
    private var slides: [Flake] = []
    /// How deep the snow is along each ledge.
    private var drifts: [String: [CGFloat]] = [:]
    private var ground = Snowbank()
    private var drops: [Drop] = []
    private var splashes: [Splash] = []
    private var stars: [Star] = []
    private var bats: [Bat] = []
    private var balloons: [Balloon] = []
    private var released = 0
    private var sparks: [Spark] = []
    private var nextBurst: CGFloat = 0
    private var motes: [Mote] = []
    /// How far along the sunrise is.
    private var sunrise: CGFloat = 0

    var isBusy: Bool { strength > 0.02 || !flakes.isEmpty || !slides.isEmpty || !ground.isEmpty || drifts.values.contains { $0.contains { $0 > 0.5 } } }

    func advance(to now: Date, size: CGSize, kind new: Surprise?, isPlaying: Bool, song newSong: String?, ledges: [Landing], groundCap: CGFloat? = nil) {
        let step = CGFloat(min(0.05, max(0, now.timeIntervalSince(last))))
        last = now
        guard step > 0 else { return }
        if let new, new != kind {
            if new != .snow { drops = []; stars = []; bats = []; balloons = []; sparks = []; splashes = []; motes = []; sunrise = 0 }
            released = 0
            kind = new
        }
        if song != newSong {
            if song != nil, new == .snow {
                shake("artwork", leaving: 0.2, ledges)
                ground.blow()
            }
            if new == .balloons { released = 0 }
            song = newSong
        }
        strength += ((new == nil ? 0 : 1) - strength) * min(1, step * 0.9)
        pace += ((isPlaying ? 1 : 0.08) - pace) * min(1, step * 2.5)
        let step2 = step * pace
        clock += step2
        snow(step, step2, size, ledges, groundCap, isFalling: new == .snow)
        guard let kind, kind != .snow, strength > 0.01 else { return }
        switch kind {
        case .rain, .purpleRain: rain(step2, size, ledges, isFalling: new != nil)
        case .stars: fly(step2)
        case .bats: flap(step2, size)
        case .balloons: rise(step2, size)
        case .fireworks: burst(step2, size, isLit: new != nil)
        case .bubbles, .embers: float(step2, size, count: kind == .embers ? 110 : 46, isFlowing: new != nil)
        case .fireflies: wander(step2, size)
        case .sun: sunrise = min(1, sunrise + step2 / 40)
        // Only turns, which the clock does.
        case .disco: break
        case .snow: break
        }
    }

    // MARK: Snow

    private func flake(in size: CGSize, anywhere: Bool) -> Flake {
        let isNear = CGFloat.random(in: 0...1) > 0.35
        return Flake(x: .random(in: -60...size.width + 60), y: anywhere ? .random(in: -size.height...0) : -12, radius: isNear ? .random(in: 2.6...6) : .random(in: 1.2...2.6),
                     speed: isNear ? .random(in: 85...165) : .random(in: 40...75), phase: .random(in: 0...(.pi * 2)), isNear: isNear)
    }

    private func snow(_ real: CGFloat, _ step: CGFloat, _ size: CGSize, _ ledges: [Landing], _ groundCap: CGFloat?, isFalling: Bool) {
        guard isFalling || !flakes.isEmpty || !drifts.isEmpty || !ground.isEmpty else { return }
        ground.advance(real: real, step: step, size: size, isFalling: isFalling)
        if isFalling, flakes.count < 260 { flakes += (0..<min(6, 260 - flakes.count)).map { _ in flake(in: size, anywhere: flakes.count < 200) } }
        let gust = ground.wind
        for ledge in ledges where ledge.depth == 0 { shake(ledge.id, leaving: 0, ledges) }
        slides = slides.compactMap { flake in
            var flake = flake
            flake.speed += 500 * real
            flake.y += flake.speed * real
            flake.radius -= real * 1.5
            return flake.radius > 0.4 && flake.y < size.height ? flake : nil
        }
        for shelf in ledges {
            let count = max(2, Int(shelf.frame.width / Self.column) + 1)
            if drifts[shelf.id]?.count != count { drifts[shelf.id] = Array(repeating: drifts[shelf.id].map { $0.reduce(0, +) / CGFloat($0.count) } ?? 0, count: count) }
        }
        flakes = flakes.compactMap { flake in
            var flake = flake
            // Once the song is over, what's left clears quickly.
            if !isFalling, flake.y < 0 { return nil }
            flake.y += flake.speed * step * (isFalling ? 1 : 2.6)
            flake.x += (sin(clock * 0.13) * 26 + sin(flake.phase + clock * 1.3) * 22) * step + gust * real
            // What the wind carries off comes in again on the other side.
            if gust > 0, flake.x > size.width + 70 { flake.x -= size.width + 130 }
            if flake.isNear, isFalling {
                for shelf in ledges where shelf.depth > 0 && flake.x >= shelf.frame.minX && flake.x <= shelf.frame.maxX {
                    let place = min(Int((flake.x - shelf.frame.minX) / Self.column), drifts[shelf.id]!.count - 1)
                    let x = flake.x - shelf.frame.minX
                    let top = shelf.surface(at: x) - min(drifts[shelf.id]![place], shelf.hold(at: x))
                    if flake.y >= top, flake.y - flake.speed * step <= top + 10 {
                        settle(on: shelf.id, at: place, area: flake.radius * flake.radius * 4.5, depth: shelf.limit(at: x))
                        return self.flake(in: size, anywhere: false)
                    }
                }
                if flake.x >= 0, flake.x <= size.width, flake.y >= size.height - ground.height(at: flake.x, below: groundCap) {
                    ground.land(at: flake.x, area: flake.radius * flake.radius * 4.5)
                    return self.flake(in: size, anywhere: false)
                }
            }
            guard flake.y > size.height + 14 else { return flake }
            return isFalling ? self.flake(in: size, anywhere: false) : nil
        }
        for id in drifts.keys { level(id, melting: isFalling ? 0 : real * 11) }
        if !isFalling { drifts = drifts.filter { $0.value.contains { $0 > 0.2 } } }
    }

    private func shelves(_ ledges: [Landing], _ size: CGSize) -> [Landing] {
        ledges + [Landing(id: "ground", depth: 0, frame: CGRect(x: 0, y: size.height, width: size.width, height: 1))]
    }

    private func settle(on id: String, at place: Int, area: CGFloat, depth: CGFloat) {
        // Spread over a few columns, and less as it gets deep.
        for (offset, share) in [(-2, 0.1), (-1, 0.22), (0, 0.36), (1, 0.22), (2, 0.1)] as [(Int, CGFloat)] {
            guard drifts[id]!.indices.contains(place + offset) else { continue }
            drifts[id]![place + offset] += area * share / Self.column * max(0, 1 - drifts[id]![place + offset] / max(1, depth))
        }
    }

    /// Steep snow slides, and the ends of a ledge can't hold much.
    private func level(_ id: String, melting: CGFloat) {
        guard var drift = drifts[id] else { return }
        for place in drift.indices.dropLast() {
            let gap = drift[place] - drift[place + 1]
            if abs(gap) > 2.5 {
                drift[place] -= gap * 0.12
                drift[place + 1] += gap * 0.12
            }
        }
        if melting > 0 { for place in drift.indices { drift[place] = max(0, drift[place] - melting) } }
        drifts[id] = drift
    }

    /// Changing the song knocks most of the snow off the cover.
    private func shake(_ id: String, leaving share: CGFloat, _ ledges: [Landing]) {
        guard let ledge = ledges.first(where: { $0.id == id }), let drift = drifts[id], (drift.max() ?? 0) > 2 else { return }
        for place in drift.indices where drift[place] > 1 {
            let x = ledge.frame.minX + CGFloat(place) * Self.column
            slides += (0..<2).map { _ in
                Flake(x: x + .random(in: -8...8), y: ledge.surface(at: CGFloat(place) * Self.column) + .random(in: 4...16), radius: .random(in: 2...5), speed: .random(in: 220...420), phase: .random(in: 0...6), isNear: false)
            }
        }
        drifts[id] = drift.map { $0 * share }
    }

    // MARK: Rain

    private func rain(_ step: CGFloat, _ size: CGSize, _ ledges: [Landing], isFalling: Bool) {
        while isFalling, drops.count < 230 { drops.append(Drop(x: .random(in: 0...size.width + 200), y: .random(in: -size.height...0), speed: .random(in: 1000...1500), length: .random(in: 26...54))) }
        let shelves = shelves(ledges, size)
        drops = drops.compactMap { drop in
            var drop = drop
            let before = drop.y
            drop.y += drop.speed * step
            drop.x -= drop.speed * step * 0.12
            if let shelf = shelves.first(where: { drop.x >= $0.frame.minX && drop.x <= $0.frame.maxX && before <= $0.surface(at: drop.x - $0.frame.minX) && drop.y >= $0.surface(at: drop.x - $0.frame.minX) }) {
                splashes.append(Splash(x: drop.x, y: shelf.surface(at: drop.x - shelf.frame.minX) - 1, age: 0))
                return isFalling ? Drop(x: .random(in: 0...size.width + 200), y: -60, speed: drop.speed, length: drop.length) : nil
            }
            return drop
        }
        splashes = splashes.compactMap { splash in
            var splash = splash
            splash.age += step * 3.5
            return splash.age < 1 ? splash : nil
        }
    }

    // MARK: Stars, bats, balloons and fireworks

    private func fly(_ step: CGFloat) {
        while stars.count < 380 { stars.append(Star(x: .random(in: -1...1), y: .random(in: -1...1), z: .random(in: 0.05...1))) }
        for index in stars.indices {
            stars[index].z -= step * 0.11
            if stars[index].z < 0.04 { stars[index] = Star(x: .random(in: -1...1), y: .random(in: -1...1), z: 1) }
        }
    }

    private func flap(_ step: CGFloat, _ size: CGSize) {
        while bats.count < 13 { bats.append(Bat(x: .random(in: -900 ... -80), y: .random(in: 60...size.height * 0.8), speed: .random(in: 150...330), scale: .random(in: 0.5...1.5), phase: .random(in: 0...6))) }
        bats = bats.map { bat in
            var bat = bat
            bat.x += bat.speed * step
            bat.y += sin(clock * 2.2 + bat.phase) * 60 * step
            if bat.x > size.width + 100 { bat.x = .random(in: -700 ... -80); bat.y = .random(in: 60...size.height * 0.8) }
            return bat
        }
    }

    private func rise(_ step: CGFloat, _ size: CGSize) {
        // Ninety-nine of them, and no more.
        if released < 99, balloons.count < 30, CGFloat.random(in: 0...1) < step * (released < 14 ? 5 : 1.6) {
            released += 1
            balloons.append(Balloon(x: .random(in: 40...size.width - 40), y: size.height + 120, speed: .random(in: 70...140), scale: .random(in: 0.55...1.25), phase: .random(in: 0...6)))
        }
        balloons = balloons.compactMap { balloon in
            var balloon = balloon
            balloon.y -= balloon.speed * step
            balloon.x += sin(clock * 0.8 + balloon.phase) * 18 * step
            return balloon.y > -180 ? balloon : nil
        }
    }

    /// Upwards from the bottom of the screen.
    private func float(_ step: CGFloat, _ size: CGSize, count: Int, isFlowing: Bool) {
        let isEmber = kind == .embers
        func mote(anywhere: Bool) -> Mote {
            Mote(x: .random(in: 0...size.width), y: size.height + (anywhere ? .random(in: 20...size.height) : 40), size: isEmber ? .random(in: 1.5...5) : .random(in: 8...38),
                 speed: isEmber ? .random(in: 90...260) : .random(in: 50...130), phase: .random(in: 0...6))
        }
        while isFlowing, motes.count < count { motes.append(mote(anywhere: true)) }
        motes = motes.compactMap { old in
            var next = old
            next.y -= next.speed * step
            next.x += sin(clock * (isEmber ? 2.4 : 1.4) + next.phase) * (isEmber ? 46 : 26) * step
            guard next.y < (isEmber ? size.height * 0.15 : -50) else { return next }
            return isFlowing ? mote(anywhere: false) : nil
        }
    }

    private func wander(_ step: CGFloat, _ size: CGSize) {
        while motes.count < 44 { motes.append(Mote(x: .random(in: 0...size.width), y: .random(in: size.height * 0.2...size.height), size: .random(in: 3...6), speed: .random(in: 14...40), phase: .random(in: 0...6))) }
        for index in motes.indices {
            let phase = motes[index].phase
            motes[index].x += cos(clock * 0.5 + phase * 3) * motes[index].speed * step
            motes[index].y += sin(clock * 0.7 + phase * 2) * motes[index].speed * 0.7 * step
        }
    }

    private func burst(_ step: CGFloat, _ size: CGSize, isLit: Bool) {
        nextBurst -= step
        if isLit, nextBurst <= 0 {
            nextBurst = .random(in: 0.5...1.3)
            let x = CGFloat.random(in: 200...size.width - 200), y = CGFloat.random(in: 120...size.height * 0.5), hue = Double.random(in: 0...1), power = CGFloat.random(in: 240...430)
            for spoke in 0..<72 {
                let angle = CGFloat(spoke) / 72 * .pi * 2, speed = power * .random(in: 0.55...1)
                sparks.append(Spark(x: x, y: y, dx: cos(angle) * speed, dy: sin(angle) * speed, age: 0, life: .random(in: 1.1...1.9), hue: hue + .random(in: -0.04...0.04)))
            }
        }
        sparks = sparks.compactMap { spark in
            var spark = spark
            spark.age += step
            spark.dx *= 1 - step * 1.5
            spark.dy = spark.dy * (1 - step * 1.5) + 130 * step
            spark.x += spark.dx * step
            spark.y += spark.dy * step
            return spark.age < spark.life ? spark : nil
        }
    }

    // MARK: Drawing

    func drawSettled(in context: GraphicsContext, size: CGSize, ledges: [Landing], groundCap: CGFloat?) {
        ground.draw(in: context, size: size, below: groundCap)
        for shelf in ledges { if let drift = drifts[shelf.id] { heap(drift, on: shelf, in: context) } }
        var sliding = Path()
        for flake in slides { sliding.addEllipse(in: CGRect(x: flake.x - flake.radius, y: flake.y - flake.radius, width: flake.radius * 2, height: flake.radius * 2)) }
        context.fill(sliding, with: .color(.white.opacity(0.9)))
        for splash in splashes {
            let wide = 5 + splash.age * 20
            context.stroke(Path(ellipseIn: CGRect(x: splash.x - wide / 2, y: splash.y - wide / 7, width: wide, height: wide / 3.5)), with: .color(rainColor.opacity(Double(1 - splash.age) * 0.6 * strength)), lineWidth: 1.5)
        }
    }

    private var rainColor: Color { kind == .purpleRain ? Color(red: 0.72, green: 0.42, blue: 1) : Color(red: 0.75, green: 0.87, blue: 1) }

    func drawFalling(in context: GraphicsContext, size: CGSize) {
        for near in [false, true] {
            var path = Path()
            for flake in flakes where flake.isNear == near { path.addEllipse(in: CGRect(x: flake.x - flake.radius, y: flake.y - flake.radius, width: flake.radius * 2, height: flake.radius * 2)) }
            context.fill(path, with: .color(.white.opacity(near ? 0.7 : 0.4)))
        }
        guard let kind, strength > 0.01 else { return }
        var context = context
        context.opacity = Double(strength)
        switch kind {
        case .snow: break
        case .rain, .purpleRain:
            let color = rainColor
            if kind == .purpleRain { context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Color(red: 0.4, green: 0.05, blue: 0.75).opacity(0.34), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height))) }
            var streaks = Path()
            for drop in drops {
                streaks.move(to: CGPoint(x: drop.x, y: drop.y))
                streaks.addLine(to: CGPoint(x: drop.x + drop.length * 0.12, y: drop.y - drop.length))
            }
            context.stroke(streaks, with: .color(color.opacity(0.42)), lineWidth: 2)
        case .stars:
            for star in stars {
                let place = CGPoint(x: size.width / 2 + star.x / star.z * 420, y: size.height / 2 + star.y / star.z * 260)
                guard place.x > 0, place.x < size.width, place.y > 0, place.y < size.height else { continue }
                let radius = (1 - star.z) * 3.4 + 0.5
                context.fill(Path(ellipseIn: CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(Double(1 - star.z) * 0.9)))
            }
        case .bats:
            for bat in bats {
                var flight = context
                flight.translateBy(x: bat.x, y: bat.y)
                flight.scaleBy(x: bat.scale, y: bat.scale)
                let shape = Self.bat(flap: sin(clock * 13 + bat.phase))
                flight.addFilter(.shadow(color: Color(red: 1, green: 0.45, blue: 0.1).opacity(0.5), radius: 10))
                flight.fill(shape, with: .color(Color(red: 0.05, green: 0.02, blue: 0.08)))
            }
        case .balloons:
            for balloon in balloons {
                let wide = 74 * balloon.scale, tall = 92 * balloon.scale, sway = sin(clock * 1.5 + balloon.phase) * 12
                var string = Path()
                string.move(to: CGPoint(x: balloon.x, y: balloon.y + tall))
                string.addQuadCurve(to: CGPoint(x: balloon.x - sway, y: balloon.y + tall + 90 * balloon.scale), control: CGPoint(x: balloon.x + sway, y: balloon.y + tall + 45 * balloon.scale))
                context.stroke(string, with: .color(.white.opacity(0.45)), lineWidth: 1.5)
                let box = CGRect(x: balloon.x - wide / 2, y: balloon.y, width: wide, height: tall)
                context.fill(Path(ellipseIn: box), with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.42, blue: 0.38), Color(red: 0.84, green: 0.07, blue: 0.12), Color(red: 0.55, green: 0, blue: 0.06)]),
                                                                         center: CGPoint(x: box.minX + wide * 0.34, y: box.minY + tall * 0.28), startRadius: 0, endRadius: tall * 0.8))
            }
        case .disco:
            // Spots from a mirror ball above the screen, sweeping around the room.
            context.blendMode = .plusLighter
            for ring in 0..<7 {
                for spot in 0..<18 {
                    let turn = clock * (0.22 + CGFloat(ring) * 0.012) + CGFloat(spot) / 18 * .pi * 2 + CGFloat(ring) * 0.7
                    guard cos(turn) > 0.05 else { continue }
                    let x = size.width * (0.5 + 0.62 * tan(asin(sin(turn)) * 0.82)), y = 40 + CGFloat(ring) * size.height / 6.4 / max(0.45, cos(turn)) * 0.8
                    let wide = 34 + 26 * (1 - cos(turn)) + CGFloat(ring) * 4
                    let color = Color(hue: Double((spot * 5 + ring * 3) % 18) / 18, saturation: 0.6, brightness: 1)
                    context.fill(Path(ellipseIn: CGRect(x: x - wide / 2, y: y - wide * 0.34, width: wide, height: wide * 0.68)), with: .color(color.opacity(0.3 + 0.12 * Double(sin(clock * 3 + turn * 4)))))
                }
            }
        case .bubbles:
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Color(red: 0.1, green: 0.65, blue: 0.8).opacity(0.3), Color(red: 0, green: 0.12, blue: 0.4).opacity(0.45)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            for mote in motes {
                let box = CGRect(x: mote.x - mote.size / 2, y: mote.y - mote.size / 2, width: mote.size, height: mote.size)
                context.fill(Path(ellipseIn: box), with: .color(.white.opacity(0.08)))
                context.stroke(Path(ellipseIn: box), with: .color(.white.opacity(0.5)), lineWidth: 1.5)
                context.fill(Path(ellipseIn: CGRect(x: box.minX + mote.size * 0.22, y: box.minY + mote.size * 0.18, width: mote.size * 0.22, height: mote.size * 0.16)), with: .color(.white.opacity(0.8)))
            }
        case .fireflies:
            context.blendMode = .plusLighter
            for mote in motes {
                let glow = pow(max(0, sin(clock * 1.1 + mote.phase * 5)), 2)
                guard glow > 0.02 else { continue }
                let wide = mote.size * 11
                context.fill(Path(ellipseIn: CGRect(x: mote.x - wide / 2, y: mote.y - wide / 2, width: wide, height: wide)),
                             with: .radialGradient(Gradient(stops: [.init(color: Color(red: 1, green: 0.98, blue: 0.7).opacity(Double(glow)), location: 0), .init(color: Color(red: 0.8, green: 0.9, blue: 0.25).opacity(Double(glow) * 0.45), location: 0.16), .init(color: .clear, location: 1)]),
                                                   center: CGPoint(x: mote.x, y: mote.y), startRadius: 0, endRadius: wide / 2))
            }
        case .embers:
            context.blendMode = .plusLighter
            let flicker = Double(0.5 + 0.1 * sin(clock * 5) + 0.06 * sin(clock * 11.3))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(stops: [.init(color: .clear, location: 0.4), .init(color: Color(red: 0.9, green: 0.22, blue: 0.02).opacity(flicker * 0.75), location: 1)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            for mote in motes {
                let left = Double(min(1, max(0, (mote.y / size.height - 0.15) / 0.6)))
                context.fill(Path(ellipseIn: CGRect(x: mote.x - mote.size / 2, y: mote.y - mote.size / 2, width: mote.size, height: mote.size * 1.4)), with: .color(Color(red: 1, green: 0.35 + 0.4 * left, blue: 0.1).opacity(left)))
            }
        case .sun:
            // Comes up over about forty seconds.
            context.blendMode = .plusLighter
            let rise = sunrise * sunrise * (3 - 2 * sunrise), center = CGPoint(x: size.width * 0.7, y: size.height * (1.15 - 0.2 * rise)), reach = size.width * (0.45 + 0.35 * rise)
            var rays = Path()
            for ray in 0..<14 {
                let angle = CGFloat(ray) / 14 * .pi * 2 + clock * 0.03, half = 0.07 + 0.03 * sin(clock * 0.4 + CGFloat(ray) * 1.7)
                rays.move(to: center)
                rays.addLine(to: CGPoint(x: center.x + cos(angle - half) * reach * 1.5, y: center.y + sin(angle - half) * reach * 1.5))
                rays.addLine(to: CGPoint(x: center.x + cos(angle + half) * reach * 1.5, y: center.y + sin(angle + half) * reach * 1.5))
                rays.closeSubpath()
            }
            let gold = Color(red: 1, green: 0.72, blue: 0.25)
            context.addFilter(.blur(radius: 6))
            context.fill(rays, with: .radialGradient(Gradient(colors: [gold.opacity(0.13 * Double(rise)), .clear]), center: center, startRadius: 0, endRadius: reach * 1.3))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(stops: [.init(color: Color(red: 1, green: 0.9, blue: 0.6).opacity(0.85), location: 0), .init(color: gold.opacity(0.4), location: 0.13), .init(color: Color(red: 1, green: 0.4, blue: 0.15).opacity(0.18), location: 0.5), .init(color: .clear, location: 1)]),
                                                                                         center: center, startRadius: 0, endRadius: reach))
        case .fireworks:
            context.blendMode = .plusLighter
            for spark in sparks {
                let left = Double(1 - spark.age / spark.life)
                var trail = Path()
                trail.move(to: CGPoint(x: spark.x, y: spark.y))
                trail.addLine(to: CGPoint(x: spark.x - spark.dx * 0.06, y: spark.y - spark.dy * 0.06))
                context.stroke(trail, with: .color(Color(hue: spark.hue - spark.hue.rounded(.down), saturation: 0.65, brightness: 1).opacity(left)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            }
        }
    }

    private func heap(_ drift: [CGFloat], on ledge: Landing, in context: GraphicsContext) {
        guard let deepest = drift.max(), deepest > 0.6 else { return }
        let frame = ledge.frame
        // Every column along the flat, and closer together around the corners.
        let corner = stride(from: 0, to: ledge.radius, by: 2).map(\.self)
        let flat = drift.indices.map { CGFloat($0) * Self.column }.filter { $0 >= ledge.radius && $0 <= frame.width - ledge.radius }
        let places = corner + flat + corner.reversed().map { frame.width - $0 }
        func depth(_ x: CGFloat) -> CGFloat {
            let place = x / Self.column, low = min(Int(place), drift.count - 1), high = min(low + 1, drift.count - 1)
            return drift[low] + (drift[high] - drift[low]) * (place - CGFloat(low))
        }
        let surface = places.map { CGPoint(x: frame.minX + $0, y: ledge.surface(at: $0) + 1) }
        let points = places.map { CGPoint(x: frame.minX + $0, y: ledge.surface(at: $0) + 1 - min(depth($0), ledge.hold(at: $0))) }
        guard let first = points.first, let last = points.last else { return }
        var path = Path()
        path.move(to: surface[0])
        path.addLine(to: first)
        for (one, two) in zip(points, points.dropFirst()) { path.addQuadCurve(to: CGPoint(x: (one.x + two.x) / 2, y: (one.y + two.y) / 2), control: one) }
        path.addLine(to: last)
        for point in surface.reversed() { path.addLine(to: point) }
        path.closeSubpath()
        context.fill(path, with: .linearGradient(Gradient(colors: [.white, Color(red: 0.8, green: 0.88, blue: 0.97)]), startPoint: CGPoint(x: 0, y: frame.minY - deepest), endPoint: CGPoint(x: 0, y: frame.minY + 1)))
    }

    private static func bat(flap: CGFloat) -> Path {
        var path = Path()
        let tip = -18 - flap * 20
        path.move(to: CGPoint(x: 0, y: 10))
        for side in [CGFloat(1), -1] {
            path.move(to: CGPoint(x: 0, y: 14))
            path.addQuadCurve(to: CGPoint(x: side * 22, y: 6 + tip * 0.15), control: CGPoint(x: side * 10, y: 4))
            path.addQuadCurve(to: CGPoint(x: side * 40, y: 6 + tip * 0.45), control: CGPoint(x: side * 30, y: -2 + tip * 0.3))
            path.addQuadCurve(to: CGPoint(x: side * 62, y: tip), control: CGPoint(x: side * 52, y: tip * 0.55))
            path.addQuadCurve(to: CGPoint(x: side * 5, y: -7), control: CGPoint(x: side * 30, y: tip - 8))
            path.addLine(to: CGPoint(x: side * 7, y: -16))
            path.addLine(to: CGPoint(x: 0, y: -9))
            path.closeSubpath()
        }
        return path
    }
}
