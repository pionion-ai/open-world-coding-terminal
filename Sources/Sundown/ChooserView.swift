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
            Text(recents.isEmpty ? "Choose a folder to start" : "Click a folder to start")
                .font(Theme.script(27)).foregroundStyle(Theme.yellow).shadow(color: Theme.ink, radius: 0, x: 2, y: 2)

            VStack(spacing: 10) {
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
                    Text("or").font(Theme.script(20)).foregroundStyle(Theme.text.opacity(0.85))
                    ChooseButton(primary: false, action: browse)
                }
                Text("⏎ starts in the highlighted folder     ↑↓ pick another     ⌥-click skips the loadout")
                    .font(Theme.prose(11, bold: true)).foregroundStyle(Theme.text.opacity(0.75))
                    .shadow(color: Theme.ink, radius: 0, x: 1, y: 1)
            }
            Spacer(minLength: 0)
            if !Prefs.stashPlain, let weapon = Arsenal.weaponOfTheDay(in: Arsenal.catalogue, progress: arsenal.progress, day: day) {
                WeaponOfTheDay(weapon: weapon, asked: arsenal.progress.tipNext == weapon.id,
                               remind: { arsenal.update { $0.tipNext = weapon.id } })
                    .frame(width: 640).padding(.bottom, arsenal.progress.insightsDue(now: Date()) ? 0 : 14)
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

    var body: some View {
        PlateButton(title: primary ? "Choose folder…" : "Open another folder…", keys: "⌘O",
                    fill: primary ? Theme.pink : Theme.teal, shadow: Theme.ink, big: primary, action: action)
            .frame(maxWidth: primary ? 300 : nil)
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
            HStack(spacing: 12) {
                Image(systemName: "folder.fill").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(selected ? Theme.pink : Theme.yellow)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(folder.lastPathComponent).font(Theme.poster(21))
                            .foregroundStyle(selected ? Theme.ink : Theme.text).lineLimit(1)
                        if latest {
                            Text("last used").font(Theme.script(16)).foregroundStyle(selected ? Theme.pink : Theme.yellow)
                        }
                    }
                    Text(folder.deletingLastPathComponent().tildePath).font(Theme.mono(10, weight: .medium))
                        .foregroundStyle(selected ? Theme.ink.opacity(0.65) : Theme.text.opacity(0.55)).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 6)
                // Says what a click does, on every row; solid on the one Return will open.
                HStack(spacing: 6) {
                    Text("Start").font(Theme.prose(12.5, bold: true))
                    Image(systemName: "play.fill").font(.system(size: 8, weight: .heavy))
                    if selected { Text("⏎").font(Theme.mono(10, weight: .heavy)) }
                }
                .foregroundStyle(selected ? Theme.text : Theme.teal)
                .padding(.horizontal, 13).frame(height: 26)
                .background {
                    ZStack {
                        Slip(lean: 6).fill(selected ? Theme.ink : Color.clear)
                        Slip(lean: 6).stroke(selected ? Theme.ink : Theme.teal.opacity(0.8), lineWidth: 1.5)
                    }
                }
                .padding(.trailing, 30)
            }
            .padding(.leading, 22).padding(.trailing, 14).frame(height: 50)
            .background {
                ZStack {
                    if selected { Slip(lean: 12).fill(Theme.pink).offset(x: 5, y: 5) }
                    Slip(lean: 12).fill(selected ? Theme.text : Theme.ink.opacity(0.88))
                    Slip(lean: 12).stroke(selected ? Theme.ink : Theme.violet.opacity(0.7), lineWidth: selected ? 2.5 : 1.5)
                }
            }
            .offset(x: selected ? -2 : 0, y: selected ? -2 : 0)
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
                    .foregroundStyle(overForget ? Theme.text : (selected ? Theme.ink.opacity(0.8) : Theme.text.opacity(0.75)))
                    .frame(width: 20, height: 20)
                    .background(Rectangle().fill(overForget ? Theme.pink : Color.clear))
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
