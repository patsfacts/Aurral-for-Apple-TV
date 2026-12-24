import Foundation

/// The library's albums from ten years.
public struct Decade: Identifiable, Hashable, Sendable {
    /// Its first year, such as 1990.
    public let year: Int
    /// Oldest first.
    public let albums: [Album]
    public var id: Int { year }
    public var name: String { "\(year)s" }

    /// Year by year, leaving out the ones with nothing.
    public var years: [(year: Int, albums: [Album])] {
        Dictionary(grouping: albums) { $0.releaseYear ?? year }.map { ($0.key, $0.value) }.sorted { $0.year < $1.year }
    }

    /// Newest first. Albums without a believable year are left out.
    static func all(_ albums: [Album]) -> [Decade] {
        Dictionary(grouping: albums.filter { $0.releaseYear != nil }) { $0.releaseYear! / 10 * 10 }
            .map { Decade(year: $0.key, albums: $0.value.sorted { ($0.releaseDate ?? "", $0.title) < ($1.releaseDate ?? "", $1.title) }) }
            .sorted { $0.year > $1.year }
    }

    // A few hundred albums are a lot to compare each time a page opens.
    public static func == (a: Decade, b: Decade) -> Bool { a.year == b.year && a.albums.count == b.albums.count }
    public func hash(into hasher: inout Hasher) { hasher.combine(year) }
}

extension Album {
    var releaseYear: Int? { year.flatMap(Int.init).flatMap { (1900...2100).contains($0) ? $0 : nil } }
}

extension AurralClient {
    /// The server can't list a decade, so this reads every album's year, a few
    /// pages at a time.
    public func decades() async throws -> [Decade] {
        let size = 100, first = try await albums(sort: .released, pageSize: size)
        var pages = [1: first.items]
        let last = min(100, (first.total + size - 1) / size)
        for start in stride(from: 2, through: max(1, last), by: 4) {
            try await withThrowingTaskGroup(of: (Int, [Album]).self) { group in
                for page in start...min(start + 3, last) { group.addTask { (page, try await albums(sort: .released, page: page, pageSize: size).items) } }
                for try await (page, albums) in group { pages[page] = albums }
            }
        }
        return Decade.all(pages.values.flatMap { $0 })
    }

    /// Songs from a few of these albums, mixed up.
    public func mix(of albums: [Album]) async throws -> [Song] {
        let chosen = albums.shuffled().prefix(16)
        var songs: [Song] = []
        for start in stride(from: 0, to: chosen.count, by: 4) {
            try await withThrowingTaskGroup(of: [Song].self) { group in
                for album in chosen.dropFirst(start).prefix(4) { group.addTask { try await tracks(albumID: album.id).map { $0.song(on: album) } } }
                for try await more in group { songs += more.filter(\.isPlayable) }
            }
        }
        return songs.shuffled()
    }
}
