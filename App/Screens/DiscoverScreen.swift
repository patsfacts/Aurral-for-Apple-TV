import AurralKit
import SwiftUI

/// Music that isn't in the library yet, and mixes of what is.
struct DiscoverScreen: View {
    @Environment(AppModel.self) private var model
    @State private var shows: [Show] = []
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
                    shelf("From your Library", mixes, Page.browse) { Card($0) }
                    shelf("Playlists you might like", playlists, Page.browse) { Card($0) }
                    shelf("New releases from your artists", home?.releases ?? [], Page.catalogAlbum) { Card($0, showsRelease: true) }
                    if !shows.isEmpty { ShowList(title: "Shows near you", shows: shows) }
                    shelf("Genres", explore?.genres ?? [], Page.topic) { Card(title: $0.name, imagePath: $0.imagePath) }
                    shelf("Moods & Moments", explore?.moods ?? [], Page.topic) { Card(title: $0.name, imagePath: $0.imagePath) }
                    shelf("Trending artists", charts?.artists ?? [], Page.catalogArtist) { Card($0) }
                    shelf("Trending albums", charts?.albums ?? [], Page.catalogAlbum) { Card($0) }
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
        async let fifth: Void = loadShows()
        _ = await (first, second, third, fourth, fifth)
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

    private func loadShows() async {
        if let found = try? await model.load({ try await $0.nearbyShows() }), !Task.isCancelled { shows = found }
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

/// A playlist from Discover. Syncing it keeps a copy in the Library.
struct BrowsePlaylistScreen: View {
    let playlist: BrowsePlaylist

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var songs: [Song]?
    @State private var libraryID: String?
    @State private var updates: String?
    @State private var error: String?
    @State private var failure: String?
    @State private var isAsking = false
    @State private var isSyncing = false
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    var body: some View {
        CollectionPage(title: playlist.name, summary: songs?.summary ?? playlist.songCount.tracks, note: playlist.detail ?? " ", artworkPath: playlist.artworkPath ?? songs?.first?.artworkPath) {
            PlayOrPreview(songs: songs, focus: $playIsFocused) { play(shuffled: $0) }
            if let libraryID {
                Button("Open playlist", systemImage: "music.note.list") {
                    openPage(.playlist(Playlist(id: libraryID, name: playlist.name, isFlow: false, songCount: songs?.count ?? playlist.songCount)))
                }
            } else if model.abilities.addsPlaylists, songs != nil {
                Button(isSyncing ? "Syncing…" : "Sync", systemImage: "arrow.triangle.2.circlepath") { isAsking = !isSyncing }
            }
            Button { play(shuffled: true) } label: { RoundIcon(symbol: "shuffle") }
                .buttonBorderShape(.circle).accessibilityLabel("Shuffle").disabled(songs?.isEmpty != false)
        } list: {
            if let songs, songs.isEmpty {
                ContentUnavailableView("This playlist has no tracks.", systemImage: "music.note.list")
            } else if let songs {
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
        .failureAlert("Couldn’t sync this playlist", $failure)
        .confirmationDialog("Sync \(playlist.name)?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Sync playlist") { sync() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(syncSummary)
        }
        .task(id: attempt) { await load() }
    }

    /// The desktop app's own words.
    private var syncSummary: String {
        let cadence = ["weekly", "monthly"].contains(updates) ? "The playlist updates \(updates!)." : updates == "daily" ? "The playlist updates daily." : "The playlist syncs daily."
        guard let songs else { return cadence }
        let owned = songs.count { !$0.isPreview }, missing = songs.count - owned
        if owned == 0 { return "Aurral will try to download \(missing.tracks). \(cadence)" }
        let downloads = missing == 0 ? "" : " and try to download " + (missing == 1 ? "the remaining track" : "the other \(missing)")
        return "Aurral will use \(owned.tracks) from your Library\(downloads). \(cadence)"
    }

    private func play(shuffled: Bool = false) {
        guard let songs else { return }
        model.play(songs, shuffled: shuffled)
        openPage(.player)
    }

    private func sync() {
        guard !isSyncing else { return }
        isSyncing = true
        Task {
            defer { isSyncing = false }
            do {
                libraryID = try await model.load { try await $0.add(playlist) }.libraryID
                Task { await model.activity.refresh() }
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
            updates = opened.updates
            playIsFocused = true
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}
