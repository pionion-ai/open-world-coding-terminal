import Foundation

/// One MCP server as Claude Code reports it.
public struct MCPServer: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable {
        case connected
        case needsSignIn
        /// Could not connect; the text is Claude Code's reason, when it gave one.
        case failed(String)
        /// A project server waiting for the person's approval.
        case pending
        case unknown(String)
    }

    /// Who the server belongs to, which decides what can be done with it here.
    public enum Source: Equatable, Sendable {
        /// Added with `claude mcp add`: can be removed here.
        case yours
        /// Comes with a plugin: managed by the plugin.
        case plugin
        /// A claude.ai connector: managed on claude.ai.
        case connector
    }

    public var name: String
    /// The command or address.
    public var target: String
    public var transport: String?
    public var status: Status
    public var source: Source

    public var id: String { name }

    /// The name without the "claude.ai " or "plugin:x:" that says where it comes from.
    public var shortName: String {
        switch source {
        case .connector: return String(name.dropFirst("claude.ai ".count))
        case .plugin: return name.split(separator: ":").last.map(String.init) ?? name
        case .yours: return name
        }
    }

    public var needsAttention: Bool {
        switch status {
        case .connected, .pending: return false
        default: return true
        }
    }
}

/// Reading `claude mcp list`, and building the commands that change the list.
public enum MCP {
    public enum Transport: String, CaseIterable, Sendable { case stdio, http, sse }
    public enum Scope: String, CaseIterable, Sendable {
        case local, user, project

        public var title: String {
            switch self {
            case .local: return "This folder, only me"
            case .user: return "All my projects"
            case .project: return "This project, shared"
            }
        }
    }

    /// Parses the output of `claude mcp list`. Lines that are not servers are skipped.
    public static func parse(_ output: String) -> [MCPServer] {
        output.split(whereSeparator: \.isNewline).compactMap { server(from: String($0)) }
    }

    static func server(from line: String) -> MCPServer? {
        // "<name>: <target> [(HTTP)] - <mark> <status>"
        guard let nameEnd = line.range(of: ": ") else { return nil }
        let rest = nameEnd.upperBound..<line.endIndex
        // The status begins at the first dash that is followed by one of Claude Code's marks; a failure's
        // reason can hold dashes of its own. Without a mark, take the last dash.
        let marked = ["✔", "!", "✘", "⏸"].compactMap { line.range(of: " - \($0)", range: rest) }.min { $0.lowerBound < $1.lowerBound }
        guard let found = marked ?? line.range(of: " - ", options: .backwards, range: rest) else { return nil }
        let statusStart = found.lowerBound..<line.index(found.lowerBound, offsetBy: 3)
        let name = String(line[..<nameEnd.lowerBound]).trimmingCharacters(in: .whitespaces)
        var target = String(line[nameEnd.upperBound..<statusStart.lowerBound]).trimmingCharacters(in: .whitespaces)
        let statusText = String(line[statusStart.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !statusText.isEmpty else { return nil }
        var transport: String?
        for kind in ["HTTP", "SSE", "stdio", "WebSocket"] where target.hasSuffix(" (\(kind))") {
            transport = kind
            target = String(target.dropLast(kind.count + 3))
        }
        let source: MCPServer.Source = name.hasPrefix("claude.ai ") ? .connector : (name.hasPrefix("plugin:") ? .plugin : .yours)
        return MCPServer(name: name, target: target, transport: transport, status: status(from: statusText), source: source)
    }

    static func status(from text: String) -> MCPServer.Status {
        let lower = text.lowercased()
        if lower.contains("connected") && !lower.contains("failed") { return .connected }
        if lower.contains("needs authentication") { return .needsSignIn }
        if lower.contains("pending approval") { return .pending }
        if lower.contains("failed") {
            // "✘ Failed to connect — HTTP 502: …": keep what follows the dash as the reason.
            let reason = text.range(of: "—").map { String(text[$0.upperBound...]) } ?? ""
            return .failed(World.oneLine(reason.trimmingCharacters(in: .whitespaces), limit: 160))
        }
        return .unknown(text)
    }

    /// A short line for the HUD: nil when every server is fine.
    public static func trouble(in servers: [MCPServer]) -> String? {
        let failed = servers.filter { if case .failed = $0.status { return true } else { return false } }.count
        let signIn = servers.filter { $0.status == .needsSignIn }.count
        var parts: [String] = []
        if failed > 0 { parts.append("\(failed) failed") }
        if signIn > 0 { parts.append("\(signIn) need\(signIn == 1 ? "s" : "") sign-in") }
        return parts.isEmpty ? nil : "MCP servers: " + parts.joined(separator: ", ")
    }

    /// Letters, digits, dashes and underscores, as Claude Code accepts.
    public static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// Splits a command line into words, honouring single and double quotes and backslashes.
    public static func words(_ line: String) -> [String] {
        var words: [String] = [], current = ""
        var quote: Character?, escaped = false, open = false
        for character in line {
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" && quote != "'" {
                escaped = true
            } else if let q = quote {
                if character == q { quote = nil } else { current.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                open = true
            } else if character.isWhitespace {
                if !current.isEmpty || open { words.append(current) }
                current = ""
                open = false
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty || open { words.append(current) }
        return words
    }

    /// What is wrong with an add request, in words for the form; nil when it can go ahead.
    public static func problem(name: String, transport: Transport, target: String, extras: [String]) -> String? {
        if !validName(name) { return "The name can use letters, digits, dashes and underscores." }
        let target = target.trimmingCharacters(in: .whitespaces)
        if target.isEmpty { return transport == .stdio ? "Give the command that starts the server." : "Give the server's address." }
        if transport != .stdio {
            guard let url = URL(string: target), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
                return "The address should start with https:// or http://."
            }
        }
        for extra in extras where !extra.isEmpty {
            if transport == .stdio && !extra.contains("=") { return "Each environment line should look like NAME=value." }
            if transport != .stdio && !extra.contains(":") { return "Each header line should look like Name: value." }
        }
        return nil
    }

    /// Arguments for `claude`, to add a server. `extras` are environment lines (stdio) or headers (http, sse).
    public static func addArguments(name: String, transport: Transport, target: String, scope: Scope, extras: [String]) -> [String] {
        var arguments = ["mcp", "add", "--scope", scope.rawValue]
        let extras = extras.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if transport == .stdio {
            for line in extras { arguments += ["-e", line] }
            // "--" keeps the server's own flags from being read as Claude's.
            return arguments + [name, "--"] + words(target)
        }
        arguments += ["--transport", transport.rawValue]
        for line in extras { arguments += ["--header", line] }
        return arguments + [name, target.trimmingCharacters(in: .whitespaces)]
    }

    public static func removeArguments(name: String) -> [String] { ["mcp", "remove", name] }
}
