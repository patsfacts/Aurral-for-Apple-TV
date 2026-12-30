import Foundation

public struct Bootstrap: Decodable, Sendable {
    public struct API: Decodable, Sendable {
        public let version: Int
        public let features: [String]
    }
    public let status: String
    public let appVersion: String?
    public let onboardingRequired: Bool?
    public let api: API?
    let oidcEnabled: Bool?
    let oidcOnly: Bool?
    let googleLoginEnabled: Bool?
    let hubSignInEnabled: Bool?

    /// The first with everything the app asks for.
    public static let fullVersion = "3.5.0"
    /// Its version, when some of the app won't work with it. Nil when it's new
    /// enough, or doesn't say, as when somebody runs it from source.
    public var oldVersion: String? {
        guard let appVersion, let number = appVersion.prefixMatch(of: /v?(\d+\.\d+\.\d+)/)?.1 else { return nil }
        return number.compare(Self.fullVersion, options: .numeric) == .orderedAscending ? String(number) : nil
    }

    /// People can sign in to this server without a password of its own.
    var hasOtherSignIn: Bool { [oidcEnabled, googleLoginEnabled, hubSignInEnabled].contains(true) }
}

public struct User: Codable, Hashable, Sendable {
    public let id: Int
    public let username: String
}

public struct Session: Codable, Hashable, Sendable {
    public let server: ServerAddress
    public let token: String
    public let user: User

    public init(server: ServerAddress, token: String, user: User) {
        self.server = server
        self.token = token
        self.user = user
    }
}

public struct Album: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let releaseDate: String?
    public let coverPath: String?
    public let artistID: String?
    public let mbid: String?
    public let favoriteID: String?
    public let isFavorite: Bool

    public init(id: String, title: String, artist: String, releaseDate: String?, coverPath: String?, artistID: String? = nil,
                mbid: String? = nil, favoriteID: String? = nil, isFavorite: Bool = false) {
        self.id = id
        self.title = title
        self.artist = artist
        self.releaseDate = releaseDate
        self.coverPath = coverPath
        self.artistID = artistID
        self.mbid = mbid
        self.favoriteID = favoriteID
        self.isFavorite = isFavorite
    }

    public var year: String? {
        guard let releaseDate, releaseDate.count >= 4 else { return nil }
        return String(releaseDate.prefix(4))
    }
}

public struct Track: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let disc: Int
    public let number: Int
    public let duration: Double?
    /// The file's container, such as `flac`.
    public let format: String?
    public let sampleRate: Double?
    /// Relative to `/api`. Nil when the server has no file for the track.
    public let streamPath: String?
    public let mbid: String?

    public var isPlayable: Bool { streamPath != nil }

    public func song(on album: Album) -> Song {
        Song(id: id, title: title, artist: artist.isEmpty ? album.artist : artist, album: album.title, duration: duration, format: format,
             sampleRate: sampleRate, streamPath: streamPath, artworkPath: album.coverPath, trackID: id, albumID: album.id,
             artistID: artist.isEmpty || artist == album.artist ? album.artistID : nil, albumMBID: album.mbid, trackMBID: mbid)
    }
}

public struct Page<Item: Sendable>: Sendable {
    public let items: [Item]
    public let total: Int
    public let hasMore: Bool
}

public enum LibrarySort: String, CaseIterable, Sendable, Identifiable {
    // The server's "asc" means newest or most first for every order but name
    // and artist, so all of these are sent ascending.
    case newest, name, artist, played, plays, released, random
    public var id: Self { self }
}

/// Only part of the library. The server takes one of these at a time.
public enum LibraryStatus: String, CaseIterable, Sendable, Identifiable {
    /// For an artist, missing means that one of their albums misses some tracks.
    case monitored, unmonitored, missing
    public var id: Self { self }
}

// MARK: - Wire format

/// Library ids arrive as numbers or strings.
struct FlexibleID: Decodable, Equatable {
    let value: String
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) {
            value = String(number)
        } else {
            value = try container.decode(String.self)
        }
    }
}

/// A number the server may send as a string, or as something else entirely.
struct FlexibleNumber: Decodable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = (try? container.decode(Double.self))
            ?? (try? container.decode(String.self)).flatMap(Double.init)
    }
}

struct LibraryPageWire: Decodable {
    let total: Int?
    let hasMore: Bool?
    let artists: [ArtistWire]?
    let albums: [AlbumWire]?
    let tracks: [TrackWire]?
}

struct AlbumWire: Decodable {
    let id: FlexibleID
    let title: String?
    let albumArtist: String?
    let releaseDate: String?
    let coverUrl: String?
    let artistId: FlexibleID?
    let releaseGroupMbid: String?
    let mbid: String?
    let identityKey: String?
    let userFavorite: Bool?

    var album: Album {
        Album(id: id.value, title: title ?? "Untitled", artist: albumArtist ?? "",
              releaseDate: releaseDate, coverPath: coverUrl, artistID: artistId?.value, mbid: releaseGroupMbid ?? mbid,
              favoriteID: AurralKit.favoriteID("album", identityKey), isFavorite: userFavorite ?? false)
    }
}

struct TrackWire: Decodable {
    struct Placement: Decodable {
        let albumId: FlexibleID
        let discNumber: Int?
        let trackNumber: Int?
    }
    struct Quality: Decodable {
        let sampleRate: FlexibleNumber?
    }
    struct File: Decodable {
        let albumId: FlexibleID?
        let format: String?
        let durationMs: Double?
        let quality: Quality?
        let available: Bool?
    }
    let id: FlexibleID
    let title: String?
    let artistName: String?
    let mbid: String?
    let albums: [Placement]?
    let files: [File]?

    /// A track can sit on several albums, so its position and file are the
    /// ones for `albumID`.
    func track(on albumID: String) -> Track {
        let placement = albums?.first { $0.albumId.value == albumID }
        let playable = (files ?? []).filter { $0.available == true }
        let file = playable.first { $0.albumId?.value == albumID }
            ?? playable.first { $0.albumId == nil }
        return Track(
            id: id.value,
            title: title ?? "Untitled",
            artist: artistName ?? "",
            disc: placement?.discNumber ?? 1,
            number: placement?.trackNumber ?? 0,
            duration: file?.durationMs.map { $0 / 1000 },
            format: file?.format?.lowercased(),
            sampleRate: file?.quality?.sampleRate?.value.flatMap { $0 > 0 ? $0 : nil },
            streamPath: file == nil ? nil : "/library/stream/\(albumID)/\(id.value)",
            mbid: mbid
        )
    }
}
