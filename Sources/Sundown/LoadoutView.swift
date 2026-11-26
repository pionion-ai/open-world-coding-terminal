import AppKit
import SwiftUI
import SundownCore

/// Drives one open Loadout menu: holds its state and turns keys and clicks into actions.
final class LoadoutMenuModel: ObservableObject {
    @Published var menu: LoadoutMenu
    let folder: URL
    private let onAction: (LoadoutMenu.Action, LoadoutMenu) -> Void

    init(mode: LoadoutMenu.Mode, loadout: Loadout, folder: URL,
         onAction: @escaping (LoadoutMenu.Action, LoadoutMenu) -> Void) {
        self.menu = LoadoutMenu(mode: mode, loadout: loadout)
        self.folder = folder
        self.onAction = onAction
    }

    func choose(_ action: LoadoutMenu.Action) { onAction(action, menu) }

    func activate() {
        if let action = menu.activate() { choose(action) }
    }

    /// Handles a key press while the menu is open. Returns true when the key was used
    /// up; while a menu is open nothing but ⌘ shortcuts passes through to the terminal.
    func handle(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) { return false }
        switch event.keyCode {
        case 126: menu.move(-1)
        case 125, 48: menu.move(1)          // down, tab
        case 123: menu.change(-1)
        case 124: menu.change(1)
        case 36, 76: activate()             // return, keypad enter
        case 49: menu.selectedRow.isParameter ? menu.change(1) : activate()   // space
        case 53: choose(menu.mode == .start ? .back : .resume)                 // escape
        default: break
        }
        return true
    }
}

/// A bar with slanted ends, used to mark the selected row.
struct Slant: Shape {
    func path(in rect: CGRect) -> Path {
        let lean = rect.height * 0.35
        return Path { p in
            p.move(to: CGPoint(x: rect.minX + lean, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - lean, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// The Loadout menu: pick model, effort, permissions and session, then start.
struct LoadoutView: View {
    @ObservedObject var model: LoadoutMenuModel
    /// True when drawn over a running terminal, which is dimmed behind the menu.
    var overTerminal = false

    private var title: String {
        switch model.menu.mode {
        case .start: return "LOADOUT"
        case .pause: return "PAUSED"
        case .ended: return "SESSION ENDED"
        }
    }

    private var keys: String {
        switch model.menu.mode {
        case .start: return "↑↓ SELECT     ←→ CHANGE     ⏎ START     ESC BACK"
        case .pause: return "↑↓ SELECT     ←→ CHANGE     ⏎ CHOOSE     ESC RESUME"
        case .ended: return "↑↓ SELECT     ←→ CHANGE     ⏎ START     ESC CLOSE MENU"
        }
    }

    var body: some View {
        let menu = model.menu
        let parameters = menu.rows.filter(\.isParameter)
        let actions = menu.rows.filter { !$0.isParameter }
        ZStack {
            if overTerminal { Theme.background.opacity(0.88) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(Theme.display(32)).tracking(4)
                        .foregroundStyle(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .top, endPoint: .bottom))
                        .glow(Theme.pink, radius: 7)
                    Spacer()
                    Text(model.folder.tildePath).font(Theme.mono(11.5, weight: .medium)).foregroundStyle(Theme.text.opacity(0.8))
                        .lineLimit(1).truncationMode(.head)
                }
                rule(Theme.pink).padding(.top, 8).padding(.bottom, 10)
                ForEach(parameters, id: \.self) { row in LoadoutRow(model: model, row: row) }
                rule(Theme.teal.opacity(0.6)).padding(.vertical, 10)
                actionBar(actions).padding(.leading, 22).padding(.top, 2)
                Text("$ " + menu.commandPreview).font(Theme.mono(10.5, weight: .medium)).foregroundStyle(Theme.teal.opacity(0.9))
                    .lineLimit(1).truncationMode(.middle).padding(.top, 14).padding(.leading, 22)
                    .help("The command that will run (plus the app's own --settings file)")
                Text(keys).font(Theme.mono(10, weight: .bold)).tracking(1).foregroundStyle(Theme.text.opacity(0.6))
                    .padding(.top, 10).padding(.leading, 22)
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 780)
            .background(overTerminal ? Color.clear : Theme.background.opacity(0.72))
            .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The way forward is one big button; the ways out are smaller ones beside it.
    private func actionBar(_ actions: [LoadoutMenu.Row]) -> some View {
        let menu = model.menu
        let hinted = actions.contains(menu.selectedRow) ? menu.selectedRow : actions.first
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                if let primary = actions.first {
                    ActionButton(model: model, row: primary, primary: true,
                                 keycap: menu.mode == .pause ? "ESC" : "⏎")
                }
                if let hinted {
                    Text(menu.hint(hinted)).font(Theme.mono(11.5, weight: .medium)).foregroundStyle(Theme.text.opacity(0.8))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                ForEach(actions.dropFirst(), id: \.self) { row in
                    ActionButton(model: model, row: row, primary: false, keycap: row == .action(.back) ? "ESC" : nil)
                }
            }
        }
    }

    private func rule(_ color: Color) -> some View {
        Rectangle().fill(color).frame(height: 1.5).glow(color, radius: 3)
    }
}

/// START, BACK and the other actions, drawn as buttons so the main path stands out.
private struct ActionButton: View {
    @ObservedObject var model: LoadoutMenuModel
    let row: LoadoutMenu.Row
    var primary: Bool
    var keycap: String?
    @State private var pulse = false

    var body: some View {
        let selected = model.menu.selectedRow == row
        let label = model.menu.label(row)
        HStack(spacing: primary ? 12 : 8) {
            Text(primary ? "▶" : (row == .action(.back) ? "◂" : "")).font(.system(size: primary ? 15 : 11, weight: .heavy))
            Text(label).font(Theme.display(primary ? 22 : 13)).tracking(primary ? 3 : 1.2).lineLimit(1)
            if let keycap {
                Text(keycap).font(Theme.mono(primary ? 11 : 9, weight: .heavy))
                    .padding(.horizontal, primary ? 7 : 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(primary ? 0.28 : 0.35)))
            }
        }
        .foregroundStyle(primary || selected ? Theme.background : Theme.teal)
        .padding(.horizontal, primary ? 26 : 14).frame(height: primary ? 50 : 34)
        .background {
            if primary {
                Slant().fill(LinearGradient(colors: [Theme.pink, Theme.orange, Theme.yellow], startPoint: .leading, endPoint: .trailing))
            } else {
                Capsule().fill(selected ? Theme.teal : Color.clear)
            }
        }
        .overlay {
            if primary {
                Slant().stroke(Theme.text.opacity(selected ? 1 : 0.55), lineWidth: selected ? 2.5 : 1.2)
            } else {
                Capsule().strokeBorder(Theme.teal.opacity(0.85), lineWidth: 1.3)
            }
        }
        .glow(primary ? Theme.pink : (selected ? Theme.teal : .clear), radius: primary ? (pulse ? 12 : 5) : 4)
        .scaleEffect(selected && primary ? 1.04 : 1)
        .contentShape(Rectangle())
        .onHover { inside in if inside { model.menu.select(row) } }
        .onTapGesture {
            model.menu.select(row)
            if case .action(let action) = row { model.choose(action) }
        }
        .onAppear { if primary { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true } } }
        .animation(.easeOut(duration: 0.12), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.capitalized)
        .accessibilityHint(model.menu.hint(row))
        .accessibilityAddTraits(.isButton)
    }
}

private struct LoadoutRow: View {
    @ObservedObject var model: LoadoutMenuModel
    let row: LoadoutMenu.Row

    var body: some View {
        let menu = model.menu
        let selected = menu.selectedRow == row
        let ink = selected ? Theme.background : Theme.text
        HStack(spacing: 0) {
            Text(menu.label(row)).font(Theme.display(17)).tracking(1.5).foregroundStyle(ink)
                .frame(width: row.isParameter ? 180 : nil, alignment: .leading).fixedSize(horizontal: !row.isParameter, vertical: false)
            if let value = menu.value(row) {
                HStack(spacing: 8) {
                    arrow("◂", ink: ink, delta: -1)
                    Text(value).font(Theme.mono(14, weight: .heavy)).foregroundStyle(selected ? Theme.background : Theme.teal)
                        .frame(minWidth: 130).lineLimit(1)
                        .contentTransition(.opacity).animation(.easeOut(duration: 0.15), value: value)
                    arrow("▸", ink: ink, delta: 1)
                }
                .frame(width: 220, alignment: .leading)
            }
            Text(menu.hint(row)).font(Theme.mono(11, weight: .medium))
                .foregroundStyle(selected ? Theme.background.opacity(0.85) : Theme.dim)
                .lineLimit(1).padding(.leading, row.isParameter ? 8 : 18)
            Spacer(minLength: 0)
        }
        .padding(.leading, 22).padding(.trailing, 16).frame(height: 34)
        .opacity(menu.applies(row) || selected ? 1 : 0.35)
        .background {
            if selected {
                Slant().fill(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .leading, endPoint: .trailing))
                    .glow(Theme.pink, radius: 5)
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in if inside { model.menu.select(row) } }
        .onTapGesture {
            model.menu.select(row)
            if case .action(let action) = row { model.choose(action) } else { model.menu.change(1) }
        }
        .animation(.easeOut(duration: 0.12), value: selected)
    }

    private func arrow(_ glyph: String, ink: Color, delta: Int) -> some View {
        Text(glyph).font(Theme.mono(15, weight: .heavy)).foregroundStyle(ink.opacity(0.9))
            .frame(width: 22, height: 30).contentShape(Rectangle())
            .onTapGesture {
                model.menu.select(row)
                model.menu.change(delta)
            }
    }
}
