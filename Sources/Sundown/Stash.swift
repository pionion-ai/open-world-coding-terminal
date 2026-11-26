import AppKit
import SwiftUI
import SundownCore

extension Prefs {
    static var tipsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "tipsEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "tipsEnabled") }
    }

    /// Plain style: the Stash as a command browser, with no hidden cards, stars, rank or acquired line.
    static var stashPlain: Bool {
        get { UserDefaults.standard.bool(forKey: "stashPlain") }
        set { UserDefaults.standard.set(newValue, forKey: "stashPlain") }
    }

    /// The bottom strip as the slim row of small round buttons, instead of the big labelled ones.
    static var compactBand: Bool {
        get { UserDefaults.standard.bool(forKey: "compactBand") }
        set { UserDefaults.standard.set(newValue, forKey: "compactBand") }
    }

    /// Tips and acquired lines stay quiet until this moment ("Quiet for an Hour").
    static var quietUntil: Date {
        get { Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "quietUntil")) }
        set { UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: "quietUntil") }
    }
}

/// Speaks a short line through VoiceOver, when it is running.
enum Announce {
    static func say(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// Stash progress, shared by every window and kept in the app's support folder.
final class ArsenalStore: ObservableObject {
    static let shared = ArsenalStore(file: defaultFile)

    @Published private(set) var progress: ArsenalProgress
    private let file: URL?

    private static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sundown/stash.json")
    }

    /// `file` nil keeps everything in memory (snapshots and previews).
    init(file: URL?, progress: ArsenalProgress = ArsenalProgress()) {
        self.file = file
        self.progress = progress
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let saved = try? decoder.decode(ArsenalProgress.self, from: data) {
            self.progress = saved
        } else {
            // Keep the unreadable file for inspection and start empty.
            let aside = file.deletingLastPathComponent().appendingPathComponent("stash.unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            NSLog("Sundown: stash progress could not be read; set aside as \(aside.lastPathComponent)")
        }
    }

    func update(_ change: (inout ArsenalProgress) -> Void) {
        var copy = progress
        change(&copy)
        guard copy != progress else { return }
        progress = copy
        save()
    }

    func reset() {
        progress = ArsenalProgress()
        save()
    }

    private func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(progress).write(to: file, options: .atomic)
        } catch {
            NSLog("Sundown: could not save stash progress: \(error)")
        }
    }
}

/// A tip-off on screen.
struct ActiveTip: Equatable {
    var rule: TipRule?
    var weaponID: String
    var text: String
    var short: String
    var action: TipRule.Action
}

extension Weapon.Class {
    var color: Color {
        switch self {
        case .getaway: return Theme.pink
        case .crew: return Theme.violet
        case .recon: return Theme.teal
        case .heavy: return Theme.orange
        case .hustle: return Theme.yellow
        case .keys: return Theme.text
        case .yours: return Theme.pink
        case .tricks: return Theme.dim
        }
    }

    var art: NSImage? { Art.image("stash-\(rawValue)") }
}

/// Drives the open Stash.
final class StashModel: ObservableObject {
    enum Pane { case classes, grid }
    private static var lastClass = Weapon.Class.getaway
    private static var lastID: String?

    let weapons: [Weapon]
    let store: ArsenalStore
    /// Claude is mid-turn, so idle-only weapons will queue.
    let busy: Bool
    /// Why nothing can be fired here (plain shell, ended session), if so.
    let readOnly: String?
    /// Renders without scrolling, for still images.
    var flat = false

    @Published var weaponClass: Weapon.Class
    @Published var index = 0
    @Published var pane = Pane.grid
    @Published var query = ""
    @Published var confirming: Weapon?
    @Published var confirmFire = false
    @Published var message: String?
    var columns = 3

    private let onFire: (Weapon, Bool) -> Void
    private let onClose: () -> Void

    init(weapons: [Weapon], store: ArsenalStore, busy: Bool, readOnly: String?, showing: String? = nil, confirm: Bool = false,
         onFire: @escaping (Weapon, Bool) -> Void, onClose: @escaping () -> Void) {
        self.weapons = weapons
        self.store = store
        self.busy = busy
        self.readOnly = readOnly
        self.onFire = onFire
        self.onClose = onClose
        let target = showing ?? Self.lastID
        let found = weapons.first { $0.id == target }
        weaponClass = found?.weaponClass ?? Self.lastClass
        if !weapons.contains(where: { $0.weaponClass == weaponClass }) { weaponClass = .getaway }
        index = found.flatMap { weapon in visible.firstIndex { $0.id == weapon.id } } ?? 0
        if confirm, let found, found.confirm, readOnly == nil { confirming = found }
    }

    var plain: Bool { Prefs.stashPlain }
    var progress: ArsenalProgress { store.progress }
    var classes: [Weapon.Class] { Weapon.Class.allCases.filter { c in weapons.contains { $0.weaponClass == c } } }
    var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var visible: [Weapon] {
        searching ? Arsenal.search(query, in: weapons, uses: progress.uses) : weapons.filter { $0.weaponClass == weaponClass }
    }

    var suggestions: [Weapon] { searching && visible.isEmpty ? Arsenal.nearest(query, in: weapons) : [] }
    var selected: Weapon? { visible.indices.contains(index) ? visible[index] : nil }

    func faceDown(_ weapon: Weapon) -> Bool {
        !plain && weapon.hidden && !progress.revealed.contains(weapon.id) && !progress.isFound(weapon)
    }

    func pinNumber(_ weapon: Weapon) -> Int? { progress.pins.firstIndex(of: weapon.id).map { $0 + 1 } }

    // MARK: Actions

    func choose(_ weaponClass: Weapon.Class) {
        query = ""
        self.weaponClass = weaponClass
        index = 0
        message = nil
        remember()
    }

    func select(_ weapon: Weapon) {
        if let at = visible.firstIndex(where: { $0.id == weapon.id }) { index = at }
        pane = .grid
        message = nil
        remember()
    }

    func show(_ weapon: Weapon) {
        query = ""
        weaponClass = weapon.weaponClass
        select(weapon)
    }

    private func remember() {
        Self.lastClass = weaponClass
        Self.lastID = selected?.id
    }

    func close() { onClose() }

    /// ⏎ or a click on the selected card.
    func activate() {
        guard let weapon = selected else { return }
        message = nil
        if faceDown(weapon) {
            store.update { $0.revealed.insert(weapon.id) }
            Announce.say("\(weapon.name). \(weapon.summary)")
            return
        }
        if let readOnly {
            message = readOnly
            return
        }
        onFire(weapon, false)
    }

    func askConfirm(_ weapon: Weapon) {
        show(weapon)
        confirmFire = false
        confirming = weapon
        Announce.say("Confirm \(weapon.name). Keep it is selected.")
    }

    func settleConfirm() {
        guard let weapon = confirming else { return }
        confirming = nil
        if confirmFire { onFire(weapon, true) }
        confirmFire = false
    }

    func togglePin() {
        guard let weapon = selected, weapon.fire != .note, weapon.available, !faceDown(weapon) else { return }
        var result = ArsenalProgress.PinResult.full
        store.update { result = $0.togglePin(weapon.id) }
        switch result {
        case .pinned: message = "Pinned: ⌘\(progress.pins.count) fires it"
        case .unpinned: message = "Unpinned"
        case .full: message = "Eight pinned — unpin one first"
        }
        Announce.say(message ?? "")
    }

    func copyCommand() {
        guard let weapon = selected, !faceDown(weapon) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(weapon.label, forType: .string)
        message = "Copied \(weapon.label)"
    }

    func openDocs() {
        guard let weapon = selected, weapon.weaponClass != .yours else { return }
        let page: String
        if case .type = weapon.fire { page = "commands" } else { page = "interactive-mode" }
        if let url = URL(string: "https://code.claude.com/docs/en/\(page)") { NSWorkspace.shared.open(url) }
    }

    func toggleMarked() {
        guard let weapon = selected, weapon.weaponClass.counts, weapon.available else { return }
        store.update { $0.toggleMarked(weapon.id, in: weapons) }
        message = progress.marked.contains(weapon.id) ? "Marked as one you already use" : "Unmarked"
    }

    func toggleMuted() {
        guard let weapon = selected else { return }
        store.update { p in
            if p.muted.contains(weapon.id) { p.muted.remove(weapon.id) } else { p.muted.insert(weapon.id) }
        }
        message = progress.muted.contains(weapon.id) ? "No more tips about \(weapon.name)" : "Tips about \(weapon.name) are back on"
    }

    /// Reading a card counts as finding it, for the weapons nobody should fire just to collect.
    func markRead(_ weapon: Weapon) {
        guard weapon.confirm || weapon.cost != nil, !faceDown(weapon), weapon.available else { return }
        store.update { $0.markRead(weapon.id, in: weapons) }
    }

    // MARK: Keys

    /// Keys go to the Stash while it is open. Returns false for the ⌘ shortcuts it does not use.
    func handle(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "d": togglePin()
            case "c": copyCommand()
            case "o": openDocs()
            case "u": toggleMarked()
            case "e": toggleMuted()
            default: return false
            }
            return true
        }
        if confirming != nil {
            switch event.keyCode {
            case 123, 124, 125, 126, 48: confirmFire.toggle()
            case 36, 76: settleConfirm()
            case 53: confirming = nil; confirmFire = false
            default: break
            }
            return true
        }
        switch event.keyCode {
        case 53:
            if searching || !query.isEmpty { query = ""; index = 0 } else { close() }
        case 36, 76:
            if pane == .classes { pane = .grid } else { activate() }
        case 48:
            if !searching { pane = pane == .grid ? .classes : .grid }
        case 51:
            if !query.isEmpty { query.removeLast(); index = 0; announceResults() }
        case 123: move(dx: -1, dy: 0)
        case 124: move(dx: 1, dy: 0)
        case 125: move(dx: 0, dy: 1)
        case 126: move(dx: 0, dy: -1)
        default:
            let typed = (event.characters ?? "").unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }
            guard !typed.isEmpty, !event.modifierFlags.contains(.control) else { return true }
            if query.isEmpty && typed.allSatisfy({ $0 == " " }) { return true }
            query.unicodeScalars.append(contentsOf: typed)
            index = 0
            pane = .grid
            message = nil
            announceResults()
        }
        remember()
        return true
    }

    private func announceResults() {
        guard searching else { return }
        Announce.say(visible.isEmpty ? "No weapon by that name" : "\(visible.count) result\(visible.count == 1 ? "" : "s"). \(selected?.name ?? "")")
    }

    private func move(dx: Int, dy: Int) {
        message = nil
        if pane == .classes && !searching {
            if dy != 0, let at = classes.firstIndex(of: weaponClass) {
                weaponClass = classes[min(classes.count - 1, max(0, at + dy))]
                index = 0
            } else if dx > 0 {
                pane = .grid
            }
            return
        }
        let count = visible.count
        guard count > 0 else { return }
        if dx < 0 {
            if index % columns == 0 { if !searching { pane = .classes } } else { index -= 1 }
        } else if dx > 0 {
            if index + 1 < count { index += 1 }
        } else if dy < 0 {
            if index - columns >= 0 { index -= columns }
        } else if dy > 0 {
            index = min(count - 1, index + columns)
        }
    }
}

/// A weapon's emblem: its symbol in the class colour on a slanted plate.
struct Emblem: View {
    var symbol: String
    var color: Color
    var size: CGFloat
    var faceDown = false

    private var name: String {
        if faceDown { return "questionmark" }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "bolt.fill" : symbol
    }

    var body: some View {
        ZStack {
            Slant().fill(faceDown ? Color.black.opacity(0.45) : color.opacity(0.2))
            Slant().stroke(faceDown ? Theme.dim.opacity(0.5) : color.opacity(0.85), lineWidth: 1.2)
            Image(systemName: name).font(.system(size: size * 0.46, weight: .heavy))
                .foregroundStyle(faceDown ? Theme.dim : color)
                .glow(faceDown ? .clear : color, radius: 3)
        }
        .frame(width: size * 1.25, height: size)
        .accessibilityHidden(true)
    }
}

/// The Stash: every command as a weapon card, with search, a detail panel and confirmation.
struct StashView: View {
    @ObservedObject var model: StashModel
    @ObservedObject var store: ArsenalStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverClass: Weapon.Class?
    @State private var hoverCard: String?

    init(model: StashModel) {
        self.model = model
        self.store = model.store
    }

    private static let plate = Color(nsColor: NSColor(hex: 0x1A0D38))

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 900
            let narrow = geo.size.width < 640
            ZStack {
                Theme.background.opacity(0.94).contentShape(Rectangle()).onTapGesture { model.close() }
                VStack(alignment: .leading, spacing: narrow ? 6 : 10) {
                    header(narrow: narrow)
                    searchField
                    if !narrow, !model.searching, let tip = store.progress.recentTips.first {
                        Text("LAST TIP-OFF  ").font(Theme.mono(9, weight: .heavy)).tracking(1.5).foregroundStyle(Theme.yellow)
                            + Text(tip.text).font(Theme.mono(10, weight: .medium)).foregroundStyle(Theme.text.opacity(0.75))
                    }
                    if wide {
                        HStack(alignment: .top, spacing: 14) {
                            classList.frame(width: 178)
                            cards(width: geo.size.width - 178 - 290 - 28 - 56, narrow: false)
                            panel.frame(width: 290)
                        }
                    } else {
                        classTabs
                        cards(width: geo.size.width - (narrow ? 24 : 40), narrow: narrow)
                        if let weapon = model.selected { strip(weapon) }
                    }
                    Spacer(minLength: 0)
                    footer(wide: wide)
                }
                .padding(.horizontal, narrow ? 12 : 28).padding(.vertical, narrow ? 10 : 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.25), value: model.index)
        .animation(.easeOut(duration: 0.15), value: model.weaponClass)
        .animation(.easeOut(duration: 0.15), value: model.confirming)
    }

    // MARK: Header and search

    private func header(narrow: Bool) -> some View {
        let count = store.progress.count(in: model.weapons)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("THE STASH").font(Theme.display(narrow ? 18 : 26)).tracking(3)
                .foregroundStyle(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .top, endPoint: .bottom))
                .glow(Theme.pink, radius: 5)
            if model.busy && model.readOnly == nil {
                Text("CLAUDE IS BUSY — IDLE-ONLY WEAPONS WILL QUEUE").font(Theme.mono(9.5, weight: .bold)).tracking(1.5)
                    .foregroundStyle(Theme.orange).lineLimit(1)
            }
            if let reason = model.readOnly {
                Text(reason.uppercased()).font(Theme.mono(9.5, weight: .bold)).tracking(1.5).foregroundStyle(Theme.orange).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !model.plain {
                Text("\(count.found) / \(count.total) FOUND").font(Theme.mono(narrow ? 10 : 12, weight: .heavy)).tracking(1.5)
                    .foregroundStyle(Theme.teal).contentTransition(.numericText())
                if !narrow {
                    Text("RANK: \(Arsenal.ranks[store.progress.rank(in: model.weapons)])").font(Theme.mono(11, weight: .heavy)).tracking(1.5)
                        .foregroundStyle(Theme.yellow)
                    let level = Arsenal.level(xp: store.progress.xp(in: model.weapons))
                    Text("LVL \(level.level)").font(Theme.display(13)).foregroundStyle(Theme.pink)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.14))
                        Capsule().fill(Theme.teal).frame(width: max(4, 90 * level.fraction))
                    }
                    .frame(width: 90, height: 7)
                    Text("\(level.into)/\(level.needed) XP").font(Theme.mono(9.5, weight: .heavy)).foregroundStyle(Theme.text.opacity(0.7))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var searchField: some View {
        let results = model.visible.count
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.teal)
            if model.query.isEmpty {
                Text("Type to search: try \"undo\", \"side question\", \"cost\"").font(Theme.mono(12, weight: .medium)).foregroundStyle(Theme.dim)
            } else {
                Text(model.query).font(Theme.mono(13, weight: .bold)).foregroundStyle(Theme.text)
                Rectangle().fill(Theme.pink).frame(width: 2, height: 15)
            }
            Spacer(minLength: 0)
            if model.searching {
                Text("\(results) RESULT\(results == 1 ? "" : "S")").font(Theme.mono(9.5, weight: .heavy)).tracking(1.5).foregroundStyle(Theme.teal)
            }
        }
        .padding(.horizontal, 12).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 7).fill(Self.plate.opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(model.searching ? Theme.pink : Theme.violet.opacity(0.5), lineWidth: 1.2))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Search weapons")
        .accessibilityValue(model.query.isEmpty ? "Empty. Type to search." : "\(model.query), \(results) results")
        .accessibilityAddTraits(.isSearchField)
    }

    // MARK: Classes

    private func classProgress(_ weaponClass: Weapon.Class) -> String {
        let count = store.progress.count(in: model.weapons, of: weaponClass)
        return weaponClass.counts && !model.plain ? "\(count.found)/\(count.total)" : "\(count.total)"
    }

    private var classList: some View {
        VStack(spacing: 4) {
            ForEach(model.classes, id: \.self) { weaponClass in
                let current = weaponClass == model.weaponClass && !model.searching
                let hovered = hoverClass == weaponClass && !current
                Button { model.choose(weaponClass) } label: {
                    HStack(spacing: 8) {
                        Text(current || hovered ? "▸" : " ").font(Theme.display(12)).foregroundStyle(current ? Theme.background : Theme.pink)
                        Text(weaponClass.title).font(Theme.display(13)).tracking(1.2)
                            .foregroundStyle(current ? Theme.background : hovered ? Theme.yellow : Theme.text)
                        Spacer(minLength: 0)
                        Text(classProgress(weaponClass)).font(Theme.mono(10, weight: .heavy))
                            .foregroundStyle(current ? Theme.background.opacity(0.8) : weaponClass.color)
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Slant().fill(current ? AnyShapeStyle(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .leading, endPoint: .trailing))
                                             : hovered ? AnyShapeStyle(LinearGradient(colors: [Theme.pink.opacity(0.45), Theme.orange.opacity(0.25)], startPoint: .leading, endPoint: .trailing))
                                             : AnyShapeStyle(Self.plate.opacity(0.9))))
                    .overlay(Slant().stroke(current && model.pane == .classes ? Theme.text : hovered ? Theme.pink : Color.clear, lineWidth: 1.5))
                    .glow(hovered ? Theme.pink : .clear, radius: 4)
                    .offset(x: hovered ? 4 : 0)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusEffectDisabled()
                .onHover { hoverClass = $0 ? weaponClass : (hoverClass == weaponClass ? nil : hoverClass) }
                .animation(.easeOut(duration: 0.12), value: hovered)
                .accessibilityLabel("\(weaponClass.title), \(weaponClass.blurb)")
                .accessibilityValue(classProgress(weaponClass) + (current ? ", selected" : ""))
            }
        }
    }

    private var classTabs: some View {
        HStack(spacing: 4) {
            ForEach(model.classes, id: \.self) { weaponClass in
                let current = weaponClass == model.weaponClass && !model.searching
                Button { model.choose(weaponClass) } label: {
                    Text(weaponClass.title).font(Theme.display(10.5)).tracking(0.8).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(current ? Theme.background : Theme.text)
                        .padding(.horizontal, 7).frame(maxWidth: .infinity).frame(height: 24)
                        .background(Capsule().fill(current ? weaponClass.color : hoverClass == weaponClass ? weaponClass.color.opacity(0.35) : Self.plate.opacity(0.9)))
                        .overlay(Capsule().strokeBorder(weaponClass.color.opacity(0.7), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).focusEffectDisabled()
                .onHover { hoverClass = $0 ? weaponClass : (hoverClass == weaponClass ? nil : hoverClass) }
                .accessibilityLabel(weaponClass.title).accessibilityValue(classProgress(weaponClass))
            }
        }
    }

    // MARK: Cards

    private func classBanner(_ weaponClass: Weapon.Class) -> some View {
        ZStack(alignment: .leading) {
            if let art = weaponClass.art {
                Image(nsImage: art).resizable().interpolation(.high).scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity).frame(height: 104).clipped()
                LinearGradient(colors: [Theme.background.opacity(0.85), Theme.background.opacity(0)], startPoint: .leading, endPoint: .center)
            } else {
                LinearGradient(colors: [weaponClass.color.opacity(0.35), Theme.background], startPoint: .leading, endPoint: .trailing)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(weaponClass.title).font(Theme.display(24)).tracking(2).foregroundStyle(Theme.text)
                    .shadow(color: Theme.background, radius: 0, x: 2, y: 2)
                Text(weaponClass.blurb.uppercased()).font(Theme.mono(9.5, weight: .heavy)).tracking(2).foregroundStyle(weaponClass.color)
            }
            .padding(.leading, 16)
        }
        .frame(height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(weaponClass.color.opacity(0.6), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private func cards(width: CGFloat, narrow: Bool) -> some View {
        let columns = narrow ? 1 : max(1, Int(max(0, width) / 196))
        let weapons = model.visible
        let rows = stride(from: 0, to: weapons.count, by: columns).map { Array(weapons[$0..<min($0 + columns, weapons.count)]) }
        let content = VStack(alignment: .leading, spacing: 8) {
            if !narrow && !model.searching { classBanner(model.weaponClass) }
            if weapons.isEmpty {
                noResults
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: 8) {
                    ForEach(Array(row.enumerated()), id: \.element.id) { column, weapon in
                        card(weapon, selected: rowIndex * columns + column == model.index && model.pane == .grid, narrow: narrow)
                            .id(weapon.id)
                    }
                    if row.count < columns {
                        ForEach(0..<(columns - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).frame(height: 1) }
                    }
                }
            }
        }
        let _ = (model.columns = columns)
        return Group {
            if model.flat {
                content
            } else {
                ScrollViewReader { proxy in
                    ScrollView { content.padding(.vertical, 2) }
                        .onChange(of: model.index) { _, _ in if let id = model.selected?.id { proxy.scrollTo(id) } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var noResults: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NO WEAPON BY THAT NAME").font(Theme.display(15)).tracking(1.5).foregroundStyle(Theme.orange)
            if !model.suggestions.isEmpty {
                Text("CLOSEST").font(Theme.mono(9, weight: .heavy)).tracking(2).foregroundStyle(Theme.teal)
                ForEach(model.suggestions) { weapon in
                    Button { model.show(weapon) } label: {
                        HStack(spacing: 8) {
                            Emblem(symbol: weapon.symbol, color: weapon.weaponClass.color, size: 22)
                            Text(weapon.name).font(Theme.display(12)).foregroundStyle(Theme.text)
                            Text(weapon.summary).font(Theme.mono(10, weight: .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain).focusEffectDisabled()
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func stateText(_ weapon: Weapon) -> String {
        if !weapon.available { return "Not in your Claude Code version" }
        if model.faceDown(weapon) { return "Hidden. Press Return to turn it over" }
        if weapon.fire == .note { return "A habit, not a command" }
        var parts: [String] = []
        if model.plain {
            parts.append("Used \(store.progress.useCount(weapon.id)) times")
        } else if store.progress.isFound(weapon) {
            parts.append("Found, \(store.progress.stars(weapon.id)) of 3 stars")
        } else {
            parts.append("Untried")
        }
        if weapon.confirm { parts.append("asks before firing") }
        if let cost = weapon.cost { parts.append(cost) }
        if let pin = model.pinNumber(weapon) { parts.append("pinned, Command \(pin)") }
        return parts.joined(separator: ", ")
    }

    private func card(_ weapon: Weapon, selected: Bool, narrow: Bool) -> some View {
        let color = weapon.weaponClass.color
        let down = model.faceDown(weapon)
        let found = store.progress.isFound(weapon)
        let dimmed = !weapon.available || (!model.plain && !found && !down && weapon.weaponClass.counts)
        return Button {
            if selected { model.activate() } else { model.select(weapon) }
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Emblem(symbol: weapon.symbol, color: color, size: narrow ? 26 : 34, faceDown: down)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(down ? "? ? ?" : weapon.name).font(Theme.display(narrow ? 11.5 : 12.5)).tracking(0.6)
                            .foregroundStyle(selected ? Theme.yellow : Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                        if weapon.confirm && !down { Text("⚠").font(.system(size: 9)).foregroundStyle(Theme.orange) }
                        if weapon.cost != nil && !down { Text("$").font(Theme.mono(9, weight: .heavy)).foregroundStyle(Theme.yellow) }
                        Spacer(minLength: 0)
                        if let pin = model.pinNumber(weapon) {
                            Text("⌘\(pin)").font(Theme.mono(8.5, weight: .heavy)).foregroundStyle(Theme.background)
                                .padding(.horizontal, 4).padding(.vertical, 1).background(Capsule().fill(Theme.teal))
                        }
                    }
                    Text(down ? weapon.useWhen : weapon.label).font(Theme.mono(down ? 9.5 : 10.5, weight: down ? .medium : .bold))
                        .foregroundStyle(down ? Theme.text.opacity(0.7) : color).lineLimit(down ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)
                    if !narrow && !down {
                        Text(weapon.summary).font(Theme.mono(9.5, weight: .regular)).foregroundStyle(Theme.text.opacity(0.7))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    if !narrow { badge(weapon, down: down, found: found) }
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: narrow ? 46 : 96, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Self.plate.opacity(down ? 0.75 : 0.95)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? Theme.pink : hoverCard == weapon.id ? Theme.pink.opacity(0.8) : color.opacity(down ? 0.25 : 0.45),
                              lineWidth: selected ? 2 : hoverCard == weapon.id ? 1.5 : 1))
            .glow(selected ? Theme.pink : hoverCard == weapon.id ? Theme.pink.opacity(0.6) : .clear, radius: selected ? 5 : 3)
            .opacity(dimmed && !selected && hoverCard != weapon.id ? 0.62 : 1)
            .scaleEffect(selected && !reduceMotion ? 1.025 : 1)
            .offset(y: selected && !reduceMotion ? -2 : 0)
            .rotation3DEffect(.degrees(down || reduceMotion ? 0 : 360), axis: (x: 0, y: 1, z: 0))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: down)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { hoverCard = $0 ? weapon.id : (hoverCard == weapon.id ? nil : hoverCard) }
        .contextMenu {
            if !down {
                if model.readOnly == nil && weapon.fire != .note { Button(weapon.confirm ? "Review and Fire…" : "Fire") { model.select(weapon); model.activate() } }
                if weapon.fire != .note {
                    Button(model.pinNumber(weapon) == nil ? "Pin to Wheel and ⌘ Keys" : "Unpin") { model.select(weapon); model.togglePin() }
                }
                Button("Copy Command") { model.select(weapon); model.copyCommand() }
                if weapon.weaponClass != .yours { Button("Open Docs") { model.select(weapon); model.openDocs() } }
                if weapon.weaponClass.counts { Button(store.progress.marked.contains(weapon.id) ? "Unmark “I Already Use This”" : "I Already Use This") { model.select(weapon); model.toggleMarked() } }
                Button(store.progress.muted.contains(weapon.id) ? "Tip Me About This Again" : "Don’t Tip Me About This") { model.select(weapon); model.toggleMuted() }
            } else {
                Button("Turn Over") { model.select(weapon); model.activate() }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(down ? "Hidden weapon. Use when: \(weapon.useWhen)" : "\(weapon.name), \(weapon.label). \(weapon.summary)")
        .accessibilityValue(stateText(weapon) + (selected ? ", selected" : ""))
        .accessibilityHint(down ? "Return turns the card over" : weapon.confirm ? "Return opens a confirmation" : "Return fires it")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func badge(_ weapon: Weapon, down: Bool, found: Bool) -> some View {
        if !weapon.available {
            Text("NOT IN YOUR VERSION").font(Theme.mono(8, weight: .heavy)).tracking(1).foregroundStyle(Theme.dim)
        } else if down {
            Text("HIDDEN · ⏎ TURN OVER").font(Theme.mono(8, weight: .heavy)).tracking(1).foregroundStyle(Theme.violet)
        } else if weapon.fire == .note || !weapon.weaponClass.counts || model.plain {
            let uses = store.progress.useCount(weapon.id)
            if uses > 0 { Text("USED \(uses)×").font(Theme.mono(8, weight: .heavy)).tracking(1).foregroundStyle(Theme.dim) }
        } else if found {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { star in
                    Text(star < store.progress.stars(weapon.id) ? "★" : "☆").font(.system(size: 10))
                        .foregroundStyle(star < store.progress.stars(weapon.id) ? Theme.yellow : Theme.dim)
                }
            }
        } else {
            Text("UNTRIED").font(Theme.mono(8, weight: .heavy)).tracking(1.5).foregroundStyle(Theme.teal)
        }
    }

    // MARK: Panel

    private func fireLabel(_ weapon: Weapon) -> String {
        if model.faceDown(weapon) { return "TURN OVER" }
        if weapon.confirm { return "REVIEW" }
        return weapon.takesWords ? "TYPE IT" : "FIRE"
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let weapon = model.selected {
                let down = model.faceDown(weapon)
                let color = weapon.weaponClass.color
                HStack(spacing: 10) {
                    Emblem(symbol: weapon.symbol, color: color, size: 44, faceDown: down)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(down ? "? ? ?" : weapon.name).font(Theme.display(17)).tracking(0.5).foregroundStyle(Theme.yellow)
                            .lineLimit(2).minimumScaleFactor(0.6)
                        if !down {
                            Text([weapon.label, weapon.key].compactMap { $0 }.joined(separator: " · "))
                                .font(Theme.mono(11, weight: .heavy)).foregroundStyle(color)
                        }
                    }
                }
                if !down {
                    Text(weapon.summary).font(Theme.mono(11, weight: .medium)).foregroundStyle(Theme.text.opacity(0.92))
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                if !weapon.useWhen.isEmpty {
                    Text("USE WHEN").font(Theme.mono(9, weight: .heavy)).tracking(2.5).foregroundStyle(Theme.teal).padding(.top, 2)
                    Text(weapon.useWhen).font(Theme.mono(11, weight: .medium)).foregroundStyle(Theme.text.opacity(0.92))
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                if !down {
                    VStack(alignment: .leading, spacing: 3) {
                        if weapon.fire != .note { fact("clock", weapon.whenText) }
                        if weapon.confirm { fact("exclamationmark.triangle.fill", "Asks before firing", Theme.orange) }
                        if let cost = weapon.cost { fact("dollarsign.circle.fill", cost.prefix(1).uppercased() + cost.dropFirst(), Theme.yellow) }
                        if case .keys = weapon.fire { fact("keyboard", "Default key; yours may differ") }
                        let uses = store.progress.useCount(weapon.id)
                        if weapon.fire != .note { fact("number", uses == 0 ? "Not used yet" : "Used \(uses) time\(uses == 1 ? "" : "s")") }
                        if let pin = model.pinNumber(weapon) { fact("pin.fill", "Pinned: ⌘\(pin)", Theme.teal) }
                        if store.progress.muted.contains(weapon.id) { fact("bell.slash.fill", "Tips about this are off") }
                    }
                    .padding(.top, 2)
                }
                if let confirming = model.confirming, confirming.id == weapon.id {
                    confirmBox(weapon)
                } else {
                    if let message = model.message {
                        Text(message).font(Theme.mono(10.5, weight: .bold)).foregroundStyle(Theme.orange)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .leading, spacing: 3) {
                        if weapon.fire != .note && weapon.available { action("⏎", fireLabel(weapon), Theme.pink) }
                        if !down && weapon.fire != .note { action("⌘D", model.pinNumber(weapon) == nil ? "PIN" : "UNPIN") }
                        if !down { action("⌘C", "COPY COMMAND") }
                        if !down && weapon.weaponClass != .yours { action("⌘O", "OPEN DOCS") }
                        if !down && weapon.weaponClass.counts { action("⌘U", store.progress.marked.contains(weapon.id) ? "UNMARK" : "I ALREADY USE THIS") }
                        if !down { action("⌘E", store.progress.muted.contains(weapon.id) ? "TIP ME AGAIN" : "DON'T TIP ME") }
                    }
                }
            } else {
                Text("Nothing selected").font(Theme.mono(11, weight: .medium)).foregroundStyle(Theme.dim)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Self.plate.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.teal.opacity(0.7), lineWidth: 1.2))
        .task(id: model.selected?.id) {
            // Two seconds on a card counts as reading it.
            guard let weapon = model.selected else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled, model.selected?.id == weapon.id { model.markRead(weapon) }
        }
    }

    private func fact(_ symbol: String, _ text: String, _ color: Color = Theme.dim) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(color).frame(width: 12)
            Text(text).font(Theme.mono(10, weight: .medium)).foregroundStyle(color == Theme.dim ? Theme.text.opacity(0.75) : color)
        }
    }

    private func action(_ keys: String, _ title: String, _ color: Color = Theme.text) -> some View {
        HStack(spacing: 7) {
            Text(keys).font(Theme.mono(9.5, weight: .heavy)).foregroundStyle(Theme.background)
                .frame(minWidth: 24).padding(.horizontal, 3).padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 3).fill(color == Theme.text ? Theme.text.opacity(0.75) : color))
            Text(title).font(Theme.mono(9.5, weight: .heavy)).tracking(1.5).foregroundStyle(color == Theme.text ? Theme.text.opacity(0.8) : color)
        }
    }

    private func confirmBox(_ weapon: Weapon) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ARE YOU SURE?").font(Theme.display(14)).tracking(1.5).foregroundStyle(Theme.orange)
            Text(weapon.cost.map { "This \($0)." } ?? "This cannot be undone from here.")
                .font(Theme.mono(10.5, weight: .medium)).foregroundStyle(Theme.text.opacity(0.85))
            HStack(spacing: 8) {
                choice("KEEP IT", chosen: !model.confirmFire, color: Theme.teal) { model.confirmFire = false; model.settleConfirm() }
                choice("FIRE \(weapon.label)", chosen: model.confirmFire, color: Theme.pink) { model.confirmFire = true; model.settleConfirm() }
            }
            Text("←→ CHOOSE   ⏎ CONFIRM   ESC CANCEL").font(Theme.mono(8.5, weight: .bold)).tracking(1).foregroundStyle(Theme.text.opacity(0.6))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.background.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.orange, lineWidth: 1.5))
        .padding(.top, 4)
    }

    private func choice(_ title: String, chosen: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.mono(10.5, weight: .heavy)).tracking(1).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(chosen ? Theme.background : color)
                .padding(.horizontal, 10).frame(height: 28).frame(maxWidth: .infinity)
                .background(Capsule().fill(chosen ? color : Color.clear))
                .overlay(Capsule().strokeBorder(color, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .accessibilityValue(chosen ? "selected" : "")
    }

    /// The detail panel for windows too narrow for a third column.
    private func strip(_ weapon: Weapon) -> some View {
        let down = model.faceDown(weapon)
        return VStack(alignment: .leading, spacing: 4) {
            if let confirming = model.confirming, confirming.id == weapon.id {
                confirmBox(weapon)
            } else {
                Text(down ? weapon.useWhen : weapon.summary).font(Theme.mono(10.5, weight: .medium)).foregroundStyle(Theme.text.opacity(0.9))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if let message = model.message {
                        Text(message).font(Theme.mono(9.5, weight: .bold)).foregroundStyle(Theme.orange).lineLimit(1)
                    } else if !down && weapon.fire != .note {
                        Text(weapon.whenText.uppercased()).font(Theme.mono(8.5, weight: .heavy)).tracking(1).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if weapon.fire != .note && weapon.available { action("⏎", fireLabel(weapon), Theme.pink) }
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Self.plate.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.teal.opacity(0.7), lineWidth: 1))
    }

    private func footer(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if wide {
                Text("WHEEL: YOUR REGULARS   ·   STASH: EVERYTHING   ·   LOADOUT: HOW CLAUDE STARTS")
                    .font(Theme.mono(9, weight: .bold)).tracking(1.5).foregroundStyle(Theme.teal.opacity(0.85))
            }
            Text(wide ? "←→↑↓ MOVE    TAB CLASSES    TYPE TO SEARCH    ⏎ FIRE    ⌘D PIN / UNPIN    ESC CLEAR, THEN CLOSE"
                      : "↑↓ MOVE   TYPE TO SEARCH   ⏎ FIRE   ⌘D PIN   ESC")
                .font(Theme.mono(9.5, weight: .bold)).tracking(1).foregroundStyle(Theme.text.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityHidden(true)
    }
}

/// The tip-off that takes the job text's place in the bottom strip.
struct TipChip: View {
    var tip: ActiveTip
    var weapon: Weapon?
    var short: Bool
    var accept: () -> Void
    var dismiss: () -> Void
    var mute: () -> Void
    @State private var arrived = false

    private var keyLabel: String? {
        switch tip.action {
        case .fire: return "⌘⏎ USE"
        case .review: return "⌘⏎ REVIEW"
        case .none: return nil
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if let weapon { Emblem(symbol: weapon.symbol, color: weapon.weaponClass.color, size: 22) }
            if !short {
                Text("TIP-OFF").font(Theme.display(12)).tracking(1.5).foregroundStyle(Theme.yellow).glow(Theme.yellow, radius: 2).fixedSize()
            }
            Text(short ? tip.short : tip.text).font(Theme.mono(short ? 11 : 12, weight: .bold)).foregroundStyle(Theme.text)
                .lineLimit(1).truncationMode(.tail)
            if let keyLabel {
                Button(action: accept) {
                    Text(short ? "⌘⏎" : keyLabel).font(Theme.mono(9.5, weight: .heavy)).tracking(1).foregroundStyle(Theme.background)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Theme.pink))
                }
                .buttonStyle(.plain).focusEffectDisabled().fixedSize()
                .accessibilityLabel(tip.action == .review ? "Review" : "Use it")
            }
            Button(action: dismiss) {
                Text("✕").font(Theme.mono(10, weight: .heavy)).foregroundStyle(Theme.text.opacity(0.8))
                    .frame(width: 18, height: 18).background(Circle().fill(Color.white.opacity(0.12))).contentShape(Circle())
            }
            .buttonStyle(.plain).focusEffectDisabled().help("Dismiss this tip").accessibilityLabel("Dismiss tip")
        }
        .padding(.leading, 4).padding(.trailing, 6).frame(height: 30)
        .background(Capsule().fill(Color(nsColor: NSColor(hex: 0x2A1650))))
        .overlay(Capsule().strokeBorder(Theme.yellow.opacity(0.8), lineWidth: 1.2))
        .glow(Theme.yellow, radius: arrived ? 2 : 7)
        .offset(x: arrived ? 0 : 26).opacity(arrived ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.4)) { arrived = true } }
        .contextMenu {
            Button("Don’t Show This Again", action: mute)
            Button("Dismiss", action: dismiss)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tip-off: \(tip.text)")
    }
}

/// A cut-paper shape with slanted ends, like a ticket torn off a roll.
struct Slip: Shape {
    var lean: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX + lean, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - lean, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

extension View {
    /// The poster look: a flat fill, a heavy ink outline and a hard offset shadow, no glow.
    func sticker<S: Shape>(_ shape: S, fill: Color, shadow: Color, depth: CGFloat = 4) -> some View {
        background {
            ZStack {
                shape.fill(shadow).offset(x: depth, y: depth)
                shape.fill(fill)
                shape.stroke(Theme.ink, lineWidth: 2.5)
            }
        }
    }
}

/// On the start screen: a paper slip from the informant, naming a weapon to try today.
struct WeaponOfTheDay: View {
    var weapon: Weapon
    var asked: Bool
    var remind: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            // The stub: what this slip is.
            VStack(spacing: -3) {
                Text("today's").font(Theme.script(19)).foregroundStyle(Theme.ink)
                Text("WEAPON").font(Theme.poster(19)).foregroundStyle(Theme.ink)
            }
            .rotationEffect(.degrees(-5))
            .frame(width: 104).frame(maxHeight: .infinity)
            .background(Slip().fill(Theme.yellow))
            .overlay(alignment: .trailing) {
                // The tear line between stub and slip.
                Slip(lean: 16).stroke(Theme.ink, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4])).frame(width: 17).offset(x: 0).opacity(0.0)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(weapon.name).font(Theme.poster(25)).foregroundStyle(Theme.ink)
                    Text(weapon.label).font(Theme.mono(12.5, weight: .heavy)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 6).padding(.vertical, 1.5).background(weapon.weaponClass.color.opacity(0.55))
                }
                Text(weapon.useWhen).font(Theme.prose(12.5, italic: true)).foregroundStyle(Theme.ink.opacity(0.85)).lineLimit(1)
            }
            .padding(.leading, 12)
            Spacer(minLength: 10)
            Button(action: remind) {
                Text(asked ? "I'll tip you off" : "Tip me off next session")
                    .font(Theme.prose(12, bold: true)).foregroundStyle(asked ? Theme.ink.opacity(0.7) : Theme.text)
                    .padding(.horizontal, 16).frame(height: 30)
                    .sticker(Slip(lean: 9), fill: asked ? Theme.text : (hovering ? Theme.pink : Theme.ink), shadow: asked ? .clear : Theme.pink, depth: hovering ? 1.5 : 3)
                    .offset(x: hovering && !asked ? 1.5 : 0, y: hovering && !asked ? 1.5 : 0)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().disabled(asked)
            .onHover { hovering = $0 }
            .padding(.trailing, 26)
        }
        .frame(height: 58)
        .sticker(Slip(), fill: Theme.text, shadow: Theme.pink, depth: 5)
        .rotationEffect(.degrees(-1.2))
        .animation(.easeOut(duration: 0.1), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Today's weapon: \(weapon.name), \(weapon.label). \(weapon.useWhen)")
    }
}
