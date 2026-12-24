import MetalKit
import SwiftUI

/// Runs the first run's light: when it draws, where it sits, and the jobs flying into it.
@MainActor
final class LightStage {
    struct Pose: Equatable {
        var center: CGPoint
        var size: CGFloat
    }

    struct Frame {
        var pose: Pose
        var time, draw, land, pulse, ghost, horizon: Double
    }

    private struct Flight {
        let from: CGPoint
        let bend: CGFloat
        let start: CFTimeInterval
    }

    static let flightDuration = 0.85
    /// When the drawing is done and the words can come in.
    static let wordsDelay = 3.3
    /// When the scene starts to rise and make room for the words.
    private static let liftStart = 3.05
    private static let liftEnd = 4.35
    private static let settledTime = 60.0

    var reduceMotion = false
    /// The whole screen, which the loose notes spread over.
    var size = CGSize.zero
    /// Where the opening starts, before it lifts; nil once the opening is over.
    var openingPose: Pose?
    private var start = CACurrentMediaTime()
    private var from: Pose?
    private var to: Pose?
    private var movedAt: CFTimeInterval = -.infinity
    private var leftOpeningAt: CFTimeInterval?
    private var pulsedAt: CFTimeInterval = -.infinity
    private var flights: [Flight] = []

    func replay() { start = CACurrentMediaTime() }
    func settle() { start = min(start, CACurrentMediaTime() - Self.settledTime) }

    /// Skips ahead to the moment the words arrive.
    func hurry() { start = min(start, CACurrentMediaTime() - Self.liftStart) }

    func move(to pose: Pose, animated: Bool) {
        guard pose != to else { return }
        let now = CACurrentMediaTime()
        from = animated && !reduceMotion && to != nil ? self.pose(at: now) : pose
        to = pose
        movedAt = now
    }

    /// Moves from the opening to a step, where the mark has no horizon behind it.
    func leaveOpening(to pose: Pose) {
        move(to: pose, animated: true)
        openingPose = nil
        leftOpeningAt = CACurrentMediaTime()
    }

    /// Sends a job from a point into the P, which rings when it lands.
    func fly(from point: CGPoint, bend: CGFloat) {
        guard !reduceMotion else { return }
        let now = CACurrentMediaTime()
        flights.append(Flight(from: point, bend: bend, start: now))
        pulsedAt = now + Self.flightDuration
    }

    func frame(at now: CFTimeInterval) -> Frame {
        let time = now - start
        var pulse = Self.easeOut(Self.ramp(time, 3.85, 4.95))
        let sincePulse = now - pulsedAt
        if sincePulse >= 0, sincePulse < 1.1 { pulse = Self.easeOut(sincePulse / 1.1) }
        return Frame(
            pose: pose(at: now),
            time: time.truncatingRemainder(dividingBy: 600),
            draw: Self.easeInOut(Self.ramp(time, 1.95, 3.5)),
            land: time > 1.9 ? Self.easeInOut(Self.ramp(time, 3.45, 3.95)) : -1,
            pulse: pulse >= 1 ? 0 : pulse,
            ghost: Self.ramp(time, 0.95, 1.95),
            horizon: horizon(at: now)
        )
    }

    /// A faint line from the first moment, full once the notes have fallen into it.
    private func horizon(at now: CFTimeInterval) -> Double {
        let time = now - start
        let lit = 0.46 * Self.easeOut(Self.ramp(time, 0, 0.5)) + 0.54 * Self.easeInOut(Self.ramp(time, 1.5, 3.4))
        guard let leftOpeningAt else { return lit }
        return reduceMotion ? 0 : lit * (1 - Self.ramp(now - leftOpeningAt, 0, 0.6))
    }

    private func pose(at now: CFTimeInterval) -> Pose {
        guard let from, let to else { return Pose(center: .zero, size: 0) }
        let pose = Self.mix(from, to, Self.easeInOut(Self.ramp(now - movedAt, 0, 0.7)))
        guard let openingPose else { return pose }
        let x = Self.ramp(now - start, Self.liftStart, Self.liftEnd)
        return Self.mix(openingPose, pose, x * x * x * (x * (6 * x - 15) + 10))
    }

    private static func mix(_ a: Pose, _ b: Pose, _ k: CGFloat) -> Pose {
        Pose(
            center: CGPoint(x: a.center.x + (b.center.x - a.center.x) * k, y: a.center.y + (b.center.y - a.center.y) * k),
            size: a.size + (b.size - a.size) * k
        )
    }

    // MARK: The loose notes and the beads

    /// What a search is scattered across; x is a fraction of the width either side of the middle, y of the height.
    private static let notes: [(text: String, x: CGFloat, y: CGFloat)] = [
        ("Senior Backend Engineer", -0.20, 0.10), ("Re: your application", 0.20, 0.25), ("Screenshot 14", -0.26, 0.40),
        ("Call, Thu 10:30", 0.23, 0.55), ("jobs.lever.co/northwind", -0.13, 0.70), ("Ask Dana about this one", 0.16, 0.86)
    ]

    func drawOverlay(in context: inout GraphicsContext, at now: CFTimeInterval) {
        let frame = frame(at: now)
        if !reduceMotion { drawNotes(in: &context, time: now - start, pose: frame.pose) }
        flights.removeAll { now - $0.start > Self.flightDuration }
        let target = point(32.5, 30.5, in: frame.pose)
        for flight in flights {
            let progress = (now - flight.start) / Self.flightDuration
            let control = CGPoint(x: flight.from.x + (target.x - flight.from.x) * 0.1 + flight.bend, y: (flight.from.y + target.y) / 2)
            trail(in: &context, from: flight.from, control: control, to: target, progress: progress, tail: 9, step: 0.014, radius: 5)
        }
    }

    private func drawNotes(in context: inout GraphicsContext, time: Double, pose: Pose) {
        guard time < 3 else { return }
        let foot = point(14, 58, in: pose)
        for (index, note) in Self.notes.enumerated() {
            let i = Double(index)
            let shown = Self.easeOut(Self.ramp(time, 0.10 + i * 0.07, 0.60 + i * 0.07))
            let shrunk = Self.easeInOut(Self.ramp(time, 1.15 + i * 0.07, 1.62 + i * 0.07))
            let flown = Self.ramp(time, 1.50 + i * 0.09, 2.25 + i * 0.09)
            guard shown > 0, flown < 1 else { continue }
            let origin = CGPoint(
                x: size.width / 2 + note.x * min(size.width, 800) + sin(time * 0.8 + i * 2) * 5,
                y: note.y * size.height + cos(time * 0.7 + i) * 6 + (1 - shown) * 14
            )
            if flown > 0 || shrunk >= 1 {
                let control = CGPoint(x: origin.x + (note.x < 0 ? -40 : 40), y: (origin.y + foot.y) / 2 + 70)
                trail(in: &context, from: origin, control: control, to: foot, progress: flown, tail: 7, step: 0.022, radius: 4.2)
                continue
            }
            let text = context.resolve(Text(verbatim: note.text).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.9)))
            let full = text.measure(in: CGSize(width: 400, height: 40)).width + 26
            let width = full + (9 - full) * shrunk, height = 34 + (9 - 34) * shrunk
            let pill = Path(roundedRect: CGRect(x: origin.x - width / 2, y: origin.y - height / 2, width: width, height: height), cornerRadius: min(12, height / 2))
            context.fill(pill, with: .color(.white.opacity(shown * (0.10 + 0.88 * shrunk))))
            context.stroke(pill, with: .color(.white.opacity(0.13 * shown * (1 - shrunk))), lineWidth: 1)
            if shrunk < 0.45 {
                var faded = context
                faded.opacity = shown * (1 - shrunk / 0.45)
                faded.draw(text, at: origin)
            }
        }
    }

    private func trail(in context: inout GraphicsContext, from: CGPoint, control: CGPoint, to: CGPoint, progress: Double, tail: Int, step: Double, radius: CGFloat) {
        for j in stride(from: tail, through: 0, by: -1) {
            let e = Self.easeInOut(max(0, progress - Double(j) * step)), q = 1 - e
            let point = CGPoint(
                x: q * q * from.x + 2 * q * e * control.x + e * e * to.x,
                y: q * q * from.y + 2 * q * e * control.y + e * e * to.y
            )
            let r = j == 0 ? radius : max(1, radius - CGFloat(j) * 0.33)
            if j == 0 {
                let glow = Path(ellipseIn: CGRect(x: point.x - r * 5, y: point.y - r * 5, width: r * 10, height: r * 10))
                context.fill(glow, with: .radialGradient(Gradient(colors: [.white.opacity(0.5), .white.opacity(0.12), .clear]), center: point, startRadius: 0, endRadius: r * 5))
            }
            let dot = Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
            context.fill(dot, with: .color(.white.opacity(j == 0 ? 0.95 : 0.25 * (1 - Double(j) / Double(tail + 1)))))
        }
    }

    /// A point on the mark's 64-unit grid, in view coordinates.
    private func point(_ x: CGFloat, _ y: CGFloat, in pose: Pose) -> CGPoint {
        CGPoint(x: pose.center.x + (x - 32) * pose.size / 64, y: pose.center.y + (y - 32) * pose.size / 64)
    }

    private static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { min(max((t - a) / (b - a), 0), 1) }
    private static func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    private static func easeInOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
}

/// The light itself with the notes and beads over it.
struct FirstRunLight: View {
    let stage: LightStage

    /// The first run is always dark, whatever the theme.
    static let ground = Color(hex: 0x0B0C0F)

    var body: some View {
        ZStack {
            Self.ground
            LightSurface(stage: stage)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: stage.reduceMotion)) { _ in
                Canvas { context, _ in stage.drawOverlay(in: &context, at: CACurrentMediaTime()) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Metal

#if os(macOS)
private typealias PlatformViewRepresentable = NSViewRepresentable
#else
private typealias PlatformViewRepresentable = UIViewRepresentable
#endif

private struct LightSurface: PlatformViewRepresentable {
    let stage: LightStage

    func makeCoordinator() -> LightRenderer { LightRenderer(stage: stage) }

    private func makeView(_ renderer: LightRenderer) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.043, green: 0.047, blue: 0.059, alpha: 1)
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.preferredFramesPerSecond = 60
        view.delegate = renderer
        return view
    }

    #if os(macOS)
    func makeNSView(context: Context) -> MTKView { makeView(context.coordinator) }
    func updateNSView(_ view: MTKView, context: Context) {}
    #else
    func makeUIView(context: Context) -> MTKView { makeView(context.coordinator) }
    func updateUIView(_ view: MTKView, context: Context) {}
    #endif
}

@MainActor
private final class LightRenderer: NSObject, MTKViewDelegate {
    let device = MTLCreateSystemDefaultDevice()
    private let stage: LightStage
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?

    init(stage: LightStage) {
        self.stage = stage
        super.init()
        queue = device?.makeCommandQueue()
        Task { [weak self] in await self?.build() }
    }

    /// Compiled from source at launch, so building the app needs no Metal toolchain.
    private func build() async {
        guard let device, let library = try? await device.makeLibrary(source: Self.source, options: nil) else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "lightVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "lightFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try? await device.makeRenderPipelineState(descriptor: descriptor)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let pipeline, view.bounds.width > 0 {
            let frame = stage.frame(at: CACurrentMediaTime())
            var uniforms: [SIMD4<Float>] = [
                SIMD4(Float(view.bounds.width), Float(view.bounds.height), Float(view.drawableSize.width / view.bounds.width), Float(frame.time)),
                SIMD4(Float(frame.draw), Float(frame.land), Float(frame.pulse), Float(frame.ghost)),
                SIMD4(Float(frame.pose.center.x), Float(frame.pose.center.y), Float(max(frame.pose.size, 1) / 64), Float(frame.horizon))
            ]
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SIMD4<Float>>.stride * uniforms.count, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// The mark on its 64-unit grid: stem from (14, 58) to (14, 28.5), bowl around (32.5, 28.5), briefcase inside.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    constant float3 GROUND(.043, .047, .059), SAVED(.58, .64, .72), APPLIED(.20, .47, .98), INTER(.98, .50, .03), OFFER(.13, .80, .38);
    constant float2 BOWL(32.5, 28.5);
    constant float L = 116.68, HALF = 3.6, STEM = 29.5, ARC = 4.712389;

    vertex float4 lightVertex(uint id [[vertex_id]]) { return float4(id == 1 ? 3. : -1., id == 2 ? 3. : -1., 0, 1); }

    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
    }
    static float fbm(float2 p) {
        float a = .5, v = 0.;
        for (int i = 0; i < 5; i++) { v += a * noise(p); p = float2x2(float2(1.6, 1.2), float2(-1.2, 1.6)) * p + 3.1; a *= .5; }
        return v;
    }
    static float wrap(float x, float y) { return x - y * floor(x / y); }
    static float3 stage(float k) {
        float3 c = mix(SAVED, APPLIED, smoothstep(.16, .34, k));
        float j = smoothstep(.50, .62, k) * (1. - smoothstep(.62, .76, k));
        return mix(mix(c, INTER, smoothstep(.54, .72, k)), float3(1., .93, .86), j * .55);
    }
    static float box(float2 p, float2 b, float r) { float2 a = abs(p) - b + r; return length(max(a, 0.)) + min(max(a.x, a.y), 0.) - r; }
    static float briefcase(float2 q) {
        float body = box(q - float2(32.5, 30.9), float2(10.2, 7.), 3.3);
        float handle = max(abs(box(q - float2(32.5, 23.6), float2(3.9, 3.5), 2.2)) - 1.25, q.y - 25.);
        return min(body, handle);
    }
    static float2 onArc(float a) { return BOWL - 18.5 * float2(cos(a), sin(a)); }
    static float angle(float2 q) { float2 v = q - BOWL; return atan2(v.y, v.x) + 3.14159265; }
    static float2 track(float2 q, float f) {
        float sy = clamp(58. - q.y, 0., min(f, STEM));
        float2 r = float2(length(q - float2(14., 58. - sy)), sy);
        if (f > STEM) {
            float a = angle(q); if (a > 5.5) a -= 6.2831853;
            a = clamp(a, 0., min((f - STEM) / 18.5, ARC));
            float d = length(q - onArc(a));
            if (d < r.x) r = float2(d, STEM + a * 18.5);
        }
        return r;
    }
    static float3 glow(float d, float k, float smoke) {
        float3 c = stage(k); float o = max(d - HALF, 0.);
        return c * exp(-o * .24) * (.12 + 1.25 * smoke * smoke) + c * exp(-o * .070) * .26 * smoke;
    }

    /// First light behind the mark. It is laid out from the mark, so the two scale together.
    static float3 dawn(float3 c, float2 u, float wide, float T, float H, thread float &below) {
        float r = 1.30 * pow(wide, 1.45), d = length(u - float2(.5, .962 + r)) - r;
        below = smoothstep(.004, -.004, d) * H;
        float side = exp(-pow((u.x - .5) / (.16 + .62 * H * pow(wide, .75)), 2.)) * H;
        float2 w = float2(u.x * 2.4 + T * .05, d * 5.2 - T * .10);
        float sm = fbm(w + fbm(w * 1.5 - T * .07) * 1.8), up = max(d, 0.);
        float3 warm(1., .60, .16), sky = mix(float3(.22, .38, .98), warm, exp(-up * 7.) * side / max(H, .001));
        c += sky * exp(-up * (5.4 - 3.4 * sm)) * (.10 + 1.15 * sm * sm) * side * step(0., d);
        c += mix(warm, float3(1.), .55) * exp(-abs(d) * 170.) * side * 1.25 + warm * exp(-abs(d) * 24.) * side * .42;
        c = mix(c, GROUND, smoothstep(.0, -.030, d));
        return c + warm * exp(-max(-d, 0.) * 6.) * side * .13 * step(d, 0.);
    }

    fragment float4 lightFragment(float4 position [[position]], constant float4 *u [[buffer(0)]]) {
        float T = u[0].w, P = u[1].x, B = u[1].y, PU = u[1].z, K = u[1].w, z = u[2].z, H = u[2].w, aa = .75 / z;
        float2 q = (position.xy / u[0].z - u[2].xy) / z + 32.; float3 c = GROUND;
        float f = P * L, below = 0.;
        if (H > .001) {
            float unit = 390. * z / 3.6875, crest = 32. + .313 * unit / z;
            c = dawn(c, (q - 32.) * z / unit + float2(.5, .649), max(u[0].x / unit, 1.), T, H, below);
            if (P > .001) {
                float2 m = track(float2(q.x + sin(q.y * .9 + T * 1.4) * .5, crest - (q.y - crest) * 1.15), f);
                c += stage(m.y / L) * exp(-max(m.x - 2., 0.) * .42) * .30 * exp(-(q.y - crest) * .075) * below;
            }
        }
        float2 whole = track(q, L);
        float ghost = smoothstep(HALF + aa, HALF - aa, whole.x) - smoothstep(HALF - .55, HALF - .55 - aa, whole.x);
        c += float3(.5, .56, .66) * ghost * mix(.16, .07, H) * K;
        if (P > .001) {
            float2 m = track(q, f); float d = m.x, s = m.y; float3 col = stage(s / L);
            float sm = fbm(float2(s * .11 - T * .55, d * .22 + T * .06));
            float smoke = fbm(q * .075 + float2(-T * .10, T * .13) + sm * 1.3);
            float ss = clamp(58. - q.y, 0., min(f, STEM));
            float3 stem = glow(length(q - float2(14., 58. - ss)), ss / L, smoke), bowl = float3(0.);
            if (f > STEM) {
                float a = angle(q), end = min((f - STEM) / 18.5, ARC);
                float seam = clamp(smoothstep(4.95, 6.10, a) * step(4.7, end) + step(5.5, a) * step(end, 4.7), 0., 1.);
                a = clamp(a, 0., end);
                bowl = mix(glow(length(q - onArc(a)), (STEM + a * 18.5) / L, smoke), glow(length(q - float2(14., 28.5)), STEM / L, smoke), seam);
            }
            c += sqrt(stem * stem + bowl * bowl) * (.86 + .14 * sin(T * .9)) * (1. - smoothstep(HALF + aa, HALF - aa, d)) * (1. - .75 * below) * mix(1., .72, H);
            float x = clamp(d / HALF, 0., 1.);
            float3 body = col * (.50 + .85 * sm) + pow(1. - x, 2.2) * (.10 + .34 * sm) + col * smoothstep(.70, 1., x) * .42;
            float glint = exp(-pow((wrap(s - T * 17., L + 44.) - 22.) / 5., 2.)) * smoothstep(.98, 1., P);
            c = mix(c, body + glint * .42 * (1. - x), smoothstep(HALF + aa, HALF - aa, d));
        }
        if (B > -.5) {
            float e = clamp(B, 0., 1.), m = smoothstep(.45, 1., e), pop = 1. + .10 * PU * (1. - PU) * 4.;
            float2 tip = f <= STEM ? float2(14., 58. - f) : onArc(min((f - STEM) / 18.5, ARC));
            float2 at = mix(tip, float2(32.5, 30.5), e);
            float d = mix(length(q - at) - mix(4.2, 6.6, e), briefcase(float2(32.5, 30.) + (q - at + float2(0., .5)) / pop) * pop, m);
            float3 tint = mix(float3(1., .95, .88), OFFER, smoothstep(.25, 1., e));
            c += tint * (exp(-max(d, 0.) * .34) * (.36 + .10 * sin(T * 1.6)) + exp(-max(d, 0.) * .10) * .12);
            float shine = mix(.62 * pow(clamp(-d / 4.6, 0., 1.), 1.4) + .10, .10 + .30 * smoothstep(40., 18., q.y), m);
            c = mix(c, mix(tint, float3(1.), shine) + tint * smoothstep(-1.1, 0., d) * .30 * m, smoothstep(aa, -aa, d));
            float ring = 9. + PU * 46.;
            c += OFFER * exp(-pow((length(q - float2(32.5, 30.5)) - ring) / (1. + PU * 3.), 2.)) * (1. - PU) * step(.001, PU) * .7;
        }
        c = max(c - GROUND, 0.) * 1.22;
        c = GROUND + c / pow(1. + pow(c, float3(4.)), float3(.25)) + (hash(position.xy + fract(T)) - .5) / 200.;
        return float4(c, 1.);
    }
    """
}
