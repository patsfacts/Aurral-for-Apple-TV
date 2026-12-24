import Foundation

public enum PlaybackError: Error, LocalizedError, Equatable {
    case http(Int)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .http(401): "You’ve been signed out. Sign in again to keep listening."
        case .http(404): "The server couldn’t find this file."
        case .http(let status): "The server couldn’t send this file (\(status))."
        case .unreadable: "This file couldn’t be played."
        }
    }
}

/// Downloads whole tracks to the caches folder and keeps only the ones in use.
actor TrackFileStore {
    private let folder: URL
    private let session: URLSession
    private var downloads: [String: Task<URL, Error>] = [:]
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
        try? FileManager.default.removeItem(at: folder)
    }

    func file(for item: PlaybackItem) async throws -> URL {
        let task = downloads[item.mediaKey] ?? Task { [folder, session] in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let (temporary, response) = try await session.download(for: item.fileRequest)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                try? FileManager.default.removeItem(at: temporary)
                throw PlaybackError.http(status)
            }
            let destination = folder.appending(path: "\(UUID().uuidString).\(item.fileExtension)")
            try FileManager.default.moveItem(at: temporary, to: destination)
            return destination
        }
        downloads[item.mediaKey] = task
        do {
            let url = try await task.value
            // The system can empty caches while we run.
            if FileManager.default.fileExists(atPath: url.path) { return url }
        } catch {
            if downloads[item.mediaKey] == task { downloads[item.mediaKey] = nil }
            throw error
        }
        if downloads[item.mediaKey] == task { downloads[item.mediaKey] = nil }
        return try await file(for: item)
    }

    /// Requests can arrive out of order, and an old one would cancel a new
    /// download, so only one newer than the last counts.
    func keepOnly(_ keys: Set<String>, order: Int) {
        guard order > lastCleanup else { return }
        lastCleanup = order
        for (key, task) in downloads where !keys.contains(key) {
            downloads[key] = nil
            task.cancel()
            Task { if let url = try? await task.value { try? FileManager.default.removeItem(at: url) } }
        }
    }
}
