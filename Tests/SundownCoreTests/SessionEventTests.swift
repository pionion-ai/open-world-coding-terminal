import XCTest
@testable import SundownCore

final class SessionEventTests: XCTestCase {
    private func parse(_ s: String) -> SessionEvent? { EventParser.parse(line: Data(s.utf8)) }

    func testHookNamesMapToEvents() {
        XCTAssertEqual(parse(#"{"hook_event_name":"SessionStart","source":"startup"}"#), .sessionStart)
        XCTAssertEqual(parse(#"{"hook_event_name":"UserPromptSubmit","prompt":"hi"}"#), .promptSubmitted)
        XCTAssertEqual(parse(#"{"hook_event_name":"PostToolUse","tool_name":"Read"}"#), .toolFinished)
        XCTAssertEqual(parse(#"{"hook_event_name":"Stop"}"#), .turnFinished)
        XCTAssertEqual(parse(#"{"hook_event_name":"SubagentStop"}"#), .agentFinished)
        XCTAssertEqual(parse(#"{"hook_event_name":"Notification","message":"Claude needs your permission"}"#),
                       .needsAttention(message: "Claude needs your permission"))
    }

    func testToolTargets() {
        XCTAssertEqual(
            parse(#"{"hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"/a/b/login.ts"}}"#),
            .toolStarted(kind: .edit, name: "Edit", target: "/a/b/login.ts"))
        let long = String(repeating: "x", count: 100)
        XCTAssertEqual(
            parse(#"{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"\#(long)"}}"#),
            .toolStarted(kind: .shell, name: "Bash", target: String(repeating: "x", count: 60)))
        XCTAssertEqual(
            parse(#"{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"npm test\nnpm run lint"}}"#),
            .toolStarted(kind: .shell, name: "Bash", target: "npm test"))
        XCTAssertEqual(
            parse(#"{"hook_event_name":"PreToolUse","tool_name":"WebSearch","tool_input":{"query":"swift pty"}}"#),
            .toolStarted(kind: .web, name: "WebSearch", target: "swift pty"))
        XCTAssertEqual(
            parse(#"{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"Find bug"}}"#),
            .toolStarted(kind: .agent, name: "Agent", target: "Find bug"))
        XCTAssertEqual(
            parse(#"{"hook_event_name":"PreToolUse","tool_name":"mcp__x__y"}"#),
            .toolStarted(kind: .other, name: "mcp__x__y", target: nil))
    }

    func testToolKinds() {
        XCTAssertEqual(ToolKind(toolName: "Read"), .read)
        XCTAssertEqual(ToolKind(toolName: "Grep"), .read)
        XCTAssertEqual(ToolKind(toolName: "Glob"), .read)
        XCTAssertEqual(ToolKind(toolName: "Write"), .edit)
        XCTAssertEqual(ToolKind(toolName: "NotebookEdit"), .edit)
        XCTAssertEqual(ToolKind(toolName: "WebFetch"), .web)
        XCTAssertEqual(ToolKind(toolName: "Task"), .agent)
    }

    func testGarbageIsIgnored() {
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("not json"))
        XCTAssertNil(parse("[1,2,3]"))
        XCTAssertNil(parse(#"{"hook_event_name":"SomethingNew"}"#))
        XCTAssertNil(parse(#"{"hook_event_name":42}"#))
        XCTAssertNil(parse(#"{"hook_event_name":"PreToolUse"}"#))
        XCTAssertNil(parse(#"{"unrelated":true}"#))
    }

    func testWrongFieldTypesDoNotCrash() {
        XCTAssertEqual(
            parse(#"{"hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":"oops"}"#),
            .toolStarted(kind: .edit, name: "Edit", target: nil))
        XCTAssertEqual(parse(#"{"hook_event_name":"Notification","message":7}"#), .needsAttention(message: ""))
    }

    func testStatus() {
        let full = #"{"sundown_status":{"model":{"display_name":"Fable 5.2"},"workspace":{"current_dir":"/p/app"},"cost":{"total_cost_usd":1.24},"context_window":{"used_percentage":42}}}"#
        XCTAssertEqual(parse(full), .status(StatusSnapshot(model: "Fable 5.2", costUSD: 1.24, contextFraction: 0.42, folder: "/p/app")))
        XCTAssertEqual(parse(#"{"sundown_status":{"model":{"display_name":"Opus"}}}"#),
                       .status(StatusSnapshot(model: "Opus", costUSD: nil, contextFraction: nil, folder: nil)))
        XCTAssertEqual(parse(#"{"sundown_status":{"context_window":{"used_percentage":null}}}"#),
                       .status(StatusSnapshot(model: nil, costUSD: nil, contextFraction: nil, folder: nil)))
        XCTAssertNil(parse(#"{"sundown_status":"nope"}"#))
    }

    func testStatusFallsBackToTokenCounts() {
        let s = #"{"sundown_status":{"context_window":{"context_window_size":200000,"current_usage":{"input_tokens":30000,"cache_creation_input_tokens":10000,"cache_read_input_tokens":10000,"output_tokens":999}}}}"#
        guard case .status(let snap)? = parse(s) else { return XCTFail() }
        XCTAssertEqual(snap.contextFraction ?? -1, 0.25, accuracy: 0.0001)
    }

    func testFractionIsClamped() {
        guard case .status(let snap)? = parse(#"{"sundown_status":{"context_window":{"used_percentage":140}}}"#) else { return XCTFail() }
        XCTAssertEqual(snap.contextFraction, 1.0)
    }

    func testUsageLimits() {
        let s = #"{"sundown_status":{"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},"seven_day":{"used_percentage":141}}}}"#
        guard case .status(let snap)? = parse(s) else { return XCTFail() }
        XCTAssertEqual(snap.fiveHour, UsageLimit(fraction: 0.235, resetsAt: Date(timeIntervalSince1970: 1_738_425_600)))
        XCTAssertEqual(snap.week, UsageLimit(fraction: 1.0, resetsAt: nil))
    }

    func testMissingOrMalformedLimitsAreNil() {
        for s in [#"{"sundown_status":{}}"#, #"{"sundown_status":{"rate_limits":"x"}}"#,
                  #"{"sundown_status":{"rate_limits":{"five_hour":{"used_percentage":null}}}}"#,
                  #"{"sundown_status":{"rate_limits":{"seven_day":{"resets_at":5}}}}"#] {
            guard case .status(let snap)? = parse(s) else { return XCTFail(s) }
            XCTAssertNil(snap.fiveHour, s)
            XCTAssertNil(snap.week, s)
        }
    }

    func testIdleReminderIsNotARequestForAttention() {
        XCTAssertNil(parse(#"{"hook_event_name":"Notification","notification_type":"idle_prompt","message":"Claude is waiting for your input"}"#))
        XCTAssertNil(parse(#"{"hook_event_name":"Notification","message":"Claude is waiting for your input"}"#))
        XCTAssertEqual(parse(#"{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash"}"#),
                       .needsAttention(message: "Claude needs your permission to use Bash"))
    }
}
