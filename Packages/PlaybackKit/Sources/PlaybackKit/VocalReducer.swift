import Accelerate
import AVFAudio

/// Takes out what's the same in both speakers, which in most mixes is the lead
/// singer. The low end is left alone, since the bass and drums are there too.
///
/// Works on short overlapping slices, frequency by frequency, so what's off to
/// the sides stays. The output lines up with the input exactly.
final class VocalReducer {
    private static let size = 4096, hop = 1024, half = 2048

    private let setup = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window: [Float]
    /// Which frequencies are treated, fading in and out at the ends.
    private let share: [Float]
    private let format: AVAudioFormat

    private var input: [[Float]] = [[], []]
    private var overlap: [[Float]] = [[Float](repeating: 0, count: size), [Float](repeating: 0, count: size)]
    private var output: [[Float]] = [[], []]
    /// Frames that come out before the first real one.
    private var toDrop = size - hop
    private var received = 0
    private var delivered = 0

    init(format: AVAudioFormat) {
        self.format = format
        window = (0..<Self.size).map { Float(sin(Double.pi * (Double($0) + 0.5) / Double(Self.size))) }
        let bin = format.sampleRate / Double(Self.size)
        share = (0..<Self.half).map { index in
            let hertz = Double(index) * bin
            return Float(min(1, max(0, (hertz - 110) / 90)) * min(1, max(0, (13000 - hertz) / 3000)))
        }
        // Silence first, so the very start is covered by as many slices as the rest.
        input = [[Float](repeating: 0, count: Self.size - Self.hop), [Float](repeating: 0, count: Self.size - Self.hop)]
    }

    /// Returns what's ready, which can be nothing at first.
    func process(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let channels = buffer.floatChannelData else { return buffer }
        for side in 0..<2 { input[side] += UnsafeBufferPointer(start: channels[side], count: Int(buffer.frameLength)) }
        received += Int(buffer.frameLength)
        work()
        return take(output[0].count)
    }

    /// The end of the sound, once there's no more to come.
    func finish() -> AVAudioPCMBuffer? {
        for side in 0..<2 { input[side] += [Float](repeating: 0, count: Self.size) }
        work()
        return take(received - delivered)
    }

    private func take(_ count: Int) -> AVAudioPCMBuffer? {
        let count = min(count, output[0].count, received - delivered)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        for side in 0..<2 {
            output[side].withUnsafeBufferPointer { buffer.floatChannelData![side].update(from: $0.baseAddress!, count: count) }
            output[side].removeFirst(count)
        }
        delivered += count
        return buffer
    }

    private func work() {
        var start = 0
        while input[0].count - start >= Self.size {
            let slices = treat((0..<2).map { side in vDSP.multiply(input[side][start..<start + Self.size], window) })
            for side in 0..<2 {
                // Four slices cover every sample, and the squared windows add up to two.
                overlap[side] = vDSP.add(overlap[side], vDSP.multiply(0.5, vDSP.multiply(slices[side], window)))
                let ready = overlap[side].prefix(Self.hop)
                output[side] += toDrop > 0 ? [] : Array(ready)
                overlap[side].removeFirst(Self.hop)
                overlap[side] += [Float](repeating: 0, count: Self.hop)
            }
            if toDrop > 0 { toDrop -= Self.hop }
            start += Self.hop
        }
        for side in 0..<2 { input[side].removeFirst(start) }
    }

    private func treat(_ slices: [[Float]]) -> [[Float]] {
        var (leftReal, leftImaginary) = transform(slices[0]), (rightReal, rightImaginary) = transform(slices[1])
        var same: Float = 0, different: Float = 0
        var centers = [(Float, Float)](repeating: (0, 0), count: Self.half)
        for bin in 1..<Self.half {
            let sumReal = leftReal[bin] + rightReal[bin], sumImaginary = leftImaginary[bin] + rightImaginary[bin]
            let gapReal = leftReal[bin] - rightReal[bin], gapImaginary = leftImaginary[bin] - rightImaginary[bin]
            let sum = sumReal * sumReal + sumImaginary * sumImaginary, gap = gapReal * gapReal + gapImaginary * gapImaginary
            same += sum
            different += gap
            // The most that both sides can share without either turning over.
            let amount = sum > 1e-12 ? max(0, 0.5 - 0.5 * (gap / sum).squareRoot()) * share[bin] : 0
            centers[bin] = (sumReal * amount, sumImaginary * amount)
        }
        // A mono recording is all center, and silence is no karaoke.
        if different > same * 1e-4 {
            for bin in 1..<Self.half {
                leftReal[bin] -= centers[bin].0
                rightReal[bin] -= centers[bin].0
                leftImaginary[bin] -= centers[bin].1
                rightImaginary[bin] -= centers[bin].1
            }
        }
        return [restore(leftReal, leftImaginary), restore(rightReal, rightImaginary)]
    }

    private func transform(_ samples: [Float]) -> ([Float], [Float]) {
        var real = [Float](repeating: 0, count: Self.half), imaginary = real
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                samples.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(Self.half)) }
                setup.forward(input: split, output: &split)
            }
        }
        return (real, imaginary)
    }

    private func restore(_ real: [Float], _ imaginary: [Float]) -> [Float] {
        var real = real, imaginary = imaginary, samples = [Float](repeating: 0, count: Self.size)
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                setup.inverse(input: split, output: &split)
                samples.withUnsafeMutableBytes { vDSP_ztoc(&split, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(Self.half)) }
            }
        }
        // The two transforms together scale by twice the length.
        return vDSP.multiply(1 / Float(Self.size * 2), samples)
    }
}
