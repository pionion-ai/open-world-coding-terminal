import AppKit
import SwiftUI
import SwiftTerm
import SundownCore
import UserNotifications
import Combine

/// SwiftUI overlay that lets clicks through to the terminal underneath, except while
/// `takesClicks` says something interactive (the Loadout menu) is showing.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    var takesClicks: () -> Bool = { false }
    override func hitTest(_ point: NSPoint) -> NSView? { takesClicks() ? super.hitTest(point) : nil }
}

/// A terminal that reports what is sent to the process, so the window can follow the prompt line.
final class TrackingTerminalView: LocalProcessTerminalView {
    var onInput: (([UInt8]) -> Void)?

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        if Thread.isMainThread { onInput?(bytes) } else { DispatchQueue.main.async { [weak self] in self?.onInput?(bytes) } }
        super.send(source: source, data: data)
    }
}

/// One Sundown window: a terminal between two HUD bands, running one Claude Code session.
final class SessionWindowController: NSWindowController, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    private static var counter = 0
    private static var cachedClaude: String??
    static let bannerDuration: TimeInterval = 3

    let model: SessionModel
    private var loadout: Loadout
    private let store: LoadoutStore
    private var listener: EventListener?
    private var terminal: LocalProcessTerminalView?
    private let terminalHost = NSView()
    private var jobBandHeight: NSLayoutConstraint!
    /// Nil until the layout is built; the window can report a resize before that.
    private var intelWidth: NSLayoutConstraint?
    private var phoneTimer: Timer?
    private var radioLineHeight: NSLayoutConstraint?
    private var phoneHost: NSView?
    private var phoneTrailing: NSLayoutConstraint?
    private var phoneWidth: NSLayoutConstraint?
    private var phoneHeight: NSLayoutConstraint?
    private var phoneWatch: AnyCancellable?
    private var radioLineWatch: AnyCancellable?
    private var wipeoutTimer: Timer?
    private var jobBand: NSView!
    private var pruneTimer: Timer?
    private var bannerTimer: Timer?
    private let socketPath: String
    var onClose: ((SessionWindowController) -> Void)?

    // The Stash, tips and firing.
    private let arsenal = ArsenalStore.shared
    private var inputLine = InputLine()
    private var queuedWeapon: Weapon?
    private var queueTimer: Timer?
    /// The weapon the app itself just sent, so its first use can be celebrated.
    private var pendingAppFire: String?
    private var lastUse: (id: String, at: Date)?
    private var noticeTimer: Timer?
    /// After a fire, a still-held Return must not repeat into Claude.
    private var swallowReturnRepeats = false
    private var tipEngine = TipEngine()
    private var tipTimer: Timer?
    private var tipExpires: Date?
    private var tipGraceUntil = Date.distantPast
    /// Short-lived facts tips react to (a prompt that began "undo"), each with its expiry.
    private var moments: [String: Date] = [:]
    private var shellStartedAt: Date?
    private var editedAtTurnStart = 0
    private var editedThisTurn = 0
    private var promptRun = PromptRun()
    private var resignedAt: Date?
    private var sessionStartedAt = Date()
    static let tipDuration: TimeInterval = 12
    static let awayTime: TimeInterval = 30 * 60

    /// `remember` is false for tabs, so a quick shell tab does not become the folder's saved loadout.
    init(folder: URL, loadout: Loadout, store: LoadoutStore, remember: Bool = true) {
        self.model = SessionModel(folder: folder)
        self.loadout = loadout
        self.store = store
        Self.counter += 1
        self.socketPath = "/tmp/\(Self.socketPrefix)\(getpid())-\(Self.counter).sock"

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = folder.lastPathComponent
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(hex: Theme.backgroundHex)
        window.minSize = NSSize(width: 520, height: 320)
        window.appearance = NSAppearance(named: .darkAqua)
        // New windows stay separate; ⌘T joins a session to this window as a tab.
        window.tabbingMode = .automatic
        window.tabbingIdentifier = "SundownSession"
        super.init(window: window)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("SundownSession")
        if Self.counter > 1, let frame = NSApp.keyWindow?.frame {
            window.setFrameOrigin(NSPoint(x: frame.minX + 28, y: frame.minY - 28))
        }

        model.windowWidth = window.frame.width
        buildLayout(in: window)
        IntroGate.shared.claim(for: model)
        startListening()
        if remember { store.save(loadout, for: folder) }
        startSession(flags: loadout.flags(), shell: loadout.session == .shell)

        pruneTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, !self.model.state.blips.isEmpty else { return }
            self.model.state.prune(now: Date())
        }
        tipTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private static var socketPrefix: String { "sundown-\(getuid())-" }

    /// Removes socket files left in /tmp by Sundown processes that are no longer running.
    static func removeStaleSockets() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/tmp")) ?? []
        for name in names where name.hasPrefix(socketPrefix) && name.hasSuffix(".sock") {
            let parts = name.dropFirst(socketPrefix.count).split(separator: "-")
            guard let pid = parts.first.flatMap({ pid_t($0) }), pid != getpid() else { continue }
            // Signal 0 only asks whether the process exists.
            if kill(pid, 0) != 0 && errno == ESRCH { unlink("/tmp/" + name) }
        }
    }

    // MARK: Layout

    private func buildLayout(in window: NSWindow) {
        let root = NSView()
        root.wantsLayer = true
        window.contentView = root

        let backdrop = NSHostingView(rootView: DuskScene(sun: 1).ignoresSafeArea())
        let title = NSHostingView(rootView: TitleBand(model: model))
        let job = NSHostingView(rootView: JobBand(model: model,
                                                 runAgain: { [weak self] in self?.openMenu(.ended) },
                                                 close: { [weak self] in self?.window?.performClose(nil) },
                                                 cancelQueued: { [weak self] in self?.cancelQueued() },
                                                 sendQueued: { [weak self] in self?.sendQueuedNow() },
                                                 openWheel: { [weak self] in self?.toggleWheel(nil) },
                                                 openLoadout: { [weak self] in self?.toggleLoadout(nil) },
                                                 openRadio: { [weak self] in self?.toggleRadio(nil) },
                                                 toggleIntel: { [weak self] in self?.toggleIntel(nil) },
                                                 openStash: { [weak self] in self?.toggleStash(nil) },
                                                 acceptTip: { [weak self] in self?.acceptTip() },
                                                 dismissTip: { [weak self] in self?.leaveTip(dismissed: true) },
                                                 muteTip: { [weak self] in self?.muteTip() },
                                                 toggleSize: { [weak self] in self?.toggleBandSize(nil) },
                                                 toggleTrip: { [weak self] in self?.toggleTrip(nil) },
                                                 openMCP: { [weak self] in self?.toggleMCP(nil) }))
        let intel = NSHostingView(rootView: IntelView(model: model))
        let radioLine = NSHostingView(rootView: RadioLine(openDial: { [weak self] in self?.toggleRadio(nil) }))
        let overlay = PassthroughHostingView(rootView: OverlayView(model: model, endTrip: { [weak self] in self?.endTrip() }))
        overlay.takesClicks = { [weak self] in self?.model.overlayOpen == true }
        jobBand = job
        terminalHost.wantsLayer = true
        terminalHost.layer?.backgroundColor = NSColor(hex: Theme.backgroundHex, alpha: Theme.terminalBackgroundOpacity).cgColor

        // The phone gets its own view above the overlay so its buttons can be clicked
        // while everything around it still lets clicks through to the terminal.
        let phone = NSHostingView(rootView: PhoneContainer(model: model,
                                                           accept: { [weak self] in self?.answerPhone() },
                                                           dismiss: { [weak self] in self?.nextCall() },
                                                           minimize: { [weak self] in self?.minimizePhone() },
                                                           restore: { [weak self] in self?.restorePhone() }))
        phone.isHidden = true
        phoneHost = phone
        for view in [backdrop, terminalHost, intel, radioLine, title, job, overlay, phone] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        backdrop.safeAreaRegions = []
        title.safeAreaRegions = []
        job.safeAreaRegions = []
        overlay.safeAreaRegions = []
        backdrop.sizingOptions = []
        title.sizingOptions = []
        job.sizingOptions = []
        overlay.sizingOptions = []
        intel.safeAreaRegions = []
        intel.sizingOptions = []
        intel.clipsToBounds = true
        phone.safeAreaRegions = []
        phone.sizingOptions = []
        radioLine.safeAreaRegions = []
        radioLine.sizingOptions = []
        radioLine.clipsToBounds = true
        let lineHeight = radioLine.heightAnchor.constraint(equalToConstant: 0)
        radioLineHeight = lineHeight
        // The now-playing line is shared by every window, so follow the radio's own switch.
        radioLineWatch = RadioModel.shared.$lineVisible.sink { [weak self] visible in
            guard let self else { return }
            if visible { RadioModel.shared.start() }
            self.layoutRadioLine(visible: visible)
        }

        jobBandHeight = job.heightAnchor.constraint(equalToConstant: model.bandHeight)
        let hugTitle = radioLine.topAnchor.constraint(equalTo: title.bottomAnchor)
        hugTitle.priority = .defaultLow
        if let guide = window.contentLayoutGuide as? NSLayoutGuide {
            radioLine.topAnchor.constraint(greaterThanOrEqualTo: guide.topAnchor).isActive = true
        }
        let phoneTrailing = phone.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -(model.intelShown ? IntelView.width : 0))
        self.phoneTrailing = phoneTrailing
        // Hidden whenever there is no phone to show, so the area stays click-through.
        phoneWatch = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.phoneHost?.isHidden = !self.model.phoneShown
                // The clickable area is only as big as what is showing, so the terminal
                // around a hidden phone's tab stays clickable.
                let size = self.model.phoneMinimized ? PhoneContainer.tabSize : PhoneContainer.phoneSize
                if self.phoneWidth?.constant != size.width { self.phoneWidth?.constant = size.width }
                if self.phoneHeight?.constant != size.height { self.phoneHeight?.constant = size.height }
            }
        }
        let phoneWidth = phone.widthAnchor.constraint(equalToConstant: PhoneContainer.phoneSize.width)
        let phoneHeight = phone.heightAnchor.constraint(equalToConstant: PhoneContainer.phoneSize.height)
        self.phoneWidth = phoneWidth
        self.phoneHeight = phoneHeight
        let intelWidth = intel.widthAnchor.constraint(equalToConstant: model.intelShown ? IntelView.width : 0)
        self.intelWidth = intelWidth
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            title.topAnchor.constraint(equalTo: root.topAnchor),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            title.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            title.heightAnchor.constraint(equalToConstant: TitleBand.height),

            job.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            job.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            job.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            jobBandHeight,

            // Below the title band, and below the tab bar when the window has tabs.
            radioLine.topAnchor.constraint(greaterThanOrEqualTo: title.bottomAnchor),
            hugTitle,
            radioLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            radioLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            lineHeight,

            terminalHost.topAnchor.constraint(equalTo: radioLine.bottomAnchor),
            terminalHost.bottomAnchor.constraint(equalTo: job.topAnchor),
            terminalHost.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            terminalHost.trailingAnchor.constraint(equalTo: intel.leadingAnchor),

            intel.topAnchor.constraint(equalTo: radioLine.bottomAnchor),
            intel.bottomAnchor.constraint(equalTo: job.topAnchor),
            intel.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            intelWidth,

            phoneTrailing,
            phone.bottomAnchor.constraint(equalTo: job.topAnchor),
            phoneWidth,
            phoneHeight,

            overlay.topAnchor.constraint(equalTo: root.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
    }

    private func installTerminal() -> LocalProcessTerminalView {
        if model.ended == nil { terminal?.terminate() }
        terminal?.removeFromSuperview()
        let view = TrackingTerminalView(frame: terminalHost.bounds)
        view.onInput = { [weak self, weak view] bytes in
            guard let self, let view, view === self.terminal else { return }
            self.typed(bytes)
        }
        // Called on the I/O thread for each batch of output; the fade itself runs on the main thread.
        view.setProcessOutputHandler { [weak self] in
            DispatchQueue.main.async { self?.softenOutput() }
        }
        view.font = Prefs.font
        view.installColors(Theme.ansi)
        view.nativeForegroundColor = NSColor(hex: Theme.textHex)
        // The host view behind supplies the tinted background, so the tint also covers the margins.
        view.nativeBackgroundColor = NSColor(hex: Theme.backgroundHex, alpha: 0)
        view.caretColor = NSColor(hex: Theme.pinkHex)
        view.selectedTextBackgroundColor = NSColor(hex: Theme.violetHex, alpha: 0.5)
        view.processDelegate = self
        view.translatesAutoresizingMaskIntoConstraints = false
        terminalHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: terminalHost.topAnchor, constant: 6),
            view.bottomAnchor.constraint(equalTo: terminalHost.bottomAnchor, constant: -4),
            view.leadingAnchor.constraint(equalTo: terminalHost.leadingAnchor, constant: 10),
            view.trailingAnchor.constraint(equalTo: terminalHost.trailingAnchor, constant: -4),
        ])
        terminal = view
        applyTextRendering()
        window?.makeFirstResponder(view)
        return view
    }

    // MARK: Text rendering

    private var lastSoften: CFTimeInterval = 0

    /// Cross-fades the terminal as new output lands, so text and scrolling ease in rather
    /// than snapping a whole cell or line at a time.
    private func softenOutput() {
        guard Prefs.smoothText, let layer = terminalHost.layer else { return }
        let now = CACurrentMediaTime()
        // One fade covers everything drawn while it runs; stacking them would smear.
        guard now - lastSoften > 0.11 else { return }
        lastSoften = now
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.14
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "soften")
    }

    /// Applies the GPU text preference. Falls back to the standard renderer if the GPU one is unavailable.
    func applyTextRendering() {
        guard let terminal else { return }
        do {
            try terminal.setUseMetal(Prefs.gpuText)
            if Prefs.gpuText { terminal.metalTextBlending = .linearCorrected }
        } catch {
            NSLog("Sundown: GPU text rendering unavailable: \(error)")
            Prefs.gpuText = false
        }
    }

    // MARK: Session

    private func startListening() {
        let listener = EventListener(socketPath: socketPath) { [weak self] line in
            guard let self else { return }
            self.handleWorld(WorldParser.parse(line: line))
            if let prompt = EventParser.prompt(line: line) { self.promptSubmitted(prompt) }
            if let event = EventParser.parse(line: line) { self.handle(event) }
        }
        do {
            try listener.start()
            self.listener = listener
        } catch {
            NSLog("Sundown: HUD listener failed to start: \(error)")
        }
    }

    /// The loadout a new tab beside this one starts with: the same choices, in a fresh conversation.
    var loadoutForNewTab: Loadout {
        var copy = loadout
        if copy.session != .shell { copy.session = .new }
        return copy
    }

    private func startSession(flags: [String], shell wantsShell: Bool = false) {
        cancelQueued()
        model.world = World(projectRoot: model.folder.standardizedFileURL.path)
        clearPhone()
        model.wipeout = nil
        model.gameOver = nil
        model.wheel = nil
        model.stash = nil
        model.mcp = nil
        model.tip = nil
        model.celebration = nil
        celebrationQueue = []
        model.insightsNudge = false
        inputLine = InputLine()
        tipEngine = TipEngine()
        moments = [:]
        promptRun = PromptRun()
        shellStartedAt = nil
        sessionStartedAt = Date()
        seenTotals = (0, 0, 0, 0)
        refreshWeapons()
        if !wantsShell { arsenal.update { $0.sessionStarted(at: Date()) } }
        let view = installTerminal()
        model.ended = nil
        layoutBand()
        model.state = SessionState()
        model.banner = nil

        let launch: (String?) -> Void = { [weak self, weak view] claude in
            guard let self, let view, view === self.terminal else { return }
            let claude = wantsShell ? nil : claude
            self.model.plainShell = claude == nil
            // The window title is what a tab shows, so tell shells and Claude sessions apart.
            self.window?.title = claude == nil ? "\(self.model.folder.lastPathComponent) · shell" : self.model.folder.lastPathComponent
            if claude == nil && !wantsShell {
                view.feed(text: "\u{1B}[38;5;11m\(Brand.name) couldn't find a working Claude Code.\u{1B}[0m\r\n"
                    + "Looked in: \(Launcher.defaultCandidates.joined(separator: ", "))\r\n"
                    + "Install it from https://claude.com/claude-code, then use Run Again. Here is a plain shell meanwhile.\r\n\r\n")
            }
            let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
            let settingsPath = self.writeSettings() ?? ""
            let command = Launcher.command(shell: shell, claude: settingsPath.isEmpty ? nil : claude,
                                           settingsPath: settingsPath, flags: flags)
            view.startProcess(executable: command.executable, args: command.args,
                              environment: self.environment(), currentDirectory: self.model.folder.path)
        }

        if wantsShell {
            launch(nil)
        } else if let cached = Self.cachedClaude, cached != nil {
            launch(cached)
        } else {
            // Checking candidates runs each one, so keep it off the main thread.
            DispatchQueue.global(qos: .userInitiated).async {
                let found = Launcher.findClaude()
                DispatchQueue.main.async {
                    Self.cachedClaude = found
                    launch(found)
                }
            }
        }
    }

    /// Writes the app-owned settings layer and returns its path.
    private func writeSettings() -> String? {
        guard let hook = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("sundown-hook"),
              FileManager.default.isExecutableFile(atPath: hook.path) else {
            NSLog("Sundown: sundown-hook helper is missing; the HUD will show NO SIGNAL")
            return writeSettingsFile(Data("{}".utf8))
        }
        return writeSettingsFile(Launcher.settingsJSON(hookPath: hook.path))
    }

    private func writeSettingsFile(_ data: Data) -> String? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = support.appendingPathComponent("Sundown", isDirectory: true)
        let file = folder.appendingPathComponent("claude-settings.json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file.path
        } catch {
            NSLog("Sundown: could not write settings: \(error)")
            return nil
        }
    }

    private func environment() -> [String] {
        var env = ProcessInfo.processInfo.environment
        // Don't let a parent Claude Code session's variables leak into this one.
        for key in env.keys where key.hasPrefix("CLAUDE") || key.hasPrefix("TERM_") || key == "__CFBundleIdentifier" {
            env[key] = nil
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Sundown"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        env[Launcher.socketEnvironmentKey] = listener == nil ? nil : socketPath
        return env.map { "\($0.key)=\($0.value)" }
    }

    private func handle(_ event: SessionEvent) {
        let before = model.state
        switch event {
        case .status(let snapshot): creditSong(snapshot)
        case .toolStarted(kind: let kind, name: _, target: _):
            shellStartedAt = kind == .shell ? Date() : nil
            SoundtrackStore.shared.credit { $0.toolCalls += 1 }
        case .toolFinished, .turnFailed: shellStartedAt = nil
        case .promptSubmitted: editedAtTurnStart = model.world.filesEdited
        case .turnFinished:
            SoundtrackStore.shared.credit { $0.turns += 1 }
            shellStartedAt = nil
            editedThisTurn = model.world.filesEdited - editedAtTurnStart
            moments["edited"] = Date().addingTimeInterval(60)
        case .sessionStart: inputLine.clear()
        default: break
        }
        model.state.apply(event, now: Date())
        let after = model.state

        if after.bannerID != before.bannerID, let turn = after.lastTurn {
            showBanner(turn)
        }
        if after.phase == .idle { flushQueue() }
        // The trip is for the wait: the moment Claude stops working (done, failed, or asking), it lets go.
        if before.phase == .working && after.phase != .working { endTrip() }
        if after.phase == .waitingOnUser, before.phase != .waitingOnUser {
            Attention.request(message: after.job, folder: model.folder.lastPathComponent)
        }
    }

    private func handleWorld(_ events: [WorldEvent]) {
        guard !events.isEmpty else { return }
        let before = model.world
        var world = before
        for event in events { world.apply(event, now: Date()) }
        model.world = world

        if let call = world.lastCall, call != before.lastCall {
            receive(call, isNew: call.number != before.lastCall?.number)
        }
        if let wipeout = world.lastWipeout, wipeout != before.lastWipeout {
            showWipeout(wipeout, lasting: 5)
        }
        if world.stumbles != before.stumbles {
            model.stumbleUntil = Date().addingTimeInterval(1.3)
        }
    }

    // MARK: Phone
    //
    // There is one phone. A call arriving while it is busy waits in a queue and
    // rings when the one before it is declined, hung up or times out.

    static let ringTime: TimeInterval = 10

    private func receive(_ call: CrewCall, isNew: Bool) {
        // An answer arriving for a call already on the phone or in the queue updates it in place.
        if model.phone?.number == call.number {
            model.phone = call
            return
        }
        if let index = model.waitingCalls.firstIndex(where: { $0.number == call.number }) {
            model.waitingCalls[index] = call
            return
        }
        guard isNew, Prefs.phoneEnabled else { return }
        if model.phone == nil {
            ring(call)
        } else if model.waitingCalls.count < SessionModel.waitingLimit {
            model.waitingCalls.append(call)
        }
    }

    private func ring(_ call: CrewCall) {
        model.phoneAnswered = false
        model.phone = call
        startRingTimer()
    }

    /// An unanswered call rings out after `ringTime`. A hidden phone never rings out: its calls wait.
    private func startRingTimer() {
        phoneTimer?.invalidate()
        guard !model.phoneMinimized, !model.phoneAnswered else { return }
        phoneTimer = Timer.scheduledTimer(withTimeInterval: Self.ringTime, repeats: false) { [weak self] _ in
            guard let self, !self.model.phoneAnswered, !self.model.phoneMinimized else { return }
            self.nextCall()
        }
    }

    /// Accept: keep the phone up and show the helper's report on it.
    private func answerPhone() {
        phoneTimer?.invalidate()
        model.phoneAnswered = true
    }

    /// Decline, hang up or ring out: move on to the next waiting call, or put the phone away.
    private func nextCall() {
        phoneTimer?.invalidate()
        model.phoneAnswered = false
        if model.waitingCalls.isEmpty {
            model.phone = nil
            model.phoneMinimized = false
            window?.makeFirstResponder(terminal)
        } else {
            ring(model.waitingCalls.removeFirst())
        }
    }

    private func minimizePhone() {
        phoneTimer?.invalidate()
        model.phoneMinimized = true
        window?.makeFirstResponder(terminal)
    }

    private func restorePhone() {
        model.phoneMinimized = false
        startRingTimer()
    }

    private func clearPhone() {
        phoneTimer?.invalidate()
        model.phone = nil
        model.waitingCalls = []
        model.phoneAnswered = false
        model.phoneMinimized = false
    }

    @objc func togglePhoneCalls(_ sender: Any?) {
        Prefs.phoneEnabled.toggle()
        if !Prefs.phoneEnabled { clearPhone() }
    }

    /// Shows the wipeout card; `lasting` nil keeps it until the session is restarted.
    private func showWipeout(_ wipeout: Wipeout, lasting: TimeInterval?) {
        dismissBanner()
        model.wipeout = wipeout
        wipeoutTimer?.invalidate()
        if let lasting {
            wipeoutTimer = Timer.scheduledTimer(withTimeInterval: lasting, repeats: false) { [weak self] _ in self?.model.wipeout = nil }
        }
    }

    /// Any key clears a wipeout card that is over a session still running.
    func dismissWipeout() {
        guard model.wipeout != nil, model.ended == nil else { return }
        wipeoutTimer?.invalidate()
        model.wipeout = nil
    }

    @objc func toggleIntel(_ sender: Any?) {
        model.intelWanted.toggle()
        Prefs.intelVisible = model.intelWanted
        layoutIntel()
    }

    private func layoutIntel() {
        guard let intelWidth else { return }
        let width = model.intelShown ? IntelView.width : 0
        phoneTrailing?.constant = -width
        if intelWidth.constant != width { intelWidth.constant = width }
    }

    func windowDidResize(_ notification: Notification) {
        guard let width = window?.frame.width, width != model.windowWidth else { return }
        model.windowWidth = width
        layoutIntel()
        layoutBand()
    }

    /// Keeps the bottom strip's height in step with its view (normal or compact) and the window's width.
    private func layoutBand() {
        // The window reports a resize while it is still being set up, before the layout exists.
        guard let jobBandHeight else { return }
        let height = model.hudVisible ? model.bandHeight : 0
        if jobBandHeight.constant != height { jobBandHeight.constant = height }
    }

    /// Normal (big labelled buttons) or compact (slim) bottom strip, for every window.
    @objc func toggleBandSize(_ sender: Any?) {
        Prefs.compactBand.toggle()
        NotificationCenter.default.post(name: .sundownBandChanged, object: nil)
    }

    func reloadBand() {
        model.bandCompact = Prefs.compactBand
        layoutBand()
    }

    private func showBanner(_ turn: TurnSummary) {
        guard model.hudVisible else { return }
        model.banner = turn
        bannerTimer?.invalidate()
        bannerTimer = Timer.scheduledTimer(withTimeInterval: Self.bannerDuration, repeats: false) { [weak self] _ in
            self?.model.banner = nil
        }
    }

    /// Called for every key press in this window; the key still goes to the terminal.
    func dismissBanner() {
        guard model.banner != nil else { return }
        bannerTimer?.invalidate()
        model.banner = nil
    }

    // MARK: Loadout menu

    @objc func toggleLoadout(_ sender: Any?) {
        if model.menu != nil { closeMenu() } else { openMenu(model.ended == nil ? .pause : .ended) }
    }

    private func openMenu(_ mode: LoadoutMenu.Mode) {
        dismissBanner()
        model.wheel = nil
        model.stash = nil
        model.radioOpen = false
        model.menu = LoadoutMenuModel(mode: mode, loadout: loadout, folder: model.folder) { [weak self] action, menu in
            self?.perform(action, menu: menu)
        }
    }

    private func closeMenu() {
        model.menu = nil
        window?.makeFirstResponder(terminal)
    }

    /// Keys go to the open menu instead of the terminal. Returns true when the key was used.
    func handleMenuKey(_ event: NSEvent) -> Bool {
        // Keys during the trip go to the trip, never on to Claude: arrows and Space change the
        // form, L locks it, and anything else ends it.
        if model.trip != nil {
            if event.modifierFlags.contains(.command) { return false }
            switch event.keyCode {
            case 124, 125, 49: model.tripControl.skip(1)        // right, down, space
            case 123, 126: model.tripControl.skip(-1)           // left, up
            case 37: model.tripControl.toggleLock()             // L
            case 4: model.tripControl.menuHidden.toggle()       // H: keep the controls off screen, or bring them back
            case 1: model.tripControl.showsSpectrum.toggle()    // S: the ring of spectrum bars
            default: endTrip()
            }
            return true
        }
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn && event.isARepeat && swallowReturnRepeats { return true }
        if !event.isARepeat { swallowReturnRepeats = false }
        if model.radioOpen {
            return RadioModel.shared.handle(event) { [weak self] in self?.closeRadio() }
        }
        if let wheel = model.wheel { return wheel.handle(event) }
        if let stash = model.stash { return stash.handle(event) }
        // In the MCP panel's form, typing goes to the text field that has the keyboard.
        if let mcp = model.mcp { return mcp.handle(event, typing: window?.firstResponder is NSTextView) }
        if let menu = model.menu { return menu.handle(event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .command {
            if isReturn {
                if model.tip != nil {
                    acceptTip()
                    return true
                }
                // A tip that left a moment ago: the key was meant for it, not for Claude.
                return Date() < tipGraceUntil
            }
            if let digit = Int(event.charactersIgnoringModifiers ?? ""), (1...Arsenal.pinLimit).contains(digit) {
                return firePin(digit)
            }
        }
        return false
    }

    // MARK: Radio

    private func layoutRadioLine(visible: Bool) {
        let height = visible && model.hudVisible ? RadioLine.height : 0
        if radioLineHeight?.constant != height { radioLineHeight?.constant = height }
    }

    @objc func toggleRadioLine(_ sender: Any?) {
        RadioModel.shared.lineVisible.toggle()
    }

    @objc func toggleRadio(_ sender: Any?) {
        if model.radioOpen {
            closeRadio()
            return
        }
        dismissBanner()
        model.wheel = nil
        model.menu = nil
        model.stash = nil
        RadioModel.shared.start()
        model.radioOpen = true
    }

    private func closeRadio() {
        model.radioOpen = false
        window?.makeFirstResponder(terminal)
    }

    // MARK: Command wheel

    private var queuedOutcome: WheelItem.Outcome?
    /// Claude can take a typed command now: it is running and not in the middle of a turn.
    private var readyForCommand: Bool {
        model.state.phase == .idle || model.state.phase == .noSignal
    }

    @objc func toggleWheel(_ sender: Any?) {
        if model.wheel != nil {
            closeWheel()
            return
        }
        // Slash commands mean nothing to a plain shell or an exited session.
        model.radioOpen = false
        model.stash = nil
        guard model.ended == nil, !model.plainShell, model.menu == nil else {
            NSSound.beep()
            return
        }
        dismissBanner()
        let custom = CustomCommands.discoverCommands(project: model.folder, home: URL(fileURLWithPath: NSHomeDirectory()))
        refreshWeapons()
        let pins = arsenal.progress.pins.compactMap { id in model.weapons.first { $0.id == id && $0.available } }
        model.wheel = WheelModel(commands: custom, pins: pins, busy: !readyForCommand) { [weak self] item, outcome in
            self?.perform(outcome, from: item)
        }
    }

    private func closeWheel() {
        model.wheel = nil
        window?.makeFirstResponder(terminal)
    }

    private func perform(_ outcome: WheelItem.Outcome, from item: WheelItem) {
        closeWheel()
        guard outcome != .dismiss else { return }
        swallowReturnRepeats = true
        if case .weapon(let id) = outcome {
            if let weapon = model.weapons.first(where: { $0.id == id }) { fire(weapon) }
            return
        }
        model.hopUntil = Date().addingTimeInterval(1.1)
        // Never type into a prompt that already has text: the pick waits for it to empty.
        if readyForCommand && inputLine.isEmpty {
            send(outcome)
        } else {
            cancelQueued()
            queuedOutcome = outcome
            if case .type(let text) = outcome { model.queued = text } else { model.queued = item.title }
            if readyForCommand { waitForEmptyPrompt() }
        }
    }

    private func cancelQueued() {
        queuedOutcome = nil
        queuedWeapon = nil
        queueTimer?.invalidate()
        model.queued = nil
        model.queuedNote = nil
    }

    /// A pick held back only by text in the prompt is dropped after a minute.
    private func waitForEmptyPrompt() {
        model.queuedNote = "when the prompt is empty"
        queueTimer?.invalidate()
        queueTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
            guard let self, let label = self.model.queued else { return }
            self.cancelQueued()
            self.showNotice("Dropped \(label): the prompt still had text")
        }
    }

    /// The person says the prompt is empty: trust them over the tracker and send the waiting pick.
    private func sendQueuedNow() {
        inputLine.clear()
        flushQueue()
        window?.makeFirstResponder(terminal)
    }

    /// Sends whatever is queued if its conditions now hold.
    private func flushQueue() {
        let promptEmpty = inputLine.isEmpty
        if let weapon = queuedWeapon {
            switch Arsenal.decide(weapon, busy: !readyForCommand, promptEmpty: promptEmpty, confirmed: false) {
            case .fire:
                cancelQueued()
                sendWeapon(weapon)
            case .queue(let why) where why.contains("prompt") && model.queuedNote == nil:
                waitForEmptyPrompt()
            default: break
            }
        } else if let outcome = queuedOutcome, readyForCommand {
            if promptEmpty {
                cancelQueued()
                send(outcome)
            } else if model.queuedNote == nil {
                waitForEmptyPrompt()
            }
        }
    }

    /// Types a wheel pick into Claude Code, as if the user had typed it.
    private func send(_ outcome: WheelItem.Outcome) {
        guard model.ended == nil, let terminal else { return }
        switch outcome {
        case .dismiss, .weapon:
            break
        case .keys(let keys):
            terminal.send(txt: keys)
        case .type(let text):
            terminal.send(txt: text)
            // Return goes separately, after a beat: sent in one burst, Claude Code can take
            // the whole thing as pasted text and treat Return as a line break.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self, weak terminal] in
                guard let terminal, terminal === self?.terminal, self?.model.ended == nil else { return }
                terminal.send(txt: "\r")
            }
        }
    }

    // MARK: Stash

    private func refreshWeapons() {
        let custom = CustomCommands.discoverCommands(project: model.folder, home: URL(fileURLWithPath: NSHomeDirectory()), limit: nil)
        model.weapons = Arsenal.weapons(custom: custom)
    }

    @objc func toggleStash(_ sender: Any?) {
        if model.stash != nil { closeStash() } else { openStash(showing: nil, confirm: false) }
    }

    /// Menu: Recent Tip-offs. Opens the Stash on that weapon's card.
    @objc func showWeapon(_ sender: NSMenuItem) {
        openStash(showing: sender.representedObject as? String, confirm: false)
    }

    /// Menu: Pinned Weapons.
    @objc func firePinned(_ sender: NSMenuItem) { _ = firePin(sender.tag) }

    private func firePin(_ number: Int) -> Bool {
        let pins = arsenal.progress.pins
        guard pins.indices.contains(number - 1), let weapon = model.weapons.first(where: { $0.id == pins[number - 1] }) else { return false }
        fire(weapon)
        return true
    }

    private func openStash(showing: String?, confirm: Bool) {
        dismissBanner()
        model.wheel = nil
        model.menu = nil
        model.radioOpen = false
        refreshWeapons()
        let reason = model.plainShell ? "Plain shell: browse only" : model.ended != nil ? "Session ended: browse only" : nil
        model.stash = StashModel(weapons: model.weapons, store: arsenal, busy: !readyForCommand, readOnly: reason,
                                 showing: showing, confirm: confirm,
                                 onFire: { [weak self] weapon, confirmed in self?.fire(weapon, confirmed: confirmed) },
                                 onClose: { [weak self] in self?.closeStash() })
    }

    private func closeStash() {
        guard model.stash != nil else { return }
        model.stash = nil
        // Cards read or marked in the Stash may have earned a level or an achievement.
        celebrate(from: arsenal.progress)
        window?.makeFirstResponder(terminal)
    }

    /// The one way a weapon is fired, whether from the Stash, a pin, the wheel, the menu or a tip.
    func fire(_ weapon: Weapon, confirmed: Bool = false) {
        swallowReturnRepeats = true
        guard model.ended == nil, !model.plainShell else {
            NSSound.beep()
            return
        }
        switch Arsenal.decide(weapon, busy: !readyForCommand, promptEmpty: inputLine.isEmpty, confirmed: confirmed) {
        case .fire:
            closeStash()
            model.hopUntil = Date().addingTimeInterval(1.1)
            sendWeapon(weapon)
        case .queue(let why):
            closeStash()
            cancelQueued()
            queuedWeapon = weapon
            model.queued = weapon.label
            if why.contains("prompt") { waitForEmptyPrompt() }
        case .confirm:
            if let stash = model.stash { stash.askConfirm(weapon) } else { openStash(showing: weapon.id, confirm: true) }
        case .refuse(let why):
            if let stash = model.stash { stash.message = why } else { showNotice("\(weapon.name): \(why)") }
        }
    }

    private func sendWeapon(_ weapon: Weapon) {
        guard model.ended == nil, let terminal else { return }
        pendingAppFire = weapon.id
        switch weapon.fire {
        case .keys(let keys):
            terminal.send(txt: keys)
        case .type:
            guard let typed = Arsenal.typedText(weapon) else { return }
            if typed.pressReturn { send(.type(typed.text)) } else { terminal.send(txt: typed.text) }
        case .note:
            break
        }
    }

    /// Everything sent to Claude passes through here, typed by the person or by the app.
    private func typed(_ bytes: [UInt8]) {
        guard !model.plainShell, model.ended == nil else { return }
        for event in inputLine.feed(bytes) {
            switch event {
            case .submitted(let line):
                if let weapon = Arsenal.resolve(line: line, in: model.weapons) { noteUse(weapon) }
            case .key(let id):
                // Esc Esc opens the rewind menu only when Claude is idle; mid-turn it interrupts.
                if id == "rewind" && !readyForCommand { continue }
                if let weapon = model.weapons.first(where: { $0.id == id }) { noteUse(weapon) }
            }
        }
        if inputLine.isEmpty && (queuedWeapon != nil || queuedOutcome != nil) {
            // Wait a beat: if the person just sent a prompt, Claude is about to be busy.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, self.inputLine.isEmpty else { return }
                self.flushQueue()
            }
        }
    }

    /// The prompt hook is a second witness: it also sees pasted and recalled commands.
    private func promptSubmitted(_ prompt: String) {
        inputLine.clear()
        if let weapon = Arsenal.resolve(line: prompt, in: model.weapons) {
            noteUse(weapon)
            return
        }
        guard !prompt.drop(while: \.isWhitespace).hasPrefix("/") else { return }
        let soon = Date().addingTimeInterval(60)
        promptRun.add(prompt)
        if promptRun.count >= 3 { moments["repeat"] = soon }
        if TipSignals.isUndo(prompt) { moments["undo"] = soon }
        if TipSignals.isAside(prompt) { moments["aside"] = soon }
    }

    private func noteUse(_ weapon: Weapon) {
        // The key tracker and the prompt hook can both report the same use.
        if let last = lastUse, last.id == weapon.id, Date().timeIntervalSince(last.at) < 5 { return }
        lastUse = (weapon.id, Date())
        let before = arsenal.progress
        arsenal.update { $0.recordUse(weapon.id, in: model.weapons) }
        if pendingAppFire == weapon.id { pendingAppFire = nil }
        SoundtrackStore.shared.credit { $0.moves += 1 }
        celebrate(from: before, weapon: weapon)
    }

    // MARK: MCP servers

    @objc func toggleMCP(_ sender: Any?) {
        if model.mcp != nil {
            closeMCP()
            return
        }
        dismissBanner()
        model.wheel = nil
        model.menu = nil
        model.stash = nil
        model.radioOpen = false
        let live = model.ended == nil && !model.plainShell
        model.mcp = MCPModel(folder: model.folder, claude: Self.cachedClaude ?? Launcher.findClaude(), canHandOff: live,
                             handOff: { [weak self] in
                                 // Signing in and reconnecting belong to Claude Code's own manager, inside the session.
                                 guard let self, let weapon = self.model.weapons.first(where: { $0.id == "mcp" }) else { return }
                                 self.closeMCP()
                                 self.fire(weapon)
                             },
                             onClose: { [weak self] in self?.closeMCP() })
    }

    private func closeMCP() {
        guard model.mcp != nil else { return }
        model.mcp = nil
        window?.makeFirstResponder(terminal)
    }

    // MARK: Trip

    private var tripTimer: Timer?
    /// How many rows the terminal shows, for placing its text in the window picture.
    private var terminalRows = 0

    @objc func toggleTrip(_ sender: Any?) {
        if model.trip != nil {
            endTrip()
            return
        }
        guard model.ended == nil, !model.plainShell else {
            NSSound.beep()
            return
        }
        // Asked once, and every time while the Mac is set to reduce motion.
        if !Prefs.tripWarned || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let alert = NSAlert()
            alert.messageText = "Start the trip?"
            alert.informativeText = "It fills the window with intense, fast-moving colour patterns. There is no strobing, but people who are sensitive to motion or to flashing patterns should skip it."
            alert.addButton(withTitle: "Start")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            Prefs.tripWarned = true
        }
        // Asked once, in the app's own words, before macOS shows its "record audio" prompt.
        if Prefs.tripFollowsSound == nil { Prefs.tripFollowsSound = Self.askAboutSound() }
        dismissBanner()
        model.wheel = nil
        model.menu = nil
        model.stash = nil
        model.radioOpen = false
        tripTimer?.invalidate()
        model.tripControl = TripControl()
        // A picture of the window as it is now: the trip opens by melting it.
        model.tripControl.snapshot = windowPicture()
        model.trip = TripSession(start: Date())
    }

    /// The window's own contents as an image. Drawn by the app from its own views; nothing of the screen is captured.
    func windowPicture() -> CGImage? {
        guard let view = window?.contentView else { return nil }
        var text: WindowPicture.Text?
        // The text is written on top of the picture, so it is left out while a menu covers the terminal.
        if let terminal, terminalRows > 0, !model.overlayOpen {
            // The terminal's text is read by selecting everything for an instant and letting go again.
            terminal.selectAll()
            let everything = terminal.getSelection() ?? ""
            terminal.selectNone()
            text = WindowPicture.Text(lines: WindowPicture.visibleLines(of: everything, rows: terminalRows), rows: terminalRows,
                                      font: terminal.font, rect: terminal.convert(terminal.bounds, to: view))
        }
        return WindowPicture.take(of: view, text: text)
    }

    /// Explains why the Trip wants to hear the Mac's sound and what happens to it. Returns the answer.
    static func askAboutSound() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Let the Trip move with your music?"
        alert.informativeText = """
        To follow the music, the Trip has to hear what your Mac is playing. If you say yes, macOS will ask you next, \
        and it calls this “recording system audio”. That name is broader than what happens here.

        What the app does with the sound:
        •  Measures how loud it is, and how much bass and treble it has, about ninety times a second.
        •  Uses those numbers to choose the form on screen and to move it.

        What it never does:
        •  Record, save or send any audio. The sound is measured and gone.
        •  Listen when the Trip is not on screen.

        Without this the Trip still works, changing on its own clock. You can switch it any time in View ▸ Trip Follows the Sound.
        """
        alert.addButton(withTitle: "Follow the Sound")
        alert.addButton(withTitle: "Run Without Sound")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// View menu: turn the Trip's listening on or off. Turning it on explains it first.
    @objc func toggleTripSound(_ sender: Any?) {
        if Prefs.tripFollowsSound == true {
            Prefs.tripFollowsSound = false
        } else {
            Prefs.tripFollowsSound = Self.askAboutSound()
        }
        // A running trip picks the change up the next time it starts.
        if model.trip != nil { endTrip() }
    }

    /// Fades the trip out, then removes it and hands the keyboard back to the terminal.
    func endTrip() {
        guard var trip = model.trip, trip.ending == nil else { return }
        trip.ending = Date()
        model.trip = trip
        tripTimer?.invalidate()
        tripTimer = Timer.scheduledTimer(withTimeInterval: TripSession.fadeOut, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.model.trip = nil
            self.window?.makeFirstResponder(self.terminal)
            self.playNextCelebration()
        }
    }

    // MARK: Soundtrack

    /// Session totals as last seen, so each status update credits only what is new to the song playing.
    private var seenTotals = (cost: 0.0, added: 0, removed: 0, tokens: 0)

    private func creditSong(_ snapshot: StatusSnapshot) {
        let cost = max(0, (snapshot.costUSD ?? seenTotals.cost) - seenTotals.cost)
        let added = max(0, (snapshot.linesAdded ?? seenTotals.added) - seenTotals.added)
        let removed = max(0, (snapshot.linesRemoved ?? seenTotals.removed) - seenTotals.removed)
        let tokens = max(0, (snapshot.outputTokens ?? seenTotals.tokens) - seenTotals.tokens)
        seenTotals = (snapshot.costUSD ?? seenTotals.cost, snapshot.linesAdded ?? seenTotals.added,
                      snapshot.linesRemoved ?? seenTotals.removed, snapshot.outputTokens ?? seenTotals.tokens)
        guard cost > 0 || added > 0 || removed > 0 || tokens > 0 else { return }
        SoundtrackStore.shared.credit {
            $0.costUSD += cost
            $0.linesAdded += added
            $0.linesRemoved += removed
            $0.outputTokens += tokens
        }
    }

    // MARK: Celebrations

    private var celebrationQueue: [CelebrationCard] = []
    private var celebrationTimer: Timer?

    private func levelBar(_ progress: ArsenalProgress) -> LevelInfo { Arsenal.level(xp: progress.xp(in: model.weapons)) }

    /// Queues the celebrations a change in progress has earned: first use, a star, a level, achievements.
    private func celebrate(from before: ArsenalProgress, weapon: Weapon? = nil) {
        guard !Prefs.stashPlain else { return }
        let after = arsenal.progress
        let was = levelBar(before), now = levelBar(after)
        let gained = after.xp(in: model.weapons) - before.xp(in: model.weapons)
        // Within one level the bar grows; across a level it fills, and the level card shows the rest.
        let to = now.level > was.level ? 1 : now.fraction
        if let weapon {
            let color = weapon.weaponClass.color
            if before.useCount(weapon.id) == 0 {
                var how = weapon.label
                if case .keys = weapon.fire {} else if let key = weapon.key { how += "  ·  next time \(key)" }
                celebrationQueue.append(CelebrationCard(kicker: "WEAPON ACQUIRED", title: weapon.name, subtitle: how, symbol: weapon.symbol,
                                                        color: color, level: was.level, xpFrom: was.fraction, xpTo: to, gain: "+\(gained) XP"))
            } else if after.stars(weapon.id) > before.stars(weapon.id) {
                let stars = after.stars(weapon.id)
                celebrationQueue.append(CelebrationCard(kicker: String(repeating: "★ ", count: stars) + "STAR EARNED", title: weapon.name,
                                                        subtitle: "Used \(after.useCount(weapon.id)) times", symbol: "star.fill", color: Theme.yellow,
                                                        level: was.level, xpFrom: was.fraction, xpTo: to, gain: "+\(gained) XP"))
            }
        }
        if now.level > after.celebratedLevel {
            celebrationQueue.append(CelebrationCard(kicker: "LEVEL UP", title: "LEVEL \(now.level)",
                                                    subtitle: "Rank: \(Arsenal.ranks[after.rank(in: model.weapons)].capitalized)", symbol: "arrow.up.circle.fill",
                                                    color: Theme.teal, level: now.level, xpFrom: 0, xpTo: now.fraction, gain: nil))
            arsenal.update { $0.celebratedLevel = now.level }
        }
        let earned = Achievement.pending(after, in: model.weapons)
        for achievement in earned {
            celebrationQueue.append(CelebrationCard(kicker: "ACHIEVEMENT UNLOCKED", title: achievement.title, subtitle: achievement.detail,
                                                    symbol: achievement.symbol, color: Theme.violet, level: now.level,
                                                    xpFrom: now.fraction, xpTo: now.fraction, gain: nil))
        }
        if !earned.isEmpty { arsenal.update { $0.celebrated.formUnion(earned.map(\.rawValue)) } }
        // A long backlog would be a nuisance: keep the first few.
        if celebrationQueue.count > 4 { celebrationQueue.removeLast(celebrationQueue.count - 4) }
        playNextCelebration()
    }

    private func playNextCelebration() {
        guard model.celebration == nil, !celebrationQueue.isEmpty else { return }
        // Wait while a menu is open or the HUD is hidden; the one-second tick tries again.
        guard !model.overlayOpen, model.hudVisible, model.ended == nil, Date() >= Prefs.quietUntil else { return }
        let card = celebrationQueue.removeFirst()
        model.celebration = ActiveCelebration(card: card, start: Date())
        Announce.say("\(card.kicker.replacingOccurrences(of: "★ ", with: "")): \(card.title). \(card.subtitle)")
        celebrationTimer?.invalidate()
        celebrationTimer = Timer.scheduledTimer(withTimeInterval: CelebrationView.duration, repeats: false) { [weak self] _ in
            self?.model.celebration = nil
            self?.playNextCelebration()
        }
    }

    private func showNotice(_ text: String) {
        model.notice = text
        Announce.say(text)
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in self?.model.notice = nil }
    }

    // MARK: Tip-offs

    private func live(_ moment: String, _ now: Date) -> Bool { moments[moment].map { now < $0 } ?? false }

    private func signals(now: Date) -> TipSignals {
        var signals = TipSignals()
        signals.heat = model.state.heat
        signals.midConversation = model.world.turns > 0
        signals.returnedFromAway = live("away", now)
        if let started = shellStartedAt, model.state.activity == .tool(.shell) { signals.shellSeconds = now.timeIntervalSince(started) }
        signals.promptUndo = live("undo", now)
        signals.promptAside = live("aside", now)
        signals.editedThisTurn = live("edited", now) ? editedThisTurn : 0
        signals.helpersOut = model.world.activeCrew
        signals.samePromptRun = live("repeat", now) ? promptRun.count : 0
        return signals
    }

    /// A tip waits while something else has the person's attention, and never shows in a background tab.
    private var tipsBlocked: Bool {
        if !Prefs.tipsEnabled || Date() < Prefs.quietUntil || model.ended != nil || model.plainShell || !model.hudVisible { return true }
        if model.overlayOpen || model.banner != nil || model.celebration != nil || model.notice != nil || model.wipeout != nil { return true }
        if model.state.phase == .waitingOnUser || model.state.phase == .noSignal { return true }
        if model.phone != nil && !model.phoneMinimized { return true }
        return IntroGate.shared.isShowing || window?.isKeyWindow != true
    }

    private func tick() {
        let now = Date()
        playNextCelebration()
        if model.tip != nil, let expires = tipExpires, now >= expires { leaveTip(dismissed: false) }
        guard model.tip == nil, !tipsBlocked else { return }
        if let id = arsenal.progress.tipNext, now.timeIntervalSince(sessionStartedAt) > 20, model.state.phase == .idle,
           let weapon = model.weapons.first(where: { $0.id == id }) {
            arsenal.update { $0.tipNext = nil }
            show(ActiveTip(rule: nil, weaponID: id, text: "Weapon of the day: \(weapon.name). \(weapon.summary)",
                           short: weapon.name, action: weapon.when == .midTurn ? .none : .fire))
        } else if let rule = tipEngine.next(signals(now: now), progress: arsenal.progress, now: now) {
            let name = model.weapons.first { $0.id == rule.weaponID }?.name ?? rule.rawValue.uppercased()
            show(ActiveTip(rule: rule, weaponID: rule.weaponID, text: rule.text, short: name, action: rule.action))
        }
    }

    private func show(_ tip: ActiveTip) {
        model.tip = tip
        // With VoiceOver running a tip stays until dismissed: twelve seconds is not enough to reach it.
        tipExpires = NSWorkspace.shared.isVoiceOverEnabled ? nil : Date().addingTimeInterval(Self.tipDuration)
        arsenal.update {
            $0.remember(tip: tip.weaponID, text: tip.text, at: Date())
            $0.revealed.insert(tip.weaponID)
        }
        Announce.say("Tip-off: \(tip.text)" + (tip.action == .none ? "" : " Command Return to use it."))
    }

    /// Takes the tip off screen. A dismissed tip does not count against its lifetime showings.
    func leaveTip(dismissed: Bool) {
        guard let tip = model.tip else { return }
        if let rule = tip.rule {
            var progress = arsenal.progress
            tipEngine.left(rule, dismissed: dismissed, progress: &progress, now: Date())
            arsenal.update { $0 = progress }
        }
        model.tip = nil
        tipExpires = nil
        tipGraceUntil = Date().addingTimeInterval(2)
    }

    func acceptTip() {
        guard let tip = model.tip else { return }
        leaveTip(dismissed: false)
        let before = arsenal.progress
        arsenal.update { $0.tipsAccepted += 1 }
        celebrate(from: before)
        guard tip.action != .none, let weapon = model.weapons.first(where: { $0.id == tip.weaponID }) else { return }
        fire(weapon)
    }

    func muteTip() {
        guard let tip = model.tip else { return }
        arsenal.update { $0.muted.insert(tip.weaponID) }
        leaveTip(dismissed: true)
    }

    func windowDidResignKey(_ notification: Notification) { resignedAt = Date() }

    func windowDidBecomeKey(_ notification: Notification) {
        if let left = resignedAt, Date().timeIntervalSince(left) >= Self.awayTime {
            moments["away"] = Date().addingTimeInterval(60)
        }
        resignedAt = nil
    }

    private func perform(_ action: LoadoutMenu.Action, menu: LoadoutMenu) {
        switch action {
        case .resume, .back:
            closeMenu()
        case .otherFolder:
            closeMenu()
            NSApp.sendAction(#selector(AppDelegate.showChooser(_:)), to: nil, from: self)
        case .start, .restart, .newSession:
            if model.ended == nil, model.state.phase == .working || model.state.phase == .waitingOnUser,
               !confirmRestart() { return }
            loadout = menu.loadout
            store.save(loadout, for: model.folder)
            closeMenu()
            startSession(flags: menu.flags(for: action), shell: menu.startsShell(for: action))
        }
    }

    private func confirmRestart() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Claude is in the middle of something"
        alert.informativeText = "Restarting ends the running Claude now. Work it has not finished in this turn is lost."
        alert.addButton(withTitle: "Restart")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: Menu actions

    @objc func toggleHUD(_ sender: Any?) {
        model.hudVisible.toggle()
        jobBandHeight.constant = model.hudVisible ? model.bandHeight : 0
        jobBand.isHidden = !model.hudVisible
        if !model.hudVisible {
            dismissBanner()
            if model.tip != nil { leaveTip(dismissed: true) }
        }
        layoutIntel()
        layoutRadioLine(visible: RadioModel.shared.lineVisible)
    }

    @objc func biggerText(_ sender: Any?) { resizeFont(by: 1) }
    @objc func smallerText(_ sender: Any?) { resizeFont(by: -1) }

    private func resizeFont(by delta: CGFloat) {
        let current = Prefs.font
        let size = min(40, max(8, current.pointSize + delta))
        applyFont(NSFontManager.shared.convert(current, toSize: size))
    }

    @objc func showFontPanel(_ sender: Any?) {
        NSFontManager.shared.target = self
        NSFontManager.shared.setSelectedFont(Prefs.font, isMultiple: false)
        NSFontManager.shared.orderFrontFontPanel(self)
    }

    @objc func changeFont(_ sender: NSFontManager?) {
        guard let manager = sender else { return }
        applyFont(manager.convert(Prefs.font))
    }

    private func applyFont(_ font: NSFont) {
        Prefs.font = font
        NotificationCenter.default.post(name: .sundownFontChanged, object: nil)
    }

    func reloadFont() { terminal?.font = Prefs.font }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        if model.columns != newCols { model.columns = newCols }
        terminalRows = newRows
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, source === self.terminal else { return }
            self.model.ended = .exited(exitCode)
            self.layoutBand()
            self.clearPhone()
            // 130 and 143 are the user ending Claude with Ctrl-C or the window closing it.
            let code = exitCode ?? 0
            if !self.model.plainShell {
                if code == 0 || code == 130 || code == 143 {
                    let world = self.model.world
                    self.wipeoutTimer?.invalidate()
                    self.model.wipeout = nil
                    let due = self.arsenal.progress.insightsDue(now: Date())
                    self.model.insightsNudge = due
                    if due { self.arsenal.update { $0.lastInsights = Date() } }
                    self.model.gameOver = GameOverStats(seconds: world.startedAt.map { Date().timeIntervalSince($0) } ?? 0, turns: world.turns,
                                                        toolCalls: world.toolCalls, filesEdited: world.filesEdited,
                                                        helpers: world.helpersUsed, costUSD: self.model.state.costUSD)
                } else {
                    self.showWipeout(Wipeout(number: (self.model.world.lastWipeout?.number ?? 0) + 1,
                                             reason: "Claude Code quit unexpectedly (exit code \(code))"), lasting: nil)
                }
            }
            self.cancelQueued()
            self.model.wheel = nil
            self.model.stash = nil
            self.model.tip = nil
            self.endTrip()
            self.dismissBanner()
            if !self.model.hudVisible { self.toggleHUD(nil) }
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        pruneTimer?.invalidate()
        tipTimer?.invalidate()
        queueTimer?.invalidate()
        celebrationTimer?.invalidate()
        tripTimer?.invalidate()
        noticeTimer?.invalidate()
        bannerTimer?.invalidate()
        phoneTimer?.invalidate()
        wipeoutTimer?.invalidate()
        if model.ended == nil { terminal?.terminate() }
        SoundtrackStore.shared.saveIfNeeded()
        listener?.stop()
        if IntroGate.shared.owner == ObjectIdentifier(model) { IntroGate.shared.dismiss() }
        onClose?(self)
    }
}

extension Notification.Name {
    static let sundownFontChanged = Notification.Name("SundownFontChanged")
    static let sundownBandChanged = Notification.Name("SundownBandChanged")
}

/// Tells the user Claude is waiting when Sundown is not the front app.
enum Attention {
    private static var askedPermission = false

    static func request(message: String, folder: String) {
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)

        // Notifications need a real app bundle; a bare debug binary has none.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let centre = UNUserNotificationCenter.current()
        let post = {
            let content = UNMutableNotificationContent()
            content.title = "Your move — \(folder)"
            content.body = message.replacingOccurrences(of: "YOUR MOVE", with: "").trimmingCharacters(in: .whitespaces)
            if content.body.isEmpty { content.body = "Claude is waiting for you." }
            centre.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        if askedPermission {
            post()
        } else {
            askedPermission = true
            centre.requestAuthorization(options: [.alert, .sound]) { granted, _ in if granted { post() } }
        }
    }
}
