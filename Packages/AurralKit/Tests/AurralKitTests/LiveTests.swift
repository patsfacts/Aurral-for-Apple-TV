import Foundation
import Testing
@testable import AurralKit

/// Runs against Tools/mock_server.py when MOCK_SERVER is set.
private let mock = ProcessInfo.processInfo.environment["MOCK_SERVER"].flatMap(ServerAddress.init)

@Suite(.enabled(if: mock != nil)) struct LiveTests {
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
        #expect(albums.count == 143 && Set(albums.map(\.id)).count == 143)
    }

    @Test func readsTracksIncludingMissingOnes() async throws {
        let tracks = try await signedIn().tracks(albumID: "4")
        #expect(tracks.map(\.isPlayable) == [true, false, true])
        #expect(tracks.map(\.number) == [1, 2, 3])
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
        #expect(artists.items.count == 33 && artists.items.first?.name == "Band 01")
        let artist = try #require(artists.items.first { $0.name == "The Test Tones" })
        #expect(try await client.albums(sort: .released, artistID: artist.id).items.map(\.title) == ["Seamless", "High Resolution"])
        let everything = try await client.songs(SongQuery(sort: .name))
        #expect(everything.songs.count == 100 && everything.hasMore)
        #expect(everything.songs.first?.title == "Amber Song 101")
        let rest = try await client.songs(SongQuery(sort: .name), offset: 100)
        #expect(Set((everything.songs + rest.songs).map(\.id)).count == 150 && !rest.hasMore)
        let shuffled = try await client.songs(SongQuery(sort: .name), shuffled: true, excluding: everything.songs.compactMap(\.trackID))
        #expect(shuffled.songs.count == 50)
        #expect(try await client.songs(SongQuery(sort: .name, isReversed: true), limit: 1).songs.first?.title.hasPrefix("Zephyr") == true)
    }

    @Test func findsWhereALetterStarts() async throws {
        let client = try await signedIn()
        let songs = try await client.songs(SongQuery(sort: .name)).songs
        #expect(try await client.firstSong(from: "A") == 0)
        #expect(try await client.firstSong(from: "H") == songs.firstIndex { $0.title.hasPrefix("H") })
    }

    @Test func readsPlaylistsAndTheirSongs() async throws {
        let client = try await signedIn()
        let playlists = try await client.playlists()
        #expect(playlists.map(\.name) == ["Road trip", "Focus", "Weekly discovery"])
        #expect(playlists.map(\.isFlow) == [false, false, true] && playlists[2].songCount == 3)
        let songs = try await client.songs(in: playlists[0])
        #expect(songs.map(\.isPlayable) == [true, true, false, true, true, true])
        #expect(songs[0].trackID == "1-0" && songs[0].recordsHistory)
        #expect(try await client.songs(in: playlists[2]).allSatisfy { !$0.recordsHistory })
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

    @Test func explainsWhatWentWrong() async throws {
        let client = AurralClient(server: mock!)
        await #expect(throws: AurralError.wrongCredentials) { try await client.signIn(username: "demo", password: "nope") }
        await #expect(throws: AurralError.sessionExpired) { try await client.tracks(albumID: "1") }
        await #expect(throws: AurralError.unreachable) { try await AurralClient(server: ServerAddress("localhost:1")!).connect() }
    }
}
