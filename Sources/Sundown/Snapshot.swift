import AppKit
import SwiftUI
import SwiftTerm
import SundownCore

/// Developer aid: `Sundown --snapshot <folder>` renders the HUD pieces to PNG files
/// with sample data, so the look can be checked without driving a live session.
@MainActor
enum Snapshot {
    static func run(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()

        let working = SessionModel(folder: URL(fileURLWithPath: NSHomeDirectory() + "/Projects/my-app"))
        for event: SessionEvent in [
            .sessionStart, .status(StatusSnapshot(model: "Fable 5.2", costUSD: 1.0, contextFraction: 0.63,
                                                   fiveHour: UsageLimit(fraction: 0.62), week: UsageLimit(fraction: 0.93))), .promptSubmitted,
            .toolStarted(kind: .read, name: "Read", target: "src/auth/login.ts"),
            .toolStarted(kind: .shell, name: "Bash", target: "npm test"),
            .toolStarted(kind: .web, name: "WebFetch", target: "https://example.com"),
            .toolStarted(kind: .agent, name: "Agent", target: "Find the bug"),
            .toolStarted(kind: .edit, name: "Edit", target: "src/auth/login.ts"),
            .status(StatusSnapshot(costUSD: 1.24)),
        ] { working.state.apply(event, now: now) }

        let waiting = SessionModel(folder: working.folder)
        waiting.state = working.state
        waiting.state.apply(.status(StatusSnapshot(contextFraction: 1.0)), now: now)
        waiting.state.apply(.needsAttention(message: "Claude needs your permission to use Bash"), now: now)
        waiting.columns = 80

        let silent = SessionModel(folder: working.folder)

        var done = working.state
        done.apply(.turnFinished, now: now.addingTimeInterval(42))

        var showRadioLine = false
        func window(_ model: SessionModel, banner: TurnSummary? = nil, width: CGFloat = 1000, height: CGFloat = 560) -> some View {
            VStack(spacing: 0) {
                TitleBand(model: model)
                if RadioModel.shared.lineVisible && showRadioLine { RadioLine(openDial: {}) }
                ZStack {
                    DuskScene(sun: 1)
                    Theme.background.opacity(Theme.terminalBackgroundOpacity)
                    Text("> fix the login bug\n\n⏺ Reading src/auth/login.ts\n⏺ Editing src/auth/login.ts")
                        .font(Theme.mono(13, weight: .regular)).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(14)
                    if let banner { BannerView(summary: banner) }
                }
                .clipped()
                .overlay(alignment: .trailing) { if model.intelShown { IntelView(model: model) } }
                JobBand(model: model, runAgain: {}, close: {})
            }
            .frame(width: width, height: height)
        }

        save(window(working), "window-working", in: folder)
        let slim = SessionModel(folder: working.folder)
        slim.state = working.state
        slim.bandCompact = true
        save(window(slim, height: 300), "window-compact-strip", in: folder)
        let wideBig = SessionModel(folder: working.folder)
        wideBig.state = working.state
        wideBig.windowWidth = 1240
        wideBig.bandCompact = false
        save(window(wideBig, width: 1240, height: 300), "window-normal-strip", in: folder)
        save(window(working, banner: done.lastTurn), "window-job-done", in: folder)
        save(window(waiting, width: 640, height: 400), "window-your-move-narrow", in: folder)
        save(window(silent), "window-no-signal", in: folder)
        save(IntroStill().frame(width: 1000, height: 600), "intro", in: folder)
        save(mascotSheet(), "mascot", in: folder)
        let busy = SessionModel(folder: working.folder)
        busy.state = working.state
        busy.windowWidth = 1300
        let root = working.folder.path
        let script: [WorldEvent] = [
            .mission("Fix the login bug and add a regression test"),
            .objectiveAdded(id: "1", title: "Reproduce the failing login"), .objectiveAdded(id: "2", title: "Patch token refresh in auth"),
            .objectiveAdded(id: "3", title: "Add a regression test"), .objectiveAdded(id: "4", title: "Run the full suite"),
            .objectiveUpdated(id: "1", status: .done, title: nil, removed: false), .objectiveUpdated(id: "2", status: .active, title: nil, removed: false),
            .agentStarted(id: "t1", type: "Explore", task: "Find token refresh callers"), .agentStarted(id: "t2", type: "Plan", task: "Plan the test"),
            .agentReported(agentID: nil, type: "Explore", report: "Three callers: session.ts, api.ts and middleware.ts. Only api.ts skips the expiry check."),
            .fileTouched(path: root + "/src/auth/login.ts", kind: .read), .fileTouched(path: root + "/src/auth/token.ts", kind: .edit),
            .fileTouched(path: root + "/src/api.ts", kind: .edit), .fileTouched(path: root + "/tests/login.test.ts", kind: .read),
            .fileTouched(path: root + "/package.json", kind: .read), .fileTouched(path: root + "/docs/auth.md", kind: .read),
            .fileTouched(path: root + "/src/session.ts", kind: .read), .fileTouched(path: root + "/src/auth/token.ts", kind: .edit),
            .toolUsed(label: "Edit token.ts"), .turnFinished,
        ]
        for event in script { busy.world.apply(event, now: now) }
        busy.phone = busy.world.lastCall
        save(ZStack(alignment: .bottomTrailing) {
            window(busy, width: 1300, height: 760)
            PhoneView(call: busy.phone!, answered: false, accept: {}, dismiss: {}).padding(.trailing, IntelView.width + 18).padding(.bottom, JobBand.height + 14)
        }.frame(width: 1300, height: 760), "intel-and-phone", in: folder)
        var answeredCall = busy.phone!
        answeredCall.detail = "Three callers of refreshToken():\n\n1. session.ts: checks expiry first. Fine.\n2. middleware.ts: checks expiry first. Fine.\n3. api.ts: calls it on every request and skips the expiry check. This is the bug.\n\nSuggested fix: move the expiry check into refreshToken() itself so no caller can skip it."
        save(HStack(spacing: 30) {
            PhoneView(call: busy.phone!, answered: false, accept: {}, dismiss: {})
            PhoneView(call: answeredCall, answered: true, accept: {}, dismiss: {}, scrolls: false)
            VStack(spacing: 24) {
                PhoneView(call: busy.phone!, answered: false, waiting: 2, accept: {}, dismiss: {}).scaleEffect(0.62).frame(width: 120, height: 215)
                PhoneTab(count: 3, action: {})
            }
        }.padding(30).background(Theme.background), "phone", in: folder)
        save(ZStack { window(working); WipeoutView(wipeout: Wipeout(number: 1, reason: "Rate limit reached (429 Too Many Requests)")).padding(.top, TitleBand.height).padding(.bottom, JobBand.height) }
            .frame(width: 1000, height: 560), "wipeout", in: folder)
        let over = SessionModel(folder: working.folder)
        over.state = working.state
        over.ended = .exited(0)
        save(ZStack { window(over, width: 1000, height: 640); GameOverView(stats: GameOverStats(seconds: 2541, turns: 9, toolCalls: 143, filesEdited: 12, helpers: 3, costUSD: 4.87), insights: true).padding(.top, TitleBand.height).padding(.bottom, JobBand.height) }
            .frame(width: 1000, height: 640), "game-over", in: folder)

        let wheelRoot = WheelModel(custom: ["deploy", "sdd-plan"], busy: false) { _, _ in }
        wheelRoot.wheel.select(1)
        let wheelRing = WheelModel(custom: [], busy: true) { _, _ in }
        _ = wheelRing.wheel.activate()
        wheelRing.wheel.select(1)
        let wheelMany = WheelModel(commands: ["anthropic-news", "app-publish", "codex-parallel", "deepstream-dev", "docx", "find-skills", "gemini-docs",
                                              "gemini-image", "gemini-opinion", "gemini-parallel", "gemini-research", "google-gemini-news"].map {
            CustomCommand(name: $0, overview: $0 == "gemini-research"
                ? "Use Gemini's agentic AI capabilities: Deep Research Agent for autonomous multi-step research, and Agentic Vision for active image investigation. Run a deep research query or analyze an image right now via bundled scripts."
                : nil)
        }, busy: false) { _, _ in }
        wheelMany.wheel.select(wheelMany.wheel.items.count - 1)
        _ = wheelMany.wheel.activate()
        wheelMany.wheel.select(10)
        for (name, wheel) in [("wheel-root", wheelRoot), ("wheel-model-busy", wheelRing), ("wheel-many", wheelMany)] {
            let host = SessionModel(folder: working.folder)
            host.state = working.state
            host.queued = name == "wheel-model-busy" ? "/compact" : nil
            save(ZStack { window(host, width: name == "wheel-many" ? 1240 : 1000, height: 640); WheelView(model: wheel).padding(.top, TitleBand.height).padding(.bottom, JobBand.height) }
                .frame(width: name == "wheel-many" ? 1240 : 1000, height: 640), name, in: folder)
        }
        RadioModel.shared.loadPreview(
            stations: ["Night Drive", "Coast FM", "Deep Focus", "Synth Tide", "Lo-fi Pier", "Salsa Sur"].map { RadioStation(name: $0, target: $0) },
            now: NowPlaying(state: .playing, track: "Neon Causeway", artist: "The Tidewaters", position: 102, duration: 238))
        let lineWas = RadioModel.shared.lineVisible
        RadioModel.shared.lineVisible = true
        showRadioLine = true
        save(ZStack { window(working, width: 1000, height: 700); RadioView(close: {}).padding(.top, TitleBand.height + RadioLine.height).padding(.bottom, JobBand.height) }
            .frame(width: 1000, height: 700), "radio", in: folder)
        var chart = Soundtrack()
        for (title, artist, lines, cost, calls, seconds) in [("Neon Causeway", "The Tidewaters", 412, 3.18, 96, 1840.0), ("Opus", "Eric Prydz", 268, 1.92, 51, 1210.0),
                                                              ("Low Tide Drive", "Coast FM All-Stars", 143, 0.88, 30, 760.0), ("Jaffa Lights", "Salsa Sur", 61, 0.41, 12, 420.0),
                                                              ("Rooftop Static", "Byte", 18, 0.12, 5, 200.0)] {
            chart.credit(title: title, artist: artist, now: now) { $0.linesAdded = lines; $0.costUSD = cost; $0.toolCalls = calls; $0.seconds = seconds; $0.outputTokens = lines * 31; $0.moves = 3 }
        }
        let scores = SoundtrackStore(file: nil, soundtrack: chart)
        save(ZStack { window(working, width: 1500, height: 1000); RadioView(scores: scores, close: {}).padding(.top, TitleBand.height + RadioLine.height).padding(.bottom, JobBand.height) }
            .frame(width: 1500, height: 1000), "radio-large", in: folder)
        save(window(working, width: 1000, height: 300), "radio-line", in: folder)
        RadioModel.shared.previewPermissionDenied(true)
        save(ZStack { window(working, width: 1000, height: 700); RadioView(close: {}).padding(.top, TitleBand.height + RadioLine.height).padding(.bottom, JobBand.height) }
            .frame(width: 1000, height: 320, alignment: .top).clipped(), "radio-permission", in: folder)
        RadioModel.shared.previewPermissionDenied(false)
        showRadioLine = false
        RadioModel.shared.lineVisible = lineWas
        if let slides = Art.splashSlides {
            for (name, time) in [("splash-1", 1.4), ("splash-2-wipe", 2.52), ("splash-2", 3.9), ("splash-3", 6.2), ("splash-4", 8.5), ("splash-title", 11.2)] {
                save(SplashView(slides: slides, fixedTime: time).frame(width: 1240, height: 760), name, in: folder)
            }
        }
        // The Stash, at three widths, with sample progress kept in memory.
        let weapons = Arsenal.weapons(custom: ["deploy", "sdd-plan", "gemini-research"].map { CustomCommand(name: $0, overview: "Your own command.") })
        var sample = ArsenalProgress()
        for (id, uses) in [("rewind", 6), ("branch", 1), ("resume", 21), ("context", 3), ("diff", 5), ("usage", 2), ("model", 9), ("effort", 4),
                           ("plan", 1), ("key-shift-tab", 12), ("tasks", 1), ("copy", 2), ("key-ctrl-o", 1)] {
            for _ in 0..<uses { sample.recordUse(id, in: weapons) }
        }
        sample.markRead("clear", in: weapons)
        _ = sample.togglePin("rewind"); _ = sample.togglePin("context"); _ = sample.togglePin("diff")
        sample.remember(tip: "compact", text: TipRule.compact.text, at: now)
        let store = ArsenalStore(file: nil, progress: sample)
        func stash(showing: String, confirm: Bool = false, query: String = "", busy: Bool = false) -> StashModel {
            let model = StashModel(weapons: weapons, store: store, busy: busy, readOnly: nil, showing: showing, confirm: confirm,
                                   onFire: { _, _ in }, onClose: {})
            model.flat = true
            if !query.isEmpty { model.query = query; model.index = 0 }
            return model
        }
        func stashWindow(_ model: StashModel, width: CGFloat, height: CGFloat, name: String) {
            let host = SessionModel(folder: working.folder)
            host.state = working.state
            host.windowWidth = width
            host.weapons = weapons
            save(ZStack { window(host, width: width, height: height); StashView(model: model).padding(.top, TitleBand.height) }
                .frame(width: width, height: height), name, in: folder)
        }
        stashWindow(stash(showing: "rewind"), width: 1240, height: 760, name: "stash-getaway")
        stashWindow(stash(showing: "btw"), width: 1240, height: 760, name: "stash-recon-hidden")
        stashWindow(stash(showing: "deep-research"), width: 1240, height: 760, name: "stash-heavy")
        stashWindow(stash(showing: "clear", confirm: true), width: 1240, height: 760, name: "stash-confirm")
        stashWindow(stash(showing: "rewind", query: "undo", busy: true), width: 1240, height: 760, name: "stash-search")
        stashWindow(stash(showing: "rewind", query: "rewnd"), width: 1240, height: 760, name: "stash-no-match")
        stashWindow(stash(showing: "key-ctrl-b"), width: 800, height: 600, name: "stash-medium")
        stashWindow(stash(showing: "diff"), width: 560, height: 420, name: "stash-narrow")
        stashWindow(stash(showing: "trick-bang"), width: 1240, height: 760, name: "stash-tricks")
        for (id, name) in [("subtask", "crew"), ("loop", "hustle"), ("key-shift-tab", "keys"), ("yours:deploy", "yours")] {
            stashWindow(stash(showing: id), width: 1240, height: 760, name: "stash-class-\(name)")
        }

        // The MCP panel, with a sample list and no Claude to ask.
        let mcpHost = SessionModel(folder: working.folder)
        mcpHost.state = working.state
        let mcp = MCPModel(folder: working.folder, claude: nil, canHandOff: true, handOff: {}, onClose: {})
        mcp.loading = false
        mcp.message = nil
        mcp.flat = true
        mcp.servers = MCP.parse("""
            files: npx -y @example/server-files ~/Projects - ✔ Connected
            postgres: uvx example-postgres --db app - ✘ Failed to connect — spawn uvx ENOENT
            plugin:context7:context7: https://ctx.example/mcp (HTTP) - ! Needs authentication
            claude.ai Google Drive: https://drive.example/mcp - ✔ Connected
            claude.ai Gmail: https://mail.example/mcp - ✔ Connected
            claude.ai Atlassian: https://atl.example/v1/mcp - ! Needs authentication
            """)
        mcp.selected = 1
        save(ZStack { window(mcpHost, width: 1240, height: 700); MCPPanel(model: mcp).padding(.top, TitleBand.height) }
            .frame(width: 1240, height: 700), "mcp", in: folder)
        mcp.adding = true
        mcp.name = "files"
        mcp.target = "npx -y @example/server-files ~/Projects"
        save(ZStack { window(mcpHost, width: 1240, height: 700); MCPPanel(model: mcp).padding(.top, TitleBand.height) }
            .frame(width: 1240, height: 700), "mcp-add", in: folder)

        // Tip-off, acquired line and a queued pick in the bottom strip.
        let tipped = SessionModel(folder: working.folder)
        tipped.state = working.state
        tipped.weapons = weapons
        tipped.tip = ActiveTip(rule: .compact, weaponID: "compact", text: TipRule.compact.text, short: "COMPACT", action: .review)
        save(window(tipped, width: 1000, height: 260), "tip-off", in: folder)
        tipped.windowWidth = 640
        tipped.columns = 80
        save(window(tipped, width: 640, height: 260), "tip-off-narrow", in: folder)
        let gained = SessionModel(folder: working.folder)
        gained.state = working.state
        gained.weapons = weapons
        gained.queued = "/context"
        gained.queuedNote = "when the prompt is empty"
        save(window(gained, width: 1000, height: 260), "queued-waiting", in: folder)
        let cards = [
            ("celebrate-acquired", CelebrationCard(kicker: "WEAPON ACQUIRED", title: "REWIND", subtitle: "/rewind  ·  next time Esc Esc",
                                                   symbol: "arrow.uturn.backward.circle.fill", color: Theme.pink, level: 3, xpFrom: 0.35, xpTo: 0.72, gain: "+75 XP")),
            ("celebrate-level", CelebrationCard(kicker: "LEVEL UP", title: "LEVEL 4", subtitle: "Rank: Fixer", symbol: "arrow.up.circle.fill",
                                                color: Theme.teal, level: 4, xpFrom: 0, xpTo: 0.2, gain: nil)),
            ("celebrate-achievement", CelebrationCard(kicker: "ACHIEVEMENT UNLOCKED", title: Achievement.halfway.title, subtitle: Achievement.halfway.detail,
                                                      symbol: Achievement.halfway.symbol, color: Theme.violet, level: 5, xpFrom: 0.5, xpTo: 0.5, gain: nil)),
        ]
        for (name, card) in cards {
            for (suffix, time) in [("-early", 0.3), ("", 1.5)] {
                save(ZStack { window(working, width: 1240, height: 700); CelebrationView(card: card, start: now, fixedTime: time).padding(.top, TitleBand.height) }
                    .frame(width: 1240, height: 700).clipped(), name + suffix, in: folder)
            }
        }
        save(HStack(spacing: 0) { ForEach(Weapon.Class.allCases, id: \.self) { c in
            VStack(spacing: 6) { ForEach(weapons.filter { $0.weaponClass == c }.prefix(9)) { w in
                HStack(spacing: 6) { Emblem(symbol: w.symbol, color: c.color, size: 30); Text(w.name).font(Theme.mono(8)).foregroundStyle(Theme.text).frame(width: 90, alignment: .leading) }
            } }.frame(maxHeight: .infinity, alignment: .top).padding(6)
        } }.frame(height: 360).background(Theme.background), "emblems", in: folder)

        // The trip is drawn on the GPU, so its stills come straight from the renderer.
        if let trip = TripRenderer.make() {
            func write(_ frame: TripRenderer.Frame, _ name: String) {
                guard let image = trip.still(frame, size: CGSize(width: 1240, height: 760)), let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
                let url = folder.appendingPathComponent("trip-\(name).png")
                try? png.write(to: url)
                print(url.path)
            }
            // A made-up spectrum: strong bass falling away to the treble.
            let bands = (0..<SpectrumAnalyzer.bandCount).map { Float(0.95 - 0.045 * Double($0) + 0.18 * sin(Double($0) * 1.9)) }
            for (index, name) in ["dark", "lava", "flower", "metatron", "web", "ripples", "space", "spiral", "torus", "mandala", "tunnel", "fractal", "flight"].enumerated() {
                var frame = TripRenderer.Frame(time: 20 + Float(index) * 9, showing: index, coming: index, energy: TripShader.energy[index])
                frame.trail = TripShader.trail[index]
                // The louder forms are shown as the music would drive them.
                if index >= 5 {
                    frame.bass = 0.7
                    frame.treble = 0.5
                    frame.bands = bands
                    frame.reactive = 1
                }
                write(frame, name)
                // The same moment with a different sound, to show the form itself changing with it.
                if index == 9 || index == 5 {
                    frame.bands = bands.reversed()
                    write(frame, name + "-treble-heavy")
                }
            }
            // The opening melt, from a picture of a session window.
            let before = ImageRenderer(content: window(working, width: 1240, height: 760).environment(\.colorScheme, .dark))
            before.scale = 2
            if let picture = before.cgImage {
                trip.setPage(picture)
                for (name, progress) in [("melt-1", 0.3), ("melt-2", 0.55), ("melt-3", 0.78), ("melt-4", 0.93)] {
                    write(TripRenderer.Frame(time: 6, showing: 2, coming: 2, energy: 0.3, intro: Float(progress),
                                             introTime: Float(progress * TripRenderer.introSeconds)), name)
                }
            }
            // Space at three speeds: drifting, gathering pace, and flat out.
            for (name, speed) in [("slow", Float(0.03)), ("faster", Float(0.45)), ("fastest", Float(1))] {
                write(TripRenderer.Frame(time: 40, showing: TripShader.space, coming: TripShader.space, energy: 0.5,
                                         trail: TripShader.trail[TripShader.space], travel: 0.37, speed: speed), "space-" + name)
            }
            // A squarer window, like a session window that is taller than it is wide-screen.
            for (form, name) in [(8, "torus"), (3, "metatron")] {
                for (moment, time) in [("a", Float(83)), ("b", Float(87.5)), ("c", Float(94)), ("d", Float(101))] {
                    if let image = trip.still(TripRenderer.Frame(time: time, showing: form, coming: form, energy: 0.5, trail: TripShader.trail[form]),
                                              size: CGSize(width: 843, height: 709)),
                       let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: folder.appendingPathComponent("trip-\(name)-squarer-\(moment).png"))
                    }
                }
            }
            let look = TripLink.signature(title: "Neon Causeway", artist: "The Tidewaters")
            write(TripRenderer.Frame(time: 60, showing: 5, coming: 9, cut: 0.5, energy: 0.7, hue: Float(look.hue), saturation: Float(look.saturation),
                                     bass: 0.5, treble: 0.4, bands: bands, reactive: 1), "cut-with-song-colours")
        } else {
            print("could not render the trip: no Metal device, or the shader failed to compile")
        }

        let recents = [working.folder, URL(fileURLWithPath: NSHomeDirectory() + "/Projects/website")]
        let listed = ChooserState()
        listed.recents = recents
        save(ChooserView(state: listed, pick: { _, _ in }, browse: {}, introID: ObjectIdentifier(silent), arsenal: store, day: 3)
            .frame(width: 820, height: 500), "chooser", in: folder)

        let picked = ChooserState()
        let start = LoadoutMenuModel(mode: .start, loadout: Loadout(model: .fable, effort: .high, permissions: .auto, session: .continueLast),
                                     folder: working.folder) { _, _ in }
        start.menu.select(.effort)
        picked.menu = start
        save(ChooserView(state: picked, pick: { _, _ in }, browse: {}, introID: ObjectIdentifier(silent))
            .frame(width: 820, height: 500), "loadout-start", in: folder)

        let paused = SessionModel(folder: working.folder)
        paused.state = working.state
        paused.menu = LoadoutMenuModel(mode: .pause, loadout: Loadout(model: .opus), folder: working.folder) { _, _ in }
        save(ZStack { window(paused); LoadoutView(model: paused.menu!, overTerminal: true).padding(.top, TitleBand.height).padding(.bottom, JobBand.height) }
            .frame(width: 1000, height: 560), "loadout-pause", in: folder)
    }

    /// The mascot in every pose, enlarged, at two moments in time.
    static func mascotSheet() -> some View {
        let poses: [(String, SessionState.Activity, Bool)] = [
            ("no signal", .noSignal, false), ("idle", .idle, false), ("thinking", .thinking, false),
            ("read", .tool(.read), false), ("edit", .tool(.edit), false), ("shell", .tool(.shell), false),
            ("web", .tool(.web), false), ("agent", .tool(.agent), false), ("your move", .waiting, false), ("job done", .idle, true),
        ]
        return VStack(spacing: 6) {
            ForEach([0.12, 0.31], id: \.self) { t in
                HStack(spacing: 6) {
                    ForEach(poses, id: \.0) { pose in
                        VStack(spacing: 2) {
                            Canvas { context, size in
                                var scene = context
                                scene.scaleBy(x: size.width / 48, y: size.height / 40)
                                Mascot.draw(&scene, activity: pose.1, celebrating: pose.2, t: t)
                            }
                            .frame(width: 96, height: 80)
                            Text(pose.0).font(Theme.mono(9)).foregroundStyle(Theme.dim)
                        }
                    }
                }
            }
        }
        .padding(12).background(Color(nsColor: NSColor(hex: 0x1D0F3D)))
    }

    /// Renders the app icon as a 1024-pixel PNG.
    static func icon(to url: URL) {
        let art = ZStack {
            DuskScene(sun: 0.85, palms: false)
            Canvas { context, size in
                let ink = Color(nsColor: NSColor(hex: 0x0A0518))
                var c = context
                DuskScene.palm(&c, base: CGPoint(x: size.width * 0.24, y: size.height * 1.02), height: size.height * 0.74, lean: 0.10, ink: ink)
            }
            Text(">_").font(.system(size: 150, weight: .black, design: .monospaced))
                .foregroundStyle(Theme.text).glow(Theme.pink, radius: 16)
                .offset(x: 110, y: -150)
        }
        .frame(width: 824, height: 824)
        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
        .frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: art)
        renderer.scale = 1
        if let tiff = renderer.nsImage?.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }

    private static func save<V: View>(_ view: V, _ name: String, in folder: URL) {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            print("could not render \(name)")
            return
        }
        let url = folder.appendingPathComponent("\(name).png")
        try? png.write(to: url)
        print(url.path)
    }
}

/// The intro's final frame, without animation.
private struct IntroStill: View {
    var body: some View {
        ZStack {
            DuskScene(sun: 1)
            VStack(spacing: 10) {
                TitleLockup(size: 70)
                Text("A TERMINAL FOR CLAUDE CODE").font(Theme.mono(13, weight: .bold)).tracking(5).foregroundStyle(Theme.text.opacity(0.9))
            }.offset(y: -70)
        }
    }
}

/// Developer aid: `Sundown --capture-test <folder>` puts a terminal with text in a layer-backed
/// window, like a session window, and saves what each way of picturing the window sees.
@MainActor
enum CaptureTest {
    static func run(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 360), styleMask: [.titled], backing: .buffered, defer: false)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 360))
        root.wantsLayer = true
        window.contentView = root
        let host = NSView(frame: root.bounds)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(hex: Theme.backgroundHex, alpha: Theme.terminalBackgroundOpacity).cgColor
        root.addSubview(host)
        let terminal = SwiftTerm.LocalProcessTerminalView(frame: host.bounds.insetBy(dx: 10, dy: 6))
        terminal.font = Prefs.font
        terminal.nativeForegroundColor = NSColor(hex: Theme.textHex)
        terminal.nativeBackgroundColor = NSColor(hex: Theme.backgroundHex, alpha: 0)
        host.addSubview(terminal)
        try? terminal.setUseMetal(false)      // as the app does unless GPU text is switched on
        terminal.feed(text: "> fix the login bug\r\n\r\n\u{1B}[38;5;14m⏺ Reading src/auth/login.ts\u{1B}[0m\r\n⏺ Editing src/auth/login.ts\r\nThe quick brown flamingo jumps over the lazy token.\r\n")
        window.orderFrontRegardless()
        window.displayIfNeeded()
        CATransaction.flush()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        func save(_ image: CGImage?, _ name: String) {
            guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                print("\(name): nothing")
                return
            }
            let url = folder.appendingPathComponent("\(name).png")
            try? png.write(to: url)
            print(url.path)
        }
        if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: rep)
            save(rep.cgImage, "capture-cacheDisplay")
        }
        terminal.selectAll()
        let everything = terminal.getSelection() ?? ""
        terminal.selectNone()
        print("read from the terminal: \(everything.components(separatedBy: "\n").filter { !$0.isEmpty }.count) lines with text")
        let rows = 18
        let text = WindowPicture.Text(lines: WindowPicture.visibleLines(of: everything, rows: rows), rows: rows, font: terminal.font,
                                      rect: terminal.convert(terminal.bounds, to: root))
        save(WindowPicture.take(of: root, text: text), "capture-with-text")
    }
}


/// Developer aid: `Sundown --trip-check <folder>` plays every change from one Trip form to another
/// and reports the ones where the picture jumps: where one frame differs from the next far more
/// than it does while either form runs alone. It also saves five moments of a few changes.
@MainActor
enum TripCheck {
    static func run(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let trip = TripRenderer.make() else {
            print("could not check the trip: no Metal device, or the shader failed to compile")
            return
        }
        let names = TripControl.names
        var reports: [TripRenderer.ChangeReport] = []
        for from in names.indices {
            for to in names.indices where to != from {
                if let report = trip.measureChange(from: from, to: to) { reports.append(report) }
            }
        }
        // A change is a jump when its worst frame-to-frame difference is far above what the forms do alone.
        func ratio(_ report: TripRenderer.ChangeReport) -> Double { report.worst / max(report.steady, 1.5) }
        let sorted = reports.sorted { ratio($0) > ratio($1) }
        print("changes measured: \(reports.count)")
        print(String(format: "largest frame-to-frame difference in any change: %.1f of 255", reports.map(\.worst).max() ?? 0))
        print("the ten roughest, as worst change against the forms' own movement:")
        for report in sorted.prefix(10) {
            print(String(format: "  %5.1fx  worst %5.1f at %3.0f%%  alone %4.1f   %@ -> %@", ratio(report), report.worst, report.worstAt * 100,
                         report.steady, names[report.from], names[report.to]))
        }
        print(String(format: "median: %.1fx", ratio(sorted[sorted.count / 2])))
        let rough = sorted.filter { ratio($0) > 4 }
        print("changes more than 4x rougher than the forms themselves: \(rough.count)")

        for (from, to) in [(6, 10), (12, 0), (0, 1), (9, 6), (8, 11), (2, 3)] {
            guard let report = trip.measureChange(from: from, to: to, size: CGSize(width: 480, height: 300), pictures: true),
                  !report.moments.isEmpty else { continue }
            let strip = NSImage(size: NSSize(width: 480 * report.moments.count, height: 300))
            strip.lockFocus()
            for (index, moment) in report.moments.enumerated() { moment.draw(in: NSRect(x: 480 * index, y: 0, width: 480, height: 300)) }
            strip.unlockFocus()
            if let tiff = strip.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                let name = "change-\(names[from])-to-\(names[to])".lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "'", with: "")
                try? png.write(to: folder.appendingPathComponent(name + ".png"))
            }
        }
    }
}
