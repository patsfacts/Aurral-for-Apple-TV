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
