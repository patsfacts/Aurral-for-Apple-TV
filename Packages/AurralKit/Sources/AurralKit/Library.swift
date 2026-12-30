import Foundation

public struct Artist: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let imagePath: String?
    public let albumCount: Int?
    public let songCount: Int?
    public let mbid: String?
    public let favoriteID: String?
    public let isFavorite: Bool

    public init(id: String, name: String, imagePath: String? = nil, albumCount: Int? = nil, songCount: Int? = nil,
                mbid: String? = nil, favoriteID: String? = nil, isFavorite: Bool = false) {
        self.id = id
        self.name = name
        self.imagePath = imagePath ?? "/api/library/artists/\(id)/cover"
        self.albumCount = albumCount
        self.songCount = songCount
        self.mbid = mbid
        self.favoriteID = favoriteID
        self.isFavorite = isFavorite
    }
}

/// A song as it's listed and queued, wherever it comes from.
public struct Song: Identifiable, Hashable, Codable, Sendable {
    /// Why a playlist's track has no file of its own yet.
    public enum Missing: String, Codable, Sendable {
        /// Picked, but never downloaded. A preview plays in its place.
        case saved
        case queued, downloading
        /// It failed, was cancelled or needs a look in Activity.
        case failed
    }

    /// Unique within its list. A playlist can hold the same song twice.
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let duration: Double?
    /// The file's container, such as `flac`.
    public let format: String?
    public let sampleRate: Double?
    /// Relative to `/api`. Nil when there's nothing to play.
    public let streamPath: String?
    public let artworkPath: String?
    public let trackID: String?
    public let albumID: String?
    /// The library's own, when the server says it.
    public let artistID: String?
    public let artistMBID: String?
    public let albumMBID: String?
    public let trackMBID: String?
    /// False for a playlist its owner keeps out of listening history.
    public let recordsHistory: Bool
    public let missing: Missing?
    /// What it was started from, when that was a playlist or Flow.
    public var list: ListOrigin?

    public var isPlayable: Bool { streamPath != nil }
    /// Not in the library, so what plays is found elsewhere and may be a clip.
    public var isPreview: Bool { missing == .saved || streamPath.map { $0.hasPrefix("/previews?") || $0.hasPrefix("/playlists/staging-stream/") } ?? false }

    public init(id: String, title: String, artist: String, album: String, duration: Double?, format: String?, sampleRate: Double? = nil,
                streamPath: String?, artworkPath: String?, trackID: String? = nil, albumID: String? = nil,
                artistID: String? = nil, artistMBID: String? = nil, albumMBID: String? = nil, trackMBID: String? = nil, recordsHistory: Bool = true, missing: Missing? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.format = format
        self.sampleRate = sampleRate
        self.streamPath = streamPath
        self.artworkPath = artworkPath
        self.trackID = trackID
        self.albumID = albumID
        self.artistID = artistID
        self.artistMBID = artistMBID
        self.albumMBID = albumMBID
        self.trackMBID = trackMBID
        self.recordsHistory = recordsHistory
        self.missing = missing
    }
}

extension [Song] {
    /// Without its previews, and where `start` is now. A list with nothing else
    /// stays as it is, and so does the song at `start`.
    public func skippingPreviews(from start: Int? = nil) -> (list: [Song], start: Int) {
        guard contains(where: { $0.isPlayable && !$0.isPreview }) else { return (self, start ?? 0) }
        let kept = enumerated().filter { !$0.element.isPreview || $0.offset == start }
        return (kept.map(\.element), kept.firstIndex { $0.offset >= start ?? 0 } ?? 0)
    }
}

/// Which of the library's songs, and in what order.
public struct SongQuery: Hashable, Sendable {
    public var sort: LibrarySort
    public var isReversed: Bool
    public var artistID: String?
    public var genre: String?
    public var favoritesOnly: Bool

    public init(sort: LibrarySort, isReversed: Bool = false, artistID: String? = nil, genre: String? = nil, favoritesOnly: Bool = false) {
        self.genre = genre
        self.sort = sort
        self.isReversed = isReversed
        self.artistID = artistID
        self.favoritesOnly = favoritesOnly
    }
}

/// Where a letter begins in a sorted list, which can be another than was asked for.
public struct LetterPlace: Equatable, Sendable {
    public let index: Int
    public let letter: Character
}

/// Library home's lists, each already in order.
public struct LibraryHome: Sendable {
    public let played: [Album]
    public let newest: [Album]
    public let random: [Album]
    public let mostPlayed: [Album]
    public let released: [Album]
    public let genres: [LibraryGenre]
}

public struct LibraryGenre: Identifiable, Hashable, Sendable, Decodable {
    public let name: String
    public let albums: Int
    public let tracks: Int
    public var id: String { name }
}

/// A playlist, or a Flow: a playlist Aurral refreshes by itself.
public struct Playlist: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isFlow: Bool
    public let songCount: Int
    public let artworkPath: String
    public let updated: Date?
    public let recordsHistory: Bool
    /// Kept the same as a playlist elsewhere, so tracks can't be added by hand.
    public let isSynced: Bool
    /// Who made it. Only they, or an admin, can rename or delete it.
    public let ownerID: Int?
    /// What plays from it are counted under.
    public let list: ListOrigin

    public init(id: String, name: String, isFlow: Bool, songCount: Int, artworkRevision: Int? = nil, updated: Date? = nil, recordsHistory: Bool = true, isSynced: Bool = false, ownerID: Int? = nil, list: ListOrigin? = nil) {
        self.list = list ?? ListOrigin(type: isFlow ? "flow" : "playlist", id: id)
        self.isSynced = isSynced
        self.ownerID = ownerID
        self.id = id
        self.name = name
        self.isFlow = isFlow
        self.songCount = songCount
        artworkPath = "/api/playlists/artwork/\(id)" + (artworkRevision.map { "?v=\($0)" } ?? "")
        self.updated = updated
        self.recordsHistory = recordsHistory
        self.artworkRevision = artworkRevision
    }

    private let artworkRevision: Int?

    public func named(_ name: String) -> Playlist {
        Playlist(id: id, name: name, isFlow: isFlow, songCount: songCount, artworkRevision: artworkRevision, updated: updated, recordsHistory: recordsHistory, isSynced: isSynced, ownerID: ownerID, list: list)
    }
}

public struct SearchResults: Equatable, Sendable {
    public let artists: [Artist]
    public let albums: [Album]
    public let songs: [Song]
    public let playlists: [Playlist]

    public var isEmpty: Bool { artists.isEmpty && albums.isEmpty && songs.isEmpty && playlists.isEmpty }
}

public struct SongFavorite: Equatable, Sendable {
    /// What the server calls the song when starring it.
    public let id: String
    public let isFavorite: Bool
}

/// One finished listen.
public struct PlayReport: Codable, Equatable, Sendable {
    public let trackId: String
    public let title: String
    public let artist: String
    public let album: String?
    /// The library's own. Without it, an album that MusicBrainz doesn't know never counts as played.
    public let albumId: String?
    public let artistMbid: String?
    public let albumMbid: String?
    public let trackMbid: String?
    public let durationMs: Int?
    /// Milliseconds since 1970. Nil when it's only just started.
    public let playedAt: Int?
    public let source: String
    public let streamPath: String?
    /// The playlist or Flow it was started from, which may be kept out of the taste profile.
    public let playlistKey: String?

    public init(_ song: Song, playedAt: Date?) {
        trackId = song.trackID ?? song.trackMBID ?? song.id
        title = song.title
        artist = song.artist
        album = song.album.isEmpty ? nil : song.album
        albumId = song.albumID
        artistMbid = song.artistMBID
        albumMbid = song.albumMBID
        trackMbid = song.trackMBID
        durationMs = song.duration.map { Int($0 * 1000) }
        self.playedAt = playedAt.map { Int($0.timeIntervalSince1970 * 1000) }
        source = "aurral-tv"
        streamPath = playedAt == nil ? song.streamPath : nil
        playlistKey = playedAt == nil ? nil : song.list?.tasteKey
    }
}

/// How the server names a thing when starring it.
func favoriteID(_ kind: String, _ key: String?) -> String? {
    guard let key, !key.isEmpty else { return nil }
    return "\(kind):\(encoded(key))"
}

/// As JavaScript's encodeURIComponent does it, except that colons stay.
func encoded(_ text: String) -> String {
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'():")
    return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
}

// MARK: - Requests

extension AurralClient {
    public func home() async throws -> LibraryHome {
        let wire: HomeWire = try await send("/library/home", query: ["compact": "true", "limit": "20"])
        let albums = Dictionary(wire.albums.map { ($0.id.value, $0.album) }) { first, _ in first }
        func rail(_ ids: [FlexibleID]?) -> [Album] { (ids ?? []).compactMap { albums[$0.value] } }
        return LibraryHome(played: rail(wire.rails.played), newest: rail(wire.rails.newest), random: rail(wire.rails.random),
                           mostPlayed: rail(wire.rails.plays), released: rail(wire.rails.released),
                           genres: (wire.genres ?? []).filter { $0.tracks > 0 && !$0.name.isEmpty }.sorted { ($1.tracks, $0.name) < ($0.tracks, $1.name) })
    }

    /// An artist who's only known by id, such as from an album.
    public func artist(id: String) async throws -> Artist? {
        try await libraryPage("artists", sort: .name, page: 1, pageSize: 1, artistID: id).artists?.first?.artist
    }

    public func artists(sort: LibrarySort, page: Int = 1, pageSize: Int = 60, favoritesOnly: Bool = false, status: LibraryStatus? = nil,
                        isReversed: Bool = false) async throws -> Page<Artist> {
        let wire = try await libraryPage("artists", sort: sort, page: page, pageSize: pageSize, favoritesOnly: favoritesOnly, status: status, isReversed: isReversed)
        let artists = (wire.artists ?? []).map(\.artist)
        return Page(items: artists, total: wire.total ?? artists.count, hasMore: wire.hasMore ?? false)
    }

    /// Playable songs only, so what's listed is exactly what the queue plays.
    public func songs(_ query: SongQuery, offset: Int = 0, limit: Int = 100, shuffled: Bool = false,
                      excluding: [String] = []) async throws -> (songs: [Song], hasMore: Bool) {
        struct Body: Encodable {
            let sort: String?, direction: String?, artistId: String?, genre: String?, favorite: Bool?
            let shuffle: Bool, offset: Int?, limit: Int, exclude: [String]?
        }
        struct Response: Decodable { let tracks: [QueueTrackWire]; let hasMore: Bool? }
        let body = Body(sort: shuffled ? nil : query.sort.rawValue, direction: shuffled ? nil : query.isReversed ? "desc" : "asc",
                        artistId: query.artistID, genre: query.genre, favorite: query.favoritesOnly ? true : nil,
                        shuffle: shuffled, offset: shuffled ? nil : offset, limit: limit, exclude: excluding.isEmpty ? nil : excluding)
        let response: Response = try await send("/library/tracks/queue", method: "POST", body: JSONEncoder().encode(body))
        return (response.tracks.map(\.song), response.hasMore ?? false)
    }

    /// How many songs the library can play.
    public func songCount() async throws -> Int {
        try await libraryPage("tracks", sort: .name, page: 1, pageSize: 1).total ?? 0
    }

    /// Where a letter starts among songs sorted by name.
    public func firstSong(from letter: Character) async throws -> LetterPlace? {
        try await first(from: letter, of: songCount()) { try await songs(SongQuery(sort: .name), offset: $0, limit: 1).songs.first?.title }
    }

    /// Among albums sorted by name or by artist.
    public func firstAlbum(from letter: Character, sort: LibrarySort, genre: String? = nil, status: LibraryStatus? = nil) async throws -> LetterPlace? {
        try await first(from: letter, of: albums(sort: sort, pageSize: 1, genre: genre, status: status).total) {
            let album = try await albums(sort: sort, page: $0 + 1, pageSize: 1, genre: genre, status: status).items.first
            return sort == .artist ? album?.artist : album?.title
        }
    }

    /// Among artists sorted by name.
    public func firstArtist(from letter: Character, status: LibraryStatus? = nil) async throws -> LetterPlace? {
        try await first(from: letter, of: artists(sort: .name, pageSize: 1, status: status).total) {
            try await artists(sort: .name, page: $0 + 1, pageSize: 1, status: status).items.first?.name
        }
    }

    /// With nothing under it, the next letter that has something, or else the
    /// last one. Nil only when there's nothing at all.
    private func first(from letter: Character, of count: Int, name: (Int) async throws -> String?) async throws -> LetterPlace? {
        guard count > 0 else { return nil }
        let index = try await search(for: letter, in: count, name)
        if index < count { return LetterPlace(index: index, letter: try await name(index)?.first ?? letter) }
        guard let last = try await name(count - 1)?.first else { return nil }
        return LetterPlace(index: try await search(for: last, in: count, name), letter: last)
    }

    /// The server has no way to ask for a letter, so this narrows it down one
    /// name at a time.
    private func search(for letter: Character, in count: Int, _ name: (Int) async throws -> String?) async throws -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if let name = try await name(middle), Self.comes(name, before: letter) { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// The server sorts by character code, ignoring case for A to Z only.
    static func comes(_ title: String, before letter: Character) -> Bool {
        guard let first = title.unicodeScalars.first, let target = letter.unicodeScalars.first else { return true }
        func folded(_ code: Unicode.Scalar) -> Unicode.Scalar { code.isASCII ? String(code).lowercased().unicodeScalars.first! : code }
        return folded(first) < folded(target)
    }

    public func playlists() async throws -> [Playlist] {
        let wire: PlaylistStatusWire = try await send("/playlists/status")
        return wire.staticPlaylists.map(\.playlist) + wire.flows.map { $0.playlist(songs: wire.flowStats?[$0.id]?.done) }
    }

    /// Library songs only. Aurral downloads anything else a playlist holds.
    public func add(_ songs: [Song], to playlist: Playlist) async throws {
        struct Body: Encodable { let tracks: [PlaylistTrackBody] }
        try await post("/playlists/static-playlists/\(playlist.id)/tracks", Body(tracks: songs.compactMap(PlaylistTrackBody.init)))
    }

    /// The file stays in the library.
    public func remove(_ song: Song, from playlist: Playlist) async throws {
        try await post("/playlists/static-playlists/\(playlist.id)/tracks/\(encoded(song.playlistEntry))", [String: String](), method: "DELETE")
    }

    public func reorder(_ playlist: Playlist, to songs: [Song]) async throws {
        try await post("/playlists/static-playlists/\(playlist.id)/track-order", ["jobIds": songs.map(\.playlistEntry)], method: "PUT")
    }

    /// Everything a Flow picked and never downloaded. Starts real downloads.
    public func downloadMissing(in flow: Playlist) async throws {
        try await post("/playlists/flows/\(encoded(flow.id))/download", [String: String]())
    }

    public func rename(_ playlist: Playlist, to name: String) async throws {
        try await post("/playlists/static-playlists/\(playlist.id)", ["name": name], method: "PUT")
    }

    /// Its music stays in the library.
    public func delete(_ playlist: Playlist) async throws {
        try await post("/playlists/static-playlists/\(playlist.id)", [String: String](), method: "DELETE")
    }

    public func createPlaylist(named name: String, with songs: [Song]) async throws {
        struct Body: Encodable { let name: String; let tracks: [PlaylistTrackBody]; let downloadMissing = false }
        try await post("/playlists/static-playlists", Body(name: name, tracks: songs.compactMap(PlaylistTrackBody.init)))
    }

    /// Every song in order, including ones that aren't downloaded yet.
    public func songs(in playlist: Playlist) async throws -> [Song] {
        let jobs: [PlaylistJobWire] = try await send("/playlists/jobs/\(playlist.id)")
        return jobs.map { $0.song(recordsHistory: playlist.recordsHistory).started(from: playlist.list) }
    }

    public func search(_ text: String) async throws -> SearchResults {
        let wire: SearchWire = try await send("/search/library", query: ["q": text, "limit": "20"])
        return SearchResults(artists: wire.artists.map(\.artist), albums: wire.albums.map(\.album),
                             songs: wire.tracks.map(\.song), playlists: (wire.playlists ?? []).map(\.playlist))
    }

    /// Whether library songs are starred, by track id.
    public func songFavorites(_ trackIDs: [String]) async throws -> [String: SongFavorite] {
        struct Wire: Decodable { let id: String; let active: Bool }
        let wire: [String: Wire] = try await send("/library/favorites/tracks", query: ["ids": trackIDs.joined(separator: ",")])
        return wire.mapValues { SongFavorite(id: $0.id, isFavorite: $0.active) }
    }

    public func setFavorite(_ favoriteID: String, _ on: Bool) async throws {
        struct Body: Encodable { let ids: [String]; let starred: Bool }
        try await post("/library/favorites", Body(ids: [favoriteID], starred: on))
    }

    public func report(_ play: PlayReport) async throws {
        try await post(play.playedAt == nil ? "/play-events/now-playing" : "/play-events", play)
    }
}

// MARK: - Wire format

struct HomeWire: Decodable {
    let genres: [LibraryGenre]?
    struct Rails: Decodable {
        let plays: [FlexibleID]?, random: [FlexibleID]?, newest: [FlexibleID]?, played: [FlexibleID]?, released: [FlexibleID]?
    }
    let rails: Rails
    let albums: [AlbumWire]
}

struct ArtistWire: Decodable {
    let id: FlexibleID
    let name: String?
    let sortName: String?
    let identityKey: String?
    let mbid: String?
    let coverUrl: String?
    let albumCount: Int?
    let trackCount: Int?
    let userFavorite: Bool?

    var artist: Artist {
        Artist(id: id.value, name: name ?? sortName ?? "Unknown artist", imagePath: coverUrl, albumCount: albumCount, songCount: trackCount,
               mbid: mbid, favoriteID: favoriteID("artist", identityKey), isFavorite: userFavorite ?? false)
    }
}

struct QueueTrackWire: Decodable {
    let id: FlexibleID
    let title: String?
    let artist: String?
    let album: String?
    let streamPath: String
    let streamFormat: String?
    let durationMs: Double?
    let artistMbid: String?
    let albumMbid: String?
    let trackMbid: String?
    let libraryAlbumId: FlexibleID?
    let libraryArtistId: FlexibleID?
    let artworkUrl: String?

    var song: Song { song(id: id.value) }

    func song(id listID: String) -> Song {
        Song(id: listID, title: title ?? "Untitled", artist: artist ?? "", album: album ?? "", duration: durationMs.map { $0 / 1000 }, format: streamFormat?.lowercased(),
             streamPath: streamPath, artworkPath: artworkUrl, trackID: id.value, albumID: libraryAlbumId?.value,
             artistID: libraryArtistId?.value, artistMBID: artistMbid, albumMBID: albumMbid, trackMBID: trackMbid)
    }
}

private extension Song {
    /// What the server calls this place in a playlist. See `PlaylistJobWire.song`.
    var playlistEntry: String { id }
}

private struct PlaylistTrackBody: Encodable {
    let artistName: String, trackName: String, albumName: String?, artistMbid: String?, albumMbid: String?, trackMbid: String?
    let durationMs: Int?
    let libraryTrackId: String, libraryAlbumId: String

    init?(_ song: Song) {
        guard let track = song.trackID, let album = song.albumID else { return nil }
        artistName = song.artist
        trackName = song.title
        albumName = song.album.isEmpty ? nil : song.album
        artistMbid = song.artistMBID
        albumMbid = song.albumMBID
        trackMbid = song.trackMBID
        durationMs = song.duration.map { Int($0 * 1000) }
        libraryTrackId = track
        libraryAlbumId = album
    }
}

struct PlaylistStatusWire: Decodable {
    struct Stats: Decodable { let done: Int? }
    struct Item: Decodable {
        let id: String
        let name: String
        let trackCount: Int?
        let updatedAt: Double?
        let lastRunAt: Double?
        let artworkRevision: Int?
        let recordHistory: Bool?
        let ownerUserId: Int?
        struct Source: Decodable { let syncEnabled: Bool?; let provider: String?; let externalId: String? }
        let importSource: Source?

        var playlist: Playlist { make(isFlow: false, songs: trackCount ?? 0, date: updatedAt) }
        func playlist(songs: Int?) -> Playlist { make(isFlow: true, songs: songs ?? 0, date: lastRunAt) }

        private func make(isFlow: Bool, songs: Int, date: Double?) -> Playlist {
            Playlist(id: id, name: name, isFlow: isFlow, songCount: songs, artworkRevision: artworkRevision,
                     updated: date.map { Date(timeIntervalSince1970: $0 / 1000) }, recordsHistory: recordHistory ?? true, isSynced: importSource?.syncEnabled == true, ownerID: ownerUserId,
                     list: importSource?.syncEnabled == true ? .original(provider: importSource?.provider, id: importSource?.externalId) : nil)
        }
    }
    let staticPlaylists: [Item]
    let flows: [Item]
    let flowStats: [String: Stats]?
}

struct PlaylistJobWire: Decodable {
    let id: String
    let trackName: String?
    let artistName: String?
    let albumName: String?
    let status: String
    let streamFormat: String?
    let durationMs: Double?
    let artworkUrl: String?
    let artistMbid: String?
    let albumMbid: String?
    let trackMbid: String?
    let libraryTrackId: FlexibleID?
    let libraryAlbumId: FlexibleID?

    /// Its id mustn't say where it is, as that changes when others move.
    func song(recordsHistory: Bool) -> Song {
        Song(id: id, title: trackName ?? "Untitled", artist: artistName ?? "", album: albumName ?? "",
             duration: durationMs.map { $0 / 1000 }, format: missing == nil ? streamFormat?.lowercased() : nil,
             // Aurral sends a preview for one that was never downloaded, and nothing while it is.
             streamPath: missing == nil || missing == .saved ? "/playlists/stream/\(id)" : nil,
             artworkPath: artworkUrl ?? libraryAlbumId.map { "/api/library/albums/\($0.value)/cover" },
             trackID: libraryTrackId?.value, albumID: libraryAlbumId?.value,
             artistMBID: artistMbid, albumMBID: albumMbid, trackMBID: trackMbid, recordsHistory: recordsHistory, missing: missing)
    }

    private var missing: Song.Missing? {
        switch status {
        case "done": nil
        case "saved": .saved
        case "pending": .queued
        case "downloading": .downloading
        default: .failed
        }
    }
}

struct SearchWire: Decodable {
    struct ArtistItem: Decodable {
        let libraryId: FlexibleID
        let name: String
        let image: String?
        var artist: Artist { Artist(id: libraryId.value, name: name, imagePath: image) }
    }
    struct AlbumItem: Decodable {
        let libraryId: FlexibleID
        let title: String
        let artistName: String?
        let releaseDate: String?
        let coverUrl: String?
        var album: Album { Album(id: libraryId.value, title: title, artist: artistName ?? "", releaseDate: releaseDate, coverPath: coverUrl) }
    }
    struct TrackItem: Decodable {
        let id: FlexibleID
        let title: String
        let artistName: String?
        let albumTitle: String?
        let albumMbid: String?
        let artistMbid: String?
        let trackMbid: String?
        let libraryAlbumId: FlexibleID?
        let durationMs: Double?
        let streamPath: String?
        let streamFormat: String?
        let coverUrl: String?
        var song: Song {
            Song(id: id.value, title: title, artist: artistName ?? "", album: albumTitle ?? "", duration: durationMs.map { $0 / 1000 },
                 format: streamFormat?.lowercased(), streamPath: streamPath, artworkPath: coverUrl, trackID: id.value, albumID: libraryAlbumId?.value,
                 artistMBID: artistMbid, albumMBID: albumMbid, trackMBID: trackMbid)
        }
    }
    struct PlaylistItem: Decodable {
        let id: String
        let name: String
        let trackCount: Int?
        let sourceFlowId: String?
        var playlist: Playlist { Playlist(id: sourceFlowId ?? id, name: name, isFlow: sourceFlowId != nil, songCount: trackCount ?? 0) }
    }
    let artists: [ArtistItem]
    let albums: [AlbumItem]
    let tracks: [TrackItem]
    let playlists: [PlaylistItem]?
}
