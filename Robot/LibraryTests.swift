import XCTest

/// Finds the way through a long library: letters, what's shown, and the order.
final class LibraryTests: XCTestCase {
    @MainActor private func reach(_ label: String, _ robot: RemoteControl) -> Bool {
        if let now = robot.wait(10, until: { $0.buttons.contains { $0.label == label } }), let target = now.buttons.first(where: { $0.label == label }), robot.go(to: target, depth: now.status?.depth ?? 0) != nil { return true }
        robot.note("couldn’t reach “\(label)”. It has \(robot.look()?.buttons.map(\.label) ?? [])")
        return false
    }

    @MainActor private func choose(_ choice: String, from menu: String, _ robot: RemoteControl) {
        guard reach(menu, robot) else { return }
        robot.press(.select)
        sleep(1)
        robot.pick(choice)
    }

    @MainActor private func expect(_ what: String, _ robot: RemoteControl, _ condition: (RemoteControl.Look) -> Bool) {
        if robot.wait(8, until: condition) == nil { robot.note("\(what): \(robot.look()?.focus?.label ?? "nothing") is selected, among \(robot.look()?.buttons.map(\.label) ?? [])") }
    }

    /// A slow server takes a while to find a letter. The button says so, and keeps the selection.
    @MainActor func testFindsALetterSlowly() async {
        let robot = RemoteControl("slow letters")
        await robot.reset()
        func slow(_ seconds: Double) async { _ = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/library?delay=\(seconds)")!) }
        for (link, sort) in [("albums", "albumSort"), ("artists", "artistSort")] {
            await slow(0)
            robot.open(link, ["-\(sort)", "name"])
            guard reach("Jump to letter", robot) else { continue }
            await slow(1)
            robot.press(.select)
            sleep(1)
            robot.pick("G")
            expect("\(link): the button doesn’t say it’s finding G, or isn’t selected", robot) { $0.focus?.label.hasPrefix("Finding G") == true }
            robot.picture("slow letters \(link) finding")
            robot.press(.select)
            sleep(1)
            if robot.look()?.focus?.label.hasPrefix("Finding") != true { robot.note("\(link): Select while it’s finding leads to \(robot.look()?.focus?.label ?? "nothing")") }
            if robot.wait(30, until: { look in look.buttons.contains { $0.label.hasPrefix("From ") } && look.focus?.label.hasPrefix("Finding") == false && look.focus?.label.hasPrefix("From") == false }) == nil { robot.note("\(link): \(robot.look()?.focus?.label ?? "nothing") is selected after it’s found, among \(robot.look()?.buttons.map(\.label) ?? [])") }
            robot.picture("slow letters \(link) found")
        }

        // Going on to something else leaves the selection there.
        await slow(0)
        robot.open("albums", ["-albumSort", "name"])
        if reach("Jump to letter", robot) {
            await slow(1)
            robot.press(.select)
            sleep(1)
            robot.pick("H")
            expect("the button doesn’t say it’s finding H", robot) { $0.focus?.label.hasPrefix("Finding H") == true }
            robot.press(.right)
            if robot.wait(30, until: { look in look.buttons.contains { $0.label.hasPrefix("From ") } }) == nil { robot.note("doesn’t find H") }
            sleep(2)
            if robot.look()?.focus?.label != "Show: All" { robot.note("after moving on, \(robot.look()?.focus?.label ?? "nothing") is selected instead of Show") }
        }
        await robot.reset()
        robot.finish()
    }

    @MainActor func testLettersAndFilters() async {
        let robot = RemoteControl("letters")
        await robot.reset()
        robot.open("albums", ["-albumSort", "name"])
        // Nothing starts with G, so it's the next one that does.
        choose("G", from: "Jump to letter", robot)
        expect("G doesn’t lead to High Resolution", robot) { $0.focus?.label.hasPrefix("High Resolution") == true && $0.buttons.contains { $0.label == "From H" } }
        robot.picture("letters from H")

        choose("Missing tracks", from: "Show: All", robot)
        expect("only what misses tracks", robot) { look in
            look.focus?.label == "Show: Missing tracks" && look.buttons.contains { $0.label == "Jump to letter" } && look.buttons.count { $0.frame.height > 230 } == 1
        }
        robot.picture("letters missing tracks")
        // It lasts while an album is open.
        if reach("Missing Pieces, Lost Files", robot) || reach("Missing Pieces", robot) {
            robot.press(.select)
            if robot.wait(8, until: { $0.status?.depth == 1 && $0.focus != nil }) == nil { robot.note("Missing Pieces doesn’t open") }
            robot.press(.menu)
            expect("Back keeps the filter", robot) { look in look.status?.depth == 0 && look.focus?.label.hasPrefix("Missing Pieces") == true && look.buttons.contains { $0.label == "Show: Missing tracks" } }
        }
        choose("All", from: "Show: Missing tracks", robot)

        choose("Reverse order", from: "Sort: Name", robot)
        expect("Z comes first", robot) { look in !look.buttons.contains { $0.label == "Jump to letter" } && !look.buttons.contains { $0.label.hasPrefix("Filler 1,") } && look.focus?.label == "Sort: Name" }
        robot.picture("letters reversed")

        _ = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/complete")!)
        robot.open("artists", ["-artistSort", "name"])
        choose("Missing tracks", from: "Show: All", robot)
        expect("says that nothing is missing", robot) { look in look.texts.contains("No artists are missing tracks") && !look.buttons.contains { $0.label == "Jump to letter" } }
        robot.picture("letters nothing matches")
        robot.press(.down)
        expect("Down reaches the button", robot) { $0.focus?.label == "Show all" }
        robot.press(.select)
        expect("everyone is back", robot) { look in look.buttons.contains { $0.label == "Show: All" } && (look.focus?.frame.height ?? 0) > 230 }

        // Past the last one there is.
        robot.open("tracks", ["-songSort", "name"])
        choose("H", from: "Jump to letter", robot)
        expect("tracks from a letter", robot) { look in look.focus?.isOneOfMany == true && look.buttons.contains { $0.label.hasPrefix("From ") } }
        await robot.reset()
        robot.finish()
    }
}
