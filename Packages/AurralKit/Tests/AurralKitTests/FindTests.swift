import Foundation
import Synchronization
import Testing
@testable import AurralKit

/// Finding the server, and who gets to see the password. Nothing here leaves
/// the Mac: `Network` answers instead.
@Suite(.serialized) struct FindTests {
    private func session(_ sites: [String: Network.Site]) -> URLSession {
        Network.sites.withLock { $0 = sites }
        Network.passwords.withLock { $0 = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Network.self]
        return URLSession(configuration: configuration)
    }

    private func signIn(_ address: String, _ sites: [String: Network.Site]) async throws -> String {
        let (client, about) = try await AurralClient.find(address, urlSession: session(sites))
        return try await client.signIn(username: "demo", password: "demo", to: about).server.url.absoluteString
    }

    private var passwords: [String] { Network.passwords.withLock { $0 } }

    @Test func aHomeServerWithOnlyHTTP() async throws {
        #expect(try await signIn("aurral.lan:3001", ["http://aurral.lan:3001": .aurral]) == "http://aurral.lan:3001")
        #expect(passwords == ["http://aurral.lan:3001"])
    }

    @Test func aHomeServerWithHTTPSUsesIt() async throws {
        let both: [String: Network.Site] = ["https://nas.tail1.ts.net": .aurral, "http://nas.tail1.ts.net": .aurral]
        #expect(try await signIn("nas.tail1.ts.net", both) == "https://nas.tail1.ts.net")
        #expect(passwords == ["https://nas.tail1.ts.net"])
        // Something else on the https port isn't the end of it.
        #expect(try await signIn("nas.lan", ["https://nas.lan": .website, "http://nas.lan": .aurral]) == "http://nas.lan")
    }

    /// Such as a router's own page, or a proxy with nothing behind it.
    @Test(arguments: [400, 401, 403, 404, 429, 500, 502, 503])
    func somethingElseOnTheHTTPSPort(status: Int) async throws {
        #expect(try await signIn("nas.lan", ["https://nas.lan": .status(status), "http://nas.lan": .aurral]) == "http://nas.lan")
        #expect(passwords == ["http://nas.lan"])
        // Without Aurral on http either, it says what was there. Nobody was signed in, so never that they've been signed out.
        let expected = status == 429 || status >= 500 ? AurralError.server(status: status, message: nil) : .notAurral
        await #expect(throws: expected) { try await signIn("nas.lan", ["https://nas.lan": .status(status)]) }
        await #expect(throws: expected) { try await signIn("music.example.com", ["https://music.example.com": .status(status)]) }
    }

    @Test func aHomeServerThatSwitchesToHTTP() async throws {
        #expect(try await signIn("nas.lan:3001", ["https://nas.lan:3001": .moved(308, "http://nas.lan:3001"), "http://nas.lan:3001": .aurral]) == "http://nas.lan:3001")
        #expect(passwords == ["http://nas.lan:3001"])
    }

    @Test func aPublicAddressIsNeverTriedOverHTTP() async {
        await #expect(throws: AurralError.unreachable) { try await signIn("music.example.com", ["http://music.example.com": .aurral]) }
        #expect(passwords.isEmpty)
    }

    @Test(arguments: [301, 302, 307, 308])
    func aProxyThatWantsHTTPS(status: Int) async throws {
        let sites: [String: Network.Site] = ["http://music.example.com:3001": .moved(status, "https://music.example.com"), "https://music.example.com": .aurral]
        #expect(try await signIn("http://music.example.com:3001/aurral", sites) == "https://music.example.com/aurral")
        #expect(passwords == ["https://music.example.com"])
    }

    @Test func theSameHostInOtherLetters() async throws {
        let sites: [String: Network.Site] = ["http://xn--bcher-kva.example": .moved(301, "https://xn--bcher-kva.example"), "https://xn--bcher-kva.example": .aurral]
        #expect(try await signIn("http://Bücher.example", sites) == "https://xn--bcher-kva.example")
        #expect(passwords == ["https://xn--bcher-kva.example"])
    }

    @Test(arguments: [301, 302, 307, 308])
    func anotherHostNeverGetsThePassword(status: Int) async {
        let sites: [String: Network.Site] = ["https://music.example.com": .moved(status, "https://www.example.com"), "https://www.example.com": .aurral]
        await #expect(throws: AurralError.leadsElsewhere("www.example.com")) { try await signIn("music.example.com", sites) }
        #expect(passwords.isEmpty)
    }

    @Test(arguments: [
        ("https://www.example.com/api/health/bootstrap?a=1", "www.example.com"), ("https://www.example.com:443/", "www.example.com"),
        ("https://www.example.com:8443/", "www.example.com:8443"), ("http://www.example.com/", "http://www.example.com"),
        ("http://192.168.0.10:3001/", "192.168.0.10:3001"), ("https://192.168.0.10/", "https://192.168.0.10"), ("http://nas.lan/", "http://nas.lan"),
        ("https://www.example.com/aurral/api/health/bootstrap?a=1#b", "www.example.com/aurral"), ("https://www.example.com/my%20music/a%2Fb/api/health/bootstrap", "www.example.com/my%20music/a%2Fb"),
        ("http://nas.lan:3001/aurral/api/health/bootstrap", "http://nas.lan:3001/aurral"), ("https://auth.example.com/login?next=/api/health/bootstrap", "auth.example.com"),
        ("https://www.example.com/" + String(repeating: "long/", count: 30) + "api/health/bootstrap", "www.example.com"),
        ("https://" + String(repeating: "long.", count: 30) + "example.com/aurral/api/health/bootstrap", String(repeating: "long.", count: 30) + "example.com"),
        ("https://somebody:secret@www.example.com/", "www.example.com"), ("https://bücher.example/", "xn--bcher-kva.example"),
    ])
    func saysWhatToTypeInstead(url: String, expected: String) throws {
        #expect(ServerAddress.typed(try #require(URL(string: url))) == expected)
        let text = try #require(AurralError.leadsElsewhere(expected).errorDescription)
        #expect(text == "This address leads to \(expected), so your password wasn’t sent. If that’s your server, enter it as the address.")
    }

    /// Typing what the message says, folder and all, has to lead there.
    @Test(arguments: ["/aurral", "/my%20music/a%2Fb", ""]) func whatItSaysToTypeWorks(folder: String) async throws {
        let sites: [String: Network.Site] = ["https://old.example.com": .moved(301, "https://www.example.com"), "https://www.example.com": .folder(folder),
                                             "https://safe.example.com": .moved(301, "http://safe.example.com"), "http://safe.example.com": .folder(folder)]
        for (from, to) in [("old.example.com", "www.example.com"), ("safe.example.com", "http://safe.example.com")] {
            do {
                _ = try await signIn(from + folder, sites)
                Issue.record("signed in at \(from)")
            } catch AurralError.leadsElsewhere(let address), AurralError.switchesToHTTP(let address) {
                #expect(address == to + folder)
                #expect(try await signIn(address, sites) == (to.hasPrefix("http") ? to : "https://" + to) + folder)
            }
        }
    }

    /// One that only shows itself once the password is on its way.
    @Test func aRedirectWhenSigningInIsNotFollowed() async {
        let sites: [String: Network.Site] = ["https://music.example.com": .movedSignIn(308, "https://www.example.com"), "https://www.example.com": .aurral]
        await #expect(throws: AurralError.server(status: 308, message: nil)) { try await signIn("music.example.com", sites) }
        #expect(passwords == ["https://music.example.com"])
    }

    @Test func neverGoesFromHTTPSToHTTP() async {
        let sites: [String: Network.Site] = ["https://music.example.com": .moved(308, "http://music.example.com"), "http://music.example.com": .aurral]
        for address in ["https://music.example.com", "music.example.com"] {
            await #expect(throws: AurralError.switchesToHTTP("http://music.example.com")) { try await signIn(address, sites) }
            #expect(passwords.isEmpty)
        }
        let atHome: [String: Network.Site] = ["https://192.168.0.10:3001": .moved(301, "http://192.168.0.10:3001"), "http://192.168.0.10:3001": .aurral]
        await #expect(throws: AurralError.switchesToHTTP("http://192.168.0.10:3001")) { try await signIn("https://192.168.0.10:3001", atHome) }
    }

    @Test func saysWhyItWillNotGoToHTTP() {
        #expect(AurralError.switchesToHTTP("http://music.example.com").errorDescription
            == "This server switches to http, where others could read your password, so it wasn’t sent. To sign in anyway, enter http://music.example.com as the address.")
    }

    @Test func saysWhenItIsNotAurral() async {
        await #expect(throws: AurralError.notAurral) { try await signIn("nas.lan", ["https://nas.lan": .website]) }
        // A sign-in page that a proxy puts in front isn't the listener's server.
        await #expect(throws: AurralError.notAurral) { try await signIn("music.example.com", ["https://music.example.com": .moved(302, "https://login.example.com"), "https://login.example.com": .website]) }
    }

    @Test(arguments: [(408, true), (429, true), (400, false), (404, false), (500, false)])
    func knowsWhatIsWorthTryingAgain(status: Int, expected: Bool) {
        #expect(AurralError.server(status: status, message: nil).isTemporary == expected)
        #expect(!AurralError.sessionExpired.isTemporary)
    }

    @Test func knowsAnOutageFromAHiccup() {
        #expect(AurralError.unreachable.isOutage && !AurralError.unreachable.isHiccup)
        for status in [408, 429, 502, 503, 504] {
            let error = AurralError.server(status: status, message: nil)
            #expect(error.isOutage && !error.isHiccup)
        }
        #expect(AurralError.server(status: 500, message: nil).isHiccup && !AurralError.server(status: 500, message: nil).isOutage)
        for error in [AurralError.server(status: 404, message: nil), .sessionExpired, .notAurral] { #expect(!error.isOutage && !error.isHiccup) }
    }
}

/// Answers for a few made-up sites. Any other can't be reached.
private final class Network: URLProtocol, @unchecked Sendable {
    enum Site { case aurral, folder(String), website, status(Int), moved(Int, String), movedSignIn(Int, String) }
    static let sites = Mutex<[String: Site]>([:]), passwords = Mutex<[String]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!, port = url.port.map { ":\($0)" } ?? "", site = "\(url.scheme!)://\(URLComponents(url: url, resolvingAgainstBaseURL: false)!.encodedHost!)\(port)", isSignIn = url.path().hasSuffix("/auth/login")
        guard let found = Self.sites.withLock({ $0[site] }) else { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        if isSignIn, request.httpMethod == "POST" { Self.passwords.withLock { $0.append(site) } }
        switch found {
        case .folder(let folder) where !url.path(percentEncoded: true).hasPrefix(folder + "/api/"): answer(404, "{}")
        case .website: answer(200, "<html></html>")
        case .status(let status): answer(status, "<html></html>")
        case .moved(let status, let to): move(status, to + url.path(percentEncoded: true))
        case .movedSignIn(let status, let to) where isSignIn: move(status, to + url.path())
        case .aurral, .folder, .movedSignIn:
            // A 301 or 302 turns a POST into a GET, which Aurral has no answer for.
            if isSignIn, request.httpMethod != "POST" { return answer(404, "{}") }
            answer(200, isSignIn ? #"{"token": "t", "user": {"id": 1, "username": "demo", "role": "user", "permissions": {}}}"# : #"{"status": "ok", "authRequired": true, "onboardingRequired": false, "api": {"version": 2, "features": []}}"#)
        }
    }

    private func answer(_ status: Int, _ text: String) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func move(_ status: Int, _ to: String) {
        var next = request
        next.url = URL(string: to)
        if status < 303 { next.httpMethod = "GET" }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Location": to])!
        client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        // What's left to read if nobody follows it.
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
