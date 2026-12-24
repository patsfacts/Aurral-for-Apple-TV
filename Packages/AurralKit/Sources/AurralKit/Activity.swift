import Foundation

/// What's in the queue, grouped by why it's downloading.
public struct ActivityGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let remaining: Int
    /// How many have arrived. Nil when that can't be counted.
    public let added: Int?
    public let artist: String?
    public let albumMBID: String?
    public let playlistID: String?
    /// The download itself, when it's a single track.
    public let track: ActivityItem?

    public var artworkPath: String? {
        if let playlistID { return "/api/playlists/artwork/\(playlistID)" }
        return track?.artworkPath ?? albumMBID.map { "/api/artists/release-group/\($0)/cover/image" }
    }

    /// Such as "4 of 10", or "6 tracks left".
    public var progress: String {
        if id.hasPrefix("import:") { return remaining == 1 ? "1 track" : "\(remaining) tracks" }
        if let added, added + remaining > 1 { return "\(added) of \(added + remaining)" }
        return remaining == 1 ? "1 track left" : "\(remaining) tracks left"
    }

    public var fraction: Double? {
        guard !id.hasPrefix("import:"), let added, added + remaining > 1 else { return nil }
        return Double(added) / Double(added + remaining)
    }
}

/// One download, in progress or finished.
public struct ActivityItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String?
    public let album: String?
    public let albumMBID: String?
    public let libraryAlbumID: String?
    public let status: String
    /// Such as "Added", "Downloading" or "Not found".
    public let result: String
    /// From 0 to 1, while downloading.
    public let progress: Double?
    /// Such as "Followed artist" or "For Road trip".
    public let cause: String?
    public let date: Date?
    /// What went wrong, or why it needs a decision.
    public let detail: String?
    /// For a review: how long the track should be, and how long this one is.
    public let expected: Double?, actual: Double?
    public let filename: String?
    public let jobID: String?
    public let canCancel: Bool
    public let canRetry: Bool
    public let canReview: Bool

    public var isAdded: Bool { result == "Added" || result == "Upgraded" }
    public var artworkPath: String? {
        albumMBID.map { "/api/artists/release-group/\($0)/cover/image" } ?? libraryAlbumID.map { "/api/library/albums/\($0)/cover" }
    }

    /// Plays the file that was found, before deciding about it.
    public var preview: Song? {
        jobID.map {
            Song(id: $0, title: title, artist: artist ?? "", album: album ?? "", duration: actual ?? expected, format: nil,
                 streamPath: "/playlists/staging-stream/\($0)", artworkPath: artworkPath, recordsHistory: false)
        }
    }
}

public struct Activity: Equatable, Sendable {
    public let queue: [ActivityGroup]
    public let review: [ActivityItem]
    public let reviewCount: Int
    public let history: [ActivityItem]
    public let hasMoreHistory: Bool
    public let cancelable: Int
    public let retryable: Int
    public let isPaused: Bool
}

public struct ActivityCounts: Equatable, Sendable {
    public let queue: Int
    public let review: Int

    public init(queue: Int, review: Int) {
        self.queue = queue
        self.review = review
    }
}

extension AurralClient {
    /// Just what's on its way.
    public func downloads() async throws -> [ActivityGroup] {
        let page: ActivityPageWire<ActivityGroupWire> = try await send("/requests/groups")
        return page.items.map(\.group).unique
    }

    public func activity() async throws -> Activity {
        async let groups: ActivityPageWire<ActivityGroupWire> = send("/requests/groups")
        async let review: ActivityPageWire<ActivityItemWire> = send("/requests/items", query: ["view": "review"])
        async let recent = history()
        async let controls: ControlsWire = send("/requests/controls")
        let (queue, reviews, past, can) = try await (groups, review, recent, controls)
        return Activity(queue: queue.items.map(\.group).unique, review: reviews.items.map(\.item).unique, reviewCount: reviews.total,
                        history: past.items, hasMoreHistory: past.hasMore, cancelable: can.cancelable, retryable: can.retryable, isPaused: can.paused)
    }

    public func history(from offset: Int = 0) async throws -> (items: [ActivityItem], hasMore: Bool) {
        let wire: ActivityPageWire<ActivityItemWire> = try await send("/requests/items", query: ["view": "recent", "offset": String(offset)])
        return (wire.items.map(\.item).unique, !wire.items.isEmpty && offset + wire.items.count < wire.total)
    }

    public func tracks(in group: ActivityGroup) async throws -> [ActivityItem] {
        var items: [ActivityItem] = []
        // Longer than anyone would scroll through with a remote.
        while items.count < 200 {
            let wire: ActivityPageWire<ActivityItemWire> = try await send("/requests/items", query: ["view": "group", "group": group.id, "offset": String(items.count)])
            items += wire.items.map(\.item)
            if wire.items.isEmpty || items.count >= wire.total { break }
        }
        return items.unique
    }

    public func activityCounts() async throws -> ActivityCounts {
        struct Count: Decodable { let total: Int }
        struct Response: Decodable { let queue: Count; let review: Count }
        let wire: Response = try await send("/requests/snapshot", query: ["counts": "1"])
        return ActivityCounts(queue: wire.queue.total, review: wire.review.total)
    }

    /// Admins only. Applies to everyone's downloads.
    public func setPaused(_ paused: Bool) async throws {
        try await post("/playlists/worker/settings", ["paused": paused], method: "PUT")
    }

    public func cancelAllDownloads() async throws { try await post("/playlists/jobs/cancel", [String: String](), timeout: 130) }
    public func retryCancelledDownloads() async throws { try await post("/playlists/jobs/retry?status=cancelled", [String: String](), timeout: 130) }
    public func cancelDownload(_ jobID: String) async throws { try await job(jobID, "cancel") }
    public func retryDownload(_ jobID: String) async throws { try await job(jobID, "retry") }
    /// Adds the file that was found.
    public func keep(_ jobID: String) async throws { try await job(jobID, "approve") }
    /// Discards it, and looks for a better one.
    public func findAnother(_ jobID: String) async throws { try await job(jobID, "deny") }

    private func job(_ id: String, _ action: String) async throws {
        try await post("/playlists/jobs/\(encoded(id))/\(action)", [String: String](), timeout: 60)
    }
}

// MARK: - Wire format

struct ActivityPageWire<Item: Decodable>: Decodable { let total: Int; let items: [Item] }
struct ControlsWire: Decodable { let cancelable: Int; let retryable: Int; let paused: Bool }

struct ActivityGroupWire: Decodable {
    let key: String
    let title: String?
    let subtitle: String?
    let remaining: Int
    let added: Int?
    let artistName: String?
    let albumMbid: String?
    let playlistId: String?
    let track: ActivityItemWire?

    var group: ActivityGroup {
        ActivityGroup(id: key, title: title ?? "Downloads", subtitle: subtitle ?? "", remaining: remaining, added: added, artist: artistName,
                      albumMBID: albumMbid, playlistID: playlistId, track: track?.item)
    }
}

struct ActivityItemWire: Decodable {
    struct Cause: Decodable { let kind: String?; let name: String?; let syncedFrom: String? }
    struct Upgrade: Decodable { let fromQuality: String? }
    struct Requester: Decodable { let username: String? }
    let id: String
    let title: String?
    let subtitle: String?
    let status: String
    let statusLabel: String?
    let requestedAt: FlexibleDate?
    let kind: String?
    let jobId: String?
    let trackName: String?
    let artistName: String?
    let albumName: String?
    let albumMbid: String?
    let libraryAlbumId: FlexibleID?
    let requestedBy: Requester?
    let sourceFilename: String?
    let upgrade: Upgrade?
    let cause: Cause?
    let progress: Double?
    let jobRemoved: Bool?
    let canControl: Bool?
    let canReview: Bool?

    var item: ActivityItem {
        let controls = canControl == true && jobRemoved != true && jobId != nil
        let isActive = kind == "track_download" && (status == "pending" || status == "processing")
        let review = Self.review(subtitle)
        return ActivityItem(
            id: id, title: trackName ?? albumName ?? title ?? "Download", artist: artistName, album: albumName, albumMBID: albumMbid, libraryAlbumID: libraryAlbumId?.value,
            status: status, result: result, progress: progress.map { min(max($0 / 100, 0), 1) }, cause: reason, date: requestedAt?.value,
            detail: status == "blocked" ? review.text : status == "failed" ? subtitle : nil, expected: review.expected, actual: review.actual, filename: sourceFilename, jobID: jobId,
            canCancel: controls && isActive, canRetry: controls && ["failed", "cancelled"].contains(status), canReview: canReview == true && status == "blocked" && jobId != nil)
    }

    private var result: String {
        switch status {
        case "completed" where kind == "track_download": upgrade == nil ? "Added" : "Upgraded"
        case "blocked": "Review"
        case "failed": statusLabel == "Not found" ? "Not found" : "Failed"
        default: statusLabel ?? status.capitalized
        }
    }

    /// In the desktop app's words.
    private var reason: String? {
        if upgrade != nil || cause?.kind == "upgrade" { return upgrade?.fromQuality.map { "Upgrade from \($0)" } ?? "Quality upgrade" }
        guard let cause else { return nil }
        switch cause.kind {
        case "flow": return cause.name.map { "\($0) · Flow refresh" }
        case "playlist": return cause.name.map { name in cause.syncedFrom.map { "\(name) · Synced from \($0)" } ?? "For \(name)" }
        case "missing": return trackName != nil && albumName != nil ? "Missing from \(albumName!)" : "Missing tracks"
        case "monitoring": return "Followed artist"
        case "request": return requestedBy?.username.map { "Requested by \($0)" } ?? "Requested"
        case "share": return "From a share link"
        default: return nil
        }
    }

    /// The server sends a code, such as "blocked-duration-mismatch:actualDurationMs=1,expectedDurationMs=2".
    static func review(_ raw: String?) -> (text: String?, expected: Double?, actual: Double?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return (nil, nil, nil) }
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts[0] {
        case "blocked-duration-mismatch":
            var fields: [String: Double] = [:]
            for field in parts.dropFirst().joined().split(separator: ",") {
                let pair = field.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { fields[pair[0]] = Double(pair[1]) }
            }
            guard let actual = fields["actualDurationMs"], let expected = fields["expectedDurationMs"], actual > 0, expected > 0 else {
                return ("The length differs from the requested track.", nil, nil)
            }
            let difference = Int(((actual - expected) / 1000).rounded())
            let text = difference == 0 ? "The length differs from the requested track."
                : "This version is \(abs(difference)) \(abs(difference) == 1 ? "second" : "seconds") \(difference > 0 ? "longer" : "shorter") than expected."
            return (text, expected / 1000, actual / 1000)
        case "blocked-artist-mismatch": return ("The artist name is different.", nil, nil)
        case "blocked-title-mismatch": return ("The title is different.", nil, nil)
        default:
            let text = raw.hasPrefix("downloaded file ") ? "This version " + raw.dropFirst(16) : raw
            return (text.prefix(1).uppercased() + text.dropFirst(), nil, nil)
        }
    }
}

/// An ISO 8601 date, or milliseconds since 1970.
struct FlexibleDate: Decodable {
    let value: Date?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            value = Date(timeIntervalSince1970: number / 1000)
        } else if let text = try? container.decode(String.self) {
            value = (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
                ?? Double(text).map { Date(timeIntervalSince1970: $0 / 1000) }
        } else {
            value = nil
        }
    }
}
