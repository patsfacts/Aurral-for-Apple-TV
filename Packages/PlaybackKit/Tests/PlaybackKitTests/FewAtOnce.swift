import Testing

/// Lets only some of the tests play at the same time.
///
/// They play in real time, and with dozens of players at once they hold each
/// other up: Apple's all wait for one cache, and opening a file can take
/// seconds. Then things happen too late, with nothing wrong in the player.
///
/// Waiting for a turn counts toward a suite’s time limit, so that has to be well
/// over what all of them take together, now about two and a half minutes.
struct FewAtOnce: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        // Suites come by here too, and mustn't take a place from their own tests.
        guard testCase != nil else { return try await function() }
        await Places.shared.take()
        do {
            try await function()
            await Places.shared.give()
        } catch {
            await Places.shared.give()
            throw error
        }
    }
}

extension Trait where Self == FewAtOnce {
    static var fewAtOnce: Self { Self() }
}

private actor Places {
    static let shared = Places()
    private var free = 10
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take() async {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
    }

    func give() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}
