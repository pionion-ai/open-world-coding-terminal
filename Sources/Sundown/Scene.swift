import SwiftUI

/// The dusk scene: sky, striped sun, water and palm silhouettes, all drawn in code.
/// `sun` runs 0 (high) to 1 (resting on the horizon).
struct DuskScene: View {
    var sun: Double = 1
    var palms = true

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let horizon = h * 0.72

            let sky = Gradient(stops: [
                .init(color: Theme.background, location: 0),
                .init(color: Color(nsColor: NSColor(hex: 0x2B1055)), location: 0.30),
                .init(color: Color(nsColor: NSColor(hex: 0x7A1F7A)), location: 0.52),
                .init(color: Theme.pink, location: 0.68),
                .init(color: Theme.orange, location: 0.76),
            ])
            context.fill(Path(CGRect(x: 0, y: 0, width: w, height: horizon)),
                         with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: horizon * 1.32)))

            // Sun: a disc cut by widening bands toward its base.
            let radius = min(w, h) * 0.20
            let centre = CGPoint(x: w * 0.5, y: horizon - radius * (1.55 - 1.25 * sun))
            let disc = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
            var sunLayer = context
            sunLayer.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: horizon)))
            sunLayer.addFilter(.shadow(color: Theme.yellow.opacity(0.7), radius: radius * 0.35))
            sunLayer.drawLayer { layer in
                layer.clip(to: Path(ellipseIn: disc))
                layer.fill(Path(disc), with: .linearGradient(
                    Gradient(colors: [Theme.yellow, Theme.orange, Theme.pink]),
                    startPoint: CGPoint(x: 0, y: disc.minY), endPoint: CGPoint(x: 0, y: disc.maxY)))
                // Bands of sky showing through the lower half of the disc.
                for i in 0..<6 {
                    let t = Double(i) / 6
                    let y = centre.y + radius * (0.10 + t * 0.90)
                    layer.fill(Path(CGRect(x: disc.minX, y: y, width: radius * 2, height: radius * (0.025 + t * 0.07))),
                               with: .color(Color(nsColor: NSColor(hex: 0x8A2A86))))
                }
            }

            // Water with a few reflected streaks.
            let water = CGRect(x: 0, y: horizon, width: w, height: h - horizon)
            context.fill(Path(water), with: .linearGradient(
                Gradient(colors: [Color(nsColor: NSColor(hex: 0x5A1766)), Theme.background]),
                startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))
            for i in 0..<7 {
                let t = Double(i) / 7
                let y = horizon + (h - horizon) * (0.08 + t * 0.8)
                let half = radius * (0.9 - t * 0.6)
                context.fill(Path(roundedRect: CGRect(x: centre.x - half, y: y, width: half * 2, height: 2 + t * 2), cornerRadius: 2),
                             with: .color(Theme.orange.opacity(0.55 * sun * (1 - t * 0.6))))
            }

            guard palms else { return }
            let ink = Color(nsColor: NSColor(hex: 0x0A0518))
            let ground = Path { p in
                p.move(to: CGPoint(x: 0, y: h))
                p.addLine(to: CGPoint(x: 0, y: h * 0.90))
                p.addQuadCurve(to: CGPoint(x: w * 0.30, y: h * 0.95), control: CGPoint(x: w * 0.14, y: h * 0.85))
                p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.96))
                p.addQuadCurve(to: CGPoint(x: w, y: h * 0.88), control: CGPoint(x: w * 0.88, y: h * 0.86))
                p.addLine(to: CGPoint(x: w, y: h))
                p.closeSubpath()
            }
            context.fill(ground, with: .color(ink))
            Self.palm(&context, base: CGPoint(x: w * 0.09, y: h * 0.93), height: h * 0.62, lean: 0.10, ink: ink)
            Self.palm(&context, base: CGPoint(x: w * 0.19, y: h * 0.95), height: h * 0.44, lean: -0.06, ink: ink)
            Self.palm(&context, base: CGPoint(x: w * 0.90, y: h * 0.92), height: h * 0.68, lean: -0.12, ink: ink)
            Self.palm(&context, base: CGPoint(x: w * 0.80, y: h * 0.95), height: h * 0.40, lean: 0.07, ink: ink)
        }
    }

    /// One palm: a tapered leaning trunk and a crown of drooping fronds.
    static func palm(_ context: inout GraphicsContext, base: CGPoint, height: CGFloat, lean: CGFloat, ink: Color) {
        let crown = CGPoint(x: base.x + height * lean, y: base.y - height)
        let bend = CGPoint(x: base.x + height * lean * 0.15, y: base.y - height * 0.55)
        let thick = height * 0.022
        let trunk = Path { p in
            p.move(to: CGPoint(x: base.x - thick, y: base.y))
            p.addQuadCurve(to: CGPoint(x: crown.x - thick * 0.45, y: crown.y), control: CGPoint(x: bend.x - thick, y: bend.y))
            p.addLine(to: CGPoint(x: crown.x + thick * 0.45, y: crown.y))
            p.addQuadCurve(to: CGPoint(x: base.x + thick, y: base.y), control: CGPoint(x: bend.x + thick, y: bend.y))
            p.closeSubpath()
        }
        context.fill(trunk, with: .color(ink))

        let length = height * 0.36
        for degrees in stride(from: -200.0, through: 20.0, by: 27.5) {
            let a = degrees * .pi / 180
            let droop = 0.30 + 0.35 * abs(cos(a))
            let reach = length * (0.80 + 0.20 * abs(cos(a)))
            let tip = CGPoint(x: crown.x + cos(a) * reach, y: crown.y + sin(a) * reach * 0.55 + reach * droop)
            let upper = CGPoint(x: crown.x + cos(a) * reach * 0.55, y: crown.y + sin(a) * reach * 0.75 - reach * 0.12)
            let lower = CGPoint(x: upper.x, y: upper.y + reach * 0.20)
            let frond = Path { p in
                p.move(to: crown)
                p.addQuadCurve(to: tip, control: upper)
                p.addQuadCurve(to: crown, control: lower)
                p.closeSubpath()
            }
            context.fill(frond, with: .color(ink))
        }
        context.fill(Path(ellipseIn: CGRect(x: crown.x - thick * 1.6, y: crown.y - thick * 1.2, width: thick * 3.2, height: thick * 2.6)),
                     with: .color(ink))
    }
}

/// The app's name as shown to the user. "Sundown" remains the project's internal codename.
enum Brand {
    static let name = "Token Heist"
    static let edition = "TLV EDITION"
}

/// The one-line wordmark, used where space is tight.
struct Wordmark: View {
    var size: CGFloat
    var body: some View {
        Text(Brand.name.uppercased())
            .font(Theme.display(size))
            .tracking(size * 0.14)
            .lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .top, endPoint: .bottom))
            .glow(Theme.pink, radius: size * 0.22)
    }
}

/// The full title: the name stacked large, with the edition on a slanted tag beneath.
/// `size` is the height of the biggest line.
struct TitleLockup: View {
    var size: CGFloat
    var body: some View {
        VStack(spacing: size * 0.02) {
            Text("TOKEN").font(Theme.display(size * 0.52)).tracking(size * 0.09)
            Text("HEIST").font(Theme.display(size)).tracking(size * 0.07).padding(.top, -size * 0.12)
            Text(Brand.edition).font(Theme.display(size * 0.24)).tracking(size * 0.05)
                .foregroundStyle(Theme.background)
                .padding(.horizontal, size * 0.26).padding(.vertical, size * 0.045)
                .background(Slant().fill(LinearGradient(colors: [Theme.teal, Color(nsColor: NSColor(hex: 0x3DF5B0))], startPoint: .leading, endPoint: .trailing)))
                .glow(Theme.teal, radius: size * 0.05)
                .rotationEffect(.degrees(-3))
                .padding(.top, size * 0.03)
        }
        .lineLimit(1).fixedSize()
        .foregroundStyle(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .top, endPoint: .bottom))
        .glow(Theme.pink, radius: size * 0.1)
    }
}

/// The title card shown once at launch.
struct IntroView: View {
    @State private var sun = 0.0
    @State private var titleShown = false

    var body: some View {
        ZStack {
            DuskScene(sun: sun)
            VStack(spacing: 10) {
                TitleLockup(size: 70)
                Text("A TERMINAL FOR CLAUDE CODE")
                    .font(Theme.mono(13, weight: .bold)).tracking(5).foregroundStyle(Theme.text.opacity(0.9))
            }
            .offset(y: -70)
            .opacity(titleShown ? 1 : 0)
            .scaleEffect(titleShown ? 1 : 0.94)
            VStack {
                Spacer()
                Text("PRESS ANY KEY").font(Theme.mono(10, weight: .bold)).tracking(4)
                    .foregroundStyle(Theme.text.opacity(0.6)).padding(.bottom, 18)
            }
        }
        .background(Theme.background)
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeOut(duration: 2.0)) { sun = 1 }
            withAnimation(.easeOut(duration: 0.7).delay(0.5)) { titleShown = true }
        }
    }
}
