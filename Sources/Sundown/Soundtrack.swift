import AppKit
import SwiftUI
import SundownCore

/// Per-song work stats, shared by every window and kept in the app's support folder.
final class SoundtrackStore: ObservableObject {
    static let shared = SoundtrackStore(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Sundown/soundtrack.json"))

    @Published private(set) var soundtrack: Soundtrack
    private let file: URL?
    private var unsaved = false
    private var clock: Timer?
    static let beat: TimeInterval = 5

    /// `file` nil keeps everything in memory (still images).
    init(file: URL?, soundtrack: Soundtrack = Soundtrack()) {
        self.file = file
        self.soundtrack = soundtrack
        guard let file else { return }
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Soundtrack.self, from: data) {
            self.soundtrack = saved
        }
        // Writes changes out every few seconds. Listening time is not counted here: the radio
        // credits it from the player's own position each time it reads it (`heard`).
        clock = Timer.scheduledTimer(withTimeInterval: Self.beat, repeats: true) { [weak self] _ in self?.saveIfNeeded() }
    }

    /// Adds to the totals of the song playing right now. Does nothing when the radio is silent.
    func credit(_ change: (inout TrackStats) -> Void) {
        let now = RadioModel.shared.now
        guard now.state == .playing, let title = now.track, !title.isEmpty else { return }
        soundtrack.credit(title: title, artist: now.artist, now: Date(), change)
        unsaved = true
    }

    /// Credits listening time to a song, from two readings of the player.
    func heard(_ seconds: TimeInterval, of now: NowPlaying) {
        guard seconds > 0, let title = now.track, !title.isEmpty else { return }
        soundtrack.credit(title: title, artist: now.artist, now: Date()) { $0.seconds += seconds }
        unsaved = true
    }

    func stats(for now: NowPlaying) -> TrackStats? {
        now.track.flatMap { soundtrack.stats(title: $0, artist: now.artist) }
    }

    func saveIfNeeded() {
        guard unsaved, let file else { return }
        unsaved = false
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(soundtrack).write(to: file, options: .atomic)
        } catch {
            NSLog("Sundown: could not save the soundtrack: \(error)")
        }
    }
}

/// "On this track": what got done while the current song has been playing.
struct TrackSheet: View {
    var now: NowPlaying
    var stats: TrackStats?
    var award: String?

    private static let plate = Color(nsColor: NSColor(hex: 0x1A0D38))

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("on this track").font(Theme.script(21)).foregroundStyle(Theme.yellow)
            if let title = now.track {
                Text(title.uppercased()).font(Theme.poster(25)).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                if let artist = now.artist {
                    Text(artist).font(Theme.prose(13, bold: true)).foregroundStyle(Theme.teal).lineLimit(1)
                }
                if let stats, stats.linesAdded + stats.toolCalls > 0 || stats.costUSD > 0 {
                    Rectangle().fill(Theme.pink).frame(height: 2.5).padding(.vertical, 2)
                    HStack(alignment: .top, spacing: 0) {
                        figure("\(Soundtrack.compact(stats.linesAdded))", "lines written", Theme.pink)
                        figure(formatCost(stats.costUSD), "spent", Theme.yellow)
                    }
                    HStack(alignment: .top, spacing: 0) {
                        figure("\(Soundtrack.compact(stats.toolCalls))", "tool calls", Theme.teal)
                        figure(formatDuration(stats.seconds), "played", Theme.violet)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if stats.outputTokens > 0 { line("\(Soundtrack.compact(stats.outputTokens)) tokens written by Claude") }
                        if stats.linesRemoved > 0 { line("\(Soundtrack.compact(stats.linesRemoved)) lines removed") }
                        if stats.moves > 0 { line("\(stats.moves) command\(stats.moves == 1 ? "" : "s") fired") }
                        if let pace = stats.linesPerMinute, pace >= 0.1 { line(String(format: "%.1f lines a minute", pace)) }
                    }
                    if let award {
                        Text(award).font(Theme.prose(12.5, bold: true)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).frame(height: 26)
                            .sticker(Slip(lean: 7), fill: Theme.yellow, shadow: Theme.pink, depth: 3)
                            .rotationEffect(.degrees(-2)).padding(.top, 4)
                    }
                } else {
                    Text("Nothing on the scoreboard for this one yet. Get Claude working while it plays.")
                        .font(Theme.prose(12.5, italic: true)).foregroundStyle(Theme.text.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Play something. The radio keeps score for every song: lines written, money spent, tool calls.")
                    .font(Theme.prose(12.5, italic: true)).foregroundStyle(Theme.text.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Rectangle().fill(Self.plate.opacity(0.94)))
        .overlay(Rectangle().stroke(Theme.violet.opacity(0.8), lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }

    private func figure(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: -2) {
            Text(value).font(Theme.poster(31)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(label).font(Theme.prose(11)).foregroundStyle(Theme.text.opacity(0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(Theme.prose(11.5)).foregroundStyle(Theme.text.opacity(0.8))
    }
}

/// "The charts": the songs most code has been written to.
struct ChartSheet: View {
    var soundtrack: Soundtrack
    var playing: String?

    private static let plate = Color(nsColor: NSColor(hex: 0x1A0D38))

    var body: some View {
        let byLines = soundtrack.chart(by: .lines, limit: 6)
        let rows = byLines.isEmpty ? soundtrack.chart(by: .time, limit: 6) : byLines
        let top = Double(rows.first.map { byLines.isEmpty ? Int($0.seconds) : $0.linesAdded } ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            Text("the charts").font(Theme.script(21)).foregroundStyle(Theme.yellow)
            Text(byLines.isEmpty ? "MOST PLAYED" : "WHAT YOU SHIP TO").font(Theme.poster(25)).foregroundStyle(Theme.text)
            Rectangle().fill(Theme.teal).frame(height: 2.5).padding(.vertical, 2)
            if rows.isEmpty {
                Text("Empty for now. Songs climb the chart by how much code gets written while they play.")
                    .font(Theme.prose(12.5, italic: true)).foregroundStyle(Theme.text.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, track in
                let value = byLines.isEmpty ? Int(track.seconds) : track.linesAdded
                let current = track.id == playing
                HStack(alignment: .top, spacing: 9) {
                    Text("\(index + 1)").font(Theme.poster(22)).foregroundStyle(index == 0 ? Theme.yellow : Theme.text.opacity(0.6))
                        .frame(width: 18, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(track.title).font(Theme.prose(12.5, bold: true)).foregroundStyle(current ? Theme.yellow : Theme.text).lineLimit(1)
                            if let artist = track.artist {
                                Text(artist).font(Theme.prose(10.5)).foregroundStyle(Theme.text.opacity(0.6)).lineLimit(1)
                            }
                        }
                        HStack(spacing: 7) {
                            GeometryReader { geo in
                                Rectangle().fill(index == 0 ? Theme.pink : Theme.pink.opacity(0.6))
                                    .frame(width: max(3, geo.size.width * Double(value) / max(1, top)))
                            }
                            .frame(height: 7)
                            Text(byLines.isEmpty ? formatDuration(track.seconds) : "\(Soundtrack.compact(value)) lines")
                                .font(Theme.mono(10, weight: .heavy)).foregroundStyle(Theme.text.opacity(0.85)).fixedSize()
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Rectangle().fill(Self.plate.opacity(0.94)))
        .overlay(Rectangle().stroke(Theme.violet.opacity(0.8), lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }
}
