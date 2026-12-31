import Foundation

/// A song's file on its way to disk. It can be read while it grows, from any
/// thread, and picks up where it stopped after losing the server.
final class SongDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// What's known at one moment.
    struct Progress {
        let received: Int, total: Int?, isFinished: Bool
        /// Bytes a second since it was last started.
        let speed: Double
    }

    private struct Waiter {
        let isReady: (Progress) -> Bool
        let continuation: CheckedContinuation<Void, Error>
    }

    /// What the server says it sent beats what was expected.
    private static let extensions = ["audio/flac": "flac", "audio/x-flac": "flac", "audio/mpeg": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a"]
    /// Some formats keep an index at the end. Reading this far ahead asks for that part by itself.
    private static let far = 1 << 20, patchSize = 1 << 19, mostPatches = 8

    private let item: PlaybackItem
    private let folder: URL
    private let session: URLSession
    /// Guards everything below, and tells readers when more has arrived.
    private let condition = NSCondition()
    private var task: URLSessionDataTask?
    private var request: URLRequest
    private var file: FileHandle?
    private var path: URL?
    private var measuredLoudness: Double?
    private var bytes = 0
    private var total: Int?
    private var validator: String?
    /// How much of the answer is already here, when the server starts over.
    private var skipping = 0
    private var started = ContinuousClock.now
    private var receivedBefore = 0
    private var hasEnded = false
    private var problem: Error?
    private var isDropped = false
    private var isStale = false
    private var patches: [(start: Int, data: Data)] = []
    private var canPatch = true
    private var waiters: [UUID: Waiter] = [:]
    /// Who to wake once the lock is free. See `change`.
    private var leaving: [(continuation: CheckedContinuation<Void, Error>, error: Error?)] = []

    init(_ item: PlaybackItem, folder: URL, session: URLSession) {
        self.item = item
        self.folder = folder
        self.session = session
        request = item.fileRequest
    }

    deinit { if let path { try? FileManager.default.removeItem(at: path) } }

    // MARK: What it knows

    var url: URL? { condition.withLock { path } }
    /// In LUFS, when the server has measured it.
    var loudness: Double? { condition.withLock { measuredLoudness } }
    var isFinished: Bool { condition.withLock { hasEnded } }
    /// Why it isn't getting any further. Nil again once it's restarted.
    var failure: Error? { condition.withLock { problem } }
    /// The server's file has changed, or the system cleared the cache, so what's here is no use.
    var isUseless: Bool { condition.withLock { isStale || hasEnded && !(path.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) } }
    var received: Int { condition.withLock { bytes } }
    var size: Int? { condition.withLock { total } }

    /// Returns once `isReady` is true or the whole file is here. Throws when it stops before that.
    func wait(until isReady: @escaping (Progress) -> Bool) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                change {
                    if Task.isCancelled || isDropped { return leaving.append((continuation, CancellationError())) }
                    if hasEnded || path != nil && isReady(progress) { return leaving.append((continuation, nil)) }
                    if let problem { return leaving.append((continuation, problem)) }
                    waiters[id] = Waiter(isReady: isReady, continuation: continuation)
                }
            }
        } onCancel: {
            change {
                if let waiter = waiters.removeValue(forKey: id) { leaving.append((waiter.continuation, CancellationError())) }
            }
        }
    }

    // MARK: Fetching

    /// Starts, or carries on after a failure. Does nothing while it's running.
    func start() {
        condition.withLock {
            guard task == nil, !hasEnded, !isDropped, !isStale else { return }
            problem = nil
            begin(path == nil ? item.fileRequest : request)
        }
    }

    /// Makes way for a while. `start` carries on from here.
    func hold() {
        condition.withLock {
            task?.cancel()
            task = nil
        }
    }

    /// For good. A whole file can still be read by whoever has it, such as a song that's fading out.
    func drop() {
        change {
            isDropped = true
            task?.cancel()
            task = nil
            condition.broadcast()
            leaving += waiters.values.map { ($0.continuation, CancellationError()) }
            waiters = [:]
        }
    }

    private func begin(_ next: URLRequest) {
        request = next
        var next = next
        if bytes > 0 {
            next.setValue("bytes=\(bytes)-", forHTTPHeaderField: "Range")
            if let validator { next.setValue(validator, forHTTPHeaderField: "If-Range") }
        }
        // Reading it again later is what the file is for.
        next.cachePolicy = .reloadIgnoringLocalCacheData
        started = .now
        receivedBefore = bytes
        skipping = 0
        let task = session.dataTask(with: next)
        task.delegate = self
        self.task = task
        task.resume()
    }

    private var progress: Progress {
        let time = (ContinuousClock.now - started) / .seconds(1)
        return Progress(received: bytes, total: total, isFinished: hasEnded, speed: Double(bytes - receivedBefore) / max(time, 0.001))
    }

    /// Holds the lock, and wakes who's leaving only after letting it go. Waking a task
    /// waits for whoever is cancelling it, and cancelling it waits for this lock.
    private func change<Result>(_ body: () -> Result) -> Result {
        let (result, left) = condition.withLock {
            let result = body()
            defer { leaving = [] }
            return (result, leaving)
        }
        for (continuation, error) in left {
            if let error { continuation.resume(throwing: error) } else { continuation.resume() }
        }
        return result
    }

    /// Call inside `change`, after anything changed.
    private func announce() {
        condition.broadcast()
        let now = progress
        for (id, waiter) in waiters {
            if hasEnded || path != nil && waiter.isReady(now) {
                waiters[id] = nil
                leaving.append((waiter.continuation, nil))
            } else if let problem {
                waiters[id] = nil
                leaving.append((waiter.continuation, problem))
            }
        }
    }

    private func stop(_ error: Error) {
        task?.cancel()
        task = nil
        // Only when nothing has been heard of the first one.
        if path == nil, let fallback = item.fallback?.request, request != fallback { return begin(fallback) }
        problem = error
        announce()
    }

    /// Nil when the answer can be used.
    private func accept(_ response: URLResponse) -> Error? {
        guard let response = response as? HTTPURLResponse else { return PlaybackError.http(0) }
        let tag = response.value(forHTTPHeaderField: "ETag").flatMap { $0.hasPrefix("W/") ? nil : $0 } ?? response.value(forHTTPHeaderField: "Last-Modified")
        if response.statusCode == 206, bytes > 0 {
            guard response.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(bytes)-") == true else {
                isStale = true
                return URLError(.badServerResponse)
            }
            return nil
        }
        guard response.statusCode == 200 else { return PlaybackError.http(response.statusCode) }
        // A length that's been changed on the way isn't the file's.
        let isPlain = ["", "identity"].contains(response.value(forHTTPHeaderField: "Content-Encoding")?.lowercased() ?? "")
        let length = isPlain && response.expectedContentLength > 0 ? Int(response.expectedContentLength) : nil
        if bytes > 0 {
            // It starts over. That's fine if it's still the same file.
            guard length == total, tag == validator else {
                isStale = true
                return URLError(.badServerResponse)
            }
            skipping = bytes
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let kind = Self.extensions[response.mimeType?.lowercased() ?? ""] ?? item.fileExtension
            let path = folder.appending(path: "\(UUID().uuidString).\(kind)")
            guard FileManager.default.createFile(atPath: path.path, contents: nil) else { return URLError(.cannotCreateFile) }
            file = try FileHandle(forUpdating: path)
            self.path = path
        } catch {
            return URLError(.cannotCreateFile)
        }
        total = length
        validator = tag
        measuredLoudness = response.value(forHTTPHeaderField: "X-Aurral-Loudness").flatMap(Double.init)
        return nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let isWanted = change {
            guard dataTask == task else { return false }
            if let error = accept(response) {
                stop(error)
                return false
            }
            announce()
            return true
        }
        completionHandler(isWanted ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        change {
            guard dataTask == task, let file else { return }
            let known = min(skipping, data.count)
            skipping -= known
            let new = data.dropFirst(known)
            guard !new.isEmpty else { return }
            do {
                try file.seek(toOffset: UInt64(bytes))
                try file.write(contentsOf: new)
            } catch {
                return stop(URLError(.cannotWriteToFile))
            }
            bytes += new.count
            announce()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        change {
            guard task == self.task else { return }
            if let error { return stop(error) }
            if let total, bytes < total { return stop(URLError(.networkConnectionLost)) }
            self.task = nil
            total = bytes
            hasEnded = true
            patches = []
            announce()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse, completionHandler: @escaping (CachedURLResponse?) -> Void) { completionHandler(nil) }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        KeepsSession.follow(request, after: response)
    }

    // MARK: Reading

    /// Waits for the bytes to arrive, so never call this on the main thread.
    /// Nil once `isCancelled`, or when it's dropped before all of it is here.
    func read(_ count: Int, at start: Int, into target: UnsafeMutableRawPointer, isCancelled: () -> Bool) -> Int? {
        condition.lock()
        defer { condition.unlock() }
        while hasEnded || !isDropped, !isCancelled() {
            let end = min(start + count, total ?? .max)
            if end <= bytes || hasEnded {
                let length = max(0, min(end, bytes) - start)
                guard length > 0 else { return 0 }
                guard let file, (try? file.seek(toOffset: UInt64(start))) != nil, let data = try? file.read(upToCount: length), data.count == length else { return nil }
                data.copyBytes(to: target.assumingMemoryBound(to: UInt8.self), count: length)
                return length
            }
            if let patch = patches.first(where: { $0.start <= start && end <= $0.start + $0.data.count }) {
                patch.data.withUnsafeBytes { target.copyMemory(from: $0.baseAddress! + (start - patch.start), byteCount: end - start) }
                return end - start
            }
            if canPatch, problem == nil, let total, start > bytes + Self.far || end == total && start > bytes + Self.patchSize {
                fetchPatch(at: start, total: total, isCancelled: isCancelled)
            } else {
                condition.wait(until: .now + 0.25)
            }
        }
        return nil
    }

    /// Fetches a piece from further on. Gives the lock up while it does.
    private func fetchPatch(at start: Int, total: Int, isCancelled: () -> Bool) {
        // A read near the end is often followed by one just before it.
        let first = max(0, min(start, total - Self.patchSize)), last = min(first + Self.patchSize, total) - 1
        var piece = request
        piece.setValue("bytes=\(first)-\(last)", forHTTPHeaderField: "Range")
        if let validator { piece.setValue(validator, forHTTPHeaderField: "If-Range") }
        piece.cachePolicy = .reloadIgnoringLocalCacheData
        var answer: Data?, isDone = false
        let fetch = session.dataTask(with: piece) { [condition] data, response, _ in
            condition.withLock {
                let response = response as? HTTPURLResponse
                if response?.statusCode == 206, response?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(first)-") == true, data?.count == last - first + 1 { answer = data }
                isDone = true
                condition.broadcast()
            }
        }
        fetch.delegate = KeepsSession()
        fetch.resume()
        while !isDone, !isDropped, !isCancelled(), !hasEnded { condition.wait(until: .now + 0.25) }
        guard let answer else {
            fetch.cancel()
            // Without this the file has to arrive in order, which only takes longer.
            if isDone { canPatch = false }
            return
        }
        patches = (patches + [(first, answer)]).suffix(Self.mostPatches)
    }

    /// Makes readers look again whether they've been cancelled.
    func wake() { condition.withLock { condition.broadcast() } }
}

/// A server can send a request on to another one, and the session mustn't follow.
public final class KeepsSession: NSObject, URLSessionTaskDelegate, Sendable {
    public override init() {}

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        Self.follow(request, after: response)
    }

    static func follow(_ request: URLRequest, after response: HTTPURLResponse) -> URLRequest {
        var request = request
        let from = response.url
        if request.url?.host() != from?.host() || request.url?.port != from?.port || request.url?.scheme != from?.scheme {
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return request
    }
}
