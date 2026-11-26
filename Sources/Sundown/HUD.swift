import SwiftUI
import SundownCore

/// Five markers, one lit per 20% of Claude's context in use. The fifth pulses.
struct HeatView: View {
    var heat: Int
    @State private var pulse = false

    private static let colors: [Color] = [Theme.yellow, Theme.orange, Theme.orange, Theme.pink, Theme.red]

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<SessionState.heatMarkers, id: \.self) { index in
                let lit = index < heat
                Rectangle()
                    .fill(lit ? Self.colors[index] : Color.clear)
                    .overlay(Rectangle().strokeBorder(Theme.text.opacity(lit ? 0.9 : 0.35), lineWidth: lit ? 1 : 1.5))
                    .frame(width: 10, height: 10)
                    .rotationEffect(.degrees(45))
                    .glow(lit ? Self.colors[index] : .clear, radius: 3)
                    .opacity(lit && index == 4 && pulse ? 0.35 : 1)
            }
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever()) { pulse = true } }
        .help("Heat: Claude's context window in use, one marker per 20%")
    }
}

/// The strip across the top: wordmark, folder, heat, cost and model.
struct TitleBand: View {
    @ObservedObject var model: SessionModel
    @State private var pulse = false

    static let height: CGFloat = 38

    var body: some View {
        let state = model.state
        ZStack {
            LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x3A1160)), Color(nsColor: NSColor(hex: 0x7A1F7A)),
                                    Color(nsColor: NSColor(hex: 0xB03A5B))],
                           startPoint: .leading, endPoint: .trailing)
            Theme.pink.opacity(state.phase == .waitingOnUser && model.hudVisible ? (pulse ? 0.75 : 0.15) : 0)
            if model.hudVisible {
                HStack(spacing: 14) {
                    Wordmark(size: 13).fixedSize()
                    Text("TLV").font(Theme.mono(9, weight: .heavy)).tracking(1).foregroundStyle(Theme.background)
                        .padding(.horizontal, 5).padding(.vertical, 1.5).background(Capsule().fill(Theme.teal)).fixedSize()
                    Text(model.folder.tildePath)
                        .font(Theme.mono(11.5, weight: .medium)).foregroundStyle(Theme.text.opacity(0.85))
                        .lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 8)
                    HeatView(heat: state.heat)
                    if let cost = state.costUSD {
                        Text(formatCost(cost))
                            .font(Theme.mono(13, weight: .heavy)).foregroundStyle(Theme.yellow)
                            .contentTransition(.numericText()).animation(.easeOut(duration: 0.4), value: cost)
                            .glow(Theme.orange, radius: 3)
                            .help("Estimated cost of this session")
                    }
                    if let name = state.model, !model.compact {
                        Text(name.uppercased())
                            .font(Theme.mono(10.5, weight: .bold)).tracking(1.5).foregroundStyle(Theme.teal)
                            .lineLimit(1).fixedSize()
                    }
                }
                .padding(.leading, 82).padding(.trailing, 14)
            }
            VStack { Spacer(); Rectangle().fill(Theme.pink.opacity(0.9)).frame(height: 1.5).glow(Theme.pink, radius: 3) }
        }
        .frame(height: Self.height)
        .ignoresSafeArea()
        .onAppear { withAnimation(.easeInOut(duration: 0.55).repeatForever()) { pulse = true } }
    }
}

/// A dial that sweeps while Claude works and shows a fading blip per tool call.
struct RadarView: View {
    var blips: [Blip]
    var working: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !working && blips.isEmpty)) { timeline in
            Canvas { context, size in
                let now = timeline.date
                let radius = min(size.width, size.height) / 2 - 1
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let dial = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dial), with: .color(Theme.background.opacity(0.85)))
                context.stroke(Path(ellipseIn: dial.insetBy(dx: radius * 0.45, dy: radius * 0.45)),
                               with: .color(Theme.teal.opacity(0.25)), lineWidth: 1)

                if working {
                    let angle = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4 * 2 * .pi
                    var sweep = context
                    sweep.clip(to: Path(ellipseIn: dial))
                    let wedge = Path { p in
                        p.move(to: centre)
                        p.addArc(center: centre, radius: radius, startAngle: .radians(angle - 0.9), endAngle: .radians(angle), clockwise: false)
                        p.closeSubpath()
                    }
                    sweep.fill(wedge, with: .conicGradient(
                        Gradient(colors: [Theme.teal.opacity(0), Theme.teal.opacity(0.55)]),
                        center: centre, angle: .radians(angle - 0.9)))
                    sweep.stroke(Path { p in
                        p.move(to: centre)
                        p.addLine(to: CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius))
                    }, with: .color(Theme.teal), lineWidth: 1.2)
                }

                for blip in blips {
                    let age = now.timeIntervalSince(blip.at) / SessionState.blipLifetime
                    guard age < 1 else { continue }
                    let point = CGPoint(x: centre.x + cos(blip.angle) * radius * blip.radius,
                                        y: centre.y + sin(blip.angle) * radius * blip.radius)
                    let dot = CGRect(x: point.x - 2.2, y: point.y - 2.2, width: 4.4, height: 4.4)
                    context.fill(Path(ellipseIn: dot), with: .color(Theme.color(for: blip.kind).opacity(1 - max(0, age) * 0.85)))
                }
                context.stroke(Path(ellipseIn: dial), with: .color(Theme.teal.opacity(working ? 0.95 : 0.5)), lineWidth: 1.5)
            }
        }
        .help("Radar: sweeps while Claude works. Blips are tool calls: teal read, pink edit, orange shell, cream web, violet helper agent")
    }
}

/// The strip across the bottom: radar and what Claude is doing now.
struct JobBand: View {
    @ObservedObject var model: SessionModel
    var runAgain: () -> Void
    var close: () -> Void
    var cancelQueued: () -> Void = {}
    var sendQueued: () -> Void = {}
    var openWheel: () -> Void = {}
    var openLoadout: () -> Void = {}
    var openRadio: () -> Void = {}
    var toggleIntel: () -> Void = {}
    var openStash: () -> Void = {}
    var acceptTip: () -> Void = {}
    var dismissTip: () -> Void = {}
    var muteTip: () -> Void = {}
    var toggleSize: () -> Void = {}
    var toggleTrip: () -> Void = {}
    var openMCP: () -> Void = {}
    @ObservedObject var arsenal = ArsenalStore.shared

    static let height: CGFloat = 44
    /// Height in the normal view, with big labelled buttons.
    static let tallHeight: CGFloat = 78

    private var stashHelp: String {
        guard !Prefs.stashPlain else { return "The Stash: every command (⌘J)" }
        let count = arsenal.progress.count(in: model.weapons)
        let level = Arsenal.level(xp: arsenal.progress.xp(in: model.weapons))
        return "The Stash: level \(level.level), \(count.found) of \(count.total) found (⌘J)"
    }

    private var accent: Color {
        switch model.state.phase {
        case .noSignal: return Theme.dim
        case .idle: return Theme.teal
        case .working: return Theme.orange
        case .waitingOnUser: return Theme.pink
        }
    }

    var body: some View {
        ZStack {
            Color(nsColor: NSColor(hex: 0x1D0F3D))
            VStack { Rectangle().fill(Theme.teal.opacity(0.7)).frame(height: 1); Spacer() }
            HStack(spacing: 12) {
                if model.ended != nil {
                    Text("SESSION ENDED").font(Theme.display(15)).tracking(2).foregroundStyle(Theme.orange)
                    Spacer()
                    BandButton(title: "RUN AGAIN", color: Theme.teal, action: runAgain)
                    BandButton(title: "CLOSE", color: Theme.pink, action: close)
                } else {
                    let big = model.bigBand
                    if !model.compact {
                        RadarView(blips: model.state.blips, working: model.state.phase == .working)
                            .frame(width: big ? 50 : 32, height: big ? 50 : 32)
                    }
                    MascotView(activity: model.state.activity, celebrating: model.banner != nil, hopUntil: model.hopUntil, stumbleUntil: model.stumbleUntil)
                        .frame(width: big ? 78 : 48, height: big ? 65 : 40)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: openWheel)
                    // A tip-off, an acquired line or a short notice takes the job text's place.
                    if let tip = model.tip {
                        TipChip(tip: tip, weapon: model.weapons.first { $0.id == tip.weaponID },
                                short: model.windowWidth < (model.intelShown ? 1180 : 900), accept: acceptTip, dismiss: dismissTip, mute: muteTip)
                            .layoutPriority(1)
                    } else if let notice = model.notice {
                        Text(notice).font(Theme.mono(12, weight: .bold)).foregroundStyle(Theme.orange).lineLimit(1)
                    } else {
                        Text("NOW ▸").font(Theme.display(big ? 17 : 14)).foregroundStyle(Theme.pink).glow(Theme.pink, radius: 3).fixedSize()
                        Text(model.state.job)
                            .font(Theme.mono(big ? 14 : 12.5, weight: .bold)).foregroundStyle(accent)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if let queued = model.queued {
                        HStack(spacing: 6) {
                            // Waiting only on the prompt: the app may be wrong that it has text, so offer to send anyway.
                            Button(action: model.queuedNote == nil ? cancelQueued : sendQueued) {
                                HStack(spacing: 5) {
                                    Text(model.queuedNote == nil ? "QUEUED ▸" : "WAITING ▸").font(Theme.mono(9.5, weight: .bold)).tracking(1).foregroundStyle(Theme.text.opacity(0.65))
                                    Text(queued).font(Theme.mono(11, weight: .heavy)).foregroundStyle(Theme.yellow).lineLimit(1)
                                    if model.queuedNote != nil {
                                        Text("SEND NOW").font(Theme.mono(9, weight: .heavy)).foregroundStyle(Theme.background)
                                            .padding(.horizontal, 5).padding(.vertical, 1.5).background(Capsule().fill(Theme.yellow))
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help(model.queuedNote == nil ? "Will be typed when Claude finishes this turn. Click to cancel."
                                                          : "Waiting for an empty prompt. Click to type it now anyway.")
                            Button(action: cancelQueued) {
                                Text("✕").font(Theme.mono(10, weight: .heavy)).foregroundStyle(Theme.pink).frame(width: 16, height: 16).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("Cancel").accessibilityLabel("Cancel the queued command")
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(Theme.yellow.opacity(0.6), lineWidth: 1))
                        .fixedSize()
                    }
                    // A tip needs the room more than the dials do while it is up.
                    if model.tip == nil || model.windowWidth >= 1500 {
                        if let limit = model.state.fiveHour { LimitGauge(label: "5H", limit: limit, asOf: model.state.limitsAt) }
                        if let limit = model.state.week { LimitGauge(label: "WEEK", limit: limit, asOf: model.state.limitsAt) }
                    }
                    if big {
                        DockButton(symbol: "radio.fill", title: "RADIO", keys: "⌘R", color: Theme.yellow,
                                   help: "Radio: play, pause, skip and pick a station (⌘R)", action: openRadio)
                        if !model.plainShell {
                            DockButton(symbol: "circle.hexagongrid.fill", title: "COMMANDS", keys: "⌘K", color: Theme.pink,
                                       help: "Command wheel: model, effort, mode, compact, clear, resume and your pins (⌘K)", action: openWheel)
                        }
                        DockButton(symbol: "shippingbox.fill", title: "STASH", keys: "⌘J", color: Theme.orange,
                                   progress: Prefs.stashPlain ? nil : Arsenal.level(xp: arsenal.progress.xp(in: model.weapons)).fraction,
                                   help: stashHelp, action: openStash)
                        DockButton(symbol: "slider.horizontal.3", title: "LOADOUT", keys: "⌘P", color: Theme.teal,
                                   help: "Loadout: restart Claude with another model, effort or permissions (⌘P)", action: openLoadout)
                        DockButton(symbol: "sidebar.right", title: "INTEL", keys: "⌘I", color: Theme.violet, lit: model.intelWanted,
                                   help: "Show or hide the Intel sidebar: mission, crew and map (⌘I)", action: toggleIntel)
                        if model.windowWidth >= 1400 {
                            DockButton(symbol: "server.rack", title: "MCP", keys: "⌘⇧S", color: Theme.teal,
                                       help: "MCP servers: see which are connected, add and remove (⌘⇧S)", action: openMCP)
                        }
                        if !model.plainShell {
                            DockButton(symbol: "hurricane", title: "TRIP", keys: "⌘⇧M", color: Theme.red,
                                       help: "Trip: psychedelic visuals while Claude works; you come back when it finishes (⌘⇧M)", action: toggleTrip)
                        }
                    } else {
                        RadioButton(compact: !model.roomyBand, action: openRadio)
                        if !model.plainShell {
                            HUDButton(glyph: "◎", title: "COMMANDS", keys: "⌘K", color: Theme.pink, compact: !model.roomyBand, action: openWheel)
                        }
                        HUDButton(glyph: "✦", title: "STASH", keys: "⌘J", color: Theme.yellow, compact: !model.roomyBand, help: stashHelp, action: openStash)
                        HUDButton(glyph: "≡", title: "LOADOUT", keys: "⌘P", color: Theme.teal, compact: !model.roomyBand, action: openLoadout)
                        HUDButton(glyph: "◧", title: "INTEL", keys: "⌘I", color: Theme.violet, compact: !model.roomyBand, action: toggleIntel)
                        if !model.plainShell {
                            HUDButton(glyph: "✺", title: "TRIP", keys: "⌘⇧M", color: Theme.red, compact: !model.roomyBand,
                                      help: "Trip: psychedelic visuals while Claude works (⌘⇧M)", action: toggleTrip)
                        }
                    }
                    if model.plainShell {
                        Text("PLAIN SHELL").font(Theme.mono(10, weight: .bold)).tracking(1.5).foregroundStyle(Theme.dim).fixedSize()
                    }
                    if model.windowWidth >= 900 {
                        Button(action: toggleSize) {
                            Image(systemName: big ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(Theme.text.opacity(0.7)).frame(width: 18, height: big ? 58 : 26)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled()
                        .help(big ? "Compact strip: small buttons" : "Normal strip: big buttons")
                        .accessibilityLabel(big ? "Switch to compact strip" : "Switch to normal strip")
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: model.bandHeight)
    }
}

/// A big labelled button in the normal bottom strip: picture, name and shortcut.
struct DockButton: View {
    var symbol: String
    var title: String
    var keys: String
    var color: Color
    /// Shown as switched on (the Intel sidebar is open).
    var lit = false
    /// A thin bar along the bottom: progress through the current level.
    var progress: Double?
    var help: String
    var action: () -> Void
    @State private var hovering = false

    private var name: String { NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "square.grid.2x2.fill" : symbol }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: name).font(.system(size: 20, weight: .heavy)).frame(height: 24)
                    .foregroundStyle(hovering || lit ? Theme.ink : color)
                Text(title).font(Theme.poster(13.5)).foregroundStyle(hovering || lit ? Theme.ink : Theme.text)
                Text(keys).font(Theme.mono(8.5, weight: .heavy)).foregroundStyle(hovering || lit ? Theme.ink.opacity(0.7) : color.opacity(0.9))
            }
            .frame(width: 84, height: 58)
            .background {
                // A cut plate with a hard shadow in its own colour; it presses in under the pointer.
                let press: CGFloat = hovering ? 3 : 0
                ZStack {
                    Slip(lean: 7).fill(hovering || lit ? Theme.ink : color).offset(x: 4, y: 4)
                    Slip(lean: 7).fill(hovering || lit ? color : Color(nsColor: NSColor(hex: 0x24134A))).offset(x: press, y: press)
                    Slip(lean: 7).stroke(hovering || lit ? Theme.ink : color, lineWidth: 2).offset(x: press, y: press)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let progress {
                    Rectangle().fill(Theme.teal).frame(width: max(4, 60 * min(1, progress)), height: 3).padding(.leading, 10).padding(.bottom, 4)
                }
            }
            .padding(.trailing, 4).padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().fixedSize()
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .animation(.easeOut(duration: 0.08), value: hovering)
    }
}

/// A small outlined button in the bottom strip that opens one of the menus.
struct HUDButton: View {
    var glyph: String
    var title: String
    var keys: String
    var color: Color
    var compact: Bool
    var help: String?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(glyph).font(.system(size: 13, weight: .heavy))
                if !compact { Text(title).font(Theme.mono(10, weight: .heavy)).tracking(1) }
            }
            .foregroundStyle(hovering ? Theme.background : color)
            .padding(.horizontal, compact ? 8 : 10).frame(height: 26)
            .background(Capsule().fill(hovering ? color : Color.clear))
            .overlay(Capsule().strokeBorder(color.opacity(0.85), lineWidth: 1.2))
            .glow(hovering ? color : .clear, radius: 4)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .onHover { hovering = $0 }
        .help(help ?? "\(title.capitalized) (\(keys))")
        .accessibilityLabel(help ?? title.capitalized)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

struct BandButton: View {
    var title: String
    var color: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(Theme.mono(11, weight: .heavy)).tracking(1.5).foregroundStyle(Theme.background)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(color).clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

/// The card shown across the terminal when Claude finishes a turn.
struct BannerView: View {
    var summary: TurnSummary

    private var details: String {
        var parts = [formatDuration(summary.seconds),
                     "\(summary.toolCalls) TOOL CALL\(summary.toolCalls == 1 ? "" : "S")"]
        if let cost = summary.costUSD { parts.append(formatCost(cost)) }
        return parts.joined(separator: "   ·   ")
    }

    var body: some View {
        VStack(spacing: 4) {
            Text("JOB DONE")
                .font(Theme.display(58)).tracking(6)
                .foregroundStyle(Theme.text)
                .shadow(color: Theme.background.opacity(0.9), radius: 0, x: 3, y: 3)
            Text(details).font(Theme.mono(14, weight: .heavy)).tracking(2).foregroundStyle(Theme.background)
        }
        .padding(.horizontal, 90).padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [Theme.pink, Theme.orange, Theme.yellow], startPoint: .leading, endPoint: .trailing)
                .overlay(VStack { Rectangle().fill(Theme.text).frame(height: 3); Spacer(); Rectangle().fill(Theme.text).frame(height: 3) })
        )
        .glow(Theme.pink, radius: 14)
        .rotationEffect(.degrees(-4))
        .scaleEffect(x: 1.15, y: 1)
    }
}

/// Everything drawn over the terminal: the banner, and the intro when this window owns it.
struct OverlayView: View {
    @ObservedObject var model: SessionModel
    var endTrip: () -> Void = {}
    @ObservedObject var gate = IntroGate.shared

    var body: some View {
        ZStack {
            if let stats = model.gameOver, model.menu == nil {
                GameOverView(stats: stats, insights: model.insightsNudge).transition(.opacity)
            }
            if let wipeout = model.wipeout, model.menu == nil {
                WipeoutView(wipeout: wipeout).transition(.opacity)
            }
            if let celebration = model.celebration, !model.overlayOpen {
                CelebrationView(card: celebration.card, start: celebration.start).transition(.opacity)
            }
            if let banner = model.banner, model.hudVisible {
                BannerView(summary: banner)
                    .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity))
            }
            if let menu = model.menu {
                LoadoutView(model: menu, overTerminal: true).transition(.opacity)
            }
            if let wheel = model.wheel {
                WheelView(model: wheel).transition(.opacity)
            }
            if let stash = model.stash {
                StashView(model: stash).padding(.top, TitleBand.height).transition(.opacity)
            }
            if let mcp = model.mcp {
                MCPPanel(model: mcp).padding(.top, TitleBand.height).transition(.opacity)
            }
            if model.radioOpen {
                RadioView(close: { model.radioOpen = false }).transition(.opacity)
            }
            if let trip = model.trip {
                TripView(session: trip, control: model.tripControl, job: model.state.job, working: model.state.phase == .working, end: endTrip)
                    .transition(.opacity)
            }
            if gate.owner == ObjectIdentifier(model) {
                LaunchIntro().transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.spring(duration: 0.35), value: model.banner)
        .animation(.easeOut(duration: 0.18), value: model.menu == nil)
        .animation(.easeOut(duration: 0.15), value: model.wheel == nil)
        .animation(.easeOut(duration: 0.15), value: model.radioOpen)
        .animation(.easeOut(duration: 0.15), value: model.stash == nil)
        .animation(.easeOut(duration: 0.15), value: model.mcp == nil)
        .animation(.easeOut(duration: 0.4), value: model.trip == nil)
        .animation(.easeOut(duration: 0.3), value: model.wipeout)
        .animation(.easeOut(duration: 0.4), value: model.gameOver)
        .animation(.easeOut(duration: 0.35), value: gate.owner)
        .ignoresSafeArea()
    }
}
