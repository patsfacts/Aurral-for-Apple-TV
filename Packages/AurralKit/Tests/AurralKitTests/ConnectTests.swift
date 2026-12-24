import Foundation
import Testing
@testable import AurralKit

private func song(_ n: Int, path: String? = nil) -> Song {
    Song(id: "\(n)", title: "Song \(n)", artist: "A", album: "B", duration: 61.5, format: "flac", streamPath: path ?? "/library/stream/9/\(n)",
         artworkPath: nil, trackID: "\(n)", albumID: "9")
}

private func json(_ value: some Encodable) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
}

@Suite struct ConnectTests {
    /// The server refuses messages that leave these out.
    @Test func sendsNullsAndNumbersTheServerExpects() throws {
        let track = try json(try #require(ConnectTrack(song(5), entryID: "e")))
        #expect(track["artwork"] is NSNull && track["libraryTrackId"] as? Int == 5 && track["src"] as? String == "/api/library/stream/9/5")
        let state = ConnectState(revision: 1, currentIndex: -1, currentTrack: nil, isPlaying: false, isLoading: false, position: -1, duration: 0,
                                 isShuffled: false, repeatMode: "off", isAutoplayOn: true, outputLabel: nil, error: nil)
        let sent = try json(state)
        for key in ["currentTrack", "outputLabel", "playbackError"] { #expect(sent[key] is NSNull) }
        #expect(sent["position"] as? Double == 0 && sent["queue"] == nil)
    }

    @Test func songsSurviveTheTrip() throws {
        let original = song(5), track = try #require(ConnectTrack(original, entryID: "e"))
        let back = try JSONDecoder().decode(ConnectTrack.self, from: JSONEncoder().encode(track)).song
        #expect(back.streamPath == original.streamPath && back.trackID == "5" && back.albumID == "9" && back.duration == 61.5 && back.recordsHistory)
        #expect(ConnectTrack(song(1, path: "/previews?trackName=" + String(repeating: "x", count: 1000)), entryID: "e") == nil)
    }

    @Test func neverKeepsAnotherDevicesSession() throws {
        var track = try #require(ConnectTrack(song(5), entryID: "e"))
        track.src = "/api/library/stream/9/5?format=flac&token=secret"
        #expect(track.song.streamPath == "/library/stream/9/5?format=flac")
        track.src = "/api/library/stream/9/5?token=secret"
        #expect(track.song.streamPath == "/library/stream/9/5")
        // Clips are looked up again, wherever they came from.
        for source in ["https://cdn.example.com/clip.mp3", "/api/deezer/preview?artist=A&track=T"] {
            track.src = source
            #expect(track.song.streamPath?.hasPrefix("/previews?") == true && track.song.isPreview)
        }
    }

    /// The desktop and phone apps leave "/api" off, for sounds and covers alike.
    @Test func readsAddressesAsAurralsOwnAppsSendThem() throws {
        var track = try #require(ConnectTrack(song(5), entryID: "e"))
        for prefix in ["", "/api"] {
            track.src = prefix + "/library/stream/9/5?format=flac"
            track.artwork = prefix + "/library/albums/9/cover?v=1"
            #expect(track.song.streamPath == "/library/stream/9/5?format=flac" && !track.song.isPreview)
            #expect(track.song.artworkPath == "/api/library/albums/9/cover?v=1")
        }
        track.src = "/deezer/preview?artist=A&track=T"
        track.artwork = "https://cdn.example.com/cover.jpg"
        #expect(track.song.isPreview && track.song.artworkPath == "https://cdn.example.com/cover.jpg")
    }

    @Test func longQueuesAreSentAroundTheCurrentSong() throws {
        let tracks = (0..<900).compactMap { ConnectTrack(song($0), entryID: "\($0)") }
        let snapshot = ConnectSnapshot(queue: tracks, currentIndex: 500, position: 3, isShuffled: false, repeatMode: "off", isPlaying: true)
        let (part, start) = snapshot.window(200)
        #expect(start == 480 && part.queue.count == 200 && part.ordered[part.currentIndex].entryId == "500")
        let end = ConnectSnapshot(queue: tracks, currentIndex: 899, position: 0, isShuffled: false, repeatMode: "off", isPlaying: true).window(200)
        #expect(end.start == 700 && end.snapshot.ordered[end.snapshot.currentIndex].entryId == "899")
        let trimmed = snapshot.trimmed
        #expect(try JSONEncoder().encode(trimmed).count < 128 * 1024 && trimmed.ordered[trimmed.currentIndex].entryId == "500")
    }

    @Test func trimsLongListsToOneMessage() throws {
        let previews = (0..<200).map { song($0, path: "/previews?trackName=" + String(repeating: "x", count: 900) + "\($0)") }
        let tracks = ConnectTrack.message(previews, from: 120)
        #expect(tracks.contains { $0.title == "Song 120" } && tracks.count > 20)
        #expect(try JSONEncoder().encode(tracks).count < 128 * 1024)
        #expect(ConnectTrack.message([song(1)]).count == 1 && ConnectTrack.message([]).isEmpty)
    }

    @Test func followsAShuffledOrderAndKeepsTheQueueBetweenUpdates() throws {
        let tracks = (0..<3).compactMap { ConnectTrack(song($0), entryID: "\($0)") }
        var full = ConnectState(revision: 1, currentIndex: 0, currentTrack: tracks[2], isPlaying: true, isLoading: false, position: 1, duration: 9,
                                isShuffled: true, repeatMode: "off", isAutoplayOn: true, outputLabel: nil, error: nil)
        let update = full
        full.queueIncluded = true
        full.queue = tracks
        full.playbackOrder = [2, 0, 1, 7]
        #expect(full.ordered.map(\.entryId) == ["2", "0", "1"])
        #expect(update.filled(from: full).ordered.map(\.entryId) == ["2", "0", "1"])
    }

    @Test func readsWhatArrives() throws {
        func event(_ text: String) throws -> ConnectEvent? { try JSONDecoder().decode(Incoming.self, from: Data(text.utf8)).event }
        guard case .command(let command, "r", "c") = try event(#"{"type":"player_command","requestId":"r","fromClientId":"c","channel":"x","command":{"type":"skip_to","playbackIndex":4,"revision":2}}"#) else {
            Issue.record("Not read as a command")
            return
        }
        #expect(command.playbackIndex == 4 && command.revision == 2)
        guard case .devices(let devices, "me") = try event(#"{"type":"player_roster","selfClientId":"me","devices":[{"clientId":"a","writerId":"w","name":"Speaker","kind":"toaster","canSetVolume":true,"outputLabel":null,"hasQueue":false,"isPlaying":false,"trackTitle":null,"trackArtist":null}]}"#) else {
            Issue.record("A new kind of device hid the list")
            return
        }
        #expect(devices.first?.kind == .desktop)
        #expect(try event(#"{"type":"library_scan_completed","channel":"library"}"#) == nil)
        #expect(SavedQueue(changed: .now, writerID: "Chrome on Mac 0a1b2c3d", songs: [], index: 0, position: 0).deviceName == "Chrome on Mac")
    }
}
