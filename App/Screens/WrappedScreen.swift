import AurralKit
import AVFoundation
import SwiftUI

/// The year in music, told a page at a time. Left and right turn the pages,
/// Select stops them turning by themselves.
struct WrappedScreen: View {
    let recap: Wrapped.Recap

    fileprivate enum Kind: String { case opening, minutes, variety, genre, artist, artists, song, songs, album, months, day, streak, hour, end }
    #if DEBUG
    // For looking at every page quickly: simctl launch … -pace 4
    private static let seconds = UserDefaults.standard.double(forKey: "pace") > 0 ? UserDefaults.standard.double(forKey: "pace") : 9
    #else
    private static let seconds = 9.0
    #endif

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPage) private var openPage
    @State private var index = 0
    @State private var elapsed = 0.0
    @State private var isPaused = false
    @State private var isForward = true
    @State private var soundtrack = Soundtrack()
    @State private var saved: String?
    @State private var resumesPlayer = false
    @FocusState private var focus: Focus?
    private enum Focus { case pages, play }

    private var pages: [Kind] {
        func when(_ condition: Bool, _ kind: Kind) -> [Kind] { condition ? [kind] : [] }
        return [.opening, .minutes, .variety] + when(!recap.topGenres.isEmpty, .genre) + when(!recap.topArtists.isEmpty, .artist) + when(recap.topArtists.count >= 3, .artists)
            + when(!recap.topSongs.isEmpty, .song) + when(recap.topSongs.count >= 3, .songs) + when(!recap.topAlbums.isEmpty, .album)
            + when(recap.months.count { $0.plays > 0 } >= 2, .months) + when(recap.busiestDay != nil, .day) + when((recap.longestStreak?.days ?? 0) >= 2, .streak)
            + when(recap.hours.contains { $0 > 0 }, .hour) + [.end]
    }

    private var kind: Kind { pages[min(index, pages.count - 1)] }

    var body: some View {
        let field = field(index)
        ZStack {
            Button { isPaused.toggle() } label: { Color.clear.contentShape(.rect) }
                .buttonStyle(UnseenStyle())
                .focused($focus, equals: .pages)
                .disabled(kind == .end)
                .onMoveCommand { if $0 == .left { turn(-1) } else if $0 == .right { turn(1) } }
                .accessibilityLabel("Wrapped, page \(index + 1) of \(pages.count)")
            WrappedPage(kind: kind, recap: recap, name: model.session?.user.username ?? "")
                .id(kind)
                .transition(.asymmetric(insertion: .move(edge: isForward ? .trailing : .leading), removal: .move(edge: isForward ? .leading : .trailing)).combined(with: .opacity))
                .foregroundStyle(field.ink)
                .allowsHitTesting(false)
            if kind == .end { ending }
            VStack {
                progress
                Spacer()
                if let song = soundtrack.song {
                    HStack(spacing: 14) {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, options: .repeating, isActive: !isPaused)
                        Text("Playing \(song.name)").lineLimit(1)
                    }
                    .font(.system(size: 25, weight: .semibold)).opacity(0.75)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .foregroundStyle(field.ink)
            .padding(.horizontal, 80).padding(.vertical, 50)
            .allowsHitTesting(false)
        }
        .environment(\.wrappedField, field)
        .frame(width: 1920, height: 1080)
        .background { field.color.animation(.easeInOut(duration: 0.7), value: index) }
        .ignoresSafeArea()
        .defaultFocus($focus, .pages)
        .onExitCommand { dismiss() }
        .onPlayPauseCommand { isPaused.toggle() }
        .task { await run() }
        .onChange(of: isPaused) { soundtrack.setPaused(isPaused) }
        .onChange(of: index, initial: true) {
            soundtrack.play(recap.soundtrack(for: kind.rawValue) ?? (soundtrack.song == nil ? recap.topSongs.last { $0.isPlayable } : nil), model.client)
            focus = kind == .end ? .play : .pages
        }
        // A still page is the screen saver's business.
        .onChange(of: isPaused || kind == .end, initial: true) { _, isStill in UIApplication.shared.isIdleTimerDisabled = !isStill }
        .onAppear {
            resumesPlayer = model.player.isPlaying
            model.player.pause()
        }
        .onDisappear {
            soundtrack.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            if resumesPlayer { model.player.resume() }
        }
    }

    private func field(_ index: Int) -> WrappedField {
        let palette = recap.palette.isEmpty ? ["#84CC16", "#1E1B4B", "#F97316"] : recap.palette
        return WrappedField(palette[index % palette.count], others: palette)
    }

    private var progress: some View {
        HStack(spacing: 8) {
            ForEach(pages.indices, id: \.self) { page in
                Capsule().opacity(0.25).overlay(alignment: .leading) {
                    GeometryReader { area in
                        Capsule().frame(width: area.size.width * (page < index ? 1 : page == index ? min(1, elapsed / Self.seconds) : 0))
                    }
                }
            }
        }
        .frame(height: 6)
    }

    private var ending: some View {
        HStack(spacing: 24) {
            Button("Play top songs", systemImage: "play.fill") {
                resumesPlayer = false
                soundtrack.stop()
                model.play(recap.songs)
                openPage.instead(.player)
            }
            .focused($focus, equals: .play)
            Button(saved ?? "Save top songs", systemImage: saved == nil ? "music.note.list" : "checkmark") { save() }.disabled(saved != nil)
            Button("Watch again", systemImage: "arrow.counterclockwise") { turn(-index) }
        }
        .font(.system(size: 29, weight: .semibold))
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 130)
        .focusSection()
    }

    private func save() {
        saved = "Saving"
        Task {
            do {
                let count = try await model.load { try await $0.saveWrappedPlaylist() }
                saved = "Saved \(count == 1 ? "1 song" : "\(count) songs")"
            } catch { saved = "Couldn’t save" }
        }
    }

    private func turn(_ pages: Int) {
        let new = min(max(0, index + pages), self.pages.count - 1)
        guard new != index else { return }
        isForward = new > index
        elapsed = 0
        withAnimation(.smooth(duration: 0.7)) { index = new }
    }

    private func run() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            guard !isPaused else { continue }
            if elapsed < Self.seconds { elapsed += 0.05 } else if kind != .end { turn(1) }
        }
    }
}

private struct UnseenStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct WrappedField: Equatable {
    let color: Color
    let ink: Color
    /// Stands out on the field.
    let accent: Color

    /// For small text: as faint as still reads well from a couch.
    let quiet: Double

    init(_ hex: String, others: [String] = []) {
        let field = Wrapped.Recap.channels(hex) ?? [0, 0, 0], light = Self.luminance(field)
        func make(_ parts: [Int]) -> Color { Color(red: Double(parts[0]) / 255, green: Double(parts[1]) / 255, blue: Double(parts[2]) / 255) }
        let isBlack = Self.contrast(light, 0) >= Self.contrast(light, 1)
        color = make(field)
        ink = isBlack ? .black : .white
        quiet = stride(from: 0.65, through: 1, by: 0.05).first { opacity in
            Self.contrast(light, Self.luminance(field.map { Int(Double($0) * (1 - opacity) + (isBlack ? 0 : 255) * opacity) })) >= 4.5
        } ?? 1
        // Another cover's color, if it's as easy to see as the ink would be.
        let best = others.compactMap(Wrapped.Recap.channels).filter { Self.contrast(light, Self.luminance($0)) >= 4.5 && abs(Self.luminance($0) - (isBlack ? 0 : 1)) > 0.05 }
            .max { ($0.max()! - $0.min()!) < ($1.max()! - $1.min()!) }
        accent = best.map(make) ?? ink
    }

    /// As WCAG works them out.
    private static func luminance(_ parts: [Int]) -> Double {
        let linear = parts.map { part in
            let value = Double(part) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
}

private extension EnvironmentValues {
    @Entry var wrappedField = WrappedField("#000000")
}

/// One song at a time, faded in and out, outside the queue and its history.
@Observable
private final class Soundtrack {
    private(set) var song: Wrapped.Entry?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var fading: Task<Void, Never>?

    func play(_ new: Wrapped.Entry?, _ client: AurralClient?) {
        guard let new, new != song, let url = client?.soundtrackURL(new) else { return }
        song = new
        let old = player, next = AVPlayer(url: url)
        next.volume = 0
        player = next
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        fading?.cancel()
        fading = Task {
            // Into the song, where it's more itself. A clip already starts there.
            if let length = try? await next.currentItem?.asset.load(.duration).seconds, length > 60 { await next.seek(to: CMTime(seconds: length * 0.3, preferredTimescale: 600)) }
            if !Task.isCancelled { next.play() }
            for step in 1...20 {
                old?.volume = min(old?.volume ?? 0, 1 - Float(step) / 20)
                if !Task.isCancelled { next.volume = Float(step) / 20 }
                try? await Task.sleep(for: .milliseconds(50))
            }
            old?.pause()
        }
    }

    func setPaused(_ paused: Bool) { if paused { player?.pause() } else { player?.play() } }

    func stop() {
        fading?.cancel()
        player?.pause()
        player = nil
        song = nil
    }
}

// MARK: - Pages

private struct WrappedPage: View {
    let kind: WrappedScreen.Kind
    let recap: Wrapped.Recap
    let name: String
    @Environment(\.wrappedField) private var field

    var body: some View {
        Group {
            switch kind {
            case .opening: opening
            case .minutes: minutes
            case .variety: variety
            case .genre: genre
            case .artist: artist
            case .artists: artists
            case .song: song
            case .songs: songs
            case .album: album
            case .months: months
            case .day: day
            case .streak: streak
            case .hour: hour
            case .end: end
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 110)
        .padding(.top, 90)
        .padding(.bottom, 100)
    }

    private var opening: some View {
        HStack(spacing: 60) {
            VStack(alignment: .leading, spacing: -70) {
                Text(String(String(recap.year).prefix(2))).stamp(1)
                Text(String(String(recap.year).suffix(2))).stamp(2)
            }
            .font(.custom("ArchivoRoman-ExtraBold", fixedSize: 440)).tracking(-22)
            Spacer()
            VStack(alignment: .trailing, spacing: 40) {
                ZStack {
                    ForEach(Array(recap.covers(4).enumerated().reversed()), id: \.element) { place, cover in
                        Artwork(path: cover, size: .large).frame(width: 520)
                            .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
                            .rotationEffect(.degrees([-4, 7, -11, 14][place]))
                            .offset(x: [0, 46, -52, 90][place], y: [0, -22, 18, 30][place])
                            .rise(5 + Double(4 - place) * 1.5)
                    }
                }
                .padding(.trailing, 90)
                .padding(.bottom, 36)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Your year in music").titleStyle(52)
                    Text(name).font(.system(size: 31, weight: .semibold)).opacity(field.quiet)
                }
                .rise(12)
            }
        }
    }

    private var minutes: some View {
        let value = recap.minutes ?? Double(recap.totalPlays)
        return ZStack(alignment: .trailing) {
            Record(cover: recap.covers(1).first).frame(width: 820, height: 820).offset(x: 330).rise(6).frame(maxWidth: .infinity, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                CountUp(value: value).big(330)
                Text(recap.minutes == nil ? "plays" : "minutes").titleStyle(120).padding(.top, -30).rise(7)
                Text(recap.minutes == nil ? "\(recap.uniqueArtists.counted("artist")) and \(recap.uniqueSongs.counted("song"))."
                    : span + "\(recap.totalPlays.counted("play")) across \(recap.uniqueArtists.counted("artist")).").detail(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var span: String {
        guard let minutes = recap.minutes, minutes >= 60 else { return "" }
        if minutes >= 1440 { return "About \((minutes / 1440).formatted(.number.precision(.fractionLength(0...1)))) days of music. " }
        return "About \(Int((minutes / 60).rounded()).counted("hour")) of music. "
    }

    private var variety: some View {
        HStack(spacing: 80) {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array([(recap.uniqueArtists, "artist", 300.0), (recap.uniqueSongs, "song", 220), (recap.uniqueAlbums, "album", 170)].filter { $0.0 > 0 }.enumerated()), id: \.offset) { place, row in
                HStack(alignment: .lastTextBaseline, spacing: 30) {
                    CountUp(value: Double(row.0), after: Double(place) * 0.3).big(row.2)
                    Text(row.0 == 1 ? row.1 : row.1 + "s").titleStyle(80)
                }
                .padding(.vertical, -10)
                .rise(2 + Double(place) * 3)
            }
            Text("Spread across \(recap.activeDays.counted("day")) of listening.").detail(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(230), spacing: 20), count: 3), spacing: 20) {
            ForEach(Array(recap.covers(9).enumerated()), id: \.element) { place, cover in
                Artwork(path: cover, size: .grid).frame(width: 230).stamp(5 + Double(place) * 0.8)
            }
        }
        .frame(width: 730)
        .rotationEffect(.degrees(6))
        }
    }

    private var genre: some View {
        HStack(alignment: .center, spacing: 90) {
            VStack(alignment: .leading, spacing: 0) {
                Text(recap.topGenres[0].name.sentenceCase).big(230).lineLimit(2).stamp(2)
                Text("was your sound.").titleStyle(72).rise(6)
                Text("It ran through \(share(recap.topGenres[0].plays)) of your plays.").detail(9)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 26) {
                ForEach(Array(recap.topGenres.prefix(6).enumerated()), id: \.element.name) { place, genre in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(genre.name.sentenceCase)
                            Spacer()
                            Text(share(genre.plays)).opacity(field.quiet)
                        }
                        .font(.system(size: 33, weight: .semibold))
                        Bar(share: Double(genre.plays) / Double(max(1, recap.topGenres[0].plays)), axis: .horizontal, step: 11 + Double(place) * 1.5, color: place == 0 ? field.accent : field.ink.opacity(0.45)).frame(height: 14)
                    }
                    .rise(10 + Double(place) * 1.5)
                }
            }
            .frame(width: 620)
        }
    }

    private func share(_ plays: Int) -> String {
        let value = Int((Double(plays) / Double(max(1, recap.totalPlays)) * 100).rounded())
        return value < 1 ? "<1%" : "\(value)%"
    }

    private var artist: some View {
        let top = recap.topArtists[0]
        return feature(top.artwork, isRound: true) {
            Text(top.name).big(210).lineLimit(3).rise(4)
            Text("Your top artist. \(top.plays.counted("play")).").detail(9)
        }
    }

    private var artists: some View {
        HStack(alignment: .bottom, spacing: 44) {
            ForEach(Array(recap.topArtists.prefix(5).enumerated()), id: \.element.id) { place, artist in
                VStack(spacing: 14) {
                    Artwork(path: artist.artwork, size: .large, placeholder: "music.microphone").clipShape(.circle).frame(width: place == 0 ? 400 : 280)
                    Text("\(place + 1)").titleStyle(place == 0 ? 90 : 64)
                    Text(artist.name).font(.system(size: 33, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(artist.plays.counted("play")).font(.system(size: 27, weight: .medium)).opacity(field.quiet)
                }
                .frame(width: place == 0 ? 400 : 280)
                .rise(2 + Double(place) * 2)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var song: some View {
        let top = recap.topSongs[0]
        return feature(top.artwork) {
            Text("Your top song").font(.system(size: 38, weight: .semibold)).opacity(field.quiet).rise(3)
            Text(top.name).big(190).lineLimit(3).rise(5)
            Text("\(top.artist). \(top.plays.counted("play"))\(top.minutes >= 1 ? ", about \(Int(top.minutes.rounded()).counted("minute"))" : "").\nFirst played this year on \(top.firstPlayed.formatted(.dateTime.month(.wide).day())).").detail(10)
        }
    }

    private var songs: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(recap.topSongs.prefix(5).enumerated()), id: \.element.id) { place, song in
                HStack(spacing: 40) {
                    Text("\(place + 1)").titleStyle(110).frame(width: 110, alignment: .leading)
                    Artwork(path: song.artwork, size: .grid).frame(width: 130)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(song.name).titleStyle(62).lineLimit(1).minimumScaleFactor(0.6)
                        Text(song.artist).font(.system(size: 31, weight: .semibold)).opacity(field.quiet).lineLimit(1)
                    }
                    Spacer()
                    Text(song.plays.counted("play")).font(.system(size: 31, weight: .semibold)).opacity(field.quiet)
                }
                .rise(2 + Double(place) * 3)
            }
        }
    }

    private var album: some View {
        let top = recap.topAlbums[0]
        return feature(top.artwork) {
            Text("Your top album").font(.system(size: 38, weight: .semibold)).opacity(field.quiet).rise(3)
            Text(top.name.replacing(#/\s*[(\[][^()\[\]]*[)\]]\s*$/#, with: "")).big(170).lineLimit(3).rise(5)
            Text("\(top.artist). \(top.plays.counted("play"))\((top.songs ?? 0) > 1 ? " across \(top.songs!.counted("song"))" : "").").detail(10)
        }
    }

    private func feature(_ cover: String?, isRound: Bool = false, @ViewBuilder words: () -> some View) -> some View {
        HStack(spacing: 90) {
            VStack(alignment: .leading, spacing: 10) { words() }.frame(maxWidth: .infinity, alignment: .leading)
            Artwork(path: cover, size: .large).clipShape(.rect(cornerRadius: isRound ? 370 : 24)).frame(width: 740)
                .shadow(color: .black.opacity(0.35), radius: 50, y: 26).stamp(1)
        }
    }

    private var months: some View {
        let peak = recap.months.max { $0.plays < $1.plays }!
        return HStack(alignment: .bottom, spacing: 80) {
            VStack(alignment: .leading, spacing: 0) {
                Text(peak.month.month(.wide)).big(200).stamp(2)
                Text("was your loudest month.").titleStyle(60).rise(6)
                Text("\(peak.plays.counted("play"))\(peak.topArtist.map { ", mostly \($0.name)" } ?? "").").detail(9)
            }
            .frame(maxHeight: .infinity).frame(width: 850, alignment: .leading)
            HStack(alignment: .bottom, spacing: 16) {
                ForEach(Array(recap.months.enumerated()), id: \.element.month) { place, month in
                    VStack(spacing: 14) {
                        Bar(share: Double(month.plays) / Double(max(1, peak.plays)), axis: .vertical, step: 4 + Double(place) * 0.8, color: month == peak ? field.accent : field.ink.opacity(0.45))
                        Text(month.month.month(.narrow)).font(.system(size: 28, weight: .semibold)).opacity(month == peak ? 1 : field.quiet)
                    }
                }
            }
            .frame(height: 760)
        }
    }

    private var day: some View {
        let day = recap.busiestDay!
        return HStack(alignment: .center, spacing: 70) {
            Text(day.date.day).big(560).stamp(3)
            VStack(alignment: .leading, spacing: 0) {
                Text(day.date.monthOfDay).big(170).rise(1)
                Text("\(day.plays.counted("play")) in one day.").titleStyle(60).rise(7)
                if let song = day.topSong, song.plays > 1 { Text("Most of all, \(song.name), \(song.plays.counted("time")).").detail(10) }
            }
        }
    }

    private var streak: some View {
        let streak = recap.longestStreak!
        return HStack(spacing: 60) {
        VStack(alignment: .leading, spacing: 0) {
            CountUp(value: Double(streak.days)).big(480)
            Text("days in a row.").titleStyle(100).padding(.top, -50).rise(7)
            Text("\(streak.start.dayAndMonth) to \(streak.end.dayAndMonth). Music on \(recap.activeDays.counted("day")) this year.").detail(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        YearCalendar(year: recap.year, days: recap.calendar, streak: streak.start.dayOfYear...max(streak.start.dayOfYear, streak.end.dayOfYear)).rise(4)
        }
    }

    private var hour: some View {
        let peak = recap.hours.max() ?? 1, hour = recap.hours.firstIndex(of: peak) ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            Text(label(hour)).big(300).stamp(2)
            Text("was your hour. \(peak.counted("play")) started in it, \(share(peak)) of your year.").titleStyle(46).rise(7)
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(recap.hours.indices, id: \.self) { place in
                    Bar(share: Double(recap.hours[place]) / Double(max(1, peak)), axis: .vertical, step: 4 + Double(place) * 0.5, color: place == hour ? field.accent : field.ink.opacity(0.45))
                }
            }
            .frame(height: 340).padding(.top, 50)
            HStack { Text(label(0)); Spacer(); Text(label(12)); Spacer(); Text(label(23)) }
                .font(.system(size: 28, weight: .semibold)).opacity(field.quiet).padding(.top, 14)
        }
    }

    private func label(_ hour: Int) -> String {
        Calendar.current.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour))!.formatted(.dateTime.hour())
    }

    private var end: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(alignment: .leading, spacing: 0) {
                Text("My \(String(recap.year))").titleStyle(120)
                Text(recap.minutes.map { "\(Int($0).formatted()) minutes" } ?? recap.totalPlays.counted("play")).titleStyle(60)
                if let genre = recap.topGenres.first { Text(genre.name.sentenceCase).font(.system(size: 36, weight: .semibold)).opacity(field.quiet).padding(.top, 10) }
            }
            .frame(width: 560, alignment: .leading)
            .rise(1)
            list("Top artists", recap.topArtists).rise(4)
            list("Top songs", recap.topSongs).rise(7)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 60)
    }

    private func list(_ title: String, _ entries: [Wrapped.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.system(size: 29, weight: .semibold)).opacity(field.quiet)
            ForEach(Array(entries.prefix(5).enumerated()), id: \.element.id) { place, entry in
                HStack(spacing: 22) {
                    Text("\(place + 1)").titleStyle(42).frame(width: 40)
                    Artwork(path: entry.artwork, size: .grid).frame(width: 80)
                    Text(entry.name).font(.system(size: 32, weight: .bold)).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A record that turns while the page is up.
private struct Record: View {
    let cover: String?
    @State private var isTurning = false

    var body: some View {
        ZStack {
            Circle().fill(.black)
            ForEach(0..<9) { ring in Circle().strokeBorder(.white.opacity(0.09), lineWidth: 2).padding(24 + CGFloat(ring) * 24) }
            Circle().fill(AngularGradient(colors: [.white.opacity(0.18), .clear, .clear, .white.opacity(0.14), .clear, .clear, .white.opacity(0.18)], center: .center))
            Artwork(path: cover, size: .large).clipShape(.circle).padding(250)
            Circle().fill(.black).frame(width: 22)
        }
        .rotationEffect(.degrees(isTurning ? 360 : 0))
        .onAppear { withAnimation(.linear(duration: 3.6).repeatForever(autoreverses: false)) { isTurning = true } }
    }
}

/// A row for each month and a dot for each day.
private struct YearCalendar: View {
    let year: Int
    let days: [Int]
    let streak: ClosedRange<Int>
    @Environment(\.wrappedField) private var field
    @State private var began = Date.now

    var body: some View {
        TimelineView(.animation) { time in
            let shown = Int(time.date.timeIntervalSince(began) * 260)
            Canvas { context, size in
                let step = min(size.width / 31, size.height / 12)
                var day = 0
                for month in 1...12 {
                    let count = Calendar(identifier: .gregorian).range(of: .day, in: .month, for: Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: 1))!)!.count
                    for place in 0..<count {
                        defer { day += 1 }
                        guard day < shown, day < days.count else { continue }
                        let isStreak = streak.contains(day), dot = isStreak ? step * 0.82 : step * 0.6
                        let box = CGRect(x: (CGFloat(place) + 0.5) * step - dot / 2, y: (CGFloat(month) - 0.5) * step - dot / 2, width: dot, height: dot)
                        context.fill(Circle().path(in: box), with: .color(isStreak ? field.accent : field.ink.opacity(days[day] > 0 ? 0.55 : 0.16)))
                    }
                }
            }
        }
        .frame(width: 868, height: 336)
        .accessibilityHidden(true)
    }
}

private struct Bar: View {
    let share: Double
    let axis: Axis
    let step: Double
    let color: Color
    @State private var isShown = false

    var body: some View {
        GeometryReader { area in
            let length = isShown ? max(0.02, share) : 0
            UnevenRoundedRectangle(cornerRadii: axis == .vertical ? .init(topLeading: 10, topTrailing: 10) : .init(topLeading: 7, bottomLeading: 7, bottomTrailing: 7, topTrailing: 7))
                .fill(color)
                .frame(width: axis == .horizontal ? area.size.width * length : nil, height: axis == .vertical ? area.size.height * length : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: axis == .vertical ? .bottom : .leading)
        }
        .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.25).delay(step * 0.1)) { isShown = true } }
    }
}

private struct CountUp: View {
    let value: Double
    var after = 0.0
    @State private var began = Date.now

    var body: some View {
        TimelineView(.animation) { time in
            let done = min(1, max(0, (time.date.timeIntervalSince(began) - 0.3 - after) / 2.2))
            Text(Int((value * (1 - pow(1 - done, 4))).rounded()).formatted()).monospacedDigit()
        }
    }
}

/// Comes in after `step` tenths of a second.
private struct Entrance: ViewModifier {
    let step: Double
    let isStamp: Bool
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isShown || !isStamp ? 1 : 1.35)
            .offset(y: isShown || isStamp ? 0 : 70)
            .opacity(isShown ? 1 : 0)
            .onAppear { withAnimation(.spring(duration: isStamp ? 0.55 : 0.8, bounce: isStamp ? 0.35 : 0.1).delay(0.2 + step * 0.1)) { isShown = true } }
    }
}

private struct Detail: ViewModifier {
    let step: Double
    @Environment(\.wrappedField) private var field

    func body(content: Content) -> some View {
        content.font(.system(size: 38, weight: .semibold)).opacity(field.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 24).rise(step)
    }
}

private extension View {
    func rise(_ step: Double) -> some View { modifier(Entrance(step: step, isStamp: false)) }
    func stamp(_ step: Double) -> some View { modifier(Entrance(step: step, isStamp: true)) }
    func big(_ size: CGFloat) -> some View { titleStyle(size).lineLimit(1).minimumScaleFactor(0.3) }
    func detail(_ step: Double) -> some View { modifier(Detail(step: step)) }
}

private extension Int {
    func counted(_ word: String) -> String { "\(formatted()) \(word)\(self == 1 ? "" : "s")" }
}

private extension String {
    var sentenceCase: String { prefix(1).uppercased() + dropFirst() }

    /// Reads 2026-07 and 2026-07-21, which have no time zone.
    private var parsed: Date {
        let parts = split(separator: "-").compactMap { Int($0) }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts.first, month: parts.dropFirst().first, day: parts.count > 2 ? parts[2] : 1, hour: 12)) ?? .now
    }
    func month(_ style: Date.FormatStyle.Symbol.Month) -> String { parsed.formatted(.dateTime.month(style)) }
    var monthOfDay: String { month(.wide) }
    var day: String { parsed.formatted(.dateTime.day()) }
    /// From zero.
    var dayOfYear: Int { (Calendar(identifier: .gregorian).ordinality(of: .day, in: .year, for: parsed) ?? 1) - 1 }
    var dayAndMonth: String { parsed.formatted(.dateTime.month(.wide).day()) }
}

/// Shown in the Library while the season lasts.
struct WrappedBanner: View {
    let recap: Wrapped.Recap
    @Environment(\.openPage) private var openPage

    var body: some View {
        let palette = recap.palette, field = WrappedField(palette.first ?? "#84CC16")
        Button { openPage(.wrapped(recap)) } label: {
            HStack(spacing: 40) {
                Text(String(recap.year)).titleStyle(110)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your \(String(recap.year)) Wrapped is ready").font(.system(size: 36, weight: .bold))
                    Text(recap.minutes.map { "\(Int($0).formatted()) minutes of music" } ?? recap.totalPlays.counted("play")).font(.system(size: 28, weight: .medium)).opacity(0.75)
                }
                Spacer()
                HStack(spacing: -40) {
                    ForEach(Array(recap.covers(4).enumerated()), id: \.element) { place, cover in
                        Artwork(path: cover, size: .grid).frame(width: 150).rotationEffect(.degrees([-6, 5, -3, 8][place])).shadow(radius: 10, y: 5)
                    }
                }
            }
            .foregroundStyle(field.ink)
            .padding(.horizontal, 50)
            .frame(maxWidth: .infinity).frame(height: 210)
            .background(field.color)
            .clipShape(.rect(cornerRadius: 32))
        }
        .buttonStyle(.card)
        .focusSection()
    }
}
