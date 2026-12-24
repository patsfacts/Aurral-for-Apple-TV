import AurralKit
import SwiftUI

/// Ten years of the library, a row for each.
struct DecadeScreen: View {
    let decade: Decade
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var isStarting = false
    @State private var failure: String?
    @FocusState private var isOnShuffle: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 60) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(decade.name).titleStyle(150)
                        Text(decade.albums.count.albums).font(.system(size: 31, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                        Button("Shuffle the \(decade.shortName)", systemImage: "shuffle") { shuffle() }
                            .focused($isOnShuffle)
                            .disabled(isStarting)
                            .padding(.top, 30)
                    }
                    Spacer()
                    CoverFan(paths: decade.covers(5), width: 300)
                }
                .padding(.top, 40)
                .frame(minHeight: 420)
                .focusSection()
                ForEach(decade.years, id: \.year) { year in
                    Shelf(title: String(year.year), items: year.albums, page: Page.album) { Card($0) }
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { LinearGradient(colors: [decade.color.opacity(0.55), .black], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.65)).background(.black).ignoresSafeArea() }
        .defaultFocus($isOnShuffle, true)
        .alert("Couldn’t play that", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func shuffle() {
        isStarting = true
        Task {
            defer { isStarting = false }
            do {
                let songs = try await model.load { try await $0.mix(of: decade.albums) }
                guard !songs.isEmpty else { return failure = "None of these albums have tracks to play." }
                model.play(songs)
                openPage(.player)
            } catch is CancellationError {
            } catch { failure = error.explanation }
        }
    }
}

/// Its name over a few of its covers.
struct DecadeTile: View {
    let decade: Decade

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 0) {
                ForEach(Array(decade.covers(2).enumerated()), id: \.offset) { _, path in Artwork(path: path, size: .grid, cornerRadius: 0).frame(width: 220) }
            }
            .frame(width: 400, height: 220, alignment: .leading)
            .background(decade.color)
            LinearGradient(colors: [decade.color.opacity(0.25), decade.color.opacity(0.95)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text(decade.name).titleStyle(62)
                Text(decade.albums.count.albums).font(.system(size: 24, weight: .medium)).opacity(0.85)
            }
            .shadow(color: .black.opacity(0.4), radius: 8)
            .padding(26)
        }
        .foregroundStyle(.white)
        .frame(width: 400, height: 220)
        .clipped()
    }
}

/// Covers dropped on a table.
struct CoverFan: View {
    let paths: [String]
    let width: CGFloat

    var body: some View {
        HStack(spacing: -width * 0.45) {
            ForEach(Array(paths.enumerated()), id: \.offset) { place, path in
                Artwork(path: path, size: .grid).frame(width: width)
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                    .rotationEffect(.degrees([-9, 5, -4, 8, -6][place % 5]))
                    .offset(y: [10, -16, 8, -6, 14][place % 5])
            }
        }
        .accessibilityHidden(true)
    }
}

extension Decade {
    /// "the 90s" for the last century, "the 2010s" since.
    var shortName: String { year < 2000 ? "\(year % 100)s" : name }

    /// Always the same for the same years.
    var color: Color {
        let hue = Double((year / 10 * 137) % 360) / 360
        return Color(hue: hue, saturation: 0.7, brightness: 0.5)
    }

    /// From different artists where it can.
    func covers(_ count: Int) -> [String] {
        var artists = Set<String>()
        let varied = albums.filter { artists.insert($0.artist).inserted }
        let step = max(1, varied.count / count)
        return stride(from: 0, to: varied.count, by: step).prefix(count).compactMap { varied[$0].coverPath }
    }
}
