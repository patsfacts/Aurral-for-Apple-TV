import AurralKit
import SwiftUI

/// Everything with a heart, newest first.
struct FavoritesScreen: View {
    private struct Found { let albums: [Album]; let artists: [Artist]; let songs: [Song] }

    @Environment(AppModel.self) private var model
    @State private var found: Found?
    @State private var error: String?
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    private let query = SongQuery(sort: .newest, favoritesOnly: true)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                HStack(spacing: 20) {
                    Text("Favorites").titleStyle(57)
                    Spacer()
                    if found?.songs.isEmpty == false {
                        HStack(spacing: 20) { PlayButtons { try await model.play(query, shuffled: $0) } }.focused($playIsFocused)
                    }
                }
                .focusSection()
                if let found {
                    if found.albums.isEmpty, found.artists.isEmpty, found.songs.isEmpty {
                        ContentUnavailableView("No favorites yet", systemImage: "heart", description: Text("Select the heart on a track, album or artist to keep it here."))
                            .frame(maxWidth: .infinity, minHeight: 600)
                            .focusable()
                    }
                    if !found.albums.isEmpty { Shelf(title: "Albums", items: found.albums, page: Page.album) { Card($0) } }
                    if !found.artists.isEmpty { Shelf(title: "Artists", items: found.artists, page: Page.artist) { Card($0) } }
                    if !found.songs.isEmpty { songs(found.songs) }
                } else if let error {
                    LoadFailure(title: "Couldn’t load your favorites", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 600)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 600)
                }
            }
            .padding(.top, 60)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .task(id: attempt) { await load() }
    }

    private func songs(_ songs: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Tracks").titleStyle(38)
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
            found = try await Found(albums: albums, artists: artists, songs: songs)
        } catch is CancellationError {
        } catch {
            if found == nil { self.error = error.explanation }
        }
    }
}
