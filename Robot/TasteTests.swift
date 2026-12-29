import XCTest

/// Leaving a track, playlist or Flow out of the taste profile.
final class TasteTests: XCTestCase {
    private struct Server: Decodable { let excluded: [String]; let heard: [[String?]] }
    private static let exclude = "Exclude from taste profile", include = "Include in taste profile"

    @MainActor private func server(_ query: String = "") async -> Server? {
        guard let url = URL(string: "\(RemoteControl.server)/api/mock/taste\(query)"), let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONDecoder().decode(Server.self, from: data)
    }

    @MainActor private func press(_ label: String, _ robot: RemoteControl) -> Bool {
        if let now = robot.wait(12, until: { $0.buttons.contains { $0.label == label } }), let target = now.buttons.first(where: { $0.label == label }), robot.go(to: target, depth: now.status?.depth ?? 0) != nil {
            robot.press(.select)
            sleep(1)
            return true
        }
        robot.note("couldn’t reach “\(label)”. It has \(robot.look()?.buttons.map(\.label) ?? [])")
        return false
    }

    @MainActor private func reach(track: String, _ robot: RemoteControl) -> Bool {
        if let now = robot.wait(10, until: { $0.buttons.contains { $0.label.hasPrefix(track) } }), let row = now.buttons.first(where: { $0.label.hasPrefix(track) }), robot.go(to: row, depth: 1) != nil { return true }
        robot.note("couldn’t reach \(track). It has \(robot.look()?.buttons.map(\.label) ?? [])")
        return false
    }

    @MainActor private func hold(_ track: String, _ robot: RemoteControl) {
        guard reach(track: track, robot) else { return }
        robot.remote.press(.select, forDuration: 1.2)
        sleep(1)
    }

    @MainActor private func expect(_ note: String, _ detail: String, _ robot: RemoteControl) {
        if robot.wait(5, until: { look in look.texts.contains(note) && look.texts.contains(detail) || look.texts.contains { $0.contains(note) && $0.contains(detail) } }) == nil { robot.note("doesn’t say “\(note). \(detail)” It says \(robot.look()?.texts.suffix(8) ?? [])") }
    }

    @MainActor func testExcludesATrack() async {
        let robot = RemoteControl("taste track")
        await robot.reset()
        robot.open("playlist?id=mix&title=Road%20trip")
        hold("Part 3", robot)
        robot.picture("taste held")
        robot.pick(Self.exclude)
        expect("Excluded from taste profile", "Future plays of this track won’t shape your recommendations.", robot)
        robot.picture("taste excluded")
        if robot.settle(4)?.focus?.label.hasPrefix("Part 3") != true { robot.note("the focus isn’t back on the track but on \(robot.look()?.focus?.label ?? "nothing")") }
        if await server()?.excluded.filter({ $0.hasPrefix("track:[") }).count != 1 { robot.note("the server doesn’t have the track") }
        if robot.wait(9, until: { look in !look.texts.contains { $0.contains("Excluded from taste profile") } }) == nil { robot.note("the message never goes away") }

        // The same track in the player knows about it.
        robot.press(.select)
        guard robot.wait(12, until: { $0.status?.page == "player" }) != nil, press("More", robot) else { return robot.finish() }
        robot.picture("taste player menu")
        robot.pick(Self.include)
        expect("Included in taste profile", "Future plays of this track will shape your recommendations.", robot)
        robot.picture("taste player")
        if await server()?.excluded.isEmpty != true { robot.note("the server still leaves the track out") }
        await robot.reset()
        robot.finish()
    }

    @MainActor func testExcludesAPlaylistAndSaysWhatPlaysFromIt() async {
        let robot = RemoteControl("taste playlist")
        await robot.reset()
        robot.open("playlist?id=mix&title=Road%20trip")
        guard press("More", robot) else { return robot.finish() }
        robot.picture("taste playlist menu")
        robot.pick(Self.exclude)
        expect("Excluded from taste profile", "Future plays from this playlist won’t shape your recommendations.", robot)
        if robot.settle(4)?.focus?.label != "More" { robot.note("the focus isn’t back on More but on \(robot.look()?.focus?.label ?? "nothing")") }
        if await server()?.excluded != ["playlist:mix"] { robot.note("the server has \(await server()?.excluded ?? [])") }
        robot.press(.select)
        sleep(1)
        robot.picture("taste playlist excluded menu")
        if robot.look()?.buttons.contains(where: { $0.label == Self.include }) != true { robot.note("doesn’t offer to include it again") }
        robot.press(.menu)
        sleep(1)

        // Half of it is enough to count, and it has to be longer than 30 seconds.
        if reach(track: "Part 3", robot) {
            robot.press(.select)
            var heard: [[String?]] = []
            for _ in 0..<45 where heard.isEmpty {
                sleep(1)
                heard = await server()?.heard ?? []
            }
            if heard.first?.last != "playlist:mix" { robot.note("the play was reported as \(heard)") }
        }
        // A Flow says so.
        robot.open("flows")
        robot.press(.select)
        if robot.wait(8, until: { $0.status?.page == "playlist" }) != nil, press("More", robot) {
            robot.picture("taste flow menu")
            robot.pick(Self.exclude)
            expect("Excluded from taste profile", "Future plays from this Flow won’t shape your recommendations.", robot)
            if await server()?.excluded.contains(where: { $0.hasPrefix("flow:") }) != true { robot.note("the server doesn’t have the Flow") }
        }
        await robot.reset()
        robot.finish()
    }

    /// Leaving out a playlist from Discover also leaves out the copy in the Library.
    @MainActor func testASyncedCopyIsTheSamePlaylist() async {
        let robot = RemoteControl("taste copy")
        await robot.reset()
        robot.open("explore")
        for _ in 0..<6 where (robot.settle(4)?.focus?.frame.height ?? 0) < 230 { robot.press(.down) }
        robot.press(.select)
        // That can be a genre, with playlists in it.
        if robot.wait(6, until: { $0.status?.page == "topic" && $0.focus.map { $0.frame.height > 230 } == true }) != nil { robot.press(.select) }
        guard robot.wait(10, until: { $0.status?.page == "browse" }) != nil, press("More", robot) else { robot.note("couldn’t open a playlist from Discover"); return robot.finish() }
        robot.picture("taste browse menu")
        robot.pick(Self.exclude)
        expect("Excluded from taste profile", "Future plays from this playlist won’t shape your recommendations.", robot)
        if press("Sync", robot) {
            robot.pick("Sync playlist")
            if press("Open playlist", robot), robot.wait(8, until: { $0.status?.page == "playlist" }) != nil, press("More", robot) {
                robot.picture("taste copy menu")
                if robot.look()?.buttons.contains(where: { $0.label == Self.include }) != true { robot.note("the copy isn’t left out as well: \(await server()?.excluded ?? [])") }
            }
        }
        await robot.reset()
        robot.finish()
    }

    @MainActor func testWhenTheServerCannot() async throws {
        let robot = RemoteControl("taste refused")
        await robot.reset()
        robot.open("playlist?id=mix&title=Road%20trip")
        _ = await server("?is=broken")
        if press("More", robot) {
            robot.pick(Self.exclude)
            if robot.wait(6, until: { $0.texts.contains("Try again.") }) == nil { robot.note("doesn’t say it failed") }
            robot.picture("taste refused")
            robot.press(.select)
            sleep(1)
            if press("More", robot), robot.look()?.buttons.contains(where: { $0.label == Self.exclude }) != true { robot.note("it still looks excluded") }
        }
        _ = await server()
        // Before 3.5.0 there's no such thing, and no button that opens an empty menu.
        _ = try await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/version?is=3.4.1")!)
        robot.open("playlist?id=weekly&title=Weekly%20discovery")
        sleep(2)
        if robot.settle()?.buttons.contains(where: { $0.label == "More" }) == true { robot.note("an old server still gets a More button") }
        robot.open("album?id=1&title=Seamless")
        hold("Part 1", robot)
        robot.picture("taste old server")
        if robot.look()?.buttons.contains(where: { $0.label == Self.exclude }) == true { robot.note("an old server is offered it on a track") }
        _ = try await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/version")!)
        await robot.reset()
        robot.finish()
    }
}
