import AurralKit
import Observation
import SwiftUI

/// How much is downloading, for the main menu, and what has just arrived.
/// Checked now and then.
@Observable
final class ActivityMonitor {
    private(set) var counts = ActivityCounts(queue: 0, review: 0)
    /// An album or playlist that finished downloading a moment ago.
    private(set) var arrived: ActivityGroup?
    /// Changes when the library has something new.
    private(set) var arrivals = 0
    @ObservationIgnored private var client: AurralClient?
    /// What was on its way last time, by id.
    @ObservationIgnored private var underway: [String: ActivityGroup] = [:]
    @ObservationIgnored private var waiting: [ActivityGroup] = []

    var title: String {
        counts.queue > 0 ? "Activity · \(counts.queue.formatted())" : counts.review > 0 ? "Activity · Review" : "Activity"
    }

    func use(_ client: AurralClient?) {
        self.client = client
        counts = ActivityCounts(queue: 0, review: 0)
        underway = [:]
        waiting = []
        arrived = nil
    }

    /// Runs for as long as the app is in front.
    func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(counts.queue > 0 ? 10 : 30))
        }
    }

    func refresh() async {
        guard let client, let new = try? await client.activityCounts(), client.token == self.client?.token else { return }
        if new != counts { counts = new }
        if new.queue > 0 || !underway.isEmpty { await lookForArrivals(client) }
    }

    private func lookForArrivals(_ client: AurralClient) async {
        guard let groups = try? await client.downloads(), client.token == self.client?.token else { return }
        let now = Dictionary(groups.map { ($0.id, $0) }) { first, _ in first }
        let gone = underway.values.filter { now[$0.id] == nil && $0.track == nil }
        underway = now
        // Gone from the queue can also mean cancelled, so history has to agree.
        guard !gone.isEmpty, let history = try? await client.history().items else { return }
        for group in gone where history.contains(where: { $0.isAdded && $0.belongs(to: group) }) {
            arrivals += 1
            waiting.append(group)
        }
        if arrived == nil { showNext() }
    }

    func showNext() { arrived = waiting.isEmpty ? nil : waiting.removeFirst() }
}

private extension ActivityItem {
    func belongs(to group: ActivityGroup) -> Bool {
        if let mbid = group.albumMBID { return albumMBID == mbid }
        return group.playlistID != nil && cause?.contains(group.title) == true
    }
}

/// Slides in over any page when requested music is ready.
struct ArrivalNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack {
            if let group = model.activity.arrived {
                HStack(spacing: 24) {
                    Artwork(path: group.artworkPath, size: .grid).frame(width: 96)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to play").font(.system(size: 23, weight: .medium)).foregroundStyle(.secondary)
                        Text(group.title).font(.system(size: 31, weight: .semibold))
                        if let artist = group.artist { Text(artist).font(.system(size: 25)).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                }
                .padding(20).padding(.trailing, 24)
                .frame(maxWidth: 760).fixedSize(horizontal: true, vertical: false)
                .glassEffect(.regular, in: .rect(cornerRadius: 32))
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: group.id) {
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { model.activity.showNext() }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 50)
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.5), value: model.activity.arrived?.id)
        .allowsHitTesting(false)
    }
}
