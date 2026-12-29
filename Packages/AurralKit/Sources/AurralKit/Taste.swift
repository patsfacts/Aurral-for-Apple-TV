import Foundation

/// The playlist or Flow a song was started from, in the terms Aurral's players
/// share. Plays from one can be left out of the listener's taste profile.
public struct ListOrigin: Hashable, Codable, Sendable {
    public let type: String
    public let id: String

    public init(type: String, id: String) {
        self.type = type
        self.id = id
    }

    /// Nil for a queue that came from anywhere else, such as an album or radio.
    init?(_ source: ConnectSource?) {
        guard let source, source.type == "playlist" || source.type == "flow" || source.type.hasSuffix("-playlist") else { return nil }
        self.init(type: source.type, id: source.id.value)
    }

    public var tasteKey: String { "\(type):\(id)" }

    /// A synced copy of one from Discover counts as the original, so leaving out
    /// either leaves out both.
    static func original(provider: String?, id: String?) -> ListOrigin? {
        guard var provider, var id, !id.isEmpty else { return nil }
        if provider == "plugin:deezer", let match = id.wholeMatch(of: /https:\/\/www\.deezer\.com\/playlist\/([1-9]\d*)(?:[?#].*)?/) {
            provider = "deezer-playlist"
            id = String(match.1)
        }
        if provider == "listenbrainz-createdfor", id.wholeMatch(of: /weekly-[a-z]+\.[0-9a-f]{16}/) == nil { return nil }
        let names = ["deezer-playlist": "deezer", "aurral-mix": "mix", "aurral-discovery": "discovery", "aurral-community": "community", "listenbrainz-createdfor": "listenbrainz"]
        return names[provider].map { ListOrigin(type: $0 + "-playlist", id: id) }
    }
}

extension Song {
    /// Exactly as Aurral writes it, or it would be a different track.
    public var tasteKey: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        // With a locale, as only that gets the last letter of a Greek word right.
        guard !artist.isEmpty, !title.isEmpty,
              let names = try? encoder.encode([artist, title].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: Locale(identifier: "en_US_POSIX")) }) else { return nil }
        return "track:" + String(decoding: names, as: UTF8.self)
    }

    public func started(from list: ListOrigin?) -> Song {
        var song = self
        song.list = list
        return song
    }
}

extension AurralClient {
    /// What this listener keeps out of their taste profile.
    public func tasteExclusions() async throws -> Set<String> { try await send("/play-events/taste-exclusions") }

    /// Only changes what later plays count for.
    public func setTasteExclusion(_ key: String, _ isExcluded: Bool) async throws {
        struct Body: Encodable { let key: String; let excluded: Bool }
        try await post("/play-events/taste-exclusions", Body(key: key, excluded: isExcluded), method: "PUT")
    }
}
