import Foundation

public enum AurralError: Error, Equatable, LocalizedError {
    case unreachable
    case notAurral
    /// The address redirects to an Aurral server on this other host, which was
    /// found out before the password was sent. Holds what to type to go there.
    case leadsElsewhere(String)
    /// The address goes from https to http, which the listener has to choose
    /// themselves. Holds what to type for that.
    case switchesToHTTP(String)
    case unsupportedVersion(Int?)
    case notSetUp
    case wrongCredentials
    /// The same, on a server where the listener may never have had a password.
    case wrongCredentialsOrNone
    case passwordsAreOff
    case sessionExpired
    case server(status: Int, message: String?)

    public var errorDescription: String? {
        switch self {
        case .unreachable: "Couldn’t reach the server. Check the address and that Aurral is running."
        case .notAurral: "That address answered, but it isn’t an Aurral server."
        case .leadsElsewhere(let host): "This address leads to \(host), so your password wasn’t sent. If that’s your server, enter it as the address."
        case .switchesToHTTP(let address): "This server switches to http, where others could read your password, so it wasn’t sent. To sign in anyway, enter \(address) as the address."
        case .unsupportedVersion: "This app needs a newer version of Aurral on your server."
        case .notSetUp: "This server hasn’t been set up yet. Finish setup in a browser first."
        case .wrongCredentials: "That username or password isn’t right."
        case .wrongCredentialsOrNone: "That username or password isn’t right. If you usually sign in another way, first set a password in Aurral on the web, under Settings, Profile."
        case .passwordsAreOff: "This server only allows single sign-on, which this app can’t do yet."
        case .sessionExpired: "You’ve been signed out. Sign in again."
        case .server(let status, let message): message ?? "The server had a problem (\(status))."
        }
    }
}

extension AurralError {
    /// The server is only saying "not now", so the same thing can work later.
    public var isTemporary: Bool {
        if case .server(408, _) = self { return true }
        if case .server(429, _) = self { return true }
        return false
    }

    /// The server is away, or says it's not ready. It can take any time to be back.
    public var isOutage: Bool {
        switch self {
        case .unreachable, .server(502...504, _): true
        default: isTemporary
        }
    }

    /// Something went wrong on the server, which may not happen again.
    public var isHiccup: Bool {
        if case .server(500..., _) = self { return !isOutage }
        return false
    }
}

public struct AurralClient: Sendable {
    public static let apiVersion = 2

    public let server: ServerAddress
    public let token: String?
    let urlSession: URLSession

    public init(server: ServerAddress, token: String? = nil, urlSession: URLSession = .shared) {
        self.server = server
        self.token = token
        self.urlSession = urlSession
    }

    // MARK: Connecting

    /// Checks that the address is an Aurral server this app can talk to.
    public func connect() async throws -> Bootstrap { try await look().about }

    /// Finds the server somebody typed the address of, before any password is
    /// sent. The client that comes back has the address the server really uses.
    public static func find(_ address: String, urlSession: URLSession = .shared) async throws -> (client: AurralClient, about: Bootstrap) {
        let candidates = ServerAddress.candidates(address)
        var problem = AurralError.unreachable
        for (index, server) in candidates.enumerated() {
            do {
                let isLast = index == candidates.count - 1
                let (about, url) = try await AurralClient(server: server, urlSession: urlSession).look(timeout: isLast ? 10 : 5)
                return (AurralClient(server: try server.moved(to: url), urlSession: urlSession), about)
            } catch AurralError.unreachable {
            } catch AurralError.switchesToHTTP(let address) {
                // If http is next, that's where this goes anyway.
                problem = .switchesToHTTP(address)
            } catch let error as AurralError {
                switch error {
                // Aurral answers this check without a session, so it's something else that wants one.
                case .notAurral, .sessionExpired: problem = .notAurral
                case .server(let status, _): problem = error.isTemporary || status >= 500 ? error : .notAurral
                // It's Aurral, so there's no need to look further.
                default: throw error
                }
            }
        }
        throw problem
    }

    /// Also says where the answer came from in the end.
    private func look(timeout: TimeInterval = 10) async throws -> (about: Bootstrap, url: URL?) {
        let bootstrap: Bootstrap, url: URL?
        do {
            let (data, response) = try await answer(to: request(ServerAddress.check, timeout: timeout))
            bootstrap = try JSONDecoder().decode(Bootstrap.self, from: data)
            url = response.url
        } catch is DecodingError {
            throw AurralError.notAurral
        } catch AurralError.server(status: 404, _) {
            throw AurralError.notAurral
        }
        guard bootstrap.api?.version == Self.apiVersion else {
            throw AurralError.unsupportedVersion(bootstrap.api?.version)
        }
        if bootstrap.onboardingRequired == true { throw AurralError.notSetUp }
        return (bootstrap, url)
    }

    /// `about` is what `connect` returned, which says how people sign in there.
    public func signIn(username: String, password: String, to about: Bootstrap? = nil) async throws -> Session {
        if about?.oidcOnly == true { throw AurralError.passwordsAreOff }
        struct Response: Decodable {
            let token: String
            let user: User
        }
        do {
            let body = try JSONEncoder().encode(["username": username, "password": password])
            // `find` has followed any redirect. Following one here could hand the password to somebody else.
            let data = try await answer(to: request("/auth/login", method: "POST", body: body), delegate: StaysPut()).data
            let response = try JSONDecoder().decode(Response.self, from: data)
            return Session(server: server, token: response.token, user: response.user)
        } catch AurralError.sessionExpired {
            // A 401 here is about the password, not a session.
            throw about?.hasOtherSignIn == true ? AurralError.wrongCredentialsOrNone : AurralError.wrongCredentials
        }
    }

    public func signOut() async throws {
        _ = try await data(for: request("/auth/logout", method: "POST", body: nil))
    }

    // MARK: Library

    func libraryPage(_ kind: String, sort: LibrarySort, page: Int, pageSize: Int, artistID: String? = nil,
                     genre: String? = nil, favoritesOnly: Bool = false, status: LibraryStatus? = nil, isReversed: Bool = false) async throws -> LibraryPageWire {
        var query = ["kind": kind, "sort": sort.rawValue, "direction": isReversed ? "desc" : "asc",
                     "availableOnly": "true", "page": String(page), "pageSize": String(pageSize)]
        if let artistID { query["artistId"] = artistID }
        if let genre { query["genre"] = genre }
        if favoritesOnly { query["favorite"] = "true" }
        if let status { query["status"] = status.rawValue }
        return try await send("/library", query: query)
    }

    public func albums(sort: LibrarySort, page: Int = 1, pageSize: Int = 60, artistID: String? = nil,
                       genre: String? = nil, favoritesOnly: Bool = false, status: LibraryStatus? = nil, isReversed: Bool = false) async throws -> Page<Album> {
        let wire = try await libraryPage("albums", sort: sort, page: page, pageSize: pageSize, artistID: artistID, genre: genre, favoritesOnly: favoritesOnly,
                                         status: status, isReversed: isReversed)
        let albums = (wire.albums ?? []).map(\.album)
        return Page(items: albums, total: wire.total ?? albums.count, hasMore: wire.hasMore ?? false)
    }

    /// Every track on the album in playing order, including ones with no file.
    public func tracks(albumID: String) async throws -> [Track] {
        var tracks: [Track] = []
        var page = 1
        while true {
            let wire: LibraryPageWire = try await send("/library", query: [
                "kind": "tracks", "source": "all", "availableOnly": "false",
                "albumId": albumID, "page": String(page), "pageSize": "100",
            ])
            let items = wire.tracks ?? []
            tracks += items.map { $0.track(on: albumID) }
            guard wire.hasMore == true, !items.isEmpty else { break }
            page += 1
        }
        return tracks.sorted { ($0.disc, $0.number) < ($1.disc, $1.number) }
    }

    /// Nil when Aurral finds none. It reads the file's own lyrics first, then
    /// asks LRCLIB, so this can take a few seconds.
    public func lyrics(for song: Song) async throws -> Lyrics? {
        let query = Self.lyricsQuery(for: song)
        let wire: LyricsWire = try await send("/lyrics", query: query)
        return wire.lyrics.flatMap(Lyrics.init)
    }

    static func lyricsQuery(for song: Song) -> [String: String] {
        var query = ["title": song.title, "artist": song.artist]
        if !song.album.isEmpty { query["album"] = song.album }
        if let duration = song.duration { query["durationMs"] = String(Int(duration * 1000)) }
        if let albumID = song.albumID, let trackID = song.trackID {
            query["libraryAlbumId"] = albumID
            query["libraryTrackId"] = trackID
        }
        return query
    }

    // MARK: Media

    /// Formats Apple's decoders don't read. Aurral turns these into FLAC on request.
    private static let undecodable: Set = ["ogg", "oga", "opus", "wma", "ape", "wv", "dsf", "dff", "mka", "webm"]

    /// The whole file, authenticated by header: the original when it can be
    /// decoded here, otherwise a FLAC made from it.
    public func file(_ streamPath: String, format: String?) -> (request: URLRequest, fileExtension: String) {
        if let format, Self.undecodable.contains(format) {
            return (request(streamPath, query: ["format": "flac"], timeout: 120), "flac")
        }
        // A preview may have to be found first.
        return (request(streamPath, timeout: streamPath.hasPrefix("/library/") ? 30 : 60), format ?? "audio")
    }

    /// For AVPlayer, which takes a URL rather than a request, so the token goes
    /// in the query. FLAC is asked for as MP4: Aurral rewraps it without
    /// re-encoding, and AVPlayer seeks that accurately.
    public func playerURL(_ streamPath: String, format: String?) -> URL {
        var query = ["token": token ?? ""]
        if format == "flac" { query["format"] = "mp4" }
        if let format, Self.undecodable.contains(format) { query["format"] = "flac" }
        return url(streamPath, query: query)
    }

    /// Some of Discover's pictures come straight from the web. Those are
    /// fetched without the session.
    public func imageRequest(_ path: String) -> URLRequest? {
        if path.hasPrefix("https://"), !path.hasPrefix(server.url.absoluteString + "/") {
            return URL(string: path).map { URLRequest(url: $0, timeoutInterval: 30) }
        }
        guard let url = server.resolve(path) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 30)
        authorize(&request)
        return request
    }

    /// For the system to fetch, which can't be given a header.
    public func sharedImageURL(_ path: String) -> URL? {
        guard path.hasPrefix("/api/") else { return path.hasPrefix("https://") ? URL(string: path) : nil }
        return url(String(path.dropFirst(4)), query: ["token": token ?? ""])
    }

    // MARK: Plumbing

    private func url(_ path: String, query: [String: String] = [:]) -> URL {
        var parts = URLComponents(string: server.url.absoluteString + "/api" + path)!
        if !query.isEmpty {
            parts.queryItems = (parts.queryItems ?? []) + query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // URLComponents leaves "+" alone, and servers read it as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return parts.url!
    }

    private func authorize(_ request: inout URLRequest) {
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    }

    private func request(_ path: String, method: String = "GET", query: [String: String] = [:],
                         body: Data? = nil, timeout: TimeInterval = 30) -> URLRequest {
        var request = URLRequest(url: url(path, query: query), timeoutInterval: timeout)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        authorize(&request)
        return request
    }

    func post(_ path: String, _ body: some Encodable, method: String = "POST", timeout: TimeInterval = 30) async throws {
        _ = try await data(for: request(path, method: method, body: JSONEncoder().encode(body), timeout: timeout))
    }

    func send<Response: Decodable>(_ path: String, method: String = "GET", query: [String: String] = [:],
                                           body: Data? = nil, timeout: TimeInterval = 30) async throws -> Response {
        let data = try await data(for: request(path, method: method, query: query, body: body, timeout: timeout))
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private func data(for request: URLRequest) async throws -> Data { try await answer(to: request).data }

    private func answer(to request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (data: Data, response: HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request, delegate: delegate)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw AurralError.unreachable
        }
        guard let response = response as? HTTPURLResponse else { throw AurralError.notAurral }
        let status = response.statusCode
        switch status {
        case 200..<300: return (data, response)
        case 401: throw AurralError.sessionExpired
        default:
            struct Failure: Decodable { let error: String?; let message: String? }
            let failure = try? JSONDecoder().decode(Failure.self, from: data)
            throw AurralError.server(status: status, message: failure?.message ?? failure?.error)
        }
    }
}

/// Takes a redirect as the answer, instead of following it.
private final class StaysPut: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}

extension ServerAddress {
    static let check = "/health/bootstrap"

    /// The address to use after a look at `check` ended up at `url`, as when a
    /// proxy sends http on to https.
    func moved(to url: URL?) throws -> ServerAddress {
        guard let url, let host = Self.host(url) else { return self }
        guard host == Self.host(self.url) else { throw AurralError.leadsElsewhere(Self.typed(url)) }
        if self.url.scheme == "https", url.scheme != "https" { throw AurralError.switchesToHTTP(Self.typed(url, always: true)) }
        guard let folder = Self.folder(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return self }
        parts.percentEncodedPath = folder
        return parts.string.flatMap(ServerAddress.init) ?? self
    }

    /// Always spelled the same. `URL` itself has two ways to write "bücher".
    private static func host(_ url: URL) -> String? { URLComponents(url: url, resolvingAgainstBaseURL: false)?.encodedHost?.lowercased() }

    /// Where on its host the server lives, given the address of `check` there. It
    /// stays as encoded as it was. Nil when the address is something else.
    private static func folder(_ url: URL) -> String? {
        let path = url.path(percentEncoded: true), end = "/api" + check
        return path.hasSuffix(end) ? String(path.dropLast(end.count)) : nil
    }

    /// Longer than this and a message with it doesn't fit in four lines.
    private static let mostTyped = 100

    /// The least somebody has to type to reach this server. Letters from other
    /// alphabets stay encoded, so a lookalike can't pass for their server.
    /// `always` includes http or https even if the app would work it out.
    static func typed(_ url: URL, always: Bool = false) -> String {
        let scheme = url.scheme ?? "https", usual = scheme == "http" ? 80 : 443
        let port = url.port.flatMap { $0 == usual ? nil : ":\($0)" } ?? ""
        func address(_ folder: String) -> String {
            let name = (host(url) ?? "") + port + folder, whole = "\(scheme)://\(name)"
            return !always && candidates(name).first?.url.absoluteString == whole ? name : whole
        }
        // Never part of a folder, as that would lead nowhere.
        let full = address(folder(url) ?? "")
        return full.count <= mostTyped ? full : address("")
    }
}
