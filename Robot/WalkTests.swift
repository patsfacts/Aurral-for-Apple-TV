import XCTest

/// Presses every button on every page, and Back from wherever that goes.
final class WalkTests: XCTestCase {
    @MainActor private func walk(_ link: String, into: Set<String> = [], skipping: Set<String> = []) async {
        let robot = RemoteControl("walk " + link.prefix { $0 != "?" })
        await robot.reset()
        robot.open(link)
        robot.walk(link, into: into, skipping: skipping)
        robot.finish()
    }

    @MainActor func testDiscover() async { await walk("discover", into: ["browse", "catalogArtist"], skipping: ["Nobody Can Find This One"]) }
    @MainActor func testExplore() async { await walk("explore", into: ["topic"]) }
    @MainActor func testReleases() async { await walk("releases", into: ["catalogAlbum"]) }
    @MainActor func testTrending() async { await walk("trending") }
    @MainActor func testFavorites() async { await walk("favorites") }
    @MainActor func testLibrary() async { await walk("library", into: ["decade", "genre"]) }
    @MainActor func testAlbums() async { await walk("albums") }
    @MainActor func testArtists() async { await walk("artists") }
    @MainActor func testTracks() async { await walk("tracks") }
    @MainActor func testGenres() async { await walk("genres") }
    @MainActor func testFlows() async { await walk("flows") }
    @MainActor func testPlaylists() async { await walk("playlists") }
    @MainActor func testActivity() async { await walk("activity", into: ["downloads"]) }
    @MainActor func testSettings() async { await walk("settings") }
    @MainActor func testAlbum() async { await walk("album?id=1&title=Seamless", into: ["credits", "addToPlaylist"]) }
    @MainActor func testArtist() async { await walk("artist?id=1&title=Artist", into: ["about"]) }
    @MainActor func testPlaylist() async { await walk("playlist?id=mix&title=Road%20trip") }
    @MainActor func testPlayer() async { await walk("play?id=1&title=Seamless") }
    @MainActor func testUpNext() async { await walk("play?id=1&title=Seamless|upnext") }
    @MainActor func testLyrics() async { await walk("play?id=1&title=Seamless|lyrics") }
    @MainActor func testSignalPath() async { await walk("play?id=1&title=Seamless|signalpath") }
    @MainActor func testDevices() async { await walk("devices") }
    @MainActor func testListening() async { await walk("listening") }
    @MainActor func testEqualizer() async { await walk("equalizer") }
    @MainActor func testReview() async { await walk("review") }
    @MainActor func testGuess() async { await walk("guess") }
}
