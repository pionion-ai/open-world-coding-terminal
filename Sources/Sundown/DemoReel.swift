import AppKit
import SundownCore

/// Developer aid for recording demos: with SUNDOWN_DEMO naming a script (JSON), the app plays it
/// on itself. It moves a drawn pointer, clicks and types by posting ordinary events to its own
/// windows, so every menu behaves exactly as it does under a real hand. Nothing outside the app
/// is touched and no permission is needed. `scripts/demo/record.sh` runs it against a stand-in for
/// Claude Code, in a throwaway home folder, and records the screen.
///
/// Script: `{"stage": [width, height], "font": size, "recents": [folders], "steps": [...]}`. Each step is one of
///   {"move": [x, y], "from": "tl|tr|bl|br|c", "over": seconds}   pointer to a point in the front window
///   {"click": true}                                              press and release there
///   {"type": "text", "per": seconds}                             key presses, one per character
///   {"key": keyCode, "chars": "..."}                             one key press
///   {"wait": seconds}
///   {"quit": true}
/// and may carry "then": seconds to pause before the next step.
enum DemoReel {
    private static var backdrop: NSWindow?
    private static var pointer: PointerOverlay?
    private static var stage = NSRect.zero
    private static var keeper: Timer?
    private static var steps: [[String: Any]] = []

    static func startIfRequested(_ app: AppDelegate) {
        guard let path = ProcessInfo.processInfo.environment["SUNDOWN_DEMO"], !path.isEmpty,
              let data = FileManager.default.contents(atPath: path),
              let script = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let screen = NSScreen.main else { return }
        steps = script["steps"] as? [[String: Any]] ?? []
        let size = (script["stage"] as? [Double]).flatMap { $0.count == 2 ? NSSize(width: $0[0], height: $0[1]) : nil }
            ?? NSSize(width: 1360, height: 765)
        stage = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: (screen.frame.midY - size.height / 2).rounded(),
                       width: size.width, height: size.height)

        // A clean slate: the recents and the sidebar are part of the story, the splash is not.
        Prefs.playIntro = false
        Prefs.intelVisible = false
        if let size = script["font"] as? Double { Prefs.font = NSFont.monospacedSystemFont(ofSize: size, weight: .medium) }
        for folder in (script["recents"] as? [String] ?? []).reversed() {
            RecentFolders.add(URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true))
        }

        // The recorder crops to the stage; it reads the rectangle (top-left origin, in points) from here.
        let line = "demo-stage \(Int(stage.minX)) \(Int(screen.frame.maxY - stage.maxY)) \(Int(stage.width)) \(Int(stage.height))\n"
        FileHandle.standardOutput.write(Data(line.utf8))

        let back = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        back.backgroundColor = NSColor(hex: Theme.backgroundHex)
        back.ignoresMouseEvents = true
        back.isReleasedWhenClosed = false
        back.orderFront(nil)
        backdrop = back
        pointer = PointerOverlay(screen: screen, start: NSPoint(x: stage.maxX - 220, y: stage.minY + 150))

        // Every window sits on the stage: sessions fill it, the start window is centred in it.
        keeper = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { _ in
            for window in contentWindows {
                if window.windowController is SessionWindowController {
                    if window.frame != stage { window.setFrame(stage, display: true) }
                } else {
                    let origin = NSPoint(x: (stage.midX - window.frame.width / 2).rounded(), y: (stage.midY - window.frame.height / 2).rounded())
                    if window.frame.origin != origin { window.setFrameOrigin(origin) }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            IntroGate.shared.dismiss()
            play(0)
        }
    }

    /// The app's own windows, front first, without the demo's backdrop and pointer.
    private static var contentWindows: [NSWindow] {
        NSApp.orderedWindows.filter { $0.isVisible && $0 !== backdrop && $0 !== pointer?.window && $0.styleMask.contains(.titled) }
    }

    private static func play(_ index: Int) {
        guard steps.indices.contains(index) else { return }
        let step = steps[index]
        var took = 0.0
        if let to = step["move"] as? [Double], to.count == 2, let window = contentWindows.first {
            let over = step["over"] as? Double ?? 0.55
            pointer?.move(to: point(x: to[0], y: to[1], from: step["from"] as? String ?? "tl", in: window.frame), over: over)
            took = over
        } else if step["click"] != nil {
            click()
            took = 0.16
        } else if let text = step["type"] as? String {
            let per = step["per"] as? Double ?? 0.05
            for (offset, character) in text.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(offset) * per) { press(String(character)) }
            }
            took = Double(text.count) * per
        } else if let code = (step["key"] as? NSNumber)?.uint16Value {
            press(step["chars"] as? String ?? "", code: code)
        } else if let wait = step["wait"] as? Double {
            took = wait
        } else if step["quit"] != nil {
            NSApp.terminate(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + took + (step["then"] as? Double ?? 0)) { play(index + 1) }
    }

    /// A point given from one corner (or the centre) of a window, y measured downwards, as a screen point.
    private static func point(x: Double, y: Double, from corner: String, in frame: NSRect) -> NSPoint {
        switch corner {
        case "tr": return NSPoint(x: frame.maxX - x, y: frame.maxY - y)
        case "bl": return NSPoint(x: frame.minX + x, y: frame.minY + y)
        case "br": return NSPoint(x: frame.maxX - x, y: frame.minY + y)
        case "c": return NSPoint(x: frame.midX + x, y: frame.midY - y)
        default: return NSPoint(x: frame.minX + x, y: frame.maxY - y)
        }
    }

    private static func click() {
        guard let pointer, let window = contentWindows.first(where: { $0.frame.contains(pointer.location) }) else { return }
        pointer.pulse()
        let local = NSPoint(x: pointer.location.x - window.frame.minX, y: pointer.location.y - window.frame.minY)
        func post(_ type: NSEvent.EventType) {
            guard let event = NSEvent.mouseEvent(with: type, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                 pressure: type == .leftMouseDown ? 1 : 0) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        post(.leftMouseDown)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { post(.leftMouseUp) }
    }

    private static let keyCodes: [String: UInt16] = ["\r": 36, " ": 49, "\u{1B}": 53, "\t": 48]

    private static func press(_ characters: String, code: UInt16? = nil) {
        guard let window = contentWindows.first else { return }
        let keyCode = code ?? keyCodes[characters] ?? 0
        // The arrow keys carry their own private-use characters, as real key presses do.
        let arrows: [UInt16: Int] = [123: NSLeftArrowFunctionKey, 124: NSRightArrowFunctionKey, 125: NSDownArrowFunctionKey, 126: NSUpArrowFunctionKey]
        let text = characters.isEmpty ? (arrows[keyCode].flatMap { UnicodeScalar($0) }.map { String(Character($0)) } ?? "") : characters
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: text,
                                               charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }
}

/// The demo's pointer: an arrow drawn in a see-through window above everything, which no click can land on.
private final class PointerOverlay {
    let window: NSWindow
    private let arrow = CALayer()
    private let ring = CAShapeLayer()
    private let origin: NSPoint
    private(set) var location: NSPoint

    init(screen: NSScreen, start: NSPoint) {
        origin = screen.frame.origin
        location = start
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        window.contentView = view

        let cursor = NSCursor.arrow
        let scale = 1.5
        arrow.contents = cursor.image
        arrow.contentsScale = screen.backingScaleFactor
        arrow.bounds = CGRect(x: 0, y: 0, width: cursor.image.size.width * scale, height: cursor.image.size.height * scale)
        arrow.anchorPoint = CGPoint(x: cursor.hotSpot.x / cursor.image.size.width, y: 1 - cursor.hotSpot.y / cursor.image.size.height)
        arrow.position = local(start)
        arrow.actions = ["contents": NSNull()]

        ring.path = CGPath(ellipseIn: CGRect(x: -16, y: -16, width: 32, height: 32), transform: nil)
        ring.fillColor = NSColor(hex: Theme.yellowHex, alpha: 0.35).cgColor
        ring.strokeColor = NSColor(hex: Theme.yellowHex).cgColor
        ring.lineWidth = 2
        ring.opacity = 0
        view.layer?.addSublayer(ring)
        view.layer?.addSublayer(arrow)
        window.orderFrontRegardless()
    }

    private func local(_ point: NSPoint) -> CGPoint { CGPoint(x: point.x - origin.x, y: point.y - origin.y) }

    func move(to point: NSPoint, over duration: TimeInterval) {
        location = point
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        arrow.position = local(point)
        CATransaction.commit()
    }

    /// A ring that spreads from the pointer's tip, so a click reads on video.
    func pulse() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.position = local(location)
        CATransaction.commit()
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.3
        grow.toValue = 1.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.38
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(group, forKey: "pulse")
    }
}
