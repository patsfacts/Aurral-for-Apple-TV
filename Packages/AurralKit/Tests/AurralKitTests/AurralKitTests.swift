import Foundation
import Testing
@testable import AurralKit

@Suite struct ServerAddressTests {
    @Test(arguments: [
        ("192.168.0.10:3001", "http://192.168.0.10:3001"),
        ("  http://192.168.0.10:3001/ ", "http://192.168.0.10:3001"),
        ("nas.local:3001", "http://nas.local:3001"),
        ("music.example.com", "https://music.example.com"),
        ("HTTPS://music.example.com/aurral/?a=1#x", "https://music.example.com/aurral"),
        ("192.168.0.10:3001/api", "http://192.168.0.10:3001"),
        ("https://music.example.com/aurral/api/", "https://music.example.com/aurral"),
        ("https://music.example.com/myapi", "https://music.example.com/myapi"),
        ("https://music.example.com/api/aurral", "https://music.example.com/api/aurral"),
    ])
    func normalizes(input: String, expected: String) {
        #expect(ServerAddress(input)?.url.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "ftp://example.com", "http://"])
    func rejects(input: String) {
        #expect(ServerAddress(input) == nil)
    }

    @Test(arguments: [
        ("aurral.lan:3001", ["https://aurral.lan:3001", "http://aurral.lan:3001"]),
        ("NAS.home", ["https://NAS.home", "http://NAS.home"]),
        ("nas.home.arpa/aurral", ["https://nas.home.arpa/aurral", "http://nas.home.arpa/aurral"]),
        ("nas.internal", ["https://nas.internal", "http://nas.internal"]),
        (" nas.tail1234.ts.net:3001/api ", ["https://nas.tail1234.ts.net:3001", "http://nas.tail1234.ts.net:3001"]),
        ("http://aurral.lan", ["http://aurral.lan"]), ("https://aurral.lan", ["https://aurral.lan"]),
        ("192.168.0.10:3001", ["http://192.168.0.10:3001"]), ("nas.local", ["http://nas.local"]), ("nas:3001", ["http://nas:3001"]),
        ("music.example.com", ["https://music.example.com"]), ("nas.lan.example.com", ["https://nas.lan.example.com"]),
        ("example.com/nas.lan", ["https://example.com/nas.lan"]), ("", []),
    ])
    func triesBothOnlyForHomeNames(input: String, expected: [String]) {
        #expect(ServerAddress.candidates(input).map(\.url.absoluteString) == expected)
    }

    @Test func neverResolvesAnotherHost() throws {
        let server = try #require(ServerAddress("nas.local:3001"))
        #expect(server.resolve("/api/x?v=1")?.absoluteString == "http://nas.local:3001/api/x?v=1")
        #expect(server.resolve("//evil.example/x") == nil)
        #expect(server.resolve("https://evil.example/x") == nil)
    }
}

@Suite struct WireTests {
    @Test func readsTheTrackFileForTheRequestedAlbum() throws {
        let json = """
        {"id": 7, "title": "Song", "artistName": "A",
         "albums": [{"albumId": 1, "trackNumber": 9}, {"albumId": "2", "discNumber": 2, "trackNumber": 3}],
         "files": [{"albumId": 1, "available": true, "format": "mp3"},
                   {"albumId": 2, "available": true, "format": "FLAC", "durationMs": 61500, "quality": {"sampleRate": "96000"}}]}
        """
        let track = try JSONDecoder().decode(TrackWire.self, from: Data(json.utf8)).track(on: "2")
        #expect(track.number == 3 && track.disc == 2)
        #expect(track.format == "flac" && track.sampleRate == 96000 && track.duration == 61.5)
        #expect(track.streamPath == "/library/stream/2/7")
    }

    @Test func aTrackWithoutAFileIsNotPlayable() throws {
        let json = #"{"id": "7", "albums": [{"albumId": 1}], "files": [{"albumId": 1, "available": false}]}"#
        #expect(try !JSONDecoder().decode(TrackWire.self, from: Data(json.utf8)).track(on: "1").isPlayable)
    }
}

@Suite struct VersionTests {
    @Test(arguments: [("3.4.1", "3.4.1"), ("v3.3.0", "3.3.0"), ("2.13.0", "2.13.0"), ("3.5.0", nil), ("3.5.3-nightly.20261228.1764", nil), ("3.10.0", nil), ("10.0.0", nil), ("unknown", nil), (nil, nil)])
    func tellsWhichServersAreTooOld(version: String?, expected: String?) throws {
        let json = #"{"status": "ok", "appVersion": \#(version.map { "\"\($0)\"" } ?? "null")}"#
        #expect(try JSONDecoder().decode(Bootstrap.self, from: Data(json.utf8)).oldVersion == expected)
    }
}

@Suite struct PreviewTests {
    private func list(_ kinds: String) -> [Song] {
        kinds.enumerated().map { Song(id: "\($0)", title: "\($0)", artist: "A", album: "", duration: nil, format: nil, streamPath: $1 == "p" ? "/previews?x=\($0)" : $1 == "o" ? "/library/stream/1/\($0)" : nil, artworkPath: nil) }
    }

    /// o is owned, p a preview and x can't be played. `start` is what was picked, if anything.
    @Test(arguments: [("opopo", nil, "024", 0), ("popo", nil, "13", 0), ("opopo", 1, "0124", 1), ("opopo", 2, "024", 1), ("oppo", 2, "023", 1), ("oopp", 3, "013", 2), ("ppp", nil, "012", 0), ("ppp", 1, "012", 1), ("xpx", nil, "012", 0), ("oxp", nil, "01", 0)])
    func skipsPreviewsAmongWholeSongs(kinds: String, start: Int?, kept: String, first: Int) {
        let result = list(kinds).skippingPreviews(from: start)
        #expect(result.list.map(\.id).joined() == kept && result.start == first)
    }
}

@Suite struct LibraryTests {
    @Test func favoriteIDsMatchTheServers() {
        #expect(favoriteID("album", "name:björk|homogenic (live)") == "album:name:bj%C3%B6rk%7Chomogenic%20(live)")
        #expect(favoriteID("album", nil) == nil && favoriteID("album", "") == nil)
    }

    @Test(arguments: [("apple", "B", true), ("Banana", "b", false), ("99 Red", "A", true), ("Éclair", "Z", false), ("", "A", true)])
    func ordersTitlesAsTheServerDoes(title: String, letter: Character, before: Bool) {
        #expect(AurralClient.comes(title, before: letter) == before)
    }

    @Test func aPlayReportSaysWhenItHappened() throws {
        let song = Song(id: "0-job", title: "T", artist: "A", album: "", duration: 12.5, format: nil, streamPath: "/x", artworkPath: nil, trackID: "7", albumID: "3")
        let play = PlayReport(song, playedAt: Date(timeIntervalSince1970: 100))
        #expect(play.trackId == "7" && play.albumId == "3" && play.playedAt == 100_000 && play.durationMs == 12500 && play.album == nil && play.streamPath == nil)
        #expect(PlayReport(song, playedAt: nil).streamPath == "/x")
    }
}

@Suite struct URLTests {
    let client = AurralClient(server: ServerAddress("nas.local:3001")!, token: "a+b&c")

    @Test func playerURLEscapesTheTokenAndRewrapsFLAC() {
        #expect(client.playerURL("/library/stream/1/2", format: "flac").absoluteString
            == "http://nas.local:3001/api/library/stream/1/2?format=mp4&token=a%2Bb%26c")
        #expect(!client.playerURL("/library/stream/1/2", format: "mp3").absoluteString.contains("format"))
    }

    @Test func requestsCarryTheTokenInAHeaderOnly() {
        let request = client.file("/library/stream/1/2", format: "flac").request
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer a+b&c")
        #expect(request.url?.query == nil)
        // Pictures from the web are fetched without the session.
        let elsewhere = client.imageRequest("https://elsewhere.example/a.jpg")
        #expect(elsewhere?.url?.host() == "elsewhere.example" && elsewhere?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(client.imageRequest("//elsewhere.example/a.jpg") == nil && client.imageRequest("http://elsewhere.example/a.jpg") == nil)
    }

    @Test func undecodableFilesAreFetchedAsFLAC() {
        let file = client.file("/library/stream/1/2", format: "opus")
        #expect(file.request.url?.query == "format=flac" && file.fileExtension == "flac")
    }
}
