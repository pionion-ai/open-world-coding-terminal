import SwiftUI
import SundownCore

/// A half-circle arc from the left end, filled up to `fraction`. Animatable.
private struct GaugeArc: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width / 2, rect.height) - 3
        let centre = CGPoint(x: rect.midX, y: rect.maxY - 1)
        return Path { p in
            p.addArc(center: centre, radius: radius, startAngle: .degrees(180),
                     endAngle: .degrees(180 + 180 * min(1, max(0, fraction))), clockwise: false)
        }
    }
}

/// The needle, pointing along the arc at `fraction`. Animatable.
private struct GaugeNeedle: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width / 2, rect.height) - 6
        let centre = CGPoint(x: rect.midX, y: rect.maxY - 1)
        let angle = (180 + 180 * min(1, max(0, fraction))) * .pi / 180
        return Path { p in
            p.move(to: centre)
            p.addLine(to: CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius))
        }
    }
}

/// A dashboard-style dial for one usage limit: the needle springs to the value,
/// a glint runs along the filled arc, and the dial throbs red when nearly spent.
struct LimitGauge: View {
    var label: String
    var limit: UsageLimit
    /// When Claude last reported this figure.
    var asOf: Date?
    @State private var shown = 0.0
    @State private var throb = false

    private static let scale = Gradient(colors: [Theme.teal, Theme.yellow, Theme.orange, Theme.red])
    private var critical: Bool { limit.fraction >= 0.9 }

    private var tint: Color {
        switch limit.fraction {
        case ..<0.5: return Theme.teal
        case ..<0.75: return Theme.yellow
        case ..<0.9: return Theme.orange
        default: return Theme.red
        }
    }

    private var tooltip: String {
        var text = "\(label == "5H" ? "5-hour" : "Weekly") usage limit: \(Int((limit.fraction * 100).rounded()))% used"
        if let resets = limit.resetsAt {
            let formatter = DateFormatter()
            formatter.dateFormat = Calendar.current.isDateInToday(resets) ? "HH:mm" : "EEE HH:mm"
            text += ", resets \(formatter.string(from: resets))"
        }
        if let age = age(at: Date()) { text += ". Reported \(age) ago" }
        return text + ". Claude Code passes this on only when it replies, so it can trail the live figure; /usage shows it fresh."
    }

    /// "12m" or "2h" once the figure is more than a few minutes old; nil while it is fresh.
    private func age(at now: Date) -> String? {
        guard let asOf else { return nil }
        let minutes = Int(now.timeIntervalSince(asOf) / 60)
        guard minutes >= 3 else { return nil }
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h"
    }

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                GaugeArc(fraction: 1).stroke(Theme.text.opacity(0.16), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                GaugeArc(fraction: shown)
                    .stroke(LinearGradient(gradient: Self.scale, startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .glow(tint, radius: critical && throb ? 7 : 3)
                // A glint that travels along the filled part of the arc.
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
                    let head = shown * min(1, phase * 1.4)
                    GaugeArc(fraction: head)
                        .trim(from: max(0, 1 - 0.18 / max(head, 0.02)), to: 1)
                        .stroke(Theme.text.opacity(phase < 0.72 ? 0.75 : 0), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                GaugeNeedle(fraction: shown).stroke(Theme.text, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .shadow(color: .black.opacity(0.6), radius: 1)
                Circle().fill(Theme.text).frame(width: 5, height: 5).offset(y: 12.5)
            }
            .frame(width: 46, height: 27)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(Theme.mono(8.5, weight: .bold)).tracking(1).foregroundStyle(Theme.text.opacity(0.6))
                Text("\(Int((limit.fraction * 100).rounded()))%")
                    .font(Theme.mono(12.5, weight: .heavy)).foregroundStyle(tint)
                    .contentTransition(.numericText()).animation(.easeOut(duration: 0.4), value: limit.fraction)
                    .opacity(critical && throb ? 0.45 : 1)
                // An old figure says so, instead of passing for a live one.
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    if let age = age(at: timeline.date) {
                        Text("\(age) ago").font(Theme.mono(7.5, weight: .bold)).foregroundStyle(Theme.text.opacity(0.5))
                    }
                }
            }
            .fixedSize()
        }
        .help(tooltip)
        .onAppear {
            withAnimation(.spring(response: 0.9, dampingFraction: 0.55).delay(0.15)) { shown = limit.fraction }
            withAnimation(.easeInOut(duration: 0.55).repeatForever()) { throb = true }
        }
        .onChange(of: limit.fraction) { _, value in
            withAnimation(.spring(response: 0.7, dampingFraction: 0.5)) { shown = value }
        }
    }
}
