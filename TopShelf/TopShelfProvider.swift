import AurralKit
import TVServices

/// The rows above the Home Screen while Aurral is in the top row of apps.
final class TopShelfProvider: TVTopShelfContentProvider {
    private let memory = ShelfMemory()
    /// Doesn't write down addresses, which have the session in them.
    private static let web = URLSession(configuration: .ephemeral)

    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        let people = Keychain.load(), memory = memory
        memory.forget(allBut: people.list.map(\.id))
        guard let person = people.current, !person.needsSignIn else { return nil }
        // Without this, tvOS stops the extension as soon as it has its rows, with
        // covers still to be kept, or the server yet to answer.
        let isDone = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Remembering the albums") { isExpired in
            if !isExpired { isDone.wait() }
        }
        let found = await memory.newest(for: person.id, patience: .seconds(3)) { await Self.ask(person) } late: { rows in
            await Self.remember(rows, person, memory)
            // Has the system ask for them again.
            TVTopShelfContentProvider.topShelfContentDidChange()
        }
        Task {
            if let found, found.isFresh { await Self.remember(found.rows, person, memory) }
            await found?.rest?.value
            isDone.signal()
        }
        guard let found else { return nil }
        let isFresh = found.isFresh
        let shelves = found.rows.map { row in
            let shelf = TVTopShelfItemCollection(items: row.albums.map { item($0, person, isFresh: isFresh) })
            shelf.title = people.list.count > 1 ? "\(row.title) · \(person.name)" : row.title
            return shelf
        }
        return shelves.isEmpty ? nil : TVTopShelfSectionedContent(sections: shelves)
    }

    private static func ask(_ person: Person) async -> [ShelfMemory.Row]? {
        guard let home = try? await person.client.home() else { return nil }
        var shown = Set<String>()
        return [("Jump back in", home.played), ("Recently added", home.newest)].compactMap { title, albums in
            let albums = Array(albums.filter { shown.insert($0.id).inserted }.prefix(10))
            return albums.isEmpty ? nil : .init(title: title, albums: albums)
        }
    }

    private static func remember(_ rows: [ShelfMemory.Row], _ person: Person, _ memory: ShelfMemory) async {
        await memory.remember(rows, for: person.id) { path in
            guard let url = person.client.sharedImageURL(path), let (data, answer) = try? await web.data(from: url),
                  (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
    }

    private func item(_ album: Album, _ person: Person, isFresh: Bool) -> TVTopShelfSectionedItem {
        let item = TVTopShelfSectionedItem(identifier: album.id)
        item.title = "\(album.title) · \(album.artist)"
        item.imageShape = .square
        // The system fetches these itself, so the session has to be in the address, or the cover.
        if let path = album.coverPath, let url = isFresh ? person.client.sharedImageURL(path) : memory.coverURL(path, for: person.id) {
            item.setImageURL(url, for: .screenScale1x)
            item.setImageURL(url, for: .screenScale2x)
        }
        // Select opens it, Play plays it.
        item.displayAction = TVTopShelfAction(url: album.link(playing: false, for: person.id))
        item.playAction = TVTopShelfAction(url: album.link(playing: true, for: person.id))
        return item
    }
}
