import AppKit
import SwiftUI
import SundownCore

/// Drives the MCP servers panel. Everything goes through Claude Code's own `claude mcp`
/// command, run in the session's folder; the app never opens Claude's settings files.
final class MCPModel: ObservableObject {
    /// The last list seen per folder, so the panel has something to show while it checks again.
    private static var remembered: [String: [MCPServer]] = [:]

    @Published var servers: [MCPServer]
    @Published var loading = false
    @Published var message: String?
    @Published var selected = 0
    @Published var confirmingRemoval = false
    // The add form.
    @Published var adding = false
    @Published var name = ""
    @Published var target = ""
    @Published var transport = MCP.Transport.stdio
    @Published var scope = MCP.Scope.local
    @Published var extras = ""
    @Published var formProblem: String?
    @Published var working = false
    /// Renders without scrolling, for still images.
    var flat = false

    let folder: URL
    private let claude: String?
    /// Whether a running Claude session can be handed `/mcp` (for signing in and reconnecting).
    let canHandOff: Bool
    private let handOff: () -> Void
    private let onClose: () -> Void

    init(folder: URL, claude: String?, canHandOff: Bool, handOff: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.folder = folder
        self.claude = claude
        self.canHandOff = canHandOff
        self.handOff = handOff
        self.onClose = onClose
        servers = Self.remembered[folder.path] ?? []
        refresh()
    }

    /// Yours first, then plugins, then claude.ai connectors; the order the panel lists them in.
    var ordered: [MCPServer] {
        func rank(_ source: MCPServer.Source) -> Int { source == .yours ? 0 : (source == .plugin ? 1 : 2) }
        return servers.enumerated().sorted { rank($0.element.source) != rank($1.element.source) ? rank($0.element.source) < rank($1.element.source) : $0.offset < $1.offset }
            .map(\.element)
    }

    var current: MCPServer? { ordered.indices.contains(selected) ? ordered[selected] : nil }

    func close() { onClose() }
    func openInClaude() { handOff() }

    /// Runs `claude <arguments>` through the login shell, in the session's folder.
    private func run(_ arguments: [String], timeout: TimeInterval = 90, completion: @escaping (Bool, String) -> Void) {
        guard let claude else {
            completion(false, "Claude Code was not found on this Mac.")
            return
        }
        let folder = self.folder
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-l", "-c", #"exec "$0" "$@""#, claude] + arguments
            process.currentDirectoryURL = folder
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            var output = Data()
            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }
            do { try process.run() } catch {
                DispatchQueue.main.async { completion(false, "Could not run Claude Code: \(error.localizedDescription)") }
                return
            }
            // Read while it runs, so a long list cannot fill the pipe and stall.
            let reader = DispatchQueue(label: "sundown.mcp.read")
            reader.async { output = pipe.fileHandleForReading.readDataToEndOfFile() }
            let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
            if timedOut { process.terminate() }
            reader.sync {}
            let text = String(decoding: output, as: UTF8.self)
            DispatchQueue.main.async {
                completion(!timedOut && process.terminationStatus == 0, timedOut ? "Claude Code took too long to answer." : text)
            }
        }
    }

    /// Asks Claude Code for the list. It checks every server as it goes, so this takes a few seconds.
    func refresh() {
        guard !loading else { return }
        loading = true
        run(["mcp", "list"]) { [weak self] ok, output in
            guard let self else { return }
            self.loading = false
            let found = MCP.parse(output)
            if ok || !found.isEmpty {
                let keep = self.current?.name
                self.servers = found
                Self.remembered[self.folder.path] = found
                self.selected = keep.flatMap { name in self.ordered.firstIndex { $0.name == name } } ?? min(self.selected, max(0, found.count - 1))
                if found.isEmpty { self.message = "No servers yet. Add one, or connect some on claude.ai." }
            } else {
                self.message = World.oneLine(output.isEmpty ? "Claude Code gave no answer." : output, limit: 200)
            }
        }
    }

    func removeSelected() {
        guard let server = current, server.source == .yours, !working else { return }
        confirmingRemoval = false
        working = true
        run(MCP.removeArguments(name: server.name)) { [weak self] ok, output in
            guard let self else { return }
            self.working = false
            self.message = ok ? "Removed \(server.name)." : World.oneLine(output, limit: 200)
            if ok { self.refresh() }
        }
    }

    func startAdding() {
        adding = true
        formProblem = nil
        confirmingRemoval = false
    }

    func add() {
        let lines = extras.split(whereSeparator: \.isNewline).map(String.init)
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        if let problem = MCP.problem(name: cleanName, transport: transport, target: target, extras: lines) {
            formProblem = problem
            return
        }
        guard !working else { return }
        working = true
        formProblem = nil
        run(MCP.addArguments(name: cleanName, transport: transport, target: target, scope: scope, extras: lines)) { [weak self] ok, output in
            guard let self else { return }
            self.working = false
            if ok {
                self.adding = false
                self.message = "Added \(cleanName). Checking it…"
                (self.name, self.target, self.extras) = ("", "", "")
                self.refresh()
            } else {
                self.formProblem = World.oneLine(output.isEmpty ? "Claude Code refused it, without saying why." : output, limit: 220)
            }
        }
    }

    /// Keys while the panel is open. `typing` is true while a text field has the keyboard:
    /// then only Escape is taken, and everything else goes to the field.
    func handle(_ event: NSEvent, typing: Bool) -> Bool {
        if event.keyCode == 53 {
            if adding { adding = false } else if confirmingRemoval { confirmingRemoval = false } else { close() }
            return true
        }
        if typing { return false }
        if event.modifierFlags.contains(.command) { return false }
        switch event.keyCode {
        case 126: selected = max(0, selected - 1); confirmingRemoval = false
        case 125: selected = min(max(0, ordered.count - 1), selected + 1); confirmingRemoval = false
        case 15: refresh()                                       // R
        case 0: startAdding()                                    // A
        case 51, 117:                                            // delete
            if current?.source == .yours { confirmingRemoval = true }
        case 36, 76:
            if confirmingRemoval { removeSelected() } else if canHandOff { openInClaude() }
        default: break
        }
        return true
    }
}

/// The MCP servers panel: what is connected, what is not, and the few things that can be done about it.
struct MCPPanel: View {
    @ObservedObject var model: MCPModel
    private static let plate = Color(nsColor: NSColor(hex: 0x24134A))
    private static let sheet = Color(nsColor: NSColor(hex: 0x1A0D38))

    var body: some View {
        ZStack {
            Theme.background.opacity(0.95).contentShape(Rectangle()).onTapGesture { model.close() }
            VStack(alignment: .leading, spacing: 12) {
                header
                HStack(alignment: .top, spacing: 16) {
                    list.frame(width: 330)
                    Group { if model.adding { form } else { detail } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                Text("↑↓ pick     R check again     A add a server     ⌫ remove one of yours     ⏎ open Claude's /mcp     esc close")
                    .font(Theme.prose(11, bold: true)).foregroundStyle(Theme.text.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 28).padding(.vertical, 18)
            .frame(maxWidth: 1100)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        let connected = model.servers.filter { $0.status == .connected }.count
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("mcp").font(Theme.script(28)).foregroundStyle(Theme.yellow)
            Text("SERVERS").font(Theme.poster(38)).foregroundStyle(Theme.text).shadow(color: Theme.pink, radius: 0, x: 3, y: 3)
            if model.loading {
                Text("Checking every server…").font(Theme.prose(12.5, italic: true)).foregroundStyle(Theme.orange)
            } else if !model.servers.isEmpty {
                Text("\(connected) of \(model.servers.count) connected").font(Theme.prose(13.5, bold: true)).foregroundStyle(Theme.teal)
                if let trouble = MCP.trouble(in: model.servers) {
                    Text(trouble.replacingOccurrences(of: "MCP servers: ", with: "")).font(Theme.prose(12.5, bold: true)).foregroundStyle(Theme.orange)
                }
            }
            Spacer(minLength: 0)
            PlateButton(title: "Check again", keys: "R", quiet: true) { model.refresh() }
            PlateButton(title: "Add a server", keys: "A", fill: Theme.pink, shadow: Theme.yellow) { model.startAdding() }
        }
    }

    private func color(_ status: MCPServer.Status) -> Color {
        switch status {
        case .connected: return Theme.teal
        case .needsSignIn, .pending: return Theme.yellow
        case .failed: return Theme.red
        case .unknown: return Theme.dim
        }
    }

    private func words(_ status: MCPServer.Status) -> String {
        switch status {
        case .connected: return "Connected"
        case .needsSignIn: return "Needs sign-in"
        case .failed: return "Failed to connect"
        case .pending: return "Waiting for your approval"
        case .unknown(let text): return text
        }
    }

    private var list: some View {
        let servers = model.ordered
        let rows = VStack(alignment: .leading, spacing: 5) {
                    if servers.isEmpty && !model.loading {
                        Text(model.message ?? "No servers yet.").font(Theme.prose(12.5, italic: true)).foregroundStyle(Theme.text.opacity(0.7))
                    }
                    ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
                        if index == 0 || servers[index - 1].source != server.source {
                            Text(server.source == .yours ? "yours" : server.source == .plugin ? "from plugins" : "claude.ai connectors")
                                .font(Theme.script(17)).foregroundStyle(Theme.yellow).padding(.top, index == 0 ? 0 : 8)
                        }
                        let current = index == model.selected
                        Button { model.selected = index; model.confirmingRemoval = false; model.adding = false } label: {
                            HStack(spacing: 9) {
                                Circle().fill(color(server.status)).frame(width: 9, height: 9)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(server.shortName).font(Theme.poster(15.5)).foregroundStyle(current ? Theme.ink : Theme.text).lineLimit(1)
                                    Text(words(server.status)).font(Theme.prose(10.5)).foregroundStyle(current ? Theme.ink.opacity(0.75) : color(server.status)).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, 16).padding(.trailing, 10).frame(height: 40)
                            .background {
                                ZStack {
                                    Slip(lean: 8).fill(current ? AnyShapeStyle(LinearGradient(colors: [Theme.pink, Theme.orange], startPoint: .leading, endPoint: .trailing))
                                                               : AnyShapeStyle(Self.plate))
                                    Slip(lean: 8).stroke(current ? Color.clear : color(server.status).opacity(0.55), lineWidth: 1.3)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled().id(server.id)
                        .accessibilityLabel("\(server.shortName), \(words(server.status))")
                    }
                }
        .padding(.trailing, 6).padding(.vertical, 2)
        return Group {
            if model.flat {
                rows.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollViewReader { proxy in
                    ScrollView { rows }
                        .onChange(of: model.selected) { _, _ in if let id = model.current?.id { proxy.scrollTo(id) } }
                }
            }
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let server = model.current {
                Text(server.shortName.uppercased()).font(Theme.poster(28)).foregroundStyle(Theme.yellow).lineLimit(2).minimumScaleFactor(0.6)
                HStack(spacing: 8) {
                    Circle().fill(color(server.status)).frame(width: 10, height: 10)
                    Text(words(server.status)).font(Theme.prose(14, bold: true)).foregroundStyle(color(server.status))
                }
                if case .failed(let reason) = server.status, !reason.isEmpty {
                    Text(reason).font(Theme.mono(11, weight: .medium)).foregroundStyle(Theme.text.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Text(server.source == .yours ? "runs" : "address").font(Theme.script(18)).foregroundStyle(Theme.pink).padding(.top, 2)
                Text(server.target + (server.transport.map { "   (\($0))" } ?? "")).font(Theme.mono(11.5, weight: .medium)).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(origin(server)).font(Theme.prose(12.5, italic: true)).foregroundStyle(Theme.text.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                if let message = model.message {
                    Text(message).font(Theme.prose(12, bold: true)).foregroundStyle(Theme.orange).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if model.confirmingRemoval {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("REMOVE \(server.name.uppercased())?").font(Theme.poster(20)).foregroundStyle(Theme.ink)
                        Text("Claude Code will forget this server. You can add it again.").font(Theme.prose(12.5)).foregroundStyle(Theme.ink)
                        HStack(spacing: 9) {
                            PlateButton(title: "Keep it", keys: "esc", fill: Theme.teal, shadow: Theme.ink) { model.confirmingRemoval = false }
                            PlateButton(title: "Remove", keys: "⏎", fill: Theme.pink, shadow: Theme.ink) { model.removeSelected() }
                        }
                    }
                    .padding(11).background(Theme.yellow)
                    .overlay(Rectangle().stroke(Theme.ink, style: StrokeStyle(lineWidth: 2, dash: [7, 4])))
                } else {
                    HStack(spacing: 8) {
                        if model.canHandOff, server.status != .connected || server.source == .yours {
                            PlateButton(title: server.status == .needsSignIn ? "Sign in through Claude's /mcp" : "Open Claude's /mcp", keys: "⏎",
                                        fill: Theme.pink, shadow: Theme.yellow) { model.openInClaude() }
                        }
                        if server.source == .yours {
                            PlateButton(title: model.working ? "Removing…" : "Remove…", keys: "⌫", quiet: true) { model.confirmingRemoval = true }
                        }
                        PlateButton(title: "Copy", keys: nil, quiet: true) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(server.target, forType: .string)
                            model.message = "Copied."
                        }
                    }
                }
            } else if model.loading {
                Text("Asking Claude Code for its servers. It checks each one, which takes a few seconds.")
                    .font(Theme.prose(13, italic: true)).foregroundStyle(Theme.text.opacity(0.75))
            } else {
                Text(model.message ?? "Nothing selected.").font(Theme.prose(13, italic: true)).foregroundStyle(Theme.text.opacity(0.75))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Rectangle().fill(Self.sheet))
        .overlay(Rectangle().stroke(Theme.teal.opacity(0.8), lineWidth: 1.5))
    }

    private func origin(_ server: MCPServer) -> String {
        switch server.source {
        case .yours: return "One of yours, added with Claude Code. You can remove it here."
        case .plugin: return "Comes with a plugin. Add or remove it by managing that plugin in Claude Code."
        case .connector: return "A claude.ai connector. Connect, disconnect and sign in on claude.ai or through Claude's /mcp."
        }
    }

    // MARK: Add form

    private func field(_ label: String, _ hint: String, _ text: Binding<String>, mono: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(Theme.script(17)).foregroundStyle(Theme.pink)
            TextField(hint, text: text)
                .textFieldStyle(.plain).font(mono ? Theme.mono(12.5, weight: .medium) : Theme.prose(13)).foregroundStyle(Theme.text)
                .padding(.horizontal, 10).frame(height: 30)
                .background(Rectangle().fill(Theme.background))
                .overlay(Rectangle().stroke(Theme.violet.opacity(0.8), lineWidth: 1.3))
        }
    }

    private func choice<T: Equatable>(_ label: String, _ options: [(T, String)], _ value: Binding<T>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Theme.script(17)).foregroundStyle(Theme.pink)
            HStack(spacing: 6) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    let on = value.wrappedValue == option.0
                    Button { value.wrappedValue = option.0 } label: {
                        Text(option.1).font(Theme.prose(12, bold: true)).foregroundStyle(on ? Theme.ink : Theme.text)
                            .padding(.horizontal, 12).frame(height: 26)
                            .background {
                                ZStack {
                                    Slip(lean: 6).fill(on ? Theme.teal : Self.plate)
                                    Slip(lean: 6).stroke(Theme.teal.opacity(0.8), lineWidth: 1.3)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).focusEffectDisabled()
                }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("ADD A SERVER").font(Theme.poster(28)).foregroundStyle(Theme.yellow)
            field("name", "letters, digits, dashes: files", $model.name)
            choice("it is", [(MCP.Transport.stdio, "A command on this Mac"), (.http, "An address (HTTP)"), (.sse, "An address (SSE)")], $model.transport)
            field(model.transport == .stdio ? "command" : "address",
                  model.transport == .stdio ? "npx -y @scope/some-server /a/folder" : "https://mcp.example.com/mcp", $model.target)
            choice("for", MCP.Scope.allCases.map { ($0, $0.title) }, $model.scope)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.transport == .stdio ? "environment, one per line (optional)" : "headers, one per line (optional)")
                    .font(Theme.script(17)).foregroundStyle(Theme.pink)
                TextEditor(text: $model.extras)
                    .font(Theme.mono(12, weight: .medium)).foregroundStyle(Theme.text).scrollContentBackground(.hidden)
                    .padding(6).frame(height: 62)
                    .background(Rectangle().fill(Theme.background))
                    .overlay(Rectangle().stroke(Theme.violet.opacity(0.8), lineWidth: 1.3))
                Text(model.transport == .stdio ? "API_KEY=value" : "Authorization: Bearer value")
                    .font(Theme.mono(10, weight: .medium)).foregroundStyle(Theme.text.opacity(0.5))
            }
            if let problem = model.formProblem {
                Text(problem).font(Theme.prose(12.5, bold: true)).foregroundStyle(Theme.orange).fixedSize(horizontal: false, vertical: true)
            }
            Text("This runs Claude Code's own “claude mcp add”. Anything secret you put here is stored by Claude Code, not by this app.")
                .font(Theme.prose(11.5, italic: true)).foregroundStyle(Theme.text.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            HStack(spacing: 9) {
                PlateButton(title: model.working ? "Adding…" : "Add server", keys: nil, fill: Theme.pink, shadow: Theme.yellow, big: true) { model.add() }
                    .frame(width: 220)
                PlateButton(title: "Cancel", keys: "esc", quiet: true) { model.adding = false }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Rectangle().fill(Self.sheet))
        .overlay(Rectangle().stroke(Theme.teal.opacity(0.8), lineWidth: 1.5))
    }
}
