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

    /// Where a short banner should look in the class picture: how far down its characters are
    /// centred (0 top, 1 bottom), and how much the picture may be enlarged before they are cut.
    var artCrop: (focus: CGFloat, zoom: CGFloat) {
        switch self {
        case .getaway: return (0.68, 1.6)
        case .crew: return (0.58, 1.22)
        case .recon: return (0.44, 1.6)
        case .heavy: return (0.6, 1.18)
        case .hustle: return (0.6, 1.1)
        case .keys: return (0.57, 1.12)
        case .yours: return (0.66, 1.35)
        case .tricks: return (0.66, 1.08)
        }
    }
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

/// A weapon's emblem: its symbol in ink on a cut block of the class colour.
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
            Slip(lean: size * 0.22).fill(faceDown ? Theme.ink : color)
            Slip(lean: size * 0.22).stroke(faceDown ? Theme.text.opacity(0.5) : Theme.ink, lineWidth: 1.5)
            Image(systemName: name).font(.system(size: size * 0.48, weight: .heavy))
                .foregroundStyle(faceDown ? Theme.text.opacity(0.7) : Theme.ink)
        }
        .frame(width: size * 1.3, height: size)
        .accessibilityHidden(true)
    }
}

/// The Stash: every command as a weapon card, with search, a detail sheet and confirmation.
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

    private static let plate = Color(nsColor: NSColor(hex: 0x24134A))
    private static let paper = Theme.text

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 900
            let narrow = geo.size.width < 640
            ZStack {
                Theme.background.opacity(0.95).contentShape(Rectangle()).onTapGesture { model.close() }
                VStack(alignment: .leading, spacing: narrow ? 6 : 10) {
                    header(narrow: narrow)
                    searchField
                    if !narrow, !model.searching, let tip = store.progress.recentTips.first {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text("last tip-off").font(Theme.script(16)).foregroundStyle(Theme.yellow)
                            Text(tip.text).font(Theme.prose(12, italic: true)).foregroundStyle(Theme.text.opacity(0.8))
                        }
                    }
                    if wide {
                        HStack(alignment: .top, spacing: 16) {
                            classList.frame(width: 178)
                            cards(width: geo.size.width - 178 - 300 - 32 - 56, narrow: false)
                            panel.frame(width: 300)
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
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.22), value: model.index)
        .animation(.easeOut(duration: 0.15), value: model.weaponClass)
        .animation(.easeOut(duration: 0.15), value: model.confirming)
    }

    // MARK: Header and search

    private func header(narrow: Bool) -> some View {
        let count = store.progress.count(in: model.weapons)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("the").font(Theme.script(narrow ? 20 : 28)).foregroundStyle(Theme.yellow)
                Text("STASH").font(Theme.poster(narrow ? 24 : 38)).foregroundStyle(Theme.text)
                    .shadow(color: Theme.pink, radius: 0, x: 3, y: 3)
            }
            if model.busy && model.readOnly == nil {
                Text("Claude is busy: idle-only weapons will wait").font(Theme.prose(12, bold: true)).foregroundStyle(Theme.orange).lineLimit(1)
            }
            if let reason = model.readOnly {
                Text(reason).font(Theme.prose(12, bold: true)).foregroundStyle(Theme.orange).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !model.plain {
                Text("\(count.found) of \(count.total) found").font(Theme.prose(narrow ? 11.5 : 13.5, bold: true))
                    .foregroundStyle(Theme.teal).contentTransition(.numericText())
                if !narrow {
                    Text(Arsenal.ranks[store.progress.rank(in: model.weapons)]).font(Theme.poster(17)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(height: 24).sticker(Slip(lean: 7), fill: Theme.yellow, shadow: Theme.pink, depth: 3)
                    let level = Arsenal.level(xp: store.progress.xp(in: model.weapons))
                    Text("Level \(level.level)").font(Theme.poster(17)).foregroundStyle(Theme.text)
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.text.opacity(0.16))
                        Rectangle().fill(Theme.teal).frame(width: max(4, 96 * level.fraction))
                    }
                    .frame(width: 96, height: 8).overlay(Rectangle().stroke(Theme.text.opacity(0.6), lineWidth: 1))
                    Text("\(level.into)/\(level.needed)").font(Theme.mono(10, weight: .bold)).foregroundStyle(Theme.text.opacity(0.7))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var searchField: some View {
        let results = model.visible.count
        return HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.teal)
            if model.query.isEmpty {
                Text("Type to search. Try “undo”, “side question” or “cost”.").font(Theme.prose(13, italic: true)).foregroundStyle(Theme.text.opacity(0.5))
            } else {
                Text(model.query).font(Theme.prose(14.5, bold: true)).foregroundStyle(Theme.text)
                Rectangle().fill(Theme.pink).frame(width: 2.5, height: 17)
            }
            Spacer(minLength: 0)
            if model.searching {
                Text(results == 1 ? "1 result" : "\(results) results").font(Theme.prose(12, bold: true)).foregroundStyle(Theme.teal)
            }
        }
        .padding(.horizontal, 20).frame(height: 34)
        .background {
            ZStack {
                Slip(lean: 10).fill(Self.plate)
                Slip(lean: 10).stroke(model.searching ? Theme.pink : Theme.violet.opacity(0.7), lineWidth: 1.5)
            }
        }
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

    private func hover(_ weaponClass: Weapon.Class, _ inside: Bool) {
        hoverClass = inside ? weaponClass : (hoverClass == weaponClass ? nil : hoverClass)
    }

    private var classList: some View {
        VStack(spacing: 7) {
            ForEach(model.classes, id: \.self) { weaponClass in
                let current = weaponClass == model.weaponClass && !model.searching
                let hovered = hoverClass == weaponClass && !current
                Button { model.choose(weaponClass) } label: {
                    HStack(spacing: 8) {
                        Rectangle().fill(current ? Theme.ink : weaponClass.color).frame(width: 7, height: 16)
                        Text(weaponClass.title).font(Theme.poster(17)).foregroundStyle(current ? Theme.ink : Theme.text)
                        Spacer(minLength: 0)
                        Text(classProgress(weaponClass)).font(Theme.mono(11, weight: .heavy))
                            .foregroundStyle(current ? Theme.ink.opacity(0.75) : Theme.text.opacity(0.7))
                    }
                    .padding(.leading, 16).padding(.trailing, 14).frame(height: 32)
                    .background {
                        ZStack {
                            if hovered { Slip(lean: 9).fill(Theme.pink).offset(x: 3, y: 3) }
                            Slip(lean: 9).fill(current ? AnyShapeStyle(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(Self.plate))
                            Slip(lean: 9).stroke(current ? (model.pane == .classes ? Theme.text : Color.clear) : weaponClass.color.opacity(hovered ? 1 : 0.6),
                                                 lineWidth: 1.5)
                        }
                    }
                    .offset(x: hovered ? -2 : 0, y: hovered ? -2 : 0)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusEffectDisabled()
                .onHover { hover(weaponClass, $0) }
                .animation(.easeOut(duration: 0.1), value: hovered)
                .accessibilityLabel("\(weaponClass.title), \(weaponClass.blurb)")
                .accessibilityValue(classProgress(weaponClass) + (current ? ", selected" : ""))
            }
        }
    }

    private var classTabs: some View {
        HStack(spacing: 5) {
            ForEach(model.classes, id: \.self) { weaponClass in
                let current = weaponClass == model.weaponClass && !model.searching
                Button { model.choose(weaponClass) } label: {
                    Text(weaponClass.title).font(Theme.poster(13)).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(current ? Theme.ink : Theme.text)
                        .padding(.horizontal, 7).frame(maxWidth: .infinity).frame(height: 26)
                        .background {
                            ZStack {
                                Slip(lean: 6).fill(current ? weaponClass.color : hoverClass == weaponClass ? weaponClass.color.opacity(0.4) : Self.plate)
                                Slip(lean: 6).stroke(weaponClass.color.opacity(0.7), lineWidth: 1.3)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusEffectDisabled()
                .onHover { hover(weaponClass, $0) }
                .accessibilityLabel(weaponClass.title).accessibilityValue(classProgress(weaponClass))
            }
        }
    }

    // MARK: Cards

    private func classBanner(_ weaponClass: Weapon.Class) -> some View {
        ZStack(alignment: .leading) {
            if let art = weaponClass.art {
                // The picture keeps a sensible size on the right instead of stretching across a wide
                // window, and is cropped around its characters; its left edge fades into the banner.
                GeometryReader { geo in
                    let height = geo.size.height
                    let crop = weaponClass.artCrop
                    let width = min(geo.size.width, height * 21 / 9 * crop.zoom)
                    let pictureHeight = width * 9 / 21
                    let top = min(max(0, crop.focus * pictureHeight - height / 2), max(0, pictureHeight - height))
                    Color(nsColor: NSColor(hex: 0x1B1040))
                    Image(nsImage: art).resizable().interpolation(.high)
                        .frame(width: width, height: pictureHeight).offset(y: -top)
                        .frame(width: width, height: height, alignment: .top).clipped()
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: geo.size.width > width ? 0.28 : 0)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width, alignment: .trailing)
                }
                LinearGradient(colors: [Theme.background.opacity(0.7), Theme.background.opacity(0)], startPoint: .leading, endPoint: UnitPoint(x: 0.4, y: 0.5))
            } else {
                weaponClass.color.opacity(0.3)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(weaponClass.title).font(Theme.poster(36)).foregroundStyle(Theme.text)
                    .shadow(color: Theme.ink, radius: 0, x: 3, y: 3)
                Text(weaponClass.blurb).font(Theme.script(19)).foregroundStyle(weaponClass.color)
                    .shadow(color: Theme.ink, radius: 0, x: 1.5, y: 1.5)
            }
            .padding(.leading, 18)
        }
        .frame(height: 150)
        .clipShape(Rectangle())
        .overlay(Rectangle().stroke(Theme.ink, lineWidth: 2.5))
        .background(Rectangle().fill(weaponClass.color).offset(x: 5, y: 5))
        .padding(.trailing, 5).padding(.bottom, 6)
        .accessibilityHidden(true)
    }

    private func cards(width: CGFloat, narrow: Bool) -> some View {
        let columns = narrow ? 1 : max(1, Int(max(0, width) / 200))
        let weapons = model.visible
        let rows = stride(from: 0, to: weapons.count, by: columns).map { Array(weapons[$0..<min($0 + columns, weapons.count)]) }
        let content = VStack(alignment: .leading, spacing: 11) {
            if !narrow && !model.searching { classBanner(model.weaponClass) }
            if weapons.isEmpty { noResults }
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: 11) {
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
        .padding(.trailing, 6).padding(.bottom, 6).padding(.top, 3).padding(.leading, 3)
        let _ = (model.columns = columns)
        return Group {
            if model.flat {
                content
            } else {
                ScrollViewReader { proxy in
                    ScrollView { content }
                        .onChange(of: model.index) { _, _ in if let id = model.selected?.id { proxy.scrollTo(id) } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var noResults: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("NO WEAPON BY THAT NAME").font(Theme.poster(22)).foregroundStyle(Theme.orange)
            if !model.suggestions.isEmpty {
                Text("closest").font(Theme.script(18)).foregroundStyle(Theme.yellow)
                ForEach(model.suggestions) { weapon in
                    Button { model.show(weapon) } label: {
                        HStack(spacing: 9) {
                            Emblem(symbol: weapon.symbol, color: weapon.weaponClass.color, size: 22)
                            Text(weapon.name).font(Theme.poster(15)).foregroundStyle(Theme.text)
                            Text(weapon.summary).font(Theme.prose(12)).foregroundStyle(Theme.text.opacity(0.7)).lineLimit(1)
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

    /// A card is a dark cut plate; the selected one lights up in pink.
    private func card(_ weapon: Weapon, selected: Bool, narrow: Bool) -> some View {
        let color = weapon.weaponClass.color
        let down = model.faceDown(weapon)
        let found = store.progress.isFound(weapon)
        let hovered = hoverCard == weapon.id && !selected
        let ink = Theme.text
        return Button {
            if selected { model.activate() } else { model.select(weapon) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Emblem(symbol: weapon.symbol, color: color, size: narrow ? 26 : 34, faceDown: down)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(down ? "? ? ?" : weapon.name).font(Theme.poster(narrow ? 15 : 17.5))
                            .foregroundStyle(down && !selected ? Theme.text.opacity(0.6) : (selected ? Theme.yellow : ink)).lineLimit(1).minimumScaleFactor(0.7)
                        if weapon.confirm && !down {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.orange)
                        }
                        if weapon.cost != nil && !down {
                            Image(systemName: "dollarsign.circle.fill").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.yellow)
                        }
                        Spacer(minLength: 0)
                        if let pin = model.pinNumber(weapon) {
                            Text("⌘\(pin)").font(Theme.mono(9.5, weight: .heavy)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 5).padding(.vertical, 1).background(Theme.teal)
                        }
                    }
                    if down {
                        Text(weapon.useWhen).font(Theme.prose(11.5, italic: true)).foregroundStyle(ink.opacity(0.8))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(weapon.label).font(Theme.mono(11, weight: .heavy)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 5).padding(.vertical, 1).background(color.opacity(0.95))
                        if !narrow {
                            Text(weapon.summary).font(Theme.prose(11.5)).foregroundStyle(ink.opacity(0.82))
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !narrow { badge(weapon, down: down, found: found, onPaper: false) }
                }
            }
            .padding(.leading, 14).padding(.trailing, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: narrow ? 46 : 104, alignment: .topLeading)
            .background {
                ZStack {
                    if selected || hovered { Slip(lean: 9).fill(selected ? Theme.pink : color).offset(x: selected ? 5 : 3, y: selected ? 5 : 3) }
                    Slip(lean: 9).fill(selected ? Color(nsColor: NSColor(hex: 0x3B1C6B)) : (down ? Theme.ink : Self.plate))
                    if down && !selected {
                        Slip(lean: 9).stroke(Theme.text.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    } else {
                        Slip(lean: 9).stroke(selected ? Theme.pink : color.opacity(hovered ? 1 : 0.7), lineWidth: selected ? 2.5 : 1.5)
                    }
                }
            }
            .opacity(weapon.available ? 1 : 0.5)
            .offset(x: selected || hovered ? -2 : 0, y: selected || hovered ? -2 : 0)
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
    private func badge(_ weapon: Weapon, down: Bool, found: Bool, onPaper: Bool) -> some View {
        let quiet = onPaper ? Theme.ink.opacity(0.65) : Theme.text.opacity(0.6)
        if !weapon.available {
            Text("Not in your version").font(Theme.prose(10.5, italic: true)).foregroundStyle(quiet)
        } else if down {
            Text("Hidden. Return turns it over.").font(Theme.prose(10.5, bold: true)).foregroundStyle(onPaper ? Theme.ink : Theme.violet)
        } else if weapon.fire == .note || !weapon.weaponClass.counts || model.plain {
            let uses = store.progress.useCount(weapon.id)
            if uses > 0 { Text("Used \(uses) time\(uses == 1 ? "" : "s")").font(Theme.prose(10.5, italic: true)).foregroundStyle(quiet) }
        } else if found {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { star in
                    Image(systemName: star < store.progress.stars(weapon.id) ? "star.fill" : "star").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(star < store.progress.stars(weapon.id) ? (onPaper ? Theme.pink : Theme.yellow) : quiet)
                }
            }
        } else {
            Text("untried").font(Theme.script(15)).foregroundStyle(onPaper ? Theme.pink : Theme.teal)
        }
    }

    // MARK: Detail sheet

    private func fireLabel(_ weapon: Weapon) -> String {
        if model.faceDown(weapon) { return "Turn it over" }
        if weapon.confirm { return "Review" }
        return weapon.takesWords ? "Type it" : "Fire"
    }

    /// The selected weapon in full, with its actions as buttons.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let weapon = model.selected {
                let down = model.faceDown(weapon)
                let color = weapon.weaponClass.color
                HStack(alignment: .top, spacing: 11) {
                    Emblem(symbol: weapon.symbol, color: color, size: 46, faceDown: down)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(down ? "? ? ?" : weapon.name).font(Theme.poster(27)).foregroundStyle(Theme.yellow)
                            .lineLimit(2).minimumScaleFactor(0.6)
                        if !down {
                            HStack(spacing: 5) {
                                ForEach([weapon.label, weapon.key].compactMap { $0 }, id: \.self) { way in
                                    Text(way).font(Theme.mono(11.5, weight: .heavy)).foregroundStyle(Theme.ink)
                                        .padding(.horizontal, 6).padding(.vertical, 1.5).background(color)
                                }
                            }
                        }
                    }
                }
                if !down {
                    Text(weapon.summary).font(Theme.prose(13.5)).foregroundStyle(Theme.text)
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                if !weapon.useWhen.isEmpty {
                    Text("use it when").font(Theme.script(19)).foregroundStyle(Theme.pink).padding(.top, 2)
                    Text(weapon.useWhen).font(Theme.prose(13, italic: true)).foregroundStyle(Theme.text.opacity(0.92))
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                if !down {
                    VStack(alignment: .leading, spacing: 3) {
                        if weapon.fire != .note { fact("clock", weapon.whenText) }
                        if weapon.confirm { fact("exclamationmark.triangle.fill", "Asks before firing") }
                        if let cost = weapon.cost { fact("dollarsign.circle.fill", cost.prefix(1).uppercased() + cost.dropFirst()) }
                        if case .keys = weapon.fire { fact("keyboard", "Default key; yours may differ") }
                        let uses = store.progress.useCount(weapon.id)
                        if weapon.fire != .note { fact("number", uses == 0 ? "Not used yet" : "Used \(uses) time\(uses == 1 ? "" : "s")") }
                        if let pin = model.pinNumber(weapon) { fact("pin.fill", "Pinned on ⌘\(pin)") }
                        if store.progress.muted.contains(weapon.id) { fact("bell.slash.fill", "Tips about this are off") }
                    }
                    .padding(.top, 3)
                }
                if let confirming = model.confirming, confirming.id == weapon.id {
                    confirmBox(weapon)
                } else {
                    if let message = model.message {
                        Text(message).font(Theme.prose(12, bold: true)).foregroundStyle(Theme.orange)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    }
                    Spacer(minLength: 6)
                    if weapon.fire != .note && weapon.available {
                        PlateButton(title: fireLabel(weapon), keys: "⏎", fill: Theme.pink, shadow: Theme.yellow, big: true) { model.activate() }
                    }
                    if !down {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                if weapon.fire != .note { PlateButton(title: model.pinNumber(weapon) == nil ? "Pin" : "Unpin", keys: "⌘D", quiet: true) { model.togglePin() } }
                                PlateButton(title: "Copy", keys: "⌘C", quiet: true) { model.copyCommand() }
                                if weapon.weaponClass != .yours { PlateButton(title: "Docs", keys: "⌘O", quiet: true) { model.openDocs() } }
                            }
                            HStack(spacing: 7) {
                                if weapon.weaponClass.counts {
                                    PlateButton(title: store.progress.marked.contains(weapon.id) ? "Unmark" : "I use this", keys: "⌘U", quiet: true) { model.toggleMarked() }
                                }
                                PlateButton(title: store.progress.muted.contains(weapon.id) ? "Tips on" : "No tips", keys: "⌘E", quiet: true) { model.toggleMuted() }
                            }
                        }
                        .padding(.top, 3)
                    }
                }
            } else {
                Text("Nothing selected").font(Theme.prose(13, italic: true)).foregroundStyle(Theme.text.opacity(0.6))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                Rectangle().fill((model.selected?.weaponClass.color ?? Theme.pink).opacity(0.85)).offset(x: 5, y: 5)
                Rectangle().fill(Color(nsColor: NSColor(hex: 0x1A0D38)))
                Rectangle().stroke(model.selected?.weaponClass.color ?? Theme.teal, lineWidth: 1.5)
            }
        }
        .padding(.trailing, 6).padding(.bottom, 6)
        .task(id: model.selected?.id) {
            // Two seconds on a card counts as reading it.
            guard let weapon = model.selected else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled, model.selected?.id == weapon.id { model.markRead(weapon) }
        }
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.teal).frame(width: 13)
            Text(text).font(Theme.prose(11.5)).foregroundStyle(Theme.text.opacity(0.8))
        }
    }

    private func confirmBox(_ weapon: Weapon) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ARE YOU SURE?").font(Theme.poster(22)).foregroundStyle(Theme.ink)
            Text(weapon.cost.map { "This \($0)." } ?? "This cannot be undone from here.")
                .font(Theme.prose(12.5)).foregroundStyle(Theme.ink)
            HStack(spacing: 9) {
                PlateButton(title: "Keep it", keys: nil, fill: model.confirmFire ? Theme.text : Theme.teal, shadow: model.confirmFire ? .clear : Theme.ink, big: true) {
                    model.confirmFire = false
                    model.settleConfirm()
                }
                PlateButton(title: "Fire \(weapon.label)", keys: nil, fill: model.confirmFire ? Theme.pink : Theme.text, shadow: model.confirmFire ? Theme.ink : .clear, big: true) {
                    model.confirmFire = true
                    model.settleConfirm()
                }
            }
            Text("←→ choose   ⏎ confirm   esc cancel").font(Theme.prose(10.5, bold: true)).foregroundStyle(Theme.ink.opacity(0.65))
        }
        .padding(11)
        .background(Theme.yellow)
        .overlay(Rectangle().stroke(Theme.ink, style: StrokeStyle(lineWidth: 2, dash: [7, 4])))
        .padding(.top, 5)
    }

    /// The detail sheet for windows too narrow for a third column.
    private func strip(_ weapon: Weapon) -> some View {
        let down = model.faceDown(weapon)
        return VStack(alignment: .leading, spacing: 5) {
            if let confirming = model.confirming, confirming.id == weapon.id {
                confirmBox(weapon)
            } else {
                Text(down ? weapon.useWhen : weapon.summary).font(Theme.prose(12)).foregroundStyle(Theme.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if let message = model.message {
                        Text(message).font(Theme.prose(11, bold: true)).foregroundStyle(Theme.orange).lineLimit(1)
                    } else if !down && weapon.fire != .note {
                        Text(weapon.whenText).font(Theme.prose(10.5, italic: true)).foregroundStyle(Theme.text.opacity(0.7)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if weapon.fire != .note && weapon.available {
                        PlateButton(title: fireLabel(weapon), keys: "⏎", fill: Theme.pink, shadow: Theme.yellow) { model.activate() }
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Slip(lean: 8).fill(Color(nsColor: NSColor(hex: 0x1A0D38)))
                Slip(lean: 8).stroke(weapon.weaponClass.color, lineWidth: 1.5)
            }
        }
    }

    private func footer(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if wide {
                Text("The wheel holds your regulars. The Stash holds everything. The Loadout decides how Claude starts.")
                    .font(Theme.prose(11, italic: true)).foregroundStyle(Theme.teal.opacity(0.9))
            }
            Text(wide ? "←→↑↓ move     tab classes     type to search     ⏎ fire     ⌘D pin or unpin     esc clear, then close"
                      : "↑↓ move     type to search     ⏎ fire     ⌘D pin     esc")
                .font(Theme.prose(11, bold: true)).foregroundStyle(Theme.text.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityHidden(true)
    }
}

/// A cut-plate button: flat fill, ink outline, hard shadow that presses in on hover.
struct PlateButton: View {
    var title: String
    var keys: String?
    var fill: Color = Theme.text
    var shadow: Color = Theme.ink
    var big = false
    /// A dark plate with light text, for secondary actions on a dark surface.
    var quiet = false
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        let depth: CGFloat = big ? 4 : (quiet ? 0 : 2.5)
        let press: CGFloat = hovering ? depth - 1 : 0
        Button(action: action) {
            HStack(spacing: big ? 9 : 5) {
                Text(big ? title.uppercased() : title).font(big ? Theme.poster(20) : Theme.prose(11.5, bold: true)).lineLimit(1).minimumScaleFactor(0.55)
                if let keys {
                    Text(keys).font(Theme.mono(big ? 11 : 9, weight: .heavy)).foregroundStyle(quiet ? Theme.teal : Theme.text)
                        .padding(.horizontal, big ? 6 : 4).padding(.vertical, 1.5).background(quiet ? Color.clear : Theme.ink)
                }
            }
            .foregroundStyle(quiet ? (hovering ? Theme.ink : Theme.text) : Theme.ink)
            .padding(.horizontal, big ? 14 : 10).frame(height: big ? 40 : 26).frame(maxWidth: big ? .infinity : nil)
            .background {
                ZStack {
                    if !quiet { Slip(lean: big ? 9 : 5).fill(shadow).offset(x: depth, y: depth) }
                    Slip(lean: big ? 9 : 5).fill(quiet ? (hovering ? Theme.teal : Color(nsColor: NSColor(hex: 0x24134A))) : fill).offset(x: press, y: press)
                    Slip(lean: big ? 9 : 5).stroke(quiet ? Theme.teal.opacity(0.8) : Theme.ink, lineWidth: big ? 2.5 : 1.5).offset(x: press, y: press)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.08), value: hovering)
        .padding(.trailing, depth).padding(.bottom, depth)
        .accessibilityLabel(title)
    }
}

/// The tip-off: a paper slip from the informant, in the job text's place in the bottom strip.
struct TipChip: View {
    var tip: ActiveTip
    var weapon: Weapon?
    var short: Bool
    var accept: () -> Void
    var dismiss: () -> Void
    var mute: () -> Void
    @State private var arrived = false

    private var useLabel: String? {
        switch tip.action {
        case .fire: return "Use it"
        case .review: return "Review"
        case .none: return nil
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Text("tip-off").font(Theme.script(17)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).frame(maxHeight: .infinity).background(Slip(lean: 8).fill(Theme.yellow))
            Text(short ? tip.short : tip.text).font(short ? Theme.poster(15) : Theme.prose(13, bold: true)).foregroundStyle(Theme.ink)
                .lineLimit(1).truncationMode(.tail)
            if let useLabel {
                Button(action: accept) {
                    HStack(spacing: 5) {
                        if !short { Text(useLabel).font(Theme.prose(11.5, bold: true)) }
                        Text("⌘⏎").font(Theme.mono(10, weight: .heavy))
                    }
                    .foregroundStyle(Theme.text).padding(.horizontal, 10).frame(height: 22).background(Slip(lean: 5).fill(Theme.ink))
                }
                .buttonStyle(.plain).focusEffectDisabled().fixedSize()
                .accessibilityLabel(useLabel)
            }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.ink)
                    .frame(width: 20, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().help("Dismiss this tip").accessibilityLabel("Dismiss tip")
            .padding(.trailing, 8)
        }
        .frame(height: 32)
        .sticker(Slip(lean: 8), fill: Theme.text, shadow: Theme.pink, depth: 3)
        .rotationEffect(.degrees(arrived ? -1 : -6))
        .offset(x: arrived ? 0 : 30).opacity(arrived ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.4, bounce: 0.45)) { arrived = true } }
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
                Text(weapon.useWhen).font(Theme.prose(12, italic: true)).foregroundStyle(Theme.ink.opacity(0.85)).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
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
        .frame(height: 62)
        .sticker(Slip(), fill: Theme.text, shadow: Theme.pink, depth: 5)
        .rotationEffect(.degrees(-1.2))
        .animation(.easeOut(duration: 0.1), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Today's weapon: \(weapon.name), \(weapon.label). \(weapon.useWhen)")
    }
}
