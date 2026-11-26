import XCTest
@testable import SundownCore

final class SessionStateTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000)

    func testStartsWithNoSignal() {
        let s = SessionState()
        XCTAssertEqual(s.phase, .noSignal)
        XCTAssertEqual(s.job, "NO SIGNAL")
        XCTAssertEqual(s.heat, 0)
        XCTAssertNil(s.costUSD)
    }

    func testStatusAloneKeepsNoSignalButShowsFigures() {
        var s = SessionState()
        s.apply(.status(StatusSnapshot(model: "Fable 5.2", costUSD: 0.5, contextFraction: nil, folder: nil)), now: t0)
        XCTAssertEqual(s.phase, .noSignal)
        XCTAssertEqual(s.model, "Fable 5.2")
        XCTAssertEqual(s.costUSD, 0.5)
        XCTAssertEqual(s.heat, 0)
        s.apply(.sessionStart, now: t0)
        XCTAssertEqual(s.phase, .idle)
        XCTAssertEqual(s.job, "IDLE")
    }

    func testStatusWithoutFiguresKeepsLastGoodOnes() {
        var s = SessionState()
        s.apply(.status(StatusSnapshot(model: "Opus", costUSD: 2, contextFraction: 0.5)), now: t0)
        s.apply(.status(StatusSnapshot()), now: t0)
        XCTAssertEqual(s.model, "Opus")
        XCTAssertEqual(s.costUSD, 2)
        XCTAssertEqual(s.heat, 2)
    }

    func testTurnSummary() {
        var s = SessionState()
        s.apply(.sessionStart, now: t0)
        s.apply(.status(StatusSnapshot(costUSD: 1.00)), now: t0)
        s.apply(.promptSubmitted, now: t0)
        XCTAssertEqual(s.phase, .working)
        XCTAssertEqual(s.job, "THINKING")
        s.apply(.toolStarted(kind: .edit, name: "Edit", target: "/a/login.ts"), now: t0.addingTimeInterval(2))
        XCTAssertEqual(s.job, "EDITING  /a/login.ts")
        XCTAssertEqual(s.blips.count, 1)
        XCTAssertEqual(s.blips[0].kind, .edit)
        s.apply(.toolFinished, now: t0.addingTimeInterval(3))
        XCTAssertEqual(s.job, "THINKING")
        s.apply(.status(StatusSnapshot(costUSD: 1.25)), now: t0.addingTimeInterval(4))
        let before = s.bannerID
        s.apply(.turnFinished, now: t0.addingTimeInterval(42))
        XCTAssertEqual(s.phase, .idle)
        XCTAssertEqual(s.job, "IDLE")
        XCTAssertEqual(s.bannerID, before + 1)
        XCTAssertEqual(s.lastTurn?.toolCalls, 1)
        XCTAssertEqual(s.lastTurn?.seconds ?? 0, 42, accuracy: 0.001)
        XCTAssertEqual(s.lastTurn?.costUSD ?? 0, 0.25, accuracy: 0.0001)
    }

    func testTurnFinishedWithoutPromptShowsNoBanner() {
        var s = SessionState()
        s.apply(.sessionStart, now: t0)
        s.apply(.turnFinished, now: t0)
        XCTAssertEqual(s.bannerID, 0)
        XCTAssertNil(s.lastTurn)
    }

    func testTurnCostIsNilWhenCostUnknown() {
        var s = SessionState()
        s.apply(.promptSubmitted, now: t0)
        s.apply(.turnFinished, now: t0.addingTimeInterval(1))
        XCTAssertNotNil(s.lastTurn)
        XCTAssertNil(s.lastTurn?.costUSD)
    }

    func testJobWords() {
        var s = SessionState()
        s.apply(.promptSubmitted, now: t0)
        s.apply(.toolStarted(kind: .read, name: "Read", target: "a.txt"), now: t0)
        XCTAssertEqual(s.job, "READING  a.txt")
        s.apply(.toolStarted(kind: .shell, name: "Bash", target: "npm test"), now: t0)
        XCTAssertEqual(s.job, "RUNNING  npm test")
        s.apply(.toolStarted(kind: .web, name: "WebFetch", target: "https://x.y"), now: t0)
        XCTAssertEqual(s.job, "BROWSING  https://x.y")
        s.apply(.toolStarted(kind: .agent, name: "Agent", target: "Find bug"), now: t0)
        XCTAssertEqual(s.job, "DISPATCHING  Find bug")
        s.apply(.toolStarted(kind: .other, name: "mcp__x__y", target: nil), now: t0)
        XCTAssertEqual(s.job, "WORKING  mcp__x__y")
    }

    func testHeatThresholds() {
        func heat(_ f: Double) -> Int {
            var s = SessionState()
            s.apply(.status(StatusSnapshot(contextFraction: f)), now: t0)
            return s.heat
        }
        XCTAssertEqual(heat(0), 0)
        XCTAssertEqual(heat(0.19), 0)
        XCTAssertEqual(heat(0.20), 1)
        XCTAssertEqual(heat(0.59), 2)
        XCTAssertEqual(heat(0.60), 3)
        XCTAssertEqual(heat(0.99), 4)
        XCTAssertEqual(heat(1.0), 5)
    }

    func testBlipsArePruned() {
        var s = SessionState()
        s.apply(.promptSubmitted, now: t0)
        s.apply(.toolStarted(kind: .read, name: "Read", target: nil), now: t0)
        s.apply(.toolStarted(kind: .read, name: "Read", target: nil), now: t0.addingTimeInterval(10))
        XCTAssertNotEqual(s.blips[0].id, s.blips[1].id)
        s.prune(now: t0.addingTimeInterval(19))
        XCTAssertEqual(s.blips.count, 2)
        s.prune(now: t0.addingTimeInterval(21))
        XCTAssertEqual(s.blips.count, 1)
        s.prune(now: t0.addingTimeInterval(31))
        XCTAssertTrue(s.blips.isEmpty)
    }

    func testWaitingOnUserAndClearing() {
        var s = SessionState()
        s.apply(.promptSubmitted, now: t0)
        s.apply(.needsAttention(message: "Claude needs your permission to use Bash"), now: t0)
        XCTAssertEqual(s.phase, .waitingOnUser)
        XCTAssertEqual(s.job, "YOUR MOVE  Claude needs your permission to use Bash")
        s.apply(.toolFinished, now: t0)
        XCTAssertEqual(s.phase, .working)
        s.apply(.needsAttention(message: ""), now: t0)
        XCTAssertEqual(s.job, "YOUR MOVE")
        s.apply(.promptSubmitted, now: t0)
        XCTAssertEqual(s.phase, .working)
    }

    func testAttentionWhileIdleReturnsToIdleNotWorking() {
        var s = SessionState()
        s.apply(.sessionStart, now: t0)
        s.apply(.needsAttention(message: "Claude needs your permission to use Edit"), now: t0)
        XCTAssertEqual(s.phase, .waitingOnUser)
        s.apply(.promptSubmitted, now: t0)
        XCTAssertEqual(s.phase, .working)
    }

    func testActivityFollowsWhatClaudeIsDoing() {
        var s = SessionState()
        XCTAssertEqual(s.activity, .noSignal)
        s.apply(.sessionStart, now: t0)
        XCTAssertEqual(s.activity, .idle)
        s.apply(.promptSubmitted, now: t0)
        XCTAssertEqual(s.activity, .thinking)
        s.apply(.toolStarted(kind: .web, name: "WebFetch", target: nil), now: t0)
        XCTAssertEqual(s.activity, .tool(.web))
        s.apply(.needsAttention(message: ""), now: t0)
        XCTAssertEqual(s.activity, .waiting)
        s.apply(.toolFinished, now: t0)
        XCTAssertEqual(s.activity, .thinking)
        s.apply(.toolStarted(kind: .edit, name: "Edit", target: nil), now: t0)
        s.apply(.turnFinished, now: t0)
        XCTAssertEqual(s.activity, .idle)
        s.apply(.promptSubmitted, now: t0)
        XCTAssertEqual(s.activity, .thinking, "a new turn must not replay the last turn's tool")
    }

    func testUsageLimitsAreKeptUntilReplaced() {
        var s = SessionState()
        XCTAssertNil(s.fiveHour)
        let reset = Date(timeIntervalSince1970: 1_738_425_600)
        s.apply(.status(StatusSnapshot(fiveHour: UsageLimit(fraction: 0.235, resetsAt: reset), week: UsageLimit(fraction: 0.412))), now: t0)
        s.apply(.status(StatusSnapshot(costUSD: 1)), now: t0)
        XCTAssertEqual(s.fiveHour, UsageLimit(fraction: 0.235, resetsAt: reset))
        XCTAssertEqual(s.week, UsageLimit(fraction: 0.412))
    }

    func testBannerOnlyAfterLongTurns() {
        var s = SessionState()
        s.apply(.promptSubmitted, now: t0)
        s.apply(.turnFinished, now: t0.addingTimeInterval(29.9))
        XCTAssertEqual(s.bannerID, 0, "a quick turn finishes quietly")
        XCTAssertNotNil(s.lastTurn, "but is still recorded")
        s.apply(.promptSubmitted, now: t0)
        s.apply(.turnFinished, now: t0.addingTimeInterval(30))
        XCTAssertEqual(s.bannerID, 1)
    }

    func testUsageLimitsRememberWhenTheyWereReported() {
        var state = SessionState()
        let t0 = Date(timeIntervalSince1970: 5000)
        state.apply(.status(StatusSnapshot(costUSD: 1)), now: t0)
        XCTAssertNil(state.limitsAt, "a status without limits is not a limits report")
        state.apply(.status(StatusSnapshot(fiveHour: UsageLimit(fraction: 0.54))), now: t0.addingTimeInterval(10))
        XCTAssertEqual(state.limitsAt, t0.addingTimeInterval(10))
        state.apply(.status(StatusSnapshot(costUSD: 2)), now: t0.addingTimeInterval(900))
        XCTAssertEqual(state.limitsAt, t0.addingTimeInterval(10), "the figure is still as old as its last report")
        XCTAssertEqual(state.fiveHour?.fraction, 0.54)
    }

    func testAHelperFinishingAfterTheTurnLeavesClaudeIdle() {
        var state = SessionState()
        let t0 = Date(timeIntervalSince1970: 9000)
        state.apply(.sessionStart, now: t0)
        state.apply(.promptSubmitted, now: t0)
        state.apply(.toolStarted(kind: .agent, name: "Agent", target: "Course status"), now: t0)
        state.apply(.turnFinished, now: t0.addingTimeInterval(5))
        XCTAssertEqual(state.phase, .idle)
        // The background helper finishes 39 seconds later; nothing else will arrive.
        state.apply(.agentFinished, now: t0.addingTimeInterval(44))
        XCTAssertEqual(state.phase, .idle, "a late helper must not leave the strip on THINKING")
        XCTAssertEqual(state.job, "IDLE")
        state.apply(.toolFinished, now: t0.addingTimeInterval(45))
        XCTAssertEqual(state.phase, .idle, "nor a background command finishing late")
    }

    func testAHandBackWhileIdleIsATurnOfItsOwn() {
        var state = SessionState()
        let t0 = Date(timeIntervalSince1970: 9000)
        state.apply(.sessionStart, now: t0)
        state.apply(.handedBack, now: t0.addingTimeInterval(10))
        XCTAssertEqual(state.phase, .working, "Claude is answering the helper's report")
        XCTAssertEqual(state.job, "THINKING")
        state.apply(.turnFinished, now: t0.addingTimeInterval(22))
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.lastTurn?.seconds ?? 0, 12, accuracy: 0.01, "timed from the hand-back, not from an older prompt")
    }

    func testAToolFinishingAfterPermissionGoesBackToWork() {
        var state = SessionState()
        let t0 = Date(timeIntervalSince1970: 9000)
        state.apply(.promptSubmitted, now: t0)
        state.apply(.needsAttention(message: "Claude needs your permission to use Bash"), now: t0)
        XCTAssertEqual(state.phase, .waitingOnUser)
        state.apply(.toolFinished, now: t0.addingTimeInterval(3))
        XCTAssertEqual(state.phase, .working)
    }
}
