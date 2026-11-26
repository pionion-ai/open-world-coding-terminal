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
                    Text(title).font(Theme.poster(46)).foregroundStyle(Theme.text)
                        .shadow(color: Theme.pink, radius: 0, x: 4, y: 4)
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
                Text(keys.lowercased()).font(Theme.prose(11.5, bold: true)).foregroundStyle(Theme.text.opacity(0.65))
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
                    Text(menu.hint(hinted)).font(Theme.prose(13.5, italic: true)).foregroundStyle(Theme.text.opacity(0.9))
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
        Rectangle().fill(color).frame(height: 2.5)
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
        HStack(spacing: primary ? 12 : 7) {
            if primary { Image(systemName: "play.fill").font(.system(size: 16, weight: .heavy)) }
            Text(primary ? label : label.prefix(1) + label.dropFirst().lowercased())
                .font(primary ? Theme.poster(30) : Theme.prose(12.5, bold: true)).lineLimit(1)
            if let keycap {
                Text(keycap.lowercased() == "esc" ? "esc" : keycap).font(Theme.mono(primary ? 12 : 9.5, weight: .heavy)).foregroundStyle(Theme.text)
                    .padding(.horizontal, primary ? 7 : 5).padding(.vertical, 2).background(Theme.ink)
            }
        }
        .foregroundStyle(primary || selected ? Theme.ink : Theme.text)
        .padding(.horizontal, primary ? 30 : 15).frame(height: primary ? 54 : 30)
        .background {
            // The way forward is a pink cut plate that presses in when chosen; ways out are quiet plates.
            let lean: CGFloat = primary ? 13 : 7
            let depth: CGFloat = primary ? (selected ? 2 : 6) : 3
            ZStack {
                Slip(lean: lean).fill(primary ? Theme.yellow : (selected ? Theme.pink : Color.clear)).offset(x: depth, y: depth)
                Slip(lean: lean).fill(primary ? Theme.pink : (selected ? Theme.text : Color(nsColor: NSColor(hex: 0x24134A))))
                Slip(lean: lean).stroke(primary || selected ? Theme.ink : Theme.teal.opacity(0.8), lineWidth: primary ? 3 : 1.5)
            }
        }
        .offset(x: primary && selected ? 4 : 0, y: primary && selected ? 4 : 0)
        .rotationEffect(.degrees(primary ? (pulse ? -1.2 : 0.4) : 0))
        .padding(.trailing, 6).padding(.bottom, primary ? 6 : 3)
        .contentShape(Rectangle())
        .onHover { inside in if inside { model.menu.select(row) } }
        .onTapGesture {
            model.menu.select(row)
            if case .action(let action) = row { model.choose(action) }
        }
        .onAppear { if primary { withAnimation(.easeInOut(duration: 1.1).repeatForever()) { pulse = true } } }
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
            Text(menu.label(row)).font(Theme.poster(21)).foregroundStyle(ink)
                .frame(width: row.isParameter ? 180 : nil, alignment: .leading).fixedSize(horizontal: !row.isParameter, vertical: false)
            if let value = menu.value(row) {
                HStack(spacing: 8) {
                    arrow("◂", ink: ink, delta: -1)
                    Text(value).font(Theme.poster(19)).foregroundStyle(selected ? Theme.ink : Theme.teal)
                        .frame(minWidth: 130).lineLimit(1)
                        .contentTransition(.opacity).animation(.easeOut(duration: 0.15), value: value)
                    arrow("▸", ink: ink, delta: 1)
                }
                .frame(width: 220, alignment: .leading)
            }
            Text(menu.hint(row)).font(Theme.prose(13, italic: true))
                .foregroundStyle(selected ? Theme.ink.opacity(0.85) : Theme.text.opacity(0.6))
                .lineLimit(1).padding(.leading, row.isParameter ? 8 : 18)
            Spacer(minLength: 0)
        }
        .padding(.leading, 22).padding(.trailing, 16).frame(height: 38)
        .opacity(menu.applies(row) || selected ? 1 : 0.35)
        .background {
            if selected {
                // The chosen row turns to paper, like the chosen card in the Stash.
                ZStack {
                    Slip(lean: 12).fill(Theme.pink).offset(x: 5, y: 5)
                    Slip(lean: 12).fill(Theme.text)
                    Slip(lean: 12).stroke(Theme.ink, lineWidth: 2.5)
                }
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
        Text(glyph).font(.system(size: 15, weight: .heavy)).foregroundStyle(ink.opacity(0.9))
            .frame(width: 22, height: 30).contentShape(Rectangle())
            .onTapGesture {
                model.menu.select(row)
                model.menu.change(delta)
            }
    }
}
