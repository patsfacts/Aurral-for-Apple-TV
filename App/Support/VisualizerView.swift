import MetalKit
import SwiftUI

/// Draws the moving picture behind the visualizer, on the graphics chip. The
/// shader is compiled when it's first shown, so building needs no extra tools.
struct VisualizerView: UIViewRepresentable {
    /// Saved by number, so new ones go last.
    enum Scene: Int {
        case halo, aurora, skyline, words, wall, drift

        /// As left and right go through them.
        static let order: [Scene] = [.drift, .halo, .aurora, .skyline, .words, .wall]

        var name: String {
            switch self {
            case .halo: "Ring"
            case .aurora: "Colors"
            case .skyline: "Skyline"
            case .words: "Lyrics"
            case .wall: "Album wall"
            case .drift: "Drift"
            }
        }
    }

    let scene: Scene
    let colors: [SIMD3<Float>]
    /// Where the ring sits, as a share of the screen.
    var center = SIMD2<Float>(0.5, 0.5)
    let isPlaying: Bool
    let isCalm: Bool
    let levels: () -> [Float]?

    func makeCoordinator() -> Renderer { Renderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        // Soft shapes don't need every pixel of a 4K screen.
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 1920, height: 1080)
        view.preferredFramesPerSecond = 60
        view.framebufferOnly = true
        view.isUserInteractionEnabled = false
        view.delegate = context.coordinator
        context.coordinator.prepare(view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) { context.coordinator.settings = self }

    static func dismantleUIView(_ view: MTKView, coordinator: Renderer) {
        view.isPaused = true
        view.delegate = nil
    }

    final class Renderer: NSObject, MTKViewDelegate {
        private struct Uniforms {
            var colorA = SIMD4<Float>(), colorB = SIMD4<Float>(), colorC = SIMD4<Float>()
            var size = SIMD2<Float>(), center = SIMD2<Float>()
            var time: Float = 0, energy: Float = 0, bass: Float = 0, scene: Float = 0, previous: Float = 0, mix: Float = 1
        }

        var settings: VisualizerView?
        private var queue: (any MTLCommandQueue)?
        private var pipeline: (any MTLRenderPipelineState)?
        private var uniforms = Uniforms()
        private var levels = [Float](repeating: 0, count: 48)
        private var last = CACurrentMediaTime()
        private var clock = 0.0

        func prepare(_ view: MTKView) {
            guard let device = view.device, let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return }
            let description = MTLRenderPipelineDescriptor()
            description.vertexFunction = library.makeFunction(name: "corner")
            description.fragmentFunction = library.makeFunction(name: "picture")
            description.colorAttachments[0].pixelFormat = view.colorPixelFormat
            pipeline = try? device.makeRenderPipelineState(descriptor: description)
            queue = device.makeCommandQueue()
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            let now = CACurrentMediaTime(), elapsed = Float(min(0.1, now - last))
            last = now
            guard let settings, let pipeline, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let buffer = queue?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            advance(settings, elapsed)
            uniforms.size = SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height))
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentBytes(levels, length: MemoryLayout<Float>.stride * levels.count, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }

        private func advance(_ settings: VisualizerView, _ elapsed: Float) {
            let target = settings.isCalm ? Array(repeating: 0.12, count: levels.count) : settings.isPlaying ? settings.levels() ?? made(at: clock) : Array(repeating: 0, count: levels.count)
            for band in levels.indices where target.indices.contains(band) {
                // Up at once, down gently.
                let speed: Float = target[band] > levels[band] ? 13 : 2.5
                levels[band] += (target[band] - levels[band]) * min(1, elapsed * speed)
            }
            uniforms.energy = levels.reduce(0, +) / Float(levels.count)
            uniforms.bass = levels.prefix(8).reduce(0, +) / 8
            // The colors move on the beat, and barely at all when it's quiet.
            let pace: Float = settings.isCalm ? 0.25 : 0.35 + uniforms.bass * 1.5
            uniforms.time += elapsed * pace
            clock += Double(elapsed)
            let ease = min(1, elapsed * 1.2)
            func move(_ color: inout SIMD4<Float>, _ index: Int) {
                guard !settings.colors.isEmpty else { return }
                color += (SIMD4(settings.colors[index % settings.colors.count], 1) - color) * ease
            }
            move(&uniforms.colorA, 0)
            move(&uniforms.colorB, 1)
            move(&uniforms.colorC, 2)
            uniforms.center = settings.center
            let scene = Float(settings.scene.rawValue)
            if scene != uniforms.scene {
                uniforms.previous = uniforms.scene
                uniforms.scene = scene
                uniforms.mix = 0
            }
            uniforms.mix = min(1, uniforms.mix + elapsed * 1.6)
        }

        /// Something to move to when the sound can't be read: Apple's player,
        /// or another device.
        private func made(at time: Double) -> [Float] {
            levels.indices.map { band in
                let place = Double(band)
                let wave = sin(time * 2.1 + place * 0.35) * 0.5 + sin(time * 3.7 - place * 0.21) * 0.3 + sin(time * 0.9 + place * 0.8) * 0.2
                return Float(max(0, 0.42 + wave * 0.3 - place * 0.004))
            }
        }

        private static let shader = """
        #include <metal_stdlib>
        using namespace metal;

        struct Uniforms {
            float4 colorA, colorB, colorC;
            float2 size, center;
            float time, energy, bass, scene, previous, mix;
        };

        struct Corner { float4 position [[position]]; };

        vertex Corner corner(uint id [[vertex_id]]) {
            float2 place = float2((id << 1) & 2, id & 2);
            return { float4(place * 2.0 - 1.0, 0, 1) };
        }

        float loudness(constant float *levels, float place) {
            float at = clamp(place, 0.0, 1.0) * 47.0;
            int low = int(at);
            return mix(levels[low], levels[min(low + 1, 47)], at - low);
        }

        // Slow, folding bands of the cover's colors.
        float3 flow(float2 p, constant Uniforms &u) {
            for (int i = 1; i < 5; i++) {
                float n = float(i);
                p.x += 0.55 / n * sin(n * 1.7 * p.y + u.time * 0.55 + n);
                p.y += 0.55 / n * cos(n * 1.4 * p.x + u.time * 0.45 - n);
            }
            float one = 0.5 + 0.5 * sin(p.x + p.y), two = 0.5 + 0.5 * cos(p.x * 1.3 - p.y);
            float3 color = mix(u.colorA.rgb, u.colorB.rgb, smoothstep(0.1, 0.9, one));
            return mix(color, u.colorC.rgb, two * two * 0.7);
        }

        float3 halo(float2 p, constant Uniforms &u, constant float *levels) {
            float2 from = p - float2((u.center.x - 0.5) * u.size.x / u.size.y, u.center.y - 0.5);
            float far = length(from), angle = abs(atan2(from.x, from.y)) / M_PI_F;
            float3 color = flow(p * 1.6, u) * (0.10 + 0.20 * u.bass) * smoothstep(1.3, 0.2, far);
            // Bars around the cover, mirrored left and right, low notes at the bottom.
            float count = 60.0, cell = angle * count, bar = floor(cell);
            float loud = loudness(levels, (bar + 0.5) / count);
            float inner = 0.315 + 0.012 * u.bass, outer = inner + 0.008 + loud * loud * 0.21;
            float side = abs(fract(cell) - 0.5) * (M_PI_F * far / count);
            float width = 0.0052, soft = 0.0012;
            float mask = smoothstep(width + soft, width, side) * smoothstep(inner - soft, inner, far) * smoothstep(outer + soft, outer, far);
            float3 tint = mix(u.colorB.rgb, u.colorC.rgb, angle);
            tint = mix(tint, float3(1), 0.12 + 0.35 * loud);
            float glow = exp(-abs(far - outer) * 16.0) * loud * 0.45 + exp(-abs(far - inner) * 24.0) * u.bass * 0.4;
            return color + tint * mask + mix(u.colorA.rgb, u.colorC.rgb, angle) * glow;
        }

        float3 aurora(float2 p, constant Uniforms &u) {
            float3 color = flow(p * 1.25, u);
            float light = 0.34 + 0.5 * u.energy + 0.28 * u.bass;
            return color * light * smoothstep(1.7, 0.1, length(p * float2(0.75, 1.0)));
        }

        float3 skyline(float2 p, constant Uniforms &u, constant float *levels) {
            float wide = u.size.x / u.size.y, floorLine = 0.30;
            float place = (p.x / wide + 0.5), count = 48.0, cell = place * count;
            float loud = loudness(levels, (floor(cell) + 0.5) / count);
            float tall = 0.006 + loud * loud * 0.62;
            float above = floorLine - p.y;
            float3 color = flow(p * 1.3, u) * (0.07 + 0.12 * u.bass);
            float inside = smoothstep(0.42, 0.38, abs(fract(cell) - 0.5));
            float3 tint = mix(mix(u.colorA.rgb, u.colorB.rgb, place), u.colorC.rgb, clamp(above / 0.6, 0.0, 1.0));
            tint = mix(tint, float3(1), 0.08 + 0.32 * loud);
            float body = inside * step(0.0, above) * smoothstep(tall + 0.002, tall, above);
            float mirror = inside * step(above, 0.0) * smoothstep(tall * 0.5 + 0.002, tall * 0.5, -above) * 0.22 * smoothstep(-0.2, 0.0, above);
            float glow = exp(-max(above - tall, 0.0) * 9.0) * loud * 0.22 * step(0.0, above);
            return color + tint * (body + mirror) + tint * glow;
        }

        float3 draw(float scene, float2 p, constant Uniforms &u, constant float *levels) {
            if (scene < 0.5) return halo(p, u, levels);
            if (scene < 1.5) return aurora(p, u);
            if (scene < 2.5) return skyline(p, u, levels);
            // Darker, so words stay easy to read.
            return aurora(p, u) * 0.85;
        }

        fragment float4 picture(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float *levels [[buffer(1)]]) {
            float2 p = (in.position.xy - u.size * 0.5) / u.size.y;
            float3 color = draw(u.scene, p, u, levels);
            if (u.mix < 1.0) color = mix(draw(u.previous, p, u, levels), color, smoothstep(0.0, 1.0, u.mix));
            // A little noise, so dark gradients don't show steps.
            float noise = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715)))) - 0.5;
            return float4(max(color, 0.0) + noise / 255.0, 1);
        }
        """
    }
}

/// A cover's main colors, lifted so they show on black.
enum Palette {
    static func colors(of image: CGImage?) -> [SIMD3<Float>] {
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let image, let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return fallback }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let found = stride(from: 0, to: pixels.count, by: 4).map { SIMD3<Float>(Float(pixels[$0]), Float(pixels[$0 + 1]), Float(pixels[$0 + 2])) / 255 }
        func vividness(_ color: SIMD3<Float>) -> Float { (color.max() - color.min()) * 1.5 + color.max() * 0.5 }
        var chosen: [SIMD3<Float>] = []
        for color in found.sorted(by: { vividness($0) > vividness($1) }) where chosen.count < 3 {
            let lifted = color * (0.85 / max(0.25, color.max()))
            if chosen.allSatisfy({ let gap = $0 - lifted; return abs(gap.x) + abs(gap.y) + abs(gap.z) > 0.35 }) { chosen.append(lifted) }
        }
        guard let first = chosen.first else { return fallback }
        // One-color covers get lighter and darker relations of it.
        if chosen.count < 2 { chosen.append(SIMD3(first.z, first.x, first.y) * 0.5 + first * 0.5) }
        if chosen.count < 3 { chosen.append(first * 0.45 + SIMD3(repeating: 0.4)) }
        return chosen
    }

    private static let fallback: [SIMD3<Float>] = [SIMD3(0.52, 0.8, 0.09), SIMD3(0.1, 0.45, 0.6), SIMD3(0.55, 0.3, 0.75)]
}
