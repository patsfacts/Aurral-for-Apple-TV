import Foundation
import Testing
@testable import AurralKit

/// Runs against the servers that Tools/real_servers.py starts, when REAL_SERVERS
/// lists their addresses. They're real, with made-up music and no internet.
private let servers = (ProcessInfo.processInfo.environment["REAL_SERVERS"] ?? "").split(separator: " ").compactMap { ServerAddress(String($0)) }

@Suite(.enabled(if: !servers.isEmpty), .serialized) struct RealServerTests {
    /// Does everything the app does, and lists what a server can't. One failure doesn't hide the next.
    private final class Notes {
        var failures: [String] = []

        func check(_ what: String, _ body: () async throws -> Bool) async {
            do { if try await !body() { failures.append("\(what): not as expected") } } catch { failures.append("\(what): \(error)") }
        }
    }

    @Test(arguments: servers) func doesEverythingTheAppAsks(server: ServerAddress) async throws {
        let about = try await AurralClient(server: server).connect()
        let session = try await AurralClient(server: server).signIn(username: "demo", password: "demo-password", to: about)
        let client = AurralClient(server: server, token: session.token), notes = Notes()
        await #expect(throws: AurralError.wrongCredentials) { try await AurralClient(server: server).signIn(username: "demo", password: "not-this-one", to: about) }
        await #expect(throws: AurralError.sessionExpired) { try await AurralClient(server: server, token: "old").home() }

        // Library
        await notes.check("abilities") { _ = try await client.abilities(); return true }
        await notes.check("home") { try await !client.home().newest.isEmpty }
        await notes.check("albums") { try await client.albums(sort: .name).items.count == 29 }
        await notes.check("artists") { try await client.artists(sort: .name).items.count == 10 }
        await notes.check("artist by id") {
            guard let artist = try await client.artists(sort: .name).items.last else { return false }
            return try await client.artist(id: artist.id)?.name == artist.name
        }
        await notes.check("decades") { try await client.decades().count >= 5 }
        await notes.check("song count") { try await client.songCount() == 93 }
        await notes.check("songs") { try await client.songs(SongQuery(sort: .name)).songs.count == 93 }
        await notes.check("songs by genre") { try await client.songs(SongQuery(sort: .name, genre: "Electronic")).songs.count == 9 }
        await notes.check("shuffled songs") { try await client.songs(SongQuery(sort: .name), limit: 20, shuffled: true).songs.count == 20 }
        await notes.check("first song by letter") { _ = try await client.firstSong(from: "S"); return true }
        await notes.check("first album by letter") {
            let names = try await client.albums(sort: .name, pageSize: 100).items.map { $0.title.lowercased() }
            return try await client.firstAlbum(from: "S", sort: .name)?.index == names.firstIndex { $0 >= "s" }
        }
        await notes.check("library filters") {
            let all = try await client.albums(sort: .name).total, monitored = try await client.albums(sort: .name, status: .monitored).total
            _ = try await client.artists(sort: .name, status: .missing)
            return try await client.albums(sort: .name, status: .unmonitored).total + monitored == all
        }
        await notes.check("reversed albums") {
            let names = try await client.albums(sort: .name, pageSize: 100).items.map(\.title)
            return try await client.albums(sort: .name, pageSize: 100, isReversed: true).items.map(\.title) == names.reversed()
        }
        await notes.check("search") { try await !client.search("Sixteen").albums.isEmpty }
        await notes.check("search with accents") { try await !client.search("Ünïcode").albums.isEmpty }

        // One album of each kind of file: its tracks, cover, genres, and the music itself, all the way to the end.
        let albums = (try? await client.albums(sort: .name).items) ?? []
        for title in ["Sixteen Bit", "Twenty-Four Bit", "Compressed", "Apple Made", "Ünïcode & Slashes"] {
            await notes.check("playing \(title)") {
                guard let album = albums.first(where: { $0.title == title }) else { return false }
                let tracks = try await client.tracks(albumID: album.id)
                guard tracks.count >= 3, tracks.allSatisfy(\.isPlayable), let song = tracks.first?.song(on: album), let path = song.streamPath else { return false }
                let (data, answer) = try await URLSession.shared.data(for: client.file(path, format: song.format).request)
                let (piece, partly) = try await URLSession.shared.data(from: client.playerURL(path, format: song.format))
                return (answer as? HTTPURLResponse)?.statusCode == 200 && data.count > 20_000 && (partly as? HTTPURLResponse)?.statusCode == 200 && piece.count > 20_000
            }
            await notes.check("genres of \(title)") {
                guard let album = albums.first(where: { $0.title == title }) else { return false }
                return try await !client.genres(albumID: album.id).isEmpty
            }
            await notes.check("cover of \(title)") {
                guard let path = albums.first(where: { $0.title == title })?.coverPath, let request = client.imageRequest(path) else { return false }
                let (data, answer) = try await URLSession.shared.data(for: request)
                return (answer as? HTTPURLResponse)?.statusCode == 200 && data.count > 500
            }
        }
        await notes.check("lyrics") {
            guard let song = try await client.songs(SongQuery(sort: .name), limit: 1).songs.first else { return false }
            return try await client.lyrics(for: song) == nil
        }

        // Things that change
        await notes.check("favorites") {
            guard let song = try await client.songs(SongQuery(sort: .name), limit: 1).songs.first, let id = song.trackID, let favorite = try await client.songFavorites([id])[id] else { return false }
            try await client.setFavorite(favorite.id, true)
            let isListed = try await client.songs(SongQuery(sort: .newest, favoritesOnly: true)).songs.contains { $0.trackID == id }, isOn = try await client.songFavorites([id])[id]?.isFavorite == true
            try await client.setFavorite(favorite.id, false)
            let isOff = try await client.songFavorites([id])[id]?.isFavorite == false
            return isListed && isOn && isOff
        }
        await notes.check("reporting plays") {
            guard let song = try await client.songs(SongQuery(sort: .name), limit: 1).songs.first else { return false }
            try await client.report(PlayReport(song, playedAt: nil))
            try await client.report(PlayReport(song, playedAt: .now))
            return try await client.home().played.contains { $0.id == song.albumID }
        }
        await notes.check("taste profile") {
            guard let song = try await client.songs(SongQuery(sort: .name), limit: 1).songs.first, let key = song.tasteKey else { return false }
            let list = ListOrigin(type: "flow", id: "robot")
            for key in [key, list.tasteKey] { try await client.setTasteExclusion(key, true) }
            let out = try await client.tasteExclusions()
            try await client.report(PlayReport(song.started(from: list), playedAt: .now))
            for key in [key, list.tasteKey] { try await client.setTasteExclusion(key, false) }
            let left = try await client.tasteExclusions()
            return out.isSuperset(of: [key, list.tasteKey]) && left.isDisjoint(with: [key, list.tasteKey])
        }
        await notes.check("listening") { try await client.listening(by: "demo", over: .month).plays > 0 }
        await notes.check("saved queue") {
            let songs = try await client.songs(SongQuery(sort: .name), limit: 4).songs
            try await client.save(queue: songs, index: 2, position: 7.5, writerID: "Test 0a1b2c3d")
            let saved = try await client.savedQueue()
            return saved?.song?.trackID == songs[2].trackID && saved?.position == 7.5 && saved?.songs.count == 4
        }
        await notes.check("playlists") {
            let songs = try await client.songs(SongQuery(sort: .name), limit: 4).songs, name = "Robot \(UUID().uuidString.prefix(6))"
            try await client.createPlaylist(named: name, with: Array(songs.prefix(3)))
            // The server says yes first, and makes the change a moment later.
            guard try await soon({ try await client.playlists().contains { $0.name == name && $0.songCount == 3 } }),
                  let playlist = try await client.playlists().first(where: { $0.name == name }) else { return false }
            try await client.add([songs[3]], to: playlist)
            guard try await soon({ try await client.songs(in: playlist).map(\.title) == songs.map(\.title) }) else { return false }
            var listed = try await client.songs(in: playlist)
            listed.swapAt(0, 3)
            let order = listed.map(\.id)
            try await client.reorder(playlist, to: listed)
            guard try await soon({ try await client.songs(in: playlist).map(\.id) == order }) else { return false }
            try await client.remove(listed[1], from: playlist)
            guard try await soon({ try await client.songs(in: playlist).map(\.id) == [order[0], order[2], order[3]] }) else { return false }
            try await client.rename(playlist, to: name + " 2")
            guard try await soon({ try await client.playlists().contains { $0.id == playlist.id && $0.name == name + " 2" } }) else { return false }
            try await client.delete(playlist)
            return try await soon { try await !client.playlists().contains { $0.id == playlist.id } }
        }
        await notes.check("radio") {
            let songs = try await client.songs(SongQuery(sort: .name), limit: 3).songs
            _ = try await client.radio(RadioSeed(songs), excluding: songs.compactMap(\.trackID))
            return true
        }
        await notes.check("quiz") { _ = try await client.quiz(players: 1); return true }
        await notes.check("wrapped") { _ = try await client.wrapped(); return true }
        await notes.check("Connect") {
            guard let socket = client.connectSocket(as: ConnectIdentity(writerID: "Robot 0a1b2c3d", name: "Robot", kind: "desktop")) else { return false }
            let heard = Heard(), listening = Task { try await socket.run { if case .devices = $0 { await heard.note() } } }
            defer { listening.cancel() }
            for _ in 0..<20 where await heard.count == 0 { try await Task.sleep(for: .milliseconds(200)) }
            return await heard.count > 0
        }

        // Activity
        await notes.check("activity") { _ = try await client.activity(); return true }
        await notes.check("activity counts") { _ = try await client.activityCounts(); return true }
        await notes.check("history") { _ = try await client.history(); return true }

        // Discover. Without the internet there's little in it, but the answers have to make sense.
        await notes.check("recommendations") { _ = try await client.recommendations(); return true }
        await notes.check("made for you") { _ = try await client.madeForYou(); return true }
        await notes.check("explore") {
            do { _ = try await client.explore() } catch AurralError.server(status: 500, _) {}    // It asks the internet for this.
            return true
        }
        await notes.check("charts") { _ = try await client.charts(); return true }
        await notes.check("new releases") { _ = try await client.releases(upcoming: false); return true }
        await notes.check("favorite playlists") { _ = try await client.favoritePlaylists(); return true }
        await notes.check("search outside the library") { _ = try await client.searchCatalog("Paper"); return true }
        await notes.check("shows nearby") { _ = try await client.nearbyShows(); return true }

        print("REAL \(about.appVersion ?? "?") at \(server.url.port ?? 0): \(notes.failures.count) problems")
        for failure in notes.failures { print("REAL \(about.appVersion ?? "?")   \(failure.prefix(260))") }
        // The app needs 3.5.0. What older ones can't do is only listed.
        if about.appVersion?.compare("3.5.0", options: .numeric) != .orderedAscending { #expect(notes.failures.isEmpty) }
        try await client.signOut()
    }

    private func soon(_ isSo: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<300 {
            if try await isSo() { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private actor Heard {
        var count = 0
        func note() { count += 1 }
    }
}
