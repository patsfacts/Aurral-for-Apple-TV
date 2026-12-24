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
    ])
    func normalizes(input: String, expected: String) {
        #expect(ServerAddress(input)?.url.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "ftp://example.com", "http://"])
    func rejects(input: String) {
        #expect(ServerAddress(input) == nil)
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
        #expect(client.imageRequest("https://elsewhere.example/a.jpg") == nil)
    }

    @Test func undecodableFilesAreFetchedAsFLAC() {
        let file = client.file("/library/stream/1/2", format: "opus")
        #expect(file.request.url?.query == "format=flac" && file.fileExtension == "flac")
    }
}
