import XCTest
@testable import SundownCore

final class LauncherTests: XCTestCase {
    func testSettingsContainAllHooksAndStatusLine() throws {
        let path = "/Applications/My Apps/Sundown.app/Contents/MacOS/sundown-hook"
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Launcher.settingsJSON(hookPath: path)) as? [String: Any])
        let hooks = try XCTUnwrap(json["hooks"] as? [String: Any])
        XCTAssertEqual(Set(hooks.keys), ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                                         "Notification", "Stop", "StopFailure", "SubagentStart", "SubagentStop",
                                         "TaskCreated", "TaskCompleted"])
        for (_, value) in hooks {
            let groups = try XCTUnwrap(value as? [[String: Any]])
            let inner = try XCTUnwrap(groups.first?["hooks"] as? [[String: Any]])
            XCTAssertEqual(inner.first?["type"] as? String, "command")
            XCTAssertEqual(inner.first?["command"] as? String, "'\(path)'")
            XCTAssertEqual(inner.first?["timeout"] as? Int, 2)
        }
        let status = try XCTUnwrap(json["statusLine"] as? [String: Any])
        XCTAssertEqual(status["type"] as? String, "command")
        XCTAssertEqual(status["command"] as? String, "'\(path)' status")
    }

    func testOverrideIsTheOnlyCandidateTried() {
        // /usr/bin/true answers --version with success, so it stands in for a working Claude Code.
        XCTAssertEqual(Launcher.findClaude(candidates: [], override: "/usr/bin/true", onPath: { nil }), "/usr/bin/true")
        XCTAssertNil(Launcher.findClaude(candidates: ["/usr/bin/true"], override: "/nowhere/claude", onPath: { "/usr/bin/true" }))
        XCTAssertEqual(Launcher.findClaude(candidates: ["/usr/bin/true"], override: nil, onPath: { nil }), "/usr/bin/true")
    }

    func testShellQuote() {
        XCTAssertEqual(Launcher.shellQuote("/a b/c"), "'/a b/c'")
        XCTAssertEqual(Launcher.shellQuote("it's"), #"'it'\''s'"#)
    }

    func testCommand() {
        let fresh = Launcher.command(shell: "/bin/zsh", claude: "/x/claude", settingsPath: "/t/s.json", flags: [])
        XCTAssertEqual(fresh.executable, "/bin/zsh")
        XCTAssertEqual(fresh.args, ["-l", "-i", "-c", #"exec "$0" "$@""#, "/x/claude", "--settings", "/t/s.json"])
        let resumed = Launcher.command(shell: "/bin/zsh", claude: "/x/claude", settingsPath: "/t/s.json", flags: ["--model", "opus", "--continue"])
        XCTAssertEqual(Array(resumed.args.suffix(3)), ["--model", "opus", "--continue"])
        let plain = Launcher.command(shell: "/bin/zsh", claude: nil, settingsPath: "/t/s.json", flags: ["--continue"])
        XCTAssertEqual(plain.args, ["-l"])
    }

    func testFindClaudeSkipsMissingNonExecutableAndFailing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sd launcher \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func script(_ name: String, _ body: String, mode: Int) throws -> String {
            let url = dir.appendingPathComponent(name)
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            return url.path
        }
        let notExecutable = try script("plain", "exit 0", mode: 0o644)
        let failing = try script("broken", "echo 'native binary not installed' >&2; exit 1", mode: 0o755)
        let hanging = try script("hang", "sleep 30", mode: 0o755)
        let good = try script("good", "echo 2.1.0", mode: 0o755)
        // The login-shell lookup is switched off here: on a Mac with Claude Code installed it would
        // find the real one, and this test is about the listed candidates only.
        let found = Launcher.findClaude(candidates: ["/nonexistent/claude", notExecutable, failing, hanging, good], timeout: 1.5, onPath: { nil })
        XCTAssertEqual(found, good)
        XCTAssertNil(Launcher.findClaude(candidates: [notExecutable, failing], timeout: 1.5, onPath: { nil }))
    }

    func testShellAnswerIsReadForAnAbsolutePath() {
        XCTAssertEqual(Launcher.absolutePath(inShellOutput: "/Users/someone/.npm-global/bin/claude\n"), "/Users/someone/.npm-global/bin/claude")
        XCTAssertEqual(Launcher.absolutePath(inShellOutput: "Welcome back!\n/opt/tools/claude\n"), "/opt/tools/claude", "profile chatter is skipped")
        XCTAssertNil(Launcher.absolutePath(inShellOutput: "claude: aliased to npx claude\n"), "an alias is not a file to run")
        XCTAssertNil(Launcher.absolutePath(inShellOutput: ""))
    }

    func testClaudeOffTheUsualPathsIsFoundThroughTheShell() {
        XCTAssertNil(Launcher.findClaude(candidates: ["/nonexistent/claude"], onPath: { nil }))
        XCTAssertNil(Launcher.findClaude(candidates: [], onPath: { "/nonexistent/claude" }), "what the shell names must still run")
        XCTAssertEqual(Launcher.findClaude(candidates: [], onPath: { "/usr/bin/true" }), "/usr/bin/true")
    }
}
