import AurralKit
import SwiftUI

enum LibraryTab: String, CaseIterable { case overview = "Overview", albums = "Albums", artists = "Artists", tracks = "Tracks", genres = "Genres" }

/// The last album played, then the library's lists, with each kind in a tab.
struct LibraryScreen: View {
    @Binding var tab: LibraryTab
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var home: LibraryHome?
    /// Drawn once each time the app opens, so Back returns to the same albums.
    @State private var explore: [Album] = []
    @State private var hero: Album?
    @State private var decades: [Decade] = []
    @State private var decadesAt: Int?
    @State private var anniversaries: [(album: Album, years: Int)] = []
    @State private var error: String?
    @State private var attempt = 0
    @State private var loadedAt: (date: Date, plays: Int, arrivals: Int)?
    @FocusState private var heroIsFocused: Bool

    var body: some View {
        TabbedPage(tab: $tab) { tab in
            switch tab {
            case .overview: if let home { overview(home) } else { waiting }
            case .albums: AlbumsScreen()
            case .artists: ArtistsScreen()
            case .tracks: SongsScreen()
            case .genres: if let home { genres(home.genres) } else { waiting }
            }
        }
        .task(id: [attempt, model.activity.arrivals]) { await load() }
        // On its own, so it's tried again if this page was left too soon. Reads
        // the whole library, so only when there's something new, and not while
        // another tab needs the server.
        .task(id: [home == nil || tab != .overview ? 0 : 1, model.activity.arrivals]) {
            let arrivals = model.activity.arrivals
            guard home != nil, tab == .overview, decadesAt != arrivals, let found = try? await model.load({ try await $0.decades() }) else { return }
            decades = found
            anniversaries = found.anniversaries()
            decadesAt = arrivals
        }
    }

    @ViewBuilder private var waiting: some View {
        Group {
            if let error {
                LoadFailure(title: "Couldn’t load your Library", message: error) { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 700)
    }

    @ViewBuilder private func genres(_ genres: [LibraryGenre]) -> some View {
        if genres.isEmpty {
            ContentUnavailableView("No genres yet", systemImage: "guitars").frame(maxWidth: .infinity, minHeight: 700)
        } else {
            PageFrame(title: "Genres") {} content: {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(390), spacing: 40), count: 4), alignment: .leading, spacing: 40) {
                    ForEach(genres) { genre in
                        Button { openPage(.genre(genre)) } label: { GenreTile(genre: genre, width: 390) }.buttonStyle(.card)
                    }
                }
                .focusSection()
            }
        }
    }

    private func overview(_ home: LibraryHome) -> some View {
        VStack(alignment: .leading, spacing: 60) {
            if let offer = model.connect.offer {
                OfferBanner(offer: offer, focus: $heroIsFocused)
            } else if let hero {
                banner(hero, isPlayedBefore: home.played.contains(hero))
            }
            if let recap = model.wrapped, !model.isWrappedHidden { WrappedBanner(recap: recap) }
            shelf("Recently played", home.played.filter { $0.id != hero?.id })
            shelf("Recently added", home.newest)
            shelf("Explore", explore)
            if home.genres.count > 1 {
                Shelf(title: "Genres", items: Array(home.genres.prefix(20)), page: Page.genre, isTiled: true) { GenreTile(genre: $0) }
            }
            if decades.count > 1 { Shelf(title: "Decades", items: decades, page: Page.decade, isTiled: true) { DecadeTile(decade: $0) } }
            if home.newest.count + home.random.count > 3 { GuessBanner(covers: explore.compactMap(\.coverPath)) }
            if !anniversaries.isEmpty {
                Shelf(title: "Released on this day", items: anniversaries.map(\.album), page: Page.album) { album in
                    Card(title: album.title, subtitle: anniversaries.first { $0.album == album }.map { $0.years == 1 ? "A year ago" : "\($0.years) years ago" }, imagePath: album.coverPath)
                }
            }
            shelf("Most played", home.mostPlayed)
            shelf("Recently released", home.released)
            Button { openPage(.listening) } label: {
                Label("Your listening", systemImage: "chart.bar.fill").font(.system(size: 31, weight: .semibold)).padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
            .focusSection()
        }
        .padding(.bottom, 60)
        .defaultFocus($heroIsFocused, true)
    }

    private func banner(_ album: Album, isPlayedBefore: Bool) -> some View {
        HStack(alignment: .center, spacing: 50) {
            Artwork(path: album.coverPath, size: .grid).frame(width: 280).shadow(color: .black.opacity(0.4), radius: 30, y: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(isPlayedBefore ? "Jump back in" : "Recently added").font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                Text(album.title).titleStyle(76).lineLimit(1).minimumScaleFactor(0.6)
                Text([album.artist, album.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 30, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                HStack(spacing: 20) {
                    PlayButtons { try await model.play(album, shuffled: $0) }
                    Button("Open album") { openPage(.album(album)) }
                }
                .focused($heroIsFocused)
                .padding(.top, 28)
            }
        }
        .heroBackdrop(album.coverPath)
    }

    @ViewBuilder private func shelf(_ title: String, _ albums: [Album]) -> some View {
        if !albums.isEmpty {
            Shelf(title: title, items: albums, page: Page.album) { Card($0) }
        }
    }

    private func load() async {
        // Runs each time this page comes back, but only plays change it quickly.
        if let loadedAt, loadedAt.plays == model.plays.sent, loadedAt.arrivals == model.activity.arrivals, loadedAt.date.timeIntervalSinceNow > -600 { return }
        error = nil
        do {
            let plays = model.plays.sent, arrivals = model.activity.arrivals
            let new = try await model.load { try await $0.home() }
            if explore.isEmpty { explore = new.random }
            let playing = model.player.current?.albumID
            hero = new.played.first { $0.id != playing } ?? hero ?? new.newest.first
            home = new
            loadedAt = (.now, plays, arrivals)
        } catch is CancellationError {
        } catch {
            if home == nil { self.error = error.explanation }
        }
    }
}

private extension View {
    func heroBackdrop(_ path: String?) -> some View {
        padding(.top, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
            .background(alignment: .top) {
                ArtworkBackdrop(path: path, shade: 0.35)
                    .frame(width: 1920, height: 700)
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                    // To the edges of the screen, behind the menu too.
                    .offset(x: -MenuStrip.room / 2, y: -TopLine.height)
            }
    }
}

/// What's playing on another device, or was left there, ready to carry on here.
struct OfferBanner: View {
    let offer: Connect.Offer
    var focus: FocusState<Bool>.Binding
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    var body: some View {
        HStack(alignment: .center, spacing: 50) {
            Artwork(path: artworkPath, size: .grid).frame(width: 280).shadow(color: .black.opacity(0.4), radius: 30, y: 16)
            VStack(alignment: .leading, spacing: 0) {
                switch offer {
                case .live(let remote):
                    HStack(spacing: 14) {
                        Image(systemName: remote.device.symbol)
                        Text(remote.isPlaying ? "Playing on \(remote.device.shortName)" : "Paused on \(remote.device.shortName)")
                        PlayingBars(isPlaying: remote.isPlaying)
                    }
                    .font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                    details(title: remote.current?.title ?? "", artist: remote.current?.artist ?? "", place: "\(remote.position.clock) of \(remote.duration.clock)")
                    HStack(spacing: 20) {
                        Button("Play here", systemImage: "play.fill") {
                            Task { if await model.connect.playHere(remote.device) { openPage(.player) } }
                        }
                        .focused(focus)
                        Button("Control", systemImage: "appletvremote.gen4") {
                            model.connect.control(remote.device)
                            openPage(.player)
                        }
                    }
                    .padding(.top, 28)
                case .saved(let saved):
                    Text(model.connect.savedTitle).font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                    details(title: saved.song?.title ?? "", artist: saved.song?.artist ?? "", place: saved.changed.formatted(.relative(presentation: .named)))
                    HStack(spacing: 20) {
                        Button("Pick up", systemImage: "play.fill") {
                            model.connect.pickUpSaved()
                            openPage(.player)
                        }
                        .focused(focus)
                        Button("Dismiss") { model.connect.dismissSaved() }
                    }
                    .padding(.top, 28)
                }
            }
        }
        .heroBackdrop(artworkPath)
        .connectNotices()
    }

    @ViewBuilder private func details(title: String, artist: String, place: String) -> some View {
        Text(title).titleStyle(76).lineLimit(1).minimumScaleFactor(0.6)
        Text("\(artist) · \(place)").font(.system(size: 30, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).lineLimit(1)
    }

    private var artworkPath: String? {
        switch offer {
        case .live(let remote): remote.current?.artworkPath
        case .saved(let saved): saved.song?.artworkPath
        }
    }
}
