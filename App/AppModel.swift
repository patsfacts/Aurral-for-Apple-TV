import AurralKit
import Observation
import PlaybackKit
import SwiftUI
import TVServices

@Observable
final class AppModel {
    private(set) var session: Session?
    private(set) var signInNotice: String?
    let player = Player()
    let images = ImageStore()
    let favorites = Favorites()
    let activity = ActivityMonitor()
    let taste = Taste()
    /// What this account may add. Nothing, until the server says.
    private(set) var abilities = Abilities()
    /// The server's version, when it's too old for some of the app.
    private(set) var oldServer: String?
    /// What the song that's on does to the player's screens, if anything.
    private(set) var surprise: Surprise?
    @ObservationIgnored private var genres: [String: [String]] = [:]
    @ObservationIgnored private(set) lazy var sleepTimer = SleepTimer(player: player)
    /// Set in December, once Aurral has put it together.
    private(set) var wrapped: Wrapped.Recap?
    /// Put away until next year, here or on another device.
    private(set) var isWrappedHidden = false
    /// Artists added since the app opened, and what that set downloading.
    var followed: [String: DownloadPlan] = [:]
    /// Changes made here, which the server's lists can take a moment to show.
    private var renamedPlaylists: [Playlist.ID: String] = [:]
    private var deletedPlaylists: Set<Playlist.ID> = []
    @ObservationIgnored let plays = PlayReporter()
    @ObservationIgnored private(set) lazy var connect = Connect(model: self)
    /// What the player's screens show: this Apple TV, or the device it controls.
    var deck: any Deck { connect.remote ?? player }

    /// What's queued, by where it streams from. The player only knows how to
    /// play a song, not what Aurral calls it.
    @ObservationIgnored private var songs: [String: Song] = [:]
    /// The playlist or Flow each item was started from. By item, as the same song can be queued from two places.
    @ObservationIgnored private var lists: [PlaybackItem.ID: ListOrigin] = [:]
    /// By song, including the ones that have none.
    @ObservationIgnored private var lyrics: [String: Lyrics?] = [:]
    @ObservationIgnored private var source: SongSource?
    /// Keeps going for as long as it's listened to.
    @ObservationIgnored private var station: RadioSeed?
    /// Just hearing one track, so nothing follows it.
    @ObservationIgnored private var isAuditioning = false
    @ObservationIgnored private var extending: Task<Void, Never>?
    /// Carries on with similar music when the queue ends.
    var isAutoplayOn = UserDefaults.standard.object(forKey: "autoplay") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isAutoplayOn, forKey: "autoplay")
            if isAutoplayOn { extendQueue() } else { player.removeAutoplay() }
        }
    }

    /// Leaves previews out of a list that also has whole songs.
    var skipsPreviews = UserDefaults.standard.bool(forKey: "skipsPreviews") {
        didSet { UserDefaults.standard.set(skipsPreviews, forKey: "skipsPreviews") }
    }

    init() {
        #if DEBUG
        let robot = Robot.session
        #else
        let robot: Session? = nil
        #endif
        if robot == nil { Keychain.share() }
        session = robot ?? Keychain.load()
        player.artworkLoader = { [images] path in await images.image(path, size: .large) }
        player.onListening = { [weak self] item in self?.song(for: item).map { if !$0.isPreview { self?.plays.listening(to: $0) } } }
        player.onPlayed = { [weak self] item in self?.song(for: item).map { self?.plays.played($0) } }
        // Asking who's signed in goes to sign-in if the session really has ended.
        player.onSignedOut = { [weak self] in Task { _ = try? await self?.load { try await $0.abilities() } } }
        player.isServerUp = { [weak self] in
            guard let client = self?.client else { return true }
            do { _ = try await client.connect() } catch AurralError.unreachable, AurralError.server { return false } catch { return true }
            return true
        }
        player.onRunningLow = { [weak self] in self?.extendQueue() }
        sessionChanged()
        #if DEBUG
        if robot != nil { Robot.watch(self) }
        #endif
    }

    var client: AurralClient? {
        session.map { AurralClient(server: $0.server, token: $0.token) }
    }

    // MARK: Session

    func signIn(address: String, username: String, password: String) async throws {
        #if DEBUG
        guard ServerAddress.candidates(address).allSatisfy(Robot.allows) else { throw AurralError.unreachable }
        #endif
        let (client, about) = try await AurralClient.find(address)
        let session = try await client.signIn(username: username, password: password, to: about)
        Keychain.save(session)
        UserDefaults.standard.set(client.server.url.absoluteString, forKey: "lastServer")
        UserDefaults.standard.set(username, forKey: "lastUsername")
        signInNotice = nil
        self.session = session
        sessionChanged()
    }

    func signOut(notice: String? = nil) {
        if notice == nil, let client { Task { try? await client.signOut() } }
        forgetSource()
        player.stop()
        Keychain.clear()
        images.reset()
        lyrics = [:]
        songs = [:]
        lists = [:]
        genres = [:]
        signInNotice = notice
        session = nil
        sessionChanged()
    }

    private func sessionChanged() {
        images.client = client
        TVTopShelfContentProvider.topShelfContentDidChange()
        favorites.reset(client)
        activity.use(client)
        taste.use(client)
        connect.use(client)
        plays.use(client, session: session)
        abilities = Abilities()
        oldServer = nil
        followed = [:]
        renamedPlaylists = [:]
        deletedPlaylists = []
        wrapped = nil
        refreshAbilities()
        lookForWrapped()
    }

    /// Asked each time the app comes forward, since an admin can change them.
    func refreshAbilities() {
        guard let session else { return }
        Task {
            guard let found = try? await load({ try await $0.abilities() }), session == self.session else { return }
            abilities = found
        }
        Task { await checkVersion() }
        Task { await taste.refresh() }
    }

    /// An update can arrive at any time, so this is asked again too.
    func checkVersion() async {
        guard let session, let about = try? await client?.connect(), session == self.session else { return }
        oldServer = about.oldVersion
    }

    private func lookForWrapped() {
        guard let session else { return }
        Task {
            // Putting it together the first time can take a few minutes.
            for _ in 0..<40 {
                guard session == self.session, let found = try? await client?.wrapped() else { return }
                if let recap = found.summary, recap.totalPlays > 0, session == self.session {
                    wrapped = recap
                    isWrappedHidden = found.bannerHidden
                }
                guard found.building else { return }
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    /// Runs a library request, returning to sign-in if the session has ended.
    func load<Result: Sendable>(_ request: (AurralClient) async throws -> Result) async throws -> Result {
        guard let client else { throw AurralError.sessionExpired }
        do {
            return try await request(client)
        } catch AurralError.sessionExpired {
            signOut(notice: AurralError.sessionExpired.errorDescription)
            throw AurralError.sessionExpired
        }
    }

    // MARK: Playlists

    func name(of playlist: Playlist) -> String { renamedPlaylists[playlist.id] ?? playlist.name }

    /// With what was changed here a moment ago.
    func upToDate(_ playlists: [Playlist]) -> [Playlist] {
        playlists.filter { !deletedPlaylists.contains($0.id) }.map { $0.named(name(of: $0)) }
    }

    func playlists() async throws -> [Playlist] {
        let found = try await load { try await $0.playlists() }
        // Once the server says the same, its own name counts again.
        for playlist in found where renamedPlaylists[playlist.id] == playlist.name { renamedPlaylists[playlist.id] = nil }
        return found
    }

    func rename(_ playlist: Playlist, to name: String) async throws {
        try await load { try await $0.rename(playlist, to: name) }
        renamedPlaylists[playlist.id] = name
    }

    func delete(_ playlist: Playlist) async throws {
        try await load { try await $0.delete(playlist) }
        deletedPlaylists.insert(playlist.id)
    }

    /// Whether this account may rename and delete it, as well as change its tracks.
    func manages(_ playlist: Playlist) -> Bool { abilities.isAdmin || (playlist.ownerID != nil && playlist.ownerID == session?.user.id) }

    // MARK: Songs

    func song(for item: PlaybackItem?) -> Song? { item.flatMap { songs[$0.mediaKey]?.started(from: lists[$0.id]) } }

    /// Where a song's album is: in the library, or outside it for a preview.
    func albumPage(of song: Song) -> Page? {
        if let id = song.albumID { return .album(Album(id: id, title: song.album, artist: song.artist, releaseDate: nil, coverPath: song.artworkPath, artistID: song.artistID, mbid: song.albumMBID)) }
        return song.albumMBID.map { .catalogAlbum(CatalogAlbum(id: $0, title: song.album, artist: song.artist, artistMBID: song.artistMBID, coverPath: song.artworkPath)) }
    }

    /// The same for its artist. The server may have to look up whether they're in the library.
    func artistPage(of song: Song) async -> Page? {
        if let id = song.artistID { return .artist(Artist(id: id, name: song.artist, mbid: song.artistMBID)) }
        guard let mbid = song.artistMBID else { return nil }
        let artist = CatalogArtist(id: mbid, name: song.artist)
        if let owned = try? await load({ try await $0.libraryArtist(for: artist) }) { return .artist(owned) }
        return .catalogArtist(artist)
    }

    func isCurrent(_ song: Song) -> Bool {
        !deck.isIdle && song.streamPath != nil && deck.current?.mediaKey == song.streamPath
    }

    func hasLyrics(for item: PlaybackItem) -> Bool { lyrics[item.mediaKey] != nil }

    /// Nil when the song has none. Asked once per song.
    func lyrics(for item: PlaybackItem) async throws -> Lyrics? {
        if let known = lyrics[item.mediaKey] { return known }
        guard let song = song(for: item) else { return nil }
        let found = try await load { try await $0.lyrics(for: song) }
        lyrics[item.mediaKey] = .some(found)
        return found
    }

    func lookForSurprise(in item: PlaybackItem?) async {
        guard let item, let song = song(for: item) else { return surprise = nil }
        if let found = Surprise(title: song.title, artist: song.artist, album: song.album) { return surprise = found }
        // Carols can have ordinary names, but the album's genre gives them away.
        guard let album = song.albumID else { return surprise = nil }
        if genres[album] == nil {
            let found = try? await client?.genres(albumID: album)
            guard !Task.isCancelled else { return }
            genres[album] = found
        }
        surprise = Surprise(title: song.title, genres: genres[album] ?? [])
    }

    // MARK: Playing

    /// A list too long to queue whole. More is fetched as it plays.
    struct SongSource {
        let query: SongQuery
        var offset = 0
        var isShuffled = false
        var played: [String] = []
    }

    /// Plays what's playable, starting with `start` or the first song after it.
    /// On whichever device is being controlled. `start` is a song somebody
    /// picked, which plays even when it's a preview and those are skipped.
    func play(_ list: [Song], from start: Int? = nil, shuffled: Bool = false, then source: SongSource? = nil) {
        let (list, start) = skipsPreviews ? list.skippingPreviews(from: start) : (list, start ?? 0)
        guard let remote = connect.remote else { return playHere(list, from: start, shuffled: shuffled, then: source) }
        let tracks = ConnectTrack.message(list, from: start)
        let chosen = list.indices.contains(start) ? list[start].trackID ?? list[start].id : nil
        var command = ConnectCommand("play_queue").with(\.tracks, tracks).with(\.shuffle, shuffled)
        if !shuffled, let chosen { command.startTrackId = ConnectID(chosen) }
        remote.send(command)
    }

    func playHere(_ list: [Song], from start: Int = 0, shuffled: Bool = false, then source: SongSource? = nil) {
        guard let client else { return }
        let playable = list.enumerated().filter { $0.element.isPlayable }
        guard !playable.isEmpty else { return }
        forgetSource()
        self.source = source
        let index = playable.firstIndex { $0.offset >= start } ?? 0
        player.play(playable.map { item($0.element, client) }, startingAt: index, shuffled: shuffled)
    }

    /// One track on this Apple TV, to judge it by.
    func audition(_ song: Song) {
        playHere([song])
        isAuditioning = true
        extending?.cancel()
        extending = nil
    }

    /// Straight after what's playing, or right away if nothing is.
    /// A mix of whole songs and previews adds only the songs, as in Aurral's own app.
    func playNext(_ list: [Song]) { add(list.skippingPreviews().list, "queue_next", here: playNextHere) }

    func addToQueue(_ list: [Song]) { add(list.skippingPreviews().list, "add_to_queue", here: addToQueueHere) }

    private func add(_ list: [Song], _ command: String, here: ([Song]) -> Void) {
        guard let remote = connect.remote else { return here(list) }
        remote.send(ConnectCommand(command).with(\.tracks, ConnectTrack.message(list)))
    }

    func playNextHere(_ list: [Song]) {
        // A queue that has ended still has a last song.
        if player.current == nil || player.state == .idle { playHere(list) } else { player.playNext(items(list)) }
    }

    /// Ahead of anything Autoplay added, which is only there to follow on.
    func addToQueueHere(_ list: [Song]) {
        guard player.current != nil, player.state != .idle else { return playHere(list) }
        player.removeAutoplay()
        player.append(items(list))
    }

    func clearQueue() {
        forgetSource()
        player.stop()
    }

    /// Everything after the current song. The list it came from goes too, or its
    /// next page would fill the queue again. Autoplay carries on, after `delay` or
    /// just before the song ends.
    func clearUpNext(autoplayAfter delay: Duration = .zero) {
        forgetSource()
        player.clearUpcoming()
        guard delay > .zero else { return autoplay() }
        let end = ContinuousClock.now + delay, wasOn = player.state != .idle
        extending = Task {
            while ContinuousClock.now < end, !wasOn || player.state != .idle, player.duration - player.currentTime > player.settings.crossfade + 5 {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            extending = nil
            autoplay(carryingOn: wasOn)
        }
    }

    /// Autoplay adds music by itself once the queue ends.
    var willAutoplay: Bool { isAutoplayOn && player.queue.repeatMode == .off }
    /// More of the list it came from follows than is in the queue yet.
    var hasMoreToQueue: Bool { source != nil || station != nil }

    /// Where the rest of the queue comes from, to put it back after an undo.
    typealias Origin = (source: SongSource?, station: RadioSeed?)
    var origin: Origin {
        get { (source, station) }
        set {
            forgetSource()
            (source, station) = newValue
        }
    }

    /// Something else decides what's in the queue now.
    func forgetSource() {
        extending?.cancel()
        extending = nil
        source = nil
        station = nil
        isAuditioning = false
    }

    func items(_ list: [Song], isAutoplay: Bool = false, playableOnly: Bool = true) -> [PlaybackItem] {
        guard let client else { return [] }
        return list.filter { $0.isPlayable || !playableOnly }.map { item($0, client, isAutoplay: isAutoplay) }
    }

    func play(_ album: Album, from start: Int = 0, shuffled: Bool = false) async throws {
        let tracks = try await load { try await $0.tracks(albumID: album.id) }
        play(tracks.map { $0.song(on: album) }, from: start, shuffled: shuffled)
    }

    func play(_ query: SongQuery, shuffled: Bool = false) async throws {
        var source = SongSource(query: query, isShuffled: shuffled)
        let songs = try await fetch(&source)
        play(songs, then: source)
    }

    private func extendQueue() {
        guard extending == nil else { return }
        if station != nil { extendFromStation() } else if source != nil { extendFromSource() } else { autoplay() }
    }

    /// Plays `first`, then music like the seed.
    func startRadio(_ seed: RadioSeed, first: Song? = nil) async throws {
        // From here on it's the radio, not the playlist it was found in.
        let first = first?.isPlayable == true ? first?.started(from: nil) : nil
        // Picking the song that's on carries it on, rather than starting it again.
        let songs = try await load { try await $0.radio(seed, excluding: [first?.trackID].compactMap { $0 }) }
        let list = [first].compactMap { $0 } + songs
        guard !list.isEmpty else { throw AurralError.server(status: 404, message: "Nothing similar was found in your Library.") }
        play(list)
        if connect.remote == nil { station = seed }
    }

    private func extendFromStation() {
        guard let station else { return }
        let queued = player.queue.items.compactMap { song(for: $0)?.trackID }
        extending = Task {
            let songs = try? await load { try await $0.radio(station, excluding: queued) }
            guard !Task.isCancelled else { return }
            extending = nil
            guard let songs else { return }
            if songs.isEmpty { self.station = nil }
            player.append(items(songs))
        }
    }

    private func extendFromSource() {
        guard var source else { return }
        extending = Task {
            // Whatever goes wrong, the next song asks again.
            let songs = try? await fetch(&source)
            guard !Task.isCancelled, let client else { return }
            extending = nil
            guard let songs else { return }
            // Once the list has ended, Autoplay takes over.
            self.source = songs.isEmpty ? nil : source
            player.append(songs.map { item($0, client) })
            if songs.isEmpty { autoplay() }
        }
    }

    /// Starts with the last chosen song, then keeps a couple ahead, as Aurral's
    /// other players do. If the last song ends before there's an answer, the music
    /// still goes on.
    private func autoplay(carryingOn: Bool? = nil) {
        let upNext = player.queue.upNext
        guard isAutoplayOn, !isAuditioning, extending == nil, player.current != nil, player.queue.repeatMode == .off, upNext.count <= 2, upNext.allSatisfy(\.isAutoplay) else { return }
        let queue = player.queue.items.compactMap { song(for: $0) }
        let heard = player.queue.items.prefix(player.queue.index + 1).suffix(5).compactMap { song(for: $0) }.reversed()
        let seeds = heard.contains { !$0.isPreview } ? heard.filter { !$0.isPreview } : Array(heard)
        let carriesOn = carryingOn ?? (player.state != .idle)
        extending = Task {
            let songs = try? await load { try await $0.radio(RadioSeed(seeds), excluding: queue.compactMap(\.trackID)) }
            guard !Task.isCancelled, let client else { return }
            extending = nil
            guard let songs, isAutoplayOn, player.queue.repeatMode == .off else { return }
            player.append(songs.map { item($0, client, isAutoplay: true) }, carryingOn: carriesOn)
        }
    }

    private func fetch(_ source: inout SongSource) async throws -> [Song] {
        let request = source
        let page = try await load {
            try await $0.songs(request.query, offset: request.offset, shuffled: request.isShuffled, excluding: request.played)
        }
        source.offset += page.songs.count
        // The server takes at most 2000 to leave out.
        if source.isShuffled { source.played = (source.played + page.songs.compactMap(\.trackID)).suffix(2000) }
        return page.songs
    }

    private func item(_ song: Song, _ client: AurralClient, isAutoplay: Bool = false) -> PlaybackItem {
        let path = song.streamPath ?? ""
        songs[path] = song
        let file = client.file(path, format: song.format)
        let item = PlaybackItem(
            mediaKey: path, title: song.title, artist: song.artist, album: song.album, albumID: song.albumID ?? "",
            artworkPath: song.artworkPath, duration: song.duration, sampleRate: song.sampleRate,
            fileExtension: file.fileExtension, fileRequest: file.request, streamURL: client.playerURL(path, format: song.format),
            fallback: (client.clip(of: song) ?? client.libraryCopy(of: song)).map { .init(request: $0.request, url: $0.url) }, isPreview: song.isPreview, isAutoplay: isAutoplay
        )
        if let list = song.list { lists[item.id] = list }
        return item
    }
}

/// Hearts, kept right everywhere at once.
@Observable
final class Favorites {
    @ObservationIgnored private var client: AurralClient?
    /// What's been changed or looked up here, which is newer than any list.
    private var known: [String: Bool] = [:]
    private var songIDs: [String: String] = [:]

    func reset(_ client: AurralClient?) {
        self.client = client
        known = [:]
        songIDs = [:]
    }

    func isOn(_ id: String, otherwise listed: Bool = false) -> Bool { known[id] ?? listed }

    /// Nil until it's been looked up, and for songs outside the library.
    func id(for song: Song?) -> String? { song?.trackID.flatMap { songIDs[$0] } }

    func lookUp(_ song: Song?) async {
        guard let client, let trackID = song?.trackID, songIDs[trackID] == nil,
              let found = try? await client.songFavorites([trackID])[trackID] else { return }
        if known[found.id] == nil { known[found.id] = found.isFavorite }
        songIDs[trackID] = found.id
    }

    func toggle(_ id: String, listed: Bool) {
        guard let client else { return }
        let on = !isOn(id, otherwise: listed)
        known[id] = on
        Task {
            do { try await client.setFavorite(id, on) } catch { if known[id] == on { known[id] = !on } }
        }
    }
}
