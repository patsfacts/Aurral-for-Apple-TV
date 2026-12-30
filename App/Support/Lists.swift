import AurralKit
import Observation
import SwiftUI

extension EnvironmentValues {
    /// Opens a page over the tabs. A NavigationLink inside a tab doesn't reach
    /// the stack around them.
    @Entry var openPage = OpenPage()
}

/// The pages open over the tabs.
@Observable
final class Navigator {
    var path: [Page] = []
}

/// Comparable, unlike a closure, so opening a page doesn't redraw every card.
struct OpenPage: Equatable {
    var navigator: Navigator?

    nonisolated static func == (a: OpenPage, b: OpenPage) -> Bool { a.navigator === b.navigator }

    func callAsFunction(_ page: Page) { navigator?.path.append(page) }

    /// In place of the page that's open, so Back skips it.
    func instead(_ page: Page) {
        guard let navigator else { return }
        navigator.path = navigator.path.dropLast() + [page]
    }
}

/// A long list, fetched a page at a time and well ahead of the listener:
/// holding Down passes 75 covers a second, and a slow server needs a second for
/// each page.
@Observable
final class PagedList<Item: Identifiable & Sendable> where Item.ID: Sendable {
    typealias Fetch = (_ page: Int, _ loaded: Int) async throws -> (items: [Item], hasMore: Bool)

    private(set) var items: [Item] = []
    private(set) var error: String?
    private(set) var isComplete = false
    /// What was asked for, so coming Back to a list doesn't load it again.
    private(set) var request: AnyHashable?
    @ObservationIgnored private var page = 1
    @ObservationIgnored private var isLoading = false
    /// Counts the lists asked for. The same one can be asked for twice in a row, and
    /// what comes of the first, such as being cancelled, isn't about the second.
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var fetch: Fetch?
    /// Where each item is, and the furthest one that has been on screen.
    @ObservationIgnored private var places: [Item.ID: Int] = [:]
    @ObservationIgnored private var furthest = 0
    private let ahead: Int

    init(ahead: Int = 300) { self.ahead = ahead }

    /// False when that's already what's here. `fetch` is kept for the next
    /// page, so it mustn't hold the view: that has this list, and neither
    /// would ever go away.
    func load(_ request: AnyHashable, _ fetch: @escaping Fetch) async -> Bool {
        guard self.request != request || items.isEmpty else { return false }
        self.request = request
        round += 1
        self.fetch = fetch
        items = []
        places = [:]
        furthest = 0
        isComplete = false
        isLoading = false
        page = 1
        await loadMore()
        return true
    }

    func loadMore() async {
        guard !isLoading, !isComplete, let fetch else { return }
        let round = round
        isLoading = true
        error = nil
        do {
            let result = try await fetch(page, items.count)
            guard round == self.round else { return }
            // The library can change between pages and repeat an item.
            var new: [Item] = []
            for item in result.items where places[item.id] == nil {
                places[item.id] = items.count + new.count
                new.append(item)
            }
            items += new
            isComplete = !result.hasMore
            page += 1
        } catch is CancellationError {
            guard round == self.round else { return }
            request = nil
        } catch {
            guard round == self.round else { return }
            self.error = error.explanation
        }
        isLoading = false
        // The listener may have come closer to the end in the meantime.
        if error == nil, request != nil, furthest > 0, items.count - furthest < ahead { await loadMore() }
    }

    /// Call as each item appears.
    func reached(_ item: Item) {
        guard let place = places[item.id] else { return }
        furthest = max(furthest, place)
        // After a failure, only once it's really needed.
        if !isLoading, !isComplete, items.count - furthest < (error == nil ? ahead : 24) { Task { await loadMore() } }
    }

    func forget() { request = nil }
}

extension Error {
    var explanation: String { (self as? AurralError)?.errorDescription ?? "Something went wrong. Try again." }
}

/// In place of something an older server can't do.
struct NeedsNewerAurral: View {
    let part: String
    let version: String
    /// After the server turns out to be new enough.
    var updated: () -> Void = {}

    @Environment(AppModel.self) private var model
    @State private var isChecking = false

    var body: some View {
        ContentUnavailableView {
            Label("\(part) needs a newer Aurral", systemImage: "arrow.up.circle")
        } description: {
            Text("Your server has Aurral \(version). Update it to \(Bootstrap.fullVersion) or later to use this. Your music plays as usual.")
        } actions: {
            // Stays enabled, or the focus would leave it.
            Button(isChecking ? "Checking…" : "Check again") {
                guard !isChecking else { return }
                isChecking = true
                Task {
                    await model.checkVersion()
                    isChecking = false
                    if model.oldServer == nil { updated() }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 600)
    }
}

struct LoadFailure: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Try again", action: retry)
        }
    }
}

/// Something with a picture that opens a page.
struct Card: View {
    let title: String
    var subtitle: String?
    let imagePath: String?
    var isRound = false
    var width: CGFloat = 320

    var body: some View {
        VStack(alignment: isRound ? .center : .leading, spacing: 0) {
            Artwork(path: imagePath, size: .grid, placeholder: isRound ? "music.microphone" : "music.note")
                .clipShape(.rect(cornerRadius: isRound ? width / 2 : 14))
                .frame(width: width, height: width)
                .hoverEffect(.highlight)
                .buttonBorderShape(isRound ? .circle : .roundedRectangle(radius: 14))
                .padding(.bottom, 28)
            Text(title).font(.system(size: 28, weight: .medium)).lineLimit(1)
            if let subtitle { Text(subtitle).font(.system(size: 24)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(width: width, alignment: isRound ? .center : .leading)
    }
}

extension Card {
    init(_ album: Album, showsYear: Bool = false, width: CGFloat = 320) {
        self.init(title: album.title, subtitle: showsYear ? album.year : album.artist, imagePath: album.coverPath, width: width)
    }

    init(_ artist: Artist, width: CGFloat = 320) {
        self.init(title: artist.name, imagePath: artist.imagePath, isRound: true, width: width)
    }

    init(_ album: CatalogAlbum, showsYear: Bool = false, showsRelease: Bool = false, width: CGFloat = 320) {
        var subtitle: String? = showsYear ? album.year : album.artist
        // Not out yet, so the date matters more than anything.
        if let release = album.release, album.isUpcoming(), showsYear || showsRelease {
            subtitle = "Out \(release.formatted(.dateTime.month(.abbreviated).day()))" + (showsYear ? "" : " · \(album.artist)")
        }
        self.init(title: album.title, subtitle: subtitle, imagePath: album.coverPath, width: width)
    }

    init(_ artist: CatalogArtist, width: CGFloat = 320) {
        self.init(title: artist.name, subtitle: artist.genre, imagePath: artist.imagePath, isRound: true, width: width)
    }

    init(_ playlist: BrowsePlaylist, width: CGFloat = 320) {
        self.init(title: playlist.name, subtitle: playlist.songCount.tracks, imagePath: playlist.artworkPath, width: width)
    }

    init(_ playlist: Playlist, width: CGFloat = 320) {
        self.init(title: playlist.name, subtitle: playlist.songCount.tracks, imagePath: playlist.artworkPath, width: width)
    }
}

/// A titled row of cards that scrolls sideways.
struct Shelf<Item: Identifiable, Label: View>: View {
    let title: String
    let items: [Item]
    let page: (Item) -> Page
    /// For cards with a background of their own.
    var isTiled = false
    @ViewBuilder let card: (Item) -> Label
    @Environment(\.openPage) private var openPage

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            Text(title).titleStyle(38)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(items) { item in
                        let button = Button { openPage(page(item)) } label: { card(item) }
                        if isTiled { button.buttonStyle(.card) } else { button.buttonStyle(.borderless).holdMenu(for: page(item)) }
                    }
                }
            }
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
        }
        .focusSection()
    }
}

/// A song with its cover, for lists that mix albums.
/// The end of a track's row. A length means it's yours. A preview may stop after
/// 30 seconds, so its row doesn't promise the whole song's.
struct RowEnd: View {
    let duration: Double?
    let isPreview: Bool
    var isDownloading = false
    /// In place of the length, for one that can't be played.
    var trouble: String?

    init(duration: Double?, isPreview: Bool, isDownloading: Bool = false) {
        self.duration = duration
        self.isPreview = isPreview
        self.isDownloading = isDownloading
    }

    init(song: Song) {
        self.init(duration: song.duration, isPreview: song.isPreview, isDownloading: song.missing == .downloading)
        if !song.isPlayable { trouble = song.missing == .downloading ? "Downloading" : song.missing == .queued ? "Queued" : "Not downloaded" }
    }

    var body: some View {
        HStack(spacing: 12) {
            if isDownloading { ProgressView().controlSize(.small).accessibilityHidden(true) }
            if let trouble {
                Text(trouble).font(.system(size: 25)).opacity(0.65)
            } else if isPreview {
                if !isDownloading { Image(systemName: "waveform").font(.system(size: 23, weight: .semibold)).opacity(0.72).accessibilityHidden(true) }
                Text("Preview").font(.system(size: 25, weight: .semibold)).opacity(0.72).accessibilityLabel(isDownloading ? "Preview, downloading" : "Preview")
            } else if let duration {
                Text(duration.clock).font(.system(size: 25)).monospacedDigit().opacity(0.65)
            }
        }
    }
}

/// On the row that's being moved. Always there: when it came and went, VoiceOver lost track of the row.
struct MovingMark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: "arrow.up.arrow.down").font(.system(size: 28, weight: .semibold))
            .frame(width: isOn ? 36 : 0).opacity(isOn ? 1 : 0).accessibilityHidden(true)
    }
}

struct SongRow: View {
    let song: Song
    var showsAlbum = false
    var isMoving = false
    /// Under the title, instead of the artist.
    var subtitle: String?

    @Environment(AppModel.self) private var model
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        HStack(spacing: 26) {
            Artwork(path: song.artworkPath, size: .grid, cornerRadius: 8).frame(width: 72)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.system(size: 29, weight: .medium)).lineLimit(1)
                Text(subtitle ?? song.artist).font(.system(size: 24)).opacity(0.65).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsAlbum {
                Text(song.album).font(.system(size: 25)).opacity(0.65).lineLimit(1).frame(width: 480, alignment: .leading)
            }
            HStack(spacing: 20) {
                MovingMark(isOn: isMoving).padding(.trailing, isMoving ? 0 : -20)
                if model.isCurrent(song) { PlayingBars(isPlaying: model.deck.isPlaying).font(.system(size: 26)) }
                RowEnd(song: song)
            }
            .fixedSize()
            // The same with or without the bars, so columns line up.
            .frame(minWidth: 190, alignment: .trailing)
        }
        .frame(height: 96)
    }
}

/// Picking a song plays on from there. Picking the one that's on opens the player.
struct SongButton: View {
    /// What can be done to a track in a playlist, from the menu a long press opens.
    struct Edits {
        let isMoving: Bool, isFirst: Bool, isLast: Bool
        let move, place, toTop, toBottom, remove: () -> Void
    }

    let song: Song
    var showsAlbum = false
    var subtitle: String?
    var edits: Edits?
    let play: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    var body: some View {
        Button {
            if let edits, edits.isMoving { return edits.place() }
            guard song.isPlayable else { return }
            if !model.isCurrent(song) { play() }
            openPage(.player)
        } label: {
            SongRow(song: song, showsAlbum: showsAlbum, isMoving: edits?.isMoving == true, subtitle: subtitle).opacity(song.isPlayable || edits == nil ? 1 : 0.5)
        }
        .buttonStyle(RowButtonStyle())
        // One that never arrived can still be taken off a playlist.
        .disabled(!song.isPlayable && edits == nil)
        .contextMenu {
            if song.isPlayable { QueueMenu(radio: RadioSeed([song]), first: song) { [song] } }
            if let edits { Section { editing(edits) } }
        }
    }

    @ViewBuilder private func editing(_ edits: Edits) -> some View {
        if !edits.isFirst || !edits.isLast { Button("Move", systemImage: "arrow.up.arrow.down", action: edits.move) }
        if !edits.isFirst { Button("Move to top", systemImage: "arrow.up.to.line", action: edits.toTop) }
        if !edits.isLast { Button("Move to bottom", systemImage: "arrow.down.to.line", action: edits.toBottom) }
        Button("Remove from playlist", systemImage: "text.badge.minus", role: .destructive, action: edits.remove)
    }
}

/// While a track is being moved.
struct MoveHint: View {
    var body: some View {
        Text("Up or down to move, Select to place it, Back to cancel")
            .font(.system(size: 27, weight: .medium)).padding(.horizontal, 36).frame(height: 76)
            .glassEffect(.regular, in: .capsule)
            .transition(.move(edge: .bottom).combined(with: .opacity)).allowsHitTesting(false)
    }
}

/// For the menu a long press opens.
struct QueueMenu: View {
    var radio: RadioSeed?
    var first: Song?
    let songs: () async throws -> [Song]
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    var body: some View {
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { add { model.playNext($0) } }
        Button("Add to queue", systemImage: "text.append") { add { model.addToQueue($0) } }
        if let first, first.trackID != nil, first.albumID != nil {
            Button("Add to playlist", systemImage: "music.note.list") { openPage(.addToPlaylist([first])) }
        }
        if let radio {
            Button("Start radio", image: .radio) {
                Task { if (try? await model.startRadio(radio, first: first)) != nil { openPage(.player) } }
            }
        }
        if let first { Section { TasteButton(subject: .track(first)) } }
    }

    private func add(_ put: @escaping ([Song]) -> Void) {
        Task { if let songs = try? await songs() { put(songs) } }
    }
}

/// For holding Select on an album's cover.
struct AlbumMenu: View {
    let album: Album
    var showsArtist = true
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    var body: some View {
        Button("Play", systemImage: "play.fill") { play() }
        Button("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { fetch { model.playNext($0) } }
        Button("Add to queue", systemImage: "text.append") { fetch { model.addToQueue($0) } }
        Button("Add to playlist", systemImage: "music.note.list") { fetch { openPage(.addToPlaylist($0)) } }
        Button("Start radio", image: .radio) {
            Task { if (try? await model.startRadio(RadioSeed(album: album.id))) != nil { openPage(.player) } }
        }
        if showsArtist, let id = album.artistID {
            Button("Go to artist", systemImage: "music.microphone") { openPage(.artist(Artist(id: id, name: album.artist))) }
        }
    }

    private func play(shuffled: Bool = false) {
        fetch {
            model.play($0, shuffled: shuffled)
            openPage(.player)
        }
    }

    private func fetch(_ use: @escaping ([Song]) -> Void) {
        Task {
            guard let tracks = try? await model.load({ try await $0.tracks(albumID: album.id) }) else { return }
            let songs = tracks.map { $0.song(on: album) }.filter(\.isPlayable)
            if !songs.isEmpty { use(songs) }
        }
    }
}

/// The same for an album from outside the library. What isn't owned plays as previews.
struct CatalogAlbumMenu: View {
    let album: CatalogAlbum
    var showsArtist = true
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage

    var body: some View {
        Button("Play or preview", systemImage: "waveform") {
            Task {
                guard let songs = try? await model.load({ try await $0.tracks(on: album, status: $0.status(of: album)).map(\.song) }), songs.contains(where: \.isPlayable) else { return }
                model.play(songs)
                openPage(.player)
            }
        }
        if showsArtist, let id = album.artistMBID {
            Button("Go to artist", systemImage: "music.microphone") { openPage(.catalogArtist(CatalogArtist(id: id, name: album.artist))) }
        }
    }
}

extension View {
    /// Holding Select on a cover opens a menu, for the pages that have one.
    @ViewBuilder func holdMenu(for page: Page, showsArtist: Bool = true) -> some View {
        switch page {
        case .album(let album): contextMenu { AlbumMenu(album: album, showsArtist: showsArtist) }
        case .catalogAlbum(let album): contextMenu { CatalogAlbumMenu(album: album, showsArtist: showsArtist) }
        default: self
        }
    }
}

struct FavoriteButton: View {
    let id: String
    var isListed = false
    /// Among the player's controls, which are all plain circles.
    var isRound = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let isOn = model.favorites.isOn(id, otherwise: isListed), symbol = isOn ? "heart.fill" : "heart"
        Group {
            if isRound {
                Button { model.favorites.toggle(id, listed: isListed) } label: { RoundIcon(symbol: symbol) }.buttonBorderShape(.circle)
            } else {
                PillButton("Favorite", systemImage: symbol) { model.favorites.toggle(id, listed: isListed) }
            }
        }
        .accessibilityLabel("Favorite")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Play and Shuffle for something that has to be fetched first.
struct PlayButtons: View {
    /// Set to put the focus on Play.
    var focus: FocusState<Bool>.Binding?
    let play: (_ shuffled: Bool) async throws -> Void
    @Environment(\.openPage) private var openPage
    @State private var failure: String?
    @State private var isStarting = false

    var body: some View {
        Group {
            let play = Button("Play", systemImage: "play.fill") { start(shuffled: false) }
            if let focus { play.focused(focus) } else { play }
            PillButton("Shuffle", systemImage: "shuffle") { start(shuffled: true) }
        }
        .alert("Couldn’t play that", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func start(shuffled: Bool) {
        guard !isStarting else { return }
        isStarting = true
        Task {
            defer { isStarting = false }
            do {
                try await play(shuffled)
                openPage(.player)
            } catch is CancellationError {
            } catch {
                failure = error.explanation
            }
        }
    }
}

/// Similar music, starting from an album or artist.
struct RadioButton: View {
    let seed: RadioSeed
    @Environment(AppModel.self) private var model
    @Environment(\.openPage) private var openPage
    @State private var failure: String?
    @State private var isStarting = false

    var body: some View {
        PillButton("Radio", icon: Image(.radio)) {
            guard !isStarting else { return }
            isStarting = true
            Task {
                defer { isStarting = false }
                do {
                    try await model.startRadio(seed)
                    openPage(.player)
                } catch is CancellationError {
                } catch { failure = error.explanation }
            }
        }
        .accessibilityLabel("Start radio")
        .failureAlert("Couldn’t start radio", $failure)
    }
}

extension Int {
    var tracks: String { self == 1 ? "1 track" : "\(formatted()) tracks" }
    var albums: String { self == 1 ? "1 album" : "\(formatted()) albums" }
}

extension Collection<Song> {
    /// Such as "98 tracks, 5 hr 52 min". Songs that aren't here yet may have no length.
    var summary: String {
        let minutes = Int((compactMap(\.duration).reduce(0, +) / 60).rounded(.up))
        guard minutes > 0 else { return count.tracks }
        return count.tracks + (minutes < 60 ? ", \(minutes) min" : ", \(minutes / 60) hr \(minutes % 60) min")
    }
}
