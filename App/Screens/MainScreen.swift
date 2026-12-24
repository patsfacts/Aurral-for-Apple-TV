import AurralKit
import PlaybackKit
import SwiftUI

/// Everything that opens over the tabs. One stack holds them all, so each press
/// of Back goes up exactly one level; a full-screen cover closes all at once.
enum Page: Hashable {
    case album(Album)
    case player
    case lyrics
    case panel(PlayerPanel)
}

struct MainScreen: View {
    private enum Section: Hashable { case nowPlaying, albums, settings }

    @Environment(Player.self) private var player
    @State private var section = Section.albums
    @State private var path: [Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            tabs.navigationDestination(for: Page.self) { page in
                switch page {
                case .album(let album): AlbumScreen(album: album, showPlayer: showPlayer).playingStatus()
                case .player: NowPlayingScreen()
                case .lyrics: LyricsScreen()
                case .panel(let panel): PlayerPanelScreen(panel: panel)
                }
            }
        }
        .onPlayPauseCommand { player.togglePlayPause() }
    }

    private var tabs: some View {
        TabView(selection: selection) {
            Tab("Now Playing", systemImage: "waveform", value: .nowPlaying) {
                NothingPlaying()
            }
            Tab("Albums", systemImage: "square.stack", value: .albums) {
                AlbumsScreen(open: { path.append(.album($0)) })
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsScreen()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .playingStatus()
    }

    private func showPlayer() { path.append(.player) }

    /// Choosing Now Playing opens the player over the current page, so Back
    /// returns to where the listener was.
    private var selection: Binding<Section> {
        Binding {
            section
        } set: { new in
            if new == .nowPlaying, player.current != nil {
                showPlayer()
            } else {
                section = new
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
        ContentUnavailableView("Nothing playing", systemImage: "waveform", description: Text("Play an album and it will show up here."))
    }
}
