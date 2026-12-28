import XCTest

/// Presses buttons at random in the app that's already running, for `Tools/soak.py`.
final class SoakTests: XCTestCase {
    @MainActor func testPressesAtRandom() {
        let environment = ProcessInfo.processInfo.environment
        guard let bundle = environment["BUNDLE"] else { return }
        let app = XCUIApplication(bundleIdentifier: bundle), end = Date.now + (Double(environment["SECONDS"] ?? "") ?? 60)
        var dice = Dice(state: UInt64(environment["SEED"] ?? "") ?? 1), presses = 0
        app.activate()
        while Date.now < end {
            let button: XCUIRemote.Button = switch Int.random(in: 0..<100, using: &dice) {
            case ..<24: .down
            case ..<44: .right
            case ..<58: .up
            case ..<70: .left
            case ..<88: .select
            default: .menu
            }
            // Now and then a long press, for the menus.
            XCUIRemote.shared.press(button, forDuration: button == .select && Int.random(in: 0..<8, using: &dice) == 0 ? 1.1 : 0.05)
            presses += 1
            usleep(UInt32.random(in: 150_000...900_000, using: &dice))
            // Back can leave the app, where music carries on. Then come back.
            if app.state != .runningForeground { app.activate() }
        }
        print("SOAK pressed \(presses)")
    }
}

/// The same presses for the same number, so a night can be repeated.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
