import AppKit
import MetalKit
import SwiftUI
import SundownCore

extension Prefs {
    /// The one-time notice about intense moving patterns has been accepted.
    static var tripWarned: Bool {
        get { UserDefaults.standard.bool(forKey: "tripWarned") }
        set { UserDefaults.standard.set(newValue, forKey: "tripWarned") }
    }
}

/// One run of the trip visualiser.
struct TripSession: Equatable {
    var start: Date
    /// Set when it has been told to stop; it fades out from here.
    var ending: Date?
    static let fadeIn: TimeInterval = 1.6
    static let fadeOut: TimeInterval = 1.1
}

/// The visuals, as one full-screen fragment shader compiled when first used.
/// Four scenes cross-fade: a kaleidoscope tunnel, a neon fractal mandala, a flight through a
/// 3D lattice, and a flower of life round a glowing mushroom. Brightness only ever changes
/// smoothly: there is no strobing.
enum TripShader {
    static let sceneSeconds: Float = 17

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    // a: time, fade, pulse, scene offset   b: width, height, warp, gain
    // c: hue turn, saturation, scene being cut to, how far that cut has gone
    struct Uniforms { float4 a; float4 b; float4 c; };
    struct Raster { float4 position [[position]]; float2 uv; };

    vertex Raster trip_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        Raster o;
        o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv = p;
        return o;
    }

    static float3 pal(float t, float3 d) { return 0.5 + 0.5 * cos(6.28318 * (t + d)); }
    static float3 acid(float t) { return pal(t, float3(0.0, 0.33, 0.67)); }
    static float3 dusk(float t) { return pal(t, float3(0.55, 0.2, 0.85)); }

    static float2 spin(float2 p, float a) {
        float c = cos(a), s = sin(a);
        return float2(c * p.x - s * p.y, s * p.x + c * p.y);
    }

    // Folds the plane into n mirrored wedges.
    static float2 fold(float2 p, float n) {
        float a = atan2(p.y, p.x) + 6.28318;
        float r = length(p);
        float seg = 6.28318 / n;
        a = fmod(a, seg);
        a = abs(a - seg * 0.5);
        return r * float2(cos(a), sin(a));
    }

    static float3 tunnel(float2 p, float t) {
        float r = length(p) + 0.0001;
        float a = atan2(p.y, p.x);
        float z = 0.5 / r + t * 1.05;                       // depth down the tunnel
        float twist = a + sin(z * 0.55 + t * 0.3) * 0.55;   // the walls slowly wring
        float around = twist * 10.0 / 6.28318;
        float along = z * 1.35;
        float2 cell = float2(fract(around) - 0.5, fract(along) - 0.5);
        float id = floor(along) * 0.113 + fmod(floor(around) + 40.0, 10.0) * 0.1;   // ten tiles round, so the colours meet at the seam
        float d = max(abs(cell.x), abs(cell.y));            // each wall tile is a square
        float tile = smoothstep(0.5, 0.4, d);
        float rings = 0.5 + 0.5 * sin(d * 20.0 - t * 2.2 + id * 40.0);
        float3 col = acid(id + t * 0.05) * (0.18 + 0.82 * rings) * tile;
        col += dusk(id * 1.7 - t * 0.04) * 0.035 / (abs(d - 0.44) + 0.03);   // lit seams between tiles
        col *= smoothstep(0.02, 0.35, r) * (0.55 + 0.6 * r);                // far tiles sink into the dark
        col += acid(t * 0.06 + 0.5) * 0.04 / (r * r * 10.0 + 0.04);         // the light at the end
        return col;
    }

    static float3 mandala(float2 p, float t) {
        float2 uv0 = p;
        p = fold(spin(p, t * 0.06), 12.0);
        float3 col = float3(0.0);
        for (int i = 0; i < 4; i++) {
            p = fract(p * 1.55) - 0.5;
            p = spin(p, t * 0.05 + float(i) * 0.7);
            float d = length(p) * exp(-length(uv0));
            float3 c = acid(length(uv0) * 0.8 + float(i) * 0.37 + t * 0.12);
            d = abs(sin(d * 8.0 + t * 0.9) / 8.0);
            d = pow(0.011 / max(d, 0.0004), 1.25);
            col += c * d;
        }
        return col * 0.75;
    }

    static float lattice(float3 q) {
        float g = dot(sin(q * 1.7), cos(q.zxy * 1.7));
        float d = abs(g) * 0.42 - 0.035;
        return max(d, 0.55 - length(q.xy));    // keep a corridor clear down the middle
    }

    static float3 flight(float2 p, float t) {
        float3 ro = float3(0.0, 0.0, t * 1.3);
        float3 rd = normalize(float3(spin(p, t * 0.17), 1.15));
        float3 col = float3(0.0);
        float dist = 0.0;
        for (int i = 0; i < 52; i++) {
            float3 pos = ro + rd * dist;
            pos.xy = spin(pos.xy, pos.z * 0.11);
            float d = lattice(pos);
            float glow = 0.016 / (0.012 + abs(d) * 6.0);
            col += acid(pos.z * 0.07 + float(i) * 0.008 + t * 0.05) * glow * exp(-dist * 0.16);
            dist += max(d * 0.7, 0.02);
            if (dist > 16.0) break;
        }
        return col * 0.6;
    }

    static float mushroom(float2 q) {
        float cap = max(length(q - float2(0.0, 0.02)) - 0.2, -(q.y - 0.02));
        cap = max(cap, length(q * float2(0.82, 1.25) - float2(0.0, 0.03)) - 0.19);
        float2 s = abs(q - float2(0.0, -0.11)) - float2(0.035, 0.115);
        float stem = length(max(s, 0.0)) + min(max(s.x, s.y), 0.0) - 0.022;
        return min(cap, stem);
    }

    static float3 flower(float2 p, float t) {
        float3 col = float3(0.0);
        float breathe = 1.0 + 0.06 * sin(t * 0.6);
        float2 q = spin(p, t * 0.05) * breathe;
        float R = 0.34;
        // Seven circles, then twelve more round them: the flower of life.
        for (int ring = 0; ring < 3; ring++) {
            int count = ring == 0 ? 1 : 6 * ring;
            for (int i = 0; i < count; i++) {
                float a = 6.28318 * float(i) / float(max(count, 1)) + float(ring) * 0.5236;
                float2 c = ring == 0 ? float2(0.0) : float(ring) * R * float2(cos(a), sin(a)) * (ring == 2 ? 0.866 : 1.0);
                float d = abs(length(q - c) - R);
                col += dusk(float(ring) * 0.21 + t * 0.06 + length(c)) * 0.0042 / (d + 0.004);
            }
        }
        // Petals turning the other way behind it.
        float2 k = fold(spin(p, -t * 0.09), 16.0);
        float pet = abs(sin(k.x * 9.0 - t * 0.8) * 0.5 + k.y * 3.0);
        col += acid(length(p) * 0.6 - t * 0.08) * 0.02 / (pet + 0.06) * smoothstep(0.25, 0.9, length(p));
        // The mushroom at the heart of it, drawn in light.
        float2 mq = p * (0.98 - 0.05 * sin(t * 0.6)) + float2(0.0, 0.04);
        float m = mushroom(mq);
        float3 glow = mix(float3(1.0, 0.25, 0.65), float3(0.1, 0.9, 0.82), 0.5 + 0.5 * sin(t * 0.4));
        col = mix(col, col * 0.25, smoothstep(0.02, -0.02, m));
        col += glow * 0.011 / (abs(m) + 0.005);
        for (int i = 0; i < 3; i++) {
            float2 spot = float2(-0.09 + 0.09 * float(i), 0.09 + 0.045 * float(i == 1));
            col += float3(1.0, 0.95, 0.85) * 0.0016 / (abs(length(mq - spot) - 0.026) + 0.0025) * step(m, 0.0);
        }
        return col;
    }

    // Turns every colour round the wheel by the same angle, about the grey axis.
    static float3 turnHue(float3 c, float turns) {
        float a = turns * 6.28318;
        float3 k = float3(0.57735);
        return c * cos(a) + cross(k, c) * sin(a) + k * dot(k, c) * (1.0 - cos(a));
    }

    static float3 scene(int index, float2 p, float t) {
        if (index == 0) return tunnel(p, t);
        if (index == 1) return mandala(p, t);
        if (index == 2) return flight(p, t);
        return flower(p, t);
    }

    fragment float4 trip_fragment(Raster in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float t = u.a.x;
        float2 res = u.b.xy;
        float2 p = (in.uv * 2.0 - 1.0) * float2(res.x / res.y, 1.0);
        p *= 1.0 - 0.018 * u.a.z;                                     // a gentle pulse in size, never in brightness
        p += u.b.z * float2(sin(p.y * 3.7 + t * 0.9), cos(p.x * 3.1 - t * 0.7));  // everything breathes, more as the song builds

        float phase = t / \(sceneSeconds) + u.a.w;
        int index = int(fmod(floor(phase), 4.0));
        float f = fract(phase);
        float3 col = scene(index, p, t);
        float cross = smoothstep(0.86, 1.0, f);
        if (cross > 0.0) col = mix(col, scene((index + 1) % 4, p, t), cross);
        // A new song cuts to its own scene.
        if (u.c.w > 0.0) col = mix(col, scene(int(u.c.z), p, t), smoothstep(0.0, 1.0, u.c.w));

        col *= u.b.w;
        col = turnHue(col, u.c.x);
        float grey = dot(max(col, 0.0), float3(0.299, 0.587, 0.114));
        col = max(mix(float3(grey), col, u.c.y), 0.0);

        col = 1.0 - exp(-col * 1.35);                                 // soft roll-off instead of clipping
        col = pow(col, float3(0.92));
        float vignette = smoothstep(1.9, 0.35, length(p));
        col *= 0.35 + 0.65 * vignette;
        return float4(col * u.a.y, 1.0);
    }
    """
}

/// Draws the trip with Metal, on screen or into a still image.
final class TripRenderer: NSObject, MTKViewDelegate {
    private struct Uniforms {
        var a: SIMD4<Float>
        var b: SIMD4<Float>
        var c: SIMD4<Float>
    }

    /// What the picture takes from the music at one moment.
    struct Link {
        var hue: Float = 0
        var saturation: Float = 1
        /// 0...1 through the song.
        var level: Float = 0.5
        /// 0...1, how strongly it swells on the beat.
        var pulse: Float = 1
        var cutTo: Float = 0
        var cut: Float = 0
    }

    // The link to the music, eased frame by frame so nothing ever jumps.
    private var link = Link()
    private var song: String?
    private var clock: Float = 0
    private var lastFrame: Date?
    private var cutStarted: Date?
    static let cutSeconds: TimeInterval = 2.4

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    var session = TripSession(start: Date())
    /// Which scene to open on (0...3); the others follow in turn.
    var firstScene: Float = 0

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: TripShader.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "trip_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "trip_fragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Sundown: the trip shader did not compile: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
    }

    /// How visible the trip is at a moment: it eases in at the start and out once told to end.
    static func fade(_ session: TripSession, at now: Date) -> Float {
        var fade = min(1, now.timeIntervalSince(session.start) / TripSession.fadeIn)
        if let ending = session.ending {
            fade = min(fade, max(0, 1 - now.timeIntervalSince(ending) / TripSession.fadeOut))
        }
        return Float(max(0, fade))
    }

    private func encode(into pass: MTLRenderPassDescriptor, buffer: MTLCommandBuffer, time: Float, fade: Float, size: CGSize,
                        link: Link = Link()) {
        // 140 beats a minute, the usual psytrance tempo: a soft swell on each beat, while music plays.
        let beat = time * 140 / 60
        let pulse = powf(1 - (beat - floorf(beat)), 3) * link.pulse * (0.7 + 0.6 * link.level)
        var uniforms = Uniforms(a: SIMD4(time, fade, pulse, firstScene),
                                b: SIMD4(Float(size.width), Float(size.height), 0.014 + 0.02 * link.level, 0.82 + 0.3 * link.level),
                                c: SIMD4(link.hue, link.saturation, link.cutTo, link.cut))
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer() else { return }
        let now = Date()
        follow(RadioModel.shared, at: now)
        encode(into: pass, buffer: buffer, time: clock, fade: Self.fade(session, at: now), size: view.drawableSize, link: link)
        buffer.present(drawable)
        buffer.commit()
    }

    /// Reads what the radio knows and eases the picture toward it: the song's colours and scene,
    /// how far through it is, and whether it is playing.
    private func follow(_ radio: RadioModel, at now: Date) {
        let dt = Float(min(0.1, lastFrame.map { now.timeIntervalSince($0) } ?? 0))
        lastFrame = now
        let playing = radio.now
        let ease = min(1, dt * 1.2)

        // The picture's own clock runs a little faster as the song goes on.
        let level = Float(TripLink.level(position: radio.position(at: now), duration: playing.duration))
        link.level += (level - link.level) * ease
        clock += dt * (0.8 + 0.4 * link.level)
        link.pulse += ((TripLink.pulses(playing.state) ? 1 : 0) - link.pulse) * ease

        let key = playing.track.map { Soundtrack.key(title: $0, artist: playing.artist) }
        if let title = playing.track, let key {
            let look = TripLink.signature(title: title, artist: playing.artist)
            link.hue += Float(TripLink.hueStep(from: Double(link.hue), to: look.hue)) * ease * 0.6
            link.hue -= floorf(link.hue)
            link.saturation += (Float(look.saturation) - link.saturation) * ease
            if key != song {
                if song == nil && clock < 1 {
                    // The song already playing when the trip starts: open on its scene and colours at once.
                    firstScene = Float(look.scene)
                    link.hue = Float(look.hue)
                    link.saturation = Float(look.saturation)
                } else if cutStarted == nil {
                    link.cutTo = Float(look.scene)
                    cutStarted = now
                }
                song = key
            }
        }
        // A cut in progress: once it is complete, the running order is moved so that scene is simply "now".
        if let started = cutStarted {
            link.cut = Float(min(1, now.timeIntervalSince(started) / Self.cutSeconds))
            if link.cut >= 1 {
                firstScene = link.cutTo - clock / TripShader.sceneSeconds
                link.cut = 0
                cutStarted = nil
            }
        }
    }

    /// One frame as an image, for checking the look without a window.
    func still(time: Float, size: CGSize, link: Link = Link()) -> NSImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        encode(into: pass, buffer: buffer, time: time, fade: 1, size: size, link: link)
        buffer.commit()
        buffer.waitUntilCompleted()
        let width = texture.width, height = texture.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: size)
    }
}

/// The Metal view inside SwiftUI.
private struct TripCanvas: NSViewRepresentable {
    var session: TripSession

    func makeCoordinator() -> TripRenderer? {
        let renderer = TripRenderer()
        // Open on a different scene each time; a song that is playing overrides this with its own.
        renderer?.firstScene = Float(Int(session.start.timeIntervalSince1970) % 4)
        return renderer
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator
        context.coordinator?.session = session
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator?.session = session
    }
}

/// The trip over the whole window: the visuals, and one quiet line saying what Claude is doing.
struct TripView: View {
    var session: TripSession
    var job: String
    var working: Bool
    var end: () -> Void
    @ObservedObject private var radio = RadioModel.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            TripCanvas(session: session)
            VStack(spacing: 3) {
                Text(working ? job : "Claude is idle").font(Theme.mono(11.5, weight: .bold)).foregroundStyle(Theme.text.opacity(0.75))
                    .lineLimit(1).truncationMode(.middle)
                if radio.isPlaying, let song = radio.now.line {
                    Text("♪ \(song)").font(Theme.prose(11.5, bold: true)).foregroundStyle(Theme.yellow.opacity(0.85)).lineLimit(1)
                }
                Text(working ? "You come back the moment Claude finishes. Any key ends the trip." : "Any key ends the trip.")
                    .font(Theme.prose(11, italic: true)).foregroundStyle(Theme.text.opacity(0.5))
            }
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(Capsule().fill(Color.black.opacity(0.45)))
            .padding(.bottom, 18)
            .opacity(session.ending == nil ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: end)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trip visualiser. \(working ? job : "Claude is idle"). Press any key to end it.")
    }
}
