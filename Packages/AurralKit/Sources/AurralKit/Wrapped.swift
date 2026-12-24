import Foundation

/// A year of listening, which Aurral puts together every December.
public struct Wrapped: Hashable, Sendable, Decodable {
    public let year: Int
    /// Still being put together. Ask again in a few seconds.
    public let building: Bool
    public let bannerHidden: Bool
    public let error: String?
    public let summary: Recap?

    public struct Recap: Hashable, Sendable, Decodable {
        public let year: Int
        public let totalPlays: Int
        /// Nil when the plays came without lengths.
        public let minutes: Double?
        public let uniqueArtists: Int
        public let uniqueSongs: Int
        public let uniqueAlbums: Int
        public let activeDays: Int
        public let longestStreak: Streak?
        public let topArtists: [Entry]
        public let topSongs: [Entry]
        public let topAlbums: [Entry]
        public let topGenres: [Genre]
        public let busiestDay: Day?
        public let months: [Month]
        /// Plays started in each hour, from midnight.
        public let hours: [Int]
        /// One for each day so far, from January 1. Above zero when there was music.
        public let calendar: [Int]
    }

    public struct Entry: Hashable, Sendable, Decodable, Identifiable {
        public let key: String
        public let name: String
        public let artist: String
        public let album: String?
        public let plays: Int
        public let minutes: Double
        /// Milliseconds since 1970.
        public let firstPlayedAt: Double
        public let artwork: String?
        /// Such as `#a1b2c3`, from the cover.
        public let color: String?
        public let preview: String?
        let libraryTrackId: ConnectID?
        let libraryAlbumId: ConnectID?
        /// Albums only: how many of its songs were played.
        public let songs: Int?
        public var id: String { key }
        public var firstPlayed: Date { Date(timeIntervalSince1970: firstPlayedAt / 1000) }
    }

    public struct Streak: Hashable, Sendable, Decodable { public let days: Int; public let start: String; public let end: String }
    public struct Genre: Hashable, Sendable, Decodable { public let name: String; public let plays: Int }
    public struct Leader: Hashable, Sendable, Decodable { public let name: String; public let artist: String; public let plays: Int }
    public struct Day: Hashable, Sendable, Decodable { public let date: String; public let plays: Int; public let topSong: Leader? }
    public struct Month: Hashable, Sendable, Decodable { public let month: String; public let plays: Int; public let topArtist: Leader? }
}

extension Wrapped.Recap {
    /// One color for each page, no two alike, as Aurral picks them.
    public var palette: [String] {
        var chosen: [(name: String, parts: [Int])] = []
        for color in (topAlbums + topSongs.prefix(5) + topArtists).compactMap(\.color) {
            guard let parts = Self.channels(color) else { continue }
            if chosen.allSatisfy({ zip($0.parts, parts).map { abs($0 - $1) }.reduce(0, +) > 90 }) { chosen.append((color, parts)) }
        }
        return chosen.map(\.name)
    }

    public static func channels(_ hex: String) -> [Int]? {
        let digits = hex.trimmingPrefix("#")
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        return [value >> 16, value >> 8 & 255, value & 255]
    }

    public func covers(_ count: Int) -> [String] {
        var seen = Set<String>()
        return Array((topAlbums + topSongs + topArtists).compactMap(\.artwork).filter { seen.insert($0).inserted }.prefix(count))
    }

    /// Songs to hear while reading: the ones the pages are about come first.
    public func soundtrack(for page: String) -> Wrapped.Entry? {
        let playable = topSongs.filter(\.isPlayable)
        func same(_ a: String?, _ b: String) -> Bool { a?.lowercased() == b.lowercased() }
        return switch page {
        case "song": playable.first { $0 == topSongs.first }
        case "artist": topArtists.first.flatMap { top in playable.first { same($0.artist, top.name) } }
        case "album": topAlbums.first.flatMap { top in playable.first { same($0.album, top.name) && same($0.artist, top.artist) } }
        default: nil
        }
    }

    public var songs: [Song] {
        topSongs.map { song in
            Song(id: song.key, title: song.name, artist: song.artist, album: song.album ?? "", duration: nil, format: nil,
                 streamPath: song.libraryPath ?? AurralClient.previewPath(title: song.name, artist: song.artist, album: song.album, mbid: nil, duration: nil),
                 artworkPath: song.artwork, trackID: song.libraryTrackId?.value, albumID: song.libraryAlbumId?.value)
        }
    }
}

extension Wrapped.Entry {
    var libraryPath: String? {
        guard let track = libraryTrackId?.value, let album = libraryAlbumId?.value else { return nil }
        return "/library/stream/\(encoded(album))/\(encoded(track))"
    }
    public var isPlayable: Bool { preview != nil || libraryPath != nil }
}

extension AurralClient {
    private static var timeZone: [String: String] { ["timeZone": TimeZone.current.identifier] }

    /// Nil outside December, and on servers without it.
    public func wrapped() async throws -> Wrapped? {
        do {
            return try await send("/wrapped", query: Self.timeZone)
        } catch AurralError.server(status: 404, _) {
            return nil
        }
    }

    /// Makes a playlist of the year's top songs. Returns how many were saved.
    public func saveWrappedPlaylist() async throws -> Int {
        struct Saved: Decodable { let trackCount: Int? }
        let saved: Saved = try await send("/wrapped/playlist", method: "POST", body: JSONEncoder().encode(Self.timeZone))
        return saved.trackCount ?? 0
    }

    /// For playing in the background, outside the queue.
    public func soundtrackURL(_ song: Wrapped.Entry) -> URL? {
        if let path = song.libraryPath { return playerURL(path, format: nil) }
        guard let preview = song.preview else { return nil }
        if preview.hasPrefix("http") { return URL(string: preview) }
        return playerURL(preview.hasPrefix("/api/") ? String(preview.dropFirst(4)) : preview, format: nil)
    }
}
