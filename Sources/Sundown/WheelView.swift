import AppKit
import SwiftUI
import SundownCore

/// Drives one open command wheel.
final class WheelModel: ObservableObject {
    @Published var wheel: CommandWheel
    /// True when Claude is mid-turn, so a pick will be queued rather than typed now.
    let busy: Bool
    private let onOutcome: (WheelItem, WheelItem.Outcome) -> Void

    init(custom: [String], busy: Bool, onOutcome: @escaping (WheelItem, WheelItem.Outcome) -> Void) {
        self.wheel = CommandWheel(custom: custom)
        self.busy = busy
        self.onOutcome = onOutcome
    }

    func activate() {
        let item = wheel.selectedItem
        if let outcome = wheel.activate() { onOutcome(item, outcome) }
    }

    func back() {
        if !wheel.back() { onOutcome(wheel.selectedItem, .dismiss) }
    }

    func close() { onOutcome(wheel.selectedItem, .dismiss) }

    /// Keys go to the wheel while it is open; only ⌘ shortcuts pass through.
    func handle(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) { return false }
        switch event.keyCode {
        case 123, 126: wheel.rotate(-1)     // left, up
        case 124, 125, 48: wheel.rotate(1)  // right, down, tab
        case 36, 76, 49: activate()         // return, keypad enter, space
        case 53, 51: back()                 // escape, delete
        default: break
        }
        return true
    }
}

/// One slice of the ring: a donut sector centred on `index`, slice 0 pointing up.
struct Sector: Shape {
    var index: Int
    var count: Int
    var inner: CGFloat
    var outer: CGFloat

    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let width = 360.0 / Double(count)
        let gap = count > 1 ? 1.6 : 0
        let start = Angle.degrees(-90 - width / 2 + Double(index) * width + gap)
        let end = Angle.degrees(-90 + width / 2 + Double(index) * width - gap)
        return Path { p in
            p.addArc(center: centre, radius: outer, startAngle: start, endAngle: end, clockwise: false)
            p.addArc(center: centre, radius: inner, startAngle: end, endAngle: start, clockwise: true)
            p.closeSubpath()
        }
    }
}

/// The radial command menu drawn over the dimmed terminal.
struct WheelView: View {
    @ObservedObject var model: WheelModel

    private let inner: CGFloat = 92
    private let outer: CGFloat = 205
    private var size: CGFloat { (outer + 22) * 2 }

    var body: some View {
        let wheel = model.wheel
        let items = wheel.items
        ZStack {
            Theme.background.opacity(0.86)
                .contentShape(Rectangle())
                .onTapGesture { model.close() }
            VStack(spacing: 10) {
                Text(model.busy ? "CLAUDE IS BUSY — YOUR PICK WILL BE QUEUED" : "COMMANDS")
                    .font(Theme.mono(11, weight: .bold)).tracking(4)
                    .foregroundStyle(model.busy ? Theme.orange : Theme.text.opacity(0.8))
                ZStack {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        slice(item, index: index, count: items.count, selected: index == wheel.selected)
                    }
                    hub(wheel.selectedItem, depth: wheel.depth)
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase, let index = sliceIndex(at: point, count: items.count) {
                        model.wheel.select(index)
                    }
                }
                .gesture(SpatialTapGesture().onEnded { tap in
                    if let index = sliceIndex(at: tap.location, count: items.count) {
                        model.wheel.select(index)
                        model.activate()
                    } else {
                        model.back()
                    }
                })
                .id(wheel.depth)
                .transition(.scale(scale: 0.86).combined(with: .opacity))
                Text("←→ TURN     ⏎ PICK     ESC BACK").font(Theme.mono(10, weight: .bold)).tracking(1)
                    .foregroundStyle(Theme.text.opacity(0.6))
            }
            .animation(.spring(duration: 0.28), value: wheel.depth)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The slice under a point in the wheel's own coordinates, or nil over the hub or outside the ring.
    private func sliceIndex(at point: CGPoint, count: Int) -> Int? {
        let dx = point.x - size / 2, dy = point.y - size / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance >= inner, distance <= outer + 18 else { return nil }
        return CommandWheel.slice(dx: dx, dy: dy, count: count)
    }

    private func slice(_ item: WheelItem, index: Int, count: Int, selected: Bool) -> some View {
        let angle = (-90 + 360 / Double(count) * Double(index)) * .pi / 180
        let push: CGFloat = selected ? 10 : 0
        let middle = (inner + outer) / 2 + push
        let sector = Sector(index: index, count: count, inner: inner + push, outer: outer + push)
        return ZStack {
            if selected {
                sector.fill(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .glow(Theme.pink, radius: 9)
            } else {
                sector.fill(Color(nsColor: NSColor(hex: 0x24134A)).opacity(0.94))
                sector.stroke(Theme.violet.opacity(0.55), lineWidth: 1)
            }
            if count > 8 {
                // Many slices are too narrow for level text, so each label runs along its
                // slice from hub to rim, turned so it never reads upside down.
                let leftHalf = cos(angle) < -0.001
                Text(item.title).font(Theme.display(12)).tracking(0.5)
                    .foregroundStyle(selected ? Theme.background : Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .frame(width: outer - inner - 18, alignment: leftHalf ? .trailing : .leading)
                    .rotationEffect(.radians(angle + (leftHalf ? .pi : 0)))
                    .offset(x: cos(angle) * middle, y: sin(angle) * middle)
            } else {
                VStack(spacing: 2) {
                    Text(item.title).font(Theme.display(item.title.count > 9 ? 11 : 14)).tracking(1)
                        .foregroundStyle(selected ? Theme.background : Theme.text)
                        .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 104)
                    if item.opensRing {
                        Text("• • •").font(Theme.mono(7, weight: .heavy)).foregroundStyle(selected ? Theme.background.opacity(0.8) : Theme.teal)
                    }
                }
                .offset(x: cos(angle) * middle, y: sin(angle) * middle)
            }
        }
        .animation(.spring(duration: 0.2), value: selected)
    }

    private func hub(_ item: WheelItem, depth: Int) -> some View {
        ZStack {
            Circle().fill(Theme.background).overlay(Circle().strokeBorder(Theme.teal.opacity(0.8), lineWidth: 1.5))
                .glow(Theme.teal, radius: 4)
            VStack(spacing: 5) {
                Text(item.title).font(Theme.display(item.title.count > 9 ? 13 : 19)).tracking(1)
                    .foregroundStyle(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .top, endPoint: .bottom))
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(item.hint).font(Theme.mono(9.5, weight: .medium)).foregroundStyle(Theme.text.opacity(0.8))
                    .multilineTextAlignment(.center).lineLimit(3)
                if depth > 1 {
                    Text("◂ BACK").font(Theme.mono(8.5, weight: .bold)).tracking(1).foregroundStyle(Theme.teal).padding(.top, 2)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(width: (inner - 10) * 2, height: (inner - 10) * 2)
    }
}
