import AurralKit
import SwiftUI

struct AlbumsScreen: View {
    /// A NavigationLink inside a tab doesn't reach the stack around the tabs.
    let open: (Album) -> Void

    @Environment(AppModel.self) private var model
    @AppStorage("albumSort") private var sort = AlbumSort.newest
    @State private var albums: [Album] = []
    @State private var nextPage: Int? = 1
    @State private var isLoading = false
    @State private var error: String?
    @State private var reload = 0
    @State private var loaded: String?
    @State private var opened: Album.ID?
    @FocusState private var focusedAlbum: Album.ID?

    private let columns = Array(repeating: GridItem(.fixed(260), spacing: 40, alignment: .top), count: 6)

    var body: some View {
        ScrollView {
            HStack {
                Text("Albums").titleStyle(57)
                Spacer()
                Menu("Sort: \(sort.label)", systemImage: "chevron.down") {
                    Picker("Sort", selection: $sort) {
                        ForEach(AlbumSort.allCases) { Text($0.label).tag($0) }
                    }
                }
            }
            .padding(.top, 60)
            .padding(.bottom, 30)
            .focusSection()

            if albums.isEmpty {
                emptyState.frame(maxWidth: .infinity, minHeight: 600)
            } else {
                LazyVGrid(columns: columns, spacing: 60) {
                    ForEach(albums) { album in
                        Button {
                                opened = album.id
                                open(album)
                            } label: { AlbumCard(album: album) }
                            .buttonStyle(.borderless)
                            .focused($focusedAlbum, equals: album.id)
                            .onAppear { if album.id == albums.suffix(18).first?.id { Task { await loadMore() } } }
                    }
                }
                .focusSection()
            }
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .defaultFocus($focusedAlbum, opened ?? albums.first?.id, priority: .userInitiated)
        .task(id: request) {
            // This also runs when Back returns here, which must keep the
            // listener's place in the list.
            guard loaded != request || albums.isEmpty else { return }
            let isFirstLoad = loaded == nil
            loaded = request
            opened = nil
            albums = []
            nextPage = 1
            isLoading = false
            await loadMore()
            if isFirstLoad { focusedAlbum = albums.first?.id }
        }
    }

    private var request: String { "\(sort.rawValue) \(reload)" }

    @ViewBuilder private var emptyState: some View {
        if let error {
            ContentUnavailableView {
                Label("Couldn’t load your albums", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") { reload += 1 }
            }
        } else if nextPage == nil {
            ContentUnavailableView {
                Label("No music yet", systemImage: "square.stack")
            } description: {
                Text("Add music in Aurral on your phone or computer, and it will show up here.")
            } actions: {
                Button("Check again") { reload += 1 }
            }
        } else {
            ProgressView()
        }
    }

    private func loadMore() async {
        guard !isLoading, let page = nextPage else { return }
        isLoading = true
        error = nil
        let sort = sort
        do {
            let result = try await model.load { try await $0.albums(sort: sort, page: page) }
            guard !Task.isCancelled, sort == self.sort else { return }
            // The library can change between pages and repeat an album.
            let known = Set(albums.map(\.id))
            albums += result.items.filter { !known.contains($0.id) }
            nextPage = result.hasMore ? page + 1 : nil
        } catch is CancellationError {
            return
        } catch {
            guard sort == self.sort else { return }
            self.error = (error as? AurralError)?.errorDescription ?? "Something went wrong. Try again."
        }
        isLoading = false
    }
}

private struct AlbumCard: View {
    let album: Album

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(path: album.coverPath, size: .grid)
                .frame(width: 260, height: 260)
                .hoverEffect(.highlight)
                .padding(.bottom, 28)
            Text(album.title).font(.system(size: 28, weight: .medium)).lineLimit(1)
            Text(album.artist).font(.system(size: 24)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 260, alignment: .leading)
    }
}

extension AlbumSort {
    var label: String {
        switch self {
        case .newest: "Recently added"
        case .name: "Name"
        case .artist: "Artist"
        case .played: "Recently played"
        case .plays: "Most played"
        case .released: "Release date"
        case .random: "Random"
        }
    }
}
