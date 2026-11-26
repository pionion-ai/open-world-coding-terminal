import SwiftUI
import SundownCore

/// The right-hand panel: mission and objectives, the crew of helper agents, and the project map.
struct IntelView: View {
    @ObservedObject var model: SessionModel
    static let width: CGFloat = 268

    var body: some View {
        let world = model.world
        ZStack(alignment: .leading) {
            Color(nsColor: NSColor(hex: 0x1A0D38))
            Rectangle().fill(Theme.teal.opacity(0.6)).frame(width: 1)
            VStack(alignment: .leading, spacing: 14) {
                mission(world)
                crew(world)
                VStack(alignment: .leading, spacing: 6) {
                    header("MAP", detail: world.location.map { "AT \($0.uppercased())" })
                    CityMap(districts: world.districts, location: world.location)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12)
        }
        .frame(width: Self.width)
        .clipped()
    }

    private func header(_ title: String, detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Theme.display(13)).tracking(2).foregroundStyle(Theme.pink).glow(Theme.pink, radius: 2)
            Spacer(minLength: 6)
            if let detail {
                Text(detail).font(Theme.mono(8.5, weight: .bold)).tracking(0.5).foregroundStyle(Theme.teal).lineLimit(1)
            }
        }
    }

    private func mission(_ world: World) -> some View {
        let done = world.objectives.filter { $0.status == .done }.count
        return VStack(alignment: .leading, spacing: 6) {
            header("MISSION", detail: world.objectives.isEmpty ? nil : "\(done)/\(world.objectives.count) DONE")
            Text(world.mission ?? "No mission yet. Give Claude something to do.")
                .font(Theme.mono(11, weight: world.mission == nil ? .medium : .bold))
                .foregroundStyle(world.mission == nil ? Theme.dim : Theme.text)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if !world.objectives.isEmpty {
                // Show the stretch of the list around the active objective.
                let focus = world.objectives.firstIndex { $0.status == .active } ?? world.objectives.firstIndex { $0.status == .pending } ?? 0
                let start = max(0, min(focus - 2, world.objectives.count - 6))
                ForEach(world.objectives.dropFirst(start).prefix(6)) { objective in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(objective.status == .done ? "✓" : objective.status == .active ? "▸" : "·")
                            .font(Theme.mono(10.5, weight: .heavy))
                            .foregroundStyle(objective.status == .done ? Theme.teal : objective.status == .active ? Theme.yellow : Theme.dim)
                            .frame(width: 10)
                        Text(objective.title).font(Theme.mono(10, weight: objective.status == .active ? .bold : .regular))
                            .foregroundStyle(objective.status == .active ? Theme.yellow : objective.status == .done ? Theme.dim : Theme.text.opacity(0.85))
                            .strikethrough(objective.status == .done, color: Theme.dim)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else if !world.trail.isEmpty {
                // Claude kept no to-do list, so show its latest moves instead.
                ForEach(Array(world.trail.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: 6) {
                        Text(index == 0 ? "▸" : "·").font(Theme.mono(10.5, weight: .heavy))
                            .foregroundStyle(index == 0 ? Theme.orange : Theme.dim).frame(width: 10)
                        Text(step).font(Theme.mono(10, weight: index == 0 ? .bold : .regular))
                            .foregroundStyle(index == 0 ? Theme.orange : Theme.text.opacity(0.7 - Double(index) * 0.1)).lineLimit(1)
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: world.objectives)
    }

    private func crew(_ world: World) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header("CREW", detail: world.crew.isEmpty ? nil : "\(world.activeCrew) OUT")
            if world.crew.isEmpty {
                Text("No helpers out.").font(Theme.mono(10, weight: .medium)).foregroundStyle(Theme.dim)
            }
            // Helpers still out first, then the most recent to report back.
            let shown = (world.crew.filter(\.isOut) + world.crew.filter { !$0.isOut }.reversed()).prefix(4)
            ForEach(Array(shown)) { member in
                HStack(spacing: 7) {
                    ChickView(running: member.isOut).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(member.task).font(Theme.mono(10, weight: .bold))
                            .foregroundStyle(member.isOut ? Theme.text : Theme.dim).lineLimit(1)
                        Text(member.isOut ? "\(member.type.uppercased()) · OUT" : "\(member.type.uppercased()) · BACK")
                            .font(Theme.mono(8, weight: .bold)).tracking(0.5)
                            .foregroundStyle(member.isOut ? Theme.violet : Theme.teal.opacity(0.8)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .help(member.report ?? member.task)
            }
            if world.crew.count > shown.count {
                Text("+ \(world.crew.count - shown.count) MORE").font(Theme.mono(8.5, weight: .bold)).foregroundStyle(Theme.dim)
            }
        }
        .animation(.easeOut(duration: 0.25), value: world.crew)
    }
}

/// A helper agent's chick: trots while out, stands still once back.
struct ChickView: View {
    var running: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !running)) { timeline in
            Canvas { context, size in
                var scene = context
                scene.scaleBy(x: size.width / 22, y: size.height / 22)
                Mascot.chick(&scene, running: running, t: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
    }
}

/// The project as a little skyline: one tower per top-level folder Claude has touched.
struct CityMap: View {
    var districts: [District]
    var location: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            Canvas { context, size in
                let shown = Array(districts.sorted { $0.visits > $1.visits }.prefix(9))
                guard !shown.isEmpty else {
                    context.draw(Text("Nothing visited yet.").font(Theme.mono(10, weight: .medium)).foregroundColor(Theme.dim),
                                 at: CGPoint(x: size.width / 2, y: 20))
                    return
                }
                let columns = 3
                let rows = Int(ceil(Double(shown.count) / Double(columns)))
                let cellW = size.width / CGFloat(columns)
                let cellH = min(size.height / CGFloat(rows), 118)
                let most = Double(shown.map(\.visits).max() ?? 1)

                for (index, district) in shown.enumerated() {
                    let cell = CGRect(x: CGFloat(index % columns) * cellW, y: CGFloat(index / columns) * cellH, width: cellW, height: cellH)
                    let recent = timeline.date.timeIntervalSince(district.lastTouched) < 12
                    let tint = district.edits > 0 ? Theme.pink : Theme.teal
                    let labelH: CGFloat = 16
                    let ground = cell.maxY - labelH
                    let room = cell.height - labelH - 20
                    // Height grows with activity, on a log scale so one busy folder doesn't flatten the rest.
                    let height = max(10, room * CGFloat(0.25 + 0.75 * log(1 + Double(district.visits)) / log(1 + most)))
                    let tower = CGRect(x: cell.midX - cellW * 0.26, y: ground - height, width: cellW * 0.52, height: height)

                    var glow = context
                    if recent { glow.addFilter(.shadow(color: tint.opacity(0.9), radius: 6)) }
                    glow.fill(Path(roundedRect: tower, cornerRadius: 2), with: .linearGradient(
                        Gradient(colors: [tint.opacity(recent ? 0.95 : 0.55), Color(nsColor: NSColor(hex: 0x24134A))]),
                        startPoint: CGPoint(x: 0, y: tower.minY), endPoint: CGPoint(x: 0, y: tower.maxY + 10)))
                    // A lit side face gives the tower a little depth.
                    context.fill(Path { p in
                        p.move(to: CGPoint(x: tower.maxX, y: tower.minY))
                        p.addLine(to: CGPoint(x: tower.maxX + 5, y: tower.minY + 4))
                        p.addLine(to: CGPoint(x: tower.maxX + 5, y: tower.maxY))
                        p.addLine(to: CGPoint(x: tower.maxX, y: tower.maxY))
                        p.closeSubpath()
                    }, with: .color(tint.opacity(0.22)))

                    // Windows: one lit per file recently touched there.
                    let lit = district.files.count
                    let perRow = 3
                    let pane = CGSize(width: tower.width / 5.2, height: 3.2)
                    let floors = max(1, Int((tower.height - 6) / 7))
                    for floor in 0..<floors {
                        for column in 0..<perRow {
                            let n = floor * perRow + column
                            let x = tower.minX + tower.width * (0.14 + 0.29 * CGFloat(column))
                            let y = tower.minY + 5 + CGFloat(floor) * 7
                            context.fill(Path(CGRect(x: x, y: y, width: pane.width, height: pane.height)),
                                         with: .color(n < lit ? Theme.yellow.opacity(0.95) : Theme.background.opacity(0.55)))
                        }
                    }
                    context.fill(Path(CGRect(x: cell.minX + 6, y: ground, width: cell.width - 12, height: 1)), with: .color(Theme.violet.opacity(0.6)))

                    if district.name == location {
                        // The pin bobs over wherever Claude is now.
                        let bob = sin(timeline.date.timeIntervalSinceReferenceDate * 3) * 1.5
                        let tip = CGPoint(x: tower.midX, y: tower.minY - 4 + bob)
                        context.fill(Path { p in
                            p.move(to: tip)
                            p.addLine(to: CGPoint(x: tip.x - 5, y: tip.y - 9))
                            p.addLine(to: CGPoint(x: tip.x + 5, y: tip.y - 9))
                            p.closeSubpath()
                        }, with: .color(Theme.yellow))
                    }
                    let name = district.name.count > 11 ? String(district.name.prefix(10)) + "…" : district.name
                    context.draw(Text(name).font(Theme.mono(8.5, weight: .bold)).foregroundColor(district.name == location ? Theme.yellow : Theme.text.opacity(0.8)),
                                 at: CGPoint(x: cell.midX, y: ground + 8))
                }
            }
        }
        .help("Each tower is a folder Claude has touched. Taller means busier; pink means edited, teal means read; lit windows are recent files.")
    }
}

/// The phone that rings when a helper agent reports back. Ringing, it shows only who
/// is calling. Accept opens the helper's report on the screen; decline or hang-up puts it away.
struct PhoneView: View {
    var call: CrewCall
    var answered: Bool
    /// How many more calls are queued behind this one.
    var waiting = 0
    var accept: () -> Void
    var dismiss: () -> Void
    var minimize: () -> Void = {}
    /// Off only for the snapshot tool, which cannot render scrolling content.
    var scrolls = true
    @State private var appeared = Date()
    @State private var answeredAt = Date()

    static let size = CGSize(width: 182, height: 344)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let age = timeline.date.timeIntervalSince(appeared)
            let ringing = !answered && age < 1.6
            ZStack {
                // Side buttons, behind the body so only their edges show.
                RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: NSColor(hex: 0x3A2A66))).frame(width: 4, height: 34)
                    .offset(x: -Self.size.width / 2 + 0.5, y: -70)
                RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: NSColor(hex: 0x3A2A66))).frame(width: 4, height: 52)
                    .offset(x: Self.size.width / 2 - 0.5, y: -50)
                RoundedRectangle(cornerRadius: 34, style: .continuous).fill(Color(nsColor: NSColor(hex: 0x07040F)))
                RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(
                    LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x6A5A99)), Color(nsColor: NSColor(hex: 0x24134A)), Color(nsColor: NSColor(hex: 0x6A5A99))],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 3)
                ZStack {
                    wallpaper
                    VStack(spacing: 0) {
                        statusBar
                        if answered {
                            onCall(seconds: timeline.date.timeIntervalSince(answeredAt))
                        } else {
                            incoming(age: age, ringing: ringing)
                        }
                        Capsule().fill(Theme.text.opacity(0.55)).frame(width: 56, height: 3.5).padding(.bottom, 6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                .padding(7)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .glow(Theme.teal, radius: ringing ? 7 : 3)
            // The buzz of a phone vibrating on a table, fading out as the ring ends.
            .rotationEffect(.degrees(ringing ? sin(age * 52) * 2.4 * (1.6 - age) / 1.6 : 0))
            .offset(x: ringing ? sin(age * 44) * 2.2 * (1.6 - age) / 1.6 : 0)
        }
        .onAppear { appeared = Date() }
        // The same phone stays up as calls change; a new caller makes it ring again.
        .onChange(of: call.number) { _, _ in appeared = Date() }
        .onChange(of: answered) { _, now in if now { answeredAt = Date() } }
    }

    private var wallpaper: some View {
        ZStack {
            LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x2B1055)), Theme.background], startPoint: .top, endPoint: .bottom)
            if let art = Art.image("tayelet") {
                Image(nsImage: art).resizable().scaledToFill()
                    .frame(width: Self.size.width - 14, height: Self.size.height - 14).clipped()
                    .blur(radius: 5).opacity(0.5)
                Theme.background.opacity(answered ? 0.86 : 0.74)
            }
        }
    }

    private var statusBar: some View {
        HStack {
            Text(Self.clock.string(from: Date())).font(.system(size: 9.5, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text)
            Spacer()
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<4, id: \.self) { bar in
                    RoundedRectangle(cornerRadius: 0.5).fill(Theme.text).frame(width: 2.5, height: 3 + CGFloat(bar) * 1.8)
                }
            }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.text.opacity(0.8), lineWidth: 0.8).frame(width: 17, height: 8.5)
                RoundedRectangle(cornerRadius: 1).fill(Theme.teal).frame(width: 11, height: 5.5).padding(.leading, 1.5)
            }
        }
        .padding(.horizontal, 16).padding(.top, 9)
        .overlay(alignment: .top) { Capsule().fill(.black).frame(width: 52, height: 15).padding(.top, 6) }
    }

    /// The ringing screen: caller only.
    @ViewBuilder private func incoming(age: Double, ringing: Bool) -> some View {
        topRow(title: "INCOMING CALL").padding(.top, 20)
        ZStack {
            ForEach(0..<3, id: \.self) { ring in
                let phase = ((age * 1.1) + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                Circle().strokeBorder(Theme.teal.opacity(0.7 * (1 - phase)), lineWidth: 1.5)
                    .frame(width: 72 + 50 * phase, height: 72 + 50 * phase)
            }
            Circle().fill(LinearGradient(colors: [Theme.pink, Theme.orange, Theme.yellow], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 76, height: 76)
            Circle().fill(Color(nsColor: NSColor(hex: 0x1D0F3D))).frame(width: 69, height: 69)
            ChickView(running: ringing).frame(width: 52, height: 52).offset(x: 2, y: 2)
        }
        .frame(height: 128).padding(.top, 6)
        Text(call.task).font(.system(size: 14.5, weight: .bold, design: .rounded)).foregroundStyle(Theme.text)
            .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12)
        Text(call.type.uppercased()).font(Theme.mono(8.5, weight: .bold)).tracking(1.5).foregroundStyle(Theme.violet).padding(.top, 3)
        Spacer(minLength: 4)
        HStack(spacing: 44) {
            callButton("phone.down.fill", label: "DECLINE", color: Theme.red, pulse: false, age: age, action: dismiss)
            callButton("phone.fill", label: "ACCEPT", color: Color(nsColor: NSColor(hex: 0x3DF5B0)), pulse: true, age: age, action: accept)
        }
        .padding(.bottom, 10)
    }

    /// After accepting: the helper's report, and a hang-up button.
    @ViewBuilder private func onCall(seconds: TimeInterval) -> some View {
        HStack(spacing: 7) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 28, height: 28)
                Circle().fill(Color(nsColor: NSColor(hex: 0x1D0F3D))).frame(width: 25, height: 25)
                ChickView(running: false).frame(width: 19, height: 19)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(call.task).font(.system(size: 10.5, weight: .bold, design: .rounded)).foregroundStyle(Theme.text).lineLimit(1)
                Text("ON CALL  \(formatDuration(seconds))").font(Theme.mono(7.5, weight: .bold)).tracking(1).foregroundStyle(Color(nsColor: NSColor(hex: 0x3DF5B0)))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.top, 20)
        .overlay(alignment: .topTrailing) { hideButton.padding(.top, 20).padding(.trailing, 9) }
        Group {
            if scrolls {
                ScrollView(.vertical, showsIndicators: true) { reportText.textSelection(.enabled) }
            } else {
                reportText.frame(maxHeight: .infinity, alignment: .top).clipped()
            }
        }
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.10)))
        .padding(.horizontal, 9).padding(.top, 8)
        callButton("phone.down.fill", label: "HANG UP", color: Theme.red, pulse: false, age: 0, action: dismiss)
            .padding(.top, 8).padding(.bottom, 8)
    }

    /// Title in the middle, the hide button on the right, and the queue count under the title.
    private func topRow(title: String) -> some View {
        VStack(spacing: 3) {
            Text(title).font(Theme.mono(8.5, weight: .heavy)).tracking(2.5).foregroundStyle(Theme.teal)
            if waiting > 0 {
                Text("+\(waiting) WAITING").font(Theme.mono(7.5, weight: .heavy)).tracking(1.5).foregroundStyle(Theme.background)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Theme.yellow))
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) { hideButton.padding(.trailing, 9) }
    }

    /// Tucks the phone away without answering; calls keep queuing.
    private var hideButton: some View {
        Button(action: minimize) {
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.text)
                .frame(width: 20, height: 20).background(Circle().fill(Color.white.opacity(0.16)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Hide the phone. Calls wait until you bring it back.")
    }

    private var reportText: some View {
        Text(call.detail ?? call.report ?? "The helper finished without leaving a report.")
            .font(.system(size: 10.5, weight: .regular, design: .rounded)).foregroundStyle(Theme.text.opacity(0.95))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
    }

    private func callButton(_ symbol: String, label: String, color: Color, pulse: Bool, age: Double, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    Circle().fill(color).frame(width: 40, height: 40).glow(color, radius: pulse ? 6 : 2)
                    Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.background)
                }
                .scaleEffect(pulse ? 1 + 0.08 * abs(sin(age * 7)) : 1)
                Text(label).font(Theme.mono(7, weight: .heavy)).tracking(1).foregroundStyle(Theme.text.opacity(0.8))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

/// Hosts the one phone in its own clickable view at the bottom right of the window:
/// either the phone itself, or a small tab when it has been hidden.
struct PhoneContainer: View {
    @ObservedObject var model: SessionModel
    var accept: () -> Void
    var dismiss: () -> Void
    var minimize: () -> Void
    var restore: () -> Void

    static let phoneSize = CGSize(width: PhoneView.size.width + 28, height: PhoneView.size.height + 28)
    static let tabSize = CGSize(width: 150, height: 44)

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            if let call = model.phone, model.phoneShown {
                if model.phoneMinimized {
                    PhoneTab(count: 1 + model.waitingCalls.count, action: restore)
                        .padding(.trailing, 10).padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    PhoneView(call: call, answered: model.phoneAnswered, waiting: model.waitingCalls.count,
                              accept: accept, dismiss: dismiss, minimize: minimize)
                        .padding(14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.spring(duration: 0.35), value: model.phone == nil)
        .animation(.spring(duration: 0.3), value: model.phoneMinimized)
        .animation(.easeOut(duration: 0.2), value: model.phoneShown)
    }
}

/// The hidden phone: a small tab showing how many calls are waiting.
struct PhoneTab: View {
    var count: Int
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "phone.fill").font(.system(size: 12, weight: .bold))
                Text(count == 1 ? "1 CALL" : "\(count) CALLS").font(Theme.mono(10.5, weight: .heavy)).tracking(1)
                Image(systemName: "chevron.up").font(.system(size: 8, weight: .heavy))
            }
            .foregroundStyle(Theme.background)
            .padding(.horizontal, 12).frame(height: 28)
            .background(Capsule().fill(Color(nsColor: NSColor(hex: 0x3DF5B0))))
            .glow(Color(nsColor: NSColor(hex: 0x3DF5B0)), radius: hovering ? 7 : 3)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .onHover { hovering = $0 }
        .help("Show the phone")
    }
}

/// The card shown when a turn dies on an error or Claude Code crashes.
struct WipeoutView: View {
    var wipeout: Wipeout

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x3A0A2A)).opacity(0.93), Theme.background.opacity(0.95)], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 14) {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    Canvas { context, size in
                        var scene = context
                        scene.scaleBy(x: size.width / 96, y: size.height / 60)
                        Mascot.wipeout(&scene, t: timeline.date.timeIntervalSinceReferenceDate)
                    }
                }
                .frame(width: 240, height: 150)
                Text("WIPEOUT").font(Theme.display(76)).tracking(8)
                    .foregroundStyle(LinearGradient(colors: [Theme.red, Theme.pink, Theme.violet], startPoint: .top, endPoint: .bottom))
                    .glow(Theme.red, radius: 12)
                    .rotationEffect(.degrees(-3))
                Text(wipeout.reason.uppercased()).font(Theme.mono(13, weight: .heavy)).tracking(2).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, 40)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The session's totals, shown when it ends normally.
struct GameOverStats: Equatable {
    var seconds: TimeInterval
    var turns: Int
    var toolCalls: Int
    var filesEdited: Int
    var helpers: Int
    var costUSD: Double?
}

struct GameOverView: View {
    var stats: GameOverStats
    /// Mention /insights: enough sessions have passed for a report to be worth reading.
    var insights = false

    private var rows: [(String, String)] {
        var rows = [("TIME", formatDuration(stats.seconds)), ("TURNS", "\(stats.turns)"), ("TOOL CALLS", "\(stats.toolCalls)"),
                    ("FILES EDITED", "\(stats.filesEdited)"), ("HELPERS USED", "\(stats.helpers)")]
        if let cost = stats.costUSD { rows.append(("COST", formatCost(cost))) }
        return rows
    }

    var body: some View {
        ZStack {
            DuskScene(sun: 1).opacity(0.5)
            Theme.background.opacity(0.78)
            VStack(spacing: 16) {
                Text("GAME OVER").font(Theme.display(70)).tracking(8)
                    .foregroundStyle(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .top, endPoint: .bottom))
                    .glow(Theme.pink, radius: 12)
                Text("SESSION COMPLETE").font(Theme.mono(11, weight: .bold)).tracking(5).foregroundStyle(Theme.text.opacity(0.8))
                VStack(spacing: 5) {
                    ForEach(rows, id: \.0) { row in
                        HStack {
                            Text(row.0).font(Theme.display(14)).tracking(1.5).foregroundStyle(Theme.text)
                            Spacer()
                            Text(row.1).font(Theme.mono(15, weight: .heavy)).foregroundStyle(Theme.teal)
                        }
                        .padding(.horizontal, 18).frame(height: 28)
                        .background(Slant().fill(Color(nsColor: NSColor(hex: 0x24134A)).opacity(0.9)))
                    }
                }
                .frame(width: 360)
                if insights {
                    Text("◆ INSIDE INFO   Next session, try /insights: a report on how you work with Claude.")
                        .font(Theme.mono(10.5, weight: .bold)).foregroundStyle(Theme.yellow)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .overlay(Capsule().strokeBorder(Theme.yellow.opacity(0.6), lineWidth: 1))
                }
                Text("RUN AGAIN OR CLOSE, BOTTOM RIGHT").font(Theme.mono(10, weight: .bold)).tracking(2).foregroundStyle(Theme.text.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
