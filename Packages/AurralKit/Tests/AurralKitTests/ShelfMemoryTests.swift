import CoreGraphics
import Foundation
import ImageIO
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
        #expect(memory.coverURL("/api/covers/1", for: "sam")?.absoluteString == "data:image/jpeg;base64," + Data("/api/covers/1".utf8).base64EncodedString())
        #expect(memory.coverURL("/api/covers/2", for: "sam") == nil)
        // One that couldn't be fetched is tried again, and one that's no longer shown goes.
        await memory.remember(row("2", "3"), for: "sam") { Data($0.utf8) }
        #expect(memory.cover("/api/covers/1", for: "sam") == nil && memory.cover("/api/covers/2", for: "sam") != nil && memory.cover("/api/covers/3", for: "sam") != nil)
    }

    /// Noise, so that it's as big as covers get.
    @Test func makesBigCoversSmall() throws {
        let side = 1500
        var pixels = (0..<side * side * 4).map { _ in UInt8.random(in: 0...255) }
        let context = try #require(CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let big = NSMutableData(), target = try #require(CGImageDestinationCreateWithData(big, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(target) && big.length > 5_000_000)
        let small = ShelfMemory.small(big as Data), source = try #require(CGImageSourceCreateWithData(small as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // Nothing real is as detailed as noise.
        #expect(small.count < 200_000 && image.width == 480 && image.height == 480 && ShelfMemory.type(of: small) == "image/jpeg")
        #expect(ShelfMemory.type(of: big as Data) == "image/png" && ShelfMemory.type(of: Data("tiny".utf8)) == "image/jpeg")
        // What can't be read, or is small already, stays as it is.
        let other = Data(repeating: 7, count: 200_000)
        #expect(ShelfMemory.small(other) == other && ShelfMemory.small(Data("tiny".utf8)) == Data("tiny".utf8))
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

    @Test func showsLastTimeWhenTheServerIsOffOrSlow() async {
        func newest(_ seconds: Double, _ answer: [ShelfMemory.Row]?, late: @escaping @Sendable ([ShelfMemory.Row]) -> Void = { _ in Issue.record("nothing new") }) async -> ShelfMemory.Newest? {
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
        await slow?.rest?.value
        #expect(news.withLock { $0 } == row("3"))
    }
}
