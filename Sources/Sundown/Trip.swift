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

extension Prefs {
    /// Whether the Trip may listen to the Mac's sound: nil until the person has been asked.
    static var tripFollowsSound: Bool? {
        get { UserDefaults.standard.object(forKey: "tripFollowsSound") as? Bool }
        set { UserDefaults.standard.set(newValue, forKey: "tripFollowsSound") }
    }
}

/// A picture of one of the app's own windows, text included.
enum WindowPicture {
    /// What is needed to write the terminal's text into the picture.
    struct Text {
        /// The visible rows, top to bottom.
        var lines: [String]
        var rows: Int
        var font: NSFont
        /// Where the terminal sits in the pictured view.
        var rect: CGRect
    }

    /// The view as AppKit draws it, with the terminal's text written on top. The terminal view
    /// does not appear in a picture taken this way (it leaves a hole), so its visible lines are
    /// passed in and drawn where they stand. This is the app picturing its own window; nothing
    /// of the screen or of other apps is involved.
    static func take(of view: NSView, text: Text?) -> CGImage? {
        guard view.bounds.width > 1, view.bounds.height > 1 else { return nil }
        let scale = view.window?.backingScaleFactor ?? 2
        let width = Int(view.bounds.width * scale), height = Int(view.bounds.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        // The app's night indigo behind everything, so the hole reads as the terminal's own background.
        context.setFillColor(NSColor(hex: Theme.backgroundHex).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            if let image = rep.cgImage { context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        }
        if let text, text.rows > 0 {
            context.scaleBy(x: scale, y: scale)
            let cellHeight = text.rect.height / CGFloat(text.rows)
            let attributes: [NSAttributedString.Key: Any] = [.font: text.font, .foregroundColor: NSColor(hex: Theme.textHex)]
            for (row, line) in text.lines.prefix(text.rows).enumerated() where !line.allSatisfy(\.isWhitespace) {
                context.textPosition = CGPoint(x: text.rect.minX, y: text.rect.maxY - CGFloat(row + 1) * cellHeight - text.font.descender)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes)), context)
            }
        }
        return context.makeImage()
    }

    /// The rows now on screen, out of everything the terminal holds: the last `rows` lines.
    static func visibleLines(of everything: String, rows: Int) -> [String] {
        let lines = everything.components(separatedBy: "\n")
        return Array(lines.suffix(max(0, rows)))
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

/// The handful of things a person can do to a running trip, and what it shows back.
final class TripControl: ObservableObject {
    /// The form on screen, for the label.
    @Published var scene = 0
    @Published var locked = false
    /// True once the app can hear the music; false while it runs on its own clock.
    @Published var listening = false
    /// Draw the ring of spectrum bars over the picture (S toggles it). Off unless asked for.
    @Published var showsSpectrum = false
    /// The controls are kept off screen even when the pointer moves (H toggles it).
    @Published var menuHidden = false
    /// A picture of the window as it was when the trip began: the trip opens by melting it.
    var snapshot: CGImage?
    /// Steps waiting to be taken by the renderer: +1 next form, -1 previous.
    var pendingSkips: [Int] = []

    static let names = ["The dark", "Lava", "Flower of life", "Into Metatron's cube", "Mycelium", "Ripples", "Space", "Spiral", "Inside the torus",
                        "Mandala", "Tunnel", "Fractal", "Flight"]


    func skip(_ step: Int) { pendingSkips.append(step) }
    func toggleLock() { locked.toggle() }
}

/// The visuals, as one full-screen fragment shader compiled when first used.
/// Brightness only ever changes smoothly: there is no strobing.
enum TripShader {
    /// How intense each form is, 0...1, for when there is no sound to measure.
    /// Where Space sits in the running order.
    static let space = TripDirector.space
    static let energy: [Float] = [0.0, 0.13, 0.22, 0.3, 0.38, 0.46, 0.54, 0.62, 0.7, 0.78, 0.86, 0.93, 1.0]
    /// How much of the last frame each form keeps: long trails in the dark and the slow forms,
    /// short ones where the picture is already full.
    static let trail: [Float] = [0.93, 0.82, 0.55, 0.45, 0.7, 0.75, 0.4, 0.6, 0.4, 0.5, 0.35, 0.42, 0.45]

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    // a: time, fade, beat swell, energy          b: width, height, warp, gain
    // c: hue turn, saturation, form shown, form being cut to
    // d: how far the cut has gone, bass, treble, how strongly to draw the spectrum
    // e: how far the opening melt has gone (0...1), whether there is a picture to melt, seconds since the start,
    //    how strongly the forms react to the spectrum (0 when nothing is heard)
    // f: how much of the last frame is kept (trails), how fast it drifts outward, how fast it turns,
    //    how far Space has travelled
    // g: how fast Space is going, 0 drifting ... 1 at full speed
    // s0...s3: sixteen frequency bands, low to high
    struct Uniforms { float4 a; float4 b; float4 c; float4 d; float4 e; float4 f; float4 g; float4 s0; float4 s1; float4 s2; float4 s3; };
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
        return col * 0.42;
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

    static float segment(float2 p, float2 a, float2 b) {
        float2 pa = p - a, ba = b - a;
        return length(pa - ba * clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0));
    }

    // The yellow worm: alone in the dark. A chain of points trailing along a wandering path.
    static float3 worm(float2 p, float t) {
        float d = 10.0;
        float2 prev = float2(0.0);
        float head = 10.0;
        for (int i = 0; i < 16; i++) {
            float s = t * 0.9 - float(i) * 0.085;
            float2 c = float2(0.85 * sin(s * 0.7) + 0.22 * sin(s * 1.9), 0.46 * cos(s * 0.53) + 0.18 * sin(s * 1.3));
            c += 0.025 * float2(sin(s * 9.0), cos(s * 8.0));           // it wriggles
            if (i == 0) head = length(p - c);
            if (i > 0) d = min(d, segment(p, prev, c) - 0.02 * (1.0 - float(i) / 20.0));
            prev = c;
        }
        float3 yellow = float3(1.0, 0.82, 0.18);
        float3 col = yellow * (0.0065 / (max(d, 0.0) + 0.0055)) * 0.6;   // the glow round it
        col += yellow * smoothstep(0.004, -0.004, d);                    // its body
        col += float3(1.0, 0.95, 0.7) * 0.004 / (head * head + 0.004);   // a brighter head
        return col;
    }

    static float2 hash2(float2 p) {
        return fract(sin(float2(dot(p, float2(127.1, 311.7)), dot(p, float2(269.5, 183.3)))) * 43758.5453);
    }

    // Mycelium: a living network of threads between drifting nodes.
    static float3 web(float2 p, float t) {
        float2 g = p * 2.6 + float2(t * 0.05, -t * 0.03);
        float2 cell = floor(g), f = fract(g);
        float f1 = 8.0, f2 = 8.0;
        float2 nearest = float2(0.0);
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) {
                float2 o = float2(float(x), float(y));
                float2 h = hash2(cell + o);
                float2 q = o + 0.5 + 0.38 * sin(t * 0.5 + 6.28318 * h) - f;
                float dd = dot(q, q);
                if (dd < f1) { f2 = f1; f1 = dd; nearest = cell + o; } else if (dd < f2) { f2 = dd; }
            }
        }
        float edge = sqrt(f2) - sqrt(f1);
        float id = hash2(nearest).x;
        float3 col = dusk(id * 0.5 + t * 0.03) * 0.02 / (edge + 0.03);                // threads
        col += acid(id + t * 0.05) * 0.012 / (f1 + 0.02) * (0.5 + 0.5 * sin(t * 1.3 + id * 30.0));   // nodes breathing
        return col * 0.8;
    }

    // A double spiral turning round an eye.
    static float3 spiral(float2 p, float t) {
        float r = length(p) + 0.0001;
        float a = atan2(p.y, p.x);
        float arms = sin(5.0 * a + 13.0 * log(r) - t * 1.8);
        float counter = sin(-3.0 * a + 9.0 * log(r) + t * 1.1);
        float v = smoothstep(0.1, 0.95, arms) + 0.5 * smoothstep(0.4, 1.0, counter);
        float3 col = acid(log(r) * 0.35 - t * 0.06 + 0.06 * sin(a)) * v * smoothstep(0.1, 0.28, r);   // sin(a), so the colours meet where the angle wraps
        // The eye: two arcs make the lids, rings make the iris.
        float lid = max(length(p - float2(0.0, 0.17)) - 0.27, length(p + float2(0.0, 0.17)) - 0.27);
        float iris = length(p);
        float3 eye = dusk(iris * 6.0 - t * 0.5) * (0.5 + 0.5 * sin(iris * 70.0 - t * 3.0)) * smoothstep(0.1, 0.085, iris);
        eye *= smoothstep(0.018, 0.03, iris);                           // the pupil stays dark
        col = mix(col, eye, smoothstep(0.01, -0.01, lid));
        col += float3(1.0, 0.9, 0.7) * 0.004 / (abs(lid) + 0.004);
        return col;
    }

    // Lava: slow blobs rising, meeting and parting, lit from inside.
    static float3 lava(float2 p, float t) {
        float field = 0.0;
        float warm = 0.0;
        for (int i = 0; i < 7; i++) {
            float fi = float(i);
            float2 c = float2(0.95 * sin(t * 0.11 + fi * 2.4) + 0.2 * sin(t * 0.23 + fi),
                              0.75 * sin(t * (0.09 + 0.013 * fi) + fi * 1.7));
            float size = 0.05 + 0.035 * sin(fi * 3.1 + t * 0.2);
            float d2 = dot(p - c, p - c) + 0.0006;
            field += size / d2;
            warm += size / d2 * fi;
        }
        float inside = smoothstep(0.85, 1.25, field);
        float rim = 0.05 / (abs(field - 1.05) + 0.05);
        float3 col = dusk(warm / max(field, 0.001) * 0.09 + t * 0.02) * inside * (0.55 + 0.45 * smoothstep(1.0, 3.5, field));
        col += acid(t * 0.03 + 0.2) * rim * 0.22;
        return col * 0.85;
    }

    // Fractal: a flight through an endlessly repeating folded space.
    static float fractalField(float3 p, float sharp, thread float &trap) {
        float scale = 1.0;
        trap = 10.0;
        for (int i = 0; i < 6; i++) {
            p = -1.0 + 2.0 * fract(0.5 * p + 0.5);       // repeat space
            float r2 = dot(p, p);
            trap = min(trap, r2);
            float k = sharp / r2;                        // and turn each cell inside out
            p *= k;
            scale *= k;
        }
        return 0.25 * abs(p.y) / scale;
    }

    static float3 fractal(float2 p, float t) {
        float sharp = 1.12 + 0.1 * sin(t * 0.13);
        float3 ro = float3(0.52 * sin(t * 0.11), 0.4 + 0.25 * sin(t * 0.07), t * 0.16);
        float3 rd = normalize(float3(spin(p, t * 0.05), 1.3));
        float3 col = float3(0.0);
        float dist = 0.0;
        float trap = 0.0;
        for (int i = 0; i < 46; i++) {
            float3 pos = ro + rd * dist;
            float d = fractalField(pos, sharp, trap);
            float near = 0.011 / (0.022 + d * 5.0);     // a floor on the distance keeps close surfaces from burning out to white
            col += acid(trap * 0.9 + pos.z * 0.2 + t * 0.04) * near * exp(-dist * 1.1);
            dist += max(d * 0.85, 0.0025);
            if (dist > 3.2) break;
        }
        return col * 0.55;
    }

    // Metatron's cube: thirteen circles, and a line from every centre to every other.
    // `size` is how large this copy is drawn, so its lines keep the same weight on screen at any size.
    static float3 metatronAt(float2 q, float size, float t) {
        float R = 0.3;
        float2 centres[13];
        centres[0] = float2(0.0);
        for (int i = 0; i < 6; i++) {
            float a = 1.0472 * float(i) + 0.5236;
            centres[1 + i] = R * float2(cos(a), sin(a));
            centres[7 + i] = 2.0 * R * float2(cos(a), sin(a));
        }
        float3 col = float3(0.0);
        // The lines: the long ones dimmer, so the star in the middle reads first.
        for (int i = 1; i < 13; i++) {
            for (int j = 0; j < i; j++) {
                float len = length(centres[i] - centres[j]);
                float d = segment(q, centres[i], centres[j]) * size;
                col += dusk(len * 0.9 + t * 0.04) * 0.0016 / (d + 0.0035) * (1.15 - 0.45 * len);
            }
        }
        // The circles, each lighting in turn.
        for (int i = 0; i < 13; i++) {
            float d = abs(length(q - centres[i]) - R * 0.5) * size;
            float lit = 0.6 + 0.4 * sin(t * 0.9 - float(i) * 0.48);
            col += acid(float(i) * 0.077 + t * 0.03) * 0.0034 / (d + 0.004) * lit;
        }
        return col;
    }

    // A dive into Metatron's cube: inside each one is another, a third the size and turned a twelfth
    // of a circle, and the fall through them never ends. Each copy grows from a point at the centre
    // until its lines sweep past the edges of the picture.
    static float3 metatron(float2 p, float t) {
        float ratio = 3.4;
        float fall = fract(t * 0.085);
        float3 col = float3(0.0);
        for (int i = 0; i < 4; i++) {
            float depth = fall + float(i) - 1.6;                 // -1.6 small and far ... 2.4 huge and passing
            float size = pow(ratio, depth);
            float2 q = spin(p, t * 0.03 + (fall + float(i)) * 0.5236) / size;
            // Each copy fades in as it arrives from the centre and out as it passes by.
            float present = smoothstep(-1.6, -0.9, depth) * smoothstep(2.4, 1.3, depth);
            if (present < 0.02) continue;                        // a copy too faint to see is not worth its ninety lines
            col += metatronAt(q, size, t) * present;
        }
        // The point everything comes out of.
        col += dusk(t * 0.05) * 0.006 / (dot(p, p) * 9.0 + 0.03);
        return col * 0.75;
    }

    // The torus's track is not flat: it rises and dips round the ring, and the hills themselves
    // drift, so the ride is never the same twice.
    static float trackHeight(float around, float t) {
        return 0.24 * sin(2.0 * around + t * 0.17) + 0.11 * sin(5.0 * around - t * 0.26);
    }

    // Inside a torus, as a roller coaster: a flight along the hollow of the ring, over its hills and
    // dips, surging and slowing, while the whole thing rolls round us as if the ring were tumbling
    // about its centre. The wall flows round and along itself.
    static float3 torus(float2 p, float t) {
        float tube = 0.5;
        // Where we are round the ring. The speed surges and eases but never reverses.
        float along = t * 0.24 + 0.5 * sin(t * 0.31) + 0.28 * sin(t * 0.17 + 1.0);
        float height = trackHeight(along, t);
        float slope = 0.48 * cos(2.0 * along + t * 0.17) + 0.55 * cos(5.0 * along - t * 0.26);   // how steeply the track climbs here
        float3 up = float3(0.0, 1.0, 0.0);
        float3 ahead = normalize(float3(-sin(along), slope, cos(along)));    // nose up on the climbs, down on the drops
        float3 above = normalize(up - ahead * dot(up, ahead));
        float3 side = cross(above, ahead);
        // The tumble: several slow turns of different lengths added together, so it has no pattern
        // you can learn. Now and then they line up and it goes right over.
        float roll = 1.5 * sin(t * 0.23) + 0.95 * sin(t * 0.41 + 2.0) + 0.6 * sin(t * 0.13 + 4.0);
        float2 v = spin(p, roll);
        // We swing wide in the tube as it rolls, and look into the turn.
        float3 ro = float3(cos(along), height, sin(along)) + side * (0.2 * sin(roll * 0.8)) + above * (0.16 * cos(t * 0.29));
        float3 rd = normalize(ahead * 0.85 + side * (v.x + 0.3 * sin(t * 0.27)) + above * (v.y + 0.22 * sin(t * 0.36 + 1.0)));

        // Find the wall first, with a march that only measures distance, and work out the pattern once,
        // where the ray lands. Doing the pattern at every step, as the first version did, cost about
        // ten times as much and made the whole app drag.
        float dist = 0.0;
        float3 pos = ro;
        for (int i = 0; i < 30; i++) {
            pos = ro + rd * dist;
            float a = atan2(pos.z, pos.x);
            float wall = tube - length(float2(length(pos.xz) - 1.0, pos.y - trackHeight(a, t)));
            if (wall < 0.003) break;
            dist += wall * 0.7;                                    // shorter steps: the hills make the distance approximate
            if (dist > 4.5) break;
        }
        float ring = length(pos.xz) - 1.0;
        float around = atan2(pos.z, pos.x);
        float through = atan2(pos.y - trackHeight(around, t), ring);
        float bands = smoothstep(0.2, 1.0, sin(around * 14.0 - t * 1.4) * sin(through * 6.0 + around * 3.0 + t * 0.7));
        float ribs = smoothstep(0.75, 1.0, sin(around * 28.0 - t * 2.2));
        float lines = smoothstep(0.9, 1.0, sin(through * 12.0 + t * 0.5));
        float3 col = acid(around * 0.32 + through * 0.08 + t * 0.03) * (0.1 + 0.75 * bands + 0.6 * ribs + 0.35 * lines);
        col *= exp(-dist * 0.75);                                  // the far bend sinks into the dark
        col += dusk(t * 0.04 + around * 0.2) * 0.25 * (1.0 - exp(-dist * 0.35)) * exp(-dist * 0.5);   // a haze in the distance
        return col * 1.5;
    }

    // Space: nothing but stars coming at you. `travel` is how far we have gone and `speed` how fast
    // we are going now (0...1): as it rises the stars stretch into streaks pointing away from the centre.
    static float3 space(float2 p, float travel, float speed) {
        float3 col = float3(0.0);
        float2 out = normalize(p + 0.00001);
        float2 across = float2(-out.y, out.x);
        for (int i = 0; i < 20; i++) {
            float fi = float(i);
            float z = fract(fi / 20.0 + travel);                  // 0 far away ... 1 passing us
            float size = mix(0.12, 5.5, z * z);                   // near layers are spread wide
            float2 q = p / size * 1.15 + float2(fi * 17.31, fi * 9.17);
            float2 cell = floor(q);
            float2 h = hash2(cell + fi * 3.7);
            if (h.x > 0.3) continue;                              // most cells are empty: space is mostly dark
            float2 star = (fract(q) - 0.5 - (hash2(cell + 11.3 + fi) - 0.5) * 0.7) * size / 1.15;
            // Stretched along the line from the centre, more the faster we go and the nearer the star.
            float along = dot(star, out) / (1.0 + speed * 17.0 * z);    // longer than this and a streak is cut off at its cell's edge
            float d2 = along * along + dot(star, across) * dot(star, across);
            float fade = smoothstep(0.0, 0.12, z) * smoothstep(1.0, 0.8, z);
            float3 tint = mix(float3(1.0), 0.6 + 0.4 * acid(h.y), 0.45 + 0.4 * speed);
            col += tint * fade * (0.2 + 0.8 * z) * 0.00006 * (1.0 + speed * 0.8) / (d2 + 0.000014);
        }
        // At speed the far end of the journey starts to glow.
        col += float3(0.55, 0.7, 1.0) * speed * speed * 0.014 / (dot(p, p) * 5.0 + 0.04);
        return col;
    }

    // Ripples: rings spreading from wandering points and crossing each other, like rain on a pool.
    static float3 ripples(float2 p, float t) {
        float v = 0.0;
        float2 lean = float2(0.0);
        for (int i = 0; i < 4; i++) {
            float fi = float(i);
            float2 c = 0.62 * float2(sin(t * 0.21 + fi * 1.7), cos(t * 0.17 + fi * 2.3));
            float d = length(p - c);
            float w = sin(d * 21.0 - t * 2.3 + fi) / (1.0 + d * 2.2);
            v += w;
            lean += normalize(p - c + 0.0001) * w;
        }
        float crest = smoothstep(0.15, 1.1, v);
        float3 col = acid(v * 0.16 + length(lean) * 0.12 + t * 0.03) * (0.12 + 0.88 * crest);
        col += dusk(t * 0.05 + v * 0.2) * 0.05 / (abs(v) + 0.07);     // a bright line where the waves cancel
        return col * 0.8;
    }

    // The running order climbs from silence to full intensity:
    //   0 the dark  1 lava  2 flower  3 metatron  4 mycelium  5 ripples  6 space  7 spiral  8 torus
    //   9 mandala  10 tunnel  11 fractal  12 flight
    static float3 scene(int index, float2 p, float t, float travel, float speed) {
        if (index == 0) return worm(p, t);
        if (index == 1) return lava(p, t);
        if (index == 2) return flower(p, t);
        if (index == 3) return metatron(p, t);
        if (index == 4) return web(p, t);
        if (index == 5) return ripples(p, t);
        if (index == 6) return space(p, travel, speed);
        if (index == 7) return spiral(p, t);
        if (index == 8) return torus(p, t);
        if (index == 9) return mandala(p, t);
        if (index == 10) return tunnel(p, t);
        if (index == 11) return fractal(p, t);
        return flight(p, t);
    }

    // The form laid over each one when things are intense enough. Never one of the costly 3D ones.
    static int partnerOf(int index) {
        // Metatron's cube is never the second form: its thin straight lines look like a glitch over anything else.
        const int table[13] = { 0, 2, 1, 2, 5, 4, 4, 4, 5, 7, 9, 5, 5 };
        return table[clamp(index, 0, 12)];
    }

    static float band(Uniforms u, int i) {
        float4 v = i < 4 ? u.s0 : (i < 8 ? u.s1 : (i < 12 ? u.s2 : u.s3));
        return v[i & 3];
    }

    // The strength of the spectrum at a point along it (0 bass ... 1 treble), smoothed between bands.
    static float spectrumAt(Uniforms u, float x) {
        float f = clamp(x, 0.0, 1.0) * 15.0;
        int i = int(f);
        return mix(band(u, i), band(u, min(15, i + 1)), fract(f));
    }

    // The sound itself, drawn as a ring of bars: bass at the top, treble at the bottom, mirrored left and right.
    static float3 spectrumRing(Uniforms u, float2 p, float t) {
        float r = length(p);
        float a = abs(atan2(p.x, p.y)) / 3.14159;               // 0 at the top, 1 at the bottom
        float slot = a * 16.0;
        int i = min(15, int(slot));
        float v = band(u, i);
        float inSlot = smoothstep(0.34, 0.2, abs(fract(slot) - 0.5));     // slim bars with air between them
        float inner = 0.84, outer = inner + 0.012 + v * 0.15;
        float bar = smoothstep(inner - 0.006, inner, r) * smoothstep(outer + 0.006, outer, r);
        return acid(float(i) / 16.0 + t * 0.04) * bar * inSlot * (0.35 + 0.65 * v);
    }

    static float hash1(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }

    // The opening: the window as it was, going wrong. First each character trembles and swells by
    // itself, then the colours come apart, then the whole page swims, twists and is drawn into the centre.
    static float3 melt(texture2d<float> page, float2 uv, float2 res, float k, float t) {
        constexpr sampler smp(filter::linear, address::clamp_to_edge);
        float shake = k * k;
        float2 cellSize = float2(18.0, 36.0) / res;                  // about one character
        float2 cell = floor(uv / cellSize);
        float2 inCell = uv / cellSize - cell - 0.5;
        float h = hash1(cell);
        float tick = floor(t * 14.0);
        float2 jitter = (float2(hash1(cell + tick), hash1(cell.yx + tick + 7.0)) - 0.5) * shake * 1.1;
        float swell = 1.0 + sin(t * 9.0 + h * 40.0) * shake * 0.85;
        float2 q = (cell + 0.5 + (inCell + jitter) / swell) * cellSize;

        float aspect = res.x / res.y;
        float2 c = q - 0.5;
        c.x *= aspect;
        float r = length(c);
        float deep = k * k * k;
        c = spin(c, deep * 5.5 * (1.25 - r)) * (1.0 + deep * 1.6);    // twist, and fall inward
        c.x /= aspect;
        q = c + 0.5;
        q += shake * 0.022 * float2(sin(q.y * 38.0 + t * 6.0), cos(q.x * 31.0 - t * 5.0));

        float split = shake * 0.014;
        float3 col = float3(page.sample(smp, q + float2(split, 0.0)).r, page.sample(smp, q).g, page.sample(smp, q - float2(split, 0.0)).b);
        float inside = step(0.0, q.x) * step(q.x, 1.0) * step(0.0, q.y) * step(q.y, 1.0);
        col = turnHue(col * inside, shake * 0.85 + sin(t * 3.0) * shake * 0.12);
        return col * (1.0 + shake * 0.9);                             // the letters start to glow
    }

    // Forms where the middle of the picture is far away (a tunnel, a dive, stars): the spectrum is
    // laid across these the other way round.
    static float deepness(int form) { return (form >= 10 || form == 7 || form == 8 || form == 3 || form == 6) ? 1.0 : 0.0; }
    // How much of a second form each one takes over it. The forms that already fill the picture
    // (Space, the torus, the fractal, the flight) take none: anything laid over them reads as a fault.
    static float layering(int form) { return (form == 6 || form == 8 || form >= 11) ? 0.0 : 0.55; }

    fragment float4 trip_fragment(Raster in [[stage_in]], constant Uniforms &u [[buffer(0)]], texture2d<float> page [[texture(0)]],
                                  texture2d<float> last [[texture(1)]]) {
        float t = u.a.x;
        float energy = u.a.w;
        float bass = u.d.y, treble = u.d.z;
        float2 res = u.b.xy;
        float2 p0 = (in.uv * 2.0 - 1.0) * float2(res.x / res.y, 1.0);
        // The forms are composed for a wide picture. In a squarer window they are drawn smaller,
        // so that what fits across a wide one still fits across this one.
        p0 *= max(1.0, 1.55 / (res.x / res.y));

        int showing = int(u.c.z), coming = int(u.c.w);
        float cut = smoothstep(0.0, 1.0, u.d.x);
        // How much of the picture is the worm in the dark: it keeps its yellow and its stillness.
        float dark = (showing == 0 ? 1.0 - cut : 0.0) + (coming == 0 ? cut : 0.0);
        float lit = 1.0 - dark;

        // The spectrum, laid across the picture two ways. Outward from the centre: bass in the middle,
        // treble at the edge (the other way round in the forms with depth, where the middle is far away).
        // And round it: bass at the top, treble at the bottom, the same on both sides.
        float react = u.e.w * lit;
        float r0 = length(p0);
        // Everything that differs from form to form is blended across a change, never switched: a
        // switch half-way through shows as a jump.
        float deep = mix(deepness(showing), deepness(coming), cut);
        float along = clamp(r0 / 1.15, 0.0, 1.0);
        float ringLevel = mix(spectrumAt(u, along), spectrumAt(u, 1.0 - along), deep);
        float sideLevel = spectrumAt(u, abs(atan2(p0.x, p0.y)) / 3.14159);

        // The beat and the bass move the picture's size, never its brightness. Each band also pushes
        // and pulls its own part of the picture, so the form itself bulges with the music.
        // All of it is kept gentle: the picture leans with the music, it does not jolt on every beat.
        float2 p = p0 * (1.0 - (0.008 * u.a.z + 0.02 * bass) * (0.3 + energy) * lit);
        p *= 1.0 - react * (0.05 * (ringLevel - 0.35) + 0.03 * (sideLevel - 0.35));
        p += u.b.z * (0.25 + energy + bass * 0.3) * lit * float2(sin(p.y * 3.7 + t * 0.9), cos(p.x * 3.1 - t * 0.7));

        // Changing form is a passage, not a dissolve. The new form opens at the centre and grows until
        // it has swallowed the old one, which rushes outward past us as if we flew through it. Falling
        // into the dark runs the other way: the dark closes in from the edges.
        float3 col;
        float passage = 0.0;
        if (cut <= 0.0) {
            col = scene(showing, p, t, u.f.w, u.g.x);
        } else {
            bool closing = coming == 0;
            float opened = (closing ? 1.0 - cut : cut) * 2.5;             // radius of the opening; the corners are at about 2
            float edge = 0.3 + 0.25 * energy;
            float outside = smoothstep(opened - edge, opened, r0);       // 1 beyond the opening
            // What we are leaving streams outward; what we are entering starts small and settles.
            float2 leaving = p * (1.0 - 0.3 * cut);
            float2 entering = p * (1.0 + 0.5 * (1.0 - cut));
            float3 from = scene(showing, closing ? p : leaving, t, u.f.w, u.g.x);
            float3 to = scene(coming, closing ? p : entering, t, u.f.w, u.g.x);
            col = closing ? mix(to, from, 1.0 - outside) : mix(to, from, outside);
            // A rim of light on the opening, rising and falling over the change.
            passage = sin(3.14159 * cut);
            col += acid(t * 0.05 + r0 * 0.3) * passage * 0.05 / (abs(r0 - opened) + 0.06) * (1.0 - dark * 0.5);
        }

        // Forms mix as it builds: a second one, folded and turning the other way, laid over the first.
        // It belongs to one form or the other, so across a change it fades out and back in.
        float amount = cut < 0.5 ? layering(showing) * (1.0 - 2.0 * cut) : layering(coming) * (2.0 * cut - 1.0);
        float blend = smoothstep(0.5, 0.95, energy) * amount * lit;
        if (blend > 0.01) {
            float2 q = fold(spin(p, -t * 0.08), 6.0) * 1.25;
            col += scene(partnerOf(cut < 0.5 ? showing : coming), q, t * 0.8 + 11.0, u.f.w, u.g.x) * blend;
        }
        // Each part of the picture is as bright as its band is loud. The change follows the sound's own
        // smoothed level, so it swells and fades; it does not flash.
        col *= mix(1.0, 0.5 + 1.05 * ringLevel, react * 0.8);
        // Treble puts a fine shimmer on whatever is already bright.
        col *= 1.0 + treble * 0.2 * lit * (0.5 + 0.5 * sin(dot(p, float2(43.0, 57.0)) + t * 7.0));   // kept faint: stronger, it reads as stripes
        col += spectrumRing(u, p0, t) * u.d.w * lit;

        col *= mix(1.0, u.b.w * (0.45 + 0.75 * energy), lit);
        float3 turned = turnHue(col, u.c.x);
        float grey = dot(max(turned, 0.0), float3(0.299, 0.587, 0.114));
        turned = max(mix(float3(grey), turned, u.c.y), 0.0);
        col = mix(turned, col, dark);

        col = 1.0 - exp(-col * 1.35);                                 // soft roll-off instead of clipping
        col = pow(col, float3(0.92));
        float vignette = smoothstep(1.9, 0.35, length(p0));
        col *= 0.35 + 0.65 * vignette;

        // Feedback: this frame is laid over the last one, which has drifted outward, turned a little
        // and faded. Bright things leave trails that flow, and nothing is ever drawn from nothing.
        {
            constexpr sampler smp(filter::linear, address::clamp_to_edge);
            float aspect = res.x / res.y;
            float2 c = (in.uv - 0.5) * float2(aspect, 1.0);
            c = spin(c, u.f.z) * (1.0 - u.f.y);
            c += 0.0018 * float2(sin(c.y * 9.0 + u.e.z * 0.7), cos(c.x * 8.0 - u.e.z * 0.6));
            float2 back = c / float2(aspect, 1.0) + 0.5;
            float3 before = last.sample(smp, float2(back.x, 1.0 - back.y)).rgb * 0.955;
            col = mix(col, max(col, before), u.f.x);
        }
        if (u.e.y > 0.5 && u.e.x < 1.0) {
            float k = u.e.x;
            float3 before = melt(page, float2(in.uv.x, 1.0 - in.uv.y), res, k, u.e.z);
            float through = smoothstep(0.4, 1.0, k);
            col = mix(before, col + before * (1.0 - through) * 0.7, through);
        }
        return float4(col, 1.0);
    }

    // The second step: the finished picture goes to the screen, faded in or out as a whole.
    fragment float4 trip_show(Raster in [[stage_in]], constant float4 &fade [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler smp(filter::linear, address::clamp_to_edge);
        return float4(picture.sample(smp, float2(in.uv.x, 1.0 - in.uv.y)).rgb * fade.x, 1.0);
    }
    """
}

/// Draws the trip with Metal, on screen or into a still image, and decides what it shows:
/// which form, how intense, in which colours, moving to what.
final class TripRenderer: NSObject, MTKViewDelegate {
    private struct Uniforms {
        var a: SIMD4<Float>
        var b: SIMD4<Float>
        var c: SIMD4<Float>
        var d: SIMD4<Float>
        var e: SIMD4<Float>
        var f: SIMD4<Float>
        var g: SIMD4<Float>
        var s0: SIMD4<Float>
        var s1: SIMD4<Float>
        var s2: SIMD4<Float>
        var s3: SIMD4<Float>
    }

    /// Everything one frame is drawn from.
    struct Frame {
        var time: Float = 0
        var showing = 1
        var coming = 1
        var cut: Float = 0
        var energy: Float = 0.5
        var hue: Float = 0
        var saturation: Float = 1
        var level: Float = 0.5
        var swell: Float = 0
        var bass: Float = 0
        var treble: Float = 0
        var bands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
        var spectrum: Float = 0
        /// 0...1 through the opening melt; 1 when it is over or there was no picture to melt.
        var intro: Float = 1
        var introTime: Float = 0
        /// 0...1: how strongly the forms follow the spectrum. Zero unless sound is being heard.
        var reactive: Float = 0
        /// How much of the last frame is kept, how fast it drifts outward and how fast it turns.
        var trail: Float = 0.5
        var drift: Float = 0.012
        var twist: Float = 0.003
        /// Space: how far it has travelled, and how fast it is going (0...1).
        var travel: Float = 0
        var speed: Float = 0
    }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let showPipeline: MTLRenderPipelineState
    /// Two pictures, used in turn: each frame is drawn into one while reading the other.
    private var pictures: [MTLTexture] = []
    private var latest = 0
    var session = TripSession(start: Date())
    var control: TripControl?
    var audio: AudioTap?

    private var frame = Frame(showing: 0, coming: 0)
    private var director = TripDirector()
    private var cut = TripCut(showing: 0)
    private var lastFrame: Date?
    private var song: String?
    private var beatsSeen = 0
    private var swell: Float = 0
    /// How long Space has been the form on screen.
    private var spaceSeconds: Float = 0
    /// How long the window takes to melt into the trip.
    static let introSeconds: TimeInterval = 3.4
    /// The window as it was, or a single black pixel when there is nothing to melt.
    private var page: MTLTexture?
    private var hasPage = false
    /// When the first frame was actually drawn: the opening is timed from here, so a slow start cannot eat it.
    private var firstDrawn: Date?
    /// Set when the view has gone, so a listener that arrives late is turned straight off.
    var closed = false

    /// Gives the renderer the picture the trip opens on.
    func setPage(_ image: CGImage?) {
        guard let image else { return }
        // Redrawn into plain 8-bit pixels first: whatever format the picture arrived in, this one always uploads.
        let width = min(image.width, 4096), height = min(image.height, 4096)
        guard width > 0, height > 0 else { return }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return false }
            context.setFillColor(CGColor(red: 0.078, green: 0.043, blue: 0.18, alpha: 1))     // the app's night indigo, behind anything see-through
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        guard drawn, let texture = device.makeTexture(descriptor: descriptor) else {
            NSLog("Sundown: the trip could not use the window picture")
            return
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
        page = texture
        hasPage = true
    }

    /// The compiled shader, shared by every trip. Compiling takes a noticeable moment, so it is
    /// done once, ahead of time, and never while a trip is trying to start.
    private static let compiled: (device: MTLDevice, pipeline: MTLRenderPipelineState, show: MTLRenderPipelineState)? = {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            let library = try device.makeLibrary(source: TripShader.source, options: nil)
            // The picture is built in a high-precision texture, so a fading trail really reaches black.
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "trip_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "trip_fragment")
            descriptor.colorAttachments[0].pixelFormat = .rgba16Float
            let show = MTLRenderPipelineDescriptor()
            show.vertexFunction = library.makeFunction(name: "trip_vertex")
            show.fragmentFunction = library.makeFunction(name: "trip_show")
            show.colorAttachments[0].pixelFormat = .bgra8Unorm
            return (device, try device.makeRenderPipelineState(descriptor: descriptor), try device.makeRenderPipelineState(descriptor: show))
        } catch {
            NSLog("Sundown: the trip shader did not compile: \(error)")
            return nil
        }
    }()

    /// Compiles the shader in the background so the first trip starts at once.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async { _ = compiled }
    }

    override init() { fatalError("use TripRenderer.make()") }

    static func make() -> TripRenderer? {
        guard let compiled, let queue = compiled.device.makeCommandQueue() else { return nil }
        return TripRenderer(device: compiled.device, pipeline: compiled.pipeline, show: compiled.show, queue: queue)
    }

    private init(device: MTLDevice, pipeline: MTLRenderPipelineState, show: MTLRenderPipelineState, queue: MTLCommandQueue) {
        self.pipeline = pipeline
        self.showPipeline = show
        self.device = device
        self.queue = queue
        super.init()
        let blank = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        page = device.makeTexture(descriptor: blank)
    }

    /// How visible the trip is at a moment: it eases in at the start and out once told to end.
    static func fade(_ session: TripSession, at now: Date) -> Float {
        var fade = min(1, now.timeIntervalSince(session.start) / TripSession.fadeIn)
        if let ending = session.ending {
            fade = min(fade, max(0, 1 - now.timeIntervalSince(ending) / TripSession.fadeOut))
        }
        return Float(max(0, fade))
    }

    /// Makes the two working pictures, at the size being drawn (within reason), cleared to black.
    private func preparePictures(for size: CGSize) -> Bool {
        let longest = max(size.width, size.height)
        // Drawn no larger than this and stretched to the window: on a Retina display that is under
        // half the pixels, which matters more than anything else for speed, and the trails hide it.
        let shrink = longest > 1700 ? 1700 / longest : 1
        let width = max(1, Int(size.width * shrink)), height = max(1, Int(size.height * shrink))
        if pictures.count == 2, pictures[0].width == width, pictures[0].height == height { return true }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        pictures = (0..<2).compactMap { _ in device.makeTexture(descriptor: descriptor) }
        guard pictures.count == 2, let buffer = queue.makeCommandBuffer() else { return false }
        for picture in pictures {
            let clear = MTLRenderPassDescriptor()
            clear.colorAttachments[0].texture = picture
            clear.colorAttachments[0].loadAction = .clear
            clear.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            clear.colorAttachments[0].storeAction = .store
            buffer.makeRenderCommandEncoder(descriptor: clear)?.endEncoding()
        }
        buffer.commit()
        return true
    }

    /// Draws one frame: first the picture, built on the last one; then that picture onto `pass`'s target.
    private func encode(into pass: MTLRenderPassDescriptor, buffer: MTLCommandBuffer, frame: Frame, fade: Float, size: CGSize) {
        guard preparePictures(for: size) else { return }
        func four(_ from: Int) -> SIMD4<Float> { SIMD4(frame.bands[from], frame.bands[from + 1], frame.bands[from + 2], frame.bands[from + 3]) }
        var uniforms = Uniforms(a: SIMD4(frame.time, fade, frame.swell, frame.energy),
                                b: SIMD4(Float(size.width), Float(size.height), 0.014 + 0.02 * frame.level, 0.82 + 0.3 * frame.level),
                                c: SIMD4(frame.hue, frame.saturation, Float(frame.showing), Float(frame.coming)),
                                d: SIMD4(frame.cut, frame.bass, frame.treble, frame.spectrum),
                                e: SIMD4(frame.intro, hasPage ? 1 : 0, frame.introTime, frame.reactive),
                                f: SIMD4(frame.trail, frame.drift, frame.twist, frame.travel),
                                g: SIMD4(frame.speed, 0, 0, 0),
                                s0: four(0), s1: four(4), s2: four(8), s3: four(12))
        let target = 1 - latest
        let build = MTLRenderPassDescriptor()
        build.colorAttachments[0].texture = pictures[target]
        build.colorAttachments[0].loadAction = .dontCare
        build.colorAttachments[0].storeAction = .store
        if let encoder = buffer.makeRenderCommandEncoder(descriptor: build) {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(page, index: 0)
            encoder.setFragmentTexture(pictures[latest], index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        latest = target
        var fading = SIMD4<Float>(fade, 0, 0, 0)
        if let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) {
            encoder.setRenderPipelineState(showPipeline)
            encoder.setFragmentBytes(&fading, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setFragmentTexture(pictures[latest], index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer() else { return }
        let now = Date()
        direct(at: now)
        // With a picture to melt there is nothing to fade in from: the trip starts as the window itself.
        var fade = Self.fade(TripSession(start: firstDrawn ?? now, ending: session.ending), at: now)
        if hasPage, session.ending == nil { fade = 1 }
        encode(into: pass, buffer: buffer, frame: frame, fade: fade, size: view.drawableSize)
        buffer.present(drawable)
        buffer.commit()
    }

    /// Works out this frame: listens, follows the radio, lets the director choose the form,
    /// and eases every value so nothing jumps.
    private func direct(at now: Date) {
        let dt = Float(min(0.1, lastFrame.map { now.timeIntervalSince($0) } ?? 0))
        lastFrame = now
        if firstDrawn == nil { firstDrawn = now }
        let since = now.timeIntervalSince(firstDrawn ?? now)
        let ease = min(1, dt * 1.2)
        frame.intro = hasPage ? Float(min(1, since / Self.introSeconds)) : 1
        frame.introTime = Float(since)
        let radio = RadioModel.shared
        let playing = radio.now
        let heard = audio?.levels
        // Trust the sound once any has been heard. Until then (no permission, or nothing playing)
        // the forms run on a clock.
        let listening = heard?.heard == true
        let silent = listening && (heard?.silentFor ?? 0) > 2.5

        // The person's own choices come first.
        if let control {
            director.locked = control.locked
            for step in control.pendingSkips { director.skip(step, at: since) }
            control.pendingSkips.removeAll()
        }

        // A new song: its colours ease in, and it cuts to its own form.
        let key = playing.track.map { Soundtrack.key(title: $0, artist: playing.artist) }
        if let title = playing.track, let key {
            let look = TripLink.signature(title: title, artist: playing.artist)
            if song == nil {
                frame.hue = Float(look.hue)
                frame.saturation = Float(look.saturation)
            } else {
                frame.hue += Float(TripLink.hueStep(from: Double(frame.hue), to: look.hue)) * ease * 0.6
                frame.hue -= floorf(frame.hue)
                frame.saturation += (Float(look.saturation) - frame.saturation) * ease
                if key != song { director.songChanged(to: look.scene + 1, at: since) }
            }
            song = key
        }

        director.update(at: since, loudness: listening ? Double(heard?.loudness ?? 0) : nil, silent: silent)

        // Move to the director's form. One change at a time; see `TripCut`.
        cut.update(target: director.scene, dt: Double(dt))
        frame.showing = cut.showing
        frame.coming = cut.coming
        frame.cut = Float(cut.progress)

        // How far through the song, for a slow build over its length.
        let level = Float(TripLink.level(position: radio.position(at: now), duration: playing.duration))
        frame.level += (level - frame.level) * ease

        if listening, let heard {
            // The music is in charge: loudness is the energy, bass and treble move the picture.
            frame.energy += (max(0.12, heard.volume) - frame.energy) * min(1, dt * 3)
            // Bass, treble and the bands are followed with a little lag, so a kick drum is a lean, not a jolt.
            frame.bass += (heard.bass - frame.bass) * min(1, dt * 5)
            frame.treble += (heard.treble - frame.treble) * min(1, dt * 6)
            let follow = min(1, dt * 7)
            frame.bands = zip(frame.bands, heard.bands).map { $0 + ($1 - $0) * follow }
            frame.reactive += ((silent ? 0 : 1) - frame.reactive) * ease
            // The ring of bars is an extra, shown only when the person turns it on.
            frame.spectrum += ((silent || control?.showsSpectrum != true ? 0 : 0.6) - frame.spectrum) * ease
            if heard.beats != beatsSeen {
                beatsSeen = heard.beats
                swell = 1
            }
            swell *= powf(0.03, dt)                                    // a beat's swell takes about half a second to pass
            frame.swell += (swell - frame.swell) * min(1, dt * 9)      // and rises softly, not at once
        } else {
            // No sound to go by: each form has its own intensity, and a steady 140 beats a minute while music plays.
            let target = TripShader.energy[cut.shown]
            frame.energy += (target - frame.energy) * ease
            frame.bass *= 1 - ease
            frame.treble *= 1 - ease
            frame.spectrum *= 1 - ease
            frame.reactive *= 1 - ease
            let beat = frame.time * 140 / 60
            let clockSwell = TripLink.pulses(playing.state) ? powf(1 - (beat - floorf(beat)), 2) * (0.7 + 0.6 * frame.level) : 0
            frame.swell += (clockSwell - frame.swell) * min(1, dt * 9)
        }
        // Trails: each form keeps its own share of the last frame. The bass pushes the old picture
        // outward a little faster, so trails stream away from the centre on a kick.
        let shown = cut.shown
        frame.trail += (TripShader.trail[min(TripShader.trail.count - 1, max(0, shown))] - frame.trail) * ease
        // During a change the old picture is thrown outward harder, which is half of the "flying through".
        let passing = Float(sin(Double.pi * cut.progress))
        frame.drift = 0.008 + 0.012 * frame.energy + 0.014 * frame.bass + 0.03 * passing
        frame.twist = 0.0025 + 0.004 * frame.energy
        // Space starts at a drift and goes faster and faster for as long as it stays on screen;
        // loud music hurries it. Leaving it, the speed falls away again.
        // Space keeps its speed while we are leaving it, so the stars do not brake as the next form opens.
        if shown == TripShader.space || (cut.cutting && cut.showing == TripShader.space) {
            spaceSeconds += dt
            let build = min(1, spaceSeconds / 24)
            frame.speed += (min(1, build * build + 0.25 * frame.energy * build) - frame.speed) * min(1, dt * 2)
        } else {
            spaceSeconds = 0
            frame.speed *= 1 - ease
        }
        frame.travel += dt * (0.035 + 1.25 * frame.speed * frame.speed)
        frame.travel -= floorf(frame.travel)
        // The picture's own clock: slow in the quiet, quick when it is loud.
        frame.time += dt * (0.8 + 0.4 * frame.level) * (0.55 + 0.65 * frame.energy)

        if let control {
            if control.scene != cut.shown { control.scene = cut.shown }
            if control.listening != listening { control.listening = listening }
        }
    }

    /// Draws one frame on top of whatever was drawn before, and returns its pixels (BGRA).
    private func pixels(_ frame: Frame, into texture: MTLTexture, size: CGSize) -> [UInt8]? {
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        encode(into: pass, buffer: buffer, frame: frame, fade: 1, size: size)
        buffer.commit()
        buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func readable(_ size: CGSize) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        return device.makeTexture(descriptor: descriptor)
    }

    private static func image(_ bytes: [UInt8], width: Int, height: Int) -> NSImage? {
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: CGSize(width: width, height: height))
    }

    /// A moment as an image, for checking the look without a window. A few frames are drawn in a row
    /// first, a sixtieth of a second apart, so the trails that feedback leaves are in the picture.
    func still(_ frame: Frame, size: CGSize, frames: Int = 36) -> NSImage? {
        guard let texture = readable(size) else { return nil }
        pictures = []       // start from black, not from whatever was drawn before
        var last: [UInt8]?
        for step in 0..<max(1, frames) {
            var moment = frame
            let back = Float(max(1, frames) - 1 - step) / 60
            moment.time = frame.time - back * (0.55 + 0.65 * frame.energy)
            moment.introTime = frame.introTime - back
            moment.travel = frame.travel - back * (0.035 + 1.25 * frame.speed * frame.speed)
            last = pixels(moment, into: texture, size: size)
        }
        return last.flatMap { Self.image($0, width: texture.width, height: texture.height) }
    }

    /// What a change from one form to another looks like, measured: how much the picture differs from
    /// one frame to the next, before, during and after the change.
    struct ChangeReport {
        var from: Int
        var to: Int
        /// The largest frame-to-frame difference while each form runs alone, 0...255 per channel on average.
        var steady: Double
        /// The largest frame-to-frame difference during the change.
        var worst: Double
        /// How far through the change that was, 0...1.
        var worstAt: Double
        /// Pictures at five moments of the change, if asked for.
        var moments: [NSImage] = []
    }

    /// Plays a change from one form to another, thirty frames a second, and measures it.
    func measureChange(from: Int, to: Int, size: CGSize = CGSize(width: 240, height: 150), pictures wanted: Bool = false) -> ChangeReport? {
        guard let texture = readable(size) else { return nil }
        pictures = []
        let dt: Float = 1.0 / 30
        var frame = Frame(time: 31, showing: from, coming: from, energy: TripShader.energy[from], trail: TripShader.trail[from])
        frame.speed = 0.7      // Space, when it is one of the two, is well under way
        var report = ChangeReport(from: from, to: to, steady: 0, worst: 0, worstAt: 0)
        var before: [UInt8]?
        func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
            var total = 0
            for index in stride(from: 0, to: a.count, by: 4) {
                total += abs(Int(a[index]) - Int(b[index])) + abs(Int(a[index + 1]) - Int(b[index + 1])) + abs(Int(a[index + 2]) - Int(b[index + 2]))
            }
            return Double(total) / Double(a.count / 4 * 3)
        }
        func advance(_ progress: Double, cutting: Bool) -> [UInt8]? {
            let ease = min(1, dt * 1.2)
            let shown = cutting ? to : frame.showing
            frame.cut = cutting ? Float(progress) : 0
            frame.coming = cutting ? to : frame.showing
            frame.energy += (TripShader.energy[shown] - frame.energy) * ease
            frame.trail += (TripShader.trail[shown] - frame.trail) * ease
            frame.drift = 0.008 + 0.012 * frame.energy + (cutting ? 0.03 * Float(sin(Double.pi * progress)) : 0)
            frame.twist = 0.0025 + 0.004 * frame.energy
            frame.time += dt * 0.9 * (0.55 + 0.65 * frame.energy)
            frame.travel += dt * (0.035 + 1.25 * frame.speed * frame.speed)
            frame.travel -= floorf(frame.travel)
            return pixels(frame, into: texture, size: size)
        }
        // The first form alone, long enough for its trails to build; the last second sets the baseline.
        for step in 0..<75 {
            guard let now = advance(0, cutting: false) else { return nil }
            if step >= 45, let before { report.steady = max(report.steady, difference(before, now)) }
            before = now
        }
        // The change.
        let steps = Int(TripCut.seconds / Double(dt))
        for step in 1...steps {
            let progress = Double(step) / Double(steps)
            guard let now = advance(progress, cutting: true) else { return nil }
            if let before {
                let d = difference(before, now)
                if d > report.worst { (report.worst, report.worstAt) = (d, progress) }
            }
            before = now
            if wanted, [0.15, 0.35, 0.55, 0.75, 0.95].contains(where: { abs($0 - progress) < 0.5 / Double(steps) }),
               let image = Self.image(now, width: texture.width, height: texture.height) {
                report.moments.append(image)
            }
        }
        // The second form alone, including the frame where the change hands over to it.
        frame.showing = to
        for step in 0..<45 {
            guard let now = advance(0, cutting: false) else { return nil }
            if let before {
                let d = difference(before, now)
                if step == 0 { if d > report.worst { (report.worst, report.worstAt) = (d, 1) } } else if step >= 15 { report.steady = max(report.steady, d) }
            }
            before = now
        }
        return report
    }
}

/// The Metal view inside SwiftUI.
private struct TripCanvas: NSViewRepresentable {
    var session: TripSession
    var control: TripControl

    func makeCoordinator() -> TripRenderer? {
        let renderer = TripRenderer.make()
        renderer?.control = control
        renderer?.setPage(control.snapshot)
        // Listening happens only if the person said yes to it, starts with the trip and stops with it.
        // Setting it up can take a moment (and macOS may stop to ask permission), so it happens
        // off to the side while the picture is already moving.
        if Prefs.tripFollowsSound == true, let renderer {
            DispatchQueue.global(qos: .userInitiated).async { [weak renderer] in
                let tap = AudioTap()
                let started = tap.start()
                DispatchQueue.main.async {
                    guard started, let renderer, !renderer.closed else {
                        tap.stop()
                        return
                    }
                    renderer.audio = tap
                }
            }
        }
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

    static func dismantleNSView(_ view: MTKView, coordinator: TripRenderer?) {
        view.delegate = nil
        coordinator?.closed = true
        coordinator?.audio?.stop()
    }
}

/// The trip over the whole window: the visuals, three small controls, and one quiet line about Claude.
struct TripView: View {
    var session: TripSession
    @ObservedObject var control: TripControl
    var job: String
    var working: Bool
    var end: () -> Void
    @ObservedObject private var radio = RadioModel.shared
    /// The controls show for a few seconds after the pointer moves, then get out of the way.
    @State private var awakeUntil = Date().addingTimeInterval(5)
    @State private var now = Date()
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var menuShown: Bool { session.ending == nil && !control.menuHidden && now < awakeUntil }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            TripCanvas(session: session, control: control)
                .contentShape(Rectangle())
                .onTapGesture(perform: end)
                .onContinuousHover { phase in
                    if case .active = phase { awakeUntil = Date().addingTimeInterval(3.5) }
                }
            VStack(spacing: 7) {
                HStack(spacing: 8) {
                    plate("chevron.left", "Previous form (←)") { control.skip(-1) }
                    Button(action: control.toggleLock) {
                        HStack(spacing: 6) {
                            Image(systemName: control.locked ? "lock.fill" : "lock.open").font(.system(size: 10, weight: .heavy))
                            Text(TripControl.names[min(TripControl.names.count - 1, max(0, control.scene))])
                                .font(Theme.prose(12, bold: true)).lineLimit(1)
                        }
                        .foregroundStyle(control.locked ? Theme.ink : Theme.text)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Capsule().fill(control.locked ? Theme.yellow : Color.white.opacity(0.14)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).focusEffectDisabled()
                    .help(control.locked ? "Locked on this form. Click or press L to let it change again." : "Click or press L to stay on this form.")
                    .accessibilityLabel(control.locked ? "Unlock the form" : "Lock on this form")
                    plate("chevron.right", "Next form (→ or Space)") { control.skip(1) }
                }
                Text(working ? job : "Claude is idle").font(Theme.mono(11, weight: .bold)).foregroundStyle(Theme.text.opacity(0.75))
                    .lineLimit(1).truncationMode(.middle)
                if radio.isPlaying, let song = radio.now.line {
                    Text("♪ \(song)").font(Theme.prose(11, bold: true)).foregroundStyle(Theme.yellow.opacity(0.85)).lineLimit(1)
                }
                Text((control.listening ? "Moving with the sound: measured live, nothing recorded."
                      : Prefs.tripFollowsSound == true ? "On its own clock: no sound heard yet." : "On its own clock: sound is off (View menu).")
                     + "   ← → change form   L lock   S spectrum ring   H hide this   any other key ends" + (working ? "; so does Claude finishing" : ""))
                    .font(Theme.prose(10.5, italic: true)).foregroundStyle(Theme.text.opacity(0.5)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.5)))
            .onHover { inside in if inside { awakeUntil = .distantFuture } else { awakeUntil = Date().addingTimeInterval(2) } }
            .padding(.bottom, 16)
            .opacity(menuShown ? 1 : 0)
            .allowsHitTesting(menuShown)
            .animation(.easeInOut(duration: 0.4), value: menuShown)
        }
        .onReceive(clock) { now = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trip visualiser. \(working ? job : "Claude is idle").")
    }

    private func plate(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.text)
                .frame(width: 30, height: 26).background(Capsule().fill(Color.white.opacity(0.14))).contentShape(Capsule())
        }
        .buttonStyle(.plain).focusEffectDisabled().help(help).accessibilityLabel(help)
    }
}
