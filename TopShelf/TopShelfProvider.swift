import AurralKit
import TVServices

/// The rows above the Home Screen while Aurral is in the top row of apps.
final class TopShelfProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        let people = Keychain.load()
        guard let person = people.current, !person.needsSignIn, let home = try? await person.client.home() else { return nil }
        var shown = Set<String>()
        let rows = [("Jump back in", home.played), ("Recently added", home.newest)].compactMap { title, albums -> TVTopShelfItemCollection<TVTopShelfSectionedItem>? in
            let items = albums.filter { shown.insert($0.id).inserted }.prefix(10).map { item($0, person) }
            guard !items.isEmpty else { return nil }
            let row = TVTopShelfItemCollection(items: items)
            row.title = people.list.count > 1 ? "\(title) · \(person.name)" : title
            return row
        }
        return rows.isEmpty ? nil : TVTopShelfSectionedContent(sections: rows)
    }

    private func item(_ album: Album, _ person: Person) -> TVTopShelfSectionedItem {
        let item = TVTopShelfSectionedItem(identifier: album.id)
        item.title = "\(album.title) · \(album.artist)"
        item.imageShape = .square
        // The system fetches these itself, so the session has to be in the address.
        if let path = album.coverPath, let url = person.client.sharedImageURL(path) {
            item.setImageURL(url, for: .screenScale1x)
            item.setImageURL(url, for: .screenScale2x)
        }
        // Select opens it, Play plays it.
        item.displayAction = TVTopShelfAction(url: album.link(playing: false, for: person.id))
        item.playAction = TVTopShelfAction(url: album.link(playing: true, for: person.id))
        return item
    }
}
