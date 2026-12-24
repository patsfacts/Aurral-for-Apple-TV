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
            try await client.lyrics(streamPath: "/library/stream/1/\(track)", title: "T & U+", artist: "A", album: "", duration: 60)
        }
        #expect(try await lyrics("1-2")?.isTimed == true)
        #expect(try await lyrics("2-0")?.isTimed == false)
        #expect(try await lyrics("4-0") == nil)
        await #expect(throws: AurralError.server(status: 500, message: "Lyrics broke")) { try await lyrics("3-1") }
    }

    @Test func explainsWhatWentWrong() async throws {
        let client = AurralClient(server: mock!)
        await #expect(throws: AurralError.wrongCredentials) { try await client.signIn(username: "demo", password: "nope") }
        await #expect(throws: AurralError.sessionExpired) { try await client.tracks(albumID: "1") }
        await #expect(throws: AurralError.unreachable) { try await AurralClient(server: ServerAddress("localhost:1")!).connect() }
    }
}
