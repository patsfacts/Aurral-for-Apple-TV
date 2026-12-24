import AurralKit
import Observation
import PlaybackKit
import SwiftUI

@Observable
final class AppModel {
    private(set) var session: Session?
    private(set) var signInNotice: String?
    let player = Player()
    let images = ImageStore()
    /// By song, including the ones that have none.
    @ObservationIgnored private var lyrics: [String: Lyrics?] = [:]

    init() {
        session = Keychain.load()
        images.client = client
        player.artworkLoader = { [images] path in await images.image(path, size: .large) }
    }

    var client: AurralClient? {
        session.map { AurralClient(server: $0.server, token: $0.token) }
    }

    func signIn(address: String, username: String, password: String) async throws {
        guard let server = ServerAddress(address) else { throw AurralError.unreachable }
        let client = AurralClient(server: server)
        _ = try await client.connect()
        let session = try await client.signIn(username: username, password: password)
        Keychain.save(session)
        UserDefaults.standard.set(server.url.absoluteString, forKey: "lastServer")
        UserDefaults.standard.set(username, forKey: "lastUsername")
        signInNotice = nil
        self.session = session
        images.client = self.client
    }

    func signOut(notice: String? = nil) {
        if notice == nil, let client { Task { try? await client.signOut() } }
        player.stop()
        Keychain.clear()
        images.reset()
        lyrics = [:]
        signInNotice = notice
        session = nil
    }

    /// Runs a library request, returning to sign-in if the session has ended.
    func load<Result: Sendable>(_ request: (AurralClient) async throws -> Result) async throws -> Result {
        guard let client else { throw AurralError.sessionExpired }
        do {
            return try await request(client)
        } catch AurralError.sessionExpired {
            signOut(notice: AurralError.sessionExpired.errorDescription)
            throw AurralError.sessionExpired
        }
    }

    func hasLyrics(for item: PlaybackItem) -> Bool { lyrics[item.mediaKey] != nil }

    /// Nil when the song has none. Asked once per song.
    func lyrics(for item: PlaybackItem) async throws -> Lyrics? {
        if let known = lyrics[item.mediaKey] { return known }
        let found = try await load {
            try await $0.lyrics(streamPath: item.mediaKey, title: item.title, artist: item.artist, album: item.album, duration: item.duration)
        }
        lyrics[item.mediaKey] = .some(found)
        return found
    }

    /// Plays the album's playable tracks, from `track` if given.
    func play(_ tracks: [Track], of album: Album, from track: Track? = nil, shuffled: Bool = false) {
        guard let client else { return }
        let playable = tracks.filter(\.isPlayable)
        let items = playable.compactMap { track -> PlaybackItem? in
            guard let path = track.streamPath else { return nil }
            let file = client.file(path, format: track.format)
            return PlaybackItem(
                mediaKey: path, title: track.title, artist: track.artist.isEmpty ? album.artist : track.artist,
                album: album.title, albumID: album.id, artworkPath: album.coverPath,
                duration: track.duration, sampleRate: track.sampleRate, fileExtension: file.fileExtension,
                fileRequest: file.request, streamURL: client.playerURL(path, format: track.format)
            )
        }
        let start = track.flatMap { playable.firstIndex(of: $0) } ?? 0
        player.play(items, startingAt: start, shuffled: shuffled)
    }
}
