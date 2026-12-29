import XCTest

/// Presses the remote and looks at the screen. Notes what's wrong and carries on,
/// so one run finds everything it can.
@MainActor
final class RemoteControl {
    /// What `RobotStatus` in the app says.
    struct Status: Equatable {
        var depth = 0, page = "", place = "", isMenuOpen = false, state = "", title = "", position = 0, error = ""

        init?(_ text: String) {
            let parts = text.components(separatedBy: "|")
            guard parts.count == 8 else { return nil }
            (depth, page, place, isMenuOpen, state) = (Int(parts[0]) ?? 0, parts[1], parts[2], !parts[3].isEmpty, parts[4])
            (title, position, error) = (parts[5], Int(parts[6]) ?? 0, parts[7])
        }
    }

    /// Everything on screen at one moment.
    struct Look {
        struct Item: Equatable {
            let label: String
            let frame: CGRect
            let type: XCUIElement.ElementType
            let isEnabled: Bool
            /// A cover, a picture or a row of a list. There can be thousands, so only some are pressed.
            var isOneOfMany: Bool { frame.height > 230 || (frame.width > 640 && label.range(of: #"\d:\d\d"#, options: .regularExpression) != nil) }
            var kind: String { "\(Int(frame.width / 20)) \(Int(frame.height / 20))" }

            func distance(from other: Item) -> Double { abs(frame.midX - other.frame.midX) + 2 * abs(frame.midY - other.frame.midY) }
        }

        var status: Status?
        var focus: Item?
        var buttons: [Item] = []
        var texts: [String] = []
        var isBusy = false
        var hasDialog = false

        init(_ root: any XCUIElementSnapshot) {
            func label(_ element: any XCUIElementSnapshot) -> String {
                let text = element.label.isEmpty ? element.children.lazy.map(label).first { !$0.isEmpty } ?? "" : element.label
                // A row says "Playing" in place of its number while it plays.
                return text.replacing(#/^(\d+|Playing), /#, with: "").replacing(", Playing", with: "")
            }
            func visit(_ element: any XCUIElementSnapshot, inRow: Bool = false) {
                if element.identifier == "robot" { return status = Status(element.label) }
                let item = Item(label: label(element), frame: element.frame, type: element.elementType, isEnabled: element.isEnabled)
                if element.hasFocus, element.elementType != .application, element.elementType != .window { focus = item }
                switch element.elementType {
                case .button, .cell: if !item.label.isEmpty, CGRect(x: 0, y: 0, width: 1920, height: 1080).contains(CGPoint(x: element.frame.midX, y: element.frame.midY)) { buttons.append(item) }
                case .staticText: texts.append(element.label)
                // In a row it's a track that's downloading, which can take hours.
                case .activityIndicator: if !inRow { isBusy = true }
                case .alert, .sheet, .dialog: hasDialog = true
                default: break
                }
                element.children.forEach { visit($0, inRow: inRow || element.elementType == .button || element.elementType == .cell) }
            }
            visit(root)
        }

        /// Without what changes by itself, to tell whether a press did anything.
        var gist: [String] { texts.filter { $0.range(of: #"^[−-]?\d*:\d\d"#, options: .regularExpression) == nil } + [focus?.label ?? "", status.map { "\($0.depth)\($0.page)\($0.state)\($0.title)" } ?? ""] + buttons.map(\.label) }
    }

    let app = XCUIApplication(), remote = XCUIRemote.shared
    let name: String
    private(set) var problems: [String] = []
    private var link: String?
    static let environment = ProcessInfo.processInfo.environment
    static var server: String { "http://\(environment["HOST"] ?? "127.0.0.1"):\(environment["PORT"] ?? "3921")" }

    init(_ name: String) { self.name = name }

    // MARK: Starting

    /// `link` as in `AppLink`, without the scheme.
    func open(_ link: String?, _ more: [String] = []) {
        self.link = link
        app.launchArguments = ["-robotServer", Self.server] + (Self.environment["TOKEN"].map { ["-robotToken", $0] } ?? []) + (link.map { ["-link", $0] } ?? []) + more
        let wasAsleep = Self.wake()
        // A real Apple TV stops answering the robot when an app is opened over and over in quick succession.
        if Self.environment["HOST"] != nil, app.state != .notRunning {
            app.terminate()
            sleep(7)
        }
        app.launch()
        // After waking, the TV asks who's watching, over the app. Back leaves that as it is.
        if wasAsleep, wait(5, until: { $0.focus != nil }) == nil {
            remote.press(.menu)
            sleep(2)
            app.activate()
        }
        settle()
        // The app opens each part of a link three seconds after the last.
        if let parts = link?.components(separatedBy: "|"), parts.count > 1 {
            sleep(UInt32(3 * (parts.count - 1) + 1))
            settle()
        }
    }

    /// A real Apple TV that's asleep refuses to open apps. The first press only wakes it.
    @discardableResult static func wake() -> Bool {
        guard environment["ASLEEP"] != nil, !isAwake else { return false }
        isAwake = true
        XCUIRemote.shared.press(.home)
        sleep(6)
        return true
    }
    private static var isAwake = false

    func reset() async { _ = try? await URLSession.shared.data(for: { var r = URLRequest(url: URL(string: Self.server + "/api/mock/reset")!); r.httpMethod = "POST"; r.setValue("Bearer demo-session", forHTTPHeaderField: "Authorization"); return r }()) }

    // MARK: Looking

    func look() -> Look? {
        guard app.state == .runningForeground, let root = try? app.snapshot() else { return nil }
        return Look(root)
    }

    /// Waits until nothing is loading or moving, and says so if that takes too long.
    @discardableResult func settle(_ limit: Double = 10) -> Look? {
        let end = Date.now + limit
        var last: Look?
        while Date.now < end {
            guard let now = look() else { return nil }
            if !now.isBusy, now.focus != nil, now.focus == last?.focus, now.status?.depth == last?.status?.depth, now.buttons.count == last?.buttons.count { return now }
            last = now
            usleep(120_000)
        }
        return last
    }

    func wait(_ limit: Double = 10, until condition: (Look) -> Bool) -> Look? {
        let end = Date.now + limit
        while Date.now < end {
            guard let now = look() else { return nil }
            if condition(now) { return now }
            usleep(150_000)
        }
        return nil
    }

    /// When a song starts, a real Apple TV shows it at the top right for about
    /// eight seconds. Until that's gone, Back only puts it away.
    func waitForSongBanner(since began: Date) {
        guard Self.environment["HOST"] != nil else { return }
        let left = 12 - Date.now.timeIntervalSince(began)
        if left > 0 { usleep(UInt32(left * 1_000_000)) }
    }

    // MARK: Pressing

    func press(_ button: XCUIRemote.Button, _ times: Int = 1) {
        for _ in 0..<times {
            remote.press(button)
            usleep(200_000)
        }
    }

    /// Every move, for working out afterwards how something happened.
    private func log(_ text: String) { print("ROBOT-LOG \(name): \(text)") }

    func note(_ problem: String) {
        guard !problems.contains(problem) else { return }
        problems.append(problem)
        print("ROBOT \(name): \(problem)")
        keepPicture("\(name) \(problems.count)".replacingOccurrences(of: "/", with: "-"))
    }

    /// For looking at afterwards.
    func picture(_ what: String) { keepPicture("seen \(what)") }

    private func keepPicture(_ file: String) {
        let picture = XCUIScreen.main.screenshot()
        if let folder = Self.environment["OUT"] {
            try? picture.pngRepresentation.write(to: URL(filePath: folder).appending(path: "\(file).png"))
        } else {
            // A real Apple TV can't write to the Mac, so it goes with the results.
            let attachment = XCTAttachment(screenshot: picture)
            attachment.name = file
            attachment.lifetime = .keepAlways
            XCTContext.runActivity(named: file) { $0.add(attachment) }
        }
    }

    /// Whether the app is still there. Starts it again if not.
    func isAlive(after what: String) -> Bool {
        if app.state == .runningForeground { return true }
        usleep(500_000)
        if app.state == .runningForeground { return true }
        note(app.state == .notRunning ? "crashed: \(what)" : "left the app: \(what)")
        open(link)
        return false
    }

    /// Anything a page shouldn't show with a server that's fine.
    func check(_ look: Look?, _ what: String) {
        guard let look else { return }
        if look.isBusy { note("still loading after 10 seconds: \(what)") }
        // Words to read or listen to, with nothing to select.
        if look.focus == nil, !["about", "lyrics", "guess", "visualizer", "wrapped"].contains(look.status?.page ?? "") { note("nothing has the focus: \(what)") }
        if let text = look.texts.first(where: { $0.hasPrefix("Couldn’t") || $0.hasPrefix("Something went wrong") }) { note("“\(text)”: \(what)") }
        if let error = look.status?.error, !error.isEmpty { note("player says “\(error)”: \(what)") }
    }

    // MARK: Walking

    private var walked: Set<String> = []

    /// Goes after every button it can see, nearest first, and presses it. Scrolls
    /// down for more. `into` names the pages to go over in the same way.
    func walk(_ route: String, into: Set<String> = [], skipping: Set<String> = []) {
        guard let here = settle() else { return note("couldn’t open \(route)") }
        let depth = here.status?.depth ?? 0, page = here.status?.page ?? ""
        walked.insert(page)
        check(here, route)
        var done: Set<String> = [], missed: [String: Int] = [:], many: [String: Int] = [:]
        var lastSeen: Set<String> = [], scrolls = 0, isSecondPass = false
        let end = Date.now + 170
        var stalls = 0, closings = 0

        func isTab(_ item: Look.Item) -> Bool { depth == 0 && item.frame.midY < 110 }

        /// Leaves out all but two of a kind in long lists.
        func isWanted(_ item: Look.Item) -> Bool {
            guard isSecondPass || !isTab(item) else { return false }
            guard item.isEnabled, !done.contains(item.label), missed[item.label, default: 0] < (isSecondPass ? 2 : 1), !skipping.contains(where: item.label.hasPrefix) else { return false }
            // The menu's strip has a test of its own.
            guard depth != 0 || item.frame.minX > 120 else { return false }
            return !item.isOneOfMany || many[item.kind, default: 0] < 2
        }

        while Date.now < end {
            guard let now = settle(5), let focus = now.focus, now.status?.depth == depth else {
                if !isAlive(after: "walking \(route)") { return }
                // A button such as Done closes the page. Open it again for the rest.
                if let now = look()?.status, now.depth < depth, walked.count == 1, let link, closings < 4 {
                    closings += 1
                    open(link)
                    continue
                }
                log("lost: \(look().map { "\($0.status.map { "\($0)" } ?? "no status"), focus \($0.focus?.label ?? "none"), \($0.buttons.count) buttons" } ?? "no look")")
                if !back(to: depth, route) { return }
                stalls += 1
                if stalls > 2, ["guess", "about"].contains(page) { break }
                if stalls > 2 { return note("nothing has the focus on \(route)") }
                press(.down)
                continue
            }
            // Tabs change the rest of the page, so they come last.
            func effort(_ item: Look.Item) -> Double { item.distance(from: focus) + (isTab(item) ? 5000 : 0) }
            guard let target = now.buttons.filter(isWanted).min(by: { effort($0) < effort($1) }) else {
                // Nothing left on this part of the page.
                let seen = Set(now.buttons.map(\.label))
                guard !isSecondPass else { break }
                press(.down, 2)
                scrolls += 1
                let after = settle(4)
                if scrolls > 14 || (after?.focus == focus && seen == lastSeen) {
                    // Back to the top for the tabs, and for anything that couldn't be reached.
                    isSecondPass = true
                    press(.up, scrolls * 2 + 4)
                }
                lastSeen = seen
                continue
            }
            guard let found = go(to: target, depth: depth) else {
                missed[target.label, default: 0] += 1
                continue
            }
            done.insert(target.label)
            log("press “\(target.label)”")
            if target.isOneOfMany {
                many[target.kind, default: 0] += 1
                if many[target.kind] == 1 {
                    hold(target, route, depth)
                    if settle(4)?.focus?.label != target.label, go(to: target, depth: depth) == nil { continue }
                }
            }
            choose(target, from: route, depth: depth, before: found, into: into, skipping: skipping)
        }
        for (label, times) in missed.sorted(by: { $0.key < $1.key }) where times > 1 && !done.contains(label) { note("couldn’t reach “\(label)” on \(route)") }
        if Date.now >= end { print("ROBOT-NOTE \(name): ran out of time on \(route)") }
        print("ROBOT-NOTE \(name): \(route): pressed \(done.count)")
    }

    /// Moves the focus to something on screen, as somebody looking at it would.
    func go(to target: Look.Item, depth: Int) -> Look? {
        var tried: [String: Set<Int>] = [:]
        let directions: [XCUIRemote.Button] = [.up, .down, .left, .right]
        for step in 0..<45 {
            let seen = settle(3)
            guard let now = seen, let focus = now.focus, now.status?.depth == depth else {
                log("gave up on “\(target.label)”: \(seen?.status.map { "\($0)" } ?? "no status"), focus \(seen?.focus?.label ?? "none"), \(seen?.buttons.map(\.label) ?? [])")
                return nil
            }
            if now.status?.isMenuOpen == true { press(.right); continue }
            if focus.label == target.label {
                if step > 12 { print("ROBOT-NOTE \(name): “\(target.label)” took \(step) presses to reach") }
                return now
            }
            // Scrolling moves things, so look for it again.
            let place = now.buttons.first { $0.label == target.label }?.frame ?? target.frame
            let from = focus.frame
            let x = place.midX - from.midX, y = place.midY - from.midY
            let sharesRow = place.minY < from.maxY && from.minY < place.maxY, sharesColumn = place.minX < from.maxX && from.minX < place.maxX
            let across = x > 0 ? 3 : 2, along = y > 0 ? 1 : 0
            var order = sharesRow ? [across, along, 1 - along] : sharesColumn ? [along, across, 5 - across] : y < 0 ? [across, along, 5 - across, 1 - along] : [along, across, 1 - along, 5 - across]
            // From the left edge, Left is the menu.
            if from.minX < 200, depth == 0 { order.removeAll { $0 == 2 } }
            let spot = "\(focus.label) \(Int(from.minX / 40)) \(Int(from.minY / 40))"
            // Been here before with nothing left to try: wander on to somewhere else.
            let choice = order.first { tried[spot]?.contains($0) != true } ?? order[(step * 7 + step / 3) % order.count]
            tried[spot, default: []].insert(choice)
            log("\(["up", "down", "left", "right"][choice]) from “\(focus.label)” towards “\(target.label)”")
            press(directions[choice])
        }
        return nil
    }

    /// The menu that opens when Select is held.
    private func hold(_ item: Look.Item, _ route: String, _ depth: Int) {
        remote.press(.select, forDuration: 1.1)
        usleep(500_000)
        let what = "holding “\(item.label)” on \(route)"
        guard isAlive(after: what), let now = settle(4) else { return }
        guard now.focus?.label != item.label || now.status?.depth != depth else { return }
        press(.menu)
        back(to: depth, what)
    }

    private func choose(_ item: Look.Item, from route: String, depth: Int, before: Look, into: Set<String>, skipping: Set<String>) {
        let what = "“\(item.label)” on \(route)"
        press(.select)
        guard isAlive(after: what), let after = settle() else { return }
        // A system menu hides the page, and the app’s marker with it.
        let isSystemMenu = after.status == nil
        if isSystemMenu {
            press(.menu)
            back(to: depth, what)
            return
        }
        check(after, "after " + what)
        let page = after.status?.page ?? ""
        // Something over the page, such as a menu of choices, has the focus somewhere else.
        let isOver = (after.status?.depth ?? 0) == depth && after.focus.map { focus in !before.buttons.contains { $0.label == focus.label } && abs(focus.frame.midY - item.frame.midY) + abs(focus.frame.midX - item.frame.midX) > 80 } == true
        if after.hasDialog || isOver { press(.menu) }
        else if (after.status?.depth ?? 0) > depth {
            if into.contains(page), !walked.contains(page) { walk("\(route) › \(page)", into: into, skipping: skipping) }
        } else if after.gist == before.gist { print("ROBOT-NOTE \(name): nothing seemed to happen: \(what)") }
        guard back(to: depth, what), let now = settle(4) else { return }
        // Back should return to where you were. A button that changed its name is fine.
        if (after.status?.depth ?? 0) > depth, let focus = now.focus, focus.label != item.label, now.buttons.contains(where: { $0.label == item.label }) {
            note("Back went to “\(focus.label)” instead of \(what)")
        }
    }

    /// Chooses from a menu or an alert.
    func pick(_ name: String) {
        // Menus and alerts are the system's, so this goes by what has the focus.
        for direction in [XCUIRemote.Button.down, .up, .right, .left] {
            for _ in 0..<9 {
                let before = look()?.focus
                if before?.label == name {
                    press(.select)
                    sleep(1)
                    return
                }
                press(direction)
                if look()?.focus == before { break }
            }
        }
        note("couldn’t choose “\(name)”. It has \(look()?.buttons.map(\.label) ?? [])")
    }

    @discardableResult func back(to depth: Int, _ what: String) -> Bool {
        for _ in 0..<5 {
            guard let now = settle(4) else { return isAlive(after: "Back from " + what) }
            if (now.status?.depth ?? 0) <= depth, !now.hasDialog { return true }
            press(.menu)
        }
        note("Back didn’t return from \(what)")
        return false
    }

    func finish(file: StaticString = #filePath, line: UInt = #line) {
        if !problems.isEmpty { XCTFail(problems.map { "• " + $0 }.joined(separator: "\n"), file: file, line: line) }
    }
}
