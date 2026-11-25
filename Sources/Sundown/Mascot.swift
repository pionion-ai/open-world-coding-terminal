import SwiftUI
import SundownCore

/// Sundown's mascot: a small flamingo in sunglasses that acts out what Claude is doing.
/// Drawn entirely in code, in a 48 × 40 box.
struct MascotView: View {
    var activity: SessionState.Activity
    var celebrating = false
    var hopUntil: Date?
    var stumbleUntil: Date?

    private var caption: String {
        if celebrating { return "Job done!" }
        switch activity {
        case .noSignal: return "Dozing: no signal from Claude yet"
        case .idle: return "Standing by"
        case .thinking: return "Thinking"
        case .tool(.read): return "Reading"
        case .tool(.edit): return "Editing"
        case .tool(.shell): return "Running a command"
        case .tool(.web): return "Surfing the web"
        case .tool(.agent): return "Sending out helpers"
        case .tool(.other): return "Working"
        case .waiting: return "Your move!"
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                var scene = context
                scene.scaleBy(x: size.width / 48, y: size.height / 40)
                let hopping = hopUntil.map { timeline.date < $0 } ?? false
                let stumbling = stumbleUntil.map { timeline.date < $0 } ?? false
                Mascot.draw(&scene, activity: activity, celebrating: celebrating, hopping: hopping, stumbling: stumbling, t: t)
            }
        }
        .help(caption)
    }
}

enum Mascot {
    private static let body = Color(nsColor: NSColor(hex: 0xFF7CC3))
    private static let shade = Color(nsColor: NSColor(hex: 0xE0408F))
    private static let leg = Color(nsColor: NSColor(hex: 0xFF9A6B))
    private static let ink = Color(nsColor: NSColor(hex: 0x140B2E))

    /// How the bird is posed for one frame.
    private struct Pose {
        var lift: CGFloat = 0          // whole bird up (negative y)
        var tilt: Double = 0           // body rotation, degrees
        var headX: CGFloat = 0
        var headY: CGFloat = 0
        var stride: Double? = nil      // leg swing phase when walking or running
        var tucked = true              // stand on one leg
    }

    static func draw(_ context: inout GraphicsContext, activity: SessionState.Activity, celebrating: Bool,
                     hopping: Bool = false, stumbling: Bool = false, t: Double) {
        var pose = Pose()
        pose.lift = CGFloat(sin(t * 2.2)) * 0.5

        if stumbling && !celebrating {
            // A tool call failed: a wobble and a couple of stars.
            pose.tilt = -22 + sin(t * 16) * 8
            pose.tucked = false
            pose.headY = 3
            bird(&context, at: CGPoint(x: 8, y: 1), scale: 1, pose: pose)
            for i in 0..<3 {
                let a = t * 6 + Double(i) * 2.1
                text(&context, "✦", at: CGPoint(x: 30 + cos(a) * 7, y: 6 + sin(a) * 3), size: 6, color: i == 1 ? Theme.yellow : Theme.red)
            }
            return
        }

        if hopping && !celebrating {
            // A quick "on it!" hop with a star, when a wheel command is picked.
            pose.lift = -abs(CGFloat(sin(t * 9))) * 6
            pose.tucked = false
            pose.headY = -1
            bird(&context, at: CGPoint(x: 6, y: 0), scale: 1, pose: pose)
            text(&context, "✦", at: CGPoint(x: 42, y: 8 + sin(t * 9) * 2), size: 11, color: Theme.yellow)
            return
        }

        if celebrating {
            pose.lift = -abs(CGFloat(sin(t * 7))) * 7
            pose.tucked = false
            confetti(&context, t: t)
            bird(&context, at: CGPoint(x: 6, y: 0), scale: 1, pose: pose)
            return
        }

        switch activity {
        case .noSignal:
            pose.headX = -3; pose.headY = 5
            pose.lift = CGFloat(sin(t * 1.1)) * 0.5
            bird(&context, at: CGPoint(x: 6, y: 0), scale: 1, pose: pose)
            for i in 0..<2 {
                let phase = (t * 0.5 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                text(&context, "z", at: CGPoint(x: 38 + phase * 5, y: 14 - phase * 11), size: 6 + phase * 3,
                     color: Theme.teal.opacity(1 - phase))
            }

        case .idle:
            pose.headX = CGFloat(sin(t * 0.9)) * 0.8
            bird(&context, at: CGPoint(x: 6, y: 0), scale: 1, pose: pose)

        case .thinking:
            pose.headX = CGFloat(sin(t * 2.4)) * 1.6
            pose.headY = -0.5
            bird(&context, at: CGPoint(x: 4, y: 0), scale: 1, pose: pose)
            for i in 0..<3 {
                let on = Int(t * 3) % 4 > i
                context.fill(Path(ellipseIn: CGRect(x: 38 + Double(i) * 3.2, y: 4 - Double(i) * 1.2, width: 2.2, height: 2.2)),
                             with: .color(Theme.yellow.opacity(on ? 1 : 0.25)))
            }

        case .tool(.read):
            pose.headY = 3.5 + CGFloat(sin(t * 3)) * 0.4
            pose.headX = CGFloat(sin(t * 1.5)) * 0.7
            bird(&context, at: CGPoint(x: 3, y: 0), scale: 1, pose: pose)
            // An open book held in front.
            let book = CGRect(x: 37, y: 13 + pose.lift, width: 9, height: 6.5)
            context.fill(Path(roundedRect: book, cornerRadius: 1), with: .color(Theme.teal))
            context.fill(Path(roundedRect: book.insetBy(dx: 1, dy: 1), cornerRadius: 0.5), with: .color(Theme.text))
            context.stroke(Path { p in p.move(to: CGPoint(x: book.midX, y: book.minY + 1)); p.addLine(to: CGPoint(x: book.midX, y: book.maxY - 1)) },
                           with: .color(Theme.teal), lineWidth: 0.7)

        case .tool(.edit):
            // Pecking away at the work, with sparks.
            let peck = max(0, sin(t * 11))
            pose.headY = 2 + CGFloat(peck) * 6
            pose.headX = 1 + CGFloat(peck) * 1.5
            bird(&context, at: CGPoint(x: 3, y: 0), scale: 1, pose: pose)
            for i in 0..<4 {
                let phase = (t * 2.8 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1)
                let angle = Double(i) * 1.3 + 3.6
                let spark = CGPoint(x: 40 + cos(angle) * phase * 7, y: 19 + sin(angle) * phase * 6)
                context.fill(Path(ellipseIn: CGRect(x: spark.x, y: spark.y, width: 1.8, height: 1.8)),
                             with: .color((i % 2 == 0 ? Theme.pink : Theme.yellow).opacity(1 - phase)))
            }

        case .tool(.shell), .tool(.other):
            pose.stride = t * 14
            pose.tucked = false
            pose.tilt = 7
            pose.lift = -abs(CGFloat(sin(t * 14))) * 1.6
            for i in 0..<3 {
                let phase = (t * 2.2 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
                let y = 15.0 + Double(i) * 6
                context.stroke(Path { p in p.move(to: CGPoint(x: 9 - phase * 8, y: y)); p.addLine(to: CGPoint(x: 4 - phase * 8, y: y)) },
                               with: .color(Theme.orange.opacity(1 - phase)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }
            bird(&context, at: CGPoint(x: 8, y: 0), scale: 1, pose: pose)

        case .tool(.web):
            // Surfing.
            let roll = sin(t * 2.6)
            pose.tilt = roll * 7
            pose.lift = CGFloat(roll) * 1.2 - 3
            pose.tucked = false
            let wave = Path { p in
                p.move(to: CGPoint(x: 0, y: 37))
                for x in stride(from: 0.0, through: 48, by: 2) {
                    p.addLine(to: CGPoint(x: x, y: 36.5 + sin(x * 0.45 - t * 6) * 1.5))
                }
            }
            bird(&context, at: CGPoint(x: 6, y: 0), scale: 1, pose: pose)
            var board = context
            board.translateBy(x: 26, y: 34 + pose.lift + 3)
            board.rotate(by: .degrees(pose.tilt))
            board.fill(Path(roundedRect: CGRect(x: -15, y: -1.4, width: 30, height: 2.8), cornerRadius: 1.4), with: .color(Theme.orange))
            board.fill(Path(CGRect(x: -3, y: -1.4, width: 2, height: 2.8)), with: .color(Theme.text))
            context.stroke(wave, with: .color(Theme.teal), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

        case .tool(.agent):
            // Two chicks trail behind.
            for i in 0..<2 {
                var chick = Pose()
                chick.lift = -abs(CGFloat(sin(t * 6 + Double(i) * 1.4))) * 3
                chick.stride = t * 12 + Double(i)
                chick.tucked = false
                bird(&context, at: CGPoint(x: -2 + Double(i) * 10, y: 19), scale: 0.48, pose: chick)
            }
            pose.stride = t * 8
            pose.tucked = false
            pose.headX = CGFloat(sin(t * 3)) * 1
            bird(&context, at: CGPoint(x: 14, y: 0), scale: 1, pose: pose)

        case .waiting:
            pose.lift = -abs(CGFloat(sin(t * 5.5))) * 6
            pose.tucked = false
            bird(&context, at: CGPoint(x: 4, y: 0), scale: 1, pose: pose)
            let flash = sin(t * 11) > 0
            text(&context, "!", at: CGPoint(x: 42, y: 9), size: 15, color: flash ? Theme.yellow : Theme.pink)
        }
    }

    /// A helper agent's chick in a 22 × 22 box.
    static func chick(_ context: inout GraphicsContext, running: Bool, t: Double) {
        var pose = Pose()
        pose.tucked = false
        if running {
            pose.stride = t * 12
            pose.lift = -abs(CGFloat(sin(t * 12))) * 2
        }
        bird(&context, at: CGPoint(x: 1, y: 0.5), scale: 0.55, pose: pose)
    }

    /// The wipeout scene in a 96 × 60 box: the flamingo tumbling off its board into the surf.
    static func wipeout(_ context: inout GraphicsContext, t: Double) {
        let cycle = (t * 0.55).truncatingRemainder(dividingBy: 1)
        var pose = Pose()
        pose.tucked = false
        pose.stride = t * 18
        pose.tilt = 140 + cycle * 360
        pose.lift = CGFloat(-10 + cycle * 26)
        bird(&context, at: CGPoint(x: 26, y: 4), scale: 1, pose: pose)

        var board = context
        board.translateBy(x: 70 + cycle * 10, y: 22 - sin(cycle * .pi) * 16)
        board.rotate(by: .degrees(-40 + cycle * 200))
        board.fill(Path(roundedRect: CGRect(x: -15, y: -1.5, width: 30, height: 3), cornerRadius: 1.5), with: .color(Theme.orange))

        for layer in 0..<2 {
            let y = 50.0 + Double(layer) * 5
            let wave = Path { p in
                p.move(to: CGPoint(x: 0, y: y))
                for x in stride(from: 0.0, through: 96, by: 2) {
                    p.addLine(to: CGPoint(x: x, y: y + sin(x * 0.3 - t * (5 + Double(layer))) * 2))
                }
            }
            context.stroke(wave, with: .color(Theme.teal.opacity(layer == 0 ? 1 : 0.5)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        for i in 0..<6 {
            let phase = (cycle + Double(i) * 0.12).truncatingRemainder(dividingBy: 1)
            let a = -Double.pi / 2 + (Double(i) - 2.5) * 0.35
            context.fill(Path(ellipseIn: CGRect(x: 42 + cos(a) * phase * 22, y: 50 + sin(a) * phase * 20 + phase * phase * 14, width: 2.5, height: 2.5)),
                         with: .color(Theme.text.opacity(1 - phase)))
        }
    }

    /// Draws the flamingo facing right inside a 34 × 40 area whose top-left is `origin`.
    private static func bird(_ context: inout GraphicsContext, at origin: CGPoint, scale: CGFloat, pose: Pose) {
        var c = context
        c.translateBy(x: origin.x, y: origin.y)
        c.scaleBy(x: scale, y: scale)
        let ground: CGFloat = 38

        // Legs, drawn first so the body overlaps them.
        let hip = CGPoint(x: 15, y: 24 + pose.lift)
        func legPath(knee: CGPoint, foot: CGPoint) -> Path {
            Path { p in
                p.move(to: hip); p.addLine(to: knee); p.addLine(to: foot)
                p.addLine(to: CGPoint(x: foot.x + 2.5, y: foot.y))
            }
        }
        let legStyle = StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
        if let stride = pose.stride {
            for side in [0.0, Double.pi] {
                let swing = CGFloat(sin(stride + side))
                let raise = max(0, CGFloat(cos(stride + side))) * 4
                let foot = CGPoint(x: hip.x + swing * 5, y: ground + pose.lift - raise)
                let knee = CGPoint(x: hip.x + swing * 2.5 - 1.5, y: (hip.y + foot.y) / 2)
                c.stroke(legPath(knee: knee, foot: foot), with: .color(leg), style: legStyle)
            }
        } else {
            let standing = CGPoint(x: hip.x, y: ground + min(0, pose.lift))
            c.stroke(legPath(knee: CGPoint(x: hip.x - 0.6, y: (hip.y + standing.y) / 2), foot: standing), with: .color(leg), style: legStyle)
            if pose.tucked {
                // The famous one-legged stand.
                c.stroke(Path { p in
                    p.move(to: CGPoint(x: hip.x + 2, y: hip.y))
                    p.addLine(to: CGPoint(x: hip.x + 6, y: hip.y + 5))
                    p.addLine(to: CGPoint(x: hip.x + 1.5, y: hip.y + 7))
                }, with: .color(leg), style: legStyle)
            } else {
                let other = CGPoint(x: hip.x + 3, y: ground + min(0, pose.lift))
                c.stroke(legPath(knee: CGPoint(x: hip.x + 2.2, y: (hip.y + other.y) / 2), foot: other), with: .color(leg), style: legStyle)
            }
        }

        var b = c
        b.translateBy(x: 15, y: 20 + pose.lift)
        b.rotate(by: .degrees(pose.tilt))
        b.translateBy(x: -15, y: -20)

        // Tail and body.
        b.fill(Path { p in
            p.move(to: CGPoint(x: 8, y: 17)); p.addLine(to: CGPoint(x: 2.5, y: 14.5)); p.addLine(to: CGPoint(x: 7, y: 21)); p.closeSubpath()
        }, with: .color(shade))
        b.fill(Path(ellipseIn: CGRect(x: 6, y: 14, width: 18, height: 11.5)), with: .color(body))

        // Neck: an S-bend up to the head.
        let head = CGPoint(x: 26 + pose.headX, y: 6 + pose.headY)
        b.stroke(Path { p in
            p.move(to: CGPoint(x: 21, y: 17))
            p.addCurve(to: head, control1: CGPoint(x: 30, y: 16 + pose.headY * 0.5), control2: CGPoint(x: 19 + pose.headX, y: 10 + pose.headY))
        }, with: .color(body), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))

        // Wing.
        b.fill(Path(ellipseIn: CGRect(x: 8.5, y: 15.5, width: 11, height: 6.5)), with: .color(shade))

        // Head, beak and sunglasses.
        b.fill(Path(ellipseIn: CGRect(x: head.x - 3.4, y: head.y - 3.4, width: 6.8, height: 6.8)), with: .color(body))
        b.fill(Path { p in
            p.move(to: CGPoint(x: head.x + 2.4, y: head.y - 1.2))
            p.addLine(to: CGPoint(x: head.x + 7.5, y: head.y + 0.8))
            p.addLine(to: CGPoint(x: head.x + 5.8, y: head.y + 3.6))
            p.addLine(to: CGPoint(x: head.x + 2.2, y: head.y + 2.2))
            p.closeSubpath()
        }, with: .color(Theme.text))
        b.fill(Path { p in
            p.move(to: CGPoint(x: head.x + 5.6, y: head.y + 0.1))
            p.addLine(to: CGPoint(x: head.x + 7.5, y: head.y + 0.8))
            p.addLine(to: CGPoint(x: head.x + 5.8, y: head.y + 3.6))
            p.addLine(to: CGPoint(x: head.x + 4.6, y: head.y + 3.1))
            p.closeSubpath()
        }, with: .color(ink))
        b.fill(Path(roundedRect: CGRect(x: head.x - 2.2, y: head.y - 2.2, width: 5.6, height: 2.8), cornerRadius: 1), with: .color(ink))
        b.fill(Path(CGRect(x: head.x - 1.4, y: head.y - 1.7, width: 1.6, height: 0.7)), with: .color(Theme.teal))
    }

    private static func confetti(_ context: inout GraphicsContext, t: Double) {
        let colors = [Theme.pink, Theme.teal, Theme.yellow, Theme.orange, Theme.violet]
        for i in 0..<9 {
            let seed = Double(i) * 1.618
            let phase = (t * 1.3 + seed).truncatingRemainder(dividingBy: 1)
            let x = 4 + (seed * 17).truncatingRemainder(dividingBy: 42)
            context.fill(Path(CGRect(x: x + sin(t * 5 + seed) * 2, y: phase * 34, width: 2, height: 2)),
                         with: .color(colors[i % colors.count].opacity(1 - phase * 0.7)))
        }
    }

    private static func text(_ context: inout GraphicsContext, _ string: String, at point: CGPoint, size: CGFloat, color: Color) {
        context.draw(Text(string).font(.system(size: size, weight: .black, design: .rounded)).foregroundColor(color), at: point)
    }
}
