import AurralKit
import Foundation

/// The queue somebody left when the TV went to the next person, in case the
/// server didn't get it.
enum LeftOff {
    private static func file(_ id: Person.ID) -> URL {
        URL.cachesDirectory.appending(path: "LeftOff").appending(path: id.utf8.map { String(format: "%02x", $0) }.joined() + ".json")
    }

    static func keep(_ queue: SavedQueue, for id: Person.ID) {
        let file = file(id)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(queue).write(to: file, options: .atomic)
    }

    static func queue(for id: Person.ID) -> SavedQueue? {
        (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(SavedQueue.self, from: $0) }
    }

    static func forget(_ id: Person.ID) { try? FileManager.default.removeItem(at: file(id)) }
}
