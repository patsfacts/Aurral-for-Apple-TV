import XCTest

/// Plays something from each kind of page, and works the player.
final class PlayTests: XCTestCase {
    @MainActor private func plays(_ robot: RemoteControl, _ what: String) {
        guard robot.isAlive(after: what) else { return }
        if robot.wait(12, until: { $0.status?.state == "playing" && ($0.status?.position ?? 0) >= 1 }) == nil {
            robot.note("nothing plays: \(what). \(robot.look()?.status.map { "\($0)" } ?? "")")
        }
    }

    @MainActor private func find(_ label: String, _ robot: RemoteControl) -> Bool {
        if let now = robot.wait(8, until: { $0.buttons.contains { $0.label == label } }), let target = now.buttons.first(where: { $0.label == label }), robot.go(to: target, depth: now.status?.depth ?? 0) != nil { return true }
        robot.note("couldn’t reach “\(label)” on \(robot.look()?.status?.place ?? "")")
        return false
    }

    @MainActor func testPlaysFromEachPage() {
        let robot = RemoteControl("play")
        for (link, button) in [("album?id=1&title=Seamless", "Play"), ("playlist?id=mix&title=Road%20trip", "Play"), ("artist?id=1&title=Artist", "Play"), ("tracks", "Shuffle"), ("favorites", "Shuffle")] {
            robot.open(link)
            if find(button, robot) { robot.press(.select); plays(robot, "“\(button)” on \(link)") }
        }
        robot.finish()
    }

    /// A play the server will never take is dropped, so it doesn't block the rest. One that's only put off is sent with the next.
    @MainActor func testKeepsAPlayTheServerPutsOff() async {
        struct Server: Decodable { let heard: [String]; let refusing: Int }
        func server(_ query: String = "") async -> Server? {
            guard let url = URL(string: "\(RemoteControl.server)/api/mock/plays\(query)"), let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return try? JSONDecoder().decode(Server.self, from: data)
        }
        let robot = RemoteControl("plays put off")
        await robot.reset()
        _ = await server("?refuse=400,429")
        // All in one go, as opening the app again makes it forget everything here. Previous only rewinds at first, and then goes back to Part 4.
        // Without the visualizer, which would cover the buttons after 30 seconds.
        robot.open("playlist?id=mix&title=Road%20trip", ["-screensaverAfter", "0"])
        for (button, song, left) in [("Part 4", "Part 4", 1), ("Next", "Part 3", 0), ("Previous", "Part 4", 0)] {
            guard let now = robot.wait(10, until: { $0.buttons.contains { $0.label.hasPrefix(button) } }), let target = now.buttons.first(where: { $0.label.hasPrefix(button) }), robot.go(to: target, depth: now.status?.depth ?? 0) != nil else {
                robot.note("couldn’t reach \(button). It has \(robot.look()?.buttons.map(\.label) ?? []), and \(robot.look()?.focus?.label ?? "nothing") is selected on \(robot.look()?.status?.place ?? "")")
                robot.picture("plays put off")
                break
            }
            let before = await server()
            robot.press(.select)
            if button == "Previous" { robot.press(.select) }
            if robot.wait(10, until: { $0.status?.title.hasPrefix(song) == true && $0.status?.state == "playing" && ($0.status?.position ?? 99) < 9 }) == nil { robot.note("\(button) doesn’t play \(song)") }
            // Half of a song has to be heard, and it has to be longer than 30 seconds.
            var after = before
            for _ in 0..<45 where after?.heard == before?.heard && after?.refusing == before?.refusing {
                sleep(1)
                after = await server()
            }
            if after?.refusing != left { robot.note("after \(button), \(after?.refusing ?? -1) refusals are left instead of \(left)") }
        }
        sleep(2)
        let heard = await server()?.heard.map { String($0.prefix(6)) } ?? []
        if heard != ["Part 3", "Part 4"] { robot.note("the server heard \(heard) instead of Part 3, which it put off, and Part 4") }
        await robot.reset()
        robot.finish()
    }

    @MainActor func testWorksThePlayer() {
        let robot = RemoteControl("player")
        robot.open("play?id=1&title=Seamless")
        plays(robot, "opening an album from a link")
        robot.press(.playPause)
        if robot.wait(4, until: { $0.status?.state == "paused" }) == nil { robot.note("Play/Pause didn’t pause") }
        robot.press(.playPause)
        if robot.wait(4, until: { $0.status?.state == "playing" }) == nil { robot.note("Play/Pause didn’t carry on") }
        let first = robot.look()?.status?.title
        if find("Next", robot) {
            robot.press(.select)
            if robot.wait(6, until: { $0.status?.title != first && $0.status?.state == "playing" }) == nil { robot.note("Next didn’t play the next song") }
        }
        // It carries on by itself after Back, all the way out.
        robot.back(to: 0, "the player")
        plays(robot, "leaving the player")
        robot.finish()
    }

    @MainActor func testSearchesAndOpensAResult() {
        let robot = RemoteControl("search")
        robot.open("search")
        robot.app.typeText("seam")
        guard robot.wait(10, until: { $0.texts.contains("Seamless") || $0.buttons.contains { $0.label.contains("Seamless") } }) != nil else { robot.note("no results for “seam”"); return robot.finish() }
        for _ in 0..<8 where robot.settle(3)?.focus?.label.contains("Seamless") != true { robot.press(.down) }
        robot.press(.select)
        if robot.isAlive(after: "opening a search result") {
            if robot.wait(8, until: { ($0.status?.depth ?? 0) > 0 }) == nil { robot.note("a search result didn’t open") }
            robot.check(robot.settle(), "opening a search result")
            robot.back(to: 0, "a search result")
        }
        robot.finish()
    }
}
