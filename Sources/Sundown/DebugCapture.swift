import AppKit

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
