import XCTest
@testable import SundownCore

final class MCPTests: XCTestCase {
    private let sample = """
    Checking MCP server health…

    claude.ai Google Drive: https://example.com/mcp - ✔ Connected
    claude.ai Atlassian: https://example.org/v1/mcp - ! Needs authentication
    claude.ai Shop: https://shop.example/mcp - ✘ Failed to connect — HTTP 502: Error POSTing to endpoint: {"type":"x - y"}
    plugin:context7:context7: https://ctx.example/mcp (HTTP) - ! Needs authentication
    files: npx -y @scope/server-files /Users/me/My Folder - ✔ Connected
    waiting: node ./server.js - ⏸ Pending approval
    """

    func testParsesTheListClaudeCodePrints() {
        let servers = MCP.parse(sample)
        XCTAssertEqual(servers.map(\.name), ["claude.ai Google Drive", "claude.ai Atlassian", "claude.ai Shop", "plugin:context7:context7", "files", "waiting"])
        XCTAssertEqual(servers[0].status, .connected)
        XCTAssertEqual(servers[0].source, .connector)
        XCTAssertEqual(servers[0].shortName, "Google Drive")
        XCTAssertEqual(servers[1].status, .needsSignIn)
        guard case .failed(let reason) = servers[2].status else { return XCTFail("should have failed") }
        XCTAssertTrue(reason.hasPrefix("HTTP 502"), reason)
        XCTAssertEqual(servers[2].target, "https://shop.example/mcp", "a dash inside the reason does not move the split")
        XCTAssertEqual(servers[3].source, .plugin)
        XCTAssertEqual(servers[3].transport, "HTTP")
        XCTAssertEqual(servers[3].target, "https://ctx.example/mcp")
        XCTAssertEqual(servers[3].shortName, "context7")
        XCTAssertEqual(servers[4].source, .yours)
        XCTAssertEqual(servers[4].target, "npx -y @scope/server-files /Users/me/My Folder")
        XCTAssertEqual(servers[5].status, .pending)
        XCTAssertTrue(MCP.parse("No MCP servers configured. Use `claude mcp add` to add a server.").isEmpty)
    }

    func testTroubleLine() {
        XCTAssertEqual(MCP.trouble(in: MCP.parse(sample)), "MCP servers: 1 failed, 2 need sign-in")
        XCTAssertNil(MCP.trouble(in: MCP.parse("a: cmd - ✔ Connected\nb: cmd - ⏸ Pending approval")))
        XCTAssertEqual(MCP.trouble(in: MCP.parse("a: https://x.example - ! Needs authentication")), "MCP servers: 1 needs sign-in")
    }

    func testCommandLinesAreSplitLikeAShell() {
        XCTAssertEqual(MCP.words("npx -y @scope/server"), ["npx", "-y", "@scope/server"])
        XCTAssertEqual(MCP.words(#"node "./my server.js" --root '/tmp/a b' x\ y"#), ["node", "./my server.js", "--root", "/tmp/a b", "x y"])
        XCTAssertEqual(MCP.words(#"cmd "" tail"#), ["cmd", "", "tail"], "an empty quoted word is kept")
        XCTAssertEqual(MCP.words("   "), [])
    }

    func testAddArguments() {
        XCTAssertEqual(MCP.addArguments(name: "files", transport: .stdio, target: "npx -y server --flag", scope: .local, extras: ["API_KEY=abc", " "]),
                       ["mcp", "add", "--scope", "local", "-e", "API_KEY=abc", "files", "--", "npx", "-y", "server", "--flag"])
        XCTAssertEqual(MCP.addArguments(name: "sentry", transport: .http, target: " https://mcp.example/mcp ", scope: .user, extras: ["Authorization: Bearer x"]),
                       ["mcp", "add", "--scope", "user", "--transport", "http", "--header", "Authorization: Bearer x", "sentry", "https://mcp.example/mcp"])
        XCTAssertEqual(MCP.removeArguments(name: "files"), ["mcp", "remove", "files"])
    }

    func testFormProblems() {
        XCTAssertNil(MCP.problem(name: "files", transport: .stdio, target: "npx server", extras: ["A=1"]))
        XCTAssertNil(MCP.problem(name: "sentry", transport: .http, target: "https://mcp.example/mcp", extras: []))
        XCTAssertNotNil(MCP.problem(name: "my server", transport: .stdio, target: "npx", extras: []), "no spaces in a name")
        XCTAssertNotNil(MCP.problem(name: "", transport: .stdio, target: "npx", extras: []))
        XCTAssertNotNil(MCP.problem(name: "x", transport: .stdio, target: "  ", extras: []))
        XCTAssertNotNil(MCP.problem(name: "x", transport: .http, target: "mcp.example/mcp", extras: []), "an address needs its scheme")
        XCTAssertNotNil(MCP.problem(name: "x", transport: .stdio, target: "npx", extras: ["NOT AN ENV"]))
        XCTAssertNotNil(MCP.problem(name: "x", transport: .sse, target: "https://a.example", extras: ["no-colon"]))
        XCTAssertTrue(MCP.validName("my_server-2"))
        XCTAssertFalse(MCP.validName("café"))
    }
}
