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
            RemoteControl.wake()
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
            robot.picture("sign in \(how.prefix(12))")
        }
        try await pretend("")
        robot.finish()
    }

    /// The end of the name shows whose server it is, so all of it has to be readable.
    @MainActor func testSaysWhenAnAddressLeadsElsewhere() async throws {
        struct Door: Decodable { let port: Int }
        let robot = RemoteControl("leads elsewhere"), app = robot.app
        for (picture, name) in [("short", "localhost"), ("long", "a-really-long-name-for-a-music-server-in-the-basement.somewhere-down-the-road.xn--bcher-kva-and-then-some-more.localhost")] {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "\(RemoteControl.server)/api/mock/door?token=demo-session&mode=moved&to=\(name)")!)
            let door = try JSONDecoder().decode(Door.self, from: data)
            app.launchArguments = ["-lastServer", "http://\(URL(string: RemoteControl.server)!.host()!):\(door.port)", "-lastUsername", "demo"]
            RemoteControl.wake()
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
            if robot.wait(10, until: { $0.texts.contains { $0.contains("This address leads to") && $0.contains("\(name):") && $0.contains("your password wasn’t sent") } }) == nil { robot.note("doesn’t say it leads to \(name). It says \(robot.look()?.texts.suffix(4) ?? [])") }
            sleep(2)
            robot.picture("leads elsewhere \(picture)")
        }
        robot.finish()
    }
}
