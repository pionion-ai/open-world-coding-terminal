import SwiftUI
import SundownCore

/// What the start window is showing: the folder list, or the Loadout for a chosen folder.
final class ChooserState: ObservableObject {
    @Published var menu: LoadoutMenuModel?
    @Published var recents: [URL] = RecentFolders.all

    /// Takes one folder off the list. Nothing on disk is touched.
    func forget(_ folder: URL) {
        RecentFolders.remove(folder)
        recents = RecentFolders.all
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
        VStack(spacing: 16) {
            TitleLockup(size: 46).padding(.top, 30)
            Text("PICK YOUR SPOT").font(Theme.mono(11, weight: .bold)).tracking(5).foregroundStyle(Theme.text.opacity(0.8))

            VStack(spacing: 6) {
                if recents.isEmpty {
                    Text("No recent folders yet").font(Theme.mono(12, weight: .medium)).foregroundStyle(Theme.dim).padding(.vertical, 18)
                }
                ForEach(recents.prefix(6), id: \.path) { folder in
                    FolderRow(folder: folder, action: { pick(folder, NSEvent.modifierFlags.contains(.option)) },
                              forget: { state.forget(folder) })
                }
            }
            .frame(width: 480)

            BandButton(title: "CHOOSE FOLDER…", color: Theme.teal, action: browse)
            if !recents.isEmpty {
                Text("⌥-CLICK A FOLDER TO START WITH ITS LAST LOADOUT")
                    .font(Theme.mono(9.5, weight: .bold)).tracking(1.5).foregroundStyle(Theme.text.opacity(0.55))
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

private struct FolderRow: View {
    var folder: URL
    var action: () -> Void
    var forget: () -> Void
    @State private var hovering = false
    @State private var overForget = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text("▸").font(Theme.display(13)).foregroundStyle(Theme.pink)
                Text(folder.lastPathComponent).font(Theme.mono(13, weight: .bold)).foregroundStyle(Theme.text)
                Text(folder.deletingLastPathComponent().tildePath).font(Theme.mono(11, weight: .regular))
                    .foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Theme.background.opacity(hovering ? 0.95 : 0.7))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(hovering ? Theme.pink : Theme.violet.opacity(0.4), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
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
            .opacity(hovering || overForget ? 1 : 0.45)
        }
    }
}
