import XCTest

/// Long lists, with a big library on a slow server.
final class ScrollTests: XCTestCase {
    /// Holding Down shouldn't catch up with what has loaded, so a slow server gets as far as a fast one.
    @MainActor func testScrollingOutrunsNothing() async throws {
        let robot = RemoteControl("scroll")
        func ask(_ what: String) async throws { _ = try await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/library?token=demo-session&\(what)")!) }
        func distance() -> Int {
            robot.open("albums", ["-albumSort", "name"])
            guard robot.wait(20, until: { $0.buttons.contains { $0.label.hasPrefix("Album 0") } }) != nil else { robot.note("the albums never came"); return 0 }
            for _ in 0..<4 where robot.settle(3)?.focus?.label.hasPrefix("Album 0") != true { robot.press(.down) }
            robot.remote.press(.down, forDuration: 15)
            let end = robot.wait(8, until: { $0.focus?.label.hasPrefix("Album ") == true })?.focus?.label ?? ""
            if end.isEmpty { robot.note("lost the selection: \(robot.look()?.focus?.label ?? "nothing")") }
            return Int(end.dropFirst(6).prefix(5)) ?? 0
        }
        await robot.reset()
        try await ask("albums=4000")
        let fast = distance()
        try await ask("delay=1")
        let slow = distance()
        print("ROBOT-NOTE scroll: in 15 seconds, \(fast) albums with a fast server and \(slow) with a slow one")
        if fast < 200 { robot.note("only got to album \(fast) with a fast server") }
        if Double(slow) < Double(fast) * 0.85 { robot.note("got to album \(slow) with a slow server, and \(fast) with a fast one") }
        await robot.reset()
        robot.finish()
    }
}
