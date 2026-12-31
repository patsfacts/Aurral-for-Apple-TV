import XCTest

/// Changes what's up next in every way the TV can, here and on another device.
final class QueueTests: XCTestCase {
    @MainActor private func songs(_ look: RemoteControl.Look?) -> [String] {
        (look?.buttons.filter(\.isOneOfMany).sorted { $0.frame.minY < $1.frame.minY } ?? []).map(\.label)
    }

    @MainActor private func expect(_ expected: [String], _ what: String, _ robot: RemoteControl) {
        if robot.wait(5, until: { Array(songs($0).prefix(expected.count)) == expected }) == nil { robot.note("\(what): \(songs(robot.look())) instead of \(expected)") }
    }

    /// Opens the menu that holding Select brings up, and picks from it.
    @MainActor private func choose(_ action: String, on song: String, _ robot: RemoteControl) {
        guard let now = robot.settle(5), let row = now.buttons.first(where: { $0.label.hasPrefix(song) }), robot.go(to: row, depth: now.status?.depth ?? 0) != nil else { return robot.note("couldn’t reach \(song)") }
        robot.remote.press(.select, forDuration: 1.2)
        sleep(1)
        robot.pick(action)
    }

    @MainActor private func changeEverything(_ robot: RemoteControl, _ name: String) {
        guard let opened = robot.wait(8, until: { songs($0).count > 5 && $0.focus != nil }) else { return robot.note("no queue: \(songs(robot.look()))") }
        var order = Array(songs(opened).prefix(5))
        if opened.focus?.label.hasPrefix(order[0]) != true { robot.note("opens on \(opened.focus?.label ?? "nothing") instead of the first track") }
        let depth = opened.status?.depth ?? 0

        choose("Move", on: order[0], robot)
        robot.press(.down, 2)
        robot.picture("\(name) moving")
        robot.press(.select)
        order.insert(order.remove(at: 0), at: 2)
        expect(order, "after moving down twice", robot)
        if robot.settle(3)?.focus?.label.hasPrefix(order[2]) != true { robot.note("after placing it, \(robot.look()?.focus?.label ?? "nothing") is selected") }

        choose("Move", on: order[1], robot)
        robot.press(.up)
        robot.press(.menu)
        expect(order, "after cancelling a move", robot)
        if robot.look()?.status?.depth != depth { robot.note("Back closed Up next instead of cancelling") }

        choose("Move to top", on: order[3], robot)
        order.insert(order.remove(at: 3), at: 0)
        expect(order, "after moving to the top", robot)

        choose("Remove from queue", on: order[1], robot)
        order.remove(at: 1)
        expect(order, "after removing one", robot)
    }

    /// Another device skips to the next track while one is being moved.
    @MainActor private func goesOnWhileMoving(_ robot: RemoteControl) async {
        func skip() async {
            let command = #"{"type":"next"}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            _ = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/tell?token=demo-session&command=\(command)")!)
            sleep(2)
        }
        var order = Array(songs(robot.settle(3)).prefix(5))
        guard order.count == 5 else { return robot.note("too few tracks to move: \(order)") }
        choose("Move", on: order[2], robot)
        robot.press(.down)
        await skip()
        robot.press(.select)
        order.swapAt(2, 3)
        order.removeFirst()
        expect(order, "when the next track starts during a move", robot)

        choose("Move", on: order[0], robot)
        robot.press(.down, 2)
        await skip()
        order.removeFirst()
        expect(order, "when the track being moved starts", robot)
        guard let now = robot.settle(3) else { return }
        if now.focus?.label.hasPrefix(order[0]) != true { robot.note("when the track being moved starts, \(now.focus?.label ?? "nothing") is selected") }
        if now.texts.contains(where: { $0.hasPrefix("Up or down to move") }) { robot.note("the hint stays after the track being moved starts") }
        robot.press(.playPause)
    }

    @MainActor private func clear(_ robot: RemoteControl, _ next: String) {
        guard let now = robot.settle(3), let button = now.buttons.first(where: { $0.label == "Clear Up next" }), robot.go(to: button, depth: now.status?.depth ?? 0) != nil else {
            return robot.note("couldn’t reach Clear, among \(robot.look()?.buttons.map(\.label) ?? [])")
        }
        robot.picture("\(robot.name) on clear")
        robot.press(.select)
        sleep(1)
        robot.picture("\(robot.name) asks")
        robot.pick("Cancel")
        if robot.wait(4, until: { $0.focus?.label == "Clear Up next" }) == nil { robot.note("after Cancel, \(robot.look()?.focus?.label ?? "nothing") is selected") }
        let before = songs(robot.look())
        robot.press(.select)
        sleep(1)
        robot.pick("Clear")
        // Autoplay may pick a couple of the same ones again.
        if robot.wait(6, until: { look in songs(look).count { before.contains($0) } < before.count / 2 && look.focus?.label.hasPrefix(next) == true }) == nil {
            robot.note("after clearing, it has \(songs(robot.look())), and \(robot.look()?.focus?.label ?? "nothing") is selected")
        }
        robot.picture("\(robot.name) cleared")
    }

    @MainActor func testChangesUpNext() async {
        let robot = RemoteControl("queue")
        await robot.reset()
        robot.open("playlist?id=focus&title=Focus", ["-screensaverAfter", "0"])
        _ = robot.wait(10) { $0.focus?.label == "Play" }
        robot.press(.select)
        _ = robot.wait(12) { $0.status?.page == "player" && $0.status?.state == "playing" }
        // So that it doesn't go on to the next in the middle of all this.
        robot.press(.playPause)
        guard let button = robot.wait(8, until: { $0.buttons.contains { $0.label == "Up next" } })?.buttons.first(where: { $0.label == "Up next" }), robot.go(to: button, depth: robot.look()?.status?.depth ?? 0) != nil else {
            robot.note("couldn’t reach Up next")
            return robot.finish()
        }
        robot.press(.select)
        changeEverything(robot, "queue")
        await goesOnWhileMoving(robot)
        clear(robot, "Sleep timer")
        if robot.look()?.status?.title.isEmpty != false { robot.note("clearing also stopped the track that’s on") }
        robot.finish()
    }

    @MainActor func testChangesAnotherDevicesQueue() async {
        let robot = RemoteControl("remote queue")
        await robot.reset()
        robot.open("devices|control|upnext", ["-screensaverAfter", "0"])
        changeEverything(robot, "remote queue")
        let order = Array(songs(robot.settle(3)).prefix(4))
        guard order.count == 4 else { return robot.finish() }
        _ = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/refuse?token=demo-session")!)
        choose("Move to top", on: order[2], robot)
        if robot.wait(4, until: { $0.texts.contains { $0.hasPrefix("The queue on ") && $0.hasSuffix("changed, so nothing was moved. Try again.") } }) == nil { robot.note("doesn’t say that nothing was moved: \(robot.look()?.texts ?? [])") }
        robot.picture("remote queue refused")
        expect(order, "after the Mac refused", robot)
        clear(robot, "Autoplay")
        await robot.reset()
        robot.finish()
    }

    /// A long list and a radio go on after what's in the queue, so the bottom isn't
    /// the end of them. Also when another device cleared the queue, and undid that.
    @MainActor func testLongListsHaveNoBottom() async {
        let robot = RemoteControl("long lists")
        await robot.reset()
        for (link, button, isLong) in [("playlist?id=focus&title=Focus", "Play", false), ("tracks", "", true), ("album?id=5&title=Album", "Start radio", true)] {
            robot.open(link, ["-screensaverAfter", "0", "-songSort", "name"])
            guard let page = robot.wait(10, until: { $0.focus != nil && $0.buttons.contains { button.isEmpty ? $0.isOneOfMany : $0.label == button } }),
                  let start = page.buttons.first(where: { button.isEmpty ? $0.isOneOfMany : $0.label == button }), robot.go(to: start, depth: page.status?.depth ?? 0) != nil else { robot.note("couldn’t reach what plays on \(link)"); continue }
            robot.press(.select)
            guard robot.wait(12, until: { $0.status?.page == "player" && $0.status?.state == "playing" }) != nil else { robot.note("\(link) doesn’t play"); continue }
            robot.press(.playPause)
            guard let up = robot.wait(8, until: { $0.buttons.contains { $0.label == "Up next" } })?.buttons.first(where: { $0.label == "Up next" }), robot.go(to: up, depth: robot.look()?.status?.depth ?? 0) != nil else { robot.note("couldn’t reach Up next from \(link)"); continue }
            robot.press(.select)
            guard let opened = robot.wait(8, until: { songs($0).count > 3 && $0.focus != nil }) else { robot.note("no queue from \(link)"); continue }
            let order = Array(songs(opened).prefix(4))
            offers(isLong, order[1], "\(link)", robot)
            guard let selected = robot.settle(5)?.focus?.label else { robot.note("nothing is selected after the menu in \(link)"); continue }
            await tell(#"{"type":"clear_upcoming"}"#)
            if robot.wait(5, until: { !songs($0).contains(order[1]) }) == nil { robot.note("another device couldn’t clear \(link)") }
            await tell(#"{"type":"undo_clear","undoToken":"\#(await undoToken())"}"#)
            expect(order, "after undoing the clear of \(link)", robot)
            if robot.wait(5, until: { $0.focus?.label == selected }) == nil { robot.note("after undoing the clear of \(link), \(robot.look()?.focus?.label ?? "nothing") is selected instead of \(selected)") }
            offers(isLong, order[1], "\(link) after the undo", robot)
        }
        robot.finish()
    }

    /// Another device clears the queue just before the song ends, which leaves
    /// Autoplay little time. The music goes on, unless it's to stop after this track.
    @MainActor func testClearedJustBeforeTheEnd() async {
        let robot = RemoteControl("late clear")
        for left in [8, 3, 1] {
            await robot.reset()
            robot.open("album?id=1&title=Album", ["-screensaverAfter", "0"])
            _ = robot.wait(10) { $0.focus?.label == "Play" }
            robot.press(.select)
            guard let playing = robot.wait(12, until: { $0.status?.page == "player" && $0.status?.state == "playing" })?.status?.title else { robot.note("the album doesn’t play"); continue }
            // The first track is 12 seconds long.
            await tell(#"{"type":"seek","position":\#(12 - left)}"#)
            await tell(#"{"type":"clear_upcoming"}"#)
            if robot.wait(20, until: { $0.status?.state == "playing" && $0.status?.title != playing }) == nil {
                robot.note("cleared with \(left) seconds left, it’s \(robot.look()?.status?.state ?? "gone") on \(robot.look()?.status?.title ?? "nothing")")
            }
        }
        await robot.reset()
        robot.finish()
    }

    /// The server can't be reached each time more songs are asked for, up to the last
    /// one. The music goes on once it's back, whether or not that one has ended by then.
    @MainActor func testGoesOnAfterAnOutage() async {
        let robot = RemoteControl("outage")
        for (what, start, skips, ends) in [("Autoplay", "Play", 2, false), ("Autoplay, too late", "Play", 2, true), ("a radio, too late", "Start radio", 20, true)] {
            await robot.reset()
            robot.open("album?id=1&title=Album", ["-screensaverAfter", "0"])
            guard let page = robot.wait(10, until: { $0.focus != nil && $0.buttons.contains { $0.label == start } }), let button = page.buttons.first(where: { $0.label == start }),
                  robot.go(to: button, depth: page.status?.depth ?? 0) != nil else { robot.note("\(what): couldn’t reach \(start)"); continue }
            robot.press(.select)
            guard robot.wait(12, until: { $0.status?.page == "player" && $0.status?.state == "playing" }) != nil else { robot.note("\(what): doesn’t play"); continue }
            await radio(503)
            for _ in 0..<skips where robot.look()?.status?.state != "idle" { await tell(#"{"type":"next"}"#) }
            guard let last = robot.look()?.status?.title, !last.isEmpty else { robot.note("\(what): no last track"); continue }
            if ends {
                // The album's last track takes a minute, and the radio has been skipped to its end.
                if robot.look()?.status?.state != "idle" { await tell(#"{"type":"seek","position":58}"#) }
                guard robot.wait(10, until: { $0.status?.state == "idle" }) != nil else { robot.note("\(what): didn’t end"); continue }
                sleep(4)
                robot.picture("\(robot.name) \(what)")
            }
            await radio(0)
            if !ends {
                sleep(9)
                await tell(#"{"type":"seek","position":58}"#)
            }
            if robot.wait(14, until: { $0.status?.state == "playing" && $0.status?.title != last }) == nil {
                robot.note("\(what): it’s \(robot.look()?.status?.state ?? "gone") on \(robot.look()?.status?.title ?? "nothing") after the server came back")
            }
        }
        await robot.reset()
        robot.finish()
    }

    private var tryingAgain: String { "Can’t reach the server. Trying again…" }
    private var pressPlay: String { "Can’t reach the server. Press Play to try again." }

    /// Plays the last track of an album to its end, with no more to be had. Says which it was.
    @MainActor private func endsForWantOfMore(_ what: String, _ robot: RemoteControl, _ more: [String] = [], justBefore: () async -> Void = {}) async -> String? {
        await robot.reset()
        robot.open("album?id=1&title=Album", ["-screensaverAfter", "0"] + more)
        _ = robot.wait(10) { $0.focus?.label == "Play" }
        robot.press(.select)
        guard robot.wait(12, until: { $0.status?.page == "player" && $0.status?.state == "playing" }) != nil else { robot.note("\(what): doesn’t play"); return nil }
        await radio(503)
        for _ in 0..<2 { await tell(#"{"type":"next"}"#) }
        await tell(#"{"type":"seek","position":50}"#)
        guard let playing = robot.wait(5, until: { $0.status?.state == "playing" && $0.focus != nil }), let last = playing.status?.title else { robot.note("\(what): no last track"); return nil }
        if playing.texts.contains(tryingAgain) { robot.note("\(what): says it can’t reach the server while there’s music") }
        await justBefore()
        guard let ended = robot.wait(20, until: { $0.status?.state == "idle" && $0.texts.contains(tryingAgain) }) else { robot.note("\(what): doesn’t say it’s trying again: \(robot.look()?.texts ?? [])"); return nil }
        // Pause has become Play by then, in the same place.
        if ended.focus?.frame.midX != playing.focus?.frame.midX { robot.note("\(what): the selection went from \(playing.focus?.label ?? "nothing") to \(ended.focus?.label ?? "nothing")") }
        return last
    }

    /// Nobody expects music any more, so none starts, even with the server back.
    @MainActor func testStaysQuietAfterAnOutage() async {
        let robot = RemoteControl("quiet")
        for what in ["paused", "Autoplay off", "Home Screen"] {
            guard let last = await endsForWantOfMore(what, robot) else { continue }
            switch what {
            // As the sleep timer does, and moving the music to another device.
            case "paused": await tell(#"{"type":"pause"}"#)
            case "Autoplay off": await tell(#"{"type":"set_autoplay","enabled":false}"#)
            default:
                robot.press(.home)
                sleep(3)
                robot.app.activate()
                _ = robot.app.wait(for: .runningForeground, timeout: 10)
            }
            // On the way back it reaches the server, so then the message goes too.
            if robot.wait(8, until: { !$0.texts.contains(tryingAgain) && !$0.texts.contains(pressPlay) && $0.status != nil }) == nil { robot.note("\(what): still says \(robot.look()?.texts.filter { $0.contains("server") } ?? [])") }
            await radio(0)
            sleep(11)
            if let now = robot.look()?.status, now.state != "idle" { robot.note("\(what): music started by itself, \(now.title)") }
            guard what == "Home Screen" else { continue }
            robot.press(.playPause)
            if robot.wait(12, until: { $0.status?.state == "playing" && $0.status?.title != last }) == nil { robot.note("\(what): after Play it’s \(robot.look()?.status?.state ?? "gone") on \(robot.look()?.status?.title ?? "nothing")") }
        }
        await robot.reset()
        robot.finish()
    }

    /// With the server gone for longer, it leaves it to Play, which asks again
    /// instead of starting the last track over.
    @MainActor func testLeavesItToPlayAfterAnOutage() async {
        let robot = RemoteControl("press play")
        let port = await door(0, "ok"), host = URL(string: RemoteControl.server)!.host()!
        defer { robot.finish() }
        guard port > 0, let last = await endsForWantOfMore("gone", robot, ["-robotServer", "http://\(host):\(port)", "-robotPatience", "8"], justBefore: { _ = await door(port, "gone") }) else { return robot.note("no door, or no end") }
        robot.picture("press play trying")
        let before = robot.look()?.focus?.label
        guard let gaveUp = robot.wait(20, until: { $0.texts.contains(pressPlay) }) else { return robot.note("never leaves it to Play: \(robot.look()?.texts ?? [])") }
        if gaveUp.focus?.label != before { robot.note("the selection went from \(before ?? "nothing") to \(gaveUp.focus?.label ?? "nothing")") }
        robot.picture("press play gave up")
        robot.press(.playPause)
        if robot.wait(4, until: { $0.status?.state == "idle" && $0.texts.contains(tryingAgain) }) == nil { robot.note("Play doesn’t try again: \(robot.look()?.status?.state ?? "gone"), \(robot.look()?.texts ?? [])") }
        guard robot.wait(20, until: { $0.texts.contains(pressPlay) }) != nil else { return robot.note("doesn’t give up again") }
        // The server is back, which takes the message away, but starts nothing.
        _ = await door(port, "ok")
        await radio(0)
        if robot.wait(35, until: { !$0.texts.contains(pressPlay) }) == nil { robot.note("still says it can’t reach the server") }
        sleep(5)
        if robot.look()?.status?.state != "idle" { robot.note("music started by itself") }
        robot.press(.playPause)
        if robot.wait(12, until: { $0.status?.state == "playing" && $0.status?.title != last }) == nil { robot.note("after Play it’s \(robot.look()?.status?.state ?? "gone") on \(robot.look()?.status?.title ?? "nothing")") }
        await robot.reset()
    }

    /// Skips through the songs that are ready with the server gone, and has to wait after that.
    @MainActor func testPlaysOnWithoutTheServer() async {
        let robot = RemoteControl("no server")
        defer { robot.finish() }
        await robot.reset()
        let port = await door(0, "ok")
        robot.open("album?id=144&title=Seasons", ["-screensaverAfter", "0", "-robotServer", "http://\(URL(string: RemoteControl.server)!.host()!):\(port)"])
        _ = robot.wait(10) { $0.focus?.label == "Play" }
        robot.press(.select)
        guard port > 0, var title = robot.wait(12, until: { $0.status?.page == "player" && $0.status?.state == "playing" })?.status?.title else { return robot.note("the album doesn’t play") }
        // Time to get the next three, and their covers.
        sleep(15)
        _ = await door(port, "gone")
        guard let next = robot.wait(8, until: { $0.buttons.contains { $0.label == "Next" } })?.buttons.first(where: { $0.label == "Next" }), robot.go(to: next, depth: robot.look()?.status?.depth ?? 0) != nil else { return robot.note("couldn’t reach Next") }
        for song in 1...3 {
            robot.press(.select)
            guard let now = robot.wait(8, until: { $0.status?.state == "playing" && $0.status?.title != title }) else { return robot.note("song \(song) that should be ready: \(robot.look()?.status?.state ?? "gone"), \(robot.look()?.texts.filter { $0.contains("server") } ?? [])") }
            title = now.status?.title ?? ""
            sleep(2)
            if let texts = robot.look()?.texts, texts.contains(where: { $0.contains("server") }) { robot.note("mentions the server while music plays: \(texts)") }
            robot.picture("no server song \(song)")
        }
        robot.press(.select)
        if robot.wait(12, until: { $0.texts.contains(tryingAgain) }) == nil { robot.note("doesn’t say it’s waiting for the server: \(robot.look()?.texts ?? [])") }
        _ = await door(port, "ok")
        if robot.wait(25, until: { $0.status?.state == "playing" && $0.status?.title != title && !$0.texts.contains(tryingAgain) }) == nil { robot.note("doesn’t go on once the server is back: \(robot.look()?.status?.state ?? "gone")") }
        await robot.reset()
    }

    /// Another way to the pretend server, which can be shut. 0 opens one. Says which port it has.
    @MainActor private func door(_ port: Int, _ mode: String) async -> Int {
        struct Door: Decodable { let port: Int }
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/door?token=demo-session&port=\(port)&mode=\(mode)")!) else { return 0 }
        return (try? JSONDecoder().decode(Door.self, from: data).port) ?? 0
    }

    @MainActor private func radio(_ status: Int) async {
        _ = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/radio?token=demo-session&status=\(status)")!)
    }

    /// Holds a track that's neither first nor last, and looks at its menu.
    @MainActor private func offers(_ isLong: Bool, _ song: String, _ what: String, _ robot: RemoteControl) {
        // A radio fetches more after an undo, which can scroll the first ones away.
        for _ in 0..<20 where robot.settle(3)?.buttons.contains(where: { $0.label == song }) == false { robot.press(.up) }
        guard let now = robot.settle(5), let row = now.buttons.first(where: { $0.label == song }), robot.go(to: row, depth: now.status?.depth ?? 0) != nil else { return robot.note("couldn’t reach \(song) in \(what)") }
        robot.remote.press(.select, forDuration: 1.2)
        guard let menu = robot.wait(5, until: { $0.buttons.contains { $0.label == "Move to top" } }) else { return robot.note("no menu in \(what): \(robot.look()?.buttons.map(\.label) ?? [])") }
        if menu.buttons.contains(where: { $0.label == "Move to bottom" }) == isLong { robot.note("\(isLong ? "offers" : "doesn’t offer") Move to bottom in \(what)") }
        robot.press(.menu)
        sleep(1)
    }

    @MainActor private func tell(_ command: String) async {
        _ = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/tell?token=demo-session&command=\(command.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)")!)
        sleep(1)
    }

    /// What the app answered to the last clear.
    @MainActor private func undoToken() async -> String {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/connect?token=demo-session")!),
              let log = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return "" }
        return log.last { $0["undoToken"] is String }?["undoToken"] as? String ?? ""
    }

    /// Opens Up next with the first track of `link` on.
    @MainActor private func opensUpNext(_ link: String, _ robot: RemoteControl) async -> Bool {
        await robot.reset()
        robot.open(link, ["-screensaverAfter", "0"])
        _ = robot.wait(10) { $0.focus?.label == "Play" }
        robot.press(.select)
        guard robot.wait(12, until: { $0.status?.page == "player" && $0.status?.state == "playing" }) != nil,
              let up = robot.wait(8, until: { $0.buttons.contains { $0.label == "Up next" } })?.buttons.first(where: { $0.label == "Up next" }), robot.go(to: up, depth: robot.look()?.status?.depth ?? 0) != nil else {
            robot.note("couldn’t reach Up next from \(link)")
            return false
        }
        robot.press(.select)
        return robot.wait(8, until: { !songs($0).isEmpty && $0.focus != nil }) != nil
    }

    @MainActor private func selectSleepTimer(_ robot: RemoteControl) -> Bool {
        for _ in 0..<70 where robot.look()?.focus?.label.hasPrefix("Sleep timer") != true { robot.press(.down) }
        if robot.look()?.focus?.label.hasPrefix("Sleep timer") == true { return true }
        robot.note("couldn’t reach the sleep timer")
        return false
    }

    /// The music stops after this track, though Autoplay is on and another device
    /// clears the queue just before.
    @MainActor func testSleepTimerStopsAutoplay() async {
        let robot = RemoteControl("sleep timer")
        for left in [25, 6, 2] {
            guard await opensUpNext("album?id=144&title=Seasons", robot) else { continue }
            await tell(#"{"type":"pause"}"#)
            guard selectSleepTimer(robot) else { continue }
            robot.press(.select)
            sleep(1)
            robot.pick("This track")
            if robot.wait(4, until: { $0.focus?.label.contains("After this track") == true }) == nil { robot.note("the timer isn’t set: \(robot.look()?.focus?.label ?? "nothing")") }
            let playing = robot.look()?.status?.title ?? ""
            // The tracks are 120 seconds long.
            await tell(#"{"type":"seek","position":\#(119 - left)}"#)
            await tell(#"{"type":"play"}"#)
            await tell(#"{"type":"clear_upcoming"}"#)
            if robot.wait(Double(left + 8), until: { $0.status?.state != "playing" && $0.status?.state != "loading" }) == nil { robot.note("with \(left) seconds left, it didn’t stop after \(playing)") }
            if let look = robot.wait(14, until: { $0.status?.state == "playing" }) { robot.note("with \(left) seconds left, music started again after the timer: \(look.status?.title ?? "")") }
        }
        await robot.reset()
        robot.finish()
    }

    /// Music that's added meanwhile leaves the sleep timer's choices alone.
    @MainActor func testAddsWhileChoosingTheTimer() async {
        let robot = RemoteControl("timer choices")
        guard await opensUpNext("album?id=144&title=Seasons", robot) else { return robot.finish() }
        await tell(#"{"type":"pause"}"#)
        guard selectSleepTimer(robot) else { return robot.finish() }
        robot.press(.select)
        sleep(1)
        let before = robot.look()?.focus?.label
        await addSome()
        sleep(2)
        if robot.look()?.focus?.label != before { robot.note("while choosing, the selection went from \(before ?? "nothing") to \(robot.look()?.focus?.label ?? "nothing")") }
        robot.picture("timer choices after adding")
        robot.pick("30 minutes")
        sleep(1)
        if robot.wait(4, until: { $0.focus?.label.hasPrefix("Sleep timer") == true }) == nil { robot.note("after choosing, \(robot.look()?.focus?.label ?? "nothing") is selected") }
        robot.picture("timer chosen after adding")
        guard selectSleepTimer(robot) else { return robot.finish() }
        if robot.look()?.focus?.label.contains("30 min") != true { robot.note("the timer isn’t set: \(robot.look()?.focus?.label ?? "nothing")") }
        await addSome()
        sleep(2)
        if robot.look()?.focus?.label.hasPrefix("Sleep timer") != true { robot.note("after adding, \(robot.look()?.focus?.label ?? "nothing") is selected") }
        robot.picture("timer selected after adding")
        await robot.reset()
        robot.finish()
    }

    /// Whatever another device does above it, the selected track stays selected and in
    /// view. An undo leaves the selection of somebody who has moved on alone.
    @MainActor func testKeepsTheSelection() async {
        let robot = RemoteControl("selection")
        guard await opensUpNext("playlist?id=focus&title=Focus", robot) else { return robot.finish() }
        await tell(#"{"type":"pause"}"#)
        robot.press(.down, 4)
        guard let selected = robot.settle(3)?.focus?.label else { robot.note("nothing is selected"); return robot.finish() }
        func expectSelected(_ what: String) {
            sleep(2)
            let focus = robot.look()?.focus
            if focus?.label != selected { robot.note("\(what), \(focus?.label ?? "nothing") is selected instead of \(selected)") }
            if let frame = focus?.frame, frame.minY < 150 || frame.maxY > 1020 { robot.note("\(what), the selected track is out of view, at \(frame)") }
        }
        await addSome("queue_next")
        expectSelected("after three were added above")
        await addSome("queue_next")
        expectSelected("after three more")
        robot.picture("selection after adding above")
        await tell(#"{"type":"next"}"#)
        await tell(#"{"type":"pause"}"#)
        expectSelected("after the next track started")

        for (what, press) in [("moving to Autoplay", XCUIRemote.Button.down), ("opening the sleep timer", .select)] {
            await tell(#"{"type":"clear_upcoming"}"#)
            // The second time it stays on Autoplay, where the first ended.
            if press == .select { robot.press(.up) }
            if robot.wait(5, until: { $0.focus?.label.hasPrefix("Sleep timer") == true }) == nil { robot.note("after a clear, \(robot.look()?.focus?.label ?? "nothing") is selected") }
            sleep(1)
            robot.press(press)
            sleep(1)
            let chosen = robot.look()?.focus?.label
            await tell(#"{"type":"undo_clear","undoToken":"\#(await undoToken())"}"#)
            sleep(2)
            if robot.look()?.focus?.label != chosen { robot.note("after \(what), the undo moves the selection from \(chosen ?? "nothing") to \(robot.look()?.focus?.label ?? "nothing")") }
            robot.picture("selection undone after \(what)")
        }
        await robot.reset()
        robot.finish()
    }

    /// Another device adds three tracks, which are ones that are in the queue.
    @MainActor private func addSome(_ command: String = "add_to_queue") async {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/connect?token=demo-session")!),
              let log = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let queue = log.compactMap({ ($0["state"] as? [String: Any])?["queue"] as? [[String: Any]] }).last(where: { $0.count > 3 }),
              let message = try? JSONSerialization.data(withJSONObject: ["type": command, "tracks": Array(queue.prefix(3))]) else { return }
        await tell(String(decoding: message, as: UTF8.self))
    }
}
