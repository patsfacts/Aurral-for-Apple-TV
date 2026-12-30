import AurralKit
import Foundation

/// Links into the app, such as `aurral-tv://album?id=12&title=Seamless`. The
/// Top Shelf uses them.
enum AppLink {
    case place(MainScreen.Place)
    case page(Page)
    case play(Album, from: Int)
    case control(play: Bool)
    case pickUp, moveThere, wrapped

    /// Whose album it was on the Home Screen.
    static func person(_ url: URL) -> Person.ID? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "person" }?.value
    }

    init?(_ url: URL) {
        guard url.scheme == "aurral-tv", let kind = url.host() else { return nil }
        let fields = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        let id = fields["id"] ?? "", name = fields["title"] ?? ""
        if let place = MainScreen.Place(rawValue: kind) {
            self = .place(place)
            return
        }
        switch kind {
        case "player": self = .page(.player)
        case "lyrics": self = .page(.lyrics)
        case "visualizer": self = .page(.visualizer)
        case "upnext": self = .page(.panel(.upNext))
        case "review": self = .page(.review)
        case "devices": self = .page(.devices)
        case "listening": self = .page(.listening)
        case "guess": self = .page(.guess)
        case "wrapped": self = .wrapped
        #if DEBUG
        case "pickup": self = .pickUp
        case "movethere": self = .moveThere
        case "control": self = .control(play: false)
        case "playhere": self = .control(play: true)
        #endif
        case "equalizer": self = .page(.equalizer)
        case "signalpath": self = .page(.panel(.signalPath))
        case "album" where !id.isEmpty, "play" where !id.isEmpty:
            let album = Album(id: id, title: name, artist: fields["artist"] ?? "", releaseDate: fields["date"], coverPath: fields["cover"] ?? "/api/library/albums/\(id)/cover")
            self = kind == "play" ? .play(album, from: fields["from"].flatMap(Int.init) ?? 0) : .page(.album(album))
        case "artist" where !id.isEmpty: self = .page(.artist(Artist(id: id, name: name)))
        case "playlist" where !id.isEmpty: self = .page(.playlist(Playlist(id: id, name: name, isFlow: false, songCount: 0)))
        case "find-album" where !id.isEmpty: self = .page(.catalogAlbum(CatalogAlbum(id: id, title: name, artist: fields["artist"] ?? "")))
        case "find-artist" where !id.isEmpty: self = .page(.catalogArtist(CatalogArtist(id: id, name: name)))
        default: return nil
        }
    }
}
