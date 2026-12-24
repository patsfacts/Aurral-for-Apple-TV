import Foundation

public enum PlaybackError: Error, LocalizedError, Equatable {
    case http(Int)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .http(401): "You’ve been signed out. Sign in again to keep listening."
        case .http(404): "Aurral couldn’t find that song."
        case .http(let status): "The server couldn’t send this file (\(status))."
        case .unreadable: "This file couldn’t be played."
        }
    }
}

/// A downloaded track.
struct TrackFile: Sendable {
    let url: URL
    /// In LUFS, when the server has measured it.
    let loudness: Double?
}

/// Downloads whole tracks to the caches folder and keeps only the ones in use.
actor TrackFileStore {
    private let folder: URL
    private let session: URLSession
    private var downloads: [String: Task<TrackFile, Error>] = [:]
    private var lastCleanup = 0

    /// What the server says it sent beats what was expected.
    private static let extensions = ["audio/flac": "flac", "audio/x-flac": "flac", "audio/mpeg": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a"]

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

    func file(for item: PlaybackItem) async throws -> TrackFile {
        let task = downloads[item.mediaKey] ?? Task { [folder, session] in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let temporary: URL, response: URLResponse
            do {
                (temporary, response) = try await Self.fetch(item.fileRequest, session)
            } catch {
                guard let fallback = item.fallback, !Task.isCancelled else { throw error }
                (temporary, response) = try await Self.fetch(fallback.request, session)
            }
            let kind = Self.extensions[response.mimeType?.lowercased() ?? ""] ?? item.fileExtension
            let destination = folder.appending(path: "\(UUID().uuidString).\(kind)")
            try FileManager.default.moveItem(at: temporary, to: destination)
            let loudness = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Aurral-Loudness").flatMap(Double.init)
            return TrackFile(url: destination, loudness: loudness)
        }
        downloads[item.mediaKey] = task
        do {
            let file = try await task.value
            // The system can empty caches while we run.
            if FileManager.default.fileExists(atPath: file.url.path) { return file }
        } catch {
            if downloads[item.mediaKey] == task { downloads[item.mediaKey] = nil }
            throw error
        }
        if downloads[item.mediaKey] == task { downloads[item.mediaKey] = nil }
        return try await file(for: item)
    }

    private static func fetch(_ request: URLRequest, _ session: URLSession) async throws -> (URL, URLResponse) {
        let (temporary, response) = try await session.download(for: request, delegate: KeepsSession())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            try? FileManager.default.removeItem(at: temporary)
            throw PlaybackError.http(status)
        }
        return (temporary, response)
    }

    /// Requests can arrive out of order, and an old one would cancel a new
    /// download, so only one newer than the last counts.
    func keepOnly(_ keys: Set<String>, order: Int) {
        guard order > lastCleanup else { return }
        lastCleanup = order
        for (key, task) in downloads where !keys.contains(key) {
            downloads[key] = nil
            task.cancel()
            Task { if let file = try? await task.value { try? FileManager.default.removeItem(at: file.url) } }
        }
    }
}

/// A server can send a request on to another one, and the session mustn't follow.
public final class KeepsSession: NSObject, URLSessionTaskDelegate, Sendable {
    public override init() {}

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        var request = request
        let from = response.url
        if request.url?.host() != from?.host() || request.url?.port != from?.port || request.url?.scheme != from?.scheme {
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return request
    }
}
