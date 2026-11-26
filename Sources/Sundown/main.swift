import AppKit

let arguments = CommandLine.arguments
if let flag = arguments.firstIndex(of: "--snapshot"), arguments.count > flag + 1 {
    _ = NSApplication.shared
    MainActor.assumeIsolated {
        Snapshot.run(into: URL(fileURLWithPath: arguments[flag + 1], isDirectory: true))
    }
    exit(0)
}

if let flag = arguments.firstIndex(of: "--capture-test"), arguments.count > flag + 1 {
    _ = NSApplication.shared
    MainActor.assumeIsolated { CaptureTest.run(into: URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)) }
    exit(0)
}

if let flag = arguments.firstIndex(of: "--trip-check"), arguments.count > flag + 1 {
    _ = NSApplication.shared
    MainActor.assumeIsolated { TripCheck.run(into: URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)) }
    exit(0)
}

if let flag = arguments.firstIndex(of: "--icon"), arguments.count > flag + 1 {
    _ = NSApplication.shared
    MainActor.assumeIsolated { Snapshot.icon(to: URL(fileURLWithPath: arguments[flag + 1])) }
    exit(0)
}

// Holding a key must repeat it, not open the accent picker: Claude Code's voice mode
// detects a held Space by its repeats.
UserDefaults.standard.register(defaults: ["ApplePressAndHoldEnabled": false])

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
