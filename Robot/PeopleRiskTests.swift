import XCTest

/// Whether anything can end up with the wrong person. Needs songs over 30 seconds
/// (SONG_SECONDS=36), which are the ones that count as played. Two of them need
/// more: MAIN, the server's address when PORT is a door to it, and OTHER, a second
/// server started with RED=1 and FIRST_NAME=sam. testTwoServers only takes
/// pictures, for somebody to look at.
final class PeopleRiskTests: XCTestCase {
    private let everybody = ["-robotPeople", "alex,jo.reed", "-screensaverAfter", "0"]

    @MainActor private func ask(_ path: String) async -> [String: Any] {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "\(main)/api/mock/\(path)\(path.contains("?") ? "&" : "?")token=\(token)")!) else { return [:] }
        let found = try? JSONSerialization.jsonObject(with: data)
        return found as? [String: Any] ?? ["list": found ?? []]
    }

    /// The app can be going through a door that's shut, but the test never does.
    @MainActor private var main: String { RemoteControl.environment["MAIN"] ?? "http://127.0.0.1:\(RemoteControl.environment["PORT"] ?? "3921")" }

    /// Commands are taken from anybody whose session is good.
    private var token = "demo-session"

    /// Who heard which songs, in order.
    @MainActor private func heard() async -> [[String]] { await ask("people")["heard"] as? [[String]] ?? [] }

    @MainActor private func isAsking(_ look: RemoteControl.Look) -> Bool { look.texts.contains("Who’s listening?") && look.focus != nil }

    @MainActor private func openWho(_ robot: RemoteControl) {
        for _ in 0..<4 where (robot.look()?.status?.depth ?? 0) > 0 { robot.press(.menu); sleep(1) }
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.up, 9)
        robot.press(.select)
        if robot.wait(6, until: isAsking) == nil { robot.note("couldn’t open Who’s listening, only \(robot.look()?.focus?.label ?? "nothing")") }
    }

    @MainActor private func choose(_ name: String, _ robot: RemoteControl) {
        robot.press(.left, 4)
        for _ in 0..<4 where robot.look()?.focus?.label.hasPrefix(name) != true { robot.press(.right) }
        robot.press(.select)
    }

    @MainActor private func change(to name: String, _ robot: RemoteControl) {
        openWho(robot)
        choose(name, robot)
        if robot.wait(14, until: { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }) == nil { robot.note("couldn’t change to \(name)") }
    }

    @MainActor private func plays(_ link: String, _ robot: RemoteControl) -> String {
        guard let look = robot.wait(15, until: { $0.status?.state == "playing" && $0.status?.title.isEmpty == false }) else { robot.note("\(link) doesn’t play"); return "" }
        return look.status?.title ?? ""
    }

    /// The server takes no plays for a while. Each still counts for whoever heard it.
    @MainActor func testPlaysStayWithWhoeverHeardThem() async {
        let robot = RemoteControl("whose plays")
        await robot.reset()
        _ = await ask("plays?refuse=" + Array(repeating: "503", count: 60).joined(separator: ","))
        robot.open("play?id=9&title=Album|who", everybody)
        let first = plays("demo’s song", robot)
        _ = robot.wait(8, until: isAsking)
        // It counts after half of it, and the music goes on under the question.
        sleep(22)
        let early = await heard()
        if !early.isEmpty { robot.note("the refused play got through: \(early)") }
        choose("alex", robot)
        _ = robot.wait(12) { $0.status?.place == "discover" && $0.focus != nil }
        sleep(4)
        let none = await heard()
        if !none.isEmpty { robot.note("after the switch, before the server takes any: \(none)") }
        // Now it takes them again.
        robot.press(.select)
        sleep(1)
        change(to: "jo.reed", robot)
        await robot.reset()
        change(to: "alex", robot)
        sleep(3)
        let alex = await heard()
        if alex.contains(where: { $0.last != "demo" }) { robot.note("demo’s play went to somebody else: \(alex)") }
        change(to: "demo", robot)
        sleep(6)
        let demo = await heard()
        if demo != [[first, "demo"]] { robot.note("with demo back, the plays are \(demo) instead of only \(first) for demo") }
        robot.finish()
    }

    /// Around in a hurry, while a song plays. Only its own person keeps the queue.
    @MainActor func testChangesInAHurry() async {
        let robot = RemoteControl("hurry")
        await robot.reset()
        _ = await ask("slowly?queue=3")
        robot.open("play?id=144&title=Seasons|who", everybody)
        let first = plays("demo’s song", robot)
        _ = robot.wait(8, until: isAsking)
        choose("alex", robot)
        for name in ["jo.reed", "alex", "jo.reed"] { change(to: name, robot) }
        sleep(6)
        let now = await ask("people"), queues = now["queues"] as? [String: [String: Any]] ?? [:]
        if queues.keys.sorted() != ["demo"] || queues["demo"]?["title"] as? String != first { robot.note("the queues are \(queues), and \(first) was on") }
        if now["players"] as? [String] != ["jo.reed"] { robot.note("the TV shows up for \(now["players"] ?? "")") }
        if robot.look()?.status?.state != "idle" { robot.note("music plays: \(robot.look()?.status?.title ?? "")") }
        change(to: "demo", robot)
        if robot.wait(8, until: { $0.focus?.label == "Pick up" }) == nil { robot.note("demo isn’t offered their queue") }
        await robot.reset()
        robot.finish()
    }

    /// The server is slow to say whether demo likes the song, and by then it's alex who's on.
    @MainActor func testHeartsStayWithTheirPerson() async {
        let robot = RemoteControl("hearts")
        await robot.reset()
        func heart() -> Bool {
            for _ in 0..<4 where robot.settle(3)?.buttons.contains(where: { $0.label == "Favorite" }) != true { robot.press(.up) }
            guard let look = robot.wait(10, until: { $0.buttons.contains { $0.label == "Favorite" } }), let button = look.buttons.first(where: { $0.label == "Favorite" }), robot.go(to: button, depth: look.status?.depth ?? 0) != nil else { robot.note("couldn’t reach the heart"); return false }
            robot.press(.select)
            sleep(1)
            return true
        }
        func hearts() async -> [[Any]] { await ask("hearts")["list"] as? [[Any]] ?? [] }
        robot.open("play?id=144&title=Seasons", everybody)
        _ = plays("demo’s song", robot)
        guard heart() else { return robot.finish() }
        let one = await hearts()
        if one.last?.first as? String != "demo" || one.last?.last as? Bool != true { robot.note("demo’s heart was sent as \(one)") }

        _ = await ask("slowly?fav-demo=14&fav-alex=20")
        robot.open("play?id=144&title=Seasons|who", everybody)
        _ = plays("demo’s song again", robot)
        _ = robot.wait(8, until: isAsking)
        choose("alex", robot)
        _ = robot.wait(12) { $0.status?.place == "discover" && $0.focus != nil }
        sleep(12)
        _ = await ask("slowly")
        // Alex never liked it, so pressing the heart turns it on.
        await tell(#"{"type":"set_autoplay","enabled":true}"#)
        await playsSeasons(robot)
        robot.picture("hearts alex")
        guard heart() else { return robot.finish() }
        let two = await hearts()
        if two.count < 2 || two.last?.first as? String != "alex" || two.last?.last as? Bool != true { robot.note("alex’s press on a heart that should be empty was sent as \(two.last ?? [])") }
        robot.finish()
    }

    @MainActor private func tell(_ command: String) async {
        _ = await ask("tell?command=" + command.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        sleep(1)
    }

    /// The first song of Seasons, started by another device.
    @MainActor private func playsSeasons(_ robot: RemoteControl) async {
        let track = #"{"entryId":"x1","id":"144-0","title":"Let It Snow","artist":"The Forecasters","album":"Seasons","src":"/library/stream/144/144-0","durationMs":120000,"streamFormat":"flac","recordHistory":true,"libraryTrackId":"144-0","libraryAlbumId":"144"}"#
        await tell(#"{"type":"play_queue","tracks":["# + track + "]}")
        // What's playing is at the end of the top row.
        robot.press(.up, 4)
        robot.press(.right, 8)
        robot.press(.select)
        if robot.wait(6, until: { $0.status?.page == "player" }) == nil { robot.note("couldn’t open the player, only \(robot.look()?.focus?.label ?? "nothing")") }
    }

    /// Whoever is on is removed while their music plays, and a play hasn't been sent.
    @MainActor func testRemovesWhoeverIsPlaying() async {
        let robot = RemoteControl("removing")
        await robot.reset()
        _ = await ask("plays?refuse=503")
        robot.open("play?id=9&title=Album|who", ["-robotPeople", "alex", "-screensaverAfter", "0"])
        let first = plays("demo’s song", robot)
        _ = robot.wait(8, until: isAsking)
        sleep(22)
        robot.remote.press(.select, forDuration: 1.2)
        sleep(1)
        robot.pick("Remove from this TV")
        sleep(2)
        robot.picture("removing asks")
        robot.pick("Remove")
        // Only alex is left, so straight to alex.
        if robot.wait(14, until: { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }) == nil { robot.note("after removing demo: \(robot.look()?.texts.prefix(5) ?? [])") }
        if robot.look()?.status?.state != "idle" { robot.note("demo’s music goes on") }
        sleep(4)
        let now = await ask("people")
        print("ROBOT-LOG removing: heard \(now["heard"] ?? ""), first \(first), players \(now["players"] ?? "")")
        if (now["heard"] as? [[String]] ?? []).contains(where: { $0.last != "demo" }) { robot.note("demo’s play went to \(now["heard"] ?? "")") }
        if now["heard"] as? [[String]] != [[first, "demo"]] { robot.note("demo’s play wasn’t sent before the session ended") }
        if now["players"] as? [String] != ["alex"] { robot.note("the TV shows up for \(now["players"] ?? "")") }
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.up, 9)
        if robot.look()?.buttons.contains(where: { $0.label.contains("change who’s listening") }) == true { robot.note("the circle is still there with one person") }
        robot.picture("removing alone")
        // By now demo's session is over, and demo's next sign-in is a new one.
        if now["ended"] as? [String] != [] { print("ROBOT-LOG removing: ended \(now["ended"] ?? "")") }
        await robot.reset()
        robot.finish()
    }

    /// The session ends while the music plays.
    @MainActor func testSessionEndsWhilePlaying() async {
        let robot = RemoteControl("ends while playing")
        await robot.reset()
        robot.open("play?id=144&title=Seasons", everybody)
        let first = plays("demo’s song", robot)
        sleep(3)
        token = "alex-session"
        _ = await ask("people?end=demo")
        await tell(#"{"type":"next"}"#)
        if robot.wait(25, until: { self.isAsking($0) && $0.focus?.label.hasPrefix("demo") == true }) == nil { robot.note("doesn’t ask who’s listening, with demo selected: \(robot.look()?.texts.prefix(6) ?? [])") }
        if robot.look()?.status?.state == "playing" { robot.note("the music goes on without a session") }
        robot.picture("ended while playing")
        choose("alex", robot)
        if robot.wait(12, until: { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }) == nil { robot.note("alex’s Discover doesn’t open") }
        if robot.look()?.buttons.contains(where: { $0.label == "Pick up" }) == true { robot.note("alex is offered demo’s queue") }
        print("ROBOT-LOG ends while playing: \(first), then \(await ask("people")["queues"] ?? "")")
        _ = await ask("people?begin=demo")
        token = "demo-session"
        await robot.reset()

        // And with one person.
        robot.open("play?id=144&title=Seasons", ["-screensaverAfter", "0"])
        _ = plays("one person’s song", robot)
        token = "alex-session"
        _ = await ask("people?end=demo")
        await tell(#"{"type":"next"}"#)
        if robot.wait(25, until: { $0.texts.contains("Sign in to your server") }) == nil { robot.note("alone, no sign-in page: \(robot.look()?.texts.prefix(6) ?? [])") }
        robot.picture("ended alone")
        _ = await ask("people?begin=demo")
        token = "demo-session"
        await robot.reset()
        robot.finish()
    }

    /// Nobody's name breaks the page. These have no session on the server, which is only noticed later.
    @MainActor func testManyAndOddNames() async {
        let robot = RemoteControl("many names")
        await robot.reset()
        robot.open("who", ["-robotPeople", "bartholomew.featherstonehaugh.the.third.of.somewhere,李小龍,Ольга Петрова,نور,_x_,99,zoë", "-screensaverAfter", "0"])
        guard robot.wait(10, until: isAsking) != nil else { robot.note("doesn’t ask"); return robot.finish() }
        robot.picture("many first")
        var seen: [String] = []
        for _ in 0..<9 {
            seen.append(robot.settle(3)?.focus?.label ?? "nothing")
            if let frame = robot.look()?.focus?.frame, frame.minX < 0 || frame.maxX > 1920 { robot.note("\(seen.last!) is off the screen") }
            robot.press(.right)
            usleep(400_000)
        }
        print("ROBOT-LOG many names: \(seen)")
        if Set(seen).count != 9 || seen.last?.hasPrefix("Add a person") != true { robot.note("Right reaches \(seen)") }
        robot.picture("many last")
        robot.open("settings", ["-robotPeople", "bartholomew.featherstonehaugh.the.third.of.somewhere,李小龍,Ольга Петрова,نور,_x_,99,zoë", "-screensaverAfter", "0"])
        for _ in 0..<22 where robot.look()?.focus?.label.hasPrefix("bartholomew") != true { robot.press(.down) }
        robot.picture("many settings")
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.picture("many menu")
        robot.finish()
    }

    /// The server is off when demo goes. The queue waits on the TV, unless another player saves a newer one.
    @MainActor func testKeepsTheQueueWithoutAServer() async {
        let robot = RemoteControl("server off")
        guard let door = RemoteControl.environment["PORT"] else { return }
        await robot.reset()
        func shut(_ isShut: Bool) async { _ = await ask("door?port=\(door)&mode=\(isShut ? "gone" : "ok")"); sleep(1) }
        for isNewer in [false, true] {
            robot.open("play?id=144&title=Seasons|who", everybody)
            let first = plays("demo’s song", robot)
            await tell(#"{"type":"seek","position":40}"#)
            sleep(6)
            _ = robot.wait(8, until: isAsking)
            await shut(true)
            choose("alex", robot)
            if robot.wait(16, until: { $0.status?.depth == 0 && $0.focus != nil && !self.isAsking($0) }) == nil { robot.note("without a server, alex’s page doesn’t open") }
            if robot.look()?.status?.state != "idle" { robot.note("without a server, the music goes on") }
            robot.picture("server off alex \(isNewer)")
            sleep(3)
            if isNewer {
                var request = URLRequest(url: URL(string: "\(main)/api/play-queue")!)
                request.httpMethod = "PUT"
                request.setValue("Bearer demo-session", forHTTPHeaderField: "Authorization")
                request.httpBody = Data(#"{"streamPaths":["/library/stream/9/9-0"],"current":0,"positionMs":9000,"device":"Aurral on Phone 1234abcd"}"#.utf8)
                _ = try? await URLSession.shared.data(for: request)
            }
            await shut(false)
            sleep(3)
            change(to: "demo", robot)
            if isNewer {
                // The Mac plays, which comes before anything saved.
                if robot.wait(10, until: { $0.buttons.contains { $0.label == "Play here" } }) == nil { robot.note("the Mac isn’t offered: \(robot.look()?.texts.prefix(8) ?? [])") }
                if robot.look()?.texts.contains("Pick up where you left off") == true { robot.note("the older queue on the TV won over the newer one") }
                continue
            }
            guard let offer = robot.wait(10, until: { $0.buttons.contains { $0.label == "Pick up" } }) else { robot.note("newer \(isNewer): nothing to pick up: \(robot.look()?.texts.prefix(8) ?? [])"); continue }
            let says = offer.texts.first { $0.hasPrefix("Pick up") } ?? ""
            if says.contains("where you left off") == isNewer { robot.note("newer \(isNewer): it says “\(says)”") }
            robot.picture("server off demo \(isNewer)")
            if offer.focus?.label != "Pick up" { robot.note("newer \(isNewer): \(offer.focus?.label ?? "nothing") is selected") }
            robot.press(.select)
            guard let on = robot.wait(8, until: { $0.status?.state == "playing" })?.status else { robot.note("newer \(isNewer): Pick up doesn’t play"); continue }
            if !isNewer, on.title != first || !(40...60).contains(on.position) { robot.note("picks up \(on.title) at \(on.position) instead of \(first) at about 46") }
            if isNewer, on.title == first { robot.note("the older queue on the TV won over the newer one") }
            print("ROBOT-LOG server off: newer \(isNewer), \(says), \(on.title) at \(on.position)")
        }
        await robot.reset()
        robot.finish()
    }

    @MainActor private func type(_ text: String, into field: XCUIElement, clearing count: Int = 0, last: Bool, _ robot: RemoteControl) {
        guard field.waitForExistence(timeout: 8) else { return robot.note("no field for \(text)") }
        for button in [XCUIRemote.Button.up, .down] { for _ in 0..<5 where !field.hasFocus { robot.press(button) } }
        robot.press(.select)
        sleep(2)
        if count > 0 { robot.app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count)) }
        robot.app.typeText(text)
        let key = robot.app.descendants(matching: .any)[last ? "done" : "next"].firstMatch
        guard key.waitForExistence(timeout: 3) else { return robot.note("no way to finish typing \(text)") }
        for _ in 0..<5 where !key.hasFocus { robot.press(.down) }
        robot.press(.select)
        sleep(2)
    }

    /// Two servers with the same addresses for everything, but other pictures and other lengths.
    @MainActor func testTwoServers() async {
        let robot = RemoteControl("two servers")
        guard let other = RemoteControl.environment["OTHER"] else { return }
        await robot.reset()
        robot.open("who", everybody)
        _ = robot.wait(8, until: isAsking)
        robot.press(.right, 5)
        robot.press(.select)
        let address = robot.app.textFields.element(boundBy: 0)
        type(other, into: address, clearing: 40, last: false, robot)
        robot.picture("two typed")
        // The next field opens by itself.
        robot.app.typeText("sam")
        robot.picture("two name")
        for word in ["next"] { let key = robot.app.descendants(matching: .any)[word].firstMatch; for _ in 0..<5 where !key.hasFocus { robot.press(.down) }; robot.press(.select); sleep(2) }
        robot.app.typeText("sam")
        let done = robot.app.descendants(matching: .any)["done"].firstMatch
        for _ in 0..<5 where !done.hasFocus { robot.press(.down) }
        robot.press(.select)
        if robot.wait(15, until: { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }) == nil { robot.note("couldn’t add sam: \(robot.look()?.texts.prefix(8) ?? [])"); return robot.finish() }
        sleep(3)
        robot.picture("two sam, all red")
        openWho(robot)
        robot.picture("two asking")
        choose("demo", robot)
        _ = robot.wait(14) { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }
        sleep(2)
        robot.picture("two demo, in colors")
        // Now sam comes back while demo's pictures are still on their way.
        change(to: "sam", robot)
        _ = await ask("slowly?cover=24")
        openWho(robot)
        choose("demo", robot)
        _ = robot.wait(14) { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }
        robot.picture("two demo, still loading")
        openWho(robot)
        choose("sam", robot)
        _ = robot.wait(14) { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }
        sleep(3)
        robot.picture("two sam at once, all red")
        sleep(24)
        robot.picture("two sam again, all red")
        robot.press(.down, 4)
        sleep(2)
        robot.picture("two sam further down, all red")
        robot.finish()
    }

    /// Signing out alone and in again keeps the settings. Somebody else starts with the usual ones.
    @MainActor func testSignsOutAndIn() async {
        let robot = RemoteControl("out and in")
        await robot.reset()
        func reach(_ row: String) -> String {
            for button in [XCUIRemote.Button.down, .up] { for _ in 0..<24 where robot.look()?.focus?.label.hasPrefix(row) != true { robot.press(button) } }
            let label = robot.look()?.focus?.label ?? "nothing"
            if !label.hasPrefix(row) { robot.note("couldn’t reach \(row), only \(label)") }
            return label
        }
        func openSettings() {
            for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
            robot.press(.down, 9)
            robot.press(.select)
            _ = robot.wait(6) { $0.status?.place == "settings" && $0.status?.isMenuOpen == false }
        }
        func signOut() {
            robot.press(.select)
            sleep(1)
            robot.pick("Sign out")
            if robot.wait(8, until: { $0.texts.contains("Sign in to your server") }) == nil { robot.note("no sign-in page after signing out") }
        }
        func signIn(_ name: String) {
            func finish(_ word: String) {
                let key = robot.app.descendants(matching: .any)[word].firstMatch
                guard key.waitForExistence(timeout: 3) else { return robot.note("no \(word) key") }
                for _ in 0..<5 where !key.hasFocus { robot.press(.down) }
                robot.press(.select)
                sleep(2)
            }
            let address = robot.app.textFields.element(boundBy: 0)
            for _ in 0..<5 where !address.hasFocus { robot.press(.up) }
            robot.press(.select)
            sleep(2)
            for (index, text) in [RemoteControl.server, name, name].enumerated() {
                robot.app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
                robot.app.typeText(text)
                finish(index == 2 ? "done" : "next")
            }
            if robot.wait(15, until: { $0.status?.place == "discover" && $0.focus != nil }) == nil { robot.note("couldn’t sign in as \(name): \(robot.look()?.texts.prefix(8) ?? [])") }
        }
        robot.open("settings", ["-screensaverAfter", "0"])
        _ = reach("Autoplay"); robot.press(.select)
        _ = reach("Skip previews"); robot.press(.select)
        _ = reach("demo")
        signOut()
        signIn("demo")
        openSettings()
        if !reach("Autoplay").contains("Off") { robot.note("demo’s Autoplay came back on") }
        if !reach("Skip previews").contains("On") { robot.note("demo’s Skip previews went off") }
        _ = reach("demo")
        signOut()
        signIn("alex")
        openSettings()
        if !reach("Autoplay").contains("On") { robot.note("alex got demo’s Autoplay") }
        if !reach("Skip previews").contains("Off") { robot.note("alex got demo’s Skip previews") }
        if reach("alex").contains("Sign out") != true { robot.note("alex isn’t alone: \(robot.look()?.focus?.label ?? "")") }
        robot.picture("out and in alex")
        await robot.reset()
        robot.finish()
    }

    /// From two people to nobody.
    @MainActor func testRemovesEverybody() async {
        let robot = RemoteControl("everybody")
        await robot.reset()
        robot.open("who", ["-robotPeople", "alex", "-screensaverAfter", "0"])
        _ = robot.wait(8, until: isAsking)
        robot.remote.press(.select, forDuration: 1.2)
        sleep(1)
        robot.pick("Remove from this TV")
        sleep(2)
        robot.pick("Remove")
        if robot.wait(14, until: { $0.status?.place == "discover" && $0.focus != nil && !self.isAsking($0) }) == nil { robot.note("after removing demo, alex’s Discover doesn’t open") }
        for _ in 0..<12 where robot.look()?.status?.isMenuOpen != true { robot.press(.left) }
        robot.press(.down, 9)
        robot.press(.select)
        for _ in 0..<24 where robot.look()?.focus?.label.hasPrefix("alex") != true { robot.press(.down) }
        if robot.look()?.focus?.label.contains("Sign out") != true { robot.note("alone, alex’s row says \(robot.look()?.focus?.label ?? "nothing")") }
        robot.press(.select)
        sleep(1)
        robot.pick("Sign out")
        if robot.wait(8, until: { $0.texts.contains("Sign in to your server") && !$0.texts.contains("Who’s listening?") }) == nil { robot.note("with nobody left: \(robot.look()?.texts.prefix(6) ?? [])") }
        robot.picture("everybody gone")
        let now = await ask("people")
        if now["players"] as? [String] != [] { robot.note("the TV still shows up for \(now["players"] ?? "")") }
        _ = await ask("people?begin=alex")
        await robot.reset()
        robot.finish()
    }

    /// Opens Up next with Seasons on, and selects a row or button in it.
    @MainActor private func select(_ target: String, with button: XCUIRemote.Button, _ robot: RemoteControl) -> Bool {
        robot.open("play?id=144&title=Seasons|upnext", ["-screensaverAfter", "0"])
        _ = robot.wait(12) { $0.status?.state == "playing" && $0.focus != nil && $0.status?.page == "panel" }
        for _ in 0..<30 where robot.look()?.focus?.label.hasPrefix(target) != true { robot.press(button) }
        if robot.look()?.focus?.label.hasPrefix(target) == true { return true }
        robot.note("couldn’t reach \(target), only \(robot.look()?.focus?.label ?? "nothing")")
        return false
    }

    @MainActor func testUndoWithClearSelected() async {
        let robot = RemoteControl("undo on clear")
        await robot.reset()
        guard select("Clear Up next", with: .up, robot) else { return robot.finish() }
        await tell(#"{"type":"clear_upcoming"}"#)
        if robot.wait(5, until: { $0.focus?.label.hasPrefix("Sleep timer") == true }) == nil { robot.note("after the clear, \(robot.look()?.focus?.label ?? "nothing") is selected") }
        let log = await ask("connect")["list"] as? [[String: Any]] ?? []
        let undo = log.last { $0["undoToken"] is String }?["undoToken"] as? String ?? ""
        await tell(#"{"type":"undo_clear","undoToken":"\#(undo)"}"#)
        if robot.wait(5, until: { $0.focus?.label.hasPrefix("Clear Up next") == true }) == nil { robot.note("after the undo, \(robot.look()?.focus?.label ?? "nothing") is selected instead of Clear, as before") }
        robot.picture("undo on clear")
        robot.finish()
    }

    /// The timer runs out after the last song has ended, while Autoplay's answer is on its way.
    @MainActor func testTimerRunsOutInTheGap() async {
        let robot = RemoteControl("timer in the gap")
        await robot.reset()
        guard select("Sleep timer", with: .down, robot) else { return robot.finish() }
        robot.press(.select)
        sleep(1)
        robot.pick("15 minutes")
        let ends = Date.now + 15 * 60
        guard robot.wait(4, until: { $0.focus?.label.contains("15 min") == true }) != nil else { robot.note("the timer isn’t set: \(robot.look()?.focus?.label ?? "nothing")"); return robot.finish() }
        await tell(#"{"type":"set_autoplay","enabled":true}"#)
        while ends.timeIntervalSinceNow > 32 { try? await Task.sleep(for: .seconds(2)) }
        _ = await ask("slowly?radio=25")
        // The song ends about 9 seconds before the timer, and the answer comes about 10 after it.
        await tell(#"{"type":"seek","position":97}"#)
        await tell(#"{"type":"clear_upcoming"}"#)
        while ends.timeIntervalSinceNow > 4 { try? await Task.sleep(for: .milliseconds(500)) }
        let before = robot.look()?.status?.state ?? "gone"
        var states: [String] = []
        for _ in 0..<50 { states.append(robot.look()?.status?.state ?? "gone"); try? await Task.sleep(for: .milliseconds(800)) }
        print("ROBOT-LOG timer in the gap: \(before) 4 s before, then \(Set(states).sorted())")
        if before != "idle" { robot.note("the song hadn’t ended yet: \(before)") }
        if states.contains("playing") || states.contains("loading") { robot.note("music started after the timer ran out") }
        await robot.reset()
        robot.finish()
    }

    // MARK: Waiting for more songs

    /// Up to the end of the last track, with the server refusing to give more.
    @MainActor private func waitsForMore(_ what: String, _ robot: RemoteControl, _ more: [String] = []) async -> String? {
        await robot.reset()
        robot.open("play?id=1&title=Album", more + ["-screensaverAfter", "0"])
        guard robot.wait(15, until: { $0.status?.state == "playing" }) != nil else { robot.note("\(what): doesn’t play"); return nil }
        _ = await ask("radio?status=503")
        for _ in 0..<2 { await tell(#"{"type":"next"}"#) }
        await tell(#"{"type":"seek","position":54}"#)
        guard robot.wait(20, until: { $0.status?.state == "idle" && $0.texts.contains("Can’t reach the server. Trying again…") }) != nil else { robot.note("\(what): isn’t trying again, but \(robot.look()?.status.map { "\($0)" } ?? "gone")"); return nil }
        return robot.look()?.status?.title
    }

    /// Longer than the longest wait between two tries.
    @MainActor private func staysQuiet(_ what: String, _ robot: RemoteControl) async {
        _ = await ask("radio?status=0")
        for _ in 0..<24 {
            if let now = robot.look()?.status, now.state != "idle", now.state != "paused" { return robot.note("\(what): music started by itself, \(now.title)") }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Whoever comes next doesn’t get the music somebody else was waiting for.
    @MainActor func testNobodyGetsMusicFromBefore() async {
        let robot = RemoteControl("waiting, then")
        if await waitsForMore("another person", robot, ["-robotPeople", "alex,jo.reed"]) != nil {
            change(to: "alex", robot)
            await staysQuiet("another person", robot)
            if robot.look()?.texts.contains(where: { $0.contains("Can’t reach the server") }) == true { robot.note("alex reads that the server can’t be reached") }
            change(to: "demo", robot)
            await staysQuiet("back again", robot)
            robot.picture("waiting back again")
        }
        if await waitsForMore("another device", robot) != nil {
            await tell(#"{"type":"export_snapshot"}"#)
            await staysQuiet("another device", robot)
        }
        // Something else is chosen, and goes on being what plays.
        if await waitsForMore("something else", robot) != nil {
            await tell(#"{"type":"previous"}"#)
            guard let now = robot.wait(8, until: { $0.status?.state == "playing" })?.status else { robot.note("Previous doesn’t play the last track again"); return robot.finish() }
            _ = await ask("radio?status=0")
            sleep(11)
            if robot.look()?.status?.title != now.title { robot.note("\(now.title) was cut off by \(robot.look()?.status?.title ?? "nothing")") }
        }
        await robot.reset()
        robot.finish()
    }

    /// The last track ends with the app in the background.
    @MainActor func testEndsInTheBackground() async {
        let robot = RemoteControl("ends unseen")
        await robot.reset()
        robot.open("play?id=1&title=Album", ["-screensaverAfter", "0"])
        _ = robot.wait(15) { $0.status?.state == "playing" }
        _ = await ask("radio?status=503")
        for _ in 0..<2 { await tell(#"{"type":"next"}"#) }
        await tell(#"{"type":"seek","position":46}"#)
        let last = robot.look()?.status?.title ?? ""
        robot.press(.home)
        sleep(22)
        _ = await ask("radio?status=0")
        sleep(10)
        robot.app.activate()
        _ = robot.app.wait(for: .runningForeground, timeout: 10)
        sleep(2)
        robot.picture("ends unseen")
        await staysQuiet("back in the app", robot)
        robot.press(.playPause)
        if robot.wait(14, until: { $0.status?.state == "playing" && $0.status?.title != last }) == nil { robot.note("Play gives \(robot.look()?.status.map { "\($0)" } ?? "nothing")") }
        await robot.reset()
        robot.finish()
    }

    /// A list of more songs than the queue takes at once.
    @MainActor func testALongListGoesOnAfterAnOutage() async {
        let robot = RemoteControl("long list")
        for ends in [false, true] {
            await robot.reset()
            // Shuffled, it takes a hundred at a time, and says which it has had.
            robot.open("tracks", ["-screensaverAfter", "0"])
            guard let page = robot.wait(10, until: { $0.focus != nil && $0.buttons.contains { $0.label == "Shuffle" } }), let start = page.buttons.first(where: { $0.label == "Shuffle" }), robot.go(to: start, depth: page.status?.depth ?? 0) != nil else { robot.note("couldn’t reach Shuffle"); continue }
            robot.press(.select)
            guard robot.wait(12, until: { $0.status?.state == "playing" }) != nil else { robot.note("the list doesn’t play"); continue }
            _ = await ask("radio?status=503")
            let next = #"{"type":"next"}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            for count in 1...(ends ? 130 : 95) {
                _ = await ask("tell?command=\(next)")
                try? await Task.sleep(for: .milliseconds(150))
                if ends, count > 95, count % 4 == 0, robot.look()?.status?.state == "idle" { break }
            }
            sleep(3)
            guard let before = robot.look()?.status else { robot.note("the app is gone"); continue }
            print("ROBOT-LOG long list: \(ends ? "at its end" : "nearly there"), \(before)")
            if ends, before.state != "idle" { robot.note("never got to the end: \(before)") }
            if ends { robot.picture("long list ended") }
            _ = await ask("radio?status=0")
            if ends, robot.wait(16, until: { $0.status?.state == "playing" && $0.status?.title != before.title }) == nil { robot.note("ended, it’s \(robot.look()?.status.map { "\($0)" } ?? "gone") after the server came back"); continue }
            if !ends { sleep(10) }
            var titles: [String] = []
            for _ in 0..<12 { titles.append(robot.look()?.status?.title ?? ""); await tell(#"{"type":"next"}"#) }
            print("ROBOT-LOG long list goes on with \(titles)")
            // It's still the list, and not Autoplay's few.
            if Set(titles).count < 9 || robot.look()?.status?.state != "playing" { robot.note("\(ends ? "after the end" : "nearly there"): doesn’t go on: \(titles)") }
        }
        await robot.reset()
        robot.finish()
    }

    /// It takes the question and never answers, so each try takes its time.
    @MainActor func testASilentServer() async {
        let robot = RemoteControl("silent")
        await robot.reset()
        let port = await ask("door?mode=ok")["port"] as? Int ?? 0
        robot.open("play?id=1&title=Album", ["-screensaverAfter", "0", "-robotServer", "http://127.0.0.1:\(port)"])
        guard robot.wait(15, until: { $0.status?.state == "playing" }) != nil else { robot.note("doesn’t play"); return robot.finish() }
        _ = await ask("radio?status=503")
        for _ in 0..<2 { await tell(#"{"type":"next"}"#) }
        await tell(#"{"type":"seek","position":40}"#)
        let last = robot.look()?.status?.title ?? ""
        sleep(4)
        _ = await ask("door?port=\(port)&mode=silent")
        _ = await ask("radio?status=0")
        guard robot.wait(35, until: { $0.status?.state == "idle" }) != nil else { robot.note("didn’t end: \(robot.look()?.status.map { "\($0)" } ?? "gone")"); return robot.finish() }
        robot.picture("silent ended")
        if robot.look()?.texts.contains("Can’t reach the server. Trying again…") != true { robot.note("doesn’t say it’s trying again: \(robot.look()?.texts ?? [])") }
        sleep(20)
        _ = await ask("door?port=\(port)&mode=ok")
        let back = Date.now
        if robot.wait(75, until: { $0.status?.state == "playing" && $0.status?.title != last }) == nil { robot.note("no music 75 seconds after the server came back") }
        print("ROBOT-LOG silent: music \(Int(-back.timeIntervalSinceNow)) seconds after the server was back")
        await robot.reset()
        robot.finish()
    }

    /// The real sleep timer, after the last track has ended.
    @MainActor func testTimerRunsOutWhileWaiting() async {
        let robot = RemoteControl("timer while waiting")
        await robot.reset()
        guard select("Sleep timer", with: .down, robot) else { return robot.finish() }
        robot.press(.select)
        sleep(1)
        robot.pick("15 minutes")
        let ends = Date.now + 15 * 60
        guard robot.wait(4, until: { $0.focus?.label.contains("15 min") == true }) != nil else { robot.note("the timer isn’t set"); return robot.finish() }
        while ends.timeIntervalSinceNow > 60 { try? await Task.sleep(for: .seconds(2)) }
        _ = await ask("radio?status=503")
        await tell(#"{"type":"clear_upcoming"}"#)
        await tell(#"{"type":"seek","position":110}"#)
        while ends.timeIntervalSinceNow > 5 { try? await Task.sleep(for: .milliseconds(500)) }
        let before = robot.look()?.status?.state ?? "gone"
        if before != "idle" { robot.note("the track hadn’t ended yet: \(before)") }
        while ends.timeIntervalSinceNow > -3 { try? await Task.sleep(for: .milliseconds(500)) }
        await staysQuiet("after the timer", robot)
        await robot.reset()
        robot.finish()
    }
}
