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
    case player
    case lyrics
    case panel(PlayerPanel)
}

struct MainScreen: View {
    private enum Place: Hashable { case search, nowPlaying, library, artists, albums, songs, playlists, favorites, discover, settings }

    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var place = Place.library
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
                case .player: NowPlayingScreen()
                case .lyrics: LyricsScreen()
                case .panel(let panel): PlayerPanelScreen(panel: panel)
                }
            }
        }
        .environment(\.openPage, OpenPage(navigator: navigator))
        .onPlayPauseCommand { player.togglePlayPause() }
        .onChange(of: phase) { if phase == .active { model.refreshAbilities() } }
    }

    private var tabs: some View {
        TabView(selection: selection) {
            Tab(value: Place.search, role: .search) { NavigationStack { SearchScreen() } }
            Tab("Now Playing", systemImage: "waveform", value: Place.nowPlaying) { NothingPlaying() }
            TabSection("Your music") {
                Tab("Library", systemImage: "books.vertical", value: Place.library) { LibraryScreen() }
                Tab("Artists", systemImage: "music.microphone", value: Place.artists) { ArtistsScreen() }
                Tab("Albums", systemImage: "square.stack", value: Place.albums) { AlbumsScreen() }
                Tab("Songs", systemImage: "music.note", value: Place.songs) { SongsScreen() }
                Tab("Playlists", systemImage: "music.note.list", value: Place.playlists) { PlaylistsScreen() }
                Tab("Favorites", systemImage: "heart", value: Place.favorites) { FavoritesScreen() }
            }
            // On their own, these would be listed above the section.
            TabSection {
                Tab("Discover", systemImage: "safari", value: Place.discover) { DiscoverScreen() }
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
            if new == .nowPlaying, player.current != nil {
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
    var body: some View {
        ContentUnavailableView("Nothing playing", systemImage: "waveform", description: Text("Play something and it will show up here."))
    }
}
