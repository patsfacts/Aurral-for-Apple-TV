import AurralKit
import Observation
import PlaybackKit
import SwiftUI
import TVServices

@Observable
final class AppModel {
    private(set) var people = People()
    /// Of whoever is on. Nil when they have to sign in first.
    var session: Session? { people.current.flatMap { $0.needsSignIn ? nil : $0.session } }
    private(set) var signInNotice: String?
    var who: Who? { willSet { if newValue != nil, !isCovered { willCover?() } } }
    var signingIn: SigningIn? { willSet { if newValue != nil, !isCovered { willCover?() } } }
    /// While the focus is still where it's to come back to.
    @ObservationIgnored var willCover: (() -> Void)?
    /// Changes with whoever is on, whose pages all start over.
    private(set) var visit = 0
    /// Set by Discover, or by there being something else to open.
    @ObservationIgnored var isFirstPageReady = false
    private(set) var pendingLink: URL?
    @ObservationIgnored private var openedAt = Date.distantPast
    @ObservationIgnored private var isAway = true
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
    @ObservationIgnored private var gettingCovers: Task<Void, Never>?
    /// Carries on with similar music when the queue ends.
    var isAutoplayOn = AppModel.autoplaySetting {
        didSet {
            UserDefaults.standard.set(isAutoplayOn, forKey: "autoplay")
            guard !isAutoplayOn else { return extendQueue() }
            player.removeAutoplay()
            // A radio or a long list goes on without it.
            if station == nil, source == nil { stopAsking() }
        }
    }

    /// Leaves previews out of a list that also has whole songs.
    var skipsPreviews = AppModel.previewSetting {
        didSet { UserDefaults.standard.set(skipsPreviews, forKey: "skipsPreviews") }
    }

    private static var autoplaySetting: Bool { UserDefaults.standard.object(forKey: "autoplay") as? Bool ?? true }
    private static var previewSetting: Bool { UserDefaults.standard.bool(forKey: "skipsPreviews") }

    init() {
        #if DEBUG
        let robot = Robot.people
        #else
        let robot: People? = nil
        #endif
        if robot == nil { Keychain.share() }
        people = robot ?? Keychain.load()
        if let id = people.currentID { PersonalSettings.use(for: id) }
        #if DEBUG
        // The robot has just put them back to those of a new install.
        if robot != nil { (isAutoplayOn, skipsPreviews) = (Self.autoplaySetting, Self.previewSetting) }
        #endif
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
        player.onComingUp = { [weak self] in self?.getCovers(for: $0) }
        player.onWantsMore = { [weak self] in self?.askForMore() }
        sessionChanged()
        askIfNobodyIsOn()
        #if DEBUG
        if robot != nil { Robot.watch(self) }
        if let seconds = UserDefaults.standard.string(forKey: "robotPatience").flatMap(Double.init) { player.patience = .seconds(seconds) }
        #endif
    }

    var client: AurralClient? {
        session.map { AurralClient(server: $0.server, token: $0.token) }
    }

    // MARK: People

    /// Asks who's listening, over the pages.
    struct Who: Equatable {
        /// Whoever is on, unless something was opened for another.
        var selected: Person.ID?
        /// The app asked, or nobody is on, so Back leaves it.
        var isAsked = false
        /// What to open, once the one it's for is chosen.
        var link: URL?
        /// Their first page is still loading.
        var chosen: Person.ID?
    }

    /// The sign-in page, over whatever was there. For somebody whose session
    /// ended, or somebody new.
    struct SigningIn: Equatable {
        var person: Person.ID?
        var link: URL?
    }

    var isCovered: Bool { who != nil || signingIn != nil }
    /// The usual sign-in page: nobody else is here to choose from.
    var isAlone: Bool { people.list.count < 2 }

    /// `link` opens as them.
    func choose(_ id: Person.ID, then link: URL? = nil) {
        guard let person = people[id] else { return }
        if person.needsSignIn {
            signingIn = SigningIn(person: id, link: link)
        } else if id == people.currentID, session != nil {
            who = nil
            if let link { pendingLink = link }
        } else {
            leave()
            begin(id, then: link)
        }
    }

    func signIn(address: String, username: String, password: String) async throws {
        #if DEBUG
        guard ServerAddress.candidates(address).allSatisfy(Robot.allows) else { throw AurralError.unreachable }
        #endif
        let (client, about) = try await AurralClient.find(address)
        let session = try await client.signIn(username: username, password: password, to: about)
        UserDefaults.standard.set(client.server.url.absoluteString, forKey: "lastServer")
        UserDefaults.standard.set(username, forKey: "lastUsername")
        let known = people.person(with: session), link = signingIn?.link
        if let known, known.id == people.currentID, self.session != nil {
            // They're on already, and their music needs the session it has.
            Task { try? await AurralClient(server: session.server, token: session.token).signOut() }
            signingIn = nil
            who = nil
            return
        }
        // Only now, so a wrong password doesn't stop the music.
        leave()
        // With nobody else here, it's as if the last one had signed out.
        if signingIn == nil, known == nil { people.list.forEach { people.remove($0.id) } }
        let id = people.add(session)
        if let known, !known.needsSignIn { Task { try? await known.client.signOut() } }
        signInNotice = nil
        signingIn = nil
        who = nil
        begin(id, then: link)
    }

    private func begin(_ id: Person.ID, then link: URL? = nil) {
        people.choose(id)
        keepPeople()
        PersonalSettings.use(for: id)
        isAutoplayOn = Self.autoplaySetting
        skipsPreviews = Self.previewSetting
        pendingLink = link
        isFirstPageReady = link != nil
        visit += 1
        sessionChanged()
        guard who != nil else { return }
        who?.chosen = id
        let visit = visit
        Task {
            // Then the page says for itself that it can't load.
            for _ in 0..<80 where !isFirstPageReady && visit == self.visit { try? await Task.sleep(for: .milliseconds(100)) }
            if visit == self.visit, signingIn == nil { who = nil }
        }
    }

    /// The music stops, and is kept for whoever it belongs to.
    @discardableResult private func leave() -> Task<Void, Never>? {
        let saving = people.currentID.flatMap { connect.leave($0) }
        sleepTimer.cancel()
        forgetSource()
        player.stop()
        lyrics = [:]
        songs = [:]
        lists = [:]
        genres = [:]
        return saving
    }

    /// The same as signing out. Whoever is on may do it for anybody.
    func remove(_ id: Person.ID) {
        guard let person = people[id] else { return }
        // Signing out alone is often only to sign in again, so that keeps them.
        if !isAlone { PersonalSettings.forget(id) }
        let isOn = id == people.currentID
        let saving = isOn ? leave() : nil
        people.remove(id)
        // It forgets the albums of whoever is gone.
        defer { TVTopShelfContentProvider.topShelfContentDidChange() }
        keepPeople()
        if person.needsSignIn {
            LeftOff.forget(id)
        } else {
            let sending = plays.sendLast(for: id, with: person.client)
            Task {
                await saving?.value
                await sending.value
                LeftOff.forget(id)
                try? await person.client.signOut()
            }
        }
        guard isOn else { return }
        signInNotice = nil
        if let only = people.list.first, isAlone {
            who = nil
            if only.needsSignIn { sessionChanged() } else { begin(only.id) }
        } else {
            sessionChanged()
            who = people.list.first.map { Who(selected: $0.id, isAsked: true) }
        }
    }

    /// The server no longer accepts the session of whoever is on.
    private func sessionEnded(_ ended: Session) {
        guard ended == session else { return }
        leave()
        people.ended(ended)
        keepPeople()
        signInNotice = AurralError.sessionExpired.errorDescription
        sessionChanged()
        askIfNobodyIsOn()
    }

    private func askIfNobodyIsOn() {
        if session == nil, !isAlone { who = Who(selected: people.currentID, isAsked: true) }
    }

    private func keepPeople() {
        #if DEBUG
        if Robot.session != nil { return }
        #endif
        Keychain.save(people)
    }

    /// Aurral ends a session that hasn't been used for a month. Everybody here
    /// keeps theirs, however rarely it's their turn.
    private func renewSessions() {
        let key = "sessionsRenewed", last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        guard !isAlone, last.timeIntervalSinceNow < -86400 else { return }
        UserDefaults.standard.set(Date.now, forKey: key)
        for person in people.list where person.id != people.currentID && !person.needsSignIn {
            Task {
                do { _ = try await person.client.abilities() } catch AurralError.sessionExpired {
                    people.ended(person.session)
                    keepPeople()
                } catch {}
            }
        }
    }

    // MARK: Coming and going

    enum AskWho: String, CaseIterable {
        case always = "Every time", later = "After 4 hours", never = "Never"
        static let key = "askWho"
    }

    func wentAway() {
        isAway = true
        leaveItToTheListener()
        UserDefaults.standard.set(Date.now, forKey: "leftAt")
    }

    func cameForward() {
        refreshAbilities()
        renewSessions()
        guard isAway else { return }
        // The last song can have ended while the app was away.
        leaveItToTheListener()
        isAway = false
        let left = UserDefaults.standard.object(forKey: "leftAt") as? Date, away = left.map { -$0.timeIntervalSinceNow }
        UserDefaults.standard.removeObject(forKey: "leftAt")
        let isDue = switch UserDefaults.standard.string(forKey: AskWho.key).flatMap(AskWho.init) ?? .later {
        case .always: away.map { $0 >= 60 } ?? true
        case .later: away.map { $0 >= 4 * 3600 } ?? false
        case .never: false
        }
        guard isDue, !isAlone, session != nil, !isCovered, !player.isPlaying, connect.remote?.isPlaying != true, openedAt.timeIntervalSinceNow < -5 else { return }
        who = Who(selected: people.currentID, isAsked: true)
    }

    /// From the Home Screen, for whoever it was shown for.
    func open(_ url: URL) {
        openedAt = .now
        guard let id = AppLink.person(url), id != people.currentID || session == nil else {
            if session != nil {
                signingIn = nil
                who = nil
            }
            return pendingLink = url
        }
        guard let person = people[id] else {
            // They've been removed since.
            if !isAlone { who = Who(selected: people.currentID, isAsked: session == nil) }
            return
        }
        if person.needsSignIn {
            // On their own, the sign-in page is there already.
            if isAlone { pendingLink = url } else { signingIn = SigningIn(person: id, link: url) }
        } else if player.isPlaying {
            who = Who(selected: id, link: url)
        } else {
            signingIn = nil
            who = nil
            choose(id, then: url)
        }
    }

    func takeLink() -> URL? {
        defer { pendingLink = nil }
        return pendingLink
    }

    private func sessionChanged() {
        // Nobody else here needs the pictures of another server.
        if images.client?.server != client?.server { images.reset() }
        images.client = client
        TVTopShelfContentProvider.topShelfContentDidChange()
        favorites.reset(client)
        activity.use(client)
        taste.use(client)
        connect.use(client, for: people.currentID, isBack: visit > 0)
        plays.use(client, for: people.currentID)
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
        guard let session, let client else { throw AurralError.sessionExpired }
        do {
            let result = try await request(client)
            // Whoever asked is no longer on, and nobody else gets the answer.
            guard session == self.session else { throw CancellationError() }
            serverAnswered()
            return result
        } catch AurralError.sessionExpired {
            sessionEnded(session)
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
        stopAsking()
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

    private func extendQueue(carryingOn: Bool? = nil) {
        guard extending == nil else { return }
        let carriesOn = carryingOn ?? (player.state != .idle)
        if station != nil { extendFromStation(carriesOn) } else if source != nil { extendFromSource(carriesOn) } else { autoplay(carryingOn: carriesOn) }
    }

    /// So that Now Playing has them without the server too.
    private func getCovers(for songs: [PlaybackItem]) {
        gettingCovers?.cancel()
        let paths = songs.compactMap(\.artworkPath).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(3)
        gettingCovers = Task {
            // What's about to be heard goes first.
            try? await Task.sleep(for: .seconds(5))
            for path in paths {
                for size in [ImageStore.Size.tiny, .large] where !Task.isCancelled { _ = await images.image(path, size: size) }
            }
        }
    }

    // MARK: When there are no more songs

    private func stopAsking() {
        extending?.cancel()
        extending = nil
        player.supply = nil
    }

    /// Play, after the music ended for want of songs.
    private func askForMore() {
        stopAsking()
        extendQueue(carryingOn: true)
        // Nothing to ask for, such as with Repeat on since.
        if extending == nil { player.resume() } else { player.supply = .asking }
    }

    /// Music that starts by itself would surprise somebody who left. Play still asks.
    private func leaveItToTheListener() {
        guard player.isWaitingForMore, player.supply == .asking else { return }
        stopAsking()
        player.supply = .gaveUp
    }

    /// So it's no longer true that the server can't be reached.
    func serverAnswered() {
        if player.supply == .gaveUp { player.supply = .reached }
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

    private func extendFromStation(_ carriesOn: Bool) {
        guard let station else { return }
        extending = Task {
            let songs = await keepAsking {
                let queued = player.queue.items.compactMap { song(for: $0)?.trackID }
                return try await load { try await $0.radio(station, excluding: queued) }
            }
            guard !Task.isCancelled else { return }
            extending = nil
            guard let songs else { return }
            player.append(items(songs), carryingOn: carriesOn)
            if songs.isEmpty {
                self.station = nil
                autoplay(carryingOn: carriesOn)
            }
        }
    }

    private func extendFromSource(_ carriesOn: Bool) {
        guard var source else { return }
        extending = Task {
            let songs = await keepAsking { try await fetch(&source) }
            guard !Task.isCancelled, let client else { return }
            extending = nil
            guard let songs else { return }
            // Once the list has ended, Autoplay takes over.
            self.source = songs.isEmpty ? nil : source
            player.append(songs.map { item($0, client) }, carryingOn: carriesOn)
            if songs.isEmpty { autoplay(carryingOn: carriesOn) }
        }
    }

    /// Asks for more songs until there's an answer, as the last one in the queue has
    /// no next that could ask again. After the music has ended, it goes on for as
    /// long as the player waits for a song, and only while the app is on screen.
    private func keepAsking(_ ask: () async throws -> [Song]) async -> [Song]? {
        var tries = 0, endedAt: ContinuousClock.Instant?
        while !Task.isCancelled {
            let delay: Double
            do {
                let songs = try await ask()
                guard !Task.isCancelled else { return nil }
                // Whoever left the app meanwhile doesn't expect music.
                player.supply = isAway && player.isWaitingForMore ? .gaveUp : nil
                return player.supply == nil ? songs : nil
            } catch let error as AurralError where error.isOutage || error.isHiccup {
                tries += 1
                // An answer that keeps being wrong isn't worth asking for as often.
                delay = error.isHiccup && tries > 4 ? 30 : [1, 2, 4, 8][min(tries, 4) - 1]
            } catch {
                if !Task.isCancelled { player.supply = nil }
                return nil
            }
            guard !Task.isCancelled else { return nil }
            player.supply = .asking
            let next = ContinuousClock.now + .seconds(delay)
            // Nobody needs more while it's paused.
            while ContinuousClock.now < next || player.state == .paused {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return nil }
                endedAt = player.isWaitingForMore ? endedAt ?? .now : nil
                if let endedAt, isAway || ContinuousClock.now - endedAt > player.patience {
                    player.supply = .gaveUp
                    return nil
                }
            }
        }
        return nil
    }

    /// Starts with the last chosen song, then keeps a couple ahead, as Aurral's
    /// other players do. If the last song ends before there's an answer, the music
    /// still goes on.
    private func autoplay(carryingOn: Bool? = nil) {
        guard needsAutoplay, extending == nil else { return }
        let carriesOn = carryingOn ?? (player.state != .idle)
        extending = Task {
            let songs = await keepAsking {
                // Turned off, or something was added to the queue meanwhile.
                guard needsAutoplay else { throw CancellationError() }
                let queue = player.queue.items.compactMap { song(for: $0) }
                let heard = player.queue.items.prefix(player.queue.index + 1).suffix(5).compactMap { song(for: $0) }.reversed()
                let seeds = heard.contains { !$0.isPreview } ? heard.filter { !$0.isPreview } : Array(heard)
                return try await load { try await $0.radio(RadioSeed(seeds), excluding: queue.compactMap(\.trackID)) }
            }
            guard !Task.isCancelled, let client else { return }
            extending = nil
            guard let songs, needsAutoplay else { return }
            player.append(songs.map { item($0, client, isAutoplay: true) }, carryingOn: carriesOn)
        }
    }

    private var needsAutoplay: Bool {
        let upNext = player.queue.upNext
        return isAutoplayOn && !isAuditioning && player.current != nil && player.queue.repeatMode == .off && upNext.count <= 2 && upNext.allSatisfy(\.isAutoplay)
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
