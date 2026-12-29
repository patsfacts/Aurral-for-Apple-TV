import Foundation
import Testing
@testable import AurralKit

@Suite struct TasteTests {
    private func song(_ artist: String, _ title: String) -> Song {
        Song(id: "1", title: title, artist: artist, album: "", duration: nil, format: nil, streamPath: "/x", artworkPath: nil, trackID: "7")
    }

    /// Expected values are what Aurral's own `trackTasteKey` gives for the same names.
    @Test(arguments: [
        ("Low Tide", "Paper Lanterns", #"track:["low tide","paper lanterns"]"#),
        ("  AC/DC ", "Back in Black\n", #"track:["ac/dc","back in black"]"#),
        ("Björk", "\u{201C}Jóga\u{201D}", "track:[\"björk\",\"\u{201C}jóga\u{201D}\"]"),
        (#"The "Quotes""#, #"Back\slash"#, #"track:["the \"quotes\"","back\\slash"]"#),
        ("ΣΊΣΥΦΟΣ", "İ", "track:[\"σίσυφος\",\"i\u{307}\"]"),
    ])
    func tracksAreNamedAsAurralDoes(artist: String, title: String, key: String) { #expect(song(artist, title).tasteKey == key) }

    @Test func aTrackWithoutNamesCannotBeLeftOut() { #expect(song("", "Title").tasteKey == nil && song("Artist", "").tasteKey == nil) }

    @Test(arguments: [
        ("aurral-discovery", "deep-focus", "discovery-playlist:deep-focus"), ("aurral-mix", "blend-1", "mix-playlist:blend-1"),
        ("plugin:deezer", "https://www.deezer.com/playlist/908", "deezer-playlist:908"), ("deezer-playlist", "908", "deezer-playlist:908"),
        ("listenbrainz-createdfor", "weekly-jams.0123456789abcdef", "listenbrainz-playlist:weekly-jams.0123456789abcdef"),
        ("listenbrainz-createdfor", "something-else", "playlist:p1"), ("spotify-playlist", "x", "playlist:p1"), ("plugin:deezer", "https://example.com/playlist/9", "playlist:p1"),
    ])
    func aSyncedCopyCountsAsTheOriginal(provider: String, id: String, key: String) throws {
        func listed(_ isSynced: Bool) throws -> Playlist {
            let json = #"{"id":"p1","name":"N","importSource":{"syncEnabled":\#(isSynced),"provider":"\#(provider)","externalId":"\#(id)"}}"#
            return try JSONDecoder().decode(PlaylistStatusWire.Item.self, from: Data(json.utf8)).playlist
        }
        #expect(try listed(true).list.tasteKey == key && listed(true).named("Other").list.tasteKey == key)
        // No longer kept the same, so it's a playlist of its own.
        #expect(try listed(false).list.tasteKey == "playlist:p1")
    }

    @Test func aPlaySaysWhichListItCameFrom() throws {
        let flow = Playlist(id: "f", name: "F", isFlow: true, songCount: 1), played = song("A", "T").started(from: flow.list)
        #expect(PlayReport(played, playedAt: .now).playlistKey == "flow:f" && PlayReport(played, playedAt: nil).playlistKey == nil)
        #expect(PlayReport(song("A", "T"), playedAt: .now).playlistKey == nil)
        #expect(BrowsePlaylist(provider: "mix", playlistID: "m", name: "M", songCount: 1, artworkPath: nil).list.tasteKey == "mix-playlist:m")
    }

    /// Saved by an earlier version of the app, and not sent yet.
    @Test func readsAPlayFromBefore() throws {
        let old = #"{"trackId":"7","title":"T","artist":"A","playedAt":5,"source":"aurral-tv"}"#
        #expect(try JSONDecoder().decode(PlayReport.self, from: Data(old.utf8)).playlistKey == nil)
    }

    @Test func movingAQueueKeepsWhereItCameFrom() throws {
        let list = ListOrigin(type: "flow", id: "f"), track = try #require(ConnectTrack(song("A", "T").started(from: list), entryID: "e"))
        let sent = try JSONDecoder().decode(ConnectTrack.self, from: JSONEncoder().encode(track))
        #expect(sent.song.list == list && [sent].songs(from: ConnectSource(type: "playlist", id: ConnectID("other"))).first?.list == list)
        let plain = try #require(ConnectTrack(song("A", "T"), entryID: "e"))
        #expect([plain].songs(from: ConnectSource(type: "mix-playlist", id: ConnectID("m"))).first?.list?.tasteKey == "mix-playlist:m")
        #expect([plain].songs(from: ConnectSource(type: "album", id: ConnectID("9"))).first?.list == nil && [plain].songs(from: nil).first?.list == nil)
        #expect(ConnectTrack(song("A", "T").started(from: list), entryID: "e", isAutoplay: true)?.song.list == nil)
    }
}
