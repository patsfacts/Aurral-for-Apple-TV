import XCTest

/// Getting in, and what's said when that doesn't work. Never goes all the way,
/// or the simulator would stay signed in.
final class SignInTests: XCTestCase {
    @MainActor func testExplainsAWrongPassword() async throws {
        let robot = RemoteControl("sign in"), app = robot.app
        func pretend(_ how: String) async throws { _ = try await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/sign-in?\(how)")!) }
        for (how, expected) in [("", "That username or password isn’t right."), ("googleLoginEnabled=1", "set a password in Aurral"), ("oidcEnabled=1&oidcOnly=1", "only allows single sign-on")] {
            try await pretend(how)
            app.launchArguments = ["-lastServer", RemoteControl.server, "-lastUsername", "demo"]
            app.launch()
            let password = app.secureTextFields.firstMatch
            guard password.waitForExistence(timeout: 10) else { robot.note("no password field"); break }
            for _ in 0..<5 where !password.hasFocus { robot.press(.down) }
            robot.press(.select)
            sleep(2)
            app.typeText("nope")
            let done = app.descendants(matching: .any)["done"].firstMatch
            for _ in 0..<5 where !done.hasFocus { robot.press(.down) }
            robot.press(.select)
            if robot.wait(10, until: { $0.texts.contains { $0.contains(expected) } }) == nil { robot.note("doesn’t say “\(expected)”") }
            if let folder = RemoteControl.environment["OUT"] {
                try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "seen \(how.prefix(12)).png"))
            }
        }
        try await pretend("")
        robot.finish()
    }
}
