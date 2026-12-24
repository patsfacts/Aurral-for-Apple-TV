import AurralKit
import SwiftUI

/// An album from outside the library, followed until it's in.
struct CatalogAlbumScreen: View {
    let album: CatalogAlbum

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var tracks: [CatalogTrack]?
    @State private var status: AlbumStatus?
    @State private var credits: AlbumCredits?
    @State private var error: String?
    @State private var failure: String?
    @State private var isAsking = false
    @State private var isCancelling = false
    @State private var hasJustArrived = false
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    var body: some View {
        CollectionPage(title: album.title, summary: summary, note: note, artworkPath: album.coverPath) {
            PlayOrPreview(songs: tracks?.map(\.song), focus: $playIsFocused) { play(shuffled: $0) }
            if let status, status.state == .complete || status.isMoving || model.abilities.addsAlbums {
                addButton(status)
            }
            if tracks?.contains(where: \.isOwned) == true {
                PillButton("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
            }
            if let credits, !credits.isEmpty {
                PillButton("Credits", systemImage: "person.2") { openPage(.credits(title: album.title, artworkPath: album.coverPath, credits)) }
            }
            if let artist = album.artistMBID {
                PillButton("Artist", systemImage: "music.microphone") { openPage(.catalogArtist(CatalogArtist(id: artist, name: album.artist))) }
                    .accessibilityLabel("Go to \(album.artist)")
            }
        } list: {
            if let tracks, !tracks.isEmpty {
                SongList { ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in row(track, at: index) } }
            } else if tracks != nil {
                ContentUnavailableView("No tracks available", systemImage: "music.note.list")
            } else if let error {
                LoadFailure(title: "Couldn’t load this album", message: error) { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .failureAlert("That didn’t work", $failure)
        .confirmationDialog("Stop downloading \(album.title)?", isPresented: $isCancelling, titleVisibility: .visible) {
            Button("Cancel downloads", role: .destructive) { cancel() }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("Tracks that are already here stay in your Library.")
        }
        .task(id: attempt) { await load() }
        .task { if credits == nil { credits = try? await model.load { try await $0.credits(albumMBID: album.id) } } }
        .task(id: status?.isMoving) {
            while status?.isMoving == true {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                await refresh()
            }
        }
    }

    private func row(_ track: CatalogTrack, at index: Int) -> some View {
        Button { play(from: index) } label: {
            HStack(spacing: 30) {
                Group {
                    if model.isCurrent(track.song) {
                        PlayingBars(isPlaying: model.deck.isPlaying)
                    } else {
                        Text(track.number > 0 ? "\(track.number)" : "–").opacity(0.6).monospacedDigit()
                    }
                }
                .frame(width: 44)
                Text(track.song.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if status?.state != .complete {
                    if track.isOwned {
                        Image(systemName: "checkmark").font(.system(size: 22, weight: .bold)).opacity(0.7).accessibilityLabel("Downloaded")
                    } else if track.isDownloading {
                        ProgressView().controlSize(.small).accessibilityLabel("Downloading")
                    }
                }
                if let duration = track.song.duration { Text(duration.clock).font(.system(size: 25)).opacity(0.6).monospacedDigit() }
            }
            .font(.system(size: 29, weight: .medium))
            .frame(height: 80)
        }
        .buttonStyle(RowButtonStyle())
        .disabled(!track.song.isPlayable)
    }

    // MARK: Words

    private var summary: String {
        var parts = [album.artist, album.year].compactMap(\.self).filter { !$0.isEmpty }
        if let tracks, !tracks.isEmpty { parts.append(tracks.map(\.song).summary) }
        return parts.joined(separator: " · ")
    }

    /// Nothing, unless there's something the button doesn't already say.
    private var note: String {
        guard let status else { return " " }
        let left = status.total - status.available
        switch status.state {
        case .complete: return hasJustArrived ? "Added just now" : " "
        case .queued: return "Queued"
        case .downloading: return "\(left.tracks) left"
        case .partial: return "Partially available"
        case .missing: return "Missing"
        case .cancelled: return "Cancelled"
        case .failed: return status.message.map { "Failed. \($0)" } ?? "Failed"
        case .blocked: return status.message ?? "Needs attention"
        case .unreleased: return "Aurral will download it then."
        case .absent: return album.release.flatMap { album.isUpcoming() ? "Comes out \($0.formatted(date: .long, time: .omitted))" : nil } ?? " "
        }
    }

    /// Its label is short, since it's in the row with everything else.
    private func addButton(_ status: AlbumStatus) -> some View {
        let (title, symbol, spoken) = words(for: status)
        return PillButton(title, systemImage: symbol) { act(on: status) }.accessibilityLabel(spoken ?? title)
    }

    private func words(for status: AlbumStatus) -> (title: String, symbol: String, spoken: String?) {
        if isAsking { return ("Requesting…", "clock", nil) }
        switch status.state {
        case .absent: return album.isUpcoming() ? ("Download", "arrow.down.circle", "Download when it’s out") : ("Add", "arrow.down.circle", "Add to Library")
        case .missing, .partial: return ("Download", "arrow.down.circle", "Download missing tracks")
        case .failed, .cancelled: return ("Retry", "arrow.counterclockwise", nil)
        case .queued: return ("Queued", "clock", nil)
        case .downloading: return ("\(status.available) of \(status.total)", "arrow.down.circle", "Downloading \(status.available) of \(status.total)")
        case .complete: return ("Library", "checkmark", "In Library")
        case .blocked: return ("Review", "exclamationmark.circle", "Review in Activity")
        case .unreleased:
            let day = album.release?.formatted(.dateTime.month(.abbreviated).day())
            return (day ?? "Later", "calendar", day.map { "Downloads \($0)" } ?? "Downloads when it’s out")
        }
    }

    // MARK: Actions

    private func act(on status: AlbumStatus) {
        guard !isAsking else { return }
        switch status.state {
        case .absent, .missing, .cancelled, .failed, .partial: request()
        case .queued, .downloading:
            if status.canCancel { isCancelling = true } else { failure = "You can only cancel your own downloads" }
        case .complete:
            if let id = status.libraryID {
                openPage(.album(Album(id: id, title: album.title, artist: album.artist, releaseDate: album.releaseDate, coverPath: album.coverPath, mbid: album.id)))
            }
        case .blocked: openPage(.review)
        case .unreleased: failure = note
        }
    }

    private func request() {
        isAsking = true
        Task {
            defer { isAsking = false }
            do {
                try await model.load { try await $0.request(album) }
                Task { await model.activity.refresh() }
                await refresh()
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func cancel() {
        guard let id = status?.libraryID else { return }
        Task {
            do {
                try await model.load { try await $0.cancelDownloads(albumID: id) }
                await refresh()
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func play(from index: Int = 0, shuffled: Bool = false) {
        guard let tracks, tracks.indices.contains(index) else { return }
        // Play and Shuffle start over, but choosing the song that's on opens it.
        if index > 0 || !playIsFocused, !shuffled, model.isCurrent(tracks[index].song) { return openPage(.player) }
        model.play(tracks.map(\.song), from: index, shuffled: shuffled)
        openPage(.player)
    }

    // MARK: Loading

    private func load() async {
        guard tracks == nil else { return await refresh() }
        error = nil
        do {
            // Not knowing the status only hides the button.
            let found = try? await model.load { try await $0.status(of: album) }
            try Task.checkCancellation()
            status = found
            tracks = try await model.load { try await $0.tracks(on: album, status: found ?? .absent) }
            playIsFocused = true
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }

    private func refresh() async {
        guard let new = try? await model.load({ try await $0.status(of: album) }), !Task.isCancelled else { return }
        let old = status
        if old?.isMoving == true, new.state == .complete { hasJustArrived = true }
        status = new
        guard new != old || new.state == .downloading else { return }
        if let found = try? await model.load({ try await $0.tracks(on: album, status: new) }), !Task.isCancelled { tracks = found }
    }
}

/// An artist, whether or not they're in the library, with everything they've released.
struct CatalogArtistScreen: View {
    let artist: CatalogArtist

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var page: CatalogArtistPage?
    @State private var status: ArtistStatus?
    @State private var shows: [Show] = []
    @State private var error: String?
    @State private var failure: String?
    @State private var isUnfollowing = false
    @State private var isChanging = false
    @State private var attempt = 0
    @FocusState private var playIsFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                ArtistHeader(name: artist.name, summary: summary, imagePath: artist.imagePath) {
                    if page?.topSongs.isEmpty == false { PlayOrPreview(songs: page?.topSongs, focus: $playIsFocused) { _ in play() } }
                    followButton
                    if status?.isInLibrary == true { PillButton("Library", systemImage: "books.vertical") { openLibrary() }.accessibilityLabel("In Library") }
                }
                if let page {
                    if !page.topSongs.isEmpty { TopSongs(songs: Array(page.topSongs.prefix(6))) }
                    let albums = page.releases.filter { !$0.isShort }, short = page.releases.filter(\.isShort)
                    if !albums.isEmpty { AlbumGrid(title: "Albums", items: albums, page: Page.catalogAlbum) { Card($0, showsYear: true) } }
                    if !short.isEmpty { AlbumGrid(title: "Singles & EPs", items: short, page: Page.catalogAlbum) { Card($0, showsYear: true) } }
                    if !page.similar.isEmpty { Shelf(title: "Fans also like", items: page.similar, page: Page.catalogArtist) { Card($0) } }
                    if !shows.isEmpty { ShowList(title: "On tour", shows: shows, artist: artist.name) }
                    if let bio = page.bio { AboutCard(name: artist.name, bio: bio, imagePath: artist.imagePath) }
                    if page.topSongs.isEmpty, page.releases.isEmpty {
                        ContentUnavailableView("Nothing listed for this artist", systemImage: "music.microphone").frame(maxWidth: .infinity, minHeight: 400).focusable()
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
        .failureAlert("That didn’t work", $failure)
        .confirmationDialog("Unfollow \(artist.name)?", isPresented: $isUnfollowing, titleVisibility: .visible) {
            Button("Unfollow artist") { unfollow() }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("Stop automatic artist downloads. Keep your music.")
        }
        .task(id: attempt) { await load() }
        .task { if shows.isEmpty { shows = (try? await model.load { try await $0.shows(artistMBID: artist.id) }) ?? [] } }
    }

    @ViewBuilder private var followButton: some View {
        if let status, model.abilities.followsArtists {
            if status.isFollowed {
                PillButton(isChanging ? "Unfollowing…" : "Following", systemImage: "person.fill.checkmark") { isUnfollowing = !isChanging }
            } else {
                PillButton("Follow", systemImage: "person.badge.plus") { openPage(.follow(artist)) }.accessibilityLabel("Follow artist")
            }
        }
    }

    private var summary: String {
        if status?.isFollowed == true, let plan = model.followed[artist.id], !plan.releases.isEmpty {
            return "Following. \(plan.releases.count) \(plan.releases.count == 1 ? "release" : "releases") queued."
        }
        return artist.genre ?? " "
    }

    private func play() {
        guard let songs = page?.topSongs else { return }
        model.play(songs)
        openPage(.player)
    }

    private func openLibrary() {
        Task {
            do {
                let found = try await model.load { try await $0.libraryArtist(for: artist) }
                if let found { openPage(.artist(found)) }
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func unfollow() {
        isChanging = true
        Task {
            defer { isChanging = false }
            do {
                try await model.load { try await $0.unfollow(artist) }
                model.followed[artist.id] = nil
                status = try await model.load { try await $0.status(of: artist) }
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func load() async {
        // Runs again on coming Back, perhaps from adding them.
        let isFirst = page == nil
        error = nil
        do {
            if let found = try? await model.load({ try await $0.status(of: artist) }) { status = found }
            guard isFirst else { return }
            page = try await model.load { try await $0.page(for: artist) }
            playIsFocused = true
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}

/// Says what following an artist downloads, before anything does.
struct FollowScreen: View {
    let artist: CatalogArtist

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @Environment(\.dismiss) private var dismiss
    @State private var plan: DownloadPlan?
    @State private var error: String?
    @State private var failure: String?
    @State private var isAdding = false
    @State private var attempt = 0
    @FocusState private var addIsFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 120) {
            VStack(alignment: .leading, spacing: 0) {
                Artwork(path: artist.imagePath, size: .grid, cornerRadius: 100, placeholder: "music.microphone").frame(width: 200)
                Text("Follow \(artist.name)?").titleStyle(76).lineLimit(3).minimumScaleFactor(0.6).padding(.top, 40)
                Text(plan?.summary ?? (error == nil ? "Checking releases…" : " ")).font(.system(size: 30, weight: .medium)).padding(.top, 24)
                if plan?.includesNewReleases == true {
                    Text("New releases download when they come out.").font(.system(size: 28)).foregroundStyle(.secondary).padding(.top, 12)
                }
                HStack(spacing: 20) {
                    if plan != nil {
                        Button(isAdding ? "Following…" : "Follow artist") { add() }.focused($addIsFocused)
                    }
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                .padding(.top, 40)
            }
            .frame(width: 720, alignment: .leading)
            .frame(maxHeight: .infinity)
            .focusSection()
            releases
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .glassEffect(.regular, in: .rect(cornerRadius: 48))
                .focusSection()
        }
        .background { ArtworkBackdrop(path: artist.imagePath, shade: 0.8) }
        .failureAlert("Couldn’t follow \(artist.name)", $failure)
        .task(id: attempt) { await load() }
    }

    @ViewBuilder private var releases: some View {
        if let plan, !plan.releases.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                Text("What will download").titleStyle(48).padding(.horizontal, 28)
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(plan.releases) { album in
                            Button { openPage(.catalogAlbum(album)) } label: {
                                HStack(spacing: 26) {
                                    Artwork(path: album.coverPath, size: .grid, cornerRadius: 8).frame(width: 72)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.title).font(.system(size: 29, weight: .medium)).lineLimit(1)
                                        Text([album.kindName, album.year].compactMap(\.self).joined(separator: " · ")).font(.system(size: 24)).opacity(0.65)
                                    }
                                    Spacer()
                                }
                                .frame(height: 96)
                            }
                            .buttonStyle(RowButtonStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
                .padding(.horizontal, -20)
            }
            .padding(.horizontal, 24)
            .padding(.top, 50)
        } else if plan != nil {
            ContentUnavailableView("Nothing to download right now", systemImage: "checkmark.circle")
        } else if let error {
            LoadFailure(title: "Couldn’t check their releases", message: error) { attempt += 1 }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func add() {
        guard !isAdding else { return }
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                model.followed[artist.id] = try await model.load { try await $0.follow(artist) }
                dismiss()
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }

    private func load() async {
        guard plan == nil else { return }
        error = nil
        do {
            plan = try await model.load { try await $0.plan(for: artist) }
            addIsFocused = true
        } catch is CancellationError {
        } catch {
            self.error = error.explanation
        }
    }
}

extension CatalogAlbum {
    var isShort: Bool { ["ep", "single"].contains(kind?.lowercased()) }

    var kindName: String? {
        switch kind?.lowercased() {
        case nil, "": nil
        case "ep": "EP"
        case let kind?: kind.capitalized
        }
    }
}

extension DownloadPlan {
    var isEmpty: Bool { releases.isEmpty && songCount == 0 }

    /// Such as "This downloads 8 releases: 4 albums and 4 EPs."
    var summary: String {
        var parts: [String] = []
        for (kind, one, many) in [("album", "album", "albums"), ("ep", "EP", "EPs"), ("single", "single", "singles")] {
            let count = releases.count { $0.kind?.lowercased() == kind }
            if count > 0 { parts.append("\(count) \(count == 1 ? one : many)") }
        }
        let known = releases.count { ["album", "ep", "single"].contains($0.kind?.lowercased()) }
        if known < releases.count { parts.append("\(releases.count - known) other") }
        if songCount > 0 { parts.append("\(songCount) top \(songCount == 1 ? "track" : "tracks")") }
        guard !parts.isEmpty else { return "Nothing to download right now." }
        return "This downloads " + parts.formatted(.list(type: .and)) + "."
    }
}
