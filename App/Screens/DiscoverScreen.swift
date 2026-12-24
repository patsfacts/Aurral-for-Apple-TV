import AurralKit
import SwiftUI

/// Music that isn't in the library yet, and mixes of what is.
struct DiscoverScreen: View {
    @Environment(AppModel.self) private var model
    @State private var home: Recommendations?
    @State private var mixes: [BrowsePlaylist] = []
    @State private var discoveries: [BrowsePlaylist] = []
    @State private var explore: TopicPage?
    @State private var charts: Charts?
    @State private var error: String?
    @State private var attempt = 0
    @State private var loadedAt: Date?

    private var playlists: [BrowsePlaylist] { discoveries + (explore?.suggested ?? []) + [charts?.songs].compactMap(\.self) }
    private var isEmpty: Bool { home?.artists.isEmpty != false && home?.releases.isEmpty != false && mixes.isEmpty && playlists.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                if isEmpty {
                    nothing.frame(maxWidth: .infinity, minHeight: 800)
                } else {
                    shelf("Recommended artists", home?.artists ?? [], Page.catalogArtist) { Card($0) }
                    shelf("From your library", mixes, Page.browse) { Card($0) }
                    shelf("Playlists you might like", playlists, Page.browse) { Card($0) }
                    shelf("New releases from your artists", home?.releases ?? [], Page.catalogAlbum) { Card($0, showsRelease: true) }
                    shelf("Genres", explore?.genres ?? [], Page.topic) { Card(title: $0.name, imagePath: $0.imagePath) }
                    shelf("Moods", explore?.moods ?? [], Page.topic) { Card(title: $0.name, imagePath: $0.imagePath) }
                    shelf("Popular artists", charts?.artists ?? [], Page.catalogArtist) { Card($0) }
                    shelf("Popular albums", charts?.albums ?? [], Page.catalogAlbum) { Card($0) }
                }
            }
            .padding(.top, 40)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { Color.black.ignoresSafeArea() }
        .task(id: attempt) { await load() }
    }

    @ViewBuilder private var nothing: some View {
        if let error {
            LoadFailure(title: "Couldn’t load Discover", message: error) { attempt += 1 }
        } else if let progress = home?.progress {
            VStack(spacing: 30) {
                ProgressView()
                Text(progress).font(.system(size: 29)).foregroundStyle(.secondary)
            }
        } else if loadedAt != nil {
            ContentUnavailableView("Nothing to suggest yet", systemImage: "safari", description: Text("Play or favorite some music, and Aurral will find more like it."))
        } else {
            ProgressView()
        }
    }

    @ViewBuilder private func shelf<Item: Identifiable>(_ title: String, _ items: [Item], _ page: @escaping (Item) -> Page, card: @escaping (Item) -> Card) -> some View {
        if !items.isEmpty { Shelf(title: title, items: items, page: page, card: card) }
    }

    /// Each part shows as soon as it's here, and one failing doesn't hide the rest.
    private func load() async {
        if let loadedAt, loadedAt.timeIntervalSinceNow > -1800, home?.progress == nil { return }
        error = nil
        async let first: Void = loadHome()
        async let second: Void = loadMixes()
        async let third: Void = loadExplore()
        async let fourth: Void = loadCharts()
        _ = await (first, second, third, fourth)
        if !Task.isCancelled, home != nil { loadedAt = .now }
    }

    private func loadHome() async {
        while !Task.isCancelled {
            do {
                let found = try await model.load { try await $0.recommendations() }
                try Task.checkCancellation()
                home = found
                if found.progress == nil || !found.artists.isEmpty { return }
                try await Task.sleep(for: .seconds(5))
            } catch is CancellationError {
                return
            } catch {
                self.error = error.explanation
                return
            }
        }
    }

    private func loadMixes() async {
        guard let found = try? await model.load({ try await $0.madeForYou() }), !Task.isCancelled else { return }
        mixes = found.mixes
        discoveries = found.discoveries
    }

    private func loadExplore() async {
        guard let found = try? await model.load({ try await $0.explore() }), !Task.isCancelled else { return }
        explore = found
    }

    private func loadCharts() async {
        guard let found = try? await model.load({ try await $0.charts() }), !Task.isCancelled else { return }
        charts = found
    }
}

/// A genre or mood: its playlists, in rows.
struct TopicScreen: View {
    let topic: Topic

    @Environment(AppModel.self) private var model
    @State private var page: TopicPage?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                Text(page?.name ?? topic.name).titleStyle(57)
                if let page {
                    ForEach(page.sections) { section in
                        Shelf(title: section.name, items: section.playlists, page: Page.browse) { Card($0) }
                    }
                    if page.sections.isEmpty {
                        ContentUnavailableView("No playlists here yet", systemImage: "music.note.list").frame(maxWidth: .infinity, minHeight: 600).focusable()
                    }
                } else if let error {
                    LoadFailure(title: "Couldn’t load \(topic.name)", message: error) { attempt += 1 }.frame(maxWidth: .infinity, minHeight: 600)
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

    private func load() async {
        guard page == nil else { return }
        error = nil
        do {
            page = try await model.load { try await $0.explore(topic) } ?? .empty(topic.name)
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}

/// A playlist from Discover. It plays without being added.
struct BrowsePlaylistScreen: View {
    let playlist: BrowsePlaylist

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var songs: [Song]?
    @State private var libraryID: String?
    @State private var error: String?
    @State private var failure: String?
    @State private var isAdding = false
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    var body: some View {
        CollectionPage(title: playlist.name, summary: summary, note: note, artworkPath: playlist.artworkPath ?? songs?.first?.artworkPath) {
            Button("Play", systemImage: "play.fill") { play() }.focused($playIsFocused).disabled(songs?.isEmpty != false)
            if libraryID != nil || model.abilities.addsPlaylists {
                Button(libraryID != nil ? "In your library" : isAdding ? "Adding…" : "Add to Library", systemImage: libraryID != nil ? "checkmark" : "plus") { add() }
            }
            Button { play(shuffled: true) } label: { RoundIcon(symbol: "shuffle") }
                .buttonBorderShape(.circle).accessibilityLabel("Shuffle").disabled(songs?.isEmpty != false)
        } list: {
            if let songs {
                SongList {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        SongButton(song: song) { model.play(songs, from: index) }
                    }
                }
            } else if let error {
                LoadFailure(title: "Couldn’t load this playlist", message: error) { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .failureAlert("Couldn’t add this playlist", $failure)
        .task(id: attempt) { await load() }
    }

    private var summary: String {
        guard let songs else { return playlist.detail ?? playlist.songCount.songs }
        return songs.summary
    }

    private var note: String {
        guard let songs, libraryID == nil else { return playlist.detail ?? " " }
        let missing = songs.count { $0.trackID == nil }
        return missing == 0 ? "You have every song." : missing == songs.count ? "Adding it downloads \(missing.songs)." : "Adding it downloads the \(missing.songs) you don’t have."
    }

    private func play(shuffled: Bool = false) {
        guard let songs else { return }
        model.play(songs, shuffled: shuffled)
        openPage(.player)
    }

    private func add() {
        if let libraryID {
            return openPage(.playlist(Playlist(id: libraryID, name: playlist.name, isFlow: false, songCount: songs?.count ?? playlist.songCount)))
        }
        guard !isAdding else { return }
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                libraryID = try await model.load { try await $0.add(playlist) }.libraryID
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func load() async {
        guard songs == nil else { return }
        error = nil
        do {
            let opened = try await model.load { try await $0.open(playlist) }
            songs = opened.songs
            libraryID = opened.libraryID
            playIsFocused = true
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}
