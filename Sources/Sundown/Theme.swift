import AppKit
import SwiftUI
import SwiftTerm
import SundownCore

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// The Sundown palette. Values come from the design doc's Palette table.
enum Theme {
    static let backgroundHex: UInt32 = 0x140B2E
    static let textHex: UInt32 = 0xFFF1E0
    static let pinkHex: UInt32 = 0xFF3EA5
    static let tealHex: UInt32 = 0x19E3D1
    static let orangeHex: UInt32 = 0xFF8A3C
    static let violetHex: UInt32 = 0x9B6BFF
    static let yellowHex: UInt32 = 0xFFD23F
    static let redHex: UInt32 = 0xFF4D6D

    static let background = SwiftUI.Color(nsColor: NSColor(hex: backgroundHex))
    static let text = SwiftUI.Color(nsColor: NSColor(hex: textHex))
    static let pink = SwiftUI.Color(nsColor: NSColor(hex: pinkHex))
    static let teal = SwiftUI.Color(nsColor: NSColor(hex: tealHex))
    static let orange = SwiftUI.Color(nsColor: NSColor(hex: orangeHex))
    static let violet = SwiftUI.Color(nsColor: NSColor(hex: violetHex))
    static let yellow = SwiftUI.Color(nsColor: NSColor(hex: yellowHex))
    static let red = SwiftUI.Color(nsColor: NSColor(hex: redHex))
    static let dim = SwiftUI.Color(nsColor: NSColor(hex: textHex, alpha: 0.55))

    /// How strongly the terminal's own background covers the dusk backdrop.
    static let terminalBackgroundOpacity: CGFloat = 0.84

    /// The 16 named terminal colours: normal then bright. Brights are lighter, not new hues.
    static let ansiHex: [UInt32] = [
        0x2A1D55, redHex, 0x3DF5B0, yellowHex, 0x7C8CFF, pinkHex, tealHex, 0xE8DCCB,
        0x6A5A99, 0xFF8FA5, 0x8CFAD0, 0xFFE27A, 0xAAB5FF, 0xFF7CC3, 0x7AF2E6, textHex,
    ]

    static var ansi: [SwiftTerm.Color] {
        ansiHex.map { hex in
            SwiftTerm.Color(red: UInt16((hex >> 16) & 0xFF) * 257, green: UInt16((hex >> 8) & 0xFF) * 257,
                            blue: UInt16(hex & 0xFF) * 257)
        }
    }

    static func color(for kind: ToolKind) -> SwiftUI.Color {
        switch kind {
        case .read: return teal
        case .edit: return pink
        case .shell: return orange
        case .web: return text
        case .agent: return violet
        case .other: return yellow
        }
    }

    /// Heavy slanted display lettering for the HUD, from system faces only.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black, design: .default).italic()
    }

    // The house faces, all shipped with macOS. Monospace is kept for what really is
    // terminal text: commands, paths, keys and figures.

    /// Tight poster capitals for names and titles.
    static func poster(_ size: CGFloat) -> Font {
        NSFont(name: "Futura-CondensedExtraBold", size: size) != nil ? .custom("Futura-CondensedExtraBold", fixedSize: size)
                                                                     : .system(size: size, weight: .black)
    }

    /// Sentences: descriptions, advice, anything read rather than scanned.
    static func prose(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> Font {
        let name = "AvenirNext-" + (bold ? "DemiBold" : "Medium") + (italic ? "Italic" : "")
        return NSFont(name: name, size: size) != nil ? .custom(name, fixedSize: size) : .system(size: size, weight: bold ? .semibold : .medium)
    }

    /// A hand-lettered accent, used sparingly: one phrase per screen at most.
    static func script(_ size: CGFloat) -> Font {
        NSFont(name: "BrushScriptMT", size: size) != nil ? .custom("BrushScriptMT", fixedSize: size) : .system(size: size, weight: .bold).italic()
    }

    static let ink = SwiftUI.Color(nsColor: NSColor(hex: 0x140B2E))

    static func mono(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension View {
    /// Soft neon glow in the given colour.
    func glow(_ color: SwiftUI.Color, radius: CGFloat = 6) -> some View {
        shadow(color: color.opacity(0.85), radius: radius).shadow(color: color.opacity(0.45), radius: radius * 2.2)
    }
}

/// Stored preferences.
enum Prefs {
    private static let defaults = UserDefaults.standard

    /// The app's bundle identifier changed each time it was renamed. Carry the settings saved
    /// under the old one across, once, so recent folders, font and radio choices survive.
    static func adoptOldSettings() {
        guard !defaults.bool(forKey: "adoptedOldSettings") else { return }
        defaults.set(true, forKey: "adoptedOldSettings")
        // Most recent identifier first, so its values win over older ones.
        for domain in ["local.sundown.terminal"] {
            guard let old = defaults.persistentDomain(forName: domain) else { continue }
            for (key, value) in old where key != "adoptedOldSettings" && defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
    }

    static var playIntro: Bool {
        get { defaults.object(forKey: "playIntro") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "playIntro") }
    }

    /// Whether helper agents ring the phone at all.
    static var phoneEnabled: Bool {
        get { defaults.object(forKey: "phoneEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "phoneEnabled") }
    }

    /// New output cross-fades in instead of snapping.
    static var smoothText: Bool {
        get { defaults.object(forKey: "smoothText") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "smoothText") }
    }

    /// Draw terminal text on the GPU with weight-corrected blending.
    static var gpuText: Bool {
        get { defaults.bool(forKey: "gpuText") }
        set { defaults.set(newValue, forKey: "gpuText") }
    }

    static var intelVisible: Bool {
        get { defaults.object(forKey: "intelVisible") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "intelVisible") }
    }

    static var font: NSFont {
        get {
            let size = defaults.object(forKey: "fontSize") as? Double ?? 14
            if let name = defaults.string(forKey: "fontName"), let font = NSFont(name: name, size: size) { return font }
            // Medium weight: on a dark background thin strokes look ragged, fuller ones look smooth.
            return NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
        }
        set {
            defaults.set(Double(newValue.pointSize), forKey: "fontSize")
            // The system monospaced face has a private name that cannot be looked up again; store nothing for it.
            let isSystem = newValue.fontName.hasPrefix(".")
            defaults.set(isSystem ? nil : newValue.fontName, forKey: "fontName")
        }
    }
}
