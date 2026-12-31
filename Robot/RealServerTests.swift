import XCTest

/// Opens the main pages and plays music with a real Aurral server, for
/// `Tools/real_servers.py`. Presses nothing that adds or changes music.
final class RealServerTests: XCTestCase {
    @MainActor func testWorksWithARealServer() {
        guard RemoteControl.environment["TOKEN"] != nil else { return }
        let robot = RemoteControl("real"), albums = (RemoteControl.environment["ALBUMS"] ?? "").split(separator: ",")
        for link in ["library", "albums", "artists", "tracks", "genres", "favorites", "playlists", "flows", "activity", "listening", "discover", "explore", "releases", "trending", "search", "settings", "devices"] {
            robot.open(link)
            if robot.isAlive(after: "opening \(link)") { robot.check(robot.settle(), "opening \(link)") }
            // Only a server that's too old is told so, and only where something is missing.
            let isOld = ["3.3", "3.4"].contains { (RemoteControl.environment["VERSION"] ?? "").hasPrefix($0) } && ["activity", "explore"].contains(link)
            let isTold = robot.wait(isOld ? 6 : 0.5, until: { $0.texts.contains { $0.contains("needs a newer Aurral") } }) != nil
            if isTold != isOld { robot.note(isOld ? "doesn’t say the server is too old: \(link)" : "says the server is too old: \(link)") }
            robot.picture(link)
        }
        // One of each kind of file.
        for album in albums {
            robot.open("play?id=\(album)&title=Album")
            if robot.isAlive(after: "playing album \(album)"), robot.wait(15, until: { $0.status?.state == "playing" && ($0.status?.position ?? 0) >= 2 }) == nil {
                robot.note("nothing plays: album \(album). \(robot.look()?.status.map { "\($0)" } ?? "")")
            }
        }
        robot.picture("player")
        let first = robot.look()?.status?.title
        if let now = robot.settle(), let next = now.buttons.first(where: { $0.label == "Next" }), robot.go(to: next, depth: now.status?.depth ?? 0) != nil {
            robot.press(.select)
            if robot.wait(10, until: { $0.status?.title != first && $0.status?.state == "playing" }) == nil { robot.note("Next didn’t play the next song") }
        } else { robot.note("couldn’t reach Next") }
        robot.finish()
    }

    // MARK: Two people

    @MainActor private func isAsking(_ look: RemoteControl.Look) -> Bool { look.texts.contains("Who’s listening?") && look.focus != nil }

    @MainActor private func choose(_ name: String, _ robot: RemoteControl) {
        for _ in 0..<4 where (robot.look()?.status?.depth ?? 0) > 0 { robot.press(.menu); sleep(1) }
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.up, 9)
        robot.press(.select)
        if robot.wait(6, until: isAsking) == nil { robot.note("couldn’t open Who’s listening, only \(robot.look()?.focus?.label ?? "nothing")") }
        robot.picture("asking for \(name)")
        robot.press(.left, 4)
        for _ in 0..<4 where robot.settle(3)?.focus?.label.hasPrefix(name) != true { robot.press(.right) }
        robot.press(.select)
    }

    /// Into the field that's selected, and those after it.
    @MainActor private func type(_ texts: [String], into field: XCUIElement, _ robot: RemoteControl) {
        guard field.waitForExistence(timeout: 8) else { return robot.note("no field to type in") }
        for _ in 0..<5 where !field.hasFocus { robot.press(.down) }
        robot.press(.select)
        for (index, text) in texts.enumerated() {
            sleep(2)
            robot.app.typeText(text)
            let key = robot.app.descendants(matching: .any)[index == texts.count - 1 ? "done" : "next"].firstMatch
            guard key.waitForExistence(timeout: 3) else { return robot.note("no way to finish typing") }
            for _ in 0..<5 where !key.hasFocus { robot.press(.down) }
            robot.press(.select)
        }
        sleep(1)
    }

    @MainActor private func expectDiscover(_ what: String, _ robot: RemoteControl) {
        if robot.wait(15, until: { $0.status?.place == "discover" && $0.status?.depth == 0 && $0.focus != nil && !self.isAsking($0) }) == nil { robot.note("\(what), Discover doesn’t open: \(robot.look()?.texts.prefix(8) ?? [])") }
    }

    @MainActor private func ask(_ method: String, _ path: String, _ body: [String: String]?, _ token: String?) async -> [String: Any] {
        var request = URLRequest(url: URL(string: "\(RemoteControl.server)/api\(path)")!)
        request.httpMethod = method
        request.httpBody = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Somebody else signs in, each finds their own music again, and a session that
    /// ended only asks for that person's password.
    @MainActor func testTwoPeopleOnARealServer() async {
        guard let token = RemoteControl.environment["TOKEN"], !["3.3", "3.4"].contains(where: { (RemoteControl.environment["VERSION"] ?? "").hasPrefix($0) }) else { return }
        let robot = RemoteControl("two people"), albums = (RemoteControl.environment["ALBUMS"] ?? "").split(separator: ",")
        let name = "casey\(Int.random(in: 1000...9999))", password = "casey-password"
        let made = await ask("POST", "/users", ["username": name, "password": password], token)
        guard let id = made["id"] ?? (made["user"] as? [String: Any])?["id"] else { robot.note("couldn’t make a second account: \(made)"); return robot.finish() }
        func plays(_ album: Substring) -> String {
            robot.wait(15, until: { $0.status?.state == "playing" && ($0.status?.position ?? 0) >= 3 })?.status?.title ?? { robot.note("album \(album) doesn’t play"); return "" }()
        }
        func expectOwnQueue(_ title: String, of name: String) {
            if robot.wait(15, until: { $0.focus?.label == "Pick up" }) == nil { robot.note("\(name) isn’t offered their queue, \(robot.look()?.focus?.label ?? "nothing") is selected"); return }
            robot.picture("back to \(name)")
            robot.press(.select)
            if robot.wait(10, until: { $0.status?.state == "playing" && $0.status?.title == title }) == nil { robot.note("Pick up plays \(robot.look()?.status?.title ?? "nothing") for \(name) instead of \(title)") }
        }

        // Demo plays something, and somebody else is added meanwhile.
        robot.open("play?id=\(albums[0])&title=Album|settings", ["-screensaverAfter", "0"])
        _ = plays(albums[0])
        for button in [XCUIRemote.Button.down, .up] { for _ in 0..<20 where robot.settle(3)?.focus?.label.hasPrefix("Add a person") != true { robot.press(button) } }
        robot.press(.select)
        type([name, password], into: robot.app.textFields.element(boundBy: 1), robot)
        expectDiscover("after adding \(name)", robot)
        robot.picture("added")
        if robot.look()?.status?.state != "idle" { robot.note("demo’s music goes on for \(name)") }
        sleep(2)
        if robot.look()?.buttons.contains(where: { $0.label == "Pick up" }) == true { robot.note("\(name) is offered demo’s queue") }

        // The songs are short, so it can be further on than when this began.
        let queue = await ask("GET", "/play-queue", nil, token)["queue"] as? [String: Any], songs = queue?["tracks"] as? [[String: Any]] ?? []
        let first = (queue?["currentIndex"] as? Int).flatMap { songs.indices.contains($0) ? songs[$0]["title"] as? String : nil } ?? ""
        if first.isEmpty { robot.note("the server has no queue for demo: \(queue ?? [:])") }
        choose("demo", robot)
        expectDiscover("after going back to demo", robot)
        expectOwnQueue(first, of: "demo")
        choose(name, robot)
        expectDiscover("after going back to \(name)", robot)

        // Changing the password elsewhere ends their session here.
        _ = await ask("PATCH", "/users/\(id)", ["currentPassword": password, "password": password + "-2"], await ask("POST", "/auth/login", ["username": name, "password": password], nil)["token"] as? String)
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.down, 3)
        robot.press(.select)
        if robot.wait(15, until: { look in self.isAsking(look) && (look.texts.contains("Sign in again") || look.buttons.contains { $0.label.contains("Sign in again") }) }) == nil { robot.note("an ended session doesn’t ask to sign in again: \(robot.look()?.texts.prefix(8) ?? [])") }
        robot.picture("ended")
        robot.press(.left, 4)
        for _ in 0..<4 where robot.settle(3)?.focus?.label.hasPrefix(name) != true { robot.press(.right) }
        robot.press(.select)
        type([password + "-2"], into: robot.app.secureTextFields.firstMatch, robot)
        expectDiscover("after signing in again", robot)
        robot.picture("signed in again")
        choose("demo", robot)
        expectDiscover("with demo, whose session goes on", robot)
        robot.finish()
    }
}
