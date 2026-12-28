import AurralKit
import SwiftUI

struct ArtistScreen: View {
    private let given: Artist
    /// From an album or a song there's only an id and a name. The rest comes
    /// later: the picture, the heart, and who they are outside the library.
    @State private var found: Artist?
    private var artist: Artist { found ?? given }

    init(artist: Artist) { given = artist }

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
    @FocusState private var catalogIsFocused: Bool

    /// The order of the artist's albums, and the songs on them.
    private var everything: SongQuery { SongQuery(sort: .artist, artistID: artist.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                ArtistHeader(name: artist.name, summary: summary, imagePath: artist.imagePath) {
                    PlayButtons(focus: $playIsFocused) { try await model.play(everything, shuffled: $0) }.disabled(albums?.isEmpty == true)
                    if let catalog {
                        PillButton("Catalog", systemImage: "square.grid.2x2") { openPage(catalog) }.accessibilityLabel("Catalog, everything by \(artist.name)").focused($catalogIsFocused)
                    }
                    if let id = artist.favoriteID { FavoriteButton(id: id, isListed: artist.isFavorite) }
                    RadioButton(seed: RadioSeed(artist: artist.name, mbid: artist.mbid))
                }
                if let albums {
                    if !topSongs.isEmpty { TopSongs(songs: topSongs) }
                    if albums.isEmpty {
                        ContentUnavailableView {
                            Label("Nothing downloaded yet", systemImage: "music.microphone")
                        } description: {
                            Text("Albums show up here as they arrive.")
                        } actions: {
                            if let catalog { Button("Show all") { openPage(catalog) } }
                        }
                        .frame(maxWidth: .infinity, minHeight: 400)
                    } else {
                        AlbumGrid(title: "In Library", items: albums, page: Page.album, showAll: catalog) {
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
        .pageScroll()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($playIsFocused, true)
        .task(id: attempt) { await load() }
        .task { if found == nil, given.mbid == nil || given.imagePath == nil { found = try? await model.load { try await $0.artist(id: given.id) } } }
        // Tried again on coming back, if the page was left before it arrived.
        .task(id: artist.mbid) { if story == nil, let id = artist.mbid { story = try? await model.load { try await $0.page(for: CatalogArtist(id: id, name: artist.name)) } } }
        .task(id: artist.mbid) { if shows.isEmpty, let id = artist.mbid { shows = (try? await model.load { try await $0.shows(artistMBID: id) }) ?? [] } }
    }

    private var catalog: Page? { artist.mbid.map { .catalogArtist(CatalogArtist(id: $0, name: artist.name, imagePath: artist.imagePath)) } }

    /// How much more there is, once that's known. It's what the Catalog button leads to.
    private var summary: String {
        let owned = albums?.count ?? artist.albumCount ?? 0, all = story?.releases.count { !$0.isShort } ?? 0
        if all > owned { return owned == 0 ? "Nothing in Library, \(all.albums) in the catalog" : "\(owned.albums) in Library, \(all) in the catalog" }
        return [(artist.albumCount ?? albums?.count)?.albums, artist.songCount?.tracks].compactMap { $0 }.joined(separator: ", ")
    }

    private func load() async {
        guard albums == nil else { return }
        error = nil
        do {
            async let top = model.load { try await $0.songs(SongQuery(sort: .plays, artistID: artist.id), limit: 6).songs }
            let owned = try await model.load { try await $0.albums(sort: .released, pageSize: 100, artistID: artist.id).items }
            topSongs = (try? await top) ?? []
            albums = owned
            if owned.isEmpty { catalogIsFocused = true }
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}
