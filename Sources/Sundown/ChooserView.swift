import SwiftUI
import SundownCore

/// What the start window is showing: the folder list, or the Loadout for a chosen folder.
final class ChooserState: ObservableObject {
    @Published var menu: LoadoutMenuModel?
    @Published var recents: [URL] = RecentFolders.all
    /// The folder row Return will open.
    @Published var selected = 0

    /// Keys on the folder list: ↑↓ move the highlight, Return starts there, ⌘O chooses another folder.
    func handle(_ event: NSEvent, pick: (URL, Bool) -> Void, browse: () -> Void) -> Bool {
        let shown = Array(recents.prefix(5))
        if event.modifierFlags.contains(.command) {
            guard event.charactersIgnoringModifiers?.lowercased() == "o" else { return false }
            browse()
            return true
        }
        switch event.keyCode {
        case 126: if !shown.isEmpty { selected = (selected - 1 + shown.count) % shown.count }
        case 125, 48: if !shown.isEmpty { selected = (selected + 1) % shown.count }
        case 36, 76:
            if shown.indices.contains(selected) { pick(shown[selected], event.modifierFlags.contains(.option)) } else { browse() }
        default: return false
        }
        return true
    }

    /// Takes one folder off the list. Nothing on disk is touched.
    func forget(_ folder: URL) {
        RecentFolders.remove(folder)
        recents = RecentFolders.all
        selected = min(selected, max(0, min(5, recents.count) - 1))
    }
}

/// The launch screen: pick a folder, then its loadout.
struct ChooserView: View {
    @ObservedObject var state: ChooserState
    private var recents: [URL] { state.recents }
    /// Called with the folder and whether to skip the Loadout (⌥-click).
    var pick: (URL, Bool) -> Void
    var browse: () -> Void
    @ObservedObject private var gate = IntroGate.shared
    let introID: ObjectIdentifier
    @ObservedObject var arsenal = ArsenalStore.shared
    /// Day number, so the featured weapon stays the same all day.
    var day = Int(Date().timeIntervalSince1970 / 86400)

    var body: some View {
        ZStack {
            if let place = Art.image("tayelet") {
                Image(nsImage: place).resizable().interpolation(.high).scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
                Theme.background.opacity(0.72)
            } else {
                DuskScene(sun: 1)
                Theme.background.opacity(0.55)
            }
            // Nothing interactive exists while the splash plays: macOS draws a control's
            // keyboard-focus ring above everything else in the window, splash included.
            if gate.owner != introID {
                if let menu = state.menu {
                    LoadoutView(model: menu).transition(.opacity)
                } else {
                    folders.transition(.opacity)
                }
            }
            if gate.owner == introID {
                LaunchIntro().transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: state.menu == nil)
        .animation(.easeOut(duration: 0.35), value: gate.owner)
        .frame(minWidth: 820, minHeight: 500)
        .ignoresSafeArea()
    }

    private var folders: some View {
        VStack(spacing: 14) {
            TitleLockup(size: 46).padding(.top, 26)
            Text(recents.isEmpty ? "CHOOSE A FOLDER TO START" : "CLICK A FOLDER TO START")
                .font(Theme.mono(12, weight: .heavy)).tracking(4).foregroundStyle(Theme.yellow).glow(Theme.orange, radius: 3)

            VStack(spacing: 7) {
                ForEach(Array(recents.prefix(5).enumerated()), id: \.element.path) { index, folder in
                    FolderRow(folder: folder, selected: index == state.selected, latest: index == 0,
                              action: { pick(folder, NSEvent.modifierFlags.contains(.option)) },
                              forget: { state.forget(folder) },
                              hover: { state.selected = index })
                }
            }
            .frame(width: 540)

            if recents.isEmpty {
                // Nothing to pick from yet, so choosing a folder is the way forward.
                ChooseButton(primary: true, action: browse)
            } else {
                HStack(spacing: 12) {
                    Text("OR").font(Theme.mono(10, weight: .heavy)).tracking(2).foregroundStyle(Theme.text.opacity(0.6))
                    ChooseButton(primary: false, action: browse)
                }
                Text("⏎ START IN THE HIGHLIGHTED FOLDER   ·   ↑↓ PICK   ·   ⌥-CLICK SKIPS THE LOADOUT")
                    .font(Theme.mono(9.5, weight: .bold)).tracking(1.2).foregroundStyle(Theme.text.opacity(0.6))
            }
            Spacer(minLength: 0)
            if !Prefs.stashPlain, let weapon = Arsenal.weaponOfTheDay(in: Arsenal.catalogue, progress: arsenal.progress, day: day) {
                WeaponOfTheDay(weapon: weapon, asked: arsenal.progress.tipNext == weapon.id,
                               remind: { arsenal.update { $0.tipNext = weapon.id } })
                    .frame(width: 560).padding(.bottom, arsenal.progress.insightsDue(now: Date()) ? 0 : 14)
            }
            if arsenal.progress.insightsDue(now: Date()) {
                Text("◆ INSIDE INFO   Try /insights in your next session: a report on how you work with Claude.")
                    .font(Theme.mono(10, weight: .bold)).foregroundStyle(Theme.yellow).padding(.bottom, 12)
            }
        }
    }
}

/// "Open another folder": the main button only when there are no recent folders to click.
private struct ChooseButton: View {
    var primary: Bool
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.plus").font(.system(size: primary ? 15 : 12, weight: .heavy))
                Text(primary ? "CHOOSE FOLDER…" : "OPEN ANOTHER FOLDER…").font(Theme.display(primary ? 16 : 12)).tracking(1.5)
                Text("⌘O").font(Theme.mono(9, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.3)))
            }
            .foregroundStyle(primary || hovering ? Theme.background : Theme.teal)
            .padding(.horizontal, primary ? 22 : 14).frame(height: primary ? 46 : 32)
            .background(Capsule().fill(primary ? AnyShapeStyle(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .leading, endPoint: .trailing))
                                               : AnyShapeStyle(hovering ? Theme.teal : Theme.background.opacity(0.75))))
            .overlay(Capsule().strokeBorder(primary ? Theme.text.opacity(0.6) : Theme.teal, lineWidth: 1.3))
            .glow(primary ? Theme.pink : (hovering ? Theme.teal : .clear), radius: 5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

private struct FolderRow: View {
    var folder: URL
    /// Highlighted: Return starts here.
    var selected: Bool
    /// The most recently used folder.
    var latest: Bool
    var action: () -> Void
    var forget: () -> Void
    var hover: () -> Void
    @State private var overForget = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: "folder.fill").font(.system(size: 15, weight: .bold))
                    .foregroundStyle(selected ? Theme.background : Theme.pink)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text(folder.lastPathComponent).font(Theme.mono(14.5, weight: .heavy))
                            .foregroundStyle(selected ? Theme.background : Theme.text).lineLimit(1)
                        if latest {
                            Text("LAST USED").font(Theme.mono(8, weight: .heavy)).tracking(1)
                                .foregroundStyle(selected ? Theme.background : Theme.yellow)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .overlay(Capsule().strokeBorder(selected ? Theme.background.opacity(0.7) : Theme.yellow.opacity(0.8), lineWidth: 1))
                        }
                    }
                    Text(folder.deletingLastPathComponent().tildePath).font(Theme.mono(10, weight: .medium))
                        .foregroundStyle(selected ? Theme.background.opacity(0.75) : Theme.dim).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 6)
                // Says what a click does, on every row; filled on the one Return will open.
                HStack(spacing: 5) {
                    Text("START").font(Theme.display(12)).tracking(1.5)
                    Text("▶").font(.system(size: 9, weight: .heavy))
                    if selected {
                        Text("⏎").font(Theme.mono(9, weight: .heavy)).padding(.horizontal, 4).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.18)))
                    }
                }
                .foregroundStyle(selected ? Theme.text : Theme.teal)
                .padding(.horizontal, 11).frame(height: 26)
                .background(Capsule().fill(selected ? Theme.background.opacity(0.85) : Color.clear))
                .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.teal.opacity(0.7), lineWidth: 1.2))
                .padding(.trailing, 30)
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background {
                if selected {
                    Slant().fill(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .leading, endPoint: .trailing))
                        .glow(Theme.pink, radius: 6)
                } else {
                    RoundedRectangle(cornerRadius: 7).fill(Theme.background.opacity(0.78))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.violet.opacity(0.45), lineWidth: 1))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { if $0 { hover() } }
        .animation(.easeOut(duration: 0.12), value: selected)
        .accessibilityLabel("Start in \(folder.lastPathComponent)")
        .accessibilityValue(selected ? "highlighted" : "")
        // A sibling of the row's button, not a child, so clicking it never opens the folder.
        .overlay(alignment: .trailing) {
            Button(action: forget) {
                Text("✕").font(Theme.mono(10, weight: .heavy))
                    .foregroundStyle(overForget ? Theme.background : Theme.text.opacity(0.75))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(overForget ? Theme.pink : Color.white.opacity(0.10)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain).focusEffectDisabled()
            .onHover { overForget = $0 }
            .help("Remove from this list. The folder itself is not touched.")
            .padding(.trailing, 10)
            .opacity(selected || overForget ? 1 : 0.45)
        }
    }
}
