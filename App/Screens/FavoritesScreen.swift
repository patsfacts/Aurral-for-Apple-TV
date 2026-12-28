import AurralKit
import SwiftUI

enum FavoritesTab: String, CaseIterable { case all = "All", tracks = "Tracks", albums = "Albums", artists = "Artists", playlists = "Playlists" }

/// Everything with a heart, newest first.
struct FavoritesScreen: View {
    @Binding var tab: FavoritesTab

    private struct Found { let albums: [Album]; let artists: [Artist]; let songs: [Song]; let playlists: [BrowsePlaylist] }

    @Environment(AppModel.self) private var model
    @State private var found: Found?
    @State private var error: String?
    @State private var attempt = 0

    private let query = SongQuery(sort: .newest, favoritesOnly: true)

    var body: some View {
        TabbedPage(tab: $tab) { kind in
            PageFrame(title: kind == .all ? "Favorites" : kind.rawValue, catchesUp: true) {
                if kind == .all || kind == .tracks, found?.songs.isEmpty == false { PlayButtons { try await model.play(query, shuffled: $0) } }
            } content: {
                if let found {
                    list(found, kind)
                } else if let error {
                    LoadFailure(title: "Couldn’t load your favorites", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 600)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 600)
                }
            }
        }
        .task(id: attempt) { await load() }
    }

    @ViewBuilder private func list(_ found: Found, _ kind: FavoritesTab) -> some View {
        switch kind {
        case .all:
            if found.albums.isEmpty, found.artists.isEmpty, found.songs.isEmpty, found.playlists.isEmpty {
                nothing("favorites", "Select the heart on a track, album or artist to keep it here.")
            } else {
                VStack(alignment: .leading, spacing: 60) {
                    if !found.albums.isEmpty { Shelf(title: "Albums", items: found.albums, page: Page.album) { Card($0) } }
                    if !found.artists.isEmpty { Shelf(title: "Artists", items: found.artists, page: Page.artist) { Card($0) } }
                    if !found.playlists.isEmpty { Shelf(title: "Playlists", items: found.playlists, page: Page.browse) { Card($0) } }
                    if !found.songs.isEmpty { songs(found.songs, title: "Tracks") }
                }
            }
        case .tracks: if found.songs.isEmpty { nothing("favorite tracks") } else { songs(found.songs) }
        case .albums: if found.albums.isEmpty { nothing("favorite albums") } else { CardGrid(items: found.albums, page: Page.album) { Card($0, width: SixAcross.main.width) } }
        case .artists: if found.artists.isEmpty { nothing("favorite artists") } else { CardGrid(items: found.artists, page: Page.artist) { Card($0, width: SixAcross.main.width) } }
        case .playlists:
            if found.playlists.isEmpty {
                nothing("favorite playlists", "Playlists from Discover that you favorite on your phone or computer show up here.")
            } else {
                CardGrid(items: found.playlists, page: Page.browse) { Card($0, width: SixAcross.main.width) }
            }
        }
    }

    private func nothing(_ what: String, _ advice: String = "Select the heart to keep something here.") -> some View {
        ContentUnavailableView("No \(what) yet", systemImage: "heart", description: Text(advice)).frame(maxWidth: .infinity, minHeight: 600)
    }

    private func songs(_ songs: [Song], title: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if let title { Text(title).titleStyle(38) }
            LazyVStack(spacing: 4) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    SongButton(song: song, showsAlbum: true) {
                        model.play(songs, from: index, then: AppModel.SongSource(query: query, offset: songs.count))
                    }
                }
            }
            .padding(.horizontal, -28)
        }
        .focusSection()
    }

    /// Runs again on each visit, because hearts change on other pages.
    private func load() async {
        error = nil
        do {
            async let albums = model.load { try await $0.albums(sort: .newest, pageSize: 100, favoritesOnly: true).items }
            async let artists = model.load { try await $0.artists(sort: .newest, pageSize: 100, favoritesOnly: true).items }
            async let songs = model.load { try await $0.songs(query).songs }
            // These come from elsewhere, and shouldn't hold up the rest.
            async let playlists = try? model.load { try await $0.favoritePlaylists() }
            found = try await Found(albums: albums, artists: artists, songs: songs, playlists: playlists ?? [])
        } catch is CancellationError {
        } catch {
            if found == nil { self.error = error.explanation }
        }
    }
}
