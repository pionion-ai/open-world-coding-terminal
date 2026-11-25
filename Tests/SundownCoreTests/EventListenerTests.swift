import XCTest
@testable import SundownCore

final class EventListenerTests: XCTestCase {
    private var socketPath = ""
    private var hookURL: URL {
        // Built products sit next to the test bundle.
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("sundown-hook")
    }

    override func setUp() {
        socketPath = "/tmp/sd-test-\(getpid())-\(UInt32.random(in: 0..<999_999)).sock"
    }

    private func sendRaw(_ bytes: String) {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(socketPath.utf8)) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let ok = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(ok, 0)
        _ = bytes.withCString { write(fd, $0, strlen($0)) }
        close(fd)
    }

    private func collect(count: Int, _ body: () throws -> Void) rethrows -> [String] {
        let queue = DispatchQueue(label: "test.delivery")
        var lines: [String] = []
        let done = expectation(description: "lines")
        done.expectedFulfillmentCount = count
        let listener = EventListener(socketPath: socketPath, deliveryQueue: queue) { data in
            lines.append(String(decoding: data, as: UTF8.self))
            done.fulfill()
        }
        XCTAssertNoThrow(try listener.start())
        defer { listener.stop() }
        try body()
        wait(for: [done], timeout: 5)
        return queue.sync { lines }
    }

    func testTwoLinesOnOneConnection() {
        let lines = collect(count: 2) { sendRaw("{\"a\":1}\n{\"b\":2}\n") }
        XCTAssertEqual(lines, ["{\"a\":1}", "{\"b\":2}"])
    }

    func testGarbageConnectionDoesNotStopLaterOnes() {
        let lines = collect(count: 2) {
            sendRaw("\u{01}\u{02}garbage with no newline")
            Thread.sleep(forTimeInterval: 0.2)
            sendRaw("{\"hook_event_name\":\"Stop\"}\n")
        }
        XCTAssertEqual(lines.count, 2)
        XCTAssertNil(EventParser.parse(line: Data(lines[0].utf8)))
        XCTAssertEqual(EventParser.parse(line: Data(lines[1].utf8)), .turnFinished)
    }

    func testPathTooLongThrows() {
        let listener = EventListener(socketPath: "/tmp/" + String(repeating: "x", count: 200)) { _ in }
        XCTAssertThrowsError(try listener.start()) { XCTAssertEqual($0 as? EventListener.ListenerError, .pathTooLong) }
    }

    func testStopRemovesSocketFile() throws {
        let listener = EventListener(socketPath: socketPath) { _ in }
        try listener.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))
        listener.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
    }

    // The real helper, end to end.
    private func runHook(args: [String], stdin: String, socket: String?) throws -> (status: Int32, stdout: String) {
        let process = Process()
        process.executableURL = hookURL
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["SUNDOWN_SOCKET"] = socket
        process.environment = env
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        input.fileHandleForWriting.closeFile()
        let out = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: out, as: UTF8.self))
    }

    func testHookHelperForwardsMultiLineHookJSONAsOneLine() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: hookURL.path), "sundown-hook not built")
        let lines = try collect(count: 1) {
            let result = try runHook(args: [], stdin: "{\n  \"hook_event_name\": \"PreToolUse\",\n  \"tool_name\": \"Read\",\n  \"tool_input\": {\"file_path\": \"/a b/c.txt\"}\n}\n", socket: socketPath)
            XCTAssertEqual(result.status, 0)
            XCTAssertEqual(result.stdout, "")
        }
        XCTAssertEqual(EventParser.parse(line: Data(lines[0].utf8)), .toolStarted(kind: .read, name: "Read", target: "/a b/c.txt"))
    }

    func testHookHelperStatusMode() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: hookURL.path), "sundown-hook not built")
        let lines = try collect(count: 1) {
            let result = try runHook(args: ["status"], stdin: #"{"model":{"display_name":"Fable 5.2"},"workspace":{"current_dir":"/p/my app"},"cost":{"total_cost_usd":0.5}}"#, socket: socketPath)
            XCTAssertEqual(result.status, 0)
            XCTAssertEqual(result.stdout, "\u{1B}[2mmy app\u{1B}[0m\n")
        }
        XCTAssertEqual(EventParser.parse(line: Data(lines[0].utf8)),
                       .status(StatusSnapshot(model: "Fable 5.2", costUSD: 0.5, contextFraction: nil, folder: "/p/my app")))
    }

    func testHookHelperExitsZeroWithNoListenerOrNoSocket() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: hookURL.path), "sundown-hook not built")
        XCTAssertEqual(try runHook(args: [], stdin: "{}", socket: "/tmp/sd-nobody-home.sock").status, 0)
        XCTAssertEqual(try runHook(args: [], stdin: "{}", socket: nil).status, 0)
        XCTAssertEqual(try runHook(args: ["status"], stdin: "not json", socket: nil).status, 0)
    }
}
