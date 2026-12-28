import XCTest

/// Changes a playlist in every way the TV can.
final class PlaylistTests: XCTestCase {
    /// Opens the menu that holding Select brings up, and picks from it.
    @MainActor private func choose(_ action: String, on track: String, waits: Bool = false, _ robot: RemoteControl) {
        guard let now = robot.wait(10, until: { $0.buttons.contains { $0.label.hasPrefix(track) } }), let row = now.buttons.first(where: { $0.label.hasPrefix(track) }),
              robot.go(to: row, depth: 1) != nil else { return robot.note("couldn’t reach \(track)") }
        robot.remote.press(.select, forDuration: 1.2)
        // The list loads again while something downloads, ten seconds or so after a change.
        sleep(waits ? 16 : 1)
        pick(action, robot)
    }

    @MainActor private func order(_ robot: RemoteControl) -> [String] {
        let rows = robot.settle(5)?.buttons.filter { $0.frame.width > 640 }.sorted { $0.frame.minY < $1.frame.minY } ?? []
        return rows.map { String($0.label.prefix { $0 != "," }) }
    }

    @MainActor private func expect(_ expected: [String], _ what: String, _ robot: RemoteControl) {
        let found = order(robot)
        if found != expected { robot.note("\(what): \(found) instead of \(expected)") }
    }

    @MainActor func testEditsAPlaylist() async {
        let robot = RemoteControl("playlist")
        await robot.reset()
        robot.open("playlist?id=mix&title=Road%20trip")
        _ = robot.wait(10, until: { $0.buttons.contains { $0.label == "Edit" } })
        var tracks = order(robot)
        guard tracks.count == 6 else { robot.note("found \(tracks)"); return robot.finish() }

        choose("Move", on: tracks[0], robot)
        robot.press(.down, 2)
        robot.picture("moving")
        robot.press(.select)
        tracks.insert(tracks.remove(at: 0), at: 2)
        expect(tracks, "after moving down twice", robot)

        // Right after a move, so the list loads again for the first time while this menu is open.
        choose("Move to bottom", on: tracks[0], waits: true, robot)
        tracks.append(tracks.remove(at: 0))
        expect(tracks, "after moving to the bottom", robot)

        choose("Move", on: tracks[1], robot)
        robot.press(.up)
        robot.press(.menu)
        expect(tracks, "after cancelling a move", robot)
        if robot.look()?.status?.depth != 1 { robot.note("Back left the page instead of cancelling") }

        choose("Remove from playlist", on: "Still downloading", robot)
        tracks.removeAll { $0 == "Still downloading" }
        expect(tracks, "after removing one", robot)
        if robot.settle(3)?.focus.map({ focus in tracks.contains { focus.label.hasPrefix($0) } }) != true { robot.note("the focus left the list after removing one") }

        // As the server has it.
        robot.open("playlist?id=mix&title=Road%20trip")
        _ = robot.wait(10, until: { $0.buttons.contains { $0.label == "Edit" } })
        expect(tracks, "after opening it again", robot)

        if let edit = robot.look()?.buttons.first(where: { $0.label == "Edit" }), robot.go(to: edit, depth: 1) != nil {
            robot.press(.select)
            sleep(1)
            robot.picture("edit")
            pick("Rename", robot)
            robot.picture("rename")
            robot.press(.select)
            sleep(2)
            robot.app.typeText(" home")
            let done = robot.app.descendants(matching: .any)["done"].firstMatch
            for _ in 0..<5 where !done.hasFocus { robot.press(.down) }
            robot.press(.select)
            sleep(2)
            // Under the name: Cancel, then Save.
            robot.press(.down)
            robot.press(.right)
            pick("Save", robot)
            if robot.wait(5, until: { $0.texts.contains("Road trip home") }) == nil { robot.note("the new name doesn’t show") }
            sleep(2)
            if robot.settle(3)?.focus?.label != "Edit" { robot.note("after renaming, the focus isn’t back on Edit") }
            robot.press(.select)
            sleep(1)
            pick("Delete playlist", robot)
            robot.picture("delete")
            pick("Delete playlist", robot)
            if robot.wait(6, until: { $0.status?.depth == 0 }) == nil { robot.note("deleting it doesn’t close its page") }
        } else { robot.note("couldn’t reach Edit") }
        robot.open("playlists")
        if robot.settle()?.buttons.contains(where: { $0.label.hasPrefix("Road trip") }) == true { robot.note("the deleted playlist is still listed") }
        await robot.reset()
        robot.finish()
    }

    @MainActor private func pick(_ name: String, _ robot: RemoteControl) {
        // Menus and alerts are the system's, so this goes by what has the focus.
        for direction in [XCUIRemote.Button.down, .up, .right, .left] {
            for _ in 0..<9 {
                let before = robot.look()?.focus
                if before?.label == name {
                    robot.press(.select)
                    sleep(1)
                    return
                }
                robot.press(direction)
                if robot.look()?.focus == before { break }
            }
        }
        robot.note("couldn’t choose “\(name)”. It has \(robot.look()?.buttons.map(\.label) ?? [])")
    }
}
