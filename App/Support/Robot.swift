#if DEBUG
import AurralKit
import PlaybackKit
import SwiftUI

/// For the tests in `Robot/`, which work the app with the remote. Only in a
/// simulator made for it, and only with the mock server on this Mac, so it can
/// never press buttons on somebody's own library.
enum Robot {
    static let session: Session? = {
        guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.contains("Aurral Robot") == true,
              let text = UserDefaults.standard.string(forKey: "robotServer"), let server = ServerAddress(text),
              server.url.host() == "127.0.0.1",
              let user = try? JSONDecoder().decode(User.self, from: Data(#"{"id":1,"username":"demo"}"#.utf8)) else { return nil }
        // Each run starts with the settings of a new install.
        Bundle.main.bundleIdentifier.map(UserDefaults.standard.removePersistentDomain)
        return Session(server: server, token: "demo-session", user: user)
    }()
}

/// Says where the app is and what's playing, for the robot to read.
struct RobotStatus: View {
    let place: String
    let path: [Page]
    let isMenuOpen: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        if Robot.session != nil {
            let player = model.player
            let page = path.last.map { String(String(describing: $0).prefix { $0 != "(" }) } ?? "main"
            Text(verbatim: "robot")
                .font(.system(size: 8)).opacity(0.02)
                .accessibilityElement()
                .accessibilityIdentifier("robot")
                .accessibilityLabel([String(path.count), page, place, isMenuOpen ? "menu" : "", "\(player.state)", player.current?.title ?? "", String(Int(player.position)), player.errorMessage ?? ""].joined(separator: "|"))
                .allowsHitTesting(false)
        }
    }
}
#endif
