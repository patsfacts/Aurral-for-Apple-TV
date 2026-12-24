import CoreAudioTypes
import Foundation

/// One entry in the queue. Knows how to be fetched, but nothing about Aurral.
public struct PlaybackItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// The same file always has the same key, so it's downloaded once.
    public let mediaKey: String
    public let title: String
    public let artist: String
    public let album: String
    public let albumID: String
    public let artworkPath: String?
    public let duration: Double?
    /// What the library says the file's rate is. The file itself has the last word.
    public let sampleRate: Double?
    public let fileExtension: String
    /// The whole file, for the custom engine.
    public let fileRequest: URLRequest
    /// A URL AVPlayer can stream from.
    public let streamURL: URL
    /// Tried when the first one can't be fetched, such as a short clip.
    public let fallback: Fallback?
    /// Not the listener's own copy.
    public let isPreview: Bool
    /// Added to keep the music going, rather than chosen.
    public let isAutoplay: Bool

    public struct Fallback: Hashable, Sendable {
        public let request: URLRequest
        public let url: URL
        public init(request: URLRequest, url: URL) {
            self.request = request
            self.url = url
        }
    }

    public init(id: UUID = UUID(), mediaKey: String, title: String, artist: String, album: String, albumID: String,
                artworkPath: String?, duration: Double?, sampleRate: Double?, fileExtension: String,
                fileRequest: URLRequest, streamURL: URL, fallback: Fallback? = nil, isPreview: Bool = false, isAutoplay: Bool = false) {
        self.id = id
        self.mediaKey = mediaKey
        self.title = title
        self.artist = artist
        self.album = album
        self.albumID = albumID
        self.artworkPath = artworkPath
        self.duration = duration
        self.sampleRate = sampleRate
        self.fileExtension = fileExtension
        self.fileRequest = fileRequest
        self.streamURL = streamURL
        self.fallback = fallback
        self.isPreview = isPreview
        self.isAutoplay = isAutoplay
    }
}

/// What the audio file really contains, read from the file rather than the library.
public struct SourceInfo: Equatable, Sendable {
    public let codec: String
    public let sampleRate: Double
    /// Nil for lossy formats, which have none.
    public let bitDepth: Int?
    public let channels: Int
    /// How long the file really is.
    public let seconds: Double?

    public init(codec: String, sampleRate: Double, bitDepth: Int?, channels: Int, seconds: Double? = nil) {
        self.codec = codec
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.seconds = seconds
    }

    init(_ description: AudioStreamBasicDescription, bitDepth: Int?, seconds: Double? = nil) {
        self.init(codec: Self.name(description.mFormatID), sampleRate: description.mSampleRate,
                  bitDepth: bitDepth, channels: Int(description.mChannelsPerFrame), seconds: seconds)
    }

    /// The source depth of a lossless format. Compressed ones keep it in the
    /// format flags, as 1 to 4 for 16, 20, 24 and 32 bits.
    static func bitDepth(_ description: AudioStreamBasicDescription) -> Int? {
        switch description.mFormatID {
        case kAudioFormatLinearPCM: Int(description.mBitsPerChannel)
        case kAudioFormatFLAC, kAudioFormatAppleLossless:
            [1: 16, 2: 20, 3: 24, 4: 32][description.mFormatFlags]
        default: nil
        }
    }

    private static func name(_ format: AudioFormatID) -> String {
        switch format {
        case kAudioFormatFLAC: "FLAC"
        case kAudioFormatAppleLossless: "ALAC"
        case kAudioFormatLinearPCM: "PCM"
        case kAudioFormatMPEGLayer3: "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: "AAC"
        case kAudioFormatOpus: "Opus"
        default: "Audio"
        }
    }
}
