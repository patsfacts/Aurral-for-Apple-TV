#if DEBUG
import AurralKit
import PlaybackKit
import SwiftUI

/// For the tests in `Robot/`, which work the app with the remote. Only in a
/// simulator made for it or in the test copy for a real Apple TV, and only with
/// a server on the Mac that runs the tests, so it can never press buttons on
/// somebody's own library.
enum Robot {
    /// Set in the test copy only. See `Tools/robot.sh`.
    private static let testHost = (Bundle.main.object(forInfoDictionaryKey: "RobotHost") as? String).flatMap { $0.isEmpty ? nil : $0 }
    private static let isInSimulator = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.contains("Aurral Robot") == true

    /// The test copy signs in to nothing else, whoever is holding the remote.
    static func allows(_ server: ServerAddress) -> Bool { testHost == nil || server.url.host() == testHost }

    static let session: Session? = {
        // The test copy starts signed out, whatever the last test did.
        if testHost != nil { Keychain.clear() }
        guard let text = UserDefaults.standard.string(forKey: "robotServer"), let server = ServerAddress(text),
              testHost != nil ? allows(server) : isInSimulator && server.url.host() == "127.0.0.1",
              let user = try? JSONDecoder().decode(User.self, from: Data(#"{"id":1,"username":"demo"}"#.utf8)) else { return nil }
        // Only the servers from Tools/real_servers.py have another.
        let token = UserDefaults.standard.string(forKey: "robotToken") ?? "demo-session"
        // Each run starts with the settings of a new install.
        Bundle.main.bundleIdentifier.map(UserDefaults.standard.removePersistentDomain)
        return Session(server: server, token: token, user: user)
    }()

    /// More of them with `-robotPeople alex,jo.reed`, who the pretend server knows too.
    static let people: People? = {
        // Read before `session` puts the settings back to those of a new install.
        let defaults = UserDefaults.standard
        let names = defaults.string(forKey: "robotPeople")?.split(separator: ",").map(String.init) ?? [], away = defaults.double(forKey: "robotAway")
        guard let session else { return nil }
        var people = People()
        people.choose(people.add(session))
        for (index, name) in names.enumerated() {
            guard let user = try? JSONDecoder().decode(User.self, from: Data(#"{"id":\#(index + 2),"username":"\#(name)"}"#.utf8)) else { continue }
            _ = people.add(Session(server: session.server, token: "\(name)-session", user: user))
        }
        // How long ago the app was left, in seconds.
        if away > 0 { defaults.set(Date.now - away, forKey: "leftAt") }
        return people
    }()

    /// Notes how the app is doing every two seconds, for `Tools/soak.py` to
    /// judge. Kept apart from the screens, so it goes on whatever they show.
    static func watch(_ model: AppModel) {
        model.player.isMuted = true
        guard let path = UserDefaults.standard.string(forKey: "robotLog"), let log = Notes(path) else { return }
        let started = Date.now, problem = UserDefaults.standard.string(forKey: "robotPlant")
        Task {
            while true {
                let player = model.player, files = cachedFiles()
                let line: [String: Any] = [
                    "t": Date.now.timeIntervalSince1970, "state": "\(player.state)", "title": player.current?.title ?? "", "entry": player.current?.id.uuidString ?? "",
                    "position": player.currentTime, "duration": player.duration, "error": player.errorMessage ?? "", "waiting": player.isReconnecting,
                    "engine": player.engineKind.rawValue, "queue": player.queue.items.count, "memory": memory(), "used": used(), "files": files.count, "fileBytes": files.bytes,
                    "counted": model.plays.counted, "unsent": model.plays.waiting, "signedIn": model.session != nil, "elsewhere": model.connect.remote != nil,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: line) { log.add(data + Data("\n".utf8)) }
                if let problem { plant(problem, after: Date.now.timeIntervalSince(started), model) }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Links from `Tools/soak.py`, written to a file: tvOS would ask before
    /// opening each one it's given the usual way.
    static func follow(_ open: (URL) -> Void) async {
        guard session != nil, let path = UserDefaults.standard.string(forKey: "robotInbox") else { return }
        var done = 0
        while !Task.isCancelled {
            let lines = await read(path).split(separator: "\n")
            for line in lines.dropFirst(done) { URL(string: "aurral-tv://" + line).map(open) }
            done = max(done, lines.count)
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    /// A file on this Mac, or its address for a real Apple TV.
    private static func read(_ path: String) async -> String {
        guard path.hasPrefix("http"), let url = URL(string: path) else { return (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
        guard let (data, answer) = try? await web.data(from: url), (answer as? HTTPURLResponse)?.statusCode == 200 else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static let web: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 5
        return URLSession(configuration: settings)
    }()

    /// Goes to a file, or to the Mac from a real Apple TV. What can't be sent
    /// right away goes along with the next.
    private final class Notes {
        private let file: FileHandle?, url: URL?
        private var waiting = Data(), isSending = false

        init?(_ path: String) {
            url = path.hasPrefix("http") ? URL(string: path) : nil
            if url == nil { FileManager.default.createFile(atPath: path, contents: nil) }
            file = url == nil ? FileHandle(forWritingAtPath: path) : nil
            if url == nil, file == nil { return nil }
        }

        func add(_ line: Data) {
            guard let url else {
                try? file?.write(contentsOf: line)
                return
            }
            waiting.append(line)
            guard !isSending else { return }
            isSending = true
            let sent = waiting
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            Task {
                if let (_, answer) = try? await web.upload(for: request, from: sent), (answer as? HTTPURLResponse)?.statusCode == 200 { waiting = Data(waiting.dropFirst(sent.count)) }
                isSending = false
            }
        }
    }

    /// As in `sound?engine=system&crossfade=4&leveling=1&match=0`, or `tidy`.
    static func handles(_ url: URL, _ model: AppModel) -> Bool {
        guard session != nil else { return false }
        if url.host() == "tidy" {
            model.images.putAway()
            return true
        }
        guard url.host() == "sound" else { return false }
        let player = model.player
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            switch item.name {
            case "engine": item.value.flatMap(EngineKind.init).map(player.use)
            case "crossfade": player.settings.crossfade = item.value.flatMap(Double.init) ?? 0
            case "leveling": player.settings.levelsVolume = item.value == "1"
            case "match": player.setMatchesSourceRate(item.value == "1")
            case "repeat": while player.queue.repeatMode != .off { player.cycleRepeat() }
            case "autoplay": model.isAutoplayOn = item.value == "1"
            case "here":
                model.connect.stopControlling()
                model.sleepTimer.cancel()
            default: break
            }
        }
        return true
    }

    /// In bytes, as the system counts it against the app.
    private static func memory() -> UInt64 {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// What's been asked for and not given back. Steadier than `memory`, which
    /// also has the gaps between.
    private static func used() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return statistics.size_in_use
    }

    private static func cachedFiles() -> (count: Int, bytes: Int) {
        let folder = URL.cachesDirectory.appending(path: "AurralPlayback")
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])?.compactMap { $0 as? URL } ?? []
        let sizes = files.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) }.filter { $0.isRegularFile == true }.map { $0.fileSize ?? 0 }
        return (sizes.count, sizes.reduce(0, +))
    }

    private static var leaked: [Data] = []

    /// A problem on purpose, to check that the test notices.
    private static func plant(_ problem: String, after seconds: Double, _ model: AppModel) {
        guard seconds > 30 else { return }
        switch problem {
        case "leak": leaked.append(Data(repeating: 1, count: 1_000_000))
        case "crash": fatalError("Planted")
        case "freeze": if seconds < 40 { Thread.sleep(forTimeInterval: 40) }
        case "stop": if seconds < 34 { model.player.pause() }
        case "pile": try? Data(count: 1000).write(to: URL.cachesDirectory.appending(path: "AurralPlayback/\(UUID()).flac"))
        case "skip": if seconds < 34 { model.player.next() }
        case "count": model.plays.miscount()
        default: break
        }
    }
}

/// Says where the app is and what's playing, for the robot to read.
struct RobotStatus: View {
    let place: String
    let path: [Page]
    let isMenuOpen: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        if Robot.session != nil {
            let player = model.player
            let page = path.last.map { String(String(describing: $0).prefix { $0 != "(" }) } ?? "main"
            Text(verbatim: "robot")
                .font(.system(size: 8)).opacity(0.02)
                .accessibilityElement()
                .accessibilityIdentifier("robot")
                .accessibilityLabel([String(path.count), page, place, isMenuOpen ? "menu" : "", "\(player.state)", player.current?.title ?? "", String(Int(player.position)), player.errorMessage ?? ""].joined(separator: "|"))
                .allowsHitTesting(false)
        }
    }
}
#endif
