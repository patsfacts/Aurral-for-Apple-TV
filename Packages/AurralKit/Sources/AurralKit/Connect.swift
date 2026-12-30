import Foundation

// Aurral Connect: a socket on which one person's players see, control and hand
// music to each other. The server only passes messages along.

// MARK: - What players tell each other

/// Another place this account is signed in.
public struct ConnectDevice: Identifiable, Hashable, Sendable, Decodable {
    public enum Kind: String, Sendable, Decodable {
        case desktop, mobile, web
        /// A kind Aurral adds later shouldn't hide the whole list.
        public init(from decoder: Decoder) throws { self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .desktop }
    }
    /// Changes each time it connects.
    public let clientId: String
    /// What it signs saved queues with.
    public let writerId: String
    public let name: String
    public let kind: Kind
    public let canSetVolume: Bool
    public let outputLabel: String?
    public let hasQueue: Bool
    public let isPlaying: Bool
    public let trackTitle: String?
    public let trackArtist: String?
    public var id: String { clientId }
}

/// Sent as null rather than left out, which the server insists on.
@propertyWrapper public struct Nullable<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    public var wrappedValue: Value?
    public init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? nil : try container.decode(Value.self)
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue { try container.encode(wrappedValue) } else { try container.encodeNil() }
    }
}

extension KeyedDecodingContainer {
    func decode<Value>(_ type: Nullable<Value>.Type, forKey key: Key) throws -> Nullable<Value> {
        try decodeIfPresent(type, forKey: key) ?? Nullable(wrappedValue: nil)
    }
}

/// Aurral's ids are numbers or strings, and go back the way they came.
public struct ConnectID: Codable, Hashable, Sendable {
    public let value: String
    public init(_ value: String) { self.value = value }
    public init(from decoder: Decoder) throws { value = try FlexibleID(from: decoder).value }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let number = Int(value) { try container.encode(number) } else { try container.encode(value) }
    }
}

/// Anything at all, for the parts that are only passed on.
public enum JSONValue: Codable, Hashable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null
        } else if let value = try? container.decode(Bool.self) { self = .bool(value)
        } else if let value = try? container.decode(Double.self) { self = .number(value)
        } else if let value = try? container.decode(String.self) { self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) { self = .array(value)
        } else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): if let whole = Int(exactly: value) { try container.encode(whole) } else { try container.encode(value) }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

public struct ConnectSource: Codable, Hashable, Sendable {
    public var type: String
    public var id: ConnectID
    public var label: String?
    public var href: String?
    public var seed: JSONValue?
    public var libraryQueue: JSONValue?

    public static let autoplay = ConnectSource(type: "autoplay", id: ConnectID("autoplay"), label: "Autoplay")
}

public struct ConnectTrack: Codable, Hashable, Sendable {
    public var entryId: String
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    /// Without a session. From Aurral's own apps it's `/library/stream/…`, and
    /// `/api/library/stream/…` means the same.
    public var src: String
    @Nullable public var artwork: String?
    public var streamFormat: String?
    public var durationMs: Double?
    public var isPreview: Bool?
    public var recordHistory: Bool?
    public var artistMbid: String?
    public var albumMbid: String?
    public var trackMbid: String?
    public var libraryTrackId: ConnectID?
    public var libraryAlbumId: ConnectID?
    public var queueSource: ConnectSource?

    public init?(_ song: Song, entryID: String, isAutoplay: Bool = false) {
        guard let path = song.streamPath else { return nil }
        entryId = entryID
        id = song.trackID ?? song.id
        title = song.title
        artist = song.artist
        album = song.album
        src = "/api" + path
        artwork = song.artworkPath
        streamFormat = song.format
        durationMs = song.duration.map { ($0 * 1000).rounded() }
        isPreview = song.isPreview
        recordHistory = song.recordsHistory && !song.isPreview
        artistMbid = song.artistMBID
        albumMbid = song.albumMBID
        trackMbid = song.trackMBID
        libraryTrackId = song.trackID.map(ConnectID.init)
        libraryAlbumId = song.albumID.map(ConnectID.init)
        queueSource = isAutoplay ? .autoplay : song.list.map { ConnectSource(type: $0.type, id: ConnectID($0.id)) }
        // The server drops a whole message over one long address.
        guard src.count <= 1000, id.count <= 128 else { return nil }
        if (artwork?.count ?? 0) > 1000 { artwork = nil }
    }

    public var isAutoplay: Bool { queueSource?.type == ConnectSource.autoplay.type }

    /// As this app plays it. Nil when it only exists on the other device.
    public var song: Song {
        var parts = URLComponents(string: src)
        parts?.queryItems?.removeAll { $0.name == "token" }
        if parts?.queryItems?.isEmpty == true { parts?.queryItems = nil }
        let duration = durationMs.map { $0 / 1000 }
        var path = parts?.string.flatMap { $0.hasPrefix("/") && !$0.hasPrefix("//") ? Self.withoutAPI($0) : nil }
        // Clips from elsewhere are looked up again, as our own previews are.
        if path == nil || path?.hasPrefix("/deezer/preview") == true {
            path = AurralClient.previewPath(title: title, artist: artist, album: album, mbid: trackMbid, duration: duration)
        }
        return Song(id: entryId, title: title, artist: artist, album: album, duration: duration, format: streamFormat?.lowercased(),
                    streamPath: path, artworkPath: artwork.map { $0.hasPrefix("/") && !$0.hasPrefix("//") ? "/api" + Self.withoutAPI($0) : $0 },
                    trackID: libraryTrackId?.value, albumID: libraryAlbumId?.value,
                    artistMBID: artistMbid, albumMBID: albumMbid, trackMBID: trackMbid, recordsHistory: recordHistory ?? false,
                    missing: isPreview == true && path?.hasPrefix("/playlists/stream/") == true ? .saved : nil).started(from: ListOrigin(queueSource))
    }

    private static func withoutAPI(_ path: String) -> String { path.hasPrefix("/api/") ? String(path.dropFirst(4)) : path }
}

/// A queue on its way from one device to another.
public struct ConnectSnapshot: Codable, Hashable, Sendable {
    public var queue: [ConnectTrack]
    /// Indexes into `queue`, in the order they play.
    public var playbackOrder: [Int]
    /// An index into `playbackOrder`.
    public var currentIndex: Int
    public var position: Double
    public var isShuffleEnabled: Bool
    public var repeatMode: String
    @Nullable public var source: ConnectSource?
    /// Whether it was playing.
    public var autoplay: Bool

    public init(queue: [ConnectTrack], playbackOrder: [Int]? = nil, currentIndex: Int, position: Double, isShuffled: Bool, repeatMode: String, isPlaying: Bool) {
        self.queue = queue
        self.playbackOrder = playbackOrder ?? Array(queue.indices)
        self.currentIndex = currentIndex
        self.position = max(0, position)
        isShuffleEnabled = isShuffled
        self.repeatMode = repeatMode
        autoplay = isPlaying
    }

    /// The tracks as they'll play.
    public var ordered: [ConnectTrack] { playbackOrder.compactMap { queue.indices.contains($0) ? queue[$0] : nil } }
}

/// What a player is doing, for whoever is watching it.
public struct ConnectState: Codable, Hashable, Sendable {
    public var revision: Int
    /// False when only the rest has changed.
    public var queueIncluded: Bool
    /// A long queue is sent in part. This is where the part starts.
    public var windowStart: Int?
    public var queue: [ConnectTrack]?
    public var playbackOrder: [Int]?
    public var currentIndex: Int
    @Nullable public var currentTrack: ConnectTrack?
    public var source: ConnectSource?
    public var isPlaying: Bool
    public var isStarting: Bool
    public var isLoading: Bool
    public var position: Double
    public var duration: Double
    public var volume: Double
    public var muted: Bool
    public var canSetVolume: Bool
    public var isShuffleEnabled: Bool
    public var repeatMode: String
    public var autoplayEnabled: Bool?
    @Nullable public var outputLabel: String?
    @Nullable public var playbackError: String?

    public init(revision: Int, currentIndex: Int, currentTrack: ConnectTrack?, isPlaying: Bool, isLoading: Bool, position: Double, duration: Double,
                isShuffled: Bool, repeatMode: String, isAutoplayOn: Bool, outputLabel: String?, error: String?) {
        self.revision = revision
        queueIncluded = false
        self.currentIndex = currentIndex
        self.currentTrack = currentTrack
        self.isPlaying = isPlaying
        isStarting = false
        self.isLoading = isLoading
        self.position = max(0, position)
        self.duration = max(0, duration)
        volume = 1
        muted = false
        canSetVolume = false
        isShuffleEnabled = isShuffled
        self.repeatMode = repeatMode
        autoplayEnabled = isAutoplayOn
        self.outputLabel = outputLabel.map { String($0.prefix(60)) }
        playbackError = error.map { String($0.prefix(150)) }
    }

    /// The queue again, when a message left it out.
    public func filled(from previous: ConnectState?) -> ConnectState {
        guard !queueIncluded, let previous else { return self }
        var state = self
        state.windowStart = windowStart ?? previous.windowStart
        state.queue = previous.queue
        state.playbackOrder = previous.playbackOrder
        state.source = previous.source
        return state
    }

    public var ordered: [ConnectTrack] {
        let queue = queue ?? []
        return (playbackOrder ?? Array(queue.indices)).compactMap { queue.indices.contains($0) ? queue[$0] : nil }
    }
}

/// Something to do. Only the fields its `type` calls for are set.
public struct ConnectCommand: Codable, Hashable, Sendable {
    public var type: String
    public var position: Double?
    public var volume: Double?
    public var muted: Bool?
    public var enabled: Bool?
    public var playbackIndex: Int?
    public var revision: Int?
    public var expectedRevision: Int?
    public var entryId: String?
    public var entryIds: [String]?
    public var undoToken: String?
    public var tracks: [ConnectTrack]?
    /// Where the tracks came from, for those that don't say.
    public var source: ConnectSource?
    public var initialTracks: [ConnectTrack]?
    public var first: ConnectTrack?
    public var startTrackId: ConnectID?
    public var shuffle: Bool?
    public var seed: JSONValue?
    public var spec: JSONValue?
    public var label: String?
    public var snapshot: ConnectSnapshot?

    public init(_ type: String) { self.type = type }

    public func with<Value>(_ field: WritableKeyPath<Self, Value?>, _ value: Value) -> Self {
        var copy = self
        copy[keyPath: field] = value
        return copy
    }
}

public struct ConnectOutcome: Codable, Hashable, Sendable {
    public var ok: Bool
    public var error: String?
    public var revision: Int?
    public var undoToken: String?
    public var snapshot: ConnectSnapshot?

    public init(ok: Bool, error: String? = nil, revision: Int? = nil, undoToken: String? = nil, snapshot: ConnectSnapshot? = nil) {
        self.ok = ok
        self.error = error
        self.revision = revision
        self.undoToken = undoToken
        self.snapshot = snapshot
    }
}

// MARK: - The socket

/// What arrives.
public enum ConnectEvent: Sendable {
    case connected
    case devices([ConnectDevice], ownID: String)
    /// Someone has started watching, and needs everything.
    case stateRequested
    case state(ConnectState, from: String)
    case command(ConnectCommand, request: String, from: String)
    case outcome(ConnectOutcome, request: String)
    case detached(from: String)
    case queueSaved(by: String)
}

public struct ConnectIdentity: Sendable {
    public let writerID: String
    public let name: String
    public let kind: String
    public init(writerID: String, name: String, kind: String) {
        self.writerID = writerID
        self.name = name
        self.kind = kind
    }
}

/// One connection. When it ends, make another.
public final class ConnectSocket: Sendable {
    /// The server ignores anything longer.
    static let limit = 128 * 1024
    private let task: URLSessionWebSocketTask
    private let identity: ConnectIdentity

    init(task: URLSessionWebSocketTask, identity: ConnectIdentity) {
        self.task = task
        self.identity = identity
        task.maximumMessageSize = 4 << 20
    }

    deinit { task.cancel(with: .goingAway, reason: nil) }

    /// Runs until the connection ends, which it reports by throwing.
    public func run(_ handle: @escaping @Sendable (ConnectEvent) async -> Void) async throws {
        task.resume()
        try await withTaskCancellationHandler {
            while true {
                try Task.checkCancellation()
                let data: Data = switch try await nextMessage() {
                case .data(let data): data
                case .string(let text): Data(text.utf8)
                @unknown default: Data()
                }
                guard let message = try? JSONDecoder().decode(Incoming.self, from: data) else { continue }
                if message.type == "connected" {
                    send(["type": .string("subscribe"), "channels": .array([.string("player-connect"), .string("play-queue")])])
                    introduce(output: nil)
                    await handle(.connected)
                } else if let event = message.event {
                    await handle(event)
                }
            }
        } onCancel: { [task] in task.cancel(with: .goingAway, reason: nil) }
    }

    /// The server speaks at least every 30 seconds, so silence means it's gone.
    private func nextMessage() async throws -> URLSessionWebSocketTask.Message {
        let watchdog = Task { [task] in
            try await Task.sleep(for: .seconds(50))
            task.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel() }
        return try await task.receive()
    }

    public func introduce(output: String?) {
        send(["type": .string("player_hello"), "version": .number(1), "writerId": .string(identity.writerID), "name": .string(identity.name),
              "kind": .string(identity.kind), "canSetVolume": .bool(false), "outputLabel": output.map { .string(String($0.prefix(60))) } ?? .null])
    }

    /// Watches one device, or none.
    public func attach(to id: String?) {
        send(["type": .string("player_attach"), "targetClientId": id.map(JSONValue.string) ?? .null])
    }

    /// Sends as much of the queue as fits. Returns the part that was sent, or
    /// nil when the queue was left out.
    @discardableResult public func publish(_ state: ConnectState, queue: ConnectSnapshot?) -> Range<Int>? {
        struct Message: Encodable { let type = "player_state"; let state: ConnectState }
        guard let queue else {
            send(Message(state: state))
            return nil
        }
        for limit in [1000, 200, 60, 20] {
            let window = queue.window(limit)
            var full = state
            full.queueIncluded = true
            full.windowStart = window.start
            full.queue = window.snapshot.queue
            full.playbackOrder = window.snapshot.playbackOrder
            full.currentIndex = window.snapshot.currentIndex
            if send(Message(state: full)) { return window.start..<window.start + window.snapshot.queue.count }
        }
        send(Message(state: state))
        return nil
    }

    /// False when it's too long to send.
    public func command(_ command: ConnectCommand, to id: String, request: String) -> Bool {
        struct Message: Encodable { let type = "player_command"; let requestId: String; let targetClientId: String; let command: ConnectCommand }
        return send(Message(requestId: request, targetClientId: id, command: command))
    }

    public func reply(_ outcome: ConnectOutcome, request: String, to id: String) {
        struct Message: Encodable {
            let type = "player_command_result"
            let requestId: String, toClientId: String, ok: Bool, error: String?, revision: Int?, undoToken: String?, snapshot: ConnectSnapshot?
            init(_ outcome: ConnectOutcome, _ request: String, _ id: String) {
                (requestId, toClientId, ok, error) = (request, id, outcome.ok, outcome.error)
                (revision, undoToken, snapshot) = (outcome.revision, outcome.undoToken, outcome.snapshot)
            }
        }
        if !send(Message(outcome, request, id)) {
            send(Message(ConnectOutcome(ok: false, error: "Queue is too large to move right now."), request, id))
        }
    }

    @discardableResult private func send(_ message: [String: JSONValue]) -> Bool { send(JSONValue.object(message)) }

    @discardableResult private func send(_ message: some Encodable) -> Bool {
        guard let data = try? JSONEncoder().encode(message), data.count <= Self.limit else { return false }
        // A failure shows up as the end of the connection.
        task.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
        return true
    }
}

extension Collection<ConnectTrack> {
    /// As this app plays them, started from `source` unless they say otherwise.
    public func songs(from source: ConnectSource?) -> [Song] { map { $0.queueSource == nil ? $0.song.started(from: ListOrigin(source)) : $0.song } }
}

extension ConnectTrack {
    /// As much of a list as one message holds, with the song at `start` in it.
    public static func message(_ songs: [Song], from start: Int = 0) -> [ConnectTrack] {
        var count = min(150, songs.count)
        while true {
            let first = max(0, min(start, songs.count - count))
            let tracks = songs.dropFirst(first).prefix(count).compactMap { ConnectTrack($0, entryID: UUID().uuidString) }
            // Room for the rest of the command.
            if count <= 1 || ((try? JSONEncoder().encode(tracks).count) ?? 0) < ConnectSocket.limit - 4096 { return tracks }
            count /= 2
        }
    }
}

extension ConnectSnapshot {
    /// The part around the current track, with a little of what came before.
    func window(_ limit: Int) -> (snapshot: ConnectSnapshot, start: Int) {
        let tracks = ordered
        guard tracks.count > limit else { return (self, 0) }
        let start = max(0, min(currentIndex - min(20, limit - 1), tracks.count - limit))
        var part = self
        part.queue = Array(tracks[start..<start + limit])
        part.playbackOrder = Array(0..<limit)
        part.currentIndex = currentIndex - start
        return (part, start)
    }

    /// Small enough to hand over in one message.
    public var trimmed: ConnectSnapshot {
        for limit in [1000, 200, 60] {
            let part = window(limit).snapshot
            if let data = try? JSONEncoder().encode(part), data.count < ConnectSocket.limit - 1024 { return part }
        }
        return window(20).snapshot
    }
}

struct Incoming: Decodable {
    let type: String
    let selfClientId: String?
    let devices: [ConnectDevice]?
    let fromClientId: String?
    let targetClientId: String?
    let state: ConnectState?
    let requestId: String?
    let command: ConnectCommand?
    let ok: Bool?
    let error: String?
    let revision: Int?
    let undoToken: String?
    let snapshot: ConnectSnapshot?
    let changedBy: String?

    var event: ConnectEvent? {
        switch type {
        case "player_roster": .devices(devices ?? [], ownID: selfClientId ?? "")
        case "player_state_request": .stateRequested
        case "player_state": state.flatMap { state in fromClientId.map { .state(state, from: $0) } }
        case "player_command": command.flatMap { command in requestId.flatMap { id in fromClientId.map { .command(command, request: id, from: $0) } } }
        case "player_command_result": requestId.map { .outcome(ConnectOutcome(ok: ok ?? false, error: error, revision: revision, undoToken: undoToken, snapshot: snapshot), request: $0) }
        case "player_detached": targetClientId.map { .detached(from: $0) }
        case "play_queue_changed": changedBy.map { .queueSaved(by: $0) }
        default: nil
        }
    }
}

// MARK: - The saved queue

/// Where someone left off, kept by the server after the player has gone.
public struct SavedQueue: Equatable, Codable, Sendable {
    public let changed: Date
    /// The `writerId` of the device that saved it.
    public let writerID: String
    public let songs: [Song]
    public let index: Int
    public let position: Double

    /// As much of it as the server would keep.
    public init(changed: Date, writerID: String, songs: [Song], index: Int, position: Double) {
        let kept = Self.kept(of: songs.count, around: index)
        self.changed = changed
        self.writerID = writerID
        self.songs = Array(songs[kept])
        self.index = index - kept.lowerBound
        self.position = position
    }

    static func kept(of count: Int, around index: Int) -> Range<Int> {
        let start = max(0, min(index - 20, count - 1000))
        return start..<min(count, start + 1000)
    }

    public var song: Song? { songs.indices.contains(index) ? songs[index] : nil }
    /// Aurral's own players sign with their name and eight random digits.
    public var deviceName: String { writerID.replacing(#/\ [0-9a-f]{8}$/#, with: "") }
}

extension AurralClient {
    /// Browsers can't add a header to a socket, so Aurral takes the session here.
    public func connectSocket(as identity: ConnectIdentity) -> ConnectSocket? {
        guard let token, var parts = URLComponents(url: server.url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme == "https" ? "wss" : "ws"
        parts.path += "/ws"
        parts.queryItems = [URLQueryItem(name: "token", value: token)]
        return parts.url.map { ConnectSocket(task: urlSession.webSocketTask(with: $0), identity: identity) }
    }

    public func savedQueue() async throws -> SavedQueue? {
        struct Queue: Decodable { let changed: Double; let changedBy: String; let tracks: [QueueTrackWire]; let currentIndex: Int; let positionMs: Double }
        struct Response: Decodable { let queue: Queue? }
        let response: Response = try await send("/play-queue")
        return response.queue.map {
            SavedQueue(changed: Date(timeIntervalSince1970: $0.changed / 1000), writerID: $0.changedBy, songs: $0.tracks.map(\.song),
                       index: $0.currentIndex, position: $0.positionMs / 1000)
        }
    }

    public func save(queue: [Song], index: Int, position: Double, writerID: String) async throws {
        struct Body: Encodable { let streamPaths: [String]; let current: Int; let positionMs: Int; let device: String }
        let kept = SavedQueue.kept(of: queue.count, around: index)
        // Previews can't be saved, and one long address would refuse them all.
        let paths = queue[kept].map { song in song.isPreview ? "" : song.streamPath.flatMap { $0.count <= 500 ? $0 : nil } ?? "" }
        try await post("/play-queue", Body(streamPaths: Array(paths), current: index - kept.lowerBound, positionMs: Int(max(0, position) * 1000), device: writerID), method: "PUT")
    }

    /// More of what another player was working through.
    public func songs(seededBy seed: JSONValue, excluding: [String]) async throws -> [Song] {
        guard case .object(var body) = seed else { return [] }
        body["exclude"] = .array(excluding.suffix(500).map { Int($0).map { .number(Double($0)) } ?? .string($0) })
        return try await tracks("/library/radio", body)
    }

    public func songs(inLibraryQueue spec: JSONValue, shuffled: Bool) async throws -> [Song] {
        guard case .object(var body) = spec else { return [] }
        for key in ["nextOffset", "hasMore", "partial"] { body[key] = nil }
        body["shuffle"] = .bool(shuffled)
        body["limit"] = .number(100)
        return try await tracks("/library/tracks/queue", body)
    }

    private func tracks(_ path: String, _ body: [String: JSONValue]) async throws -> [Song] {
        struct Response: Decodable { let tracks: [QueueTrackWire] }
        let response: Response = try await send(path, method: "POST", body: JSONEncoder().encode(JSONValue.object(body)), timeout: 60)
        return response.tracks.map(\.song)
    }
}
