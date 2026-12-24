import AurralKit
import SwiftUI

struct ArtistScreen: View {
    let artist: Artist

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var albums: [Album]?
    @State private var topSongs: [Song] = []
    /// From outside the library, so it can take longer.
    @State private var story: CatalogArtistPage?
    @State private var shows: [Show] = []
    @State private var error: String?
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    /// The order of the artist's albums, and the songs on them.
    private var everything: SongQuery { SongQuery(sort: .artist, artistID: artist.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                ArtistHeader(name: artist.name, summary: summary, imagePath: artist.imagePath) {
                    PlayButtons(focus: $playIsFocused) { try await model.play(everything, shuffled: $0) }.disabled(albums?.isEmpty == true)
                    if let id = artist.favoriteID { FavoriteButton(id: id, isListed: artist.isFavorite) }
                    RadioButton(seed: RadioSeed(artist: artist.name, mbid: artist.mbid))
                }
                if let albums {
                    if !topSongs.isEmpty { TopSongs(songs: topSongs) }
                    if albums.isEmpty {
                        ContentUnavailableView("Nothing downloaded yet", systemImage: "music.microphone", description: Text("Albums show up here as they arrive.")).frame(maxWidth: .infinity, minHeight: 400)
                    } else {
                        AlbumGrid(title: "In Library", items: albums, page: Page.album, showAll: artist.mbid.map { .catalogArtist(CatalogArtist(id: $0, name: artist.name, imagePath: artist.imagePath)) }) {
                            Card($0, showsYear: true)
                        }
                    }
                    if !shows.isEmpty { ShowList(title: "On tour", shows: shows, artist: artist.name) }
                    if let story {
                        if !story.similar.isEmpty { Shelf(title: "Fans also like", items: story.similar, page: Page.catalogArtist) { Card($0) } }
                        if let bio = story.bio { AboutCard(name: artist.name, bio: bio, imagePath: artist.imagePath) }
                    }
                } else if let error {
                    LoadFailure(title: "Couldn’t load this artist", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 400)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 400)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($playIsFocused, true)
        .task(id: attempt) { await load() }
        // Tried again on coming back, if the page was left before it arrived.
        .task { if story == nil, let id = artist.mbid { story = try? await model.load { try await $0.page(for: CatalogArtist(id: id, name: artist.name)) } } }
        .task { if shows.isEmpty, let id = artist.mbid { shows = (try? await model.load { try await $0.shows(artistMBID: id) }) ?? [] } }
    }

    private var summary: String {
        [(artist.albumCount ?? albums?.count)?.albums, artist.songCount?.tracks].compactMap { $0 }.joined(separator: ", ")
    }

    private func load() async {
        guard albums == nil else { return }
        error = nil
        do {
            async let top = model.load { try await $0.songs(SongQuery(sort: .plays, artistID: artist.id), limit: 6).songs }
            let found = try await model.load { try await $0.albums(sort: .released, pageSize: 100, artistID: artist.id).items }
            topSongs = (try? await top) ?? []
            albums = found
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}
