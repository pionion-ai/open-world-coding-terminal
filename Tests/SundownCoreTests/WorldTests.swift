import XCTest
@testable import SundownCore

final class WorldTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 5_000)

    private func events(_ object: [String: Any]) -> [WorldEvent] {
        WorldParser.parse(line: try! JSONSerialization.data(withJSONObject: object))
    }

    private func world(_ list: [WorldEvent], root: String = "/p/app") -> World {
        var w = World(projectRoot: root)
        for (i, e) in list.enumerated() { w.apply(e, now: t0.addingTimeInterval(Double(i))) }
        return w
    }

    // MARK: Parsing

    func testMissionComesFromThePromptsFirstLine() {
        XCTAssertEqual(events(["hook_event_name": "UserPromptSubmit", "prompt": "\n  fix the login bug  \nand add tests"]), [.mission("fix the login bug")])
        XCTAssertEqual(events(["hook_event_name": "UserPromptSubmit", "prompt": "/model opus"]), [])
        XCTAssertEqual(events(["hook_event_name": "UserPromptSubmit", "prompt": "   "]), [])
        let long = String(repeating: "a", count: 300)
        guard case .mission(let text)? = events(["hook_event_name": "UserPromptSubmit", "prompt": long]).first else { return XCTFail() }
        XCTAssertEqual(text.count, 140)
        XCTAssertTrue(text.hasSuffix("…"))
    }

    func testToolUseYieldsTrailAndFileTouch() {
        XCTAssertEqual(events(["hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": ["file_path": "/p/app/src/auth/login.ts"]]),
                       [.toolUsed(label: "Edit login.ts"), .fileTouched(path: "/p/app/src/auth/login.ts", kind: .edit)])
        XCTAssertEqual(events(["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "npm test"]]),
                       [.toolUsed(label: "Run npm test")])
        XCTAssertEqual(events(["hook_event_name": "PreToolUse", "tool_name": "Grep", "tool_input": ["pattern": "TODO", "path": "/p/app/src"]]),
                       [.toolUsed(label: "Read TODO")], "a search is not a visit to one file")
        XCTAssertEqual(events(["hook_event_name": "PreToolUse", "tool_name": "mcp__x__y"]), [.toolUsed(label: "mcp__x__y")])
        XCTAssertEqual(events(["hook_event_name": "PreToolUse", "tool_name": "Read", "tool_input": "oops"]), [.toolUsed(label: "Read")])
    }

    func testAgentLifecycleParsing() {
        XCTAssertEqual(events(["hook_event_name": "PreToolUse", "tool_name": "Agent", "tool_use_id": "tu1",
                               "tool_input": ["description": "Find the bug", "subagent_type": "Explore", "prompt": "long"]]),
                       [.toolUsed(label: "Dispatch Find the bug"), .agentStarted(id: "tu1", type: "Explore", task: "Find the bug")])
        XCTAssertEqual(events(["hook_event_name": "SubagentStart", "agent_id": "a9", "agent_type": "Explore"]),
                       [.agentIdentified(agentID: "a9", type: "Explore")])
        XCTAssertEqual(events(["hook_event_name": "SubagentStop", "agent_id": "a9", "agent_type": "Explore", "last_assistant_message": "Found it."]),
                       [.agentReported(agentID: "a9", type: "Explore", report: "Found it.")])
        XCTAssertEqual(events(["hook_event_name": "SubagentStop"]), [.agentReported(agentID: nil, type: nil, report: nil)])
        XCTAssertEqual(events(["hook_event_name": "SubagentStart"]), [])
    }

    func testTaskAndTodoParsing() {
        XCTAssertEqual(events(["hook_event_name": "TaskCreated", "task_id": "3", "task_subject": "Write tests"]), [.objectiveAdded(id: "3", title: "Write tests")])
        XCTAssertEqual(events(["hook_event_name": "TaskCreated", "task_id": 4, "task_subject": "Numeric id"]), [.objectiveAdded(id: "4", title: "Numeric id")])
        XCTAssertEqual(events(["hook_event_name": "TaskCreated", "task_id": "3"]), [])
        XCTAssertEqual(events(["hook_event_name": "TaskCompleted", "task_id": "3"]), [.objectiveUpdated(id: "3", status: .done, title: nil, removed: false)])
        let update = events(["hook_event_name": "PreToolUse", "tool_name": "TaskUpdate", "tool_input": ["taskId": "3", "status": "in_progress"]])
        XCTAssertEqual(update.last, .objectiveUpdated(id: "3", status: .active, title: nil, removed: false))
        let deleted = events(["hook_event_name": "PreToolUse", "tool_name": "TaskUpdate", "tool_input": ["taskId": "3", "status": "deleted"]])
        XCTAssertEqual(deleted.last, .objectiveUpdated(id: "3", status: nil, title: nil, removed: true))
        let todos = events(["hook_event_name": "PreToolUse", "tool_name": "TodoWrite", "tool_input": ["todos": [
            ["content": "One", "status": "completed"], ["content": "Two", "status": "in_progress"], ["status": "pending"], ["content": "Four", "status": "weird"]]]])
        XCTAssertEqual(todos.last, .objectivesReplaced([Objective(id: "1", title: "One", status: .done), Objective(id: "2", title: "Two", status: .active),
                                                         Objective(id: "4", title: "Four", status: .pending)]))
    }

    func testFailureParsing() {
        XCTAssertEqual(events(["hook_event_name": "PostToolUseFailure", "tool_name": "Bash", "error": "exit 1"]), [.toolFailed])
        XCTAssertEqual(events(["hook_event_name": "PostToolUseFailure", "tool_name": "Bash", "is_interrupt": true]), [], "the user pressing Esc is not a failure")
        XCTAssertEqual(events(["hook_event_name": "StopFailure", "error": "rate_limit", "error_details": "429 Too Many Requests"]),
                       [.turnFailed(reason: "Rate limit reached (429 Too Many Requests)")])
        XCTAssertEqual(events(["hook_event_name": "StopFailure", "error": "brand_new_kind"]), [.turnFailed(reason: "Something broke")])
        XCTAssertEqual(events(["hook_event_name": "Stop"]), [.turnFinished])
        XCTAssertEqual(events(["hook_event_name": "SessionStart", "source": "clear"]), [.cleared])
        XCTAssertEqual(events(["hook_event_name": "SessionStart", "source": "startup"]), [])
        XCTAssertEqual(WorldParser.parse(line: Data("garbage".utf8)), [])
        XCTAssertEqual(WorldParser.parse(line: Data("[]".utf8)), [])
    }

    func testFailedTurnEndsWorkingWithoutBanner() {
        var s = SessionState()
        s.apply(.promptSubmitted, now: t0)
        XCTAssertEqual(EventParser.parse(line: Data(#"{"hook_event_name":"StopFailure","error":"server_error"}"#.utf8)), .turnFailed)
        s.apply(.turnFailed, now: t0.addingTimeInterval(3))
        XCTAssertEqual(s.phase, .idle)
        XCTAssertEqual(s.bannerID, 0)
        XCTAssertEqual(EventParser.parse(line: Data(#"{"hook_event_name":"PostToolUseFailure","tool_name":"Bash"}"#.utf8)), .toolFinished)
    }

    // MARK: World

    func testMissionObjectivesAndTrail() {
        var w = world([.mission("Fix login"), .objectiveAdded(id: "1", title: "Find bug"), .objectiveAdded(id: "2", title: "Patch"),
                       .objectiveAdded(id: "1", title: "dup"), .objectiveUpdated(id: "1", status: .active, title: nil, removed: false),
                       .objectiveUpdated(id: "9", status: .done, title: nil, removed: false)])
        XCTAssertEqual(w.mission, "Fix login")
        XCTAssertEqual(w.objectives, [Objective(id: "1", title: "Find bug", status: .active), Objective(id: "2", title: "Patch", status: .pending)])
        for i in 0..<7 { w.apply(.toolUsed(label: "step \(i)"), now: t0) }
        XCTAssertEqual(w.trail, ["step 6", "step 5", "step 4", "step 3", "step 2"])
        XCTAssertEqual(w.toolCalls, 7)
        w.apply(.objectiveUpdated(id: "2", status: nil, title: nil, removed: true), now: t0)
        XCTAssertEqual(w.objectives.map(\.id), ["1"])
    }

    func testNewMissionClearsFinishedWorkButKeepsOpenObjectives() {
        var done = world([.mission("A"), .objectiveAdded(id: "1", title: "x"), .objectiveUpdated(id: "1", status: .done, title: nil, removed: false),
                          .toolUsed(label: "old")])
        done.apply(.mission("B"), now: t0)
        XCTAssertEqual(done.objectives, [])
        XCTAssertEqual(done.trail, [])
        var open = world([.mission("A"), .objectiveAdded(id: "1", title: "x")])
        open.apply(.mission("B"), now: t0)
        XCTAssertEqual(open.objectives.count, 1)
    }

    func testCrewMatchedByAgentID() {
        var w = world([.agentStarted(id: "tu1", type: "Explore", task: "Find bug"), .agentStarted(id: "tu2", type: "Explore", task: "Find tests"),
                       .agentIdentified(agentID: "a1", type: "Explore"), .agentIdentified(agentID: "a2", type: "Explore")])
        XCTAssertEqual(w.crew.map(\.agentID), ["a1", "a2"])
        XCTAssertEqual(w.activeCrew, 2)
        w.apply(.agentReported(agentID: "a2", type: "Explore", report: "Tests are in /t.\nMore detail."), now: t0.addingTimeInterval(60))
        XCTAssertEqual(w.crew.map(\.isOut), [true, false], "the second helper reported, not the first")
        XCTAssertEqual(w.lastCall, CrewCall(number: 1, memberID: "tu2", type: "Explore", task: "Find tests", report: "Tests are in /t.",
                                             detail: "Tests are in /t.\nMore detail."))
        w.apply(.agentReported(agentID: "a2", type: "Explore", report: "again"), now: t0)
        XCTAssertEqual(w.lastCall?.number, 1, "a repeated report from a finished helper is ignored")
        XCTAssertEqual(w.helpersUsed, 2)
    }

    func testCrewWithoutStartEventsFallsBackToTypeThenOrder() {
        var w = world([.agentStarted(id: "tu1", type: "Explore", task: "A"), .agentStarted(id: "tu2", type: "Plan", task: "B")])
        w.apply(.agentReported(agentID: "zz", type: "Plan", report: "planned"), now: t0)
        XCTAssertEqual(w.crew.map(\.isOut), [true, false])
        w.apply(.agentReported(agentID: nil, type: nil, report: "explored"), now: t0)
        XCTAssertEqual(w.activeCrew, 0)
        w.apply(.agentReported(agentID: nil, type: nil, report: "nobody"), now: t0)
        XCTAssertEqual(w.lastCall?.number, 2, "a report with nobody out is ignored")
    }

    func testHelperSeenOnlyByStartEventStillJoins() {
        let w = world([.agentIdentified(agentID: "a1", type: "Explore"), .agentIdentified(agentID: "a1", type: "Explore")])
        XCTAssertEqual(w.crew.count, 1)
        XCTAssertEqual(w.helpersUsed, 1)
    }

    func testLongReportIsShortened() {
        var w = world([.agentStarted(id: "t", type: "x", task: "y")])
        w.apply(.agentReported(agentID: nil, type: nil, report: String(repeating: "r", count: 500)), now: t0)
        XCTAssertEqual(w.lastCall?.report?.count, World.reportLimit)
    }

    func testMapDistricts() {
        let w = world([.fileTouched(path: "/p/app/src/auth/login.ts", kind: .read), .fileTouched(path: "/p/app/src/auth/login.ts", kind: .edit),
                       .fileTouched(path: "/p/app/src/b.ts", kind: .edit), .fileTouched(path: "/p/app/README.md", kind: .read),
                       .fileTouched(path: "tests/a.test.ts", kind: .read), .fileTouched(path: "/etc/hosts", kind: .read),
                       .fileTouched(path: "/p/application/x.ts", kind: .read), .fileTouched(path: "", kind: .read),
                       .fileTouched(path: "/p/app/src/c.ts", kind: .shell)], root: "/p/app/")
        XCTAssertEqual(w.districts.map(\.name), ["src", "(top level)", "tests", "elsewhere"])
        let src = w.districts[0]
        XCTAssertEqual(src.reads, 1)
        XCTAssertEqual(src.edits, 2)
        XCTAssertEqual(src.files, ["b.ts", "login.ts"])
        XCTAssertEqual(w.districts[3].visits, 2, "a sibling folder with a similar name is not inside the project")
        XCTAssertEqual(w.location, "elsewhere")
        XCTAssertEqual(w.filesEdited, 2)
    }

    func testDistrictKeepsOnlyRecentFiles() {
        let w = world((0..<9).map { .fileTouched(path: "/p/app/src/f\($0).ts", kind: .read) })
        XCTAssertEqual(w.districts[0].files, ["f8.ts", "f7.ts", "f6.ts", "f5.ts", "f4.ts"])
    }

    func testFailuresAndTotals() {
        var w = world([.toolFailed, .toolFailed, .turnFinished, .turnFailed(reason: "Rate limit reached")])
        XCTAssertEqual(w.stumbles, 2)
        XCTAssertEqual(w.turns, 1)
        XCTAssertEqual(w.lastWipeout, Wipeout(number: 1, reason: "Rate limit reached"))
        XCTAssertEqual(w.startedAt, t0)
        w.apply(.turnFailed(reason: "again"), now: t0)
        XCTAssertEqual(w.lastWipeout?.number, 2)
    }

    func testClearResetsMissionButKeepsTotalsAndMap() {
        var w = world([.mission("A"), .objectiveAdded(id: "1", title: "x"), .agentStarted(id: "t", type: "x", task: "y"),
                       .toolUsed(label: "s"), .fileTouched(path: "/p/app/a/b.ts", kind: .edit)])
        w.apply(.cleared, now: t0)
        XCTAssertNil(w.mission)
        XCTAssertEqual(w.objectives, [])
        XCTAssertEqual(w.crew, [])
        XCTAssertEqual(w.trail, [])
        XCTAssertEqual(w.toolCalls, 1)
        XCTAssertEqual(w.districts.count, 1)
    }

    func testCrewListIsCapped() {
        var w = World(projectRoot: "/p")
        for i in 0..<20 {
            w.apply(.agentStarted(id: "t\(i)", type: "x", task: "y"), now: t0)
            w.apply(.agentReported(agentID: nil, type: nil, report: "ok"), now: t0)
        }
        XCTAssertLessThanOrEqual(w.crew.count, World.crewLimit)
        XCTAssertEqual(w.helpersUsed, 20)
    }

    func testHandBackIsNotAMissionOrANewTurn() {
        let handBack = "<agent-message from=\"ad22\">\n[Subagent hand-back] ..."
        XCTAssertEqual(events(["hook_event_name": "UserPromptSubmit", "prompt": handBack]),
                       [.agentReturned(toolUseID: nil, agentID: "ad22", report: nil)], "it reports the helper back, and is never a mission")
        XCTAssertEqual(events(["hook_event_name": "UserPromptSubmit", "prompt": "<task-notification>x"]), [])
        let data = try! JSONSerialization.data(withJSONObject: ["hook_event_name": "UserPromptSubmit", "prompt": handBack])
        XCTAssertEqual(EventParser.parse(line: data), .agentFinished)
        var s = SessionState()
        s.apply(.promptSubmitted, now: t0)
        s.apply(.toolStarted(kind: .agent, name: "Agent", target: nil), now: t0)
        s.apply(.agentFinished, now: t0.addingTimeInterval(30))
        s.apply(.turnFinished, now: t0.addingTimeInterval(40))
        XCTAssertEqual(s.lastTurn?.seconds ?? 0, 40, accuracy: 0.01, "the turn is timed from the user's prompt")
        XCTAssertEqual(s.lastTurn?.toolCalls, 1)
    }

    func testPlumbingToolsAreHidden() {
        XCTAssertEqual(events(["hook_event_name": "PreToolUse", "tool_name": "SubagentHandback"]), [])
        XCTAssertNil(EventParser.parse(line: Data(#"{"hook_event_name":"PreToolUse","tool_name":"SubagentHandback"}"#.utf8)))
    }

    func testAgentAnswerArrivesWithTheToolResult() {
        let returned = events(["hook_event_name": "PostToolUse", "tool_name": "Agent", "tool_use_id": "tu1",
                               "tool_response": ["status": "completed", "agentId": "a1", "content": [["type": "text", "text": "There are 21 files."]]]])
        XCTAssertEqual(returned, [.agentReturned(toolUseID: "tu1", agentID: "a1", report: "There are 21 files.")])
        XCTAssertEqual(events(["hook_event_name": "PostToolUse", "tool_name": "Agent", "tool_use_id": "tu1",
                               "tool_response": ["status": "async_launched", "agentId": "a1"]]), [], "a background helper is still out")
        XCTAssertEqual(events(["hook_event_name": "PostToolUse", "tool_name": "Read"]), [])

        // Real order: the helper stops (no answer attached), then the tool result brings the answer.
        var w = world([.agentStarted(id: "tu1", type: "Explore", task: "Count files"), .agentIdentified(agentID: "a1", type: "Explore"),
                       .agentReported(agentID: "a1", type: "Explore", report: nil)])
        XCTAssertEqual(w.activeCrew, 0, "the helper is back")
        XCTAssertNil(w.lastCall, "but the phone waits for the answer before ringing")
        w.apply(returned[0], now: t0)
        XCTAssertEqual(w.lastCall?.number, 1)
        XCTAssertEqual(w.lastCall?.report, "There are 21 files.")
        XCTAssertEqual(w.crew[0].report, "There are 21 files.")

        // Without a stop event, the tool result alone brings the helper home.
        var alone = world([.agentStarted(id: "tu9", type: "Plan", task: "Plan it")])
        alone.apply(.agentReturned(toolUseID: "tu9", agentID: nil, report: "Done"), now: t0)
        XCTAssertEqual(alone.activeCrew, 0)
        XCTAssertEqual(alone.lastCall?.report, "Done")
    }

    func testRealAnswerComesFromHandbackFieldsNotThePointerText() {
        let pointer = "This agent's report was delivered to you as a message from \"a1\" (its SubagentHandback call). Read it there; it is not repeated here.\n"
        XCTAssertEqual(events(["hook_event_name": "PostToolUse", "tool_name": "Agent", "tool_use_id": "tu1",
                               "tool_response": ["status": "completed", "agentId": "a1", "content": [["type": "text", "text": pointer]]]]),
                       [.agentReturned(toolUseID: "tu1", agentID: "a1", report: nil)], "the pointer sentence is not an answer")
        XCTAssertEqual(events(["hook_event_name": "PostToolUse", "tool_name": "Agent", "tool_use_id": "tu1",
                               "tool_response": ["status": "completed", "agentId": "a1", "handbackReport": "21 Swift files.", "content": [["type": "text", "text": pointer]]]]),
                       [.agentReturned(toolUseID: "tu1", agentID: "a1", report: "21 Swift files.")])
        let message = "<agent-message from=\"a1\">\n[Subagent hand-back] The text below is the final report. The report follows:\n  There are 21 Swift files.\n  More detail.\n</agent-message>"
        XCTAssertEqual(events(["hook_event_name": "UserPromptSubmit", "prompt": message]),
                       [.agentReturned(toolUseID: nil, agentID: "a1", report: "There are 21 Swift files.\nMore detail.")])
        XCTAssertEqual(events(["hook_event_name": "UserPromptSubmit", "prompt": "<agent-message from=\"\">x"]), [])
    }

    func testPhoneRingsOncePerHelper() {
        // The order seen from a real session: stop (no answer), tool result (pointer only), then the hand-back with the answer.
        var w = world([.agentStarted(id: "tu1", type: "helper", task: "Read project README"), .agentIdentified(agentID: "a1", type: "helper"),
                       .agentReported(agentID: "a1", type: "helper", report: nil)])
        XCTAssertNil(w.lastCall)
        w.apply(.agentReturned(toolUseID: "tu1", agentID: "a1", report: nil), now: t0)
        XCTAssertEqual(w.lastCall?.number, 1, "with no answer anywhere, the phone still rings once")
        w.apply(.agentReturned(toolUseID: nil, agentID: "a1", report: "The README covers build steps."), now: t0)
        XCTAssertEqual(w.lastCall?.number, 1, "no second ring")
        XCTAssertEqual(w.crew[0].report, "The README covers build steps.")
        XCTAssertEqual(w.lastCall?.report, "The README covers build steps.", "the answer reaches the call already showing")
        w.apply(.agentReturned(toolUseID: nil, agentID: "a1", report: nil), now: t0)
        XCTAssertEqual(w.crew[0].report, "The README covers build steps.", "a later event without an answer does not erase it")
        var long = world([.agentStarted(id: "t", type: "x", task: "y")])
        long.apply(.agentReported(agentID: nil, type: nil, report: String(repeating: "line of text\n", count: 400)), now: t0)
        XCTAssertEqual(long.lastCall?.detail?.count, World.detailLimit)
    }
}
