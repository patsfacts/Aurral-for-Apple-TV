import AurralKit
import SwiftUI

enum DiscoverTab: String, CaseIterable { case home = "For you", explore = "Explore", releases = "New releases", trending = "Trending" }

/// Where the app opens: music that isn't in the library yet, and mixes of what is.
struct DiscoverScreen: View {
    private enum Part: CaseIterable { case home, mixes, explore, charts, shows }

    @Binding var tab: DiscoverTab
    let goToLibrary: () -> Void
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
    /// Shelves wait for the ones above them, so nothing moves once it shows.
    @State private var done: Set<Part> = []
    /// Banners can turn up late. They wait until nobody is on the page.
    @State private var showsOffer = false
    @State private var showsWrapped = false
    @State private var hasOffered = false
    @FocusState private var isInside: Bool
    @FocusState private var offerIsFocused: Bool

    private var playlists: [BrowsePlaylist] { discoveries + (explore?.suggested ?? []) + [charts?.songs].compactMap(\.self) }
    private var isEmpty: Bool { home?.artists.isEmpty != false && home?.releases.isEmpty != false && mixes.isEmpty && playlists.isEmpty }

    var body: some View {
        TabbedPage(tab: $tab) { tab in
            switch tab {
            case .home: forYou
            case .explore: browse
            case .releases: ReleasesPage()
            case .trending: trending
            }
        }
        .task(id: attempt) { await load() }
        .onChange(of: done.contains(.home)) { if done.contains(.home) { model.isFirstPageReady = true } }
    }

    private func has(_ parts: Part...) -> Bool { done.isSuperset(of: parts) }

    private var forYou: some View {
        let offer = model.connect.offer, recap = model.isWrappedHidden ? nil : model.wrapped
        return VStack(alignment: .leading, spacing: 60) {
            if showsOffer, let offer { OfferBanner(offer: offer, focus: $offerIsFocused) }
            if showsWrapped, let recap { WrappedBanner(recap: recap) }
            if isEmpty || !has(.home) {
                nothing.frame(maxWidth: .infinity, minHeight: 700)
            } else {
                shelf("Recommended artists", home?.artists ?? [], Page.catalogArtist) { Card($0) }
                if has(.mixes) { shelf("From your Library", mixes, Page.browse) { Card($0) } }
                if has(.mixes, .explore, .charts) {
                    shelf("Playlists you might like", playlists, Page.browse) { Card($0) }
                    shelf("New releases from your artists", home?.releases ?? [], Page.catalogAlbum) { Card($0, showsRelease: true) }
                    if !shows.isEmpty { ShowList(title: "Shows near you", shows: shows) }
                }
            }
        }
        .padding(.bottom, 60)
        .focused($isInside)
        .onChange(of: [offer != nil, recap != nil, isInside], initial: true) {
            showsOffer = offer != nil && (showsOffer || !isInside)
            showsWrapped = recap != nil && (showsWrapped || !isInside)
        }
        // Somebody who has just come back most likely wants to go on.
        .task(id: showsOffer && !model.isCovered) {
            guard showsOffer, !model.isCovered, model.visit > 0, !hasOffered else { return }
            hasOffered = true
            for _ in 0..<10 where !Task.isCancelled {
                offerIsFocused = true
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 60) {
            if let explore, !explore.genres.isEmpty || !explore.moods.isEmpty {
                topics("Genres", explore.genres)
                topics("Moods & Moments", explore.moods)
            } else if let version = model.oldServer {
                NeedsNewerAurral(part: "Explore", version: version) {
                    loadedAt = nil
                    attempt += 1
                }
            } else {
                waiting(.explore, "Nothing to explore yet")
            }
        }
        .padding(.bottom, 60)
    }

    @ViewBuilder private func topics(_ title: String, _ topics: [Topic]) -> some View {
        if !topics.isEmpty {
            VStack(alignment: .leading, spacing: 34) {
                Text(title).titleStyle(38)
                CardGrid(items: topics, page: Page.topic) { Card(title: $0.name, imagePath: $0.imagePath, width: SixAcross.main.width) }
            }
        }
    }

    private var trending: some View {
        VStack(alignment: .leading, spacing: 60) {
            if let charts {
                shelf("Trending tracks", [charts.songs].compactMap(\.self), Page.browse) { Card($0) }
                shelf("Trending artists", charts.artists, Page.catalogArtist) { Card($0) }
                shelf("Trending albums", charts.albums, Page.catalogAlbum) { Card($0) }
            } else {
                waiting(.charts, "Nothing trending right now")
            }
        }
        .padding(.bottom, 60)
    }

    @ViewBuilder private func waiting(_ part: Part, _ nothing: String) -> some View {
        Group {
            if done.contains(part) {
                ContentUnavailableView { Label(nothing, systemImage: "sparkles") } actions: {
                    Button("Try again") {
                        loadedAt = nil
                        attempt += 1
                    }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 700)
    }

    /// Always with something to select, since this is the first page.
    @ViewBuilder private var nothing: some View {
        if let error {
            VStack(spacing: 30) {
                LoadFailure(title: "Couldn’t load Discover", message: error) { attempt += 1 }
                Button("Go to Library", action: goToLibrary)
            }
        } else if let progress = home?.progress {
            VStack(spacing: 30) {
                ProgressView()
                Text(progress).font(.system(size: 29)).foregroundStyle(.secondary)
                Button("Go to Library", action: goToLibrary)
            }
        } else if loadedAt != nil {
            ContentUnavailableView {
                Label("Nothing to suggest yet", systemImage: "sparkles")
            } description: {
                Text("Play or favorite some music, and Aurral will find more like it.")
            } actions: {
                Button("Go to Library", action: goToLibrary)
            }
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
        done = loadedAt == nil ? [] : done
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
                done.insert(.home)
                if found.progress == nil || !found.artists.isEmpty { return }
                try await Task.sleep(for: .seconds(5))
            } catch is CancellationError {
                return
            } catch {
                self.error = error.explanation
                done.insert(.home)
                return
            }
        }
    }

    private func loadShows() async {
        defer { if !Task.isCancelled { done.insert(.shows) } }
        if let found = try? await model.load({ try await $0.nearbyShows() }), !Task.isCancelled { shows = found }
    }

    private func loadMixes() async {
        defer { if !Task.isCancelled { done.insert(.mixes) } }
        guard let found = try? await model.load({ try await $0.madeForYou() }), !Task.isCancelled else { return }
        mixes = found.mixes
        discoveries = found.discoveries
    }

    private func loadExplore() async {
        defer { if !Task.isCancelled { done.insert(.explore) } }
        guard let found = try? await model.load({ try await $0.explore() }), !Task.isCancelled else { return }
        explore = found
    }

    private func loadCharts() async {
        defer { if !Task.isCancelled { done.insert(.charts) } }
        guard let found = try? await model.load({ try await $0.charts() }), !Task.isCancelled else { return }
        charts = found
    }
}

/// Albums that are out or on their way, by artists in the library and ones like them.
private struct ReleasesPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var isUpcoming = false
    @State private var list = PagedList<CatalogAlbum>(ahead: 72)
    @State private var attempt = 0

    var body: some View {
        PageFrame(title: "New releases") {
            Menu(isUpcoming ? "Upcoming" : "Out now", systemImage: "chevron.down") {
                Picker("Show", selection: $isUpcoming) {
                    Text("Out now").tag(false)
                    Text("Upcoming").tag(true)
                }
            }
        } content: {
            if list.items.isEmpty {
                Group {
                    if let error = list.error {
                        LoadFailure(title: "Couldn’t load new releases", message: error) { attempt += 1 }
                    } else if list.isComplete {
                        ContentUnavailableView(isUpcoming ? "Nothing coming up" : "No new releases", systemImage: "square.stack", description: Text("New albums by artists in your Library show up here."))
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 600)
            } else {
                LazyVGrid(columns: SixAcross.main.columns, spacing: 60) {
                    ForEach(list.items) { album in
                        Button { openPage(.catalogAlbum(album)) } label: { Card(album, showsRelease: true, width: SixAcross.main.width) }
                            .buttonStyle(.borderless)
                            .holdMenu(for: .catalogAlbum(album))
                            .onAppear { list.reached(album) }
                    }
                }
                .focusSection()
            }
        }
        .task(id: "\(isUpcoming) \(attempt)") {
            let upcoming = isUpcoming
            _ = await list.load("\(upcoming) \(attempt)") { [model] page, _ in
                let result = try await model.load { try await $0.releases(upcoming: upcoming, page: page) }
                return (result.items, result.hasMore)
            }
        }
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
        .pageScroll()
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
    @State private var isMoreOpen = false
    @FocusState private var moreIsFocused: Bool
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    var body: some View {
        CollectionPage(title: playlist.name, summary: songs?.summary ?? playlist.songCount.tracks, note: playlist.detail ?? " ", artworkPath: playlist.artworkPath ?? songs?.first?.artworkPath) {
            PlayOrPreview(songs: songs, focus: $playIsFocused) { play(shuffled: $0) }
            if let libraryID {
                PillButton("Open", systemImage: "music.note.list") {
                    openPage(.playlist(Playlist(id: libraryID, name: playlist.name, isFlow: false, songCount: songs?.count ?? playlist.songCount, list: playlist.list)))
                }
                .accessibilityLabel("Open playlist")
            } else if model.abilities.addsPlaylists, songs != nil {
                PillButton(isSyncing ? "Syncing…" : "Sync", systemImage: "arrow.triangle.2.circlepath") { isAsking = !isSyncing }
            }
            PillButton("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
                .disabled(songs?.isEmpty != false)
            if model.taste.isExcluded(.list(playlist.list)) != nil { PillButton("More", systemImage: "ellipsis") { isMoreOpen = true }.focused($moreIsFocused) }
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
        .modifier(PlaylistDialogs(name: playlist.name, taste: .list(playlist.list), isOpen: $isMoreOpen) { moreIsFocused = true })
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
