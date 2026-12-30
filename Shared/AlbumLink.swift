import AurralKit
import Foundation

extension Album {
    /// Opens the album in the app, or plays it straight away. `AppLink` reads these.
    func link(playing: Bool, for person: Person.ID) -> URL {
        var parts = URLComponents()
        parts.scheme = "aurral-tv"
        parts.host = playing ? "play" : "album"
        parts.queryItems = [("id", id), ("title", title), ("artist", artist), ("date", releaseDate), ("cover", coverPath), ("person", person)]
            .compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        return parts.url!
    }
}
