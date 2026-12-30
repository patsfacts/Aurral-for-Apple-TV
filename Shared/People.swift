import AurralKit
import Foundation

/// Somebody who listens on this TV, with an account of their own.
struct Person: Codable, Identifiable, Equatable {
    /// Stays the same when the address of their server changes a little.
    let id: String
    var session: Session
    /// Which of the colors is theirs.
    let color: Int
    /// The server has ended their session.
    var needsSignIn = false

    var name: String { session.user.username }
    var client: AurralClient { AurralClient(server: session.server, token: session.token) }

    /// The first letter, or two for a name in parts: jo.reed is JR.
    var initials: String {
        let parts = name.split { !$0.isLetter && !$0.isNumber }.prefix(2)
        return parts.isEmpty ? "?" : parts.compactMap(\.first).map { String($0).uppercased() }.joined()
    }
}

/// Everybody who listens on this TV, and who does so now.
struct People: Codable, Equatable {
    static let colors = 6

    private(set) var list: [Person] = []
    private(set) var currentID: Person.ID?

    var current: Person? { currentID.flatMap { self[$0] } }
    /// The name of somebody's server, when there are several. With more of it when
    /// two are on the same computer.
    func server(of person: Person) -> String? {
        let own = person.session.server, others = Set(list.map(\.session.server)).subtracting([own])
        guard !others.isEmpty, let host = own.url.host() else { return nil }
        guard others.contains(where: { $0.url.host() == host }) else { return host }
        return host + (own.url.port.map { ":\($0)" } ?? "") + own.url.path()
    }

    subscript(id: Person.ID) -> Person? { list.first { $0.id == id } }

    /// Whoever has the same account, also when the address went from http to https.
    func person(with session: Session) -> Person? {
        list.first { $0.session.user == session.user && ($0.session.server == session.server || $0.session.server.url.host() == session.server.url.host() && $0.session.server.url.path() == session.server.url.path()
            && $0.session.server.url.port == session.server.url.port) }
    }

    /// Adds somebody, or renews the session of somebody who's here.
    mutating func add(_ session: Session) -> Person.ID {
        if let known = person(with: session), let index = list.firstIndex(where: { $0.id == known.id }) {
            list[index].session = session
            list[index].needsSignIn = false
            return known.id
        }
        let taken = Set(list.map(\.color))
        let person = Person(id: "\(session.server.url.absoluteString) \(session.user.id)", session: session, color: (0..<Self.colors).first { !taken.contains($0) } ?? list.count % Self.colors)
        list.append(person)
        return person.id
    }

    mutating func choose(_ id: Person.ID) { currentID = id }

    mutating func remove(_ id: Person.ID) {
        list.removeAll { $0.id == id }
        if currentID == id { currentID = nil }
    }

    /// Only if it's still the session that was refused.
    mutating func ended(_ session: Session) {
        guard let index = list.firstIndex(where: { $0.session == session }) else { return }
        list[index].needsSignIn = true
    }
}
