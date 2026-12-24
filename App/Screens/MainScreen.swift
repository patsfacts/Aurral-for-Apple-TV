import AurralKit
import PlaybackKit
import SwiftUI

/// Everything that opens over the tabs. One stack holds them all, so each press
/// of Back goes up exactly one level; a full-screen cover closes all at once.
enum Page: Hashable {
    case album(Album)
    case artist(Artist)
    case playlist(Playlist)
    case catalogAlbum(CatalogAlbum)
    case catalogArtist(CatalogArtist)
    case follow(CatalogArtist)
    case browse(BrowsePlaylist)
    case topic(Topic)
    case review
    case equalizer
    case downloads(ActivityGroup)
    case devices
    case addToPlaylist([Song])
    case genre(LibraryGenre)
    case decade(Decade)
    case credits(title: String, artworkPath: String?, AlbumCredits)
    case about(name: String, bio: String, imagePath: String?)
    case wrapped(Wrapped.Recap)
    case guess
    case listening
    case player
    case visualizer
    case lyrics
    case panel(PlayerPanel)
}

struct MainScreen: View {
    enum Place: String, Hashable {
        case search, nowPlaying, discover, favorites, library, flows, playlists, activity, settings
        /// Tabs of Discover and Library, for links.
        case explore, releases, trending, artists, albums, songs = "tracks", genres
    }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var place = Place.discover
    @State private var discoverTab = DiscoverTab.home
    @State private var libraryTab = LibraryTab.overview
    @State private var navigator = Navigator()

    var body: some View {
        NavigationStack(path: $navigator.path) {
            tabs.navigationDestination(for: Page.self) { page in
                switch page {
                case .album(let album): AlbumScreen(album: album).playingStatus()
                case .artist(let artist): ArtistScreen(artist: artist).playingStatus()
                case .playlist(let playlist): PlaylistScreen(playlist: playlist).playingStatus()
                case .catalogAlbum(let album): CatalogAlbumScreen(album: album).playingStatus()
                case .catalogArtist(let artist): CatalogArtistScreen(artist: artist).playingStatus()
                case .follow(let artist): FollowScreen(artist: artist)
                case .browse(let playlist): BrowsePlaylistScreen(playlist: playlist).playingStatus()
                case .topic(let topic): TopicScreen(topic: topic).playingStatus()
                case .review: ReviewScreen()
                case .equalizer: EqualizerScreen()
                case .downloads(let group): DownloadsScreen(group: group).playingStatus()
                case .devices: DevicesScreen()
                case .addToPlaylist(let songs): AddToPlaylistScreen(songs: songs)
                case .genre(let genre): GenreScreen(genre: genre).playingStatus()
                case .decade(let decade): DecadeScreen(decade: decade).playingStatus()
                case .credits(let title, let path, let credits): CreditsScreen(title: title, artworkPath: path, credits: credits).playingStatus()
                case .about(let name, let bio, let imagePath): AboutScreen(name: name, bio: bio, imagePath: imagePath)
                case .wrapped(let recap): WrappedScreen(recap: recap)
                case .guess: GuessScreen()
                case .listening: ListeningScreen().playingStatus()
                case .player: NowPlayingScreen()
                case .visualizer: VisualizerScreen()
                case .lyrics: LyricsScreen()
                case .panel(let panel): PlayerPanelScreen(panel: panel)
                }
            }
        }
        .environment(\.openPage, OpenPage(navigator: navigator))
        .onOpenURL { open($0) }
        #if DEBUG
        // For trying one screen: simctl launch … -link "play?id=1|upnext"
        .task {
            for link in UserDefaults.standard.string(forKey: "link")?.split(separator: "|") ?? [] {
                URL(string: "aurral-tv://" + link).map(open)
                try? await Task.sleep(for: .seconds(3))
            }
        }
        #endif
        .overlay(alignment: .top) { ArrivalNote() }
        .onPlayPauseCommand { model.deck.togglePlayPause() }
        .onChange(of: phase) { if phase == .active { model.refreshAbilities() } }
        .task(id: phase == .active) { if phase == .active { await model.activity.watch() } }
    }

    private func open(_ url: URL) {
        switch AppLink(url) {
        case .place(let new):
            navigator.path = []
            go(to: new)
        case .page(let page): navigator.path = [page]
        case .play(let album, let start):
            navigator.path = [.album(album)]
            Task {
                guard (try? await model.play(album, from: start)) != nil else { return }
                navigator.path = [.album(album), .player]
            }
        case .control(let playsHere):
            guard let device = model.connect.others.first(where: \.hasQueue) else { return }
            Task {
                if playsHere { await model.connect.playHere(device) } else { model.connect.control(device) }
                navigator.path = [.player]
            }
        case .wrapped:
            if let recap = model.wrapped { navigator.path = [.wrapped(recap)] }
        case .pickUp:
            model.connect.pickUpSaved()
            navigator.path = [.player]
        case .moveThere:
            guard let device = model.connect.others.first else { return }
            Task { await model.connect.move(to: device) }
        case nil: break
        }
    }

    private func go(to new: Place) {
        let inDiscover: [Place: DiscoverTab] = [.discover: .home, .explore: .explore, .releases: .releases, .trending: .trending]
        let inLibrary: [Place: LibraryTab] = [.library: .overview, .albums: .albums, .artists: .artists, .songs: .tracks, .genres: .genres]
        if let tab = inDiscover[new] {
            discoverTab = tab
            place = .discover
        } else if let tab = inLibrary[new] {
            libraryTab = tab
            place = .library
        } else {
            place = new
        }
    }

    private var tabs: some View {
        TabView(selection: selection) {
            Tab(value: Place.search, role: .search) { NavigationStack { SearchScreen() } }
            Tab("Now Playing", systemImage: "waveform", value: Place.nowPlaying) { NothingPlaying() }
            TabSection {
                Tab("Discover", systemImage: "sparkles", value: Place.discover) { DiscoverScreen(tab: $discoverTab) { go(to: .library) } }
                Tab("Favorites", systemImage: "heart", value: Place.favorites) { FavoritesScreen() }
                Tab("Library", systemImage: "books.vertical", value: Place.library) { LibraryScreen(tab: $libraryTab) }
                if model.abilities.usesFlows { Tab("Flows", systemImage: "water.waves", value: Place.flows) { PlaylistsScreen(showsFlows: true) } }
            }
            TabSection {
                Tab("Playlists", systemImage: "music.note.list", value: Place.playlists) { PlaylistsScreen() }
            }
            TabSection {
                Tab(model.activity.title, systemImage: "arrow.down.to.line", value: Place.activity) { ActivityScreen { go(to: .discover) } }
                Tab("Settings", systemImage: "gearshape", value: Place.settings) { SettingsScreen() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .playingStatus()
    }

    /// Choosing Now Playing opens the player over the current page, so Back
    /// returns to where the listener was.
    private var selection: Binding<Place> {
        Binding {
            place
        } set: { new in
            if new == .nowPlaying, model.deck.current != nil {
                navigator.path.append(.player)
            } else {
                place = new
            }
        }
    }
}

private extension View {
    func playingStatus() -> some View {
        overlay(alignment: .topTrailing) {
            PlayingStatus()
                .padding(.top, 53)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }
}

private struct NothingPlaying: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.connect.others.isEmpty && model.connect.saved == nil {
            ContentUnavailableView("Nothing playing", systemImage: "waveform", description: Text("Play something and it will show up here."))
        } else {
            DevicesScreen()
        }
    }
}
