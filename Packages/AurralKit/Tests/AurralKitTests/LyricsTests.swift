import Foundation
import Testing
@testable import AurralKit

@Suite struct LyricsTests {
    private func lyrics(_ lines: [(Double?, String)], synced: Bool = true) -> Lyrics? {
        Lyrics(LyricsWire.Content(synced: synced, lines: lines.map { .init(start: $0, value: $1) }))
    }

    @Test func followsTheSong() throws {
        let lyrics = try #require(lyrics([(1000, "one"), (3500, "two")]))
        #expect(lyrics.index(at: 0.9) == nil)
        #expect(lyrics.index(at: 1) == 0)
        #expect(lyrics.index(at: 3.4) == 0)
        #expect(lyrics.index(at: 500) == 1)
    }

    @Test func showsLongBreaksAndHidesShortOnes() throws {
        let lyrics = try #require(lyrics([(10_000, "a"), (12_000, ""), (14_000, "b"), (16_000, ""), (17_000, ""), (30_000, "c"), (40_000, "")]))
        #expect(lyrics.lines.map(\.text) == ["", "a", "b", "", "c"])
        #expect(lyrics.lines.map(\.isBreak) == [true, false, false, true, false])
        #expect(lyrics.lines[0].start == 0 && lyrics.lines[0].end == 10)
        #expect(lyrics.lines[3].start == 16 && lyrics.lines[3].end == 30)
        #expect(lyrics.lines.map(\.id) == Array(0..<5))
        #expect(lyrics.index(at: 13) == 1)
    }

    @Test func aBlankOpeningLineIsStillOneBreak() throws {
        let lyrics = try #require(lyrics([(0, ""), (2000, ""), (9000, "a")]))
        #expect(lyrics.lines.map(\.isBreak) == [true, false])
        #expect(lyrics.lines[0].end == 9)
    }

    @Test func linesAtTheSameMomentStayTogether() throws {
        let lyrics = try #require(lyrics([(1000, "hola"), (1000, "hello"), (2000, ""), (2000, "adiós")]))
        #expect(lyrics.lines.map(\.text) == ["hola", "adiós"])
        #expect(lyrics.lines[0].extras == ["hello"])
    }

    @Test func untimedLyricsKeepTheirVerses() throws {
        let lyrics = try #require(lyrics([(nil, ""), (nil, "a"), (nil, " "), (nil, ""), (nil, "b"), (nil, "")], synced: false))
        #expect(!lyrics.isTimed && lyrics.lines.map(\.text) == ["a", "", "b"])
        #expect(lyrics.index(at: 10) == nil)
    }

    @Test func lyricsMissingATimeAreTreatedAsUntimed() {
        #expect(lyrics([(1000, "a"), (nil, "b")])?.isTimed == false)
    }

    @Test func noWordsMeansNoLyrics() {
        #expect(lyrics([]) == nil)
        #expect(lyrics([(0, ""), (5000, " ")]) == nil)
    }

    @Test func asksByLibraryFileWhenItCan() {
        func song(_ album: String, duration: Double?, trackID: String?) -> Song {
            Song(id: "1", title: "T", artist: "A", album: album, duration: duration, format: nil, streamPath: nil, artworkPath: nil,
                 trackID: trackID, albumID: trackID == nil ? nil : "4")
        }
        #expect(AurralClient.lyricsQuery(for: song("", duration: 61.5, trackID: "7"))
            == ["title": "T", "artist": "A", "durationMs": "61500", "libraryAlbumId": "4", "libraryTrackId": "7"])
        #expect(AurralClient.lyricsQuery(for: song("B", duration: nil, trackID: nil)) == ["title": "T", "artist": "A", "album": "B"])
    }
}
