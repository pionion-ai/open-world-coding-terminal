import SwiftUI
import SundownCore

/// One celebration: a weapon's first use, a star, a level or an achievement.
struct CelebrationCard: Equatable {
    var kicker: String
    var title: String
    var subtitle: String
    var symbol: String
    var color: Color
    var level: Int
    /// The level bar's fill before and after, 0...1.
    var xpFrom: Double
    var xpTo: Double
    var gain: String?
}

struct ActiveCelebration: Equatable {
    var card: CelebrationCard
    var start: Date
}

/// The celebration drawn over the terminal for a moment. It takes no clicks and no keys.
struct CelebrationView: View {
    var card: CelebrationCard
    var start: Date
    /// A frozen moment, for still images.
    var fixedTime: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let duration: Double = 3.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: fixedTime != nil)) { timeline in
            scene(at: fixedTime ?? timeline.date.timeIntervalSince(start))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func backOut(_ x: Double) -> Double {
        let c1 = 1.70158, c3 = c1 + 1, p = min(1, max(0, x)) - 1
        return 1 + c3 * p * p * p + c1 * p * p
    }

    private func noise(_ i: Int, _ salt: Double) -> Double {
        let v = sin(Double(i) * 12.9898 + salt * 78.233) * 43758.5453
        return v - floor(v)
    }

    private func scene(at t: Double) -> some View {
        let still = reduceMotion
        let fade = min(1, max(0, (Self.duration - t) / 0.4)) * min(1, max(0, t / 0.12))
        return GeometryReader { geo in
            let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.38)
            ZStack {
                if !still {
                    card.color.opacity(max(0, 0.38 - t * 1.5))
                    Canvas { context, size in
                        rays(&context, centre: centre, t: t)
                        confetti(&context, centre: centre, t: t)
                    }
                }
                banner(t: t, width: geo.size.width, still: still)
                    .position(x: centre.x, y: centre.y)
                if !still {
                    // The flamingo moonwalks through: it faces left while sliding right.
                    Canvas { context, size in
                        var scene = context
                        let x = -120 + (size.width + 240) * min(1, t / (Self.duration - 0.2))
                        scene.translateBy(x: x, y: centre.y + 118 + abs(sin(t * 9)) * -14)
                        scene.scaleBy(x: -3.6, y: 3.6)
                        Mascot.draw(&scene, activity: .idle, celebrating: true, t: t)
                    }
                }
            }
            .opacity(fade)
        }
    }

    private func rays(_ context: inout GraphicsContext, centre: CGPoint, t: Double) {
        let strength = min(1, t * 4) * 0.2
        let spin = t * 0.9
        for i in 0..<14 {
            let a = spin + Double(i) / 14 * 2 * .pi
            var ray = Path()
            ray.move(to: centre)
            ray.addArc(center: centre, radius: 520, startAngle: .radians(a), endAngle: .radians(a + 0.13), clockwise: false)
            ray.closeSubpath()
            context.fill(ray, with: .color((i % 2 == 0 ? card.color : Theme.yellow).opacity(strength)))
        }
    }

    private func confetti(_ context: inout GraphicsContext, centre: CGPoint, t: Double) {
        let age = t - 0.18
        guard age > 0 else { return }
        let colors = [Theme.pink, Theme.teal, Theme.yellow, Theme.orange, Theme.violet, Theme.text]
        for i in 0..<64 {
            let angle = noise(i, 1) * 2 * .pi
            let speed = 240 + noise(i, 2) * 460
            let drag = 1 - min(0.6, age * 0.22)
            let x = centre.x + cos(angle) * speed * age * drag
            let y = centre.y + sin(angle) * speed * age * drag * 0.75 + 300 * age * age
            let alpha = max(0, 1 - age / 2.3)
            var piece = context
            piece.translateBy(x: x, y: y)
            piece.rotate(by: .radians(age * (4 + noise(i, 3) * 9) + Double(i)))
            let color = colors[i % colors.count].opacity(alpha)
            switch i % 3 {
            case 0:     // a heat diamond
                piece.rotate(by: .degrees(45))
                piece.fill(Path(CGRect(x: -5, y: -5, width: 10, height: 10)), with: .color(color))
            case 1:     // a flamingo feather
                piece.fill(Path(ellipseIn: CGRect(x: -9, y: -3, width: 18, height: 6)), with: .color(Theme.pink.opacity(alpha)))
                piece.stroke(Path { p in p.move(to: CGPoint(x: -9, y: 0)); p.addLine(to: CGPoint(x: 9, y: 0)) },
                             with: .color(Theme.text.opacity(alpha * 0.7)), lineWidth: 0.8)
            default:    // a token
                piece.fill(Path(ellipseIn: CGRect(x: -6, y: -6, width: 12, height: 12)), with: .color(Theme.yellow.opacity(alpha)))
                piece.stroke(Path(ellipseIn: CGRect(x: -3.5, y: -3.5, width: 7, height: 7)), with: .color(Theme.orange.opacity(alpha)), lineWidth: 1.2)
            }
        }
    }

    private func banner(t: Double, width: CGFloat, still: Bool) -> some View {
        let arrive = still ? 1 : backOut(t / 0.42)
        let jitter = still || t > 0.55 ? 0 : sin(t * 95) * 7 * (1 - t / 0.55)
        let spin = still ? 0 : (1 - min(1, t / 0.6)) * 540
        let pop = still ? 1 : 1 + max(0, 0.6 - t) * 2.2
        let fill = card.xpFrom + (card.xpTo - card.xpFrom) * min(1, max(0, (t - 0.7) / 0.9))
        return HStack(spacing: 22) {
            ZStack {
                Circle().fill(Theme.background).frame(width: 104, height: 104)
                Circle().strokeBorder(card.color, lineWidth: 3).frame(width: 104, height: 104).glow(card.color, radius: 8)
                Image(systemName: NSImage(systemSymbolName: card.symbol, accessibilityDescription: nil) == nil ? "bolt.fill" : card.symbol)
                    .font(.system(size: 48, weight: .heavy)).foregroundStyle(Theme.text).shadow(color: card.color, radius: 5)
            }
            .rotationEffect(.degrees(spin)).scaleEffect(pop)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.kicker).font(Theme.mono(12, weight: .heavy)).tracking(5).foregroundStyle(Theme.background)
                ZStack(alignment: .leading) {
                    // A cheap arcade glitch: the title splits into colours as it lands.
                    Text(card.title).foregroundStyle(Theme.teal).offset(x: -jitter, y: jitter * 0.3)
                    Text(card.title).foregroundStyle(Theme.violet).offset(x: jitter, y: -jitter * 0.3)
                    Text(card.title).foregroundStyle(Theme.text).shadow(color: Theme.background.opacity(0.9), radius: 0, x: 3, y: 3)
                }
                .font(Theme.display(card.title.count > 16 ? 34 : 46)).tracking(2).lineLimit(1).minimumScaleFactor(0.5)
                Text(card.subtitle).font(Theme.mono(12.5, weight: .bold)).foregroundStyle(Theme.background).lineLimit(1)
                HStack(spacing: 8) {
                    Text("LVL \(card.level)").font(Theme.display(13)).foregroundStyle(Theme.background)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.background.opacity(0.55))
                        Capsule().fill(Theme.teal).frame(width: max(6, 220 * min(1, fill))).glow(Theme.teal, radius: 3)
                    }
                    .frame(width: 220, height: 9)
                    if let gain = card.gain {
                        Text(gain).font(Theme.mono(12, weight: .heavy)).foregroundStyle(Theme.background)
                            .opacity(min(1, max(0, (t - 0.6) / 0.2))).offset(y: still ? 0 : -max(0, t - 0.6) * 6)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 60).padding(.vertical, 16)
        .frame(width: width * 1.2)
        .background(
            LinearGradient(colors: [Theme.pink, Theme.orange, Theme.yellow], startPoint: .leading, endPoint: .trailing)
                .overlay(VStack { Rectangle().fill(Theme.text).frame(height: 3); Spacer(); Rectangle().fill(Theme.text).frame(height: 3) })
        )
        .glow(card.color, radius: 16)
        .rotationEffect(.degrees(-4))
        .offset(x: (1 - arrive) * -width, y: still ? 0 : sin(t * 60) * max(0, 0.5 - t) * 10)
    }
}
