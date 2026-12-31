import Foundation
import Synchronization
import Testing
@testable import AurralKit

@Suite struct ShelfMemoryTests {
    private let memory = ShelfMemory(root: .temporaryDirectory.appending(path: UUID().uuidString))
    private func row(_ ids: String...) -> [ShelfMemory.Row] {
        [.init(title: "Jump back in", albums: ids.map { Album(id: $0, title: "Album \($0)", artist: "Artist", releaseDate: "2001", coverPath: "/api/covers/\($0)") })]
    }

    @Test func remembersAlbumsAndCovers() async throws {
        #expect(memory.rows(for: "sam") == nil)
        await memory.remember(row("1", "2"), for: "sam") { $0.hasSuffix("2") ? nil : Data($0.utf8) }
        #expect(memory.rows(for: "sam") == row("1", "2"))
        let cover = try #require(memory.cover("/api/covers/1", for: "sam"))
        #expect(try Data(contentsOf: cover) == Data("/api/covers/1".utf8))
        // One that couldn't be fetched is tried again, and one that's no longer shown goes.
        await memory.remember(row("2", "3"), for: "sam") { Data($0.utf8) }
        #expect(memory.cover("/api/covers/1", for: "sam") == nil && memory.cover("/api/covers/2", for: "sam") != nil && memory.cover("/api/covers/3", for: "sam") != nil)
    }

    @Test func keepsPeopleApart() async {
        await memory.remember(row("1"), for: "sam") { Data($0.utf8) }
        await memory.remember(row("2"), for: "alex") { Data($0.utf8) }
        #expect(memory.rows(for: "sam") == row("1") && memory.cover("/api/covers/2", for: "sam") == nil)
        memory.forget(allBut: ["alex"])
        #expect(memory.rows(for: "sam") == nil && memory.cover("/api/covers/1", for: "sam") == nil && memory.rows(for: "alex") == row("2"))
        memory.forget(allBut: [])
        #expect(memory.rows(for: "alex") == nil)
    }

    @Test func showsLastTimeWhenTheServerIsOffOrSlow() async throws {
        func newest(_ seconds: Double, _ answer: [ShelfMemory.Row]?, late: @escaping @Sendable ([ShelfMemory.Row]) -> Void = { _ in Issue.record("nothing new") }) async -> (rows: [ShelfMemory.Row], isFresh: Bool)? {
            await memory.newest(for: "sam", patience: .seconds(0.2)) {
                try? await Task.sleep(for: .seconds(seconds))
                return answer
            } late: { late($0) }
        }
        // With nothing to show instead, it waits, and can only come back empty.
        #expect(await newest(0, nil) == nil)
        #expect(await newest(0.4, row("1"))?.isFresh == true)
        await memory.remember(row("1"), for: "sam") { _ in nil }

        let quick = await newest(0, row("2"))
        #expect(quick?.rows == row("2") && quick?.isFresh == true)
        let off = await newest(0, nil)
        #expect(off?.rows == row("1") && off?.isFresh == false)
        // The same albums again aren't worth showing twice.
        let same = await newest(0.4, row("1"))
        #expect(same?.isFresh == false)
        let news = Mutex<[ShelfMemory.Row]>([])
        let slow = await newest(0.4, row("3")) { rows in news.withLock { $0 = rows } }
        #expect(slow?.rows == row("1") && slow?.isFresh == false)
        try await Task.sleep(for: .seconds(0.6))
        #expect(news.withLock { $0 } == row("3"))
    }
}
