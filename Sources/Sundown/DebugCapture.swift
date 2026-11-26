import AppKit
import SundownCore

/// Developer aid, off unless SUNDOWN_DEBUG_CAPTURE names a folder: on SIGUSR1 the app
/// saves a picture of each of its own windows there. Used to check the live look
/// without screen-recording permission.
enum DebugCapture {
    private static var source: DispatchSourceSignal?
    private static var tabSource: DispatchSourceSignal?

    static func installIfRequested() {
        guard let folder = ProcessInfo.processInfo.environment["SUNDOWN_DEBUG_CAPTURE"], !folder.isEmpty else { return }
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler {
            for (index, window) in NSApp.windows.filter(\.isVisible).enumerated() {
                guard let view = window.contentView?.superview ?? window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let url = URL(fileURLWithPath: folder).appendingPathComponent("window-\(index).png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
        source.resume()
        self.source = source

        // SIGUSR2 opens a Claude tab and a shell tab, so tabs can be checked without key presses.
        signal(SIGUSR2, SIG_IGN)
        let tabs = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        tabs.setEventHandler {
            guard let delegate = NSApp.delegate as? AppDelegate else { return }
            delegate.newTab(nil)
            delegate.newShellTab(nil)
        }
        tabs.resume()
        tabSource = tabs
    }
}


/// Developer aid: with SUNDOWN_TOUR naming a folder, the app photographs itself. It shows the start
/// screen, opens a real session in SUNDOWN_TOUR_FOLDER (or the current folder), walks through its
/// screens, saves a picture of its own window at each stop, and quits. The pictures are drawn by the
/// app from its own views: nothing of the screen or of other apps is captured.
enum ScreenshotTour {
    private static var stops: [(wait: TimeInterval, name: String?, act: (SessionWindowController) -> Void)] = []

    static func startIfRequested(_ app: AppDelegate) {
        let environment = ProcessInfo.processInfo.environment
        guard let out = environment["SUNDOWN_TOUR"], !out.isEmpty else { return }
        let folder = URL(fileURLWithPath: out, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = URL(fileURLWithPath: environment["SUNDOWN_TOUR_FOLDER"] ?? FileManager.default.currentDirectoryPath, isDirectory: true)

        func save(_ image: CGImage?, _ name: String) {
            guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                print("tour: no picture for \(name)")
                return
            }
            let url = folder.appendingPathComponent("\(name).png")
            try? png.write(to: url)
            print(url.path)
        }

        // Each stop: do something, wait for it to settle, take the picture. A nil name takes none.
        stops = [
            (7, "01-session", { _ in }),
            (1.6, "02-stash", { $0.toggleStash(nil) }),
            (0.8, nil, { $0.toggleStash(nil) }),
            (1.4, "03-command-wheel", { $0.toggleWheel(nil) }),
            (0.8, nil, { $0.toggleWheel(nil) }),
            (1.4, "04-loadout", { $0.toggleLoadout(nil) }),
            (0.8, nil, { $0.toggleLoadout(nil) }),
            (3.5, "05-radio", { $0.toggleRadio(nil) }),
            (0.8, nil, { $0.toggleRadio(nil) }),
        ]

        // SUNDOWN_TOUR_FORGET: a folder to take off the recent list first (a leftover from testing, say).
        if let forget = environment["SUNDOWN_TOUR_FORGET"], !forget.isEmpty {
            RecentFolders.remove(URL(fileURLWithPath: forget, isDirectory: true))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            IntroGate.shared.dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let start = app.startWindow?.contentView { save(WindowPicture.take(of: start, text: nil), "00-start") }
                // A fresh conversation with default settings, and the folder's remembered loadout left alone.
                let wasRecent = RecentFolders.all.contains { $0.standardizedFileURL == project.standardizedFileURL }
                app.openSession(folder: project, loadout: Loadout(), remember: false)
                var at = 0.0
                for stop in stops {
                    at += 0.05
                    let begin = at
                    at += stop.wait
                    let end = at
                    DispatchQueue.main.asyncAfter(deadline: .now() + begin) {
                        if let session = app.newestSession { stop.act(session) }
                    }
                    if let name = stop.name {
                        DispatchQueue.main.asyncAfter(deadline: .now() + end) { save(app.newestSession?.windowPicture(), name) }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + at + 1) {
                    if !wasRecent { RecentFolders.remove(project) }      // the tour leaves no trace in the recent list
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
