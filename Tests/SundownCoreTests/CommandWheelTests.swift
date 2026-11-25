import XCTest
@testable import SundownCore

final class CommandWheelTests: XCTestCase {
    func testLocalCommandsDoNotCountAsPrompts() {
        func parse(_ prompt: String) -> SessionEvent? {
            let data = try! JSONSerialization.data(withJSONObject: ["hook_event_name": "UserPromptSubmit", "prompt": prompt])
            return EventParser.parse(line: data)
        }
        XCTAssertEqual(parse("/model"), .localCommand)
        XCTAssertEqual(parse("/model opus"), .localCommand)
        XCTAssertEqual(parse("  /clear  "), .localCommand)
        XCTAssertEqual(parse("/effort high"), .localCommand)
        XCTAssertEqual(parse("/code-review"), .promptSubmitted, "custom commands start a real turn")
        XCTAssertEqual(parse("/modelx"), .promptSubmitted)
        XCTAssertEqual(parse("fix /model handling"), .promptSubmitted)
        XCTAssertEqual(parse("/"), .promptSubmitted)
        XCTAssertEqual(EventParser.parse(line: Data(#"{"hook_event_name":"UserPromptSubmit"}"#.utf8)), .promptSubmitted)
    }

    func testLocalCommandLeavesPhaseAlone() {
        let t0 = Date(timeIntervalSince1970: 0)
        var s = SessionState()
        s.apply(.localCommand, now: t0)
        XCTAssertEqual(s.phase, .idle, "it proves Claude is there, so no longer NO SIGNAL")
        s.apply(.promptSubmitted, now: t0)
        s.apply(.localCommand, now: t0)
        XCTAssertEqual(s.phase, .working)
        s.apply(.turnFinished, now: t0.addingTimeInterval(45))
        XCTAssertEqual(s.bannerID, 1)
        s.apply(.localCommand, now: t0)
        XCTAssertEqual(s.phase, .idle)
        s.apply(.turnFinished, now: t0)
        XCTAssertEqual(s.bannerID, 1, "no banner for a command that started no turn")
        s.apply(.needsAttention(message: ""), now: t0)
        s.apply(.localCommand, now: t0)
        XCTAssertEqual(s.phase, .idle)
    }

    func testRootRing() {
        let wheel = CommandWheel(custom: [])
        XCTAssertEqual(wheel.items.map(\.title), ["MODEL", "EFFORT", "MODE", "COMPACT", "CLEAR", "RESUME", "CONTEXT"])
        XCTAssertEqual(CommandWheel(custom: ["deploy"]).items.last?.title, "MINE")
        XCTAssertEqual(wheel.depth, 1)
    }

    func testRotateWrapsAndActivateEntersRing() {
        var wheel = CommandWheel(custom: [])
        wheel.rotate(-1)
        XCTAssertEqual(wheel.selectedItem.title, "CONTEXT")
        wheel.rotate(1)
        XCTAssertEqual(wheel.selectedItem.title, "MODEL")
        XCTAssertNil(wheel.activate())
        XCTAssertEqual(wheel.depth, 2)
        XCTAssertEqual(wheel.items.map(\.title), ["FABLE", "OPUS", "SONNET", "HAIKU", "DEFAULT"])
        wheel.rotate(1)
        XCTAssertEqual(wheel.activate(), .type("/model opus"))
        XCTAssertTrue(wheel.back())
        XCTAssertEqual(wheel.depth, 1)
        XCTAssertEqual(wheel.selectedItem.title, "MODEL", "going back lands on the slice you came from")
        XCTAssertFalse(wheel.back(), "back at the root means close")
    }

    func testClearNeedsConfirmationAndCancelIsDefault() {
        var wheel = CommandWheel(custom: [])
        wheel.select(wheel.items.firstIndex { $0.title == "CLEAR" }!)
        XCTAssertNil(wheel.activate())
        XCTAssertEqual(wheel.selectedItem.title, "KEEP IT")
        XCTAssertEqual(wheel.activate(), .dismiss)
        var again = CommandWheel(custom: [])
        again.select(again.items.firstIndex { $0.title == "CLEAR" }!)
        _ = again.activate()
        again.rotate(1)
        XCTAssertEqual(again.activate(), .type("/clear"))
    }

    func testModeSendsShiftTabAndEffortLevels() {
        var wheel = CommandWheel(custom: [])
        wheel.select(2)
        XCTAssertEqual(wheel.activate(), .keys("\u{1B}[Z"))
        wheel.select(1)
        _ = wheel.activate()
        XCTAssertEqual(wheel.items.map(\.title), ["LOW", "MEDIUM", "HIGH", "XHIGH", "MAX"])
        wheel.select(2)
        XCTAssertEqual(wheel.activate(), .type("/effort high"))
    }

    func testCustomCommands() {
        var wheel = CommandWheel(custom: ["deploy", "sdd-plan"])
        wheel.select(wheel.items.count - 1)
        _ = wheel.activate()
        XCTAssertEqual(wheel.items.map(\.title), ["/deploy", "/sdd-plan"])
        XCTAssertEqual(wheel.activate(), .type("/deploy"))
    }

    func testSelectIgnoresOutOfRange() {
        var wheel = CommandWheel(custom: [])
        wheel.select(99)
        XCTAssertEqual(wheel.selected, 0)
        wheel.select(-1)
        XCTAssertEqual(wheel.selected, 0)
    }

    func testSliceForAngle() {
        // Slice 0 is centred straight up; slices run clockwise. Screen coordinates: y grows downward.
        XCTAssertEqual(CommandWheel.slice(dx: 0, dy: -10, count: 4), 0)
        XCTAssertEqual(CommandWheel.slice(dx: 10, dy: 0, count: 4), 1)
        XCTAssertEqual(CommandWheel.slice(dx: 0, dy: 10, count: 4), 2)
        XCTAssertEqual(CommandWheel.slice(dx: -10, dy: 0, count: 4), 3)
        XCTAssertEqual(CommandWheel.slice(dx: -1, dy: -10, count: 4), 0, "just left of straight up is still slice 0")
        XCTAssertEqual(CommandWheel.slice(dx: 10, dy: -9, count: 8), 1)
        XCTAssertEqual(CommandWheel.slice(dx: 3, dy: 4, count: 1), 0)
    }

    func testDiscoverCustomCommands() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sd-cmds-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("proj"), home = root.appendingPathComponent("home")
        func touch(_ path: String, in base: URL) throws {
            let url = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        try touch(".claude/commands/deploy.md", in: project)
        try touch(".claude/commands/notes.txt", in: project)
        try touch(".claude/skills/sdd-plan/SKILL.md", in: project)
        try touch(".claude/skills/empty-dir/readme.md", in: project)
        try touch(".claude/commands/standup.md", in: home)
        try touch(".claude/commands/deploy.md", in: home)
        try touch(".claude/commands/bad name.md", in: home)
        XCTAssertEqual(CustomCommands.discover(project: project, home: home), ["deploy", "sdd-plan", "standup"])
        XCTAssertEqual(CustomCommands.discover(project: root.appendingPathComponent("nope"), home: root.appendingPathComponent("nope2")), [])
    }

    func testDiscoverCapsTheList() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sd-cmds-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent(".claude/commands")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<30 { try Data().write(to: dir.appendingPathComponent(String(format: "c%02d.md", i))) }
        let found = CustomCommands.discover(project: root, home: root.appendingPathComponent("none"))
        XCTAssertEqual(found.count, CustomCommands.limit)
        XCTAssertEqual(found.first, "c00")
    }
}
