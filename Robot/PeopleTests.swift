import XCTest

/// Several people on one TV: demo, and alex and jo.reed, who the pretend server
/// knows too. Each has their name as the password.
final class PeopleTests: XCTestCase {
    private struct People: Decodable {
        struct Queue: Decodable { let by: String; let title: String?; let position: Double }
        let queues: [String: Queue], ended: [String], seen: [String: Int], heard: [[String]], players: [String]
    }

    @MainActor private func people(_ change: String = "") async -> People? {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/people?\(change)")!) else { return nil }
        return try? JSONDecoder().decode(People.self, from: data)
    }

    private let everybody = ["-robotPeople", "alex,jo.reed", "-screensaverAfter", "0"]

    @MainActor private func isAsking(_ look: RemoteControl.Look) -> Bool { look.texts.contains("Who’s listening?") && look.focus != nil }

    /// Goes to the circle in the menu, from any main page.
    @MainActor private func openWho(as name: String, _ robot: RemoteControl) {
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.up, 9)
        if robot.settle(3)?.focus?.label.hasPrefix("\(name), change who") != true { robot.note("the top of the menu is \(robot.look()?.focus?.label ?? "nothing") instead of \(name)") }
        robot.picture("people menu \(name)")
        robot.press(.select)
        if robot.wait(5, until: isAsking) == nil { robot.note("the circle doesn’t ask who’s listening") }
    }

    /// From one circle to another, which are in the order they were added.
    @MainActor private func choose(_ name: String, _ robot: RemoteControl) {
        robot.press(.left, 4)
        for _ in 0..<4 where robot.settle(3)?.focus?.label.hasPrefix(name) != true { robot.press(.right) }
        if robot.look()?.focus?.label.hasPrefix(name) != true { robot.note("couldn’t reach \(name), only \(robot.look()?.focus?.label ?? "nothing")") }
        robot.press(.select)
    }

    @MainActor private func expectDiscover(_ what: String, _ robot: RemoteControl) {
        if robot.wait(12, until: { $0.status?.place == "discover" && $0.status?.depth == 0 && $0.focus != nil && $0.texts.contains("Recommended artists") }) == nil {
            robot.note("\(what), Discover doesn’t open: \(robot.look()?.status?.page ?? "no page"), \(robot.look()?.focus?.label ?? "nothing") is selected")
        }
        if robot.look()?.status?.isMenuOpen == true { robot.note("\(what), the menu is still open") }
    }

    /// The music stops with the switch, and waits for whoever it belongs to.
    @MainActor func testSwitchesAndComesBack() async {
        let robot = RemoteControl("switching")
        await robot.reset()
        robot.open("play?id=144&title=Seasons|who", everybody)
        guard let asked = robot.wait(8, until: isAsking) else { robot.note("doesn’t ask: \(robot.look()?.texts ?? [])"); return robot.finish() }
        robot.picture("people asking while playing")
        if asked.focus?.label.hasPrefix("demo") != true { robot.note("\(asked.focus?.label ?? "nothing") is selected instead of demo") }
        for text in ["Changing person stops the music.", "Listening now"] where !asked.texts.contains(text) && !asked.buttons.contains(where: { $0.label.contains(text) }) { robot.note("doesn’t say “\(text)”") }

        robot.press(.menu)
        if robot.wait(5, until: { $0.status?.page == "player" && $0.status?.state == "playing" }) == nil { robot.note("Back doesn’t return to the music: \(robot.look()?.status?.state ?? "gone")") }
        let playing = robot.look()?.status?.title ?? ""

        robot.open("play?id=144&title=Seasons|who", everybody)
        _ = robot.wait(8, until: isAsking)
        choose("alex", robot)
        expectDiscover("after choosing alex", robot)
        robot.picture("people alex")
        if robot.look()?.status?.state != "idle" { robot.note("the music goes on after a switch: \(robot.look()?.status?.state ?? "")") }
        sleep(1)
        let left = await people()
        if left?.queues["demo"]?.title != playing { robot.note("demo’s queue wasn’t kept: \(left?.queues.description ?? "")") }
        if left?.queues["alex"] != nil { robot.note("alex got a queue") }
        if left?.players != ["alex"] { robot.note("the TV is shown to \(left?.players ?? [])") }
        if robot.look()?.buttons.contains(where: { $0.label == "Pick up" }) == true { robot.note("alex is offered demo’s queue") }

        openWho(as: "alex", robot)
        choose("demo", robot)
        if robot.wait(12, until: { $0.focus?.label == "Pick up" && $0.texts.contains("Pick up where you left off") }) == nil { robot.note("demo isn’t offered their queue: \(robot.look()?.focus?.label ?? "nothing") is selected, among \(robot.look()?.texts.prefix(12) ?? [])") }
        robot.picture("people back again")
        robot.press(.select)
        if robot.wait(8, until: { $0.status?.state == "playing" && $0.status?.title == playing }) == nil { robot.note("Pick up plays \(robot.look()?.status?.title ?? "nothing") instead of \(playing)") }
        await robot.reset()
        robot.finish()
    }

    /// As from the Home Screen, whose albums are whoever's was on last.
    @MainActor func testOpensAnAlbumForSomebody() async {
        let robot = RemoteControl("albums for somebody")
        await robot.reset()
        func album(for id: String) -> String { "album?id=5&title=Album&person=" + "\(RemoteControl.server) \(id)".addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
        func expectAlbum(_ what: String) {
            if robot.wait(10, until: { $0.status?.page == "album" && $0.status?.depth == 1 && $0.focus != nil }) == nil { robot.note("\(what), the album doesn’t open: \(robot.look()?.status?.page ?? "no page")") }
        }
        robot.open(album(for: "2"), everybody)
        expectAlbum("with nothing playing")
        robot.press(.menu)
        expectDiscover("after Back from the album", robot)
        openWho(as: "alex", robot)

        // Whoever is on asks for nothing.
        robot.open("play?id=144&title=Seasons|" + album(for: "1"), everybody)
        expectAlbum("for whoever is on")
        if robot.look()?.status?.state != "playing" { robot.note("their own album stops the music") }

        robot.open("play?id=144&title=Seasons|" + album(for: "2"), everybody)
        if robot.wait(8, until: { self.isAsking($0) && $0.focus?.label.hasPrefix("alex") == true }) == nil { robot.note("doesn’t ask before stopping the music, with alex selected: \(robot.look()?.focus?.label ?? "nothing")") }
        robot.picture("people album for alex")
        robot.press(.select)
        expectAlbum("after choosing alex")
        if robot.look()?.status?.state != "idle" { robot.note("the music goes on after choosing alex") }

        robot.open(album(for: "9"), everybody)
        if robot.wait(8, until: isAsking) == nil { robot.note("doesn’t ask when it’s for somebody who was removed") }
        robot.press(.select)
        expectDiscover("after that", robot)
        await robot.reset()
        robot.finish()
    }

    @MainActor func testAsksAfterAWhile() async {
        let robot = RemoteControl("asking")
        await robot.reset()
        func opens(_ away: Int, _ more: [String], asks: Bool, _ what: String) {
            robot.open(nil, ["-robotAway", String(away)] + more)
            sleep(2)
            let isAsked = robot.settle(4).map(isAsking) == true
            if isAsked != asks { robot.note("\(asks ? "doesn’t ask" : "asks") \(what)") }
        }
        opens(3600, everybody, asks: false, "after an hour")
        opens(5 * 3600, ["-screensaverAfter", "0"], asks: false, "with one person")
        opens(5 * 3600, everybody + ["-askWho", "Never"], asks: false, "when it never should")
        opens(30, everybody + ["-askWho", "Every time"], asks: false, "after half a minute")
        opens(90, everybody + ["-askWho", "Every time"], asks: true, "every time")
        opens(5 * 3600, everybody, asks: true, "after five hours")
        // Choosing who was on already is one press.
        robot.press(.select)
        expectDiscover("after carrying on as demo", robot)
        opens(5 * 3600, everybody, asks: true, "after five hours, again")
        robot.press(.menu)
        if !robot.app.wait(for: .runningBackground, timeout: 4) { robot.note("Back doesn’t leave the app when it asked") }
        robot.finish()
    }

    @MainActor func testASessionThatEnded() async {
        let robot = RemoteControl("session ended")
        await robot.reset()
        _ = await people("end=alex")
        robot.open("who", everybody)
        let says = { (look: RemoteControl.Look) in look.texts.contains("Sign in again") || look.buttons.contains { $0.label.contains("Sign in again") } }
        if robot.wait(8, until: { self.isAsking($0) && says($0) }) == nil { robot.note("doesn’t say that alex has to sign in again") }
        robot.picture("people alex’s session ended")
        choose("alex", robot)
        robot.picture("people sign in again")
        type("alex", into: robot.app.secureTextFields.firstMatch, robot)
        robot.picture("people signing in again")
        expectDiscover("after signing in again", robot)
        openWho(as: "alex", robot)
        if robot.look().map(says) == true { robot.note("still says to sign in again") }

        // It ends while they're on, which the next page they open finds out.
        robot.press(.select)
        expectDiscover("after choosing whoever is on", robot)
        _ = await people("end=alex")
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.down, 3)
        robot.press(.select)
        if robot.wait(10, until: { self.isAsking($0) && says($0) && $0.focus?.label.hasPrefix("alex") == true }) == nil { robot.note("a session that ends doesn’t ask who’s listening, with alex selected. \(robot.look()?.focus?.label ?? "nothing") is") }
        robot.picture("people ended while on")
        choose("demo", robot)
        expectDiscover("after alex’s session ended", robot)
        await robot.reset()
        robot.finish()
    }

    /// Types into the field that comes next, and then into those that follow it: the
    /// keyboard's last key goes on to them.
    @MainActor private func type(_ texts: String..., into field: XCUIElement, _ robot: RemoteControl) {
        guard field.waitForExistence(timeout: 8) else { return robot.note("no field for \(texts)") }
        for _ in 0..<5 where !field.hasFocus { robot.press(.down) }
        robot.press(.select)
        for (index, text) in texts.enumerated() {
            sleep(2)
            robot.app.typeText(text)
            let key = robot.app.descendants(matching: .any)[index == texts.count - 1 ? "done" : "next"].firstMatch
            guard key.waitForExistence(timeout: 3) else { return robot.note("no way to finish typing \(text)") }
            for _ in 0..<5 where !key.hasFocus { robot.press(.down) }
            robot.press(.select)
        }
        sleep(1)
    }

    /// Goes down Settings to a row.
    @MainActor private func reach(_ row: String, _ robot: RemoteControl) {
        for button in [XCUIRemote.Button.down, .up] {
            for _ in 0..<20 where robot.settle(3)?.focus?.label.hasPrefix(row) != true { robot.press(button) }
        }
        if robot.look()?.focus?.label.hasPrefix(row) != true { robot.note("couldn’t reach “\(row)” in Settings") }
    }

    /// Each has their own settings, and a new person the usual ones.
    @MainActor func testAddsAndRemoves() async {
        let robot = RemoteControl("adding")
        await robot.reset()
        robot.open("settings", ["-screensaverAfter", "0"])
        reach("Autoplay", robot)
        robot.press(.select)
        if robot.wait(3, until: { $0.focus?.label.contains("Off") == true }) == nil { robot.note("Autoplay doesn’t turn off") }
        reach("demo", robot)
        if robot.look()?.focus?.label.contains("Sign out") != true { robot.note("alone, demo’s row says \(robot.look()?.focus?.label ?? "")") }
        reach("Add a person", robot)
        robot.press(.select)
        let name = robot.app.textFields.element(boundBy: 1)
        if !name.waitForExistence(timeout: 6) || !name.hasFocus { robot.note("adding doesn’t start on Username") }
        robot.picture("people adding")
        robot.press(.menu)
        if robot.wait(5, until: { $0.focus?.label.hasPrefix("Add a person") == true }) == nil { robot.note("Back from adding selects \(robot.look()?.focus?.label ?? "nothing")") }
        robot.press(.select)
        type("alex", "alex", into: name, robot)
        expectDiscover("after adding alex", robot)

        openWho(as: "alex", robot)
        robot.press(.menu)
        robot.open("settings", everybody)
        reach("Autoplay", robot)
        if robot.look()?.focus?.label.contains("On") != true { robot.note("a new install starts with Autoplay \(robot.look()?.focus?.label ?? "")") }
        robot.press(.select)
        openWho(as: "demo", robot)
        choose("jo.reed", robot)
        expectDiscover("after choosing jo.reed", robot)
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.down, 9)
        robot.press(.select)
        reach("Autoplay", robot)
        if robot.look()?.focus?.label.contains("On") != true { robot.note("jo.reed got demo’s Autoplay") }
        robot.picture("people settings")
        reach("jo.reed", robot)
        if robot.look()?.focus?.label.contains("Listening now") != true { robot.note("jo.reed’s row says \(robot.look()?.focus?.label ?? "")") }
        robot.picture("people settings rows")
        reach("alex", robot)
        robot.press(.select)
        sleep(1)
        robot.picture("people choices for alex")
        robot.pick("Remove from this TV")
        sleep(2)
        robot.picture("people removing alex")
        robot.pick("Remove")
        if robot.wait(5, until: { look in !look.buttons.contains { $0.label.hasPrefix("alex") } && look.focus != nil }) == nil { robot.note("alex is still there") }
        sleep(1)
        let ended = await people()?.ended ?? []
        if ended != ["alex"] { robot.note("the sessions that ended are \(ended)") }
        await robot.reset()
        robot.finish()
    }
}
