import Foundation

/// What tvOS says about where the sound is going. Anything it doesn't say is
/// left out of the words, never guessed at.
public struct OutputRoute: Equatable, Sendable {
    public struct Port: Equatable, Sendable {
        public var name: String
        /// Such as "HDMI". Nil for kinds without a name people would know.
        public var connection: String?

        public init(name: String, connection: String?) {
            self.name = name
            self.connection = connection
        }
    }

    /// In hertz, or 0 when it isn't known.
    public var rate: Double
    public var channels: Int
    public var ports: [Port]

    public init(rate: Double = 0, channels: Int = 0, ports: [Port] = []) {
        self.rate = rate
        self.channels = channels
        self.ports = ports
    }

    /// "Living Room", "Kitchen and Living Room" or "3 speakers".
    public var name: String? {
        let names = ports.map(\.name).filter { !$0.isEmpty }
        if ports.count > 2 { return "\(ports.count) speakers" }
        return names.isEmpty ? nil : names.joined(separator: " and ")
    }

    /// Only when everything is connected the same way.
    private var connection: String? {
        guard let first = ports.first?.connection, ports.allSatisfy({ $0.connection == first }) else { return nil }
        return first
    }

    /// For Signal path. Nil when nothing is known.
    public func text(rates: RateMatch, matchesRate: Bool) -> (title: String, details: [String])? {
        let over = connection.map { "Over \($0)" }
        // A name such as "HDMI Output" has already said it.
        let saysItself = connection.map { name?.localizedCaseInsensitiveContains($0) == true } ?? true
        guard rate > 0 else {
            if let name { return (name, saysItself ? [] : [over].compactMap(\.self)) }
            return over.map { ($0, []) }
        }
        let size: String? = switch channels {
        case ...0: nil
        case 1: "mono"
        case 2: "stereo"
        default: "\(channels) channels"
        }
        let comparison: String? = switch rates {
        case .unknown: nil
        // Holds the line's place, so nothing below it jumps.
        case .settling: " "
        case .same: "Same rate as the source."
        case .converted(let source): "Converted from \(source.kilohertz)." + (matchesRate ? "" : " Match rate is off.")
        }
        let place = name.map { saysItself ? $0 : "\($0), over \(connection!)" } ?? over
        return ([rate.kilohertz, size].compactMap(\.self).joined(separator: ", "), [comparison, place].compactMap(\.self))
    }
}

/// How the output's rate compares with the song's.
public enum RateMatch: Equatable, Sendable {
    case unknown, same
    /// They differ, but may only be changing over.
    case settling
    case converted(from: Double)
}

/// The two rates are read apart, so between songs they can differ for a moment
/// without anything being converted. A difference has to last to count.
struct RateWatch {
    static let patience: TimeInterval = 1
    private var differsSince: Date?

    mutating func check(source: Double?, output: Double, at now: Date) -> RateMatch {
        guard let source, source > 0, output > 0, source != output else {
            differsSince = nil
            return (source ?? 0) > 0 && output > 0 ? .same : .unknown
        }
        let since = differsSince ?? now
        differsSince = since
        return now.timeIntervalSince(since) >= Self.patience ? .converted(from: source) : .settling
    }
}

extension Double {
    /// Hertz as 44.1 kHz.
    public var kilohertz: String { "\((self / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz" }
}
