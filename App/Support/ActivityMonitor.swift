import AurralKit
import Observation

/// How much is downloading, for the sidebar. Checked now and then.
@Observable
final class ActivityMonitor {
    private(set) var counts = ActivityCounts(queue: 0, review: 0)
    @ObservationIgnored private var client: AurralClient?

    var title: String {
        counts.queue > 0 ? "Activity · \(counts.queue.formatted())" : counts.review > 0 ? "Activity · Review" : "Activity"
    }

    func use(_ client: AurralClient?) {
        self.client = client
        counts = ActivityCounts(queue: 0, review: 0)
    }

    /// Runs for as long as the app is in front.
    func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(counts.queue > 0 ? 10 : 30))
        }
    }

    func refresh() async {
        guard let client, let new = try? await client.activityCounts(), client.token == self.client?.token, new != counts else { return }
        counts = new
    }
}
