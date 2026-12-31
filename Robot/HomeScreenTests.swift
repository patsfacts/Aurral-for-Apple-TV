import XCTest

/// The albums above the Home Screen, with real sign-ins to the pretend server, as
/// the row reads them from the keychain. Needs a simulator of its own, SHELF=1, and
/// a door on DOOR: the test signs everybody out, and shuts the server.
final class HomeScreenTests: XCTestCase {
    @MainActor private static let home = XCUIApplication(bundleIdentifier: "com.apple.HeadBoard")

    @MainActor private func type(_ texts: [String], _ robot: RemoteControl) {
        for (index, text) in texts.enumerated() {
            sleep(2)
            robot.app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
            robot.app.typeText(text)
            let key = robot.app.descendants(matching: .any)[index == texts.count - 1 ? "done" : "next"].firstMatch
            guard key.waitForExistence(timeout: 3) else { return robot.note("no way to finish typing \(text)") }
            for _ in 0..<5 where !key.hasFocus { robot.press(.down) }
            robot.press(.select)
        }
    }

    /// What the Home Screen shows, if it lets itself be read.
    @MainActor private func shelf(_ what: String, says title: String?, _ robot: RemoteControl) {
        robot.press(.home)
        sleep(2)
        // The row belongs to the app that's selected, which is the last of the few there are.
        robot.press(.right, 5)
        sleep(8)
        robot.picture("shelf \(what)")
        guard let root = try? Self.home.snapshot() else { return robot.note("\(what): the Home Screen can’t be read") }
        var said: [String] = []
        func visit(_ element: any XCUIElementSnapshot) {
            if !element.label.isEmpty { said.append(element.label) }
            element.children.forEach(visit)
        }
        visit(root)
        print("ROBOT-LOG shelf \(what): \(said.prefix(40))")
        let titles = said.filter { $0.hasPrefix("Recently added") || $0.hasPrefix("Jump back in") }, albums = said.filter { $0.contains(" · ") && !titles.contains($0) }
        guard let title else {
            if !titles.isEmpty || !albums.isEmpty { robot.note("\(what): still shows \(titles) \(albums)") }
            return
        }
        if titles != [title] { robot.note("\(what): the title is \(titles) instead of \(title)") }
        if albums.count < 3 { robot.note("\(what): only shows \(albums)") }
    }

    @MainActor private func door(_ mode: String) async {
        _ = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/door?token=demo-session&port=\(RemoteControl.environment["DOOR"] ?? "0")&mode=\(mode)")!)
        sleep(1)
    }

    @MainActor private func back(_ robot: RemoteControl) {
        robot.app.activate()
        _ = robot.app.wait(for: .runningForeground, timeout: 10)
        sleep(3)
    }

    @MainActor private func signsIn(_ port: String, _ robot: RemoteControl) async -> Bool {
        await robot.reset()
        await door("ok")
        // Not as a robot: this one is signed in for real.
        robot.app.launchArguments = ["-screensaverAfter", "0"]
        robot.app.launch()
        sleep(4)
        let address = robot.app.textFields.element(boundBy: 0)
        guard address.waitForExistence(timeout: 8) else { robot.note("no sign-in page: \(robot.look()?.texts.prefix(6) ?? [])"); return false }
        for _ in 0..<5 where !address.hasFocus { robot.press(.up) }
        robot.press(.select)
        type(["http://127.0.0.1:\(port)", "demo", "demo"], robot)
        sleep(6)
        return true
    }

    /// The server goes away while the app is open. The row was loaded before that, and
    /// comes back after another app was selected. Look at the covers in the pictures.
    @MainActor func testKeepsTheCoversOnTheHomeScreen() async {
        guard RemoteControl.environment["SHELF"] != nil, let port = RemoteControl.environment["DOOR"] else { return }
        let robot = RemoteControl("covers")
        guard await signsIn(port, robot) else { return robot.finish() }
        shelf("a loaded", says: "Recently added", robot)
        back(robot)
        await door("gone")
        shelf("b server off", says: "Recently added", robot)
        robot.press(.left)
        sleep(4)
        shelf("c after another app", says: "Recently added", robot)
        robot.press(.left)
        sleep(60)
        shelf("d a minute later", says: "Recently added", robot)
        await door("ok")
        robot.press(.left)
        sleep(2)
        shelf("e server on", says: "Recently added", robot)
        robot.finish()
    }

    @MainActor func testKeepsPeopleApartOnTheHomeScreen() async {
        guard RemoteControl.environment["SHELF"] != nil, let port = RemoteControl.environment["DOOR"] else { return }
        let robot = RemoteControl("shelf")
        guard await signsIn(port, robot) else { return robot.finish() }
        robot.picture("shelf signed in")
        shelf("1 demo alone", says: "Recently added", robot)

        back(robot)
        // The menu's circle asks who's listening once there are several, so the first is added in Settings.
        for _ in 0..<8 { robot.press(.left) }
        robot.press(.down, 9)
        robot.press(.select)
        sleep(2)
        for _ in 0..<24 where robot.look()?.focus?.label.hasPrefix("Add a person") != true { robot.press(.down) }
        robot.press(.select)
        sleep(2)
        robot.press(.select)
        type(["alex", "alex"], robot)
        sleep(6)
        robot.picture("shelf alex added")
        shelf("2 alex", says: "Recently added · alex", robot)

        // Without the server, each still has their own.
        await door("gone")
        shelf("3 alex, server off", says: "Recently added · alex", robot)
        back(robot)
        choose("demo", robot)
        shelf("4 demo, server off", says: "Recently added · demo", robot)
        await door("ok")

        back(robot)
        openWho(robot)
        robot.press(.left, 4)
        for _ in 0..<4 where robot.look()?.focus?.label.hasPrefix("alex") != true { robot.press(.right) }
        robot.remote.press(.select, forDuration: 1.2)
        sleep(1)
        robot.pick("Remove from this TV")
        sleep(2)
        robot.pick("Remove")
        sleep(3)
        shelf("5 alex removed", says: "Recently added", robot)

        back(robot)
        for _ in 0..<3 { robot.press(.menu); sleep(1) }
        back(robot)
        for _ in 0..<8 { robot.press(.left) }
        robot.press(.down, 9)
        robot.press(.select)
        sleep(2)
        for _ in 0..<24 where robot.look()?.focus?.label.hasPrefix("demo") != true { robot.press(.down) }
        robot.press(.select)
        sleep(1)
        robot.pick("Sign out")
        sleep(4)
        robot.picture("shelf signed out")
        shelf("6 nobody", says: nil, robot)
        robot.finish()
    }

    @MainActor private func openWho(_ robot: RemoteControl) {
        for _ in 0..<8 { robot.press(.left) }
        robot.press(.up, 9)
        robot.press(.select)
        if robot.wait(6, until: { $0.texts.contains("Who’s listening?") }) == nil { robot.note("couldn’t open Who’s listening: \(robot.look()?.focus?.label ?? "nothing")") }
    }

    @MainActor private func choose(_ name: String, _ robot: RemoteControl) {
        openWho(robot)
        robot.press(.left, 4)
        for _ in 0..<4 where robot.look()?.focus?.label.hasPrefix(name) != true { robot.press(.right) }
        robot.press(.select)
        sleep(4)
    }
}
