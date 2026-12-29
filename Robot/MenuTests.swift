import XCTest

/// The menus that lead from one thing to another.
final class MenuTests: XCTestCase {
    @MainActor private func chooseSection(_ name: String, _ robot: RemoteControl) {
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.up, 8)
        for _ in 0..<8 where robot.settle(3)?.focus?.label.hasPrefix(name) != true { robot.press(.down) }
        robot.press(.select)
    }

    /// Choosing the section that's open already goes to its first tab, at the top.
    @MainActor func testTheOpenSectionStartsOver() {
        let robot = RemoteControl("start over")
        for (link, name, expected) in [("albums", "Library", "Recently added"), ("trending", "Discover", "Recommended artists"), ("settings", "Settings", "Playback")] {
            robot.open(link)
            robot.press(.down, 6)
            chooseSection(name, robot)
            // In the first screenful, so it's scrolled up as well.
            if robot.wait(8, until: { $0.status?.isMenuOpen == false && $0.focus != nil && $0.texts.contains(expected) && $0.focus!.frame.minY < 900 }) == nil {
                robot.note("choosing \(name) again doesn’t show “\(expected)”")
            }
            robot.check(robot.settle(), "choosing \(name) again")
            robot.picture("start over \(name)")
        }
        // Closing the menu is still only that.
        robot.open("albums")
        robot.press(.down, 2)
        let before = robot.settle()?.focus?.label
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.right)
        if robot.wait(6, until: { $0.status?.isMenuOpen == false && $0.focus != nil && $0.texts.contains("Albums") }) == nil { robot.note("closing the menu left Albums, from \(before ?? "nothing")") }
        robot.finish()
    }

    /// As in every other app, Back always leads out in the end: to the top of the
    /// page, to the menu, and then to the Home Screen.
    @MainActor func testBackLeavesTheApp() {
        let robot = RemoteControl("leaving")
        for (link, isDeep) in ["discover", "search", "favorites", "albums", "flows", "playlists", "activity", "settings"].map({ ($0, false) }) + [("albums", true)] {
            robot.open(link)
            if isDeep {
                robot.press(.down, 5)
                robot.settle(4)
            }
            var steps: [String] = [], hasLeft = false
            while !hasLeft, steps.count < 5 {
                let now = robot.look()
                steps.append("\(now?.status?.isMenuOpen == true ? "menu" : "page"): \(now?.focus?.label ?? "nothing")")
                robot.press(.menu)
                // Its state is out of date until something waits for it.
                hasLeft = robot.app.wait(for: .runningBackground, timeout: 2)
            }
            let what = "\(link)\(isDeep ? ", further down" : ""): \(steps.joined(separator: " > "))"
            print("ROBOT-LOG leaving: \(what)")
            if !hasLeft { robot.note("Back doesn’t leave the app from \(what)") }
            else if steps.last?.hasPrefix("menu") != true { robot.note("Back left the app without stopping at the menu from \(what)") }
        }
        robot.finish()
    }

    @MainActor private func hold(_ action: String, onAlbumAt link: String, _ robot: RemoteControl) -> String? {
        robot.open(link, ["-albumSort", "name"])
        for _ in 0..<4 where (robot.settle(4)?.focus?.frame.height ?? 0) < 230 { robot.press(.down) }
        guard let album = robot.settle()?.focus?.label else { robot.note("no album to hold on \(link)"); return nil }
        robot.remote.press(.select, forDuration: 1.2)
        sleep(1)
        robot.picture("holding \(link)")
        robot.pick(action)
        return album
    }

    @MainActor func testHoldingAnAlbum() async {
        let robot = RemoteControl("hold album")
        await robot.reset()
        if let album = hold("Go to artist", onAlbumAt: "albums", robot) {
            if robot.wait(8, until: { $0.status?.page == "artist" }) == nil { robot.note("Go to artist didn’t open an artist") }
            robot.back(to: 0, "the artist")
            if robot.settle()?.focus?.label != album { robot.note("Back from the artist didn’t return to \(album)") }
        }
        _ = hold("Play", onAlbumAt: "albums", robot)
        if robot.wait(12, until: { $0.status?.page == "player" && $0.status?.state == "playing" }) == nil { robot.note("Play doesn’t play the album") }
        if let album = hold("Add to playlist", onAlbumAt: "albums", robot) {
            if robot.wait(8, until: { $0.texts.contains("New playlist") || $0.buttons.contains { $0.label.contains("New playlist") } }) == nil { robot.note("Add to playlist doesn’t offer any for \(album)") }
        }
        // Outside the library.
        _ = hold("Go to artist", onAlbumAt: "releases", robot)
        if robot.wait(8, until: { $0.status?.page == "catalogArtist" }) == nil { robot.note("Go to artist didn’t open an artist from outside the library") }
        robot.finish()
    }

    @MainActor func testLeavesNowPlayingForTheAlbumAndArtist() {
        let robot = RemoteControl("now playing")
        for (choice, page) in [("Go to album", "album"), ("Go to artist", "artist")] {
            robot.open("tracks")
            for _ in 0..<4 where (robot.settle(4)?.focus?.frame.width ?? 0) < 640 { robot.press(.down) }
            robot.press(.select)
            guard let now = robot.wait(12, until: { $0.status?.page == "player" && $0.buttons.contains { $0.label == "More" } }), let more = now.buttons.first(where: { $0.label == "More" }),
                  robot.go(to: more, depth: now.status?.depth ?? 0) != nil else { robot.note("couldn’t reach More"); continue }
            robot.press(.select)
            sleep(1)
            robot.picture("now playing \(page)")
            robot.pick(choice)
            guard let there = robot.wait(8, until: { $0.status?.page == page }) else { robot.note("\(choice) didn’t open it"); continue }
            robot.check(robot.settle(), choice)
            if there.status?.state != "playing" { robot.note("the music stopped after \(choice)") }
            func isBack(_ look: RemoteControl.Look) -> Bool { look.status?.page == "player" && look.focus != nil }
            robot.press(.menu)
            // A real Apple TV shows the song at the top right when it starts, and then the first Back only puts that away.
            if RemoteControl.environment["HOST"] != nil, robot.wait(4, until: isBack) == nil { robot.press(.menu) }
            if robot.wait(6, until: isBack) == nil { robot.note("Back from the \(page) didn’t return to Now Playing") }
        }
        robot.finish()
    }
}
