import AurralKit
import SwiftUI

/// The library's covers as a wall that lights up with the music: each column
/// is a part of the sound, low notes on the left.
struct CoverWall: View {
    /// What's playing, twice the size of the rest.
    let playing: String?
    let isPlaying: Bool
    let isCalm: Bool
    let levels: () -> [Float]?

    @Environment(AppModel.self) private var model
    @State private var covers: [String] = []
    @State private var tiles: [String?] = Array(repeating: nil, count: columns * rows)
    @State private var hasDrifted = false

    private static let columns = 11, rows = 7
    private static let size: CGFloat = 214, gap: CGFloat = 16
    private static var pitch: CGFloat { size + gap }
    /// The four places the large cover takes.
    private static let middle = Set([(4, 2), (5, 2), (4, 3), (5, 3)].map { $0.1 * columns + $0.0 })

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(tiles.indices, id: \.self) { index in
                if !Self.middle.contains(index) {
                    WallTile(path: tiles[index], isCalm: isCalm).frame(width: Self.size, height: Self.size)
                        .offset(x: CGFloat(index % Self.columns) * Self.pitch, y: CGFloat(index / Self.columns) * Self.pitch)
                }
            }
            WallLights(columns: Self.columns, rows: Self.rows, pitch: Self.pitch, isPlaying: isPlaying, isCalm: isCalm, levels: levels)
            Artwork(path: playing, size: .large).frame(width: Self.size * 2 + Self.gap)
                .shadow(color: .black.opacity(0.7), radius: 40)
                .offset(x: 4 * Self.pitch, y: 2 * Self.pitch)
        }
        .frame(width: CGFloat(Self.columns) * Self.pitch, height: CGFloat(Self.rows) * Self.pitch, alignment: .topLeading)
        .rotationEffect(.degrees(-7))
        .offset(x: hasDrifted ? -70 : 70, y: hasDrifted ? 40 : -40)
        .frame(width: 1920, height: 1080)
        .background(.black)
        .clipped()
        .accessibilityHidden(true)
        .task { await run() }
    }

    private func run() async {
        if !isCalm { withAnimation(.easeInOut(duration: 90).repeatForever(autoreverses: true)) { hasDrifted = true } }
        if covers.isEmpty {
            let albums = try? await model.load { try await $0.albums(sort: .random, pageSize: 100) }.items
            covers = (albums ?? []).compactMap(\.coverPath)
        }
        guard !covers.isEmpty, !Task.isCancelled else { return }
        var next = tiles.count
        for index in tiles.indices { tiles[index] = covers[index % covers.count] }
        // One at a time, somewhere else each time.
        while !Task.isCancelled, covers.count > 1 {
            try? await Task.sleep(for: .seconds(1.4))
            guard isPlaying, let index = tiles.indices.filter({ !Self.middle.contains($0) }).randomElement() else { continue }
            let cover = covers[next % covers.count]
            next += 1
            if covers.count <= tiles.count || !tiles.contains(cover) { tiles[index] = cover }
        }
    }
}

/// Turns over when it's given another cover.
private struct WallTile: View {
    let path: String?
    let isCalm: Bool
    @State private var shown: String?
    @State private var angle = 0.0

    var body: some View {
        Artwork(path: shown, size: .grid, cornerRadius: 10, placeholder: nil)
            .rotation3DEffect(.degrees(angle), axis: (0, 1, 0), perspective: 0.4)
            .task(id: path) {
                guard shown != nil, !isCalm else { return shown = path }
                withAnimation(.easeIn(duration: 0.3)) { angle = 90 }
                try? await Task.sleep(for: .milliseconds(300))
                shown = path
                angle = -90
                withAnimation(.easeOut(duration: 0.35)) { angle = 0 }
            }
    }
}

/// Shade over the wall, lifted from the bottom up by how loud each part is.
private struct WallLights: View {
    let columns: Int, rows: Int
    let pitch: CGFloat
    let isPlaying: Bool, isCalm: Bool
    let levels: () -> [Float]?
    @State private var heights = Heights()

    private final class Heights {
        var values: [Double] = []
        var last = Date.distantPast
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isPlaying)) { time in
            Canvas { context, _ in
                let heights = move(to: time.date)
                for column in 0..<columns {
                    for row in 0..<rows {
                        // The bottom row is off the screen at one end.
                        let floor = Double(rows - 1 - row) - 0.6, lit = min(max(heights[column] * Double(rows) - floor, 0), 1)
                        context.fill(Path(CGRect(x: CGFloat(column) * pitch - 8, y: CGFloat(row) * pitch - 8, width: pitch, height: pitch)), with: .color(.black.opacity(0.72 - 0.66 * lit)))
                    }
                }
            }
        }
        .frame(width: CGFloat(columns) * pitch, height: CGFloat(rows) * pitch)
    }

    private func move(to now: Date) -> [Double] {
        let step = min(0.1, max(0, now.timeIntervalSince(heights.last)))
        heights.last = now
        if heights.values.count != columns { heights.values = Array(repeating: 0.3, count: columns) }
        let bands = isCalm ? nil : levels()
        for column in 0..<columns {
            var goal = 0.45 + 0.25 * sin(now.timeIntervalSinceReferenceDate * 0.6 + Double(column) * 0.55)
            if let bands, bands.count >= columns {
                let first = column * bands.count / columns, last = max(first + 1, (column + 1) * bands.count / columns)
                goal = 0.12 + 0.88 * Double(bands[first..<last].max() ?? 0)
            }
            // Up quickly, down slowly.
            heights.values[column] += (goal - heights.values[column]) * min(1, step * (goal > heights.values[column] ? 14 : 3))
        }
        return heights.values
    }
}
