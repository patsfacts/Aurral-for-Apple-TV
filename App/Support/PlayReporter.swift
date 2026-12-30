import AurralKit
import Foundation
import TVServices

/// Tells Aurral what was played, so it reaches Recently played and
/// recommendations. Plays wait here until the server has them.
final class PlayReporter {
    private static let key = "unsentPlays"
    private static let limit = 200

    /// A play belongs to whoever was signed in when it was heard.
    private struct Unsent: Codable { let account: String; let play: PlayReport }

    private var client: AurralClient?
    private var account = ""
    private var sending: Task<Void, Never>?
    /// Changes when the server's lists do.
    private(set) var sent = 0
    /// For long tests: everything heard should reach the server in the end.
    private(set) var counted = 0
    var waiting: Int { unsent.count }

    func use(_ client: AurralClient?, for person: Person.ID?) {
        self.client = client
        account = person ?? ""
        send()
    }

    /// For somebody who's leaving this TV. What the server doesn't take now waits
    /// until they sign in here again.
    func sendLast(for account: String, with client: AurralClient) -> Task<Void, Never> {
        let earlier = sending
        return Task {
            await earlier?.value
            await deliver(for: account, with: client) { true }
        }
    }

    /// Only for showing what's on right now, so a failure doesn't matter.
    func listening(to song: Song) {
        guard let client, song.recordsHistory else { return }
        Task { try? await client.report(PlayReport(song, playedAt: nil)) }
    }

    func played(_ song: Song) {
        guard song.recordsHistory else { return }
        counted += 1
        unsent = (unsent + [Unsent(account: account, play: PlayReport(song, playedAt: .now))]).suffix(Self.limit)
        send()
    }

    #if DEBUG
    /// Loses one on purpose. See `Robot.plant`.
    func miscount() { counted += 1 }
    #endif

    private func send() {
        guard sending == nil, let client else { return }
        let account = account
        sending = Task {
            await deliver(for: account, with: client) { account == self.account }
            sending = nil
            // The next person's have waited for this.
            if account != self.account { send() }
        }
    }

    private func deliver(for account: String, with client: AurralClient, while isWanted: () -> Bool) async {
        while isWanted(), let next = unsent.first(where: { $0.account == account }) {
            do {
                try await client.report(next.play)
                sent += 1
                TVTopShelfContentProvider.topShelfContentDidChange()
            } catch let error as AurralError where error.isTemporary {
                return
            } catch AurralError.server(let status, _) where (400..<500).contains(status) {
                // The server will never take this one, so don't let it block the rest.
            } catch {
                return
            }
            var left = unsent
            if let index = left.firstIndex(where: { $0.account == account && $0.play == next.play }) { left.remove(at: index) }
            unsent = left
        }
    }

    private var unsent: [Unsent] {
        get { UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Unsent].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.key) }
    }
}
