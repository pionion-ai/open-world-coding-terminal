import XCTest
@testable import SundownCore

final class LoadoutTests: XCTestCase {
    func testDefaultSendsNoFlags() {
        XCTAssertEqual(Loadout().flags(), [])
    }

    func testFlags() {
        let l = Loadout(model: .fable, effort: .xhigh, permissions: .acceptEdits, session: .continueLast)
        XCTAssertEqual(l.flags(), ["--model", "fable", "--effort", "xhigh", "--permission-mode", "acceptEdits", "--continue"])
        XCTAssertEqual(l.flags(session: .new), ["--model", "fable", "--effort", "xhigh", "--permission-mode", "acceptEdits"])
        XCTAssertEqual(Loadout(session: .pick).flags(), ["--resume"])
        XCTAssertEqual(Loadout(permissions: .manual).flags(), ["--permission-mode", "manual"])
    }

    func testMenuNeverOffersModesThatSkipPermissionChecks() {
        let offered = Loadout.Permissions.allCases.map(\.rawValue)
        XCTAssertFalse(offered.contains("bypassPermissions"))
        XCTAssertFalse(offered.contains("dontAsk"))
    }

    func testDecodingUnknownOrMissingValuesFallsBackToDefault() throws {
        let json = #"{"model":"gpt-9","effort":"high","permissions":"bypassPermissions"}"#
        let l = try JSONDecoder().decode(Loadout.self, from: Data(json.utf8))
        XCTAssertEqual(l, Loadout(model: .standard, effort: .high, permissions: .standard, session: .new))
    }

    func testStoreRoundTripPerFolder() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sd-loadouts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = LoadoutStore(file: file)
        let a = URL(fileURLWithPath: "/tmp/project a"), b = URL(fileURLWithPath: "/tmp/b")
        XCTAssertEqual(store.loadout(for: a), Loadout())
        store.save(Loadout(model: .opus, effort: .max), for: a)
        store.save(Loadout(permissions: .plan), for: b)
        let reopened = LoadoutStore(file: file)
        XCTAssertEqual(reopened.loadout(for: a), Loadout(model: .opus, effort: .max))
        XCTAssertEqual(reopened.loadout(for: URL(fileURLWithPath: "/tmp/project a/")), Loadout(model: .opus, effort: .max))
        XCTAssertEqual(reopened.loadout(for: b), Loadout(permissions: .plan))
        XCTAssertEqual(reopened.loadout(for: URL(fileURLWithPath: "/tmp/never")), Loadout())
    }

    func testStoreSurvivesCorruptFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sd-loadouts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("{{{ not json".utf8).write(to: file)
        let store = LoadoutStore(file: file)
        XCTAssertEqual(store.loadout(for: URL(fileURLWithPath: "/tmp/x")), Loadout())
        store.save(Loadout(model: .haiku), for: URL(fileURLWithPath: "/tmp/x"))
        XCTAssertEqual(LoadoutStore(file: file).loadout(for: URL(fileURLWithPath: "/tmp/x")), Loadout(model: .haiku))
    }

    // MARK: Menu

    func testStartMenuRowsAndNavigationWraps() {
        var menu = LoadoutMenu(mode: .start, loadout: Loadout())
        XCTAssertEqual(menu.rows, [.model, .effort, .permissions, .session, .action(.start), .action(.back)])
        XCTAssertEqual(menu.selectedRow, .model)
        menu.move(-1)
        XCTAssertEqual(menu.selectedRow, .action(.back))
        menu.move(1)
        XCTAssertEqual(menu.selectedRow, .model)
        menu.select(.effort)
        XCTAssertEqual(menu.selectedRow, .effort)
    }

    func testChangeCyclesValuesBothWays() {
        var menu = LoadoutMenu(mode: .start, loadout: Loadout())
        menu.change(1)
        XCTAssertEqual(menu.loadout.model, .fable)
        menu.change(-1); menu.change(-1)
        XCTAssertEqual(menu.loadout.model, .haiku)
        menu.select(.session)
        menu.change(-1)
        XCTAssertEqual(menu.loadout.session, .shell)
        menu.change(-1)
        XCTAssertEqual(menu.loadout.session, .pick)
        menu.select(.action(.start))
        let before = menu.loadout
        menu.change(1)
        XCTAssertEqual(menu.loadout, before)
    }

    func testReturnStartsFromAnyParameterRowInStartMode() {
        var menu = LoadoutMenu(mode: .start, loadout: Loadout())
        XCTAssertEqual(menu.activate(), .start)
        menu.select(.action(.back))
        XCTAssertEqual(menu.activate(), .back)
    }

    func testPauseMenu() {
        var menu = LoadoutMenu(mode: .pause, loadout: Loadout(session: .pick))
        XCTAssertEqual(menu.rows, [.model, .effort, .permissions, .action(.resume), .action(.restart),
                                   .action(.newSession), .action(.otherFolder)])
        XCTAssertEqual(menu.selectedRow, .action(.resume))
        XCTAssertEqual(menu.activate(), .resume)
        menu.select(.model)
        XCTAssertNil(menu.activate(), "Return on a parameter must not restart a running session")
        XCTAssertEqual(menu.loadout.model, .fable, "it steps the value instead")
    }

    func testFlagsPerAction() {
        let menu = LoadoutMenu(mode: .pause, loadout: Loadout(model: .sonnet, session: .pick))
        XCTAssertEqual(menu.flags(for: .restart), ["--model", "sonnet", "--continue"])
        XCTAssertEqual(menu.flags(for: .newSession), ["--model", "sonnet"])
        let start = LoadoutMenu(mode: .start, loadout: Loadout(model: .sonnet, session: .pick))
        XCTAssertEqual(start.flags(for: .start), ["--model", "sonnet", "--resume"])
        XCTAssertEqual(start.commandPreview, "claude --model sonnet --resume")
        XCTAssertEqual(LoadoutMenu(mode: .start, loadout: Loadout()).commandPreview, "claude")
    }

    func testEndedMenu() {
        let menu = LoadoutMenu(mode: .ended, loadout: Loadout())
        XCTAssertEqual(menu.rows, [.model, .effort, .permissions, .session, .action(.start), .action(.otherFolder)])
    }

    func testPlainShell() {
        let shell = Loadout(model: .opus, effort: .high, session: .shell)
        XCTAssertEqual(shell.flags(), ["--model", "opus", "--effort", "high"], "no conversation flag for a shell")
        var menu = LoadoutMenu(mode: .start, loadout: shell)
        XCTAssertTrue(menu.startsShell(for: .start))
        XCTAssertFalse(menu.startsShell(for: .restart))
        XCTAssertEqual(menu.commandPreview, "your login shell (no Claude)")
        XCTAssertFalse(menu.applies(.model))
        XCTAssertFalse(menu.applies(.effort))
        XCTAssertFalse(menu.applies(.permissions))
        XCTAssertTrue(menu.applies(.session))
        menu.select(.session)
        menu.change(1)
        XCTAssertEqual(menu.loadout.session, .new)
        XCTAssertTrue(menu.applies(.model))
        XCTAssertFalse(menu.startsShell(for: .start))
        let pause = LoadoutMenu(mode: .pause, loadout: shell)
        XCTAssertTrue(pause.applies(.model), "from a shell window the pause menu starts Claude, so its rows apply")
        XCTAssertEqual(pause.flags(for: .restart), ["--model", "opus", "--effort", "high", "--continue"])
        XCTAssertEqual(try JSONDecoder().decode(Loadout.self, from: JSONEncoder().encode(shell)), shell)
    }
}
