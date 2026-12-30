import Foundation
import Testing
@testable import AurralKit

/// Runs against Tools/mock_server.py when MOCK_SERVER is set.
private let mock = ProcessInfo.processInfo.environment["MOCK_SERVER"].flatMap(ServerAddress.init)

@Suite(.enabled(if: mock != nil), .serialized) struct LiveTests {
    private func signedIn() async throws -> AurralClient {
        let client = AurralClient(server: mock!)
        _ = try await client.connect()
        let session = try await client.signIn(username: "demo", password: "demo")
        return AurralClient(server: session.server, token: session.token)
    }

    @Test func signsInAndPagesThroughEveryAlbum() async throws {
        let client = try await signedIn()
        var albums: [Album] = [], page = 1
        while true {
            let result = try await client.albums(sort: .name, page: page)
            albums += result.items
            guard result.hasMore else { break }
            page += 1
        }
        #expect(albums.count == 144 && Set(albums.map(\.id)).count == 144)
    }

    @Test func leavesThingsOutOfTheTasteProfile() async throws {
        let client = try await signedIn(), key = ListOrigin(type: "flow", id: "test").tasteKey
        try await client.setTasteExclusion(key, true)
        #expect(try await client.tasteExclusions().contains(key))
        try await client.setTasteExclusion(key, false)
        #expect(try await !client.tasteExclusions().contains(key))
    }

    @Test func sortsTheLibraryIntoDecades() async throws {
        let client = try await signedIn(), decades = try await client.decades()
        #expect(decades.map(\.year) == [2020, 2010, 2000, 1990, 1980, 1970])
        #expect(decades.map(\.albums.count).reduce(0, +) == 144)
        #expect(decades.allSatisfy { decade in decade.albums.allSatisfy { $0.year?.hasPrefix("\(decade.year / 10)") == true } })
        let mix = try await client.mix(of: decades[3].albums)
        #expect(mix.count == 16 && mix.allSatisfy(\.isPlayable))
    }

    @Test func readsListening() async throws {
        let client = try await signedIn(), month = try await client.listening(by: "demo", over: .month), all = try await client.listening(by: "demo", over: .all)
        #expect(month.plays > 0 && all.plays > month.plays && month.week.count == 168 && month.busiest != nil)
        #expect(month.discoveries == 0.18 && all.discoveries == nil)
        #expect(month.tracks.count == 8 && month.tracks.compactMap(\.song).count == 7)
        #expect(month.decades.first?.name == "1970s" && month.genres.first?.name == "indie rock")
    }

    @Test func readsTracksIncludingMissingOnes() async throws {
        let tracks = try await signedIn().tracks(albumID: "4")
        #expect(tracks.map(\.isPlayable) == [true, false, true])
        #expect(tracks.map(\.number) == [1, 2, 3])
        #expect(try await signedIn().genres(albumID: "4") == ["Rock"])
    }

    @Test func readsLyricsOfEveryKind() async throws {
        let client = try await signedIn()
        func lyrics(_ track: String) async throws -> Lyrics? {
            try await client.lyrics(for: Song(id: track, title: "T & U+", artist: "A", album: "", duration: 60, format: nil,
                                             streamPath: nil, artworkPath: nil, trackID: track, albumID: "1"))
        }
        #expect(try await lyrics("1-2")?.isTimed == true)
        #expect(try await lyrics("2-0")?.isTimed == false)
        #expect(try await lyrics("4-0") == nil)
        await #expect(throws: AurralError.server(status: 500, message: "Lyrics broke")) { try await lyrics("3-1") }
    }

    @Test func listsTheWholeLibrary() async throws {
        let client = try await signedIn()
        let artists = try await client.artists(sort: .name)
        #expect(artists.items.count == 34 && artists.items.first?.name == "Band 01")
        let artist = try #require(artists.items.first { $0.name == "The Test Tones" })
        #expect(try await client.albums(sort: .released, artistID: artist.id).items.map(\.title) == ["Seamless", "High Resolution"])
        let everything = try await client.songs(SongQuery(sort: .name))
        #expect(everything.songs.count == 100 && everything.hasMore)
        #expect(everything.songs.prefix(2).map(\.title) == ["99 Luftballons", "Amber Song 101"])
        let rest = try await client.songs(SongQuery(sort: .name), offset: 100)
        #expect(Set((everything.songs + rest.songs).map(\.id)).count == 163 && !rest.hasMore)
        let shuffled = try await client.songs(SongQuery(sort: .name), shuffled: true, excluding: everything.songs.compactMap(\.trackID))
        #expect(shuffled.songs.count == 63)
        #expect(try await client.songs(SongQuery(sort: .name, isReversed: true), limit: 1).songs.first?.title.hasPrefix("Zephyr") == true)
    }

    @Test func savesAndOffersTheQueue() async throws {
        let client = try await signedIn()
        let songs = try await client.tracks(albumID: "1").map { $0.song(on: Album(id: "1", title: "Seamless", artist: "A", releaseDate: nil, coverPath: nil)) }
        let preview = Song(id: "p", title: "P", artist: "A", album: "", duration: nil, format: nil, streamPath: "/previews?trackName=P", artworkPath: nil)
        try await client.save(queue: [preview] + songs, index: 2, position: 7.5, writerID: "Test 0a1b2c3d")
        let saved = try #require(try await client.savedQueue())
        #expect(saved.song?.streamPath == songs[1].streamPath && saved.position == 7.5 && saved.deviceName == "Test" && saved.songs.count == 3)
    }

    @Test func addsToPlaylists() async throws {
        let client = try await signedIn()
        try await client.reset()
        let song = try #require(try await client.songs(SongQuery(sort: .name), limit: 1).songs.first)
        let playlist = try #require(try await client.playlists().first { !$0.isFlow })
        let before = try await client.songs(in: playlist).count
        try await client.add([song], to: playlist)
        let after = try await client.songs(in: playlist)
        #expect(after.count == before + 1 && after.last?.title == song.title)
        try await client.createPlaylist(named: "From the couch", with: [song])
        #expect(try await client.playlists().contains { $0.name == "From the couch" && $0.songCount == 1 })
        try await client.reset()
    }

    @Test func editsPlaylists() async throws {
        let client = try await signedIn()
        try await client.reset()
        let playlist = try #require(try await client.playlists().first { $0.id == "mix" })
        #expect(playlist.ownerID == 1)
        let before = try await client.songs(in: playlist)
        // The one still downloading can go too.
        try await client.remove(before[2], from: playlist)
        try await client.remove(before[0], from: playlist)
        var after = try await client.songs(in: playlist)
        #expect(after.map(\.title) == [before[1], before[3], before[4], before[5]].map(\.title))
        after.swapAt(0, 3)
        try await client.reorder(playlist, to: after)
        // Each is still known by the same id, or a menu that's open while the list loads again would act on nothing.
        #expect(try await client.songs(in: playlist).map(\.id) == after.map(\.id))
        // Queued before it was taken off, so its playlist address no longer works.
        let copy = try #require(client.libraryCopy(of: before[0]))
        let gone = try await URLSession.shared.data(for: client.file(#require(before[0].streamPath), format: before[0].format).request).1 as? HTTPURLResponse
        let found = try await URLSession.shared.data(for: copy.request).1 as? HTTPURLResponse
        #expect(gone?.statusCode == 404 && found?.statusCode == 200)
        try await client.rename(playlist, to: "Long drive")
        #expect(try await client.playlists().contains { $0.id == "mix" && $0.name == "Long drive" })
        try await client.delete(playlist)
        #expect(try await !client.playlists().contains { $0.id == "mix" })
        await #expect(throws: AurralError.server(status: 404, message: "Playlist not found")) { try await client.rename(playlist, to: "Gone") }
        try await client.reset()
    }

    @Test func readsWrapped() async throws {
        let recap = try #require(try await signedIn().wrapped()?.summary)
        #expect(recap.topSongs.count == 5 && recap.covers(4).count == 4 && recap.soundtrack(for: "song") == recap.topSongs.first)
        #expect(recap.songs.first?.streamPath == "/library/stream/1/1-0")
    }

    @Test func findsWhereALetterStarts() async throws {
        let client = try await signedIn()
        let songs = try await client.songs(SongQuery(sort: .name)).songs
        #expect(try await client.firstSong(from: "A")?.index == 1)
        let first = try #require(songs.firstIndex { $0.title.hasPrefix("H") })
        #expect(try await client.firstSong(from: "H") == LetterPlace(index: first, letter: "H"))
    }

    @Test func findsLettersAmongAlbumsAndArtists() async throws {
        let client = try await signedIn()
        func all<Item>(_ fetch: (Int) async throws -> Page<Item>) async throws -> [Item] {
            var items: [Item] = [], page = 1
            while true {
                let next = try await fetch(page)
                items += next.items
                guard next.hasMore else { return items }
                page += 1
            }
        }
        let byName = try await all { try await client.albums(sort: .name, page: $0, pageSize: 100) }.map(\.title)
        let byArtist = try await all { try await client.albums(sort: .artist, page: $0, pageSize: 100) }.map(\.artist)
        let artists = try await all { try await client.artists(sort: .name, page: $0, pageSize: 100) }.map(\.name)
        func place(of letter: String, in names: [String]) -> LetterPlace? {
            let next = names.firstIndex { $0.lowercased() >= letter.lowercased() } ?? names.firstIndex { $0.first == names.last?.first }
            return next.map { LetterPlace(index: $0, letter: names[$0].first!) }
        }
        // Some of these have nothing, and Z is past the end.
        for letter in ["A", "F", "G", "M", "T", "Z"] {
            let character = Character(letter)
            #expect(try await client.firstAlbum(from: character, sort: .name) == place(of: letter, in: byName))
            #expect(try await client.firstAlbum(from: character, sort: .artist) == place(of: letter, in: byArtist))
            #expect(try await client.firstArtist(from: character) == place(of: letter, in: artists))
        }
    }

    @Test func filtersAndReversesTheLibrary() async throws {
        let client = try await signedIn()
        let missing = try await client.albums(sort: .name, status: .missing).items
        #expect(missing.map(\.title) == ["Missing Pieces"])
        #expect(try await client.artists(sort: .name, status: .missing).items.map(\.name) == ["Lost Files"])
        let all = try await client.albums(sort: .name, pageSize: 1).total
        let monitored = try await client.albums(sort: .name, pageSize: 1, status: .monitored).total, not = try await client.albums(sort: .name, pageSize: 1, status: .unmonitored).total
        #expect(monitored > 0 && not > 0 && monitored + not == all)
        #expect(try await client.firstAlbum(from: "A", sort: .name, status: .missing) == LetterPlace(index: 0, letter: "M"))
        #expect(try await client.firstAlbum(from: "Z", sort: .name, status: .missing) == LetterPlace(index: 0, letter: "M"))
        let first = try await client.albums(sort: .name, pageSize: 1).items, last = try await client.albums(sort: .name, page: all, pageSize: 1).items
        #expect(try await client.albums(sort: .name, pageSize: 1, isReversed: true).items == last && first != last)
    }

    @Test func readsPlaylistsAndTheirSongs() async throws {
        let client = try await signedIn()
        try await client.reset()
        let playlists = try await client.playlists()
        #expect(playlists.map(\.name) == ["Road trip", "Focus", "Weekly discovery", "Fresh finds"])
        #expect(playlists.map(\.isFlow) == [false, false, true, true] && playlists[2].songCount == 3)
        let songs = try await client.songs(in: playlists[0])
        #expect(songs.map(\.isPlayable) == [true, true, false, true, true, true])
        #expect(songs[0].trackID == "1-0" && songs[0].recordsHistory)
        #expect(try await client.songs(in: playlists[2]).allSatisfy { !$0.recordsHistory })
    }

    /// Picked by a Flow but never downloaded: a preview until it's asked for, then nothing until it arrives.
    @Test func previewsAndDownloadsWhatAFlowIsMissing() async throws {
        let client = try await signedIn()
        try await client.reset()
        let flow = try #require(try await client.playlists().first { $0.id == "finds" })
        let songs = try await client.songs(in: flow)
        #expect(songs.map(\.missing) == [nil, nil, .saved, nil, .saved] && songs.map(\.isPreview) == [false, false, true, false, true])
        #expect(songs[2].isPlayable && songs[2].format == nil && client.clip(of: songs[2]) != nil && client.libraryCopy(of: songs[2]) == nil)
        // Another device has to know that it's a preview too.
        #expect(ConnectTrack(songs[2], entryID: "1")?.song.isPreview == true && ConnectTrack(songs[0], entryID: "2")?.song.isPreview == false)
        try await client.downloadMissing(in: flow)
        for _ in 0..<40 where try await client.songs(in: flow)[2].missing == .saved { try await Task.sleep(for: .milliseconds(100)) }
        let after = try await client.songs(in: flow)
        #expect(after[2].missing == .downloading || after[2].missing == .queued)
        #expect(!after[2].isPlayable && after[4].missing == .queued)
        #expect(try await client.downloads().contains { $0.playlistID == "finds" })
        try await client.reset()
        _ = try await URLSession.shared.data(from: URL(string: "\(mock!.url)/api/mock/source?is=none")!)
        await #expect(throws: AurralError.server(status: 409, message: "Set up a download source in Settings first.")) { try await client.downloadMissing(in: flow) }
        try await client.reset()
    }

    @Test func findsAnArtistByTheirID() async throws {
        let client = try await signedIn(), artist = try #require(try await client.artist(id: "2"))
        #expect(artist.id == "2" && artist.mbid != nil && artist.imagePath != nil && artist.favoriteID != nil)
    }

    @Test func searchesEverything() async throws {
        let client = try await signedIn()
        let results = try await client.search("r")
        #expect(!results.artists.isEmpty && !results.albums.isEmpty && !results.songs.isEmpty && results.playlists.first?.name == "Road trip")
        #expect(try await client.search("qqqq").isEmpty)
    }

    @Test func starsAndReportsPlays() async throws {
        let client = try await signedIn()
        let song = try #require(try await client.songs(SongQuery(sort: .name), limit: 1).songs.first)
        let trackID = try #require(song.trackID)
        let before = try #require(try await client.songFavorites([trackID])[trackID])
        #expect(!before.isFavorite)
        try await client.setFavorite(before.id, true)
        #expect(try await client.songs(SongQuery(sort: .newest, favoritesOnly: true)).songs.contains { $0.id == song.id })
        try await client.setFavorite(before.id, false)
        try await client.report(PlayReport(song, playedAt: nil))
        try await client.report(PlayReport(song, playedAt: .now))
        #expect(try await client.home().played.first?.id == song.albumID)
        #expect(try await client.home().newest.first?.title == "Seamless")
    }

    @Test func browsesDiscover() async throws {
        let client = try await signedIn()
        let home = try await client.recommendations()
        // One without an id has no page to open.
        #expect(home.artists.count == 7 && home.artists[0].name == "Paper Lanterns" && home.artists[0].genre == "Dream pop" && home.progress == nil)
        #expect(home.releases.map(\.title) == ["Signal Fires", "Kitchen Songs", "Next Year's Record"])
        let mine = try await client.madeForYou()
        #expect(mine.mixes.count == 3 && mine.discoveries.map(\.name) == ["New to You"])
        let explore = try #require(try await client.explore())
        #expect(explore.suggested.count == 2 && explore.genres.count == 4 && explore.sections.map(\.name) == ["Essentials"])
        #expect(try await client.explore(explore.moods[1])?.name == "Late night")
        let charts = try await client.charts()
        #expect(charts.songs?.name == "Top Worldwide" && charts.albums.map(\.title) == ["Coin Slot"] && charts.artists.count == 2)
        let songs = try await client.open(explore.suggested[0]).songs
        #expect(songs.map { $0.trackID != nil } == [false, true, false] && songs.allSatisfy(\.isPlayable))
        // An id with a slash in it.
        #expect(try await client.open(mine.mixes[2]).songs.count == 2)
        let found = try await client.searchCatalog("lan")
        #expect(found.artists.map(\.name) == ["Paper Lanterns"])
    }

    @Test func addsAnAlbumAndCancelsIt() async throws {
        let client = try await signedIn()
        try await client.reset()
        #expect(try await client.abilities().followsArtists)
        let artist = try await client.recommendations().artists[0]
        let page = try await client.page(for: artist)
        #expect(page.releases.first?.title == "Next Year's Record" && page.topSongs.count == 5 && page.similar.count == 4)
        let album = try #require(page.releases.first { $0.title == "Slow Weather" })
        #expect(try await client.status(of: album) == .absent)
        #expect(try await client.tracks(on: album, status: .absent).allSatisfy { !$0.isOwned && $0.song.isPlayable })
        try await client.request(album)
        let queued = try await client.status(of: album)
        #expect(queued.state == .queued && queued.canCancel && queued.total == 6)
        try await client.cancelDownloads(albumID: try #require(queued.libraryID))
        #expect(try await client.status(of: album).state == .cancelled)
        // The chart doesn't say who made it, so that's looked up first.
        try await client.request(try await client.charts().albums[0])
        try await client.reset()
    }

    @Test func recognizesAlbumsAlreadyOwned() async throws {
        let client = try await signedIn()
        let owned = try #require(try await client.albums(sort: .newest).items.first)
        let album = CatalogAlbum(id: try #require(owned.mbid), title: owned.title, artist: owned.artist)
        let status = try await client.status(of: album)
        #expect(status.state == .complete && status.libraryID == owned.id)
        let tracks = try await client.tracks(on: album, status: status)
        #expect(tracks.count == 3 && tracks.allSatisfy(\.isOwned) && tracks[2].song.streamPath == "/library/stream/1/1-2")
    }

    @Test func followsAnArtistAndAddsAPlaylist() async throws {
        let client = try await signedIn()
        try await client.reset()
        let artist = try await client.recommendations().artists[0]
        let plan = try await client.plan(for: artist)
        #expect(plan.releases.count == 4 && plan.includesNewReleases)
        #expect(try await client.status(of: artist) == ArtistStatus(isInLibrary: false, isFollowed: false))
        #expect(try await client.follow(artist).releases.count == 4)
        #expect(try await client.status(of: artist) == ArtistStatus(isInLibrary: true, isFollowed: true))
        try await client.unfollow(artist)
        #expect(try await client.status(of: artist) == ArtistStatus(isInLibrary: true, isFollowed: false))
        let playlist = try await client.madeForYou().discoveries[0]
        #expect(try await client.open(playlist).libraryID == nil)
        let saved = try await client.add(playlist)
        #expect(try await client.open(playlist).libraryID == saved.libraryID)
        try await client.reset()
    }

    @Test func followsAndControlsDownloads() async throws {
        let client = try await signedIn()
        try await client.reset()
        #expect(try await client.activity().queue.isEmpty)
        let album = try #require(try await client.searchCatalog("Hedgerow").albums.first)
        try await client.request(album)
        let activity = try await client.activity()
        let group = try #require(activity.queue.first)
        #expect(group.title == "Hedgerow" && group.progress == "0 of 6" && group.albumMBID == album.id && activity.cancelable == 6 && !activity.isPaused)
        #expect(try await client.activityCounts() == ActivityCounts(queue: 6, review: 0))
        let tracks = try await client.tracks(in: group)
        #expect(tracks.count == 6 && tracks.allSatisfy(\.canCancel) && tracks[0].result == "Queued" && tracks[0].cause == "Requested by demo")
        try await client.setPaused(true)
        #expect(try await client.activity().isPaused)
        try await client.setPaused(false)
        try await client.cancelAllDownloads()
        let after = try await client.activity()
        #expect(after.queue.isEmpty && after.retryable == 6 && after.history.count == 6 && after.history[0].canRetry && after.history[0].date != nil)
        try await client.retryCancelledDownloads()
        #expect(try await client.activityCounts().queue == 6)
        try await client.reset()
    }

    @Test func readsReleasesAndFavoritePlaylists() async throws {
        let client = try await signedIn()
        let first = try await client.releases(upcoming: false, pageSize: 3), second = try await client.releases(upcoming: false, page: 2, pageSize: 3)
        let later = try await client.releases(upcoming: true)
        #expect(first.items.count == 3 && first.hasMore && Set(first.items.map(\.id)).isDisjoint(with: second.items.map(\.id)))
        #expect(first.items.allSatisfy { !$0.isUpcoming() } && !later.items.isEmpty && later.items.allSatisfy { $0.isUpcoming() })
        let playlists = try await client.favoritePlaylists()
        #expect(playlists.count == 1 && playlists[0].songCount == 40)
        #expect(try await client.abilities().usesFlows)
    }

    @Test func picksSongsToKeepGoing() async throws {
        let client = try await signedIn()
        let songs = try await client.songs(SongQuery(sort: .name), limit: 5).songs
        let more = try await client.radio(RadioSeed(songs), excluding: songs.compactMap(\.trackID))
        #expect(more.count == 8 && Set(more.map(\.id)).isDisjoint(with: songs.map(\.id)) && more.allSatisfy(\.isPlayable))
    }

    @Test func explainsWhatWentWrong() async throws {
        let client = AurralClient(server: mock!)
        await #expect(throws: AurralError.wrongCredentials) { try await client.signIn(username: "demo", password: "nope") }
        await #expect(throws: AurralError.sessionExpired) { try await client.tracks(albumID: "1") }
        await #expect(throws: AurralError.unreachable) { try await AurralClient(server: ServerAddress("localhost:1")!).connect() }
    }

    /// `FindTests` has the rest, without a real connection.
    @Test func keepsThePasswordFromAnotherHost() async throws {
        struct Door: Decodable { let port: Int }
        func open(_ mode: String) async throws -> String {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "\(mock!.url)/api/mock/door?token=demo-session&mode=\(mode)")!)
            return "http://127.0.0.1:\(try JSONDecoder().decode(Door.self, from: data).port)"
        }
        let moved = try await open("moved")
        await #expect(throws: AurralError.leadsElsewhere("localhost:\(mock!.url.port!)")) { try await AurralClient.find(moved) }
        // This password is right, so following the redirect would sign in.
        let (client, about) = try await AurralClient.find(open("moved-sign-in"))
        await #expect(throws: AurralError.server(status: 308, message: nil)) { try await client.signIn(username: "demo", password: "demo", to: about) }
    }

    @Test(arguments: [("", AurralError.wrongCredentials), ("googleLoginEnabled=1", .wrongCredentialsOrNone), ("hubSignInEnabled=1", .wrongCredentialsOrNone),
                      ("oidcEnabled=1", .wrongCredentialsOrNone), ("oidcEnabled=1&oidcOnly=1", .passwordsAreOff)])
    func saysHowElsePeopleSignIn(server: String, expected: AurralError) async throws {
        func pretend(_ how: String) async throws { _ = try await URLSession.shared.data(from: URL(string: "\(mock!.url)/api/mock/sign-in?\(how)")!) }
        try await pretend(server)
        let client = AurralClient(server: mock!), about = try await client.connect()
        await #expect(throws: expected) { try await client.signIn(username: "demo", password: "nope", to: about) }
        try await pretend("")
    }
}

private extension AurralClient {
    /// Forgets everything added to the mock server.
    func reset() async throws { try await post("/mock/reset", [String: String]()) }
}
