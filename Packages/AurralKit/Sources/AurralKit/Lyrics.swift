import Foundation

/// A song's words, tidied for display.
public struct Lyrics: Equatable, Sendable {
    public struct Line: Identifiable, Equatable, Sendable {
        public let id: Int
        /// Seconds into the song. Zero throughout when the lyrics aren't timed.
        public let start: Double
        /// Empty for a break between verses.
        public let text: String
        /// Other lines sung at the same moment, usually a translation.
        public let extras: [String]
        /// For a timed break, when the singing starts again.
        public let end: Double?

        /// A stretch of music long enough to be worth showing.
        public var isBreak: Bool { end != nil }
    }

    /// Shorter silences leave the last line up instead.
    static let shortestBreak = 4.0

    public let isTimed: Bool
    public let lines: [Line]

    /// The line being sung, or nil before the first one.
    public func index(at seconds: Double) -> Int? {
        guard isTimed else { return nil }
        return lines.lastIndex { $0.start <= seconds }
    }
}

struct LyricsWire: Decodable {
    struct Content: Decodable {
        let synced: Bool
        let lines: [Line]
    }
    struct Line: Decodable {
        /// Milliseconds.
        let start: Double?
        let value: String
    }
    let lyrics: Content?
}

extension Lyrics {
    /// Nil when there are no words at all.
    init?(_ wire: LyricsWire.Content) {
        let lines = wire.lines.map { (start: $0.start, text: $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard lines.contains(where: { !$0.text.isEmpty }) else { return nil }
        isTimed = wire.synced && lines.allSatisfy { $0.start != nil }
        self.lines = isTimed ? Self.timed(lines.map { ($0.start! / 1000, $0.text) }) : Self.plain(lines.map(\.text))
    }

    private static func timed(_ source: [(start: Double, text: String)]) -> [Line] {
        // Lines that share a time belong together.
        var groups: [(start: Double, texts: [String])] = []
        for line in source.sorted(by: { $0.start < $1.start }) {
            if groups.last?.start != line.start { groups.append((line.start, [])) }
            if !line.text.isEmpty { groups[groups.count - 1].texts.append(line.text) }
        }
        var result: [Line] = []
        func addBreak(from start: Double, to end: Double) {
            guard end - start >= shortestBreak, result.last?.isBreak != true else { return }
            result.append(Line(id: result.count, start: start, text: "", extras: [], end: end))
        }
        if let first = groups.first(where: { !$0.texts.isEmpty }) { addBreak(from: 0, to: first.start) }
        for (index, group) in groups.enumerated() {
            if let text = group.texts.first {
                result.append(Line(id: result.count, start: group.start, text: text, extras: Array(group.texts.dropFirst()), end: nil))
            } else if !result.isEmpty, let next = groups[index...].first(where: { !$0.texts.isEmpty }) {
                addBreak(from: group.start, to: next.start)
            }
        }
        return result
    }

    /// Keeps one empty line between verses.
    private static func plain(_ source: [String]) -> [Line] {
        var texts: [String] = []
        for text in source where !(text.isEmpty && (texts.last ?? "").isEmpty) { texts.append(text) }
        if texts.last?.isEmpty == true { texts.removeLast() }
        return texts.enumerated().map { Line(id: $0.offset, start: 0, text: $0.element, extras: [], end: nil) }
    }
}
