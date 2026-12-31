import Foundation

/// Downloads tracks to the caches folder and keeps only the ones in use.
actor TrackFileStore {
    private let folder: URL
    private let session: URLSession
    private var downloads: [String: SongDownload] = [:]
    private var lastCleanup = 0

    /// Emptied once per launch: what a previous run left is no use without its queue.
    private static let root: URL = {
        let root = URL.cachesDirectory.appending(path: "AurralPlayback")
        try? FileManager.default.removeItem(at: root)
        return root
    }()

    init(session: URLSession = .shared) {
        folder = Self.root.appending(path: UUID().uuidString)
        self.session = session
    }

    deinit {
        for download in downloads.values { download.drop() }
        try? FileManager.default.removeItem(at: folder)
    }

    /// As soon as the server answers, with the rest still on its way. Somebody is
    /// waiting to hear this one, so the others make way.
    func open(_ item: PlaybackItem) async throws -> SongDownload {
        if downloads[item.mediaKey]?.isFinished != true {
            for (key, download) in downloads where key != item.mediaKey { download.hold() }
        }
        return try await fetch(item) { _ in true }
    }

    /// The whole file, if it fits, for later. Says how much space it takes.
    func keepReady(_ item: PlaybackItem, within room: Int) async throws -> Int? {
        let found = try await fetch(item) { _ in true }
        if found.size ?? 0 <= room {
            try await found.wait { $0.isFinished }
            if found.received <= room { return found.received }
        }
        if downloads[item.mediaKey] === found { downloads[item.mediaKey] = nil }
        found.drop()
        return nil
    }

    /// For tests.
    func known(_ item: PlaybackItem) -> SongDownload? { downloads[item.mediaKey] }

    /// For songs that are kept ready. Hi-res ones can take over 100 MB each.
    nonisolated static var room: Int {
        let free = try? URL.cachesDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return min(600_000_000, (free ?? .max) / 4)
    }

    /// The whole file.
    func file(for item: PlaybackItem) async throws -> SongDownload {
        try await fetch(item) { $0.isFinished }
    }

    private func fetch(_ item: PlaybackItem, until isReady: @escaping (SongDownload.Progress) -> Bool) async throws -> SongDownload {
        var download = downloads[item.mediaKey]
        if let old = download, old.isUseless {
            old.drop()
            download = nil
        }
        let found = download ?? SongDownload(item, folder: folder, session: session)
        downloads[item.mediaKey] = found
        found.start()
        try await found.wait(until: isReady)
        return found
    }

    /// Requests can arrive out of order, and an old one would cancel a new
    /// download, so only one newer than the last counts.
    func keepOnly(_ keys: Set<String>, order: Int) {
        guard order > lastCleanup else { return }
        lastCleanup = order
        for (key, download) in downloads where !keys.contains(key) {
            downloads[key] = nil
            download.drop()
        }
    }
}
