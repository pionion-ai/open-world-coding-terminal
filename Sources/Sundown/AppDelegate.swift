import AppKit
import SwiftUI
import SundownCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private let pinnedMenu = NSMenu(title: "Pinned Weapons")
    private let recentTipsMenu = NSMenu(title: "Recent Tip-offs")
    private var sessions: [SessionWindowController] = []
    private var chooser: NSWindow?
    private var keyMonitor: Any?
    private let chooserState = ChooserState()
    private lazy var store: LoadoutStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return LoadoutStore(file: support.appendingPathComponent("Sundown/loadouts.json"))
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.adoptOldSettings()
        NSApp.mainMenu = buildMenu()
        DebugCapture.installIfRequested()
        ScreenshotTour.startIfRequested(self)
        DemoReel.startIfRequested(self)
        TripRenderer.warmUp()
        SessionWindowController.removeStaleSockets()
        NotificationCenter.default.addObserver(forName: .sundownFontChanged, object: nil, queue: .main) { [weak self] _ in
            self?.sessions.forEach { $0.reloadFont() }
        }
        NotificationCenter.default.addObserver(forName: .sundownBandChanged, object: nil, queue: .main) { [weak self] _ in
            self?.sessions.forEach { $0.reloadBand() }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if IntroGate.shared.isShowing {
                // Menu shortcuts still work; any other key just skips the intro.
                if event.modifierFlags.contains(.command) { return event }
                IntroGate.shared.dismiss()
                return nil
            }
            if let self, event.window === self.chooser {
                if let menu = self.chooserState.menu { return menu.handle(event) ? nil : event }
                let used = self.chooserState.handle(event, pick: { [weak self] folder, quick in self?.pick(folder, quick: quick) },
                                                    browse: { [weak self] in self?.browse() })
                return used ? nil : event
            }
            if let session = event.window?.windowController as? SessionWindowController {
                if session.handleMenuKey(event) { return nil }
                session.dismissBanner()
                session.dismissWipeout()
            }
            return event
        }

        if sessions.isEmpty { showChooser() }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Folders dropped on the dock icon (or passed on the command line) open straight into a session.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            let folder = isDirectory.boolValue ? url : url.deletingLastPathComponent()
            openSession(folder: folder, loadout: store.loadout(for: folder))
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Closing each window ends its session and removes its socket file.
        for session in sessions { session.window?.close() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showChooser() }
        return true
    }

    /// For the screenshot tour: the newest session window, and the start window.
    var newestSession: SessionWindowController? { sessions.last }
    var startWindow: NSWindow? { chooser }

    // MARK: Windows

    /// Opens a session in its own window, or as a tab of `host` when one is given.
    func openSession(folder: URL, loadout: Loadout, tabOf host: NSWindow? = nil, remember: Bool = true) {
        RecentFolders.add(folder)
        chooserState.menu = nil
        let controller = SessionWindowController(folder: folder, loadout: loadout, store: store, remember: remember && host == nil)
        controller.onClose = { [weak self] closed in self?.sessions.removeAll { $0 === closed } }
        sessions.append(controller)
        if let host, let window = controller.window {
            host.addTabbedWindow(window, ordered: .above)
            window.makeKeyAndOrderFront(nil)
        } else {
            controller.showWindow(nil)
        }
        chooser?.close()
        chooser = nil
    }

    /// A folder was picked: show its Loadout, or start at once when `quick`.
    private func pick(_ folder: URL, quick: Bool) {
        let remembered = store.loadout(for: folder)
        if quick {
            openSession(folder: folder, loadout: remembered)
            return
        }
        chooserState.menu = LoadoutMenuModel(mode: .start, loadout: remembered, folder: folder) { [weak self] action, menu in
            switch action {
            case .start: self?.openSession(folder: folder, loadout: menu.loadout)
            default: self?.chooserState.menu = nil
            }
        }
    }

    @objc func showChooser(_ sender: Any? = nil) {
        if let chooser {
            chooser.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 500),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = Brand.name
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(hex: Theme.backgroundHex)
        IntroGate.shared.claim(for: window)
        chooserState.recents = RecentFolders.all
        chooserState.selected = 0
        window.contentView = NSHostingView(rootView: ChooserView(
            state: chooserState,
            pick: { [weak self] folder, quick in self?.pick(folder, quick: quick) },
            browse: { [weak self] in self?.browse() },
            introID: ObjectIdentifier(window)))
        window.center()
        window.makeKeyAndOrderFront(nil)
        chooser = window
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = "Choose the folder to run Claude Code in"
        if panel.runModal() == .OK, let url = panel.url {
            pick(url, quick: false)
        }
    }

    /// The session window a new tab should join: the key window, else the most recent session.
    private var frontSessionWindow: NSWindow? {
        for window in [NSApp.keyWindow, NSApp.mainWindow] {
            if let window, window.windowController is SessionWindowController { return window }
        }
        return sessions.last?.window
    }

    /// ⌘T: another session in the front window's folder, as a tab, with the same loadout.
    @objc func newTab(_ sender: Any?) {
        guard let host = frontSessionWindow, let current = host.windowController as? SessionWindowController else {
            showChooser()
            return
        }
        openSession(folder: current.model.folder, loadout: current.loadoutForNewTab, tabOf: host)
    }

    /// ⌘⇧T: a plain shell in the front window's folder, as a tab.
    @objc func newShellTab(_ sender: Any?) {
        guard let host = frontSessionWindow, let current = host.windowController as? SessionWindowController else {
            showChooser()
            return
        }
        var loadout = current.loadoutForNewTab
        loadout.session = .shell
        openSession(folder: current.model.folder, loadout: loadout, tabOf: host)
    }

    @objc func toggleIntro(_ sender: Any?) { Prefs.playIntro.toggle() }
    @objc func toggleSmoothText(_ sender: Any?) { Prefs.smoothText.toggle() }
    @objc func toggleGPUText(_ sender: Any?) {
        Prefs.gpuText.toggle()
        sessions.forEach { $0.applyTextRendering() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleIntro(_:)) {
            menuItem.state = Prefs.playIntro ? .on : .off
        } else if menuItem.action == #selector(toggleSmoothText(_:)) {
            menuItem.state = Prefs.smoothText ? .on : .off
        } else if menuItem.action == #selector(toggleGPUText(_:)) {
            menuItem.state = Prefs.gpuText ? .on : .off
        } else if menuItem.action == #selector(toggleTips(_:)) {
            menuItem.state = Prefs.tipsEnabled ? .on : .off
        } else if menuItem.action == #selector(quietForAnHour(_:)) {
            menuItem.state = Date() < Prefs.quietUntil ? .on : .off
        } else if menuItem.action == #selector(useGameStyle(_:)) {
            menuItem.state = Prefs.stashPlain ? .off : .on
        } else if menuItem.action == #selector(usePlainStyle(_:)) {
            menuItem.state = Prefs.stashPlain ? .on : .off
        }
        return true
    }

    // MARK: Stash menu

    @objc func toggleTips(_ sender: Any?) { Prefs.tipsEnabled.toggle() }
    /// Silences tip-offs and acquired lines for an hour, for presenting; choosing it again ends the quiet.
    @objc func quietForAnHour(_ sender: Any?) {
        Prefs.quietUntil = Date() < Prefs.quietUntil ? .distantPast : Date().addingTimeInterval(3600)
    }
    @objc func useGameStyle(_ sender: Any?) { Prefs.stashPlain = false }
    @objc func usePlainStyle(_ sender: Any?) { Prefs.stashPlain = true }

    @objc func resetStash(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Reset Stash progress?"
        alert.informativeText = "Found weapons, stars, rank, pins and tip history start over. Claude Code itself is not touched."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { ArsenalStore.shared.reset() }
    }

    /// Fills the Pinned Weapons and Recent Tip-offs menus each time they are about to be used.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let progress = ArsenalStore.shared.progress
        menu.removeAllItems()
        if menu === pinnedMenu {
            for (index, id) in progress.pins.enumerated() {
                guard let weapon = Arsenal.catalogue.first(where: { $0.id == id }) else {
                    let item = NSMenuItem(title: id.replacingOccurrences(of: "yours:", with: "/"),
                                          action: #selector(SessionWindowController.firePinned(_:)), keyEquivalent: "\(index + 1)")
                    item.tag = index + 1
                    menu.addItem(item)
                    continue
                }
                let item = NSMenuItem(title: "\(weapon.name.capitalized)  (\(weapon.label))" + (weapon.confirm ? "…" : ""),
                                      action: #selector(SessionWindowController.firePinned(_:)), keyEquivalent: "\(index + 1)")
                item.tag = index + 1
                menu.addItem(item)
            }
            if progress.pins.isEmpty {
                menu.addItem(NSMenuItem(title: "Pin weapons in the Stash with ⌘D", action: nil, keyEquivalent: ""))
            }
        } else if menu === recentTipsMenu {
            for tip in progress.recentTips {
                let item = NSMenuItem(title: tip.text, action: #selector(SessionWindowController.showWeapon(_:)), keyEquivalent: "")
                item.representedObject = tip.weaponID
                menu.addItem(item)
            }
            if progress.recentTips.isEmpty {
                menu.addItem(NSMenuItem(title: "No tip-offs yet", action: nil, keyEquivalent: ""))
            }
        }
    }

    // MARK: Menu

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        func submenu(_ title: String, _ build: (NSMenu) -> Void) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            build(menu)
            item.submenu = menu
            main.addItem(item)
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                 modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            menu.addItem(item)
        }

        submenu(Brand.name) { menu in
            add(menu, "About \(Brand.name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
            menu.addItem(.separator())
            add(menu, "Hide \(Brand.name)", #selector(NSApplication.hide(_:)), "h")
            add(menu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", modifiers: [.command, .option])
            menu.addItem(.separator())
            add(menu, "Quit \(Brand.name)", #selector(NSApplication.terminate(_:)), "q")
        }
        submenu("File") { menu in
            add(menu, "New Session…", #selector(showChooser(_:)), "n", target: self)
            add(menu, "New Tab", #selector(newTab(_:)), "t", target: self)
            add(menu, "New Shell Tab", #selector(newShellTab(_:)), "t", modifiers: [.command, .shift], target: self)
            add(menu, "Close Window", #selector(NSWindow.performClose(_:)), "w")
        }
        submenu("Edit") { menu in
            add(menu, "Copy", #selector(NSText.copy(_:)), "c")
            add(menu, "Paste", #selector(NSText.paste(_:)), "v")
            add(menu, "Select All", #selector(NSText.selectAll(_:)), "a")
        }
        submenu("View") { menu in
            add(menu, "Command Wheel", #selector(SessionWindowController.toggleWheel(_:)), "k")
            add(menu, "Radio", #selector(SessionWindowController.toggleRadio(_:)), "r")
            add(menu, "Show or Hide Radio Line", #selector(SessionWindowController.toggleRadioLine(_:)), "r", modifiers: [.command, .shift])
            add(menu, "Loadout…", #selector(SessionWindowController.toggleLoadout(_:)), "p")
            add(menu, "Show or Hide Intel", #selector(SessionWindowController.toggleIntel(_:)), "i")
            add(menu, "MCP Servers", #selector(SessionWindowController.toggleMCP(_:)), "s", modifiers: [.command, .shift])
            add(menu, "Trip", #selector(SessionWindowController.toggleTrip(_:)), "m", modifiers: [.command, .shift])
            add(menu, "Trip Follows the Sound", #selector(SessionWindowController.toggleTripSound(_:)))
            add(menu, "Phone Calls From Helpers", #selector(SessionWindowController.togglePhoneCalls(_:)))
            add(menu, "Show or Hide HUD", #selector(SessionWindowController.toggleHUD(_:)), "u", modifiers: [.command, .shift])
            add(menu, "Compact Bottom Strip", #selector(SessionWindowController.toggleBandSize(_:)), "b", modifiers: [.command, .shift])
            menu.addItem(.separator())
            add(menu, "Bigger Text", #selector(SessionWindowController.biggerText(_:)), "+")
            add(menu, "Smaller Text", #selector(SessionWindowController.smallerText(_:)), "-")
            add(menu, "Font…", #selector(SessionWindowController.showFontPanel(_:)))
            add(menu, "Smooth Text", #selector(toggleSmoothText(_:)), target: self)
            add(menu, "GPU Text Rendering", #selector(toggleGPUText(_:)), target: self)
            menu.addItem(.separator())
            add(menu, "Play Intro at Launch", #selector(toggleIntro(_:)), target: self)
            menu.addItem(.separator())
            add(menu, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", modifiers: [.command, .control])
        }
        submenu("Stash") { menu in
            add(menu, "The Stash", #selector(SessionWindowController.toggleStash(_:)), "j")
            menu.addItem(.separator())
            for dynamic in [pinnedMenu, recentTipsMenu] {
                dynamic.delegate = self
                let item = NSMenuItem(title: dynamic.title, action: nil, keyEquivalent: "")
                item.submenu = dynamic
                menu.addItem(item)
            }
            menu.addItem(.separator())
            add(menu, "Tip-offs", #selector(toggleTips(_:)), target: self)
            add(menu, "Quiet for an Hour", #selector(quietForAnHour(_:)), target: self)
            menu.addItem(.separator())
            add(menu, "Game Style", #selector(useGameStyle(_:)), target: self)
            add(menu, "Plain Style", #selector(usePlainStyle(_:)), target: self)
            menu.addItem(.separator())
            add(menu, "Reset Stash Progress…", #selector(resetStash(_:)), target: self)
        }
        submenu("Window") { menu in
            add(menu, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
            add(menu, "Zoom", #selector(NSWindow.performZoom(_:)))
            NSApp.windowsMenu = menu
        }
        return main
    }
}

extension SessionWindowController: NSMenuItemValidation {
    /// Ticks the Phone Calls menu item to match the setting.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(togglePhoneCalls(_:)) {
            menuItem.state = Prefs.phoneEnabled ? .on : .off
        } else if menuItem.action == #selector(toggleTripSound(_:)) {
            menuItem.state = Prefs.tripFollowsSound == true ? .on : .off
        } else if menuItem.action == #selector(toggleBandSize(_:)) {
            menuItem.state = Prefs.compactBand ? .on : .off
        }
        return true
    }
}
