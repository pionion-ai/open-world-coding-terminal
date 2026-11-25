import SwiftUI

/// What the start window is showing: the folder list, or the Loadout for a chosen folder.
final class ChooserState: ObservableObject {
    @Published var menu: LoadoutMenuModel?
}

/// The launch screen: pick a folder, then its loadout.
struct ChooserView: View {
    var recents: [URL]
    @ObservedObject var state: ChooserState
    /// Called with the folder and whether to skip the Loadout (⌥-click).
    var pick: (URL, Bool) -> Void
    var browse: () -> Void
    @ObservedObject private var gate = IntroGate.shared
    let introID: ObjectIdentifier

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
                    FolderRow(folder: folder) { pick(folder, NSEvent.modifierFlags.contains(.option)) }
                }
            }
            .frame(width: 480)

            BandButton(title: "CHOOSE FOLDER…", color: Theme.teal, action: browse)
            if !recents.isEmpty {
                Text("⌥-CLICK A FOLDER TO START WITH ITS LAST LOADOUT")
                    .font(Theme.mono(9.5, weight: .bold)).tracking(1.5).foregroundStyle(Theme.text.opacity(0.55))
            }
            Spacer(minLength: 0)
        }
    }
}

private struct FolderRow: View {
    var folder: URL
    var action: () -> Void
    @State private var hovering = false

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
    }
}
