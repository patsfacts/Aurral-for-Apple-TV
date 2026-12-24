import AurralKit
import SwiftUI

struct ArtistScreen: View {
    let artist: Artist

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var albums: [Album]?
    @State private var topSongs: [Song] = []
    @State private var error: String?
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    /// The order of the artist's albums, and the songs on them.
    private var everything: SongQuery { SongQuery(sort: .artist, artistID: artist.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                header
                if let albums {
                    if !topSongs.isEmpty { songs }
                    Text("Albums").titleStyle(38).padding(.bottom, -26)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(320), spacing: 40, alignment: .top), count: 5), spacing: 60) {
                        ForEach(albums) { album in
                            Button { openPage(.album(album)) } label: { Card(album, showsYear: true) }.buttonStyle(.borderless)
                        }
                    }
                    .focusSection()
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
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(artist.name).titleStyle(120).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: 1200, alignment: .leading)
            Text(summary).font(.system(size: 30, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            HStack(spacing: 20) {
                PlayButtons { try await model.play(everything, shuffled: $0) }
                if let id = artist.favoriteID { FavoriteButton(id: id, isListed: artist.isFavorite) }
            }
            .focused($playIsFocused)
            .padding(.top, 36)
        }
        .padding(.top, 100)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .background(alignment: .topTrailing) {
            Artwork(path: artist.imagePath, size: .large, cornerRadius: 0, placeholder: nil)
                .frame(width: 1080, height: 1080)
                .mask {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .center)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.2), .init(color: .clear, location: 0.6)], startPoint: .top, endPoint: .bottom))
                }
                .opacity(0.75)
                .offset(x: 80, y: -120)
                .allowsHitTesting(false)
        }
    }

    private var songs: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Top songs").titleStyle(38)
            // Down each column, then across.
            HStack(alignment: .top, spacing: 60) {
                ForEach([0, 3], id: \.self) { column in
                    VStack(spacing: 4) {
                        ForEach(Array(topSongs.enumerated().dropFirst(column).prefix(3)), id: \.element.id) { index, song in
                            SongButton(song: song, subtitle: song.album) { model.play(topSongs, from: index) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, -28)
        }
        .focusSection()
    }

    private var summary: String {
        [(artist.albumCount ?? albums?.count)?.albums, artist.songCount?.songs].compactMap { $0 }.joined(separator: ", ")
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
