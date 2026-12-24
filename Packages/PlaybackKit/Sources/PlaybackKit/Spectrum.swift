import Accelerate

/// How loud each part of the sound is, from low to high, for drawing. It reads
/// a copy of the samples, so what's heard is untouched.
final class Spectrum {
    static let bandCount = 48
    private static let size = 4096

    private let setup = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    private var real = [Float](repeating: 0, count: size / 2)
    private var imaginary = [Float](repeating: 0, count: size / 2)

    static var sampleCount: Int { size }

    /// Each from 0 to 1. `samples` must hold `sampleCount`.
    func levels(_ samples: [Float], sampleRate: Double) -> [Float] {
        guard samples.count == Self.size else { return [] }
        let windowed = vDSP.multiply(samples, window)
        var powers = [Float](repeating: 0, count: Self.size / 2)
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                windowed.withUnsafeBytes { vDSP.convert(interleavedComplexVector: Array($0.bindMemory(to: DSPComplex.self)), toSplitComplexVector: &split) }
                setup.forward(input: split, output: &split)
                split.imagp[0] = 0
                vDSP.squareMagnitudes(split, result: &powers)
            }
        }
        // Even steps in pitch, from 40 Hz to 14 kHz.
        let bin = sampleRate / Double(Self.size), ratio = pow(14000.0 / 40, 1 / Double(Self.bandCount))
        return (0..<Self.bandCount).map { band in
            let low = 40 * pow(ratio, Double(band))
            let first = min(max(1, Int(low / bin)), powers.count - 1), last = min(max(first, Int(low * ratio / bin)), powers.count - 1)
            let power = powers[first...last].max() ?? 0
            // A full-scale tone comes out at 0 dB. Music falls away as it rises, so that's evened out.
            let decibels = 10 * log10(Double(power) / pow(Double(Self.size) / 2, 2) + 1e-12) + Double(band) * 0.45
            return Float(min(max(0, (decibels + 58) / 58), 1))
        }
    }
}

/// The last few seconds sent to the output, kept so they can be looked up by
/// when they're heard.
struct SampleHistory {
    private var samples: [Float]
    /// The frame after the newest.
    private var end = 0

    init(seconds: Double, sampleRate: Double) { samples = Array(repeating: 0, count: Int(seconds * sampleRate)) }

    mutating func append(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, count: Int) {
        for frame in 0..<count { samples[(end + frame) % samples.count] = (left[frame] + right[frame]) / 2 }
        end += count
    }

    /// The samples up to `frame`, or nil when they've gone or aren't known yet.
    func read(before frame: Int, count: Int) -> [Float]? {
        guard frame >= count, frame <= end, frame - count >= end - samples.count else { return nil }
        return (frame - count..<frame).map { samples[$0 % samples.count] }
    }
}
