import Foundation

/// An Aurral server's origin, from whatever the user typed.
public struct ServerAddress: Hashable, Sendable, Codable {
    public let url: URL

    /// Accepts `192.168.0.10:3001`, `music.example.com/` and full URLs. Without
    /// a scheme, a bare IP, `localhost` or `.local` name gets http, and any
    /// other host gets https. See `candidates` for names that could be either.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            let host = text.prefix { $0 != ":" && $0 != "/" }.lowercased()
            text = (Self.isLocal(host) ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty
        else { return nil }
        parts.scheme = scheme
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        // The app adds its own.
        if parts.percentEncodedPath.hasSuffix("/api") { parts.percentEncodedPath.removeLast(4) }
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        guard let url = parts.url else { return nil }
        self.url = url
    }

    /// What to try, in order. A home network's own names say nothing about
    /// http or https, so those get both, and https goes first. A public address is
    /// never tried over http by itself, as that could send a password unencrypted.
    public static func candidates(_ text: String) -> [ServerAddress] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = text.prefix { $0 != ":" && $0 != "/" }.lowercased()
        let isHome = [".lan", ".home", ".home.arpa", ".internal", ".ts.net"].contains { host.hasSuffix($0) }
        guard isHome, !text.contains("://") else { return [ServerAddress(text)].compactMap { $0 } }
        return ["https://", "http://"].compactMap { ServerAddress($0 + text) }
    }

    private static func isLocal(_ host: String) -> Bool {
        host == "localhost" || host.hasSuffix(".local") || !host.contains(".")
            || host.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// Resolves a server-relative path such as an album's `coverUrl`. Returns
    /// nil for another host, so the session token is never sent elsewhere.
    public func resolve(_ path: String) -> URL? {
        guard path.hasPrefix("/"), !path.hasPrefix("//") else { return nil }
        return URL(string: url.absoluteString + path)
    }
}
