import AurralKit
import SwiftUI

/// What's been played, and when.
struct ListeningScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var range = Listening.Range.month
    @State private var listening: Listening?
    @State private var error: String?
    @State private var attempt = 0

    /// One hue throughout, since there's only ever one thing being counted.
    private static let ink = Color(red: 0.36, green: 0.74, blue: 0.95)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                HStack {
                    Text("Your listening").titleStyle(57)
                    Spacer()
                    Picker("Time range", selection: $range) {
                        ForEach(Listening.Range.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 900)
                }
                .padding(.top, 60)
                .focusSection()
                if let listening, listening.plays > 0 { page(listening) } else {
                    Group {
                        if let error { LoadFailure(title: "Couldn’t load your listening", message: error) { attempt += 1 } }
                        else if listening != nil { ContentUnavailableView("Nothing played yet", systemImage: "chart.bar", description: Text("Play something, and it will be counted here.")) }
                        else { ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 700)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .task(id: "\(range) \(attempt)") {
            guard let name = model.session?.user.username else { return }
            let range = range
            error = nil
            do {
                let new = try await model.load { try await $0.listening(by: name, over: range) }
                if !Task.isCancelled { withAnimation(.smooth) { listening = new } }
            } catch is CancellationError {
            } catch { if !Task.isCancelled { listening = nil; self.error = error.explanation } }
        }
    }

    @ViewBuilder private func page(_ stats: Listening) -> some View {
        HStack(spacing: 30) {
            tile(stats.minutes >= 60 ? Int(stats.minutes / 60).formatted() : Int(stats.minutes).formatted(), stats.minutes >= 60 ? "hours" : "minutes")
            tile(stats.plays.formatted(), "plays")
            if let tracks = stats.trackCount { tile(tracks.formatted(), "tracks") }
            tile(stats.artistCount.formatted(), "artists")
            if stats.streak > 1 { tile(stats.streak.formatted(), "days in a row") }
            if let new = stats.discoveries { tile(new.formatted(.percent.precision(.fractionLength(0))), "by new artists") }
        }
        shelf("Top artists", stats.artists, isRound: true) { entry in entry.mbid.map { .catalogArtist(CatalogArtist(id: $0, name: entry.title, imagePath: entry.artworkPath)) } }
        shelf("Top albums", stats.albums) { entry in entry.mbid.map { .catalogAlbum(CatalogAlbum(id: $0, title: entry.title, artist: entry.artist, coverPath: entry.artworkPath)) } }
        if !stats.week.isEmpty {
            Panel(title: "When you listen", note: stats.busiest.map { "Mostly \(Self.days[$0.day]) around \(Self.hour($0.hour))" }) { WeekChart(week: stats.week, ink: Self.ink) }
        }
        if !stats.genres.isEmpty || stats.decades.count > 1 {
            HStack(alignment: .top, spacing: 40) {
                if !stats.genres.isEmpty { Panel(title: "Genres", note: nil) { ShareChart(shares: Array(stats.genres.prefix(6)), ink: Self.ink) } }
                if stats.decades.count > 1 { Panel(title: "Decades", note: nil) { ShareChart(shares: Array(stats.decades.suffix(8)), ink: Self.ink) } }
            }
        }
        let songs = stats.tracks.compactMap(\.song)
        if !songs.isEmpty {
            Button("Play your top tracks", systemImage: "play.fill") {
                model.play(songs)
                openPage(.player)
            }
            .focusSection()
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).titleStyle(70).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
            Text(label).font(.system(size: 26, weight: .medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func shelf(_ title: String, _ entries: [Listening.Entry], isRound: Bool = false, page: @escaping (Listening.Entry) -> Page?) -> some View {
        // Without an id there's no page to open.
        let entries = entries.filter { page($0) != nil }
        if !entries.isEmpty {
            Shelf(title: title, items: entries, page: { page($0)! }) { entry in
                Card(title: entry.title, subtitle: entry.plays.counted("play"), imagePath: entry.artworkPath, isRound: isRound, width: 260)
            }
        }
    }

    static let days = ["Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays", "Sundays"]

    static func hour(_ hour: Int) -> String {
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour)) ?? .now
        return date.formatted(.dateTime.hour())
    }
}

/// Takes focus only so the page can be scrolled to it.
private struct Panel<Chart: View>: View {
    let title: String
    let note: String?
    @ViewBuilder let chart: Chart
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).titleStyle(38)
                Spacer()
                if let note { Text(note).font(.system(size: 27, weight: .medium)).foregroundStyle(.secondary) }
            }
            chart
        }
        .padding(40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(isFocused ? 0.13 : 0.07), in: .rect(cornerRadius: 32))
        .focusable()
        .focused($isFocused)
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

/// A square for each hour of the week, brighter with more plays.
private struct WeekChart: View {
    let week: [Int]
    let ink: Color

    var body: some View {
        let most = Double(max(1, week.max() ?? 1))
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(0..<7, id: \.self) { day in
                GridRow {
                    Text(ListeningScreen.days[day].prefix(3)).fixedSize().font(.system(size: 24, weight: .medium)).foregroundStyle(.secondary).gridColumnAlignment(.leading).padding(.trailing, 16)
                    ForEach(0..<24, id: \.self) { hour in
                        let share = Double(week[day * 24 + hour]) / most
                        RoundedRectangle(cornerRadius: 7).fill(share == 0 ? AnyShapeStyle(.white.opacity(0.06)) : AnyShapeStyle(ink.opacity(0.2 + 0.8 * share))).frame(height: 40)
                    }
                }
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(ListeningScreen.hour(hour)).font(.system(size: 24, weight: .medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).gridCellColumns(6)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Plays for each hour of the week")
    }
}

private struct ShareChart: View {
    let shares: [Listening.Share]
    let ink: Color

    var body: some View {
        let most = max(0.01, shares.map(\.share).max() ?? 1)
        VStack(spacing: 18) {
            ForEach(shares, id: \.name) { item in
                HStack(spacing: 20) {
                    Text(item.name.sentenceCased).lineLimit(1).frame(width: 220, alignment: .leading)
                    GeometryReader { area in
                        UnevenRoundedRectangle(bottomTrailingRadius: 6, topTrailingRadius: 6).fill(ink).frame(width: max(4, area.size.width * item.share / most))
                    }
                    .frame(height: 20)
                    Text(item.share.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                }
                .font(.system(size: 27, weight: .medium))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private extension Listening.Range {
    var label: String {
        switch self {
        case .month: "Last 30 days"
        case .halfYear: "6 months"
        case .all: "All time"
        }
    }
}
