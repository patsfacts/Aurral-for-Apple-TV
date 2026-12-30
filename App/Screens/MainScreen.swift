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
    /// Over another page, where the main one can't be.
    case activity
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
        /// Not a page: it asks who's listening.
        case who
        /// Tabs of Discover and Library, and the player, for links.
        case nowPlaying, explore, releases, trending, artists, albums, songs = "tracks", genres
    }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var place = Place.discover
    @State private var discoverTab = DiscoverTab.home
    @State private var libraryTab = LibraryTab.overview
    @State private var favoritesTab = FavoritesTab.all
    @State private var navigator = Navigator()
    @State private var menu = MainMenu()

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
                case .activity:
                    ActivityScreen {
                        navigator.path = []
                        go(to: .discover)
                    }
                    .playingButton(isAlone: true)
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
        .onChange(of: model.pendingLink, initial: true) { model.takeLink().map(open) }
        #if DEBUG
        // For trying one screen: simctl launch … -link "play?id=1|upnext"
        .task { await Robot.follow(open) }
        .task {
            // Not again for the next person.
            guard model.visit == 0 else { return }
            for link in UserDefaults.standard.string(forKey: "link")?.split(separator: "|") ?? [] {
                // One for somebody goes the way it does from the Home Screen.
                if let url = URL(string: "aurral-tv://" + link) { if AppLink.person(url) == nil { open(url) } else { model.open(url) } }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        #endif
        .background { FocusRescue() }
        .overlay(alignment: .top) { ArrivalNote() }
        .overlay { TasteNote(isAtTop: navigator.path.last == .player) }
        .failureAlert("Couldn’t update your taste profile", Binding { model.taste.failure } set: { model.taste.failure = $0 })
        #if DEBUG
        .overlay(alignment: .bottomLeading) { RobotStatus(place: place.rawValue, path: navigator.path, isMenuOpen: menu.isOpen) }
        #endif
        .onPlayPauseCommand { model.deck.togglePlayPause() }
        // Nothing here can take the focus from what's over it.
        .disabled(model.isCovered)
        .accessibilityHidden(model.isCovered)
        .onAppear { model.willCover = { menu.cover(place) } }
        .onChange(of: model.isCovered) { if !model.isCovered { menu.uncover() } }
        .task(id: phase == .active) { if phase == .active { await model.activity.watch() } }
    }

    private func open(_ url: URL) {
        #if DEBUG
        if Robot.handles(url, model) { return }
        #endif
        switch AppLink(url) {
        case .place(.who): go(to: .who)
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
        menu.leave()
        let inDiscover: [Place: DiscoverTab] = [.discover: .home, .explore: .explore, .releases: .releases, .trending: .trending]
        let inLibrary: [Place: LibraryTab] = [.library: .overview, .albums: .albums, .artists: .artists, .songs: .tracks, .genres: .genres]
        if let tab = inDiscover[new] {
            discoverTab = tab
            place = .discover
        } else if let tab = inLibrary[new] {
            libraryTab = tab
            place = .library
        } else if new == .who {
            model.who = AppModel.Who(selected: model.people.currentID)
        } else if new == .nowPlaying {
            navigator.path = [model.deck.current == nil ? .devices : .player]
        } else {
            place = new
        }
    }

    private var tabs: some View {
        PageHost(choice: place, menu: menu) { place in
            page(place)
                .safeAreaPadding(.leading, MenuStrip.room)
                // Nothing on the page can take the focus while the menu is open.
                .disabled(menu.isOpen || model.isCovered)
                .accessibilityHidden(menu.isOpen || model.isCovered)
                .overlay { Color.black.opacity(menu.isOpen ? 0.42 : 0).ignoresSafeArea().allowsHitTesting(false).animation(MenuStrip.ease, value: menu.isOpen) }
                .environment(\.pageMenu, PageMenu(menu: menu, place: place))
                .environment(\.openPage, OpenPage(navigator: navigator))
                .environment(model)
                .environment(model.player)
                .environment(model.images)
        } strip: {
            MenuStrip(items: items, person: model.isAlone ? nil : model.people.current, menu: menu, place: $place) {
                model.who = AppModel.Who(selected: model.people.currentID)
            } goHome: {
                switch place {
                case .discover: discoverTab = .home
                case .library: libraryTab = .overview
                case .favorites: favoritesTab = .all
                default: break
                }
            }
            .disabled(model.isCovered)
            .accessibilityHidden(model.isCovered)
        }
        .ignoresSafeArea()
        .onChange(of: model.abilities.usesFlows) { if !model.abilities.usesFlows, place == .flows { place = .discover } }
    }

    @ViewBuilder private func page(_ place: Place) -> some View {
        switch place {
        // tvOS shows its dictation hint where the button would be.
        // No NavigationStack here: opening a result crashes with one inside another.
        case .search: SearchScreen().playingButton(isShown: false)
        case .favorites: FavoritesScreen(tab: $favoritesTab).playingButton()
        case .library: LibraryScreen(tab: $libraryTab).playingButton()
        case .flows: PlaylistsScreen(showsFlows: true).playingButton(isAlone: true)
        case .playlists: PlaylistsScreen().playingButton(isAlone: true)
        case .activity: ActivityScreen { go(to: .discover) }.playingButton(isAlone: true)
        case .settings: SettingsScreen().playingButton(isAlone: true)
        default: DiscoverScreen(tab: $discoverTab) { go(to: .library) }.playingButton()
        }
    }

    private var items: [MenuItem] {
        var items = [
            MenuItem(id: .search, title: "Search", symbol: "magnifyingglass"),
            MenuItem(id: .discover, title: "Discover", symbol: "sparkles"),
            MenuItem(id: .favorites, title: "Favorites", symbol: "heart"),
            MenuItem(id: .library, title: "Library", symbol: "books.vertical"),
        ]
        if model.abilities.usesFlows { items.append(MenuItem(id: .flows, title: "Flows", symbol: "water.waves")) }
        return items + [
            MenuItem(id: .playlists, title: "Playlists", symbol: "music.note.list"),
            MenuItem(id: .activity, title: model.activity.title, symbol: "arrow.down.to.line"),
            MenuItem(id: .settings, title: "Settings", symbol: "gearshape"),
        ]
    }
}
