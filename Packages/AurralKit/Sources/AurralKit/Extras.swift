import Foundation

/// Who made an album, and what it's built from.
public struct AlbumCredits: Hashable, Sendable {
    public struct Group: Identifiable, Hashable, Sendable {
        public let title: String
        public let people: [CatalogArtist]
        public var id: String { title }
    }
    public struct Connection: Identifiable, Hashable, Sendable {
        public let title: String
        public let songs: [String]
        public var id: String { title }
    }
    public let groups: [Group]
    public let connections: [Connection]
    public var isEmpty: Bool { groups.isEmpty && connections.isEmpty }
}

/// A concert.
public struct Show: Identifiable, Hashable, Sendable, Decodable {
    public var id: String { key.value }
    let key: ConnectID
    /// Only for lists that mix artists.
    public let artistNames: [String]?
    public let date: String?
    public let dateTime: String?
    public let venueName: String?
    public let city: String?
    public let region: String?
    public let country: String?
    public let url: String?
    enum CodingKeys: String, CodingKey { case key = "id", artistNames, date, dateTime, venueName, city, region, country, url, distance, near }

    /// In miles, when the server knows where the listener is.
    public let distance: Double?
    public let near: Bool?

    public var day: Date? {
        let parts = (date ?? dateTime ?? "").prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
    public var artists: String? { artistNames.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") } }
    public var place: String { [city, region ?? country].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ") }
    /// Web pages only.
    public var tickets: URL? { url.flatMap(URL.init).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil } }
}

struct AlbumCreditsWire: Decodable {
    struct Credit: Decodable { let role: String?; let artistId: String?; let artistName: String? }
    struct Target: Decodable { let recordingId: String?; let title: String?; let artistName: String? }
    struct Relations: Decodable { let samples: [Target]?; let sampledBy: [Target]?; let remixOf: [Target]? }
    let recordingCredits: [String: [Credit]]?
    let recordingRelations: [String: Relations]?

    private static let roles: [(String, Set<String>)] = [
        ("Produced by", ["producer", "co-producer", "executive producer"]), ("Written by", ["writer", "composer", "lyricist", "arranger"]),
        ("Mixed & mastered", ["mix", "mastering"]), ("Engineered by", ["recording", "engineer"]),
    ]

    var credits: AlbumCredits {
        let all = (recordingCredits ?? [:]).values.flatMap { $0 }
        let groups = Self.roles.compactMap { title, roles -> AlbumCredits.Group? in
            var songs: [String: (person: CatalogArtist, count: Int)] = [:]
            for credit in all where credit.role.map(roles.contains) == true {
                guard let id = credit.artistId, let name = credit.artistName, !name.isEmpty else { continue }
                songs[id] = (CatalogArtist(id: id, name: name), (songs[id]?.count ?? 0) + 1)
            }
            // Whoever did the most comes first.
            let people = songs.values.sorted { ($1.count, $0.person.name) < ($0.count, $1.person.name) }.map(\.person)
            return people.isEmpty ? nil : .init(title: title, people: people)
        }
        let relations = Array((recordingRelations ?? [:]).values)
        func songs(_ title: String, _ field: KeyPath<Relations, [Target]?>) -> AlbumCredits.Connection? {
            var seen = Set<String>()
            let names = relations.flatMap { $0[keyPath: field] ?? [] }.compactMap { target -> String? in
                guard let title = target.title, seen.insert(target.recordingId ?? title).inserted else { return nil }
                return title + (target.artistName.map { " by \($0)" } ?? "")
            }.sorted()
            return names.isEmpty ? nil : .init(title: title, songs: names)
        }
        return AlbumCredits(groups: groups, connections: [songs("Samples", \.samples), songs("Sampled by", \.sampledBy), songs("Remixes", \.remixOf)].compactMap { $0 })
    }
}

extension AurralClient {
    public func credits(albumMBID id: String) async throws -> AlbumCredits {
        let wire: AlbumCreditsWire = try await send("/artists/release-group/\(id)", timeout: 60)
        return wire.credits
    }

    public func shows(artistMBID id: String) async throws -> [Show] {
        struct Response: Decodable { let shows: [Show] }
        let response: Response = try await send("/artists/\(id)/shows", timeout: 60)
        return response.shows
    }

    /// Around where the listener last told Aurral they are.
    public func nearbyShows() async throws -> [Show] {
        struct Response: Decodable { let shows: [Show] }
        let response: Response = try await send("/discover/nearby-shows", timeout: 60)
        return response.shows
    }
}
