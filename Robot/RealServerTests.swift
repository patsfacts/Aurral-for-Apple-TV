import XCTest

/// Opens the main pages and plays music with a real Aurral server, for
/// `Tools/real_servers.py`. Presses nothing that adds or changes music.
final class RealServerTests: XCTestCase {
    @MainActor func testWorksWithARealServer() {
        guard RemoteControl.environment["TOKEN"] != nil else { return }
        let robot = RemoteControl("real"), albums = (RemoteControl.environment["ALBUMS"] ?? "").split(separator: ",")
        for link in ["library", "albums", "artists", "tracks", "genres", "favorites", "playlists", "flows", "activity", "listening", "discover", "explore", "releases", "trending", "search", "settings", "devices"] {
            robot.open(link)
            if robot.isAlive(after: "opening \(link)") { robot.check(robot.settle(), "opening \(link)") }
            robot.picture(link)
        }
        // One of each kind of file.
        for album in albums {
            robot.open("play?id=\(album)&title=Album")
            if robot.isAlive(after: "playing album \(album)"), robot.wait(15, until: { $0.status?.state == "playing" && ($0.status?.position ?? 0) >= 2 }) == nil {
                robot.note("nothing plays: album \(album). \(robot.look()?.status.map { "\($0)" } ?? "")")
            }
        }
        robot.picture("player")
        let first = robot.look()?.status?.title
        if let now = robot.settle(), let next = now.buttons.first(where: { $0.label == "Next" }), robot.go(to: next, depth: now.status?.depth ?? 0) != nil {
            robot.press(.select)
            if robot.wait(10, until: { $0.status?.title != first && $0.status?.state == "playing" }) == nil { robot.note("Next didn’t play the next song") }
        } else { robot.note("couldn’t reach Next") }
        robot.finish()
    }
}
