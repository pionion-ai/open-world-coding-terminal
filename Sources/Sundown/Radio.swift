import AppKit
import SwiftUI
import SundownCore

/// The radio shared by every Sundown window. It drives Spotify or Apple Music on this
/// Mac with AppleScript; nothing is touched until the user first opens the radio.
final class RadioModel: ObservableObject {
    static let shared = RadioModel()

    @Published private(set) var player: RadioPlayer
    @Published private(set) var now = NowPlaying(state: .off) {
        didSet { nowAt = Date() }
    }
    /// When `now` was read, so the track's position can be counted forward between readings.
    private(set) var nowAt = Date()
    private var missedReadings = 0
    @Published private(set) var stations: [RadioStation] = []
    @Published var selected = 0
    @Published private(set) var message: String?
    /// macOS refused to let the app control the music player; cleared once a command gets through.
    @Published private(set) var permissionDenied = false
    /// The station last tuned in from the dial, shown on the status line.
    @Published private(set) var tuned: String?
    /// Goes up on every tune-in, so views can play a burst of static.
    @Published private(set) var tuneCount = 0
    /// Whether the now-playing line is shown at the top of every window.
    @Published var lineVisible = UserDefaults.standard.bool(forKey: "radioLine") {
        didSet { UserDefaults.standard.set(lineVisible, forKey: "radioLine") }
    }

    private let store: RadioStationStore
    private let queue = DispatchQueue(label: "sundown.radio")
    private var timer: Timer?
    private var messageID = 0

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        store = RadioStationStore(file: support.appendingPathComponent("Sundown/stations.json"))
        let saved = UserDefaults.standard.string(forKey: "radioPlayer").flatMap(RadioPlayer.init(rawValue:))
        player = saved ?? (Self.installed(.spotify) ? .spotify : .music)
        if UserDefaults.standard.bool(forKey: "radioUsed") { start() }
    }

    static func installed(_ player: RadioPlayer) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) != nil
    }

    var isPlaying: Bool { now.state == .playing }

    /// Called the first time the radio is opened; from then on it keeps "now playing" fresh.
    func start() {
        UserDefaults.standard.set(true, forKey: "radioUsed")
        loadStations()
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        guard Self.installed(player) else {
            now = NowPlaying(state: .off)
            return
        }
        let asked = player
        run(RadioScript.status(player)) { [weak self] output in
            guard let self, self.player == asked else { return }
            guard let output else {
                // The player did not answer. Twice in a row and what we believed is too old to keep:
                // otherwise a stale "playing" would stand for hours.
                self.missedReadings += 1
                if self.missedReadings >= 2 { self.now = NowPlaying(state: .off) }
                return
            }
            self.missedReadings = 0
            let fresh = NowPlaying.parse(output)
            // Listening time, from how far the player says the song has moved since the last reading.
            SoundtrackStore.shared.heard(Soundtrack.listened(from: self.now, to: fresh, wall: Date().timeIntervalSince(self.nowAt)), of: fresh)
            self.now = fresh
        }
    }

    func transport(_ action: RadioScript.Transport) {
        guard requireInstalled() else { return }
        run(RadioScript.transport(action, on: player)) { [weak self] _ in self?.refresh() }
    }

    // MARK: Timeline

    /// Where the track is right now, counted forward from the last reading.
    func position(at date: Date = Date()) -> Double? {
        now.position(after: date.timeIntervalSince(nowAt))
    }

    /// Fast-forward or rewind to a point in the track.
    func seek(to seconds: Double) {
        guard requireInstalled(), now.duration != nil else { return }
        flash("JUMPED TO \(NowPlaying.clock(seconds))")
        // Show the new place at once; the next reading from the player confirms it.
        now.position = seconds
        run(RadioScript.seek(to: seconds, on: player)) { [weak self] _ in self?.refresh() }
    }

    // MARK: Scratch

    private var resumeAfterScratch = false

    /// A hand lands on the record: the music stops under it.
    func scratchBegan() {
        resumeAfterScratch = isPlaying
        if isPlaying { run(RadioScript.transport(.pause, on: player)) { _ in } }
    }

    /// The hand lifts: the track jumps by however far the record was turned, and carries on.
    func scratchEnded(seconds: Double) {
        let resume = resumeAfterScratch
        resumeAfterScratch = false
        guard abs(seconds) >= 0.2 || resume else { return }
        if abs(seconds) >= 0.2 { flash(String(format: "SCRATCHED %@%.0f S", seconds < 0 ? "−" : "+", abs(seconds))) }
        run(RadioScript.scratch(by: seconds, resume: resume, on: player)) { [weak self] _ in self?.refresh() }
    }

    func tuneIn() {
        guard requireInstalled(), stations.indices.contains(selected) else { return }
        let station = stations[selected]
        flash("TUNING IN: \(station.name.uppercased())")
        tuned = station.name
        tuneCount += 1
        // The first tune-in pins the now-playing line, so the music stays visible after the dial closes.
        if !UserDefaults.standard.bool(forKey: "radioLineOffered") {
            UserDefaults.standard.set(true, forKey: "radioLineOffered")
            lineVisible = true
        }
        run(RadioScript.play(station, on: player)) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.refresh() }
        }
    }

    func turn(_ delta: Int) {
        guard !stations.isEmpty else { return }
        selected = ((selected + delta) % stations.count + stations.count) % stations.count
    }

    func switchPlayer() {
        player = player == .spotify ? .music : .spotify
        UserDefaults.standard.set(player.rawValue, forKey: "radioPlayer")
        now = NowPlaying(state: .off)
        tuned = nil
        selected = 0
        loadStations()
        refresh()
    }

    /// Spotify stations are links the user saves; Apple Music stations are its playlists.
    private func loadStations() {
        switch player {
        case .spotify:
            stations = store.stations
        case .music:
            stations = []
            run(RadioScript.musicPlaylists) { [weak self] output in
                guard let self, self.player == .music, let output else { return }
                self.stations = RadioScript.parsePlaylists(output).prefix(RadioStationStore.limit)
                    .map { RadioStation(name: $0, target: $0) }
            }
        }
    }

    func addFromClipboard() {
        guard player == .spotify else {
            flash("APPLE MUSIC STATIONS ARE YOUR PLAYLISTS")
            return
        }
        guard let uri = RadioStation.spotifyURI(from: NSPasteboard.general.string(forType: .string) ?? "") else {
            flash("COPY A SPOTIFY PLAYLIST LINK FIRST (SHARE ▸ COPY LINK)")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Name this station"
        alert.informativeText = uri
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = "Station \(store.stations.count + 1)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        if store.add(RadioStation(name: name.isEmpty ? "Station" : name, target: uri)) {
            stations = store.stations
            selected = stations.count - 1
        } else {
            flash(store.stations.count >= RadioStationStore.limit ? "THE DIAL IS FULL (\(RadioStationStore.limit) STATIONS)" : "THAT STATION IS ALREADY SAVED")
        }
    }

    func removeSelected() {
        guard player == .spotify, stations.indices.contains(selected) else { return }
        store.remove(target: stations[selected].target)
        stations = store.stations
        selected = min(selected, max(0, stations.count - 1))
    }

    private func requireInstalled() -> Bool {
        if Self.installed(player) { return true }
        flash("\(player.title) IS NOT INSTALLED")
        return false
    }

    private func flash(_ text: String) {
        messageID += 1
        let id = messageID
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.messageID == id { self?.message = nil }
        }
    }

    /// Runs AppleScript off the main thread. `completion` gets the output, or nil on failure.
    private func run(_ script: String, completion: @escaping (String?) -> Void) {
        queue.async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            var output: String?
            var denied = false
            do {
                try process.run()
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                if process.terminationStatus == 0 { output = String(decoding: data, as: UTF8.self) }
                denied = problem.contains("-1743")
            } catch {}
            DispatchQueue.main.async {
                if denied {
                    self?.permissionDenied = true
                } else if output != nil {
                    self?.permissionDenied = false
                }
                completion(output)
            }
        }
    }

    /// Opens System Settings at Privacy & Security ▸ Automation, where the switch lives.
    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Shows the permission notice in the snapshot tool.
    func previewPermissionDenied(_ denied: Bool) { permissionDenied = denied }

    /// Fills the dial with sample data for the snapshot tool. Touches no music app.
    func loadPreview(stations: [RadioStation], now: NowPlaying) {
        self.stations = stations
        self.now = now
        selected = 1
        tuned = stations.indices.contains(1) ? stations[1].name : nil
    }

    /// Keys while the radio is open. Returns true when the key was used.
    func handle(_ event: NSEvent, close: () -> Void) -> Bool {
        if event.modifierFlags.contains(.command) { return false }
        switch event.keyCode {
        case 123, 126: turn(-1)
        case 124, 125, 48: turn(1)
        case 36, 76: tuneIn()
        case 49: transport(.toggle)        // space
        case 45: transport(.next)          // N
        case 35: transport(.previous)      // P
        case 53: close()
        default: break
        }
        return true
    }
}

/// Little bars that bounce while music plays.
struct Equalizer: View {
    var playing: Bool
    var color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !playing)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let level = playing ? 0.35 + 0.65 * abs(sin(t * (3.1 + Double(i) * 1.3) + Double(i))) : 0.25
                    RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 2.5, height: 13 * level)
                }
            }
            .frame(height: 13, alignment: .bottom)
        }
    }
}

/// The radio button in the bottom strip: shows what is playing.
struct RadioButton: View {
    @ObservedObject var radio = RadioModel.shared
    var compact: Bool
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Equalizer(playing: radio.isPlaying, color: hovering ? Theme.background : Theme.yellow)
                if !compact {
                    Text(radio.now.line ?? "RADIO")
                        .font(Theme.mono(10, weight: .heavy)).tracking(radio.now.line == nil ? 1 : 0)
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: 150)
                }
            }
            .foregroundStyle(hovering ? Theme.background : Theme.yellow)
            .padding(.horizontal, 10).frame(height: 26)
            .background(Capsule().fill(hovering ? Theme.yellow : Color.clear))
            .overlay(Capsule().strokeBorder(Theme.yellow.opacity(0.85), lineWidth: 1.2))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .onHover { hovering = $0 }
        .help("Radio (⌘R)")
    }
}

/// Text that scrolls sideways when it is too long for its space.
struct Marquee: View {
    var text: String
    var size: CGFloat = 11
    var color: Color = Theme.text

    var body: some View {
        GeometryReader { geo in
            // Monospaced, so the width follows from the character count.
            let width = CGFloat(text.count) * size * 0.61
            if width <= geo.size.width {
                Text(text).font(Theme.mono(size, weight: .bold)).foregroundStyle(color).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
                    let lap = width + 60
                    let shift = CGFloat((timeline.date.timeIntervalSinceReferenceDate * 34).truncatingRemainder(dividingBy: Double(lap)))
                    HStack(spacing: 60) {
                        ForEach(0..<2, id: \.self) { _ in
                            Text(text).font(Theme.mono(size, weight: .bold)).foregroundStyle(color).lineLimit(1).fixedSize()
                        }
                    }
                    .offset(x: -shift)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                             .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
            }
        }
        .clipped()
    }
}

/// The now-playing line under the title strip: on-air light, station, scrolling
/// track, a moving spectrum, and small transport buttons.
struct RadioLine: View {
    @ObservedObject var radio = RadioModel.shared
    var openDial: () -> Void
    static let height: CGFloat = 30

    var body: some View {
        let playing = radio.isPlaying
        ZStack {
            Color(nsColor: NSColor(hex: 0x120828))
            // A spectrum running the whole width, behind everything.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { timeline in
                Canvas { context, size in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let count = Int(size.width / 6)
                    for i in 0..<count {
                        let x = Double(i)
                        let level = playing ? 0.18 + 0.82 * abs(sin(t * 2.3 + x * 0.37) * sin(t * 1.1 + x * 0.11) * cos(x * 0.05 - t * 0.6)) : 0.06
                        let h = size.height * 0.85 * level
                        let hue = Double(i) / Double(max(1, count))
                        context.fill(Path(CGRect(x: x * 6, y: size.height - h, width: 4, height: h)),
                                     with: .color((hue < 0.5 ? Theme.teal : Theme.pink).opacity(0.22)))
                    }
                }
            }
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Circle().fill(playing ? Theme.red : Theme.dim).frame(width: 7, height: 7).glow(playing ? Theme.red : .clear, radius: 4)
                        .modifier(Blink(active: playing))
                    Text(playing ? "ON AIR" : radio.now.state == .paused ? "PAUSED" : "OFF AIR")
                        .font(Theme.mono(9.5, weight: .heavy)).tracking(2).foregroundStyle(playing ? Theme.red : Theme.dim)
                }
                .fixedSize()
                if let station = radio.tuned {
                    Text(station.uppercased()).font(Theme.display(12)).tracking(1).foregroundStyle(Theme.yellow).lineLimit(1).fixedSize()
                }
                Equalizer(playing: playing, color: Theme.pink)
                Marquee(text: radio.now.line ?? "Nothing playing. Open the dial to tune in.", color: radio.now.line == nil ? Theme.dim : Theme.text)
                    .frame(height: 16)
                    .contentShape(Rectangle()).onTapGesture(perform: openDial)
                    .help("Open the radio dial (⌘R)")
                LineButton(glyph: "◂◂", help: "Previous") { radio.transport(.previous) }
                LineButton(glyph: playing ? "❚❚" : "▶", help: playing ? "Pause" : "Play") { radio.transport(.toggle) }
                LineButton(glyph: "▸▸", help: "Next") { radio.transport(.next) }
                if radio.permissionDenied {
                    Button(action: radio.openAutomationSettings) {
                        Text("ALLOW ↗").font(Theme.mono(9.5, weight: .heavy)).tracking(1).foregroundStyle(Theme.background)
                            .padding(.horizontal, 8).frame(height: 20).background(Capsule().fill(Theme.orange))
                    }
                    .buttonStyle(.plain).fixedSize()
                    .help("macOS is blocking control of the music player. Opens Privacy & Security ▸ Automation.")
                }
                LineButton(glyph: "◎", help: "Open the dial (⌘R)", action: openDial)
                LineButton(glyph: "✕", help: "Hide this line (⌘⇧R)") { radio.lineVisible = false }
            }
            .padding(.horizontal, 14)
            VStack { Spacer(); Rectangle().fill(Theme.yellow.opacity(0.45)).frame(height: 1) }
        }
        .frame(height: Self.height)
        .clipped()
    }
}

private struct Blink: ViewModifier {
    var active: Bool
    @State private var dim = false
    func body(content: Content) -> some View {
        content.opacity(active && dim ? 0.3 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { dim = true } }
    }
}

private struct LineButton: View {
    var glyph: String
    var help: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(glyph).font(Theme.mono(10, weight: .heavy)).foregroundStyle(hovering ? Theme.background : Theme.yellow)
                .frame(width: 26, height: 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Theme.yellow : Theme.yellow.opacity(0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
    }
}

/// The radio dial drawn over the dimmed terminal. The ring of stations turns under
/// a fixed needle like a tuner; a record spins in the middle while music plays,
/// ringed by a moving spectrum; tuning in throws a burst of static.
struct RadioView: View {
    @ObservedObject var radio = RadioModel.shared
    @ObservedObject var scores = SoundtrackStore.shared
    var close: () -> Void
    /// Degrees the station ring is turned, so the selected station sits under the needle.
    @State private var turn = 0.0
    @State private var staticUntil = Date.distantPast
    // Scratching: how far the record has been dragged round, and where the pointer last was.
    @State private var scratchTurn = 0.0
    @State private var scratchLast: (angle: Double, at: Date)?
    @State private var scratching = false
    @State private var scratchSound = ScratchSound()
    // Dragging the outer ring: how far it has been turned, and where the track was when it started.
    @State private var seekTurn = 0.0
    @State private var seekLast: Double?
    @State private var seekFrom: Double?

    private let inner: CGFloat = 104
    private let outer: CGFloat = 188
    private var size: CGFloat { (outer + 34) * 2 }

    /// How much to enlarge the dial so it fills the window it is in, leaving room for the buttons.
    static func dialScale(in space: CGSize, dial: CGFloat) -> CGFloat {
        let fit = min((space.height - 165) / dial, (space.width - 40) / dial)
        return min(2.6, max(0.55, fit))
    }

    var body: some View {
        GeometryReader { geo in content(scale: Self.dialScale(in: geo.size, dial: size), space: geo.size) }
    }

    private func content(scale: CGFloat, space: CGSize) -> some View {
        let stations = radio.stations
        let stats = scores.stats(for: radio.now)
        // Room beside the dial for the score sheets; in a narrow window they shrink to one line.
        let room = (space.width - size * scale) / 2
        return ZStack {
            Theme.background.opacity(0.9).contentShape(Rectangle()).onTapGesture(perform: close)
            Sunburst(playing: radio.isPlaying)
            if room >= 250 {
                HStack(alignment: .center, spacing: 0) {
                    TrackSheet(now: radio.now, stats: stats, award: stats.flatMap { scores.soundtrack.award(for: $0) })
                        .frame(width: min(310, room - 44))
                    Spacer(minLength: 0)
                    ChartSheet(soundtrack: scores.soundtrack, playing: stats?.id)
                        .frame(width: min(330, room - 44))
                }
                .padding(.horizontal, 22)
                .allowsHitTesting(false)
            }
            VStack(spacing: 10) {
                if radio.permissionDenied {
                    HStack(spacing: 12) {
                        Text("MACOS IS BLOCKING CONTROL OF \(radio.player.title)")
                            .font(Theme.mono(11, weight: .bold)).tracking(2).foregroundStyle(Theme.orange)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        BandButton(title: "OPEN AUTOMATION SETTINGS ↗", color: Theme.orange) { radio.openAutomationSettings() }
                            .help("Opens System Settings ▸ Privacy & Security ▸ Automation. Turn on \(radio.player == .spotify ? "Spotify" : "Music") under \(Brand.name), then try again.")
                    }
                    .padding(.horizontal, 20)
                } else {
                    Text(radio.message ?? "RADIO · \(radio.player.title)")
                        .font(Theme.mono(11, weight: .bold)).tracking(3)
                        .foregroundStyle(radio.message == nil ? Theme.text.opacity(0.85) : Theme.orange)
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 20)
                }
                if let duration = radio.now.duration {
                    // The clock: where the track is, or where a drag of the ring would land.
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        let at = seekFrom.map { Scratch.seek(from: $0, turn: seekTurn, duration: duration) } ?? radio.position(at: context.date) ?? 0
                        Text("\(NowPlaying.clock(at)) / \(NowPlaying.clock(duration))")
                            .font(Theme.mono(seekFrom == nil ? 11 : 15, weight: .heavy))
                            .foregroundStyle(seekFrom == nil ? Theme.text.opacity(0.85) : Theme.yellow)
                    }
                }
                if room < 250, let stats, stats.linesAdded + stats.toolCalls > 0 {
                    Text("On this track: \(Soundtrack.compact(stats.linesAdded)) lines written, \(formatCost(stats.costUSD)) spent, \(stats.toolCalls) tool calls")
                        .font(Theme.prose(12, bold: true)).foregroundStyle(Theme.yellow).lineLimit(1).minimumScaleFactor(0.7)
                }
                ZStack {
                    timeline
                    if stations.isEmpty {
                        Circle().strokeBorder(Theme.violet.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [6, 6]))
                            .frame(width: outer * 2, height: outer * 2)
                    }
                    ZStack {
                        ForEach(Array(stations.enumerated()), id: \.offset) { index, station in
                            slice(station, index: index, count: stations.count, selected: index == radio.selected)
                        }
                    }
                    .rotationEffect(.degrees(turn))
                    Spectrum(playing: radio.isPlaying, inner: inner - 26, outer: inner - 4)
                    Record(playing: radio.isPlaying && !scratching).frame(width: (inner - 30) * 2, height: (inner - 30) * 2)
                        .rotationEffect(.radians(scratchTurn))
                    if scratching {
                        let seconds = Scratch.seconds(forTurn: scratchTurn)
                        Text(String(format: "%@%.0fs", seconds < 0 ? "−" : "+", abs(seconds))).font(Theme.poster(30)).foregroundStyle(Theme.text)
                            .shadow(color: Theme.ink, radius: 0, x: 2, y: 2).allowsHitTesting(false)
                    } else {
                        nowPlaying.frame(width: (inner - 34) * 2, height: (inner - 34) * 2)
                    }
                    // The record itself is the scratch pad, once a track is loaded.
                    if radio.now.track != nil {
                        Circle().fill(Color.white.opacity(0.001)).frame(width: (inner - 30) * 2, height: (inner - 30) * 2)
                            .gesture(scratchGesture(radius: inner - 30))
                            .help("Drag the record round to scratch: clockwise skips ahead, anticlockwise goes back")
                            .accessibilityLabel("Record. Drag to scratch.")
                    }
                    needle
                    StaticBurst(until: staticUntil).frame(width: outer * 2, height: outer * 2).clipShape(Circle()).allowsHitTesting(false)
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
                .gesture(SpatialTapGesture().onEnded { tap in pick(at: tap.location, count: stations.count) })
                // Drawn at one size and enlarged as a whole, so taps still land on the right slice.
                .scaleEffect(scale)
                .frame(width: size * scale, height: size * scale)
                HStack(spacing: 10) {
                    BandButton(title: "◂◂", color: Theme.teal) { radio.transport(.previous) }
                    BandButton(title: radio.isPlaying ? "❚❚ PAUSE" : "▶ PLAY", color: Theme.yellow) { radio.transport(.toggle) }
                    BandButton(title: "▸▸", color: Theme.teal) { radio.transport(.next) }
                }
                HStack(spacing: 10) {
                    BandButton(title: "SWITCH TO \(radio.player == .spotify ? "APPLE MUSIC" : "SPOTIFY")", color: Theme.violet) { radio.switchPlayer() }
                    if radio.player == .spotify {
                        BandButton(title: "+ ADD COPIED LINK", color: Theme.pink) { radio.addFromClipboard() }
                        if !stations.isEmpty {
                            BandButton(title: "− REMOVE", color: Theme.orange) { radio.removeSelected() }
                        }
                    }
                    BandButton(title: radio.lineVisible ? "HIDE TOP LINE" : "SHOW TOP LINE", color: Theme.teal) { radio.lineVisible.toggle() }
                }
                Text("←→ DIAL     ⏎ TUNE IN     SPACE PLAY/PAUSE     N NEXT     P PREVIOUS     DRAG THE RING TO SEEK, THE RECORD TO SCRATCH     ESC CLOSE")
                    .font(Theme.mono(9.5, weight: .bold)).tracking(1).foregroundStyle(Theme.text.opacity(0.6))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear { turn = angle(for: radio.selected, count: stations.count) }
        .onChange(of: radio.selected) { old, new in
            // Turn the short way round, so the ring never spins back past every station.
            let count = max(1, stations.count)
            var step = (new - old) % count
            if step > count / 2 { step -= count }
            if step < -count / 2 { step += count }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.62)) { turn -= Double(step) * 360 / Double(count) }
        }
        .onChange(of: stations.count) { _, count in turn = angle(for: radio.selected, count: count) }
        .onChange(of: radio.tuneCount) { _, _ in staticUntil = Date().addingTimeInterval(0.55) }
    }

    private func angle(for index: Int, count: Int) -> Double {
        count > 0 ? -Double(index) * 360 / Double(count) : 0
    }

    /// A click on the ring: work out which station is there now that the ring has turned.
    private func pick(at point: CGPoint, count: Int) {
        let dx = point.x - size / 2, dy = point.y - size / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard count > 0, distance >= inner, distance <= outer + 16 else { return }
        let unturned = atan2(dx, -dy) - turn * .pi / 180
        radio.selected = CommandWheel.slice(dx: sin(unturned), dy: -cos(unturned), count: count)
        radio.tuneIn()
    }

    private func slice(_ station: RadioStation, index: Int, count: Int, selected: Bool) -> some View {
        let degrees = 360 / Double(count) * Double(index)
        let radians = (degrees - 90) * .pi / 180
        let push: CGFloat = selected ? 8 : 0
        let middle = (inner + outer) / 2 + push
        let sector = Sector(index: index, count: count, inner: inner + push, outer: outer + push)
        return ZStack {
            if selected {
                sector.fill(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .top, endPoint: .bottom))
                    .glow(Theme.orange, radius: 10)
            } else {
                sector.fill(Color(nsColor: NSColor(hex: 0x24134A)).opacity(0.94))
                sector.stroke(Theme.violet.opacity(0.55), lineWidth: 1)
            }
            // Labels are turned back by the ring's rotation so they always read upright.
            Text(station.name.uppercased()).font(Theme.display(11.5)).tracking(0.5)
                .foregroundStyle(selected ? Theme.background : Theme.text)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                .frame(maxWidth: count > 6 ? 66 : 84)
                .rotationEffect(.degrees(-turn))
                .offset(x: cos(radians) * middle, y: sin(radians) * middle)
        }
        .animation(.spring(duration: 0.25), value: selected)
    }

    /// The outer ring is the song: it turns once per track under the needle, the played part is
    /// lit, and dragging it round fast-forwards or rewinds.
    private var timeline: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let duration = radio.now.duration
            let live = radio.position(at: context.date)
            // While dragging, show where the track would land; otherwise where it is.
            let shown = seekFrom.flatMap { from in duration.map { Scratch.seek(from: from, turn: seekTurn, duration: $0) } } ?? live
            let progress = duration.flatMap { length in shown.map { $0 / length } } ?? 0
            ZStack {
                TunerScale(radius: outer + 24).rotationEffect(.degrees(duration == nil ? turn * 0.5 : progress * 360))
                if duration != nil {
                    // The played part runs clockwise from the needle to the mark where the song began.
                    Circle().trim(from: 0, to: max(0.002, progress))
                        .stroke(Theme.pink, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .frame(width: (outer + 30) * 2, height: (outer + 30) * 2).rotationEffect(.degrees(-90))
                    Circle().fill(Theme.yellow).frame(width: 9, height: 9).offset(y: -(outer + 30))
                        .rotationEffect(.degrees(progress * 360))
                    // Only the band where the ticks are takes the drag; the stations inside stay clickable.
                    Circle().fill(Color.white.opacity(0.001))
                        .frame(width: size, height: size)
                        .contentShape(RingBand(inner: outer + 9, outer: outer + 34), eoFill: true)
                        .gesture(seekGesture)
                        .help("Drag the ring round to fast-forward or rewind. One full turn is the whole song.")
                        .accessibilityLabel("Track timeline. Drag to seek.")
                }
            }
        }
    }

    private var seekGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { drag in
                let angle = Scratch.angle(x: drag.location.x, y: drag.location.y, centreX: size / 2, centreY: size / 2)
                guard let last = seekLast else {
                    seekLast = angle
                    seekTurn = 0
                    seekFrom = radio.position()
                    return
                }
                seekTurn += Scratch.turn(from: last, to: angle)
                seekLast = angle
            }
            .onEnded { _ in
                if let from = seekFrom, let duration = radio.now.duration, abs(seekTurn) > 0.01 {
                    radio.seek(to: Scratch.seek(from: from, turn: seekTurn, duration: duration))
                }
                seekLast = nil
                seekFrom = nil
                seekTurn = 0
            }
    }

    /// Dragging round the record's centre turns it, makes the scratch noise and, on release, moves the track.
    private func scratchGesture(radius: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { drag in
                let angle = Scratch.angle(x: drag.location.x, y: drag.location.y, centreX: radius, centreY: radius)
                let now = Date()
                guard let last = scratchLast else {
                    scratchLast = (angle, now)
                    scratchTurn = 0
                    scratching = true
                    scratchSound.start()
                    radio.scratchBegan()
                    return
                }
                let step = Scratch.turn(from: last.angle, to: angle)
                scratchTurn += step
                scratchSound.drag(speed: step / max(0.004, now.timeIntervalSince(last.at)))
                scratchLast = (angle, now)
            }
            .onEnded { _ in
                guard scratching else { return }
                radio.scratchEnded(seconds: Scratch.seconds(forTurn: scratchTurn))
                scratchSound.stop()
                scratchLast = nil
                scratching = false
                withAnimation(.easeOut(duration: 0.35)) { scratchTurn = 0 }
            }
    }

    /// The fixed pointer at the top that the ring turns under.
    private var needle: some View {
        VStack(spacing: 0) {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 22, y: 0)); p.addLine(to: CGPoint(x: 11, y: 20)); p.closeSubpath()
            }
            .fill(Theme.text).frame(width: 22, height: 20).glow(Theme.yellow, radius: 6)
            Spacer()
        }
        .frame(height: size)
        .allowsHitTesting(false)
    }

    private var nowPlaying: some View {
        VStack(spacing: 4) {
            if let track = radio.now.track {
                Text(track).font(Theme.mono(11, weight: .heavy)).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center).lineLimit(2).shadow(color: .black, radius: 3)
                if let artist = radio.now.artist {
                    Text(artist).font(Theme.mono(9, weight: .bold)).foregroundStyle(Theme.teal).lineLimit(1).shadow(color: .black, radius: 3)
                }
            } else if radio.stations.isEmpty {
                Text(radio.player == .spotify ? "NO STATIONS YET.\nCOPY A SPOTIFY PLAYLIST LINK, THEN ADD IT." : "NO PLAYLISTS FOUND")
                    .font(Theme.mono(8, weight: .bold)).foregroundStyle(Theme.text.opacity(0.85)).multilineTextAlignment(.center)
            } else {
                Text("NOTHING PLAYING").font(Theme.mono(9.5, weight: .bold)).foregroundStyle(Theme.text.opacity(0.7))
            }
        }
        .padding(.horizontal, 10)
        .allowsHitTesting(false)
    }
}

/// Slow rays behind the dial, a little faster while music plays.
private struct Sunburst: View {
    var playing: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let reach = max(size.width, size.height)
                let spin = t * (playing ? 0.10 : 0.03)
                for i in 0..<18 {
                    let a = spin + Double(i) * .pi / 9
                    let ray = Path { p in
                        p.move(to: centre)
                        p.addLine(to: CGPoint(x: centre.x + cos(a) * reach, y: centre.y + sin(a) * reach))
                        p.addLine(to: CGPoint(x: centre.x + cos(a + 0.085) * reach, y: centre.y + sin(a + 0.085) * reach))
                        p.closeSubpath()
                    }
                    context.fill(ray, with: .color((i % 2 == 0 ? Theme.pink : Theme.orange).opacity(playing ? 0.10 : 0.05)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The tuner's outer scale of tick marks.
/// The band between two circles, for hit-testing the ring alone.
private struct RingBand: Shape {
    var inner: CGFloat
    var outer: CGFloat

    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path(ellipseIn: CGRect(x: centre.x - outer, y: centre.y - outer, width: outer * 2, height: outer * 2))
        path.addEllipse(in: CGRect(x: centre.x - inner, y: centre.y - inner, width: inner * 2, height: inner * 2))
        return path
    }
}

private struct TunerScale: View {
    var radius: CGFloat
    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            for i in 0..<120 {
                let a = Double(i) / 120 * 2 * .pi
                let long = i % 5 == 0
                let from = radius - (long ? 12 : 6)
                context.stroke(Path { p in
                    p.move(to: CGPoint(x: centre.x + cos(a) * from, y: centre.y + sin(a) * from))
                    p.addLine(to: CGPoint(x: centre.x + cos(a) * radius, y: centre.y + sin(a) * radius))
                }, with: .color(long ? Theme.teal.opacity(0.9) : Theme.text.opacity(0.35)), lineWidth: long ? 1.6 : 1)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Bars radiating round the record, dancing while music plays. The motion is
/// decorative; Sundown cannot hear the music.
private struct Spectrum: View {
    var playing: Bool
    var inner: CGFloat
    var outer: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let bars = 56
                for i in 0..<bars {
                    let a = Double(i) / Double(bars) * 2 * .pi - .pi / 2
                    let x = Double(i)
                    let level = playing ? 0.2 + 0.8 * abs(sin(t * 3.1 + x * 0.9) * cos(t * 1.7 + x * 0.33)) : 0.12
                    let to = inner + (outer - inner) * level
                    context.stroke(Path { p in
                        p.move(to: CGPoint(x: centre.x + cos(a) * inner, y: centre.y + sin(a) * inner))
                        p.addLine(to: CGPoint(x: centre.x + cos(a) * to, y: centre.y + sin(a) * to))
                    }, with: .color(i % 2 == 0 ? Theme.teal : Theme.pink), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// A record that spins while music plays.
private struct Record: View {
    var playing: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playing)) { timeline in
            Canvas { context, size in
                let t = playing ? timeline.date.timeIntervalSinceReferenceDate : 0
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2
                context.fill(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)),
                             with: .color(Color(nsColor: NSColor(hex: 0x0B0619))))
                for i in 1..<7 {
                    let r = radius * (0.42 + 0.085 * Double(i))
                    context.stroke(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)),
                                   with: .color(Theme.violet.opacity(0.28)), lineWidth: 0.8)
                }
                // Two highlights sweep round with the spin, which is what makes it read as turning.
                var spun = context
                spun.translateBy(x: centre.x, y: centre.y)
                spun.rotate(by: .radians(t * 2.1))
                for flip in [0.0, Double.pi] {
                    spun.fill(Path { p in
                        p.move(to: .zero)
                        p.addArc(center: .zero, radius: radius, startAngle: .radians(flip - 0.22), endAngle: .radians(flip + 0.22), clockwise: false)
                        p.closeSubpath()
                    }, with: .color(Theme.text.opacity(0.07)))
                }
                let label = radius * 0.36
                spun.fill(Path(ellipseIn: CGRect(x: -label, y: -label, width: label * 2, height: label * 2)),
                          with: .linearGradient(Gradient(colors: [Theme.pink, Theme.orange]), startPoint: CGPoint(x: -label, y: -label), endPoint: CGPoint(x: label, y: label)))
                spun.fill(Path(CGRect(x: -label * 0.7, y: -1, width: label * 0.5, height: 2)), with: .color(Theme.background.opacity(0.6)))
                spun.fill(Path(ellipseIn: CGRect(x: -2.5, y: -2.5, width: 5, height: 5)), with: .color(Theme.background))
                context.stroke(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(Theme.yellow.opacity(0.85)), lineWidth: 1.5)
            }
        }
        .glow(Theme.yellow, radius: playing ? 6 : 2)
        .allowsHitTesting(false)
    }
}

/// A half-second of static across the dial when a station is tuned in.
private struct StaticBurst: View {
    var until: Date
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let left = until.timeIntervalSince(timeline.date)
            Canvas { context, size in
                guard left > 0 else { return }
                let strength = min(1, left / 0.55)
                var seed = UInt64(timeline.date.timeIntervalSinceReferenceDate * 1000)
                func next() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Double(seed >> 33) / Double(1 << 31)
                }
                for _ in 0..<70 {
                    let y = next() * size.height
                    let x = next() * size.width
                    context.fill(Path(CGRect(x: x, y: y, width: 20 + next() * 90, height: 1 + next() * 2.5)),
                                 with: .color((next() > 0.5 ? Theme.text : Theme.teal).opacity(0.55 * strength)))
                }
            }
        }
    }
}
