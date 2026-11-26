import Foundation
import SundownCore

/// What one Sundown window shows. Views observe it; the window controller updates it.
final class SessionModel: ObservableObject {
    enum Ended: Equatable { case exited(Int32?) }

    @Published var state = SessionState()
    /// Mission, crew, map and session totals.
    @Published var world: World
    /// The helper call the phone is showing.
    @Published var phone: CrewCall?
    /// Calls waiting behind the one on the phone, oldest first.
    @Published var waitingCalls: [CrewCall] = []
    /// The user accepted the call and is reading the helper's report.
    @Published var phoneAnswered = false
    /// The phone is tucked away as a small tab; calls keep queuing behind it.
    @Published var phoneMinimized = false
    static let waitingLimit = 20
    /// The phone stays out of the way of the menus and when the HUD is hidden.
    var phoneShown: Bool { phone != nil && hudVisible && !overlayOpen && gameOver == nil }
    /// One of the full-window menus is open.
    var overlayOpen: Bool { menu != nil || wheel != nil || radioOpen || stash != nil || trip != nil || mcp != nil }
    /// The MCP servers panel, when it is open over this window.
    @Published var mcp: MCPModel?
    /// The trip visualiser, when it is running over this window.
    @Published var trip: TripSession?
    /// Skip and lock for the running trip.
    var tripControl = TripControl()
    @Published var wipeout: Wipeout?
    @Published var gameOver: GameOverStats?
    /// Whether the user wants the intel sidebar; it still hides in narrow windows.
    @Published var intelWanted = Prefs.intelVisible
    @Published var windowWidth: CGFloat = 1240
    @Published var stumbleUntil: Date?
    @Published var hudVisible = true
    @Published var columns = 120
    @Published var banner: TurnSummary?
    @Published var ended: Ended?
    @Published var plainShell = false
    /// The Loadout menu, when it is open over this window.
    @Published var menu: LoadoutMenuModel?
    /// The command wheel, when it is open over this window.
    @Published var wheel: WheelModel?
    /// The radio dial is open over this window.
    @Published var radioOpen = false
    /// A wheel pick waiting for Claude to finish its turn, as shown to the user.
    @Published var queued: String?
    /// What the queued pick is waiting for, when it is not simply the end of the turn.
    @Published var queuedNote: String?
    /// The Stash, when it is open over this window.
    @Published var stash: StashModel?
    /// The tip-off showing in the bottom strip.
    @Published var tip: ActiveTip?
    /// The celebration playing over the terminal.
    @Published var celebration: ActiveCelebration?
    /// A short refusal ("Works while Claude is running something") shown in the bottom strip.
    @Published var notice: String?
    /// The weapons this session's Stash and tips know, with the user's own commands.
    @Published var weapons: [Weapon] = Arsenal.catalogue
    /// The Game Over card should mention /insights.
    @Published var insightsNudge = false
    /// The mascot hops until this moment, to acknowledge a wheel pick.
    @Published var hopUntil: Date?
    let folder: URL

    init(folder: URL) {
        self.folder = folder
        self.world = World(projectRoot: folder.standardizedFileURL.path)
    }

    static let intelMinimumWindow: CGFloat = 900
    var intelShown: Bool { intelWanted && hudVisible && windowWidth >= Self.intelMinimumWindow }
    /// The bottom strip spells out its button titles only when there is room.
    var roomyBand: Bool { windowWidth >= 1280 }
    /// The person chose the slim bottom strip.
    @Published var bandCompact = Prefs.compactBand
    /// The tall strip with big labelled buttons; narrow windows always get the slim one.
    var bigBand: Bool { !bandCompact && windowWidth >= 1100 && ended == nil }
    var bandHeight: CGFloat { bigBand ? JobBand.tallHeight : JobBand.height }

    /// Narrow windows drop the radar and the model name.
    var compact: Bool { columns < 90 }
}

/// Decides which window, if any, is showing the intro card right now.
final class IntroGate: ObservableObject {
    static let shared = IntroGate()
    /// The illustrated splash runs longer than the plain title card.
    static var duration: TimeInterval { Art.splashSlides.map { SplashView.total(slides: $0.count) } ?? 2.5 }

    @Published private(set) var owner: ObjectIdentifier?
    private var pending = Prefs.playIntro

    /// The first caller after launch gets the intro; it ends by itself after `duration`.
    func claim(for object: AnyObject) {
        guard pending else { return }
        pending = false
        let id = ObjectIdentifier(object)
        owner = id
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) { [weak self] in
            if self?.owner == id { self?.dismiss() }
        }
    }

    func dismiss() { owner = nil }
    var isShowing: Bool { owner != nil }
}

func formatCost(_ value: Double) -> String { String(format: "$%.2f", value) }

func formatDuration(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded()))
    return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
                         : String(format: "%d:%02d", total / 60, total % 60)
}
