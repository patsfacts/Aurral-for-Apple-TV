import Foundation

/// What this account has been playing.
public struct Listening: Sendable {
    public enum Range: String, CaseIterable, Hashable, Sendable { case month = "30d", halfYear = "6m", all }

    public struct Entry: Identifiable, Hashable, Sendable {
        public let id: Int
        public let title: String
        public let artist: String
        public let plays: Int
        public let mbid: String?
        public let artworkPath: String?
        /// Tracks in the library only.
        public let song: Song?
    }

    public struct Share: Hashable, Sendable {
        public let name: String
        /// From 0 to 1.
        public let share: Double
    }

    public let plays: Int
    public let minutes: Double
    public let artistCount: Int
    public let trackCount: Int?
    /// The longest run of days with music.
    public let streak: Int
    /// How much of it was by artists not played before. Nil for all time.
    public let discoveries: Double?
    /// Plays by hour from Monday at midnight, 168 of them. Empty when unknown.
    public let week: [Int]
    /// Largest first.
    public let genres: [Share]
    /// Oldest first.
    public let decades: [Share]
    public let artists: [Entry]
    public let albums: [Entry]
    public let tracks: [Entry]

    /// The day, from Monday as 0, and hour with the most plays.
    public var busiest: (day: Int, hour: Int)? {
        guard let most = week.max(), most > 0, let place = week.firstIndex(of: most) else { return nil }
        return (place / 24, place % 24)
    }
}

struct PersonWire: Decodable {
    struct Artist: Decodable { let name: String, plays: Int, mbid: String?, artworkUrl: String? }
    struct Album: Decodable { let title: String, artist: String, plays: Int, mbid: String?, artworkUrl: String? }
    struct Track: Decodable { let title: String, artist: String, plays: Int, mbid: String?, artworkUrl: String?, owned: QueueTrackWire? }
    struct Genre: Decodable { let name: String, share: Double }
    struct Era: Decodable { let decade: Int, share: Double }
    struct Stats: Decodable {
        let plays: Int, minutes: Double, artists: Int
        let uniqueTracks: Int?, streakDays: Int?, discoveryRate: Double?
        let heatmap: [Int]?, genres: [Genre]?, decades: [Era]?
    }
    struct Top: Decodable { let artists: [Artist], albums: [Album], tracks: [Track], stats: Stats? }
    let topPlays: Top

    var listening: Listening {
        let top = topPlays, stats = top.stats
        return Listening(
            plays: stats?.plays ?? 0, minutes: stats?.minutes ?? 0, artistCount: stats?.artists ?? 0, trackCount: stats?.uniqueTracks,
            streak: stats?.streakDays ?? 0, discoveries: stats?.discoveryRate, week: stats?.heatmap?.count == 168 ? stats!.heatmap! : [],
            genres: (stats?.genres ?? []).filter { $0.share > 0 }.sorted { $0.share > $1.share }.map { .init(name: $0.name, share: $0.share) },
            decades: (stats?.decades ?? []).sorted { $0.decade < $1.decade }.map { .init(name: "\($0.decade)s", share: $0.share) },
            artists: top.artists.enumerated().map { .init(id: $0, title: $1.name, artist: "", plays: $1.plays, mbid: $1.mbid, artworkPath: $1.artworkUrl, song: nil) },
            albums: top.albums.enumerated().map { .init(id: $0, title: $1.title, artist: $1.artist, plays: $1.plays, mbid: $1.mbid, artworkPath: $1.artworkUrl, song: nil) },
            tracks: top.tracks.enumerated().map { .init(id: $0, title: $1.title, artist: $1.artist, plays: $1.plays, mbid: $1.mbid, artworkPath: $1.owned?.artworkUrl ?? $1.artworkUrl, song: $1.owned?.song) }
        )
    }
}

extension AurralClient {
    public func listening(by username: String, over range: Listening.Range) async throws -> Listening {
        let wire: PersonWire = try await send("/people/\(encoded(username))", query: ["range": range.rawValue])
        return wire.listening
    }
}
