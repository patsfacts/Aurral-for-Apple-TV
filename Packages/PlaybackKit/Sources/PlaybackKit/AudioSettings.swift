import Foundation

/// Everything that changes the sound. All of it is off to begin with, so the
/// file plays as it is. Only the custom engine applies these.
public struct AudioSettings: Codable, Equatable, Sendable {
    /// Turns loud tracks down to match quieter ones, as Aurral's other players
    /// do. Never turns anything up, so nothing can distort.
    public var levelsVolume = false
    /// How long tracks overlap, in seconds. Neighbors on an album never do.
    public var crossfade = 0.0
    public var isEqualizerOn = false
    public var equalizer = Equalizer.flat
    /// Takes the lead singer down, for singing along. Off again each time the
    /// app opens.
    public var softensVocals = false

    private enum CodingKeys: CodingKey { case levelsVolume, crossfade, isEqualizerOn, equalizer }

    public init() {}

    public var changesSound: Bool { levelsVolume || crossfade > 0 || equalizerIsActive || softensVocals }
    public var equalizerIsActive: Bool { isEqualizerOn && equalizer != .flat }

    static let targetLoudness = -14.0

    /// What to multiply samples by.
    func gain(forLoudness loudness: Double?) -> Float {
        guard levelsVolume, let loudness, loudness.isFinite else { return 1 }
        return Float(min(1, pow(10, (Self.targetLoudness - loudness) / 20)))
    }
}

/// Ten bands, an octave apart, each from -12 to 12 dB.
public struct Equalizer: Codable, Hashable, Sendable {
    public static let frequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let range = -12.0...12.0
    public private(set) var gains: [Double]

    public init(_ gains: [Double]) {
        self.gains = Self.frequencies.indices.map { gains.indices.contains($0) ? min(max(gains[$0], Self.range.lowerBound), Self.range.upperBound) : 0 }
    }

    public subscript(band: Int) -> Double {
        get { gains[band] }
        set { gains[band] = min(max(newValue, Self.range.lowerBound), Self.range.upperBound) }
    }

    /// Lowers everything by the biggest boost, so boosting can't distort.
    var headroom: Double { -max(0, gains.max() ?? 0) }

    public static let flat = Equalizer([])

    public struct Preset: Identifiable, Sendable {
        public var id: String { name }
        public let name: String
        public let equalizer: Equalizer
    }

    public static let presets: [Preset] = [
        Preset(name: "Flat", equalizer: .flat),
        Preset(name: "Bass boost", equalizer: Equalizer([6, 5, 4, 2, 0, 0, 0, 0, 0, 0])),
        Preset(name: "Less bass", equalizer: Equalizer([-8, -6, -4, -2, 0, 0, 0, 0, 0, 0])),
        Preset(name: "Treble boost", equalizer: Equalizer([0, 0, 0, 0, 0, 0, 1, 3, 4, 5])),
        Preset(name: "Vocals", equalizer: Equalizer([-3, -2, -1, 1, 3, 4, 3, 2, 0, -1])),
        Preset(name: "Quiet listening", equalizer: Equalizer([5, 4, 2, 0, -1, 0, 1, 2, 3, 4])),
        Preset(name: "Late night", equalizer: Equalizer([-9, -7, -4, -1, 0, 1, 1, 0, -1, -2])),
    ]

    /// Nil when it's been adjusted by hand.
    public var presetName: String? { Self.presets.first { $0.equalizer == self }?.name }
}
