import Foundation

/// Connects to MCP (Model Context Protocol) servers listed in Rova/mcp.json, in the usual `mcpServers` format:
/// {"mcpServers": {"name": {"command": "npx", "args": ["-y", "pkg"], "env": {}, "autoApprove": ["tool"]}}}
enum MCPHub {
    struct ServerConfig: Decodable {
        var command: String
        var args: [String]?
        var env: [String: String]?
        var autoApprove: [String]?
        var disabled: Bool?
    }
    private struct File: Decodable { var mcpServers: [String: ServerConfig] }

    static var configFile: URL { RovaHome.folder.appending(path: "mcp.json") }
    private static var cacheFile: URL { RovaHome.folder.appending(path: "mcp-tools-cache.json") }
    private static let lock = NSLock()
    private static var live: [String: MCPServer] = [:]

    static func servers() -> [String: ServerConfig] {
        guard let data = try? Data(contentsOf: configFile),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        return file.mcpServers.filter { $0.value.disabled != true }
    }

    static let example = """
        {
          "mcpServers": {
            "filesystem": {
              "command": "npx",
              "args": ["-y", "@modelcontextprotocol/server-filesystem", "~/Documents"],
              "disabled": true
            }
          }
        }
        """

    private static func server(_ name: String) throws -> MCPServer {
        lock.lock(); defer { lock.unlock() }
        if let running = live[name], running.isRunning { return running }
        guard let config = servers()[name] else {
            throw ToolInput.Failure("No MCP server called “\(name)”. Servers: \(servers().keys.sorted().joined(separator: ", "))")
        }
        let started = try MCPServer(name: name, config: config)
        live[name] = started
        return started
    }

    /// Every tool of every configured server, as "server.tool". Results are cached for the agent's instructions.
    static func listTools() -> [(id: String, description: String, params: String)] {
        var all: [(String, String, String)] = []
        var problems: [String] = []
        for name in servers().keys.sorted() {
            do {
                for tool in try server(name).tools() {
                    let props = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
                    all.append(("\(name).\(tool["name"] as? String ?? "?")", String((tool["description"] as? String ?? "").prefix(160)),
                                props.keys.sorted().joined(separator: ", ")))
                }
            } catch {
                problems.append("\(name): \(error.localizedDescription)")
            }
        }
        let cached = all.map { "\($0.0)(\($0.2)): \($0.1)" }
        try? JSONSerialization.data(withJSONObject: cached).write(to: cacheFile, options: .atomic)
        return all + problems.map { ("error", $0, "") }
    }

    static var catalog: String {
        guard !servers().isEmpty else { return "" }
        let cached = (try? JSONSerialization.jsonObject(with: Data(contentsOf: cacheFile)) as? [String]) ?? []
        let known = cached.isEmpty ? "Run mcp_tools to list them." : cached.prefix(25).joined(separator: "\n  ")
        return "MCP servers connected: \(servers().keys.sorted().joined(separator: ", ")). Call one with mcp \"server.tool\" '{json arguments}'.\n  \(known)"
    }

    static func parameters(of id: String) -> [String]? {
        let parts = id.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let tool = try? server(parts[0]).tools().first(where: { $0["name"] as? String == parts[1] }) else { return nil }
        return ((tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?.keys.sorted()
    }

    static func call(_ id: String, arguments: [String: Any]) throws -> String {
        let parts = id.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw ToolInput.Failure("Name the tool as server.tool, for example github.search_issues.") }
        guard let config = servers()[parts[0]] else {
            throw ToolInput.Failure("No MCP server called “\(parts[0])”. Servers: \(servers().keys.sorted().joined(separator: ", "))")
        }
        let running = try server(parts[0])
        guard try running.tools().contains(where: { $0["name"] as? String == parts[1] }) else {
            throw ToolInput.Failure("“\(parts[0])” has no tool called “\(parts[1])”. Run mcp_tools to see them.")
        }
        if config.autoApprove?.contains(parts[1]) != true {
            let preview = String(RovaTools.json(arguments).prefix(500))
            guard RovaTools.confirm("Rova wants to use “\(parts[1])” from the MCP server “\(parts[0])”.\n\n\(preview)") else {
                throw ToolInput.Failure("The user denied this action.")
            }
        }
        return try running.call(parts[1], arguments: arguments)
    }

    static func stopAll() {
        lock.lock(); defer { lock.unlock() }
        live.values.forEach { $0.stop() }
        live.removeAll()
    }
}

/// One MCP server process speaking JSON-RPC over stdin and stdout, one message per line.
final class MCPServer {
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let lock = NSLock()
    private var nextID = 1
    private var waiting: [Int: DispatchSemaphore] = [:]
    private var replies: [Int: [String: Any]] = [:]
    private var buffer = Data()
    private var cachedTools: [[String: Any]]?
    let name: String

    var isRunning: Bool { process.isRunning }

    init(name: String, config: MCPHub.ServerConfig) throws {
        self.name = name
        var env = ProcessInfo.processInfo.environment
        // Apps launched from Finder get a short PATH; add the usual places for npx, uvx, node and python.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.cargo/bin", env["PATH"] ?? "/usr/bin:/bin"]
            .joined(separator: ":")
        for (key, value) in config.env ?? [:] { env[key] = value }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [config.command] + (config.args ?? []).map { ($0 as NSString).expandingTildeInPath }
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in self?.receive(handle.availableData) }
        errors.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
        try process.run()
        _ = try request("initialize", [
            "protocolVersion": "2025-06-18",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "Rova", "version": "1.0"],
        ], timeout: 60)
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    deinit { stop() }

    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }

    private func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    private func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer.subdata(in: buffer.startIndex..<newline))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        for line in lines {
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = (message["id"] as? NSNumber)?.intValue, message["method"] == nil else { continue }
            replies[id] = message
            waiting[id]?.signal()
        }
        lock.unlock()
    }

    func request(_ method: String, _ params: [String: Any], timeout: TimeInterval = 120) throws -> [String: Any] {
        let signal = DispatchSemaphore(value: 0)
        lock.lock()
        let id = nextID
        nextID += 1
        waiting[id] = signal
        lock.unlock()
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        var ready = false
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if signal.wait(timeout: .now() + 0.25) == .success { ready = true; break }
            if !process.isRunning { break }
            if FileManager.default.fileExists(atPath: RovaTools.stopFile.path) { break }
        }
        lock.lock()
        let reply = replies.removeValue(forKey: id)
        waiting[id] = nil
        lock.unlock()
        guard ready, let reply else {
            throw ToolInput.Failure(process.isRunning ? "The MCP server “\(name)” did not answer \(method) in time." : "The MCP server “\(name)” stopped. Check its command in mcp.json.")
        }
        if let error = reply["error"] as? [String: Any] {
            throw ToolInput.Failure("MCP \(name): \(error["message"] as? String ?? "error")")
        }
        return reply["result"] as? [String: Any] ?? [:]
    }

    func tools() throws -> [[String: Any]] {
        if let cachedTools { return cachedTools }
        let tools = try request("tools/list", [:])["tools"] as? [[String: Any]] ?? []
        cachedTools = tools
        return tools
    }

    func call(_ tool: String, arguments: [String: Any]) throws -> String {
        let result = try request("tools/call", ["name": tool, "arguments": arguments])
        let content = result["content"] as? [[String: Any]] ?? []
        let text = content.map { item -> String in
            if let text = item["text"] as? String { return text }
            if let resource = item["resource"] as? [String: Any], let text = resource["text"] as? String { return text }
            return "[\(item["type"] as? String ?? "content")]"
        }.joined(separator: "\n")
        if result["isError"] as? Bool == true { throw ToolInput.Failure("MCP \(name).\(tool): \(text.prefix(800))") }
        return text
    }
}
