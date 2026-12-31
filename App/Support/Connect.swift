import AurralKit
import Observation
import PlaybackKit
import SwiftUI

/// This account's other players: seeing them, picking up what they play,
/// controlling them, and being controlled.
@Observable
final class Connect {
    static let deviceName = "Aurral on Apple TV"

    private(set) var others: [ConnectDevice] = []
    /// Set while this Apple TV is a remote control for another device.
    private(set) var remote: RemoteDeck?
    /// What another device is playing, watched so it can be shown and picked up.
    private(set) var watched: RemoteDeck?
    /// Left behind by a device that has gone.
    private(set) var saved: SavedQueue?
    /// The device a queue is moving to or from.
    private(set) var busyID: String?
    var notice: String?

    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var client: AurralClient?
    @ObservationIgnored private var person: Person.ID?
    /// The TV has just been handed to them, so what they left here comes first.
    @ObservationIgnored private var isBack = false
    @ObservationIgnored private var socket: ConnectSocket?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var waiting: [String: CheckedContinuation<ConnectOutcome, Never>] = [:]
    @ObservationIgnored private var attachedID: String?
    @ObservationIgnored private var published = Published()
    @ObservationIgnored private var undo: (token: String, revision: Int, queue: PlayQueue, position: Double, wasPlaying: Bool, origin: AppModel.Origin)?
    @ObservationIgnored private var lastSave = Save()
    @ObservationIgnored private var hasPlayed = false

    private struct Published: Equatable {
        var revision = -1
        var window = 0..<0
        var signature: [AnyHashable] = []
        var position = 0.0
        var at = Date.distantPast
    }

    private struct Save { var revision = -1; var index = -1; var position = -10.0; var at = Date.distantPast; var isPlaying = false }

    init(model: AppModel) { self.model = model }

    /// Signs queues saved from here, and lasts between launches.
    private let writerID: String = {
        let key = "connectWriter"
        if let known = UserDefaults.standard.string(forKey: key) { return known }
        let new = deviceName + " " + String(format: "%08x", UInt32.random(in: 0...UInt32.max))
        UserDefaults.standard.set(new, forKey: key)
        return new
    }()

    private var player: Player { model.player }

    fileprivate func item(_ track: ConnectTrack) -> PlaybackItem? { model.items([track.song], playableOnly: false).first }

    // MARK: Connection

    func use(_ client: AurralClient?, for person: Person.ID?, isBack: Bool = false) {
        running?.cancel()
        // Whatever is being controlled plays on by itself.
        remote = nil
        disconnected()
        others = []
        saved = nil
        published = Published()
        lastSave = Save()
        hasPlayed = false
        self.client = client
        self.person = person
        self.isBack = isBack
        guard let client else { return }
        running = Task { [weak self] in
            await self?.lookForSavedQueue()
            var delay = 1.0
            while !Task.isCancelled {
                guard let socket = client.connectSocket(as: ConnectIdentity(writerID: self?.writerID ?? "", name: Self.deviceName, kind: "desktop")) else { return }
                self?.socket = socket
                let started = Date.now
                let ticker = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(250))
                        self?.tick()
                    }
                }
                try? await socket.run { [weak self] event in await self?.handle(event) }
                ticker.cancel()
                guard !Task.isCancelled else { return }
                self?.disconnected()
                // Tried less often the longer the server is away.
                delay = started.timeIntervalSinceNow < -30 ? 1 : min(delay * 2, 30)
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func disconnected() {
        socket = nil
        attachedID = nil
        for (_, continuation) in waiting { continuation.resume(returning: ConnectOutcome(ok: false, error: "The connection was lost.")) }
        waiting = [:]
        if let remote { notice = "Lost the connection to \(remote.device.shortName)." }
        remote = nil
        watched = nil
        others = []
    }

    private func handle(_ event: ConnectEvent) {
        switch event {
        case .connected:
            model.serverAnswered()
            published = Published()
            socket?.introduce(output: outputLabel)
            publish(includingQueue: true)
        case .devices(let devices, let ownID): show(devices.filter { $0.id != ownID })
        case .stateRequested: publish(includingQueue: true)
        case .state(let state, let id):
            if remote?.device.id == id { remote?.update(state) }
            if watched?.device.id == id { watched?.update(state) }
        case .command(let command, let request, let id):
            Task {
                let outcome = await perform(command)
                socket?.reply(outcome, request: request, to: id)
                publish(includingQueue: false)
            }
        case .outcome(let outcome, let request): waiting.removeValue(forKey: request)?.resume(returning: outcome)
        case .detached(let id):
            if attachedID == id { attachedID = nil }
            if remote?.device.id == id {
                notice = "\(remote?.device.name ?? "The other device") went offline."
                remote = nil
            }
        case .queueSaved(let writer):
            if writer != writerID { Task { await lookForSavedQueue() } }
        }
    }

    private func show(_ devices: [ConnectDevice]) {
        if devices != others { others = devices }
        if let id = remote?.device.id, let device = devices.first(where: { $0.id == id }) { remote?.device = device }
        if let saved, devices.contains(where: { $0.writerId == saved.writerID }) { self.saved = nil }
        // The one that's playing is the one worth showing.
        let candidate = devices.first { $0.isPlaying && $0.hasQueue } ?? devices.first { $0.id == watched?.device.id && $0.hasQueue } ?? devices.first(where: \.hasQueue)
        if candidate?.id != watched?.device.id {
            watched = candidate.map { RemoteDeck($0, connect: self) }
        } else if let candidate { watched?.device = candidate }
        attach()
    }

    /// The server lets a player watch one other at a time.
    private func attach() {
        let wanted = remote?.device.id ?? watched?.device.id
        guard wanted != attachedID else { return }
        attachedID = wanted
        socket?.attach(to: wanted)
    }

    // MARK: What the screens use

    /// Something to pick up, when nothing has been chosen here.
    var offer: Offer? {
        guard player.isIdle, remote == nil else { return nil }
        if isBack, let saved, saved.writerID == writerID { return .saved(saved) }
        if let watched, watched.device.isPlaying || saved == nil, watched.current != nil { return .live(watched) }
        return saved.map(Offer.saved)
    }

    enum Offer {
        case live(RemoteDeck)
        case saved(SavedQueue)
    }

    /// Becomes a remote control for the device.
    func control(_ device: ConnectDevice) {
        player.pause()
        remote = watched?.device.id == device.id ? watched : RemoteDeck(device, connect: self)
        attach()
    }

    func stopControlling() {
        remote = nil
        attach()
    }

    /// Moves what a device is playing to this Apple TV.
    @discardableResult func playHere(_ device: ConnectDevice) async -> Bool {
        guard busyID == nil else { return false }
        busyID = device.id
        defer { busyID = nil }
        let outcome = await send(ConnectCommand("export_snapshot"), to: device.id)
        guard outcome.ok, let snapshot = outcome.snapshot else {
            notice = outcome.error ?? "\(device.name) has nothing to move."
            return false
        }
        stopControlling()
        return pickUp(snapshot, playing: true)
    }

    /// Moves what's playing, here or on the device being controlled.
    func move(to device: ConnectDevice) async {
        guard busyID == nil else { return }
        busyID = device.id
        defer { busyID = nil }
        let snapshot: ConnectSnapshot
        if let remote {
            let outcome = await send(ConnectCommand("export_snapshot"), to: remote.device.id)
            guard outcome.ok, let found = outcome.snapshot else { return notice = outcome.error ?? "Couldn’t read the queue on \(remote.device.shortName)." }
            snapshot = found
        } else {
            guard let own = ownSnapshot() else { return control(device) }
            snapshot = own.trimmed
        }
        let wasLocal = remote == nil, revision = player.revision
        if wasLocal { player.pause() }
        let outcome = await send(ConnectCommand("transfer_in").with(\.snapshot, snapshot), to: device.id)
        guard outcome.ok else { return notice = outcome.error ?? "Couldn’t move playback to \(device.name)." }
        if wasLocal, revision == player.revision { model.clearQueue() }
        remote = nil
        control(device)
    }

    func pickUpSaved() {
        guard let saved, let song = saved.song else { return }
        dismissSaved()
        let items = model.items(saved.songs)
        guard let index = items.firstIndex(where: { $0.mediaKey == song.streamPath }) else { return }
        model.forgetSource()
        player.restore(PlayQueue(items, index: index), at: saved.position)
    }

    /// Such as "Pick up from Mac".
    var savedTitle: String { saved.map { $0.writerID == writerID ? "Pick up where you left off" : "Pick up from \($0.shortName)" } ?? "" }

    func dismissSaved() {
        saved = nil
        if let person { LeftOff.forget(person) }
    }

    private func pickUp(_ snapshot: ConnectSnapshot, playing: Bool) -> Bool {
        // One item for each track, so turning shuffle off still finds its place.
        let items = zip(snapshot.queue, snapshot.queue.songs(from: snapshot.source)).map { track, song in model.items([song], isAutoplay: track.isAutoplay).first }
        let order = snapshot.playbackOrder.compactMap { items.indices.contains($0) ? items[$0] : nil }
        guard snapshot.playbackOrder.indices.contains(snapshot.currentIndex), items.indices.contains(snapshot.playbackOrder[snapshot.currentIndex]),
              let current = items[snapshot.playbackOrder[snapshot.currentIndex]], let index = order.firstIndex(where: { $0.id == current.id }) else {
            notice = "That can’t be played on this Apple TV."
            return false
        }
        model.forgetSource()
        player.restore(PlayQueue(order, original: items.compactMap { $0 }, index: index, isShuffled: snapshot.isShuffleEnabled,
                                 repeatMode: RepeatMode(connect: snapshot.repeatMode)), at: snapshot.position, paused: !playing)
        return true
    }

    /// Sends a command and waits for the answer.
    @discardableResult func send(_ command: ConnectCommand, to id: String) async -> ConnectOutcome {
        guard let socket else { return ConnectOutcome(ok: false, error: "Not connected to the server.") }
        let request = UUID().uuidString
        return await withCheckedContinuation { continuation in
            waiting[request] = continuation
            guard socket.command(command, to: id, request: request) else {
                waiting.removeValue(forKey: request)?.resume(returning: ConnectOutcome(ok: false, error: "Queue is too large to move right now."))
                return
            }
            Task {
                try? await Task.sleep(for: .seconds(8))
                waiting.removeValue(forKey: request)?.resume(returning: ConnectOutcome(ok: false, error: "The other device didn’t answer."))
            }
        }
    }

    // MARK: Telling the others

    private var outputLabel: String? { player.routeName.isEmpty ? nil : player.routeName }

    private func ownSnapshot() -> ConnectSnapshot? {
        guard player.current != nil else { return nil }
        // Whatever can't be described is left out, so the place is counted again.
        var tracks: [ConnectTrack] = [], index = 0
        for (place, item) in player.queue.items.enumerated() {
            guard let track = track(item) else { continue }
            if place <= player.queue.index { index = tracks.count }
            tracks.append(track)
        }
        guard !tracks.isEmpty else { return nil }
        return ConnectSnapshot(queue: tracks, currentIndex: index, position: player.currentTime, isShuffled: player.queue.isShuffled,
                               repeatMode: player.queue.repeatMode.rawValue, isPlaying: player.isPlaying)
    }

    private func track(_ item: PlaybackItem) -> ConnectTrack? {
        model.song(for: item).flatMap { ConnectTrack($0, entryID: item.id.uuidString, isAutoplay: item.isAutoplay) }
    }

    /// Changes are looked for four times a second, which also catches jumps.
    private func tick() {
        publish(includingQueue: false)
        if !player.isIdle {
            hasPlayed = true
            // What's playing here has replaced it.
            if saved != nil { saved = nil }
        }
        saveQueue()
    }

    private func publish(includingQueue forced: Bool) {
        guard let socket else { return }
        let position = player.currentTime, index = player.queue.index
        let signature: [AnyHashable] = [player.revision, index, player.current?.id, player.state, player.duration.rounded(), player.queue.isShuffled,
                                        player.queue.repeatMode, model.isAutoplayOn, outputLabel, player.errorMessage]
        let expected = published.position + (player.state == .playing ? Date.now.timeIntervalSince(published.at) : 0)
        let changed = signature != published.signature
        guard forced || changed || abs(position - expected) > 1.5 else { return }
        let needsQueue = forced || published.revision != player.revision || (player.current != nil && !published.window.contains(index))
        // The server's copy of the queue is a part of ours, so places are counted from its start.
        let state = ConnectState(revision: player.revision, currentIndex: player.current == nil ? -1 : index - published.window.lowerBound,
                                 currentTrack: player.current.flatMap(track), isPlaying: player.state == .playing, isLoading: player.state == .loading,
                                 position: position, duration: player.duration, isShuffled: player.queue.isShuffled,
                                 repeatMode: player.queue.repeatMode.rawValue, isAutoplayOn: model.isAutoplayOn, outputLabel: outputLabel, error: player.errorMessage)
        if needsQueue {
            let empty = ConnectSnapshot(queue: [], currentIndex: -1, position: 0, isShuffled: false, repeatMode: "off", isPlaying: false)
            published.window = socket.publish(state, queue: ownSnapshot() ?? empty) ?? 0..<0
            published.revision = player.revision
        } else {
            socket.publish(state, queue: nil)
        }
        published.signature = signature
        published.position = position
        published.at = .now
    }

    // MARK: Doing as told

    /// As Aurral's own players say it.
    fileprivate static let queueChanged = "Queue changed on target device"

    private func perform(_ command: ConnectCommand) async -> ConnectOutcome {
        let changedElsewhere = ConnectOutcome(ok: false, error: Self.queueChanged)
        if ["skip_to", "remove_entry", "reorder_upcoming", "clear_queue", "clear_upcoming"].contains(command.type),
           let revision = command.revision, revision != player.revision { return changedElsewhere }
        switch command.type {
        case "toggle_play_pause": player.togglePlayPause()
        case "play": if !player.isPlaying { player.resume() }
        case "pause": player.pause()
        case "next": player.next()
        case "previous": player.previous()
        case "seek": player.seek(to: command.position ?? 0)
        // The TV or receiver has the volume.
        case "set_volume", "set_muted", "toggle_mute": return ConnectOutcome(ok: false, error: "Use the TV or receiver for volume.")
        case "set_shuffle": player.setShuffled(command.enabled ?? false)
        case "toggle_shuffle": player.toggleShuffle()
        case "toggle_repeat": player.cycleRepeat()
        case "set_autoplay": model.isAutoplayOn = command.enabled ?? true
        case "skip_to":
            guard let index = command.playbackIndex, player.queue.items.indices.contains(index) else { return changedElsewhere }
            player.jump(to: player.queue.items[index].id)
        case "remove_entry":
            guard let id = command.entryId.flatMap(UUID.init) else { return changedElsewhere }
            if id == player.current?.id { player.next() } else { player.remove(id) }
        case "reorder_upcoming":
            // Only the part the other device can see is listed. The rest stays put.
            var moved = (command.entryIds ?? []).compactMap(UUID.init).makeIterator()
            let named = Set((command.entryIds ?? []).compactMap(UUID.init))
            let order = player.queue.upNext.map { named.contains($0.id) ? moved.next() ?? $0.id : $0.id }
            guard player.reorderUpcoming(order) else { return changedElsewhere }
        case "clear_queue", "clear_upcoming":
            let before = (player.queue, player.currentTime, player.isPlaying, model.origin)
            // The other device offers to undo it for a while, which only works on the same queue.
            if command.type == "clear_queue" { model.clearQueue() } else { model.clearUpNext(autoplayAfter: .seconds(10)) }
            let token = UUID().uuidString
            undo = (token, player.revision, before.0, before.1, before.2, before.3)
            return ConnectOutcome(ok: true, revision: player.revision, undoToken: token)
        case "undo_clear":
            guard let undo, undo.token == command.undoToken, undo.revision == player.revision else { return changedElsewhere }
            self.undo = nil
            model.origin = undo.origin
            player.restore(undo.queue, at: player.current?.id == undo.queue.current?.id ? player.currentTime : undo.position, paused: !undo.wasPlaying)
            return ConnectOutcome(ok: true, revision: player.revision)
        case "play_queue":
            let tracks = command.tracks ?? []
            let start = tracks.firstIndex { $0.id == command.startTrackId?.value || $0.libraryTrackId == command.startTrackId } ?? 0
            guard tracks.contains(where: { $0.song.isPlayable }) else { return ConnectOutcome(ok: false, error: "Nothing here can be played on Apple TV.") }
            stopControlling()
            model.playHere(tracks.songs(from: command.source), from: command.startTrackId == nil ? 0 : start, shuffled: command.shuffle ?? false)
        case "queue_next": model.playNextHere((command.tracks ?? []).songs(from: command.source))
        case "add_to_queue": model.addToQueueHere((command.tracks ?? []).songs(from: command.source))
        case "start_radio":
            guard let seed = command.seed, let client else { return ConnectOutcome(ok: false, error: "Invalid radio seed") }
            let first = command.first.map { [$0.song] } ?? []
            guard let songs = try? await client.songs(seededBy: seed, excluding: first.compactMap(\.trackID)), !(first + songs).isEmpty else { return ConnectOutcome(ok: false, error: "No radio found.") }
            stopControlling()
            model.playHere(first + songs)
        case "start_library_queue":
            guard let spec = command.spec, let client else { return ConnectOutcome(ok: false, error: "Invalid library queue") }
            let listed = command.initialTracks?.map(\.song) ?? command.first.map { [$0.song] } ?? []
            let more = try? await client.songs(inLibraryQueue: spec, shuffled: command.shuffle ?? false)
            let known = Set(listed.compactMap(\.trackID))
            let songs = listed + (more ?? []).filter { song in song.trackID.map { !known.contains($0) } ?? true }
            guard !songs.isEmpty else { return ConnectOutcome(ok: false, error: "Nothing to play.") }
            let start = command.startTrackId.flatMap { id in songs.firstIndex { $0.trackID == id.value } } ?? 0
            stopControlling()
            model.playHere(songs, from: start)
        case "transfer_in":
            guard let snapshot = command.snapshot else { return ConnectOutcome(ok: false, error: "Command failed") }
            stopControlling()
            return pickUp(snapshot, playing: snapshot.autoplay) ? ConnectOutcome(ok: true, revision: player.revision) : ConnectOutcome(ok: false, error: "That can’t be played on Apple TV.")
        case "export_snapshot":
            let snapshot = ownSnapshot()?.trimmed
            player.pause()
            return ConnectOutcome(ok: true, snapshot: snapshot)
        default: return ConnectOutcome(ok: false, error: "Apple TV doesn’t know how to do that yet.")
        }
        return ConnectOutcome(ok: true)
    }

    // MARK: Leaving off

    private func lookForSavedQueue() async {
        guard let client, let person else { return }
        var found = try? await client.savedQueue()
        guard client.token == self.client?.token else { return }
        if let copy = LeftOff.queue(for: person) {
            // Another player can have saved a newer one since.
            if let found, found.changed >= copy.changed { LeftOff.forget(person) } else { found = copy }
        }
        guard let found else { return }
        // Not worth offering once something has been played here, or from long ago.
        let isLive = others.contains { $0.writerId == found.writerID }
        saved = !isLive && !(hasPlayed && found.writerID == writerID) && found.song != nil && found.changed.timeIntervalSinceNow > -7 * 86400 ? found : nil
    }

    /// Lets any other player carry on from here, even once the TV is off.
    private func saveQueue() {
        guard let client, hasPlayed, player.current != nil, !player.isIdle else { return }
        let index = player.queue.index, position = player.currentTime
        let isSame = lastSave.revision == player.revision && lastSave.index == index && lastSave.isPlaying == player.isPlaying
        guard !isSame || (player.isPlaying && lastSave.at.timeIntervalSinceNow < -30) || (!player.isPlaying && abs(position - lastSave.position) > 1) else { return }
        // Skipping through songs shouldn't send each one.
        guard lastSave.at.timeIntervalSinceNow < -2 else { return }
        lastSave = Save(revision: player.revision, index: index, position: position, at: .now, isPlaying: player.isPlaying)
        let songs = player.queue.items.compactMap { model.song(for: $0) }
        guard songs.count == player.queue.items.count, model.song(for: player.current)?.isPreview == false else { return }
        Task { try? await client.save(queue: songs, index: index, position: position, writerID: writerID) }
    }

    /// Keeps what's playing for `person`, as somebody else is next. Nobody waits
    /// for the server: until that has it, there's a copy here.
    func leave(_ person: Person.ID) -> Task<Void, Never>? {
        guard let client, player.current != nil, !player.isIdle else { return nil }
        let songs = player.queue.items.compactMap { model.song(for: $0) }, index = player.queue.index, position = player.currentTime
        guard songs.count == player.queue.items.count else { return nil }
        LeftOff.keep(SavedQueue(changed: .now, writerID: writerID, songs: songs, index: index, position: position), for: person)
        guard !songs[index].isPreview else { return nil }
        return Task { [writerID] in
            guard (try? await client.save(queue: songs, index: index, position: position, writerID: writerID)) != nil else { return }
            LeftOff.forget(person)
        }
    }
}

/// Another device's player, as far as this one knows.
@Observable
final class RemoteDeck: Deck {
    fileprivate(set) var device: ConnectDevice
    private(set) var state: ConnectState?
    private(set) var items: [PlaybackItem] = []
    private(set) var position = 0.0
    @ObservationIgnored private var tracks: [ConnectTrack] = []
    @ObservationIgnored private var receivedAt = Date.now
    @ObservationIgnored private weak var connect: Connect?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    init(_ device: ConnectDevice, connect: Connect) {
        self.device = device
        self.connect = connect
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if isPlaying { position = currentTime }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    deinit { ticker?.cancel() }

    fileprivate func update(_ new: ConnectState) {
        show(new.filled(from: state))
        receivedAt = .now
        position = currentTime
    }

    private func show(_ state: ConnectState) {
        self.state = state
        var ordered = state.ordered
        if ordered.isEmpty, let only = state.currentTrack { ordered = [only] }
        guard ordered != tracks, connect != nil else { return }
        // Items keep their identity, so lists don't jump.
        let known = Dictionary(zip(tracks.map(\.entryId), items)) { first, _ in first }
        tracks = ordered
        items = ordered.compactMap { known[$0.entryId] ?? connect?.item($0) }
    }

    private var index: Int { state?.queue?.isEmpty == false ? state?.currentIndex ?? -1 : 0 }
    var current: PlaybackItem? { items.indices.contains(index) ? items[index] : nil }
    var upNext: [PlaybackItem] { Array(items.dropFirst(index + 1)) }
    var isIdle: Bool { current == nil }
    var isPlaying: Bool { state.map { $0.isPlaying || $0.isStarting } ?? device.isPlaying }
    var isShuffled: Bool { state?.isShuffleEnabled ?? false }
    var repeatMode: RepeatMode { RepeatMode(connect: state?.repeatMode ?? "off") }
    var duration: Double { state.map(\.duration).flatMap { $0 > 0 ? $0 : nil } ?? current?.duration ?? 0 }
    var isClip: Bool { current?.isPreview == true && duration > 0 && duration < 45 }
    var errorMessage: String? { state?.playbackError }
    var currentTime: Double {
        guard let state else { return 0 }
        let time = state.position + (state.isPlaying ? Date.now.timeIntervalSince(receivedAt) : 0)
        return duration > 0 ? min(time, duration) : time
    }

    // Shown at once, then corrected by what the device says.
    func togglePlayPause() {
        send(ConnectCommand("toggle_play_pause"))
        anchor(at: currentTime) { $0.isPlaying.toggle(); $0.isStarting = false }
    }
    func resume() { send(ConnectCommand("play")); anchor(at: currentTime) { $0.isPlaying = true } }
    func next() { send(ConnectCommand("next")) }
    func previous() { send(ConnectCommand("previous")) }
    func seek(to seconds: Double) {
        let target = min(max(0, seconds), max(0, duration - 0.5))
        send(ConnectCommand("seek").with(\.position, target))
        anchor(at: target) { _ in }
    }
    func jump(to id: PlaybackItem.ID) {
        guard let place = items.firstIndex(where: { $0.id == id }) else { return }
        send(ConnectCommand("skip_to").with(\.playbackIndex, (state?.windowStart ?? 0) + place).with(\.revision, state?.revision ?? 0))
    }
    func remove(_ id: PlaybackItem.ID) {
        guard let place = items.firstIndex(where: { $0.id == id }), tracks.indices.contains(place) else { return }
        send(ConnectCommand("remove_entry").with(\.entryId, tracks[place].entryId).with(\.revision, state?.revision ?? 0), ifChanged: "removed")
    }
    @discardableResult func reorderUpcoming(_ ids: [PlaybackItem.ID]) -> Bool {
        guard let state, items.count == tracks.count else { return false }
        let entries = Dictionary(zip(items.map(\.id), tracks)) { first, _ in first }
        let coming = ids.compactMap { entries[$0] }
        guard Set(ids) == Set(upNext.map(\.id)), coming.count == upNext.count else { return false }
        let command = ConnectCommand("reorder_upcoming").with(\.entryIds, coming.map(\.entryId)).with(\.revision, state.revision)
        // Shown at once. Until its queue arrives again, that's also what the rest of its messages are about.
        var new = state
        new.queue = Array(tracks.prefix(index + 1)) + coming
        new.playbackOrder = nil
        show(new)
        send(command, ifChanged: "moved") { [weak self] in
            // Its real queue may have come in meanwhile.
            guard let self, self.state?.queue == new.queue, var now = self.state else { return }
            now.queue = state.queue
            now.playbackOrder = state.playbackOrder
            show(now)
        }
        return true
    }
    func clearUpcoming() { send(ConnectCommand("clear_upcoming").with(\.revision, state?.revision ?? 0), ifChanged: "cleared") }
    /// A long queue arrives in part, cut to one of these lengths.
    var isPartOfQueue: Bool { [20, 60, 200, 1000].contains(tracks.count) }
    func toggleShuffle() { send(ConnectCommand("toggle_shuffle")) }
    func cycleRepeat() { send(ConnectCommand("toggle_repeat")) }

    var canSetVolume: Bool { state?.canSetVolume ?? device.canSetVolume }
    var volume: Double { state?.volume ?? 1 }
    var isAutoplayOn: Bool { state?.autoplayEnabled ?? true }
    func setAutoplay(_ on: Bool) { send(ConnectCommand("set_autoplay").with(\.enabled, on)); state?.autoplayEnabled = on }
    func changeVolume(by amount: Double) {
        let new = min(max(0, volume + amount), 1)
        state?.volume = new
        send(ConnectCommand("set_volume").with(\.volume, new))
    }

    /// `change` is what didn't happen when its queue turns out to be another by now.
    func send(_ command: ConnectCommand, ifChanged change: String? = nil, undo: @escaping () -> Void = {}) {
        Task { [weak self] in
            guard let self, let connect else { return }
            let outcome = await connect.send(command, to: device.id)
            guard !outcome.ok else { return }
            undo()
            if let change, outcome.error == Connect.queueChanged {
                connect.notice = "The queue on \(device.shortName) changed, so nothing was \(change). Try again."
            } else {
                connect.notice = outcome.error ?? "\(device.name) couldn’t do that."
            }
        }
    }

    private func anchor(at seconds: Double, _ change: (inout ConnectState) -> Void) {
        guard var state else { return }
        change(&state)
        state.position = seconds
        self.state = state
        receivedAt = .now
        position = seconds
    }
}
