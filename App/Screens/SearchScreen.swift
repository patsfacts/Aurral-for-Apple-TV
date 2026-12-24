import AurralKit
import SwiftUI

struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var results: SearchResults?
    @State private var searched = ""
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                if let results, !results.isEmpty {
                    if !results.artists.isEmpty { Shelf(title: "Artists", items: results.artists, page: Page.artist) { Card($0, width: 260) } }
                    if !results.albums.isEmpty { Shelf(title: "Albums", items: results.albums, page: Page.album) { Card($0) } }
                    if !results.songs.isEmpty { songs(results.songs) }
                    if !results.playlists.isEmpty { Shelf(title: "Playlists", items: results.playlists, page: Page.playlist) { Card($0) } }
                } else {
                    Group {
                        if let error {
                            LoadFailure(title: "Couldn’t search", message: error) { attempt += 1 }
                        } else if results != nil {
                            ContentUnavailableView.search(text: searched)
                        } else {
                            ContentUnavailableView("Search your library", systemImage: "magnifyingglass", description: Text("Artists, albums, songs and playlists."))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 500)
                }
            }
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .searchable(text: $text, prompt: "Artists, albums, songs and playlists")
        .task(id: "\(attempt) \(text)") { await search() }
    }

    private func songs(_ songs: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Songs").titleStyle(38)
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
        if query == searched, results != nil { return }
        error = nil
        guard !query.isEmpty else {
            searched = ""
            results = nil
            return
        }
        do {
            // Letters arrive one at a time.
            try await Task.sleep(for: .milliseconds(300))
            let found = try await model.load { try await $0.search(query) }
            try Task.checkCancellation()
            results = found
            searched = query
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            results = nil
            self.error = error.explanation
        }
    }
}
