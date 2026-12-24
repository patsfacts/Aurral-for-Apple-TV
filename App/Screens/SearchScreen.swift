import AurralKit
import SwiftUI

struct SearchScreen: View {
    private struct Catalog {
        let text: String
        let artists: [CatalogArtist], albums: [CatalogAlbum], songs: [Song]
        var isEmpty: Bool { artists.isEmpty && albums.isEmpty && songs.isEmpty }
    }

    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var results: SearchResults?
    @State private var searched = ""
    /// What isn't in the library, and the search it belongs to.
    @State private var catalog: Catalog?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                if let results, !results.isEmpty || catalog?.isEmpty == false {
                    if !results.artists.isEmpty { Shelf(title: "Artists", items: results.artists, page: Page.artist) { Card($0, width: 260) } }
                    if !results.albums.isEmpty { Shelf(title: "Albums", items: results.albums, page: Page.album) { Card($0) } }
                    if !results.songs.isEmpty { songs(results.songs) }
                    if !results.playlists.isEmpty { Shelf(title: "Playlists", items: results.playlists, page: Page.playlist) { Card($0) } }
                    if let catalog {
                        if !catalog.artists.isEmpty { Shelf(title: "Artists not in your Library", items: catalog.artists, page: Page.catalogArtist) { Card($0, width: 260) } }
                        if !catalog.albums.isEmpty { Shelf(title: "Albums not in your Library", items: catalog.albums, page: Page.catalogAlbum) { Card($0) } }
                        if !catalog.songs.isEmpty { songs(catalog.songs, title: "Tracks not in your Library") }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } else {
                    Group {
                        if let error {
                            LoadFailure(title: "Couldn’t search", message: error) { attempt += 1 }
                        } else if results != nil, catalog == nil {
                            ProgressView()
                        } else if results != nil {
                            ContentUnavailableView.search(text: searched)
                        } else {
                            ContentUnavailableView("Search for music", systemImage: "magnifyingglass", description: Text("Your Library first, then everything else."))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 500)
                }
            }
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .searchable(text: $text, prompt: "Artists, albums, tracks and playlists")
        .task(id: "\(attempt) \(text)") { await search() }
    }

    private func songs(_ songs: [Song], title: String = "Tracks") -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).titleStyle(38)
            LazyVStack(spacing: 4) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    SongButton(song: song, showsAlbum: true) { model.play(songs, from: index) }
                }
            }
            .padding(.horizontal, -28)
        }
        .focusSection()
    }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespaces)
        // Coming Back from a result runs this again.
        if query == searched, results != nil { return await searchCatalog(query) }
        error = nil
        guard !query.isEmpty else {
            searched = ""
            results = nil
            catalog = nil
            return
        }
        do {
            // Letters arrive one at a time.
            try await Task.sleep(for: .milliseconds(300))
            let found = try await model.load { try await $0.search(query) }
            try Task.checkCancellation()
            results = found
            searched = query
            await searchCatalog(query)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            results = nil
            self.error = error.explanation
        }
    }

    /// Slower, so it comes after the library's own results. Failing only
    /// means there's nothing more to show.
    private func searchCatalog(_ query: String) async {
        guard catalog?.text != query else { return }
        catalog = nil
        let found = try? await model.load { try await $0.searchCatalog(query) }
        guard !Task.isCancelled else { return }
        catalog = Catalog(text: query, artists: found?.artists ?? [], albums: found?.albums ?? [], songs: found?.songs ?? [])
    }
}
