import Foundation

enum RuntimeFiles {
    /// Rova runs its own Ollama server on this port so it always sees Rova's own models folder,
    /// even when the Ollama app is running on 11434 with a different folder.
    static let ollamaPort = 11435
    static let defaultBase = "http://127.0.0.1:\(ollamaPort)"
    static let urlKey = "ollamaURL"

    /// The Ollama server Rova talks to. By default Rova starts and manages its own local server; the user can
    /// instead point Rova at any Ollama server, for example one hosted by their team.
    static var ollamaBase: String {
        normalized(UserDefaults.standard.string(forKey: urlKey) ?? "") ?? defaultBase
    }

    /// True when Rova starts and owns the server (the default address).
    static var isManaged: Bool { ollamaBase == defaultBase }

    static var isLocalHost: Bool {
        let host = URL(string: ollamaBase)?.host ?? ""
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    /// Accepts http://host:port or https://host. Paths, queries and credentials are rejected.
    static func normalized(_ text: String) -> String? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") { value = "http://" + value }
        guard let parts = URLComponents(string: value), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        let port = parts.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host.contains(":") ? "[\(host)]" : host)\(port)"
    }

    /// Rova's own models folder, separate from the Ollama app's.
    static var modelsDirectory: URL {
        let folder = root.appendingPathComponent("models")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Where Rova keeps its runtime files (models, and voice files for builds that don't carry them).
    /// A development build in `build/` uses the `models` and `voice` folders next to it; an installed app,
    /// wherever it was copied from the DMG, uses Application Support.
    static var root: URL {
        let bundleDirectory = Bundle.main.bundleURL.deletingLastPathComponent()
        let files = FileManager.default
        if files.fileExists(atPath: bundleDirectory.appendingPathComponent("models").path)
            || files.fileExists(atPath: bundleDirectory.appendingPathComponent("voice").path),
           bundleDirectory.lastPathComponent == "build" {
            return bundleDirectory
        }
        return URL.applicationSupportDirectory.appendingPathComponent("Rova/runtime")
    }

    /// A helper program shipped inside Rova.app (Contents/Resources/bin), if this build carries it.
    static func bundledTool(_ name: String) -> String? {
        guard let path = Bundle.main.resourceURL?.appendingPathComponent("bin/\(name)").path,
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }
}

@MainActor
final class LocalRuntime {
    private var server: Process?

    func ensureRunning() async throws {
        if await reachable() { return }
        guard RuntimeFiles.isManaged else {
            throw RovaError("Rova cannot reach the Ollama server at \(RuntimeFiles.ollamaBase). Check the address in Settings → Models.")
        }
        try Task.checkCancellation()
        if server?.isRunning != true {
            let locations = [RuntimeFiles.bundledTool("ollama")].compactMap { $0 } + ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama",
                             "/Applications/Ollama.app/Contents/Resources/ollama"]
            guard let binary = locations.first(where: FileManager.default.isExecutableFile) else {
                throw RovaError("Install Ollama (ollama.com) so Rova can start its own local model server.")
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["serve"]
            var environment = ProcessInfo.processInfo.environment
            environment["OLLAMA_HOST"] = "127.0.0.1:\(RuntimeFiles.ollamaPort)"
            environment["OLLAMA_NUM_PARALLEL"] = "1"
            environment["OLLAMA_MAX_LOADED_MODELS"] = "1"
            environment["OLLAMA_KEEP_ALIVE"] = "0"
            environment["OLLAMA_NO_CLOUD"] = "1"
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            environment["OLLAMA_MODELS"] = RuntimeFiles.modelsDirectory.path
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            server = process
        }
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(200))
            if await reachable() { return }
        }
        throw RovaError("Rova couldn’t start Ollama. Run scripts/serve-local.sh in Terminal to see the server error.")
    }

    func shutdown() {
        if let server, server.isRunning { server.terminate() }
        server = nil
    }

    private func reachable() async -> Bool {
        let request = URLRequest(url: URL(string: "\(RuntimeFiles.ollamaBase)/api/version")!, timeoutInterval: RuntimeFiles.isLocalHost ? 1 : 4)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return false }
        return value["version"] != nil
    }
}
