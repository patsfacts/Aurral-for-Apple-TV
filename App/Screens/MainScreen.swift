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
        case search, discover, favorites, library, flows, playlists, activity, settings
        /// Tabs of Discover and Library, and the player, for links.
        case nowPlaying, explore, releases, trending, artists, albums, songs = "tracks", genres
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
                case .album(let album): AlbumScreen(album: album).playingButton(isAlone: true)
                case .artist(let artist): ArtistScreen(artist: artist).playingButton(isAlone: true)
                case .playlist(let playlist): PlaylistScreen(playlist: playlist).playingButton(isAlone: true)
                case .catalogAlbum(let album): CatalogAlbumScreen(album: album).playingButton(isAlone: true)
                case .catalogArtist(let artist): CatalogArtistScreen(artist: artist).playingButton(isAlone: true)
                case .follow(let artist): FollowScreen(artist: artist)
                case .browse(let playlist): BrowsePlaylistScreen(playlist: playlist).playingButton(isAlone: true)
                case .topic(let topic): TopicScreen(topic: topic).playingButton(isAlone: true)
                case .review: ReviewScreen()
                case .equalizer: EqualizerScreen()
                case .downloads(let group): DownloadsScreen(group: group).playingButton(isAlone: true)
                case .devices: DevicesScreen()
                case .addToPlaylist(let songs): AddToPlaylistScreen(songs: songs)
                case .genre(let genre): GenreScreen(genre: genre).playingButton(isAlone: true)
                case .decade(let decade): DecadeScreen(decade: decade).playingButton(isAlone: true)
                case .credits(let title, let path, let credits): CreditsScreen(title: title, artworkPath: path, credits: credits).playingButton(isAlone: true)
                case .about(let name, let bio, let imagePath): AboutScreen(name: name, bio: bio, imagePath: imagePath)
                case .wrapped(let recap): WrappedScreen(recap: recap)
                case .guess: GuessScreen()
                case .listening: ListeningScreen().playingButton(isAlone: true)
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
        } else if new == .nowPlaying {
            navigator.path = [model.deck.current == nil ? .devices : .player]
        } else {
            place = new
        }
    }

    private var tabs: some View {
        TabView(selection: $place) {
            Tab(value: Place.search, role: .search) { NavigationStack { SearchScreen() }.playingButton(isAlone: true) }
            TabSection {
                Tab("Discover", systemImage: "sparkles", value: Place.discover) { DiscoverScreen(tab: $discoverTab) { go(to: .library) }.playingButton() }
                Tab("Favorites", systemImage: "heart", value: Place.favorites) { FavoritesScreen().playingButton() }
                Tab("Library", systemImage: "books.vertical", value: Place.library) { LibraryScreen(tab: $libraryTab).playingButton() }
                if model.abilities.usesFlows { Tab("Flows", systemImage: "water.waves", value: Place.flows) { PlaylistsScreen(showsFlows: true).playingButton(isAlone: true) } }
            }
            TabSection {
                Tab("Playlists", systemImage: "music.note.list", value: Place.playlists) { PlaylistsScreen().playingButton(isAlone: true) }
            }
            TabSection {
                Tab(model.activity.title, systemImage: "arrow.down.to.line", value: Place.activity) { ActivityScreen { go(to: .discover) }.playingButton(isAlone: true) }
                Tab("Settings", systemImage: "gearshape", value: Place.settings) { SettingsScreen().playingButton(isAlone: true) }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}
