/// Decides when a song has been heard for long enough to count as played: half
/// of it, or four minutes. Aurral's other players use the same rule.
struct PlayCounter {
    private(set) var heard = 0.0
    private var last: Double?
    private var hasCounted = false

    /// Takes the position a few times a second. True once, when it counts.
    mutating func hear(position: Double, duration: Double) -> Bool {
        let step = last.map { position - $0 } ?? 0
        last = position
        // A bigger step is a seek, which isn't listening.
        guard step > 0, step < 2 else { return false }
        heard += step
        guard !hasCounted, duration > 30, heard >= min(duration / 2, 240) else { return false }
        hasCounted = true
        return true
    }
}
