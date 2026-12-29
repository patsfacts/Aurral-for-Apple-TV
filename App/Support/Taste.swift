import AurralKit
import SwiftUI

/// What can be left out of the taste profile.
enum TasteSubject: Hashable {
    case track(Song)
    case list(ListOrigin)

    var key: String? {
        switch self {
        case .track(let song): song.tasteKey
        case .list(let list): list.tasteKey
        }
    }

    /// Such as "this playlist".
    var name: String {
        switch self {
        case .track: "this track"
        case .list(let list): list.type == "flow" ? "this Flow" : "this playlist"
        }
    }
}

/// What this listener keeps out of their recommendations. Aurral decides what
/// that does; this only says which.
@Observable
final class Taste {
    struct Note: Equatable {
        let id = UUID()
        let title: String, detail: String, symbol: String
    }

    @ObservationIgnored private var client: AurralClient?
    /// Nil until the server says, and on one that's too old for this.
    private var excluded: Set<String>?
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var sending: Task<Void, Never>?
    fileprivate(set) var note: Note?
    var failure: String?

    func use(_ client: AurralClient?) {
        self.client = client
        sending?.cancel()
        sending = nil
        excluded = nil
        note = nil
        failure = nil
        changes += 1
    }

    /// Asked again each time the app comes forward, as other players change it too.
    func refresh() async {
        guard let client else { return }
        let before = changes
        guard let found = try? await client.tasteExclusions(), before == changes, client.token == self.client?.token else { return }
        excluded = found
    }

    /// Nil when it can't be left out.
    func isExcluded(_ subject: TasteSubject) -> Bool? {
        guard let excluded, let key = subject.key else { return nil }
        return excluded.contains(key)
    }

    func toggle(_ subject: TasteSubject) {
        guard let client, let key = subject.key, let isExcluded = isExcluded(subject) else { return }
        set(key, !isExcluded)
        let last = sending
        // One after another, so the last choice is the one that stays.
        sending = Task {
            await last?.value
            guard !Task.isCancelled else { return }
            do {
                try await client.setTasteExclusion(key, !isExcluded)
                guard !Task.isCancelled else { return }
                show(isExcluded: !isExcluded, subject)
            } catch {
                guard !Task.isCancelled else { return }
                set(key, isExcluded)
                failure = "Try again."
            }
        }
    }

    private func set(_ key: String, _ isExcluded: Bool) {
        changes += 1
        if isExcluded { excluded?.insert(key) } else { excluded?.remove(key) }
    }

    private func show(isExcluded: Bool, _ subject: TasteSubject) {
        let plays = switch subject { case .track: "Future plays of"; case .list: "Future plays from" }
        let new = Note(title: isExcluded ? "Excluded from taste profile" : "Included in taste profile",
                       detail: "\(plays) \(subject.name) \(isExcluded ? "won’t" : "will") shape your recommendations.", symbol: isExcluded ? "minus.circle" : "plus.circle")
        note = new
        AccessibilityNotification.Announcement("\(new.title). \(new.detail)").post()
    }
}

/// For a menu. Nothing on servers that can't do it.
struct TasteButton: View {
    let subject: TasteSubject
    @Environment(AppModel.self) private var model

    var body: some View {
        if let isExcluded = model.taste.isExcluded(subject) {
            Button(isExcluded ? "Include in taste profile" : "Exclude from taste profile", systemImage: isExcluded ? "plus.circle" : "minus.circle") { model.taste.toggle(subject) }
        }
    }
}

/// Says what was changed, over any page, without taking the focus.
struct TasteNote: View {
    /// Where the bottom of the screen has the player's controls.
    let isAtTop: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            if let note = model.taste.note {
                HStack(spacing: 22) {
                    Image(systemName: note.symbol).font(.system(size: 36, weight: .medium))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title).font(.system(size: 27, weight: .medium))
                        Text(note.detail).font(.system(size: 24)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .padding(.horizontal, 36).frame(height: 108)
                .glassEffect(.regular, in: .capsule)
                .transition(reduceMotion ? .opacity : .move(edge: isAtTop ? .top : .bottom).combined(with: .opacity))
                .task(id: note.id) {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled, model.taste.note == note { model.taste.note = nil }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxHeight: .infinity, alignment: isAtTop ? .top : .bottom)
        .padding(.vertical, 50)
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.25), value: model.taste.note?.id)
        .allowsHitTesting(false)
    }
}
