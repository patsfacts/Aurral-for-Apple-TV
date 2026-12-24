import Foundation
import Testing
@testable import AurralKit

struct DiscoverTests {
    private let client = AurralClient(server: ServerAddress("nas.local:3001")!, token: "a+b")

    @Test func previewsKeepTheirFieldsAndGainTheToken() throws {
        let path = try #require(AurralClient.previewPath(title: "Q & A + more?", artist: "Sigur Rós", album: " ", mbid: "not-an-id", duration: 61.5))
        let parts = try #require(URLComponents(url: client.playerURL(path, format: nil), resolvingAgainstBaseURL: false))
        #expect(parts.path == "/api/previews" && parts.percentEncodedQuery?.contains("+") == false)
        let fields = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value) })
        #expect(fields == ["artistName": "Sigur Rós", "trackName": "Q & A + more?", "durationMs": "61500", "token": "a+b"])
        #expect(client.file(path, format: nil).request.url?.query()?.contains("token") == false)
        #expect(AurralClient.previewPath(title: "A", artist: " ", album: nil, mbid: nil, duration: nil) == nil)
    }

    @Test func knowsWhatIsNotOutYet() throws {
        let now = try Date("2026-12-24", strategy: .iso8601.year().month().day())
        func album(_ date: String?) -> CatalogAlbum { CatalogAlbum(id: "x", title: "T", artist: "A", releaseDate: date) }
        #expect(album("2027-01-05").isUpcoming(at: now))
        #expect(album("2027-01-05").release?.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))) == "Jan 5")
        #expect(!album("2026-12-01").isUpcoming(at: now) && !album("2027").isUpcoming(at: now) && !album(nil).isUpcoming(at: now))
    }

    @Test func leavesOutWhatIsAlreadyThere() throws {
        let json = #"{"rules":null,"monitoring":{"releases":[{"id":"a","title":"One","type":null,"releaseDate":null,"existing":true},{"id":"b","title":"Two","type":"EP","releaseDate":"2001","existing":false}],"topTracks":[{"title":"x"}]}}"#
        let plan = try JSONDecoder().decode(PlanWire.self, from: Data(json.utf8)).plan(for: CatalogArtist(id: "m", name: "N"))
        #expect(plan.releases.map(\.title) == ["Two"] && plan.songCount == 1 && !plan.includesNewReleases)
    }

    @Test func fallsBackToAClip() throws {
        let song = Song(id: "1", title: "Q & A", artist: "Sigur Rós", album: "", duration: 200, format: nil,
                        streamPath: AurralClient.previewPath(title: "Q & A", artist: "Sigur Rós", album: nil, mbid: nil, duration: 200), artworkPath: nil)
        #expect(song.isPreview)
        let url = try #require(client.clip(of: song)?.url)
        let fields = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value) })
        #expect(url.path() == "/api/deezer/preview" && fields == ["artist": "Sigur Rós", "track": "Q & A", "durationMs": "200000", "token": "a+b"])
        let owned = Song(id: "1", title: "A", artist: "B", album: "", duration: 1, format: nil, streamPath: "/library/stream/1/1", artworkPath: nil)
        #expect(!owned.isPreview && client.clip(of: owned) == nil)
    }

    @Test func explainsReviews() {
        let long = ActivityItemWire.review("blocked-duration-mismatch:actualDurationMs=346000,expectedDurationMs=329000")
        #expect(long.text == "This version is 17 seconds longer than expected." && long.expected == 329 && long.actual == 346)
        #expect(ActivityItemWire.review("blocked-artist-mismatch").text == "The artist name is different.")
        #expect(ActivityItemWire.review("downloaded file is a live recording").text == "This version is a live recording")
        #expect(ActivityItemWire.review(nil).text == nil)
    }
}
