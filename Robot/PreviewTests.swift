import XCTest

/// Tracks that aren't in the library: how they're marked, skipped and downloaded.
final class PreviewTests: XCTestCase {
    private static let flow = "playlist?id=finds&title=Fresh%20finds"

    @MainActor private func reach(_ label: String, _ robot: RemoteControl) -> Bool {
        if let now = robot.wait(10, until: { $0.buttons.contains { $0.label == label } }), let target = now.buttons.first(where: { $0.label == label }), robot.go(to: target, depth: now.status?.depth ?? 0) != nil { return true }
        robot.note("couldn’t reach “\(label)”. It has \(robot.look()?.buttons.map(\.label) ?? [])")
        return false
    }

    @MainActor func testDownloadsWhatAFlowIsMissing() async throws {
        let robot = RemoteControl("flow")
        await robot.reset()
        robot.open(Self.flow)
        if robot.wait(10, until: { look in look.texts.contains("2 tracks not downloaded") && look.buttons.count { $0.label.hasSuffix("Preview") } == 2 }) == nil { robot.note("doesn’t show what’s missing: \(robot.look()?.buttons.map(\.label) ?? [])") }
        robot.picture("flow missing")
        // Changing your mind changes nothing.
        guard reach("Download 2 tracks", robot) else { return robot.finish() }
        robot.press(.select)
        sleep(1)
        robot.picture("flow asking")
        robot.pick("Cancel")
        if robot.wait(5, until: { $0.focus?.label == "Download 2 tracks" }) == nil { robot.note("Cancel didn’t return to the button") }

        robot.press(.select)
        sleep(1)
        robot.pick("Download")
        if robot.wait(20, until: { $0.focus?.label == "Downloading, 1 of 2" && $0.texts.contains("1 track left") }) == nil { robot.note("doesn’t count what has arrived: \(robot.look()?.focus?.label ?? "nothing")") }
        robot.picture("flow downloading")
        if robot.wait(25, until: { look in look.focus?.label == "All tracks downloaded" && !look.buttons.contains { $0.label.hasSuffix("Preview") } }) == nil { robot.note("never says it’s done: \(robot.look()?.focus?.label ?? "nothing")") }
        robot.picture("flow done")
        await robot.reset()
        robot.finish()
    }

    @MainActor func testSaysWhyAFlowCannotDownload() async throws {
        let robot = RemoteControl("no source")
        await robot.reset()
        _ = try await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/source?is=none")!)
        robot.open(Self.flow)
        if reach("Download 2 tracks", robot) {
            robot.press(.select)
            sleep(1)
            robot.pick("Download")
            if robot.wait(8, until: { $0.texts.contains { $0.contains("Set up a download source") } }) == nil { robot.note("doesn’t say why") }
            robot.press(.select)
            if robot.wait(5, until: { $0.focus?.label == "Download 2 tracks" }) == nil { robot.note("the button isn’t back") }
        }
        await robot.reset()
        robot.finish()
    }

    /// The titles that play, by pressing Next.
    @MainActor private func played(_ robot: RemoteControl, _ count: Int) -> [String] {
        var titles: [String] = []
        for _ in 0..<count {
            guard let now = robot.wait(15, until: { $0.status?.state == "playing" && $0.status?.title != titles.last })?.status else { break }
            titles.append(now.title)
            guard titles.count < count, reach("Next", robot) else { break }
            robot.press(.select)
        }
        return titles
    }

    @MainActor func testSkipsPreviews() async {
        let robot = RemoteControl("skip previews")
        await robot.reset()
        for (skips, expected) in [("NO", [12, 13, 14]), ("YES", [12, 13, 15])] {
            robot.open(Self.flow, ["-skipsPreviews", skips])
            guard reach("Play", robot) else { continue }
            robot.press(.select)
            let numbers = played(robot, 3).compactMap { Int($0.split(separator: " ").last ?? "") }
            if numbers != expected.map({ $0 - 4 }) { robot.note("skipping \(skips): played \(numbers), not \(expected.map { $0 - 4 })") }
        }
        // One that was picked plays anyway, and only whole songs follow.
        robot.open(Self.flow, ["-skipsPreviews", "YES"])
        if let row = robot.wait(8, until: { $0.buttons.contains { $0.label.hasSuffix("Preview") } })?.buttons.first(where: { $0.label.hasSuffix("Preview") }), robot.go(to: row, depth: 1) != nil {
            robot.press(.select)
            let numbers = played(robot, 2).compactMap { Int($0.split(separator: " ").last ?? "") }
            if numbers != [10, 11] { robot.note("picking a preview played \(numbers)") }
        } else { robot.note("couldn’t reach a preview") }
        robot.finish()
    }

    @MainActor func testMarksPreviewsEverywhere() async {
        let robot = RemoteControl("marks")
        await robot.reset()
        robot.open("releases")
        for _ in 0..<4 where (robot.settle(4)?.focus?.frame.height ?? 0) < 230 { robot.press(.down) }
        robot.press(.select)
        if robot.wait(10, until: { look in look.buttons.count { $0.label.hasSuffix("Preview") } >= 4 }) == nil { robot.note("an album outside the library has no marks: \(robot.look()?.buttons.map(\.label) ?? [])") }
        robot.picture("marks album")
        guard reach("Preview", robot) else { return robot.finish() }
        robot.press(.select)
        if robot.wait(12, until: { $0.status?.page == "player" }) == nil { robot.note("Preview doesn’t open the player") }
        if reach("Up next", robot) {
            robot.press(.select)
            if robot.wait(6, until: { look in look.buttons.contains { $0.label.hasSuffix("Preview") } }) == nil { robot.note("Up next has no marks") }
            robot.picture("marks up next")
        }
        robot.finish()
    }

    @MainActor func testLeadsFromALibraryArtistToTheirCatalog() {
        let robot = RemoteControl("catalog")
        // Only an id and a name, as from an album.
        robot.open("artist?id=2&title=Artist")
        guard reach("Catalog, everything by Band 02", robot) || reach("Catalog, everything by Artist", robot) else { return robot.finish() }
        robot.picture("artist catalog button")
        robot.press(.select)
        if robot.wait(8, until: { $0.status?.page == "catalogArtist" }) == nil { robot.note("Catalog didn’t open") }
        robot.check(robot.settle(), "the catalog")
        robot.press(.menu)
        if robot.wait(6, until: { $0.status?.page == "artist" && $0.focus?.label.hasPrefix("Catalog") == true }) == nil { robot.note("Back didn’t return to the button") }
        robot.finish()
    }

    /// Followed a moment ago, so there's nothing here yet.
    @MainActor func testShowsAnArtistWithNothingDownloaded() async throws {
        let robot = RemoteControl("nothing yet")
        await robot.reset()
        func ask(_ path: String, _ method: String = "GET", _ body: String? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: RemoteControl.server + "/api" + path)!)
            request.httpMethod = method
            request.httpBody = body?.data(using: .utf8)
            request.setValue("Bearer demo-session", forHTTPHeaderField: "Authorization")
            return try JSONSerialization.jsonObject(with: await URLSession.shared.data(for: request).0) as? [String: Any] ?? [:]
        }
        let home = try await ask("/discover/home")["discover"] as? [String: Any], artists = home?["recommendations"] as? [[String: Any]]
        guard let id = artists?.first(where: { $0["name"] as? String == "Cold Harbor" })?["id"] as? String else { robot.note("no artist to follow"); return robot.finish() }
        // The music would arrive before a real Apple TV has opened the page.
        _ = try await ask("/playlists/worker/settings", "PUT", #"{"paused": true}"#)
        _ = try await ask("/library/artists/\(id)", "PUT", #"{"artistName": "Cold Harbor", "monitoring": {"monitored": true}}"#)
        let mine = try await ask("/library?kind=artists&page=1&pageSize=100")["artists"] as? [[String: Any]]
        guard let number = mine?.first(where: { $0["name"] as? String == "Cold Harbor" })?["id"] else { robot.note("the artist isn’t in the library"); return robot.finish() }
        robot.open("artist?id=\(number)&title=Cold%20Harbor")
        if robot.wait(10, until: { look in look.texts.contains { $0.hasSuffix("in the catalog") } }) == nil { robot.note("doesn’t say how much more there is: \(robot.look()?.texts.prefix(6) ?? [])") }
        if robot.wait(6, until: { $0.focus?.label.hasPrefix("Catalog") == true }) == nil { robot.note("the selection isn’t on Catalog, but on \(robot.look()?.focus?.label ?? "nothing")") }
        robot.picture("nothing yet")
        await robot.reset()
        robot.finish()
    }
}
