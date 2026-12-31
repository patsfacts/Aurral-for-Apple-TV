import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The rows above the Home Screen as they were last time, with their covers, for
/// when the server is off or slow. Each person's are kept apart.
public struct ShelfMemory: Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let title: String
        public let albums: [Album]

        public init(title: String, albums: [Album]) {
            self.title = title
            self.albums = albums
        }

        private enum Key: CodingKey { case title, albums }
        /// Only what the row needs.
        private struct Saved: Codable { let id, title, artist: String; let releaseDate, coverPath: String? }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            title = try values.decode(String.self, forKey: .title)
            albums = try values.decode([Saved].self, forKey: .albums).map { Album(id: $0.id, title: $0.title, artist: $0.artist, releaseDate: $0.releaseDate, coverPath: $0.coverPath) }
        }

        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: Key.self)
            try values.encode(title, forKey: .title)
            try values.encode(albums.map { Saved(id: $0.id, title: $0.title, artist: $0.artist, releaseDate: $0.releaseDate, coverPath: $0.coverPath) }, forKey: .albums)
        }

        /// The same albums in the same order, whatever else has changed about them.
        func looksLike(_ other: Row) -> Bool { title == other.title && albums.map(\.id) == other.albums.map(\.id) && albums.map(\.coverPath) == other.albums.map(\.coverPath) }
    }

    private let root: URL

    public init(root: URL = .cachesDirectory.appending(path: "Shelf")) { self.root = root }

    private func folder(_ person: String) -> URL { root.appending(path: Self.name(person)) }
    private static func name(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }

    public func rows(for person: String) -> [Row]? {
        guard let data = try? Data(contentsOf: folder(person).appending(path: "rows.json")) else { return nil }
        return try? JSONDecoder().decode([Row].self, from: data)
    }

    /// The cover itself, as an address. A real Apple TV doesn't let the Home Screen
    /// open files of ours, though the simulator does.
    public func coverURL(_ path: String, for person: String) -> URL? {
        guard let file = cover(path, for: person), let data = try? Data(contentsOf: file) else { return nil }
        return URL(string: "data:\(Self.type(of: data));base64," + data.base64EncodedString())
    }

    /// Servers have covers of several kinds, whatever their names say.
    static func type(of data: Data) -> String {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String)?.preferredMIMEType } ?? "image/jpeg"
    }

    /// Nil when it was never fetched, or tvOS has cleared it away.
    func cover(_ path: String, for person: String) -> URL? {
        let file = folder(person).appending(path: Self.name(path))
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Fetches the covers it doesn't have yet, and drops the ones that are no longer needed.
    public func remember(_ rows: [Row], for person: String, fetch: @Sendable (String) async -> Data?) async {
        let folder = folder(person), files = FileManager.default
        guard (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil, let data = try? JSONEncoder().encode(rows) else { return }
        try? data.write(to: folder.appending(path: "rows.json"), options: .atomic)
        let paths = rows.flatMap(\.albums).compactMap(\.coverPath)
        let wanted = Set(paths.map(Self.name) + ["rows.json"])
        for file in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where !wanted.contains(file) { try? files.removeItem(at: folder.appending(path: file)) }
        for path in paths where cover(path, for: person) == nil {
            // They may have been signed out meanwhile.
            guard let data = await fetch(path), files.fileExists(atPath: folder.path) else { continue }
            try? Self.small(data).write(to: folder.appending(path: Self.name(path)), options: .atomic)
        }
    }

    /// Twenty of these are handed over at once, so big ones are made to fit the row.
    static func small(_ data: Data) -> Data {
        guard data.count > 100_000, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return data }
        var smallest = data
        // Only the most detailed ones need more than the first.
        for (side, quality) in [(720, 0.8), (720, 0.5), (480, 0.4)] where smallest.count > 150_000 || smallest == data {
            let result = NSMutableData()
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary),
                  let target = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil) else { return smallest }
            CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(target), result.length < smallest.count { smallest = result as Data }
        }
        return smallest
    }

    /// Whoever isn't on this TV any more leaves nothing behind.
    public func forget(allBut people: [String]) {
        let kept = Set(people.map(Self.name))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where !kept.contains(name) { try? FileManager.default.removeItem(at: root.appending(path: name)) }
    }

    public struct Newest: Sendable {
        public let rows: [Row]
        public let isFresh: Bool
        /// Still waiting for the server, after which it tells `late`.
        public var rest: Task<Void, Never>?
    }

    /// Asks the server, but shows what it was last time if the answer takes longer
    /// than `patience`. The answer goes to `late` when it comes, if it's any different.
    public func newest(for person: String, patience: Duration, ask: @escaping @Sendable () async -> [Row]?, late: @escaping @Sendable ([Row]) async -> Void) async -> Newest? {
        guard let before = rows(for: person), !before.isEmpty else { return await ask().map { Newest(rows: $0, isFresh: true) } }
        let asking = Task { await ask() }
        let (answers, answer) = AsyncStream.makeStream(of: [Row]?.self)
        let clock = Task {
            try? await Task.sleep(for: patience)
            answer.yield(nil)
        }
        Task { answer.yield(await asking.value) }
        defer { clock.cancel() }
        for await rows in answers {
            if let rows { return Newest(rows: rows, isFresh: true) }
            break
        }
        let rest = Task {
            guard let rows = await asking.value, !rows.elementsEqual(before, by: { $0.looksLike($1) }) else { return }
            await late(rows)
        }
        return Newest(rows: before, isFresh: false, rest: rest)
    }
}
