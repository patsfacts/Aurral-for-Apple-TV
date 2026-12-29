import Foundation

/// An artist Aurral knows about, whether or not they're in the library.
public struct CatalogArtist: Identifiable, Hashable, Sendable {
    /// Their MusicBrainz id.
    public let id: String
    public let name: String
    public let imagePath: String
    public let genre: String?

    public init(id: String, name: String, imagePath: String? = nil, genre: String? = nil) {
        self.id = id
        self.name = name
        self.imagePath = imagePath ?? "/api/artists/\(id)/image"
        self.genre = genre
    }
}

/// An album Aurral knows about, whether or not it's in the library.
public struct CatalogAlbum: Identifiable, Hashable, Sendable {
    /// Its MusicBrainz release group id.
    public let id: String
    public let title: String
    public let artist: String
    public let artistMBID: String?
    public let releaseDate: String?
    /// Such as "Album", "EP" or "Single".
    public let kind: String?
    public let coverPath: String

    public init(id: String, title: String, artist: String, artistMBID: String? = nil, releaseDate: String? = nil, kind: String? = nil, coverPath: String? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artistMBID = artistMBID
        self.releaseDate = releaseDate
        self.kind = kind
        self.coverPath = coverPath ?? "/api/artists/release-group/\(id)/cover/image"
    }

    public var year: String? { releaseDate.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }

    /// That day where the listener is, so it's shown as the same day. Only for
    /// a full date: "2027" could be any day of the year.
    public var release: Date? {
        let parts = (releaseDate ?? "").prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public func isUpcoming(at now: Date = .now) -> Bool { release.map { $0 > now } ?? false }
}

/// A playlist made elsewhere, that can be played now or added to the library.
public struct BrowsePlaylist: Identifiable, Hashable, Sendable {
    public var id: String { "\(provider)/\(playlistID)" }
    public let provider: String
    public let playlistID: String
    public var list: ListOrigin { ListOrigin(type: provider + "-playlist", id: playlistID) }
    public let name: String
    public let detail: String?
    public let songCount: Int
    public let artworkPath: String?

    public init(provider: String, playlistID: String, name: String, detail: String? = nil, songCount: Int, artworkPath: String?) {
        self.provider = provider
        self.playlistID = playlistID
        self.name = name
        self.detail = detail
        self.songCount = songCount
        self.artworkPath = artworkPath
    }
}

/// A genre or mood, which opens a page of playlists.
public struct Topic: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let imagePath: String?
}

public struct Recommendations: Sendable {
    public let artists: [CatalogArtist]
    public let releases: [CatalogAlbum]
    /// What Aurral says while it works them out for the first time.
    public let progress: String?
}

public struct TopicPage: Sendable {
    public struct Section: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let playlists: [BrowsePlaylist]
    }
    public let name: String
    public let suggested: [BrowsePlaylist]
    public let genres: [Topic]
    public let moods: [Topic]
    public let sections: [Section]

    public static func empty(_ name: String) -> TopicPage { TopicPage(name: name, suggested: [], genres: [], moods: [], sections: []) }
}

public struct Charts: Sendable {
    public let songs: BrowsePlaylist?
    public let albums: [CatalogAlbum]
    public let artists: [CatalogArtist]
}

public struct CatalogArtistPage: Sendable {
    public let topSongs: [Song]
    public let releases: [CatalogAlbum]
    public let similar: [CatalogArtist]
    public let bio: String?
}

public struct CatalogTrack: Identifiable, Hashable, Sendable {
    public var id: String { song.id }
    public let disc: Int
    public let number: Int
    public let song: Song
    /// Plays from the library rather than from elsewhere.
    public var isOwned: Bool { song.trackID != nil }
    /// Being fetched at this moment.
    public var isDownloading = false
}

/// Where an album is on its way into the library.
public struct AlbumStatus: Equatable, Sendable {
    public enum State: String, Sendable {
        case absent, complete, downloading, queued, blocked, cancelled, failed, partial, unreleased, missing
    }
    public let state: State
    public let libraryID: String?
    public let available: Int
    public let total: Int
    /// Why it's stuck, in Aurral's words.
    public let message: String?
    public let canCancel: Bool

    public static let absent = AlbumStatus(state: .absent, libraryID: nil, available: 0, total: 0, message: nil, canCancel: false)
    public var isMoving: Bool { state == .queued || state == .downloading }
}

public struct ArtistStatus: Equatable, Sendable {
    public let isInLibrary: Bool
    /// Aurral downloads this artist's releases by itself.
    public let isFollowed: Bool

    public init(isInLibrary: Bool, isFollowed: Bool) {
        self.isInLibrary = isInLibrary
        self.isFollowed = isFollowed
    }
}

/// What following an artist would download.
public struct DownloadPlan: Equatable, Sendable {
    public let releases: [CatalogAlbum]
    public let songCount: Int
    public let includesNewReleases: Bool
}

/// What this account may do.
public struct Abilities: Equatable, Sendable {
    public var addsAlbums = false
    public var isAdmin = false
    /// Following an artist, and seeing first what that downloads.
    public var followsArtists = false
    public var addsPlaylists = false
    public var usesFlows = false
    public init() {}
}

// MARK: - Requests

extension AurralClient {
    public func abilities() async throws -> Abilities {
        struct Response: Decodable {
            struct User: Decodable { let role: String?; let permissions: [String: Bool?]? }
            let user: User
        }
        let user = try await (send("/auth/me") as Response).user
        func may(_ key: String) -> Bool { user.role == "admin" || user.permissions?[key] == .some(true) }
        var abilities = Abilities()
        abilities.isAdmin = user.role == "admin"
        abilities.addsAlbums = may("addAlbum")
        abilities.followsArtists = may("addArtist") && may("changeMonitoring")
        abilities.addsPlaylists = may("accessPlaylists")
        abilities.usesFlows = may("accessFlows")
        return abilities
    }

    // MARK: Browsing

    public func recommendations() async throws -> Recommendations {
        let wire: DiscoverHomeWire = try await send("/discover/home", timeout: 60)
        return Recommendations(artists: wire.discover.recommendations.compactMap(\.artist).unique, releases: wire.recentReleases.compactMap(\.album).unique,
                               progress: wire.status?.isUpdating == true ? wire.status?.updateProgressMessage ?? "Finding artists you might like" : nil)
    }

    /// Albums by the library's artists and recommended ones, nearest today first.
    public func releases(upcoming: Bool, page: Int = 1, pageSize: Int = 24) async throws -> Page<CatalogAlbum> {
        struct Response: Decodable { let releases: [DiscoverHomeWire.Release]; let hasMore: Bool }
        let wire: Response = try await send("/library/releases", query: ["when": upcoming ? "upcoming" : "released", "offset": "\((page - 1) * pageSize)", "limit": "\(pageSize)"], timeout: 60)
        let items = wire.releases.compactMap(\.album).unique
        return Page(items: items, total: items.count, hasMore: wire.hasMore)
    }

    /// Playlists from Discover with a heart, newest first.
    public func favoritePlaylists() async throws -> [BrowsePlaylist] {
        struct Item: Decodable { let kind: String; let id: String; let name: String; let provider: String?; let trackCount: Int?; let artworkUrl: String? }
        struct Response: Decodable { let favorites: [Item] }
        return try await (send("/discover/favorites") as Response).favorites.filter { $0.kind == "playlist" }.compactMap { item in
            item.provider.map { BrowsePlaylist(provider: $0, playlistID: item.id, name: item.name, songCount: item.trackCount ?? 0, artworkPath: item.artworkUrl) }
        }.unique
    }

    /// Mixes of the library's own songs, and playlists of new ones.
    public func madeForYou(timeZone: TimeZone = .current) async throws -> (mixes: [BrowsePlaylist], discoveries: [BrowsePlaylist]) {
        struct Response: Decodable { let mixes: [BrowsePlaylistWire]; let discovery: [BrowsePlaylistWire] }
        let wire: Response = try await send("/discover/playlists/made-for-you", query: ["timeZone": timeZone.identifier], timeout: 60)
        return (wire.mixes.map(\.playlist).filter { $0.songCount > 0 }.unique, wire.discovery.map(\.playlist).unique)
    }

    /// The first page, or a genre or mood. Nil when the server has no playlists to browse.
    public func explore(_ topic: Topic? = nil, timeZone: TimeZone = .current) async throws -> TopicPage? {
        var query = ["timeZone": timeZone.identifier]
        if let topic { query["category"] = topic.id }
        let wire: ExploreWire? = try await send("/discover/playlists/explore", query: query, timeout: 60)
        return wire.map {
            TopicPage(name: $0.name, suggested: ($0.forYou ?? []).map(\.playlist).unique, genres: ($0.genres ?? []).map(\.topic).unique, moods: ($0.moods ?? []).map(\.topic).unique,
                      sections: ($0.sections ?? []).map { .init(id: $0.id, name: $0.name, playlists: $0.playlists.map(\.playlist).unique) }.filter { !$0.playlists.isEmpty })
        }
    }

    public func charts() async throws -> Charts {
        let wire: ChartsWire = try await send("/discover/trending")
        return Charts(songs: wire.songs.map { BrowsePlaylist(provider: "deezer", playlistID: $0.playlistId, name: $0.playlistName, songCount: $0.items.count, artworkPath: $0.items.lazy.compactMap(\.artworkUrl).first) },
                      albums: (wire.albums ?? []).compactMap(\.album).unique, artists: (wire.artists ?? []).compactMap(\.artist).unique)
    }

    /// `updates` says how often it changes: daily, weekly or monthly.
    public func open(_ playlist: BrowsePlaylist) async throws -> (songs: [Song], libraryID: String?, updates: String?) {
        struct Response: Decodable { let tracks: [CatalogSongWire]; let libraryPlaylistId: String?; let updateCadence: String? }
        let wire: Response = try await send(Self.path(playlist), timeout: 60)
        return (wire.tracks.enumerated().map { $1.song(at: $0).started(from: playlist.list) }, wire.libraryPlaylistId, wire.updateCadence)
    }

    /// Everything Aurral can find that isn't in the library.
    public func searchCatalog(_ text: String) async throws -> (artists: [CatalogArtist], albums: [CatalogAlbum], songs: [Song]) {
        let wire: CatalogSearchWire = try await send("/search/unified", query: ["q": text, "limit": "12"], timeout: 60)
        return (wire.artists.filter { $0.inLibrary != true }.compactMap(\.artist).unique, wire.albums.filter { $0.inLibrary != true }.compactMap(\.album).unique,
                wire.tracks.filter { $0.inLibrary != true }.enumerated().map { $1.song(at: $0) })
    }

    // MARK: Artists and albums

    public func page(for artist: CatalogArtist) async throws -> CatalogArtistPage {
        let wire: CatalogArtistWire = try await send("/artists/\(artist.id)", query: ["artistName": artist.name, "mode": "discography"], timeout: 60)
        let releases = wire.releaseGroups.compactMap { $0.album(by: artist) }.unique
        return CatalogArtistPage(topSongs: wire.topTracks.enumerated().map { $1.song(at: $0, artist: artist) },
                                 releases: releases.sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") },
                                 similar: wire.similar.compactMap(\.artist).unique, bio: wire.bio?.withoutMarkup)
    }

    /// The album's songs. Ones already in the library play from there.
    public func tracks(on album: CatalogAlbum, status: AlbumStatus) async throws -> [CatalogTrack] {
        async let listed: [ReleaseTrackWire] = send("/artists/release-group/\(album.id)/tracks", timeout: 60)
        async let playable = files(albumID: status.libraryID)
        async let active = status.isMoving ? downloading(on: album) : []
        let (tracks, files, titles) = try await (listed, playable, active)
        return tracks.enumerated().map { index, track in
            let file = track.file(among: files)
            let song = track.song(at: index, on: album, file: file, libraryID: status.libraryID)
            return CatalogTrack(disc: track.disc, number: track.number, song: song, isDownloading: file == nil && titles.contains(track.title))
        }
    }

    private func files(albumID: String?) async throws -> [Track] {
        guard let albumID else { return [] }
        return try await tracks(albumID: albumID).filter(\.isPlayable)
    }

    /// Only decoration, so a failure doesn't matter.
    private func downloading(on album: CatalogAlbum) async -> Set<String> {
        guard let wire: DownloadStateWire = try? await send("/library/downloads/state") else { return [] }
        return Set(wire.tracks.filter { $0.albumMbid == album.id && $0.status == "downloading" }.compactMap(\.trackName))
    }

    public func status(of album: CatalogAlbum) async throws -> AlbumStatus {
        struct Body: Encodable { let mbids: [String] }
        let found: [String: AlbumLookupWire] = try await send("/library/albums/lookup/batch", method: "POST", body: JSONEncoder().encode(Body(mbids: [album.id])))
        guard let entry = found[album.id] else { return .absent }
        do {
            let wire: AlbumStatusWire = try await send("/library/albums/\(entry.libraryAlbumId)/status")
            return AlbumStatus(state: .init(rawValue: wire.status) ?? .missing, libraryID: entry.libraryAlbumId, available: wire.counts.available, total: wire.counts.total,
                               message: wire.recovery?.message, canCancel: wire.canCancel ?? false)
        } catch AurralError.server(let code, _) where (400..<500).contains(code) {
            // An album Aurral didn't download itself has no download status.
            return AlbumStatus(state: entry.status == "available" ? .complete : .partial, libraryID: entry.libraryAlbumId,
                               available: entry.trackFileCount ?? 0, total: entry.trackCount ?? 0, message: nil, canCancel: false)
        }
    }

    /// Starts real downloads. Asking again looks for whatever is missing.
    public func request(_ album: CatalogAlbum) async throws {
        struct Body: Encodable { let albumMbid: String, albumName: String, artistMbid: String, artistName: String }
        var artistMBID = album.artistMBID, artist = album.artist
        if artistMBID == nil {
            let details: ReleaseGroupWire = try await send("/artists/release-group/\(album.id)", timeout: 60)
            artistMBID = details.credit?.first?.artist?.id
            artist = details.credit?.first?.name ?? artist
        }
        guard let artistMBID else { throw AurralError.server(status: 0, message: "Aurral doesn’t know who made this album, so it can’t be added.") }
        try await post("/library/albums/request", Body(albumMbid: album.id, albumName: album.title, artistMbid: artistMBID, artistName: artist), timeout: 90)
    }

    public func cancelDownloads(albumID: String) async throws {
        try await post("/library/albums/\(albumID)/cancel", [String: String]())
    }

    public func status(of artist: CatalogArtist) async throws -> ArtistStatus {
        struct Response: Decodable { let added: Bool; let monitored: Bool }
        let wire: Response = try await send("/library/artists/\(artist.id)/monitoring")
        return ArtistStatus(isInLibrary: wire.added, isFollowed: wire.monitored)
    }

    /// Nil when the library has none of their music.
    public func libraryArtist(for artist: CatalogArtist) async throws -> Artist? {
        struct Response: Decodable { let libraryArtistId: FlexibleID? }
        let wire: Response = try await send("/library/lookup/\(artist.id)", query: ["artistName": artist.name])
        return wire.libraryArtistId.map { Artist(id: $0.value, name: artist.name, mbid: artist.id) }
    }

    /// Changes nothing.
    public func plan(for artist: CatalogArtist) async throws -> DownloadPlan {
        let wire: PlanWire = try await send("/library/artists/\(artist.id)/monitoring/preview", method: "POST", body: JSONEncoder().encode(FollowBody(artist)), timeout: 90)
        return wire.plan(for: artist)
    }

    /// Starts real downloads: whatever `plan(for:)` lists.
    public func follow(_ artist: CatalogArtist) async throws -> DownloadPlan {
        let wire: PlanWire = try await send("/library/artists/\(artist.id)", method: "PUT", body: JSONEncoder().encode(FollowBody(artist)), timeout: 120)
        return wire.plan(for: artist)
    }

    /// Stops new downloads. The music that's here stays.
    public func unfollow(_ artist: CatalogArtist) async throws {
        try await post("/library/artists/\(artist.id)", FollowBody(artist, on: false), method: "PUT", timeout: 90)
    }

    /// Starts real downloads of the songs that aren't owned yet.
    public func add(_ playlist: BrowsePlaylist) async throws -> (libraryID: String, name: String) {
        struct Response: Decodable { let playlistId: String; let name: String }
        let wire: Response = try await send(Self.path(playlist) + "/library", method: "POST", body: Data("{}".utf8), timeout: 90)
        return (wire.playlistId, wire.name)
    }

    private static func path(_ playlist: BrowsePlaylist) -> String { "/discover/playlists/\(playlist.provider)/\(encoded(playlist.playlistID))" }

    /// Where a song that isn't in the library plays from. Aurral looks for the
    /// whole song, and answers 404 when it can't. `clip(of:)` is next.
    static func previewPath(title: String, artist: String, album: String?, mbid: String?, duration: Double?) -> String? {
        func clean(_ text: String?) -> String? {
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)
            return text?.isEmpty == false ? text.map(String.init) : nil
        }
        guard let title = clean(title), let artist = clean(artist) else { return nil }
        var fields = [("artistName", artist), ("trackName", title)]
        if let album = clean(album) { fields.append(("albumName", album)) }
        // The server refuses the whole request over a malformed one.
        if let mbid, UUID(uuidString: mbid) != nil { fields.append(("trackMbid", mbid)) }
        if let duration, duration >= 0.001 { fields.append(("durationMs", String(Int(duration * 1000)))) }
        return "/previews?" + fields.map { "\($0)=\(encoded($1))" }.joined(separator: "&")
    }
}

/// What a radio station is built around.
public struct RadioSeed: Hashable, Sendable {
    public struct Artist: Hashable, Sendable {
        public let name: String
        public let mbid: String?
    }
    public var trackIDs: [String] = []
    public var albumIDs: [String] = []
    public var artists: [Artist] = []

    /// Songs outside the library count for their artist.
    public init(_ songs: [Song]) {
        trackIDs = songs.compactMap(\.trackID)
        artists = songs.filter { $0.trackID == nil && !$0.artist.isEmpty }.map { Artist(name: $0.artist, mbid: $0.artistMBID) }
    }

    public init(album id: String) { albumIDs = [id] }
    public init(artist name: String, mbid: String?) { artists = [Artist(name: name, mbid: mbid)] }
}

extension AurralClient {
    /// Thirty seconds of a song, from Deezer.
    public func clip(of song: Song) -> (request: URLRequest, url: URL)? {
        guard song.missing == .saved || song.streamPath?.hasPrefix("/previews?") == true else { return nil }
        var fields = ["artist": song.artist, "track": song.title]
        if let duration = song.duration, duration >= 0.001 { fields["durationMs"] = String(Int(duration * 1000)) }
        let path = "/deezer/preview?" + fields.sorted { $0.key < $1.key }.map { "\($0)=\(encoded($1))" }.joined(separator: "&")
        return (file(path, format: nil).request, playerURL(path, format: nil))
    }

    /// A playlist's address for a song stops working once it's taken off, which
    /// can be while it's queued. The library's own keeps working.
    public func libraryCopy(of song: Song) -> (request: URLRequest, url: URL)? {
        guard song.streamPath?.hasPrefix("/playlists/stream/") == true, let trackID = song.trackID, let albumID = song.albumID else { return nil }
        let path = "/library/stream/\(encoded(albumID))/\(encoded(trackID))"
        return (file(path, format: song.format).request, playerURL(path, format: song.format))
    }

    /// Library songs that go well with the seed.
    public func radio(_ seed: RadioSeed, excluding: [String] = []) async throws -> [Song] {
        struct Artist: Encodable { let mbid: String?; let name: String }
        struct Body: Encodable { let trackIds: [String]; let albumIds: [String]; let artists: [Artist]; let exclude: [String] }
        struct Response: Decodable { let tracks: [QueueTrackWire] }
        let body = Body(trackIds: seed.trackIDs, albumIds: seed.albumIDs, artists: seed.artists.map { Artist(mbid: $0.mbid, name: $0.name) }, exclude: excluding.suffix(500))
        let response: Response = try await send("/library/radio", method: "POST", body: JSONEncoder().encode(body), timeout: 60)
        return response.tracks.map(\.song)
    }
}

extension String {
    /// Biographies come with links and other markup, and a line about where
    /// they're from.
    var withoutMarkup: String? {
        var text = replacing(#/(?i)<br\s*\/?>|<\/p>/#, with: "\n").replacing(#/(?i)<a [^>]*>\s*read more[^<]*<\/a>.*/#.dotMatchesNewlines(), with: "").replacing(#/<[^>]+>/#, with: "")
        for (code, character) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] { text = text.replacingOccurrences(of: code, with: character) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count < 40 ? nil : text
    }
}

extension Array where Element: Identifiable {
    /// Lists from outside can repeat themselves, which SwiftUI can't show.
    var unique: [Element] {
        var seen = Set<Element.ID>()
        return filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Wire format

private struct FollowBody: Encodable {
    struct Monitoring: Encodable { let monitored: Bool }
    let artistName: String
    let monitoring: Monitoring
    init(_ artist: CatalogArtist, on: Bool = true) {
        artistName = artist.name
        monitoring = Monitoring(monitored: on)
    }
}

struct DiscoverHomeWire: Decodable {
    struct Discover: Decodable { let recommendations: [ArtistCardWire] }
    struct Status: Decodable { let isUpdating: Bool?; let updateProgressMessage: String? }
    struct Release: Decodable {
        let releaseGroupMbid: String?
        let title: String?
        let albumName: String?
        let artistName: String?
        let artistMbid: String?
        let releaseDate: String?
        let coverUrl: String?
        let albumType: String?
        var album: CatalogAlbum? {
            guard let id = releaseGroupMbid, let title = albumName ?? title else { return nil }
            return CatalogAlbum(id: id, title: title, artist: artistName ?? "", artistMBID: artistMbid, releaseDate: releaseDate, kind: albumType, coverPath: coverUrl)
        }
    }
    let discover: Discover
    let status: Status?
    let recentReleases: [Release]
}

/// An artist without a MusicBrainz id has no page to open, so it's left out.
struct ArtistCardWire: Decodable {
    let id: String?
    let navigateTo: String?
    let mbid: String?
    let name: String
    let image: String?
    let tags: [String]?
    let matchedTags: [String]?
    let inLibrary: Bool?
    var artist: CatalogArtist? {
        guard let id = [mbid, id, navigateTo].compactMap(\.self).first(where: { UUID(uuidString: $0) != nil }) else { return nil }
        return CatalogArtist(id: id, name: name, imagePath: image, genre: matchedTags?.first ?? tags?.first)
    }
}

struct BrowsePlaylistWire: Decodable {
    let provider: String
    let id: String
    let name: String
    let description: String?
    let artworkUrl: String?
    let trackCount: Int?
    var playlist: BrowsePlaylist {
        BrowsePlaylist(provider: provider, playlistID: id, name: name, detail: description, songCount: trackCount ?? 0, artworkPath: artworkUrl)
    }
}

struct ExploreWire: Decodable {
    struct TopicWire: Decodable {
        let id: String
        let name: String
        let image: String?
        var topic: Topic { Topic(id: id, name: name, imagePath: image) }
    }
    struct Section: Decodable { let id: String; let name: String; let playlists: [BrowsePlaylistWire] }
    let name: String
    let forYou: [BrowsePlaylistWire]?
    let genres: [TopicWire]?
    let moods: [TopicWire]?
    let sections: [Section]?
}

struct ChartsWire: Decodable {
    struct Songs: Decodable {
        struct Item: Decodable { let artworkUrl: String? }
        let playlistId: String
        let playlistName: String
        let items: [Item]
    }
    struct AlbumItem: Decodable {
        let name: String
        let artistName: String
        let artworkUrl: String?
        let releaseDate: String?
        let mbid: String?
        let artistMbid: String?
        var album: CatalogAlbum? {
            mbid.map { CatalogAlbum(id: $0, title: name, artist: artistName, artistMBID: artistMbid, releaseDate: releaseDate, coverPath: artworkUrl) }
        }
    }
    struct ArtistItem: Decodable {
        let name: String
        let imageUrl: String?
        let mbid: String?
        var artist: CatalogArtist? { mbid.map { CatalogArtist(id: $0, name: name, imagePath: imageUrl) } }
    }
    let songs: Songs?
    let albums: [AlbumItem]?
    let artists: [ArtistItem]?
}

/// A song in a Discover playlist or in search results.
struct CatalogSongWire: Decodable {
    let trackName: String?
    let title: String?
    let artistName: String?
    let albumName: String?
    let albumTitle: String?
    let durationMs: Double?
    let artworkUrl: String?
    let coverUrl: String?
    let artistMbid: String?
    let albumMbid: String?
    let trackMbid: String?
    let inLibrary: Bool?
    let owned: QueueTrackWire?

    func song(at index: Int) -> Song {
        let id = "\(index)-\(trackMbid ?? trackName ?? title ?? "")"
        if let owned { return owned.song(id: id) }
        let title = trackName ?? title ?? "Untitled", album = albumName ?? albumTitle, duration = durationMs.map { $0 / 1000 }
        return Song(id: id, title: title, artist: artistName ?? "", album: album ?? "", duration: duration, format: nil,
                    streamPath: AurralClient.previewPath(title: title, artist: artistName ?? "", album: album, mbid: trackMbid, duration: duration),
                    artworkPath: artworkUrl ?? coverUrl ?? albumMbid.map { "/api/artists/release-group/\($0)/cover/image" },
                    artistMBID: artistMbid, albumMBID: albumMbid, trackMBID: trackMbid)
    }
}

struct CatalogSearchWire: Decodable {
    struct AlbumItem: Decodable {
        let id: String?
        let title: String
        let artistName: String?
        let artistMbid: String?
        let releaseDate: String?
        let primaryType: String?
        let coverUrl: String?
        let inLibrary: Bool?
        var album: CatalogAlbum? {
            id.map { CatalogAlbum(id: $0, title: title, artist: artistName ?? "", artistMBID: artistMbid, releaseDate: releaseDate, kind: primaryType, coverPath: coverUrl) }
        }
    }
    let artists: [ArtistCardWire]
    let albums: [AlbumItem]
    let tracks: [CatalogSongWire]
}

struct ReleaseGroupWire: Decodable {
    struct Credit: Decodable {
        struct Artist: Decodable { let id: String? }
        let name: String?
        let artist: Artist?
    }
    let id: String
    let title: String
    let firstReleaseDate: String?
    let primaryType: String?
    let coverUrl: String?
    let credit: [Credit]?

    enum CodingKeys: String, CodingKey {
        case id, title, coverUrl
        case firstReleaseDate = "first-release-date", primaryType = "primary-type", credit = "artist-credit"
    }

    func album(by artist: CatalogArtist) -> CatalogAlbum? {
        title.isEmpty ? nil : CatalogAlbum(id: id, title: title, artist: credit?.first?.name ?? artist.name, artistMBID: credit?.first?.artist?.id ?? artist.id,
                                           releaseDate: firstReleaseDate, kind: primaryType, coverPath: coverUrl)
    }
}

struct CatalogArtistWire: Decodable {
    struct TopTrack: Decodable {
        let id: String
        let title: String
        let duration_ms: Double?
        let album: String?
        let albumMbid: String?
        let trackMbid: String?
        let artworkUrl: String?

        func song(at index: Int, artist: CatalogArtist) -> Song {
            let duration = duration_ms.map { $0 / 1000 }
            return Song(id: "\(index)-\(id)", title: title, artist: artist.name, album: album ?? "", duration: duration, format: nil,
                        streamPath: AurralClient.previewPath(title: title, artist: artist.name, album: album, mbid: trackMbid, duration: duration),
                        artworkPath: artworkUrl, artistMBID: artist.id, albumMBID: albumMbid, trackMBID: trackMbid)
        }
    }
    let topTracks: [TopTrack]
    let similar: [ArtistCardWire]
    let releaseGroups: [ReleaseGroupWire]
    let bio: String?

    enum CodingKeys: String, CodingKey { case topTracks, similar, bio, releaseGroups = "release-groups" }
}

struct ReleaseTrackWire: Decodable {
    struct Credit: Decodable { let name: String? }
    let id: String
    let mbid: String?
    let title: String
    let trackNumber: Int?
    let discNumber: Int?
    let length: Double?
    let credits: [Credit]?

    var disc: Int { discNumber ?? 1 }
    var number: Int { trackNumber ?? 0 }

    /// The library's copy: the same recording, or the same place and title.
    func file(among files: [Track]) -> Track? {
        if let match = files.first(where: { $0.mbid != nil && $0.mbid == mbid }) { return match }
        return files.first { $0.disc == disc && $0.number == number && $0.title.lowercased() == title.lowercased() }
    }

    func song(at index: Int, on album: CatalogAlbum, file: Track?, libraryID: String?) -> Song {
        let artist = credits?.first?.name ?? album.artist, duration = file?.duration ?? length.map { $0 / 1000 }
        return Song(id: "\(index)-\(id)", title: title, artist: artist, album: album.title, duration: duration, format: file?.format, sampleRate: file?.sampleRate,
                    streamPath: file?.streamPath ?? AurralClient.previewPath(title: title, artist: artist, album: album.title, mbid: mbid, duration: duration),
                    artworkPath: album.coverPath, trackID: file?.id, albumID: file == nil ? nil : libraryID,
                    artistMBID: album.artistMBID, albumMBID: album.id, trackMBID: mbid)
    }
}

struct DownloadStateWire: Decodable {
    struct Item: Decodable { let trackName: String?; let albumMbid: String?; let status: String? }
    let tracks: [Item]
}

struct AlbumLookupWire: Decodable {
    let libraryAlbumId: String
    let status: String
    let trackCount: Int?
    let trackFileCount: Int?
}

struct AlbumStatusWire: Decodable {
    struct Counts: Decodable { let total: Int; let available: Int }
    struct Recovery: Decodable { let message: String? }
    let status: String
    let counts: Counts
    let recovery: Recovery?
    let canCancel: Bool?
}

struct PlanWire: Decodable {
    struct Rules: Decodable { let newReleases: Bool? }
    struct Release: Decodable { let id: String; let title: String; let type: String?; let releaseDate: String?; let existing: Bool? }
    struct TopTrack: Decodable { let title: String }
    struct Monitoring: Decodable { let releases: [Release]; let topTracks: [TopTrack]? }
    let rules: Rules?
    let monitoring: Monitoring

    func plan(for artist: CatalogArtist) -> DownloadPlan {
        let releases = monitoring.releases.filter { $0.existing != true }.map {
            CatalogAlbum(id: $0.id, title: $0.title, artist: artist.name, artistMBID: artist.id, releaseDate: $0.releaseDate, kind: $0.type)
        }
        return DownloadPlan(releases: releases, songCount: monitoring.topTracks?.count ?? 0, includesNewReleases: rules?.newReleases ?? false)
    }
}
