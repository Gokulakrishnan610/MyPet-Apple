import Foundation

/// Lists Rova's suggested local models and downloads or deletes them through the local Ollama server.
@MainActor
final class ModelManager: ObservableObject {
    @Published private(set) var entries: [RovaLink.ModelInfo] = []
    @Published private(set) var notice = ""
    @Published private(set) var info = RovaLink.RuntimeInfo()

    private let runtime: LocalRuntime
    private let baseCatalog: [(name: String, role: String)]
    private var customNames: [String] = UserDefaults.standard.stringArray(forKey: "customModels") ?? []
    private var registrySizes: [String: Int64] = (UserDefaults.standard.dictionary(forKey: "registrySizes") as? [String: Int64]) ?? [:]
    private var catalog: [(name: String, role: String)] {
        baseCatalog + customNames.filter { name in !baseCatalog.contains { $0.name == name } }.map { ($0, "Added by you") }
    }
    private var installed: [String: Int64] = [:]
    var installedNames: [String] { Array(installed.keys).sorted() }
    private var facts: [String: (details: String, modified: String, digest: String)] = [:]
    private var pulls: [String: Task<Void, Never>] = [:]
    private var progress: [String: Double] = [:]
    private var deleting: Set<String> = []
    private var failures: [String: String] = [:]
    private var refreshing = false

    init(runtime: LocalRuntime) {
        self.runtime = runtime
        let config = ModelConfig.current
        var seen = Set<String>()
        var list: [(String, String)] = []
        func add(_ name: String, _ role: String) { if seen.insert(name).inserted { list.append((name, role)) } }
        add(config.primary, "Primary")
        add(config.secondary, "Secondary")
        add(config.tamil, "Tamil")
        add(config.vision, "Vision")
        for name in config.localChoices { add(name, "Suggested") }
        baseCatalog = list
        rebuild()
    }

    private func rebuild() {
        func entry(_ name: String, _ role: String) -> RovaLink.ModelInfo {
            let size = installed[name] ?? registrySizes[name] ?? 0
            let verdict = size > 0 ? Self.fit(bytes: size) : nil
            return .init(name: name, role: role, installed: installed[name] != nil, bytes: size,
                  progress: pulls[name] == nil ? nil : progress[name, default: 0],
                  busy: pulls[name] != nil ? "Downloading" : (deleting.contains(name) ? "Deleting" : nil),
                  error: failures[name], details: facts[name]?.details, modified: facts[name]?.modified,
                  digest: facts[name]?.digest, fit: verdict?.label, fitNote: verdict?.note,
                  custom: customNames.contains(name) && !baseCatalog.contains { $0.name == name } ? true : nil)
        }
        let known = Set(catalog.map(\.name))
        let apple = AppleModel.status()
        let builtIn = RovaLink.ModelInfo(name: AppleModel.id, role: AppleModel.title, installed: apple.ready, bytes: 0,
                                         error: apple.ready ? nil : apple.summary, details: apple.details, builtIn: true)
        entries = [builtIn] + catalog.map { entry($0.name, $0.role) }
            + installed.keys.filter { !known.contains($0) }.sorted().map { entry($0, "Other installed") }
    }

    /// A rough "will it run here" check, like LM Studio's badges. Unified memory on Apple Silicon is shared with the system.
    static func fit(bytes: Int64) -> (label: String, note: String) {
        guard RuntimeFiles.isLocalHost else { return ("Runs on the server", "Memory is the server’s, not this Mac’s") }
        return MacHardware.current.fit(bytes)
    }

    // MARK: Suggestions for this Mac

    struct Suggested: Identifiable {
        var id: String { suggestion.name }
        let suggestion: ModelSuggestion
        let bytes: Int64?
        let fit: (label: String, note: String)?
        let installed: Bool
        let best: Bool
    }

    /// Suggestions with this Mac's verdict. The best pick per category is the most capable model that fits comfortably.
    var suggestions: [Suggested] {
        let rows = ModelSuggestion.all.map { item -> (ModelSuggestion, Int64?, (label: String, note: String)?) in
            let size = installed[item.name] ?? registrySizes[item.name]
            return (item, size, size.map { MacHardware.current.fit($0) })
        }
        return rows.map { item, size, fit in
            let sameCategory = rows.filter { $0.0.category == item.category && $0.2?.label == "Fits comfortably" }
            let best = sameCategory.max { ($0.1 ?? 0) < ($1.1 ?? 0) }?.0.name == item.name
            return Suggested(suggestion: item, bytes: size, fit: fit, installed: installed[item.name] != nil, best: best)
        }
    }

    // MARK: Models downloaded with the Ollama app

    private var autoImported = false

    private static var ollamaAppStore: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ollama/models")
    }

    /// Models in the Ollama app's own folder that Rova's server cannot see yet.
    var ollamaAppModels: [String] {
        guard RuntimeFiles.isManaged, Self.ollamaAppStore.standardizedFileURL != RuntimeFiles.modelsDirectory.standardizedFileURL
        else { return [] }
        return Self.manifests(in: Self.ollamaAppStore).map(\.name).filter { installed[$0] == nil }.sorted()
    }

    private static func manifests(in store: URL) -> [(name: String, file: URL)] {
        let root = store.appendingPathComponent("manifests/registry.ollama.ai")
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var found: [(String, URL)] = []
        for case let file as URL in walker where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let parts = file.path.replacingOccurrences(of: root.path + "/", with: "").split(separator: "/").map(String.init)
            guard parts.count == 3 else { continue }
            let name = (parts[0] == "library" ? parts[1] : parts[0] + "/" + parts[1]) + ":" + parts[2]
            found.append((name, file))
        }
        return found
    }

    /// Copies the Ollama app's models into Rova's folder. On APFS the copies are clones, so they take no extra space.
    func importOllamaAppModels() async -> String? {
        let wanted = Set(ollamaAppModels)
        guard !wanted.isEmpty else { return nil }
        let source = Self.ollamaAppStore, target = RuntimeFiles.modelsDirectory
        let manifests = Self.manifests(in: source).filter { wanted.contains($0.name) }
        let problem: String? = await Task.detached {
            let files = FileManager.default
            do {
                for manifest in manifests {
                    let data = try Data(contentsOf: manifest.file)
                    guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    let layers = (json["layers"] as? [[String: Any]] ?? []) + [json["config"] as? [String: Any] ?? [:]]
                    for digest in layers.compactMap({ $0["digest"] as? String }) {
                        let blob = digest.replacingOccurrences(of: ":", with: "-")
                        guard blob.range(of: #"^sha256-[0-9a-f]{64}$"#, options: .regularExpression) != nil else { continue }
                        let to = target.appendingPathComponent("blobs/" + blob)
                        if files.fileExists(atPath: to.path) { continue }
                        try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try files.copyItem(at: source.appendingPathComponent("blobs/" + blob), to: to)
                    }
                    let relative = manifest.file.path.replacingOccurrences(of: source.path + "/", with: "")
                    let to = target.appendingPathComponent(relative)
                    try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if !files.fileExists(atPath: to.path) { try files.copyItem(at: manifest.file, to: to) }
                }
                return nil
            } catch {
                return "Could not add the Ollama app’s models: \(error.localizedDescription)"
            }
        }.value
        await refresh()
        return problem
    }

    private static func repoAndTag(_ name: String) -> (String, String) {
        let parts = name.split(separator: ":", maxSplits: 1).map(String.init)
        let repo = parts[0].contains("/") ? parts[0] : "library/" + parts[0]
        return (repo, parts.count > 1 ? parts[1] : "latest")
    }

    /// Asks Ollama's public library how big a model is. Only the model name is sent.
    private func librarySize(_ name: String) async -> Int64? {
        let (repo, tag) = Self.repoAndTag(name)
        guard let url = URL(string: "https://registry.ollama.ai/v2/\(repo)/manifests/\(tag)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("application/vnd.docker.distribution.manifest.v2+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let layers = object["layers"] as? [[String: Any]] else { return nil }
        let total = layers.compactMap { ($0["size"] as? NSNumber)?.int64Value }.reduce(0, +)
        return total > 0 ? total : nil
    }

    /// Adds a model from Ollama's library to the list and starts downloading it. Returns an error message or nil.
    func addAndDownload(_ rawName: String) async -> String? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard name.range(of: #"^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)?(:[a-z0-9][a-z0-9._-]*)?$"#,
                         options: .regularExpression) != nil, name.count <= 80 else {
            return "Enter a model name like llama3.2:3b."
        }
        let full = name.contains(":") ? name : name + ":latest"
        if !catalog.contains(where: { $0.name == full }) {
            guard let size = await librarySize(full) else {
                return "Ollama’s library has no model called \(full). Check the name at ollama.com/library."
            }
            registrySizes[full] = size
            UserDefaults.standard.set(registrySizes, forKey: "registrySizes")
            customNames.append(full)
            UserDefaults.standard.set(customNames, forKey: "customModels")
            rebuild()
        }
        return download(full)
    }

    func removeFromList(_ name: String) {
        guard installed[name] == nil, customNames.contains(name) else { return }
        customNames.removeAll { $0 == name }
        UserDefaults.standard.set(customNames, forKey: "customModels")
        rebuild()
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            try await runtime.ensureRunning()
            let request = URLRequest(url: URL(string: "\(RuntimeFiles.ollamaBase)/api/tags")!, timeoutInterval: 5)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = object["models"] as? [[String: Any]] else {
                throw RovaError("Ollama returned an unexpected model list.")
            }
            var found: [String: Int64] = [:]
            var described: [String: (details: String, modified: String, digest: String)] = [:]
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            for model in models {
                guard let name = model["name"] as? String else { continue }
                found[name] = (model["size"] as? NSNumber)?.int64Value ?? 0
                let d = model["details"] as? [String: Any] ?? [:]
                let parts = [d["family"], d["parameter_size"], d["quantization_level"]].compactMap { $0 as? String }
                let when = (model["modified_at"] as? String).map { text in
                    (iso.date(from: text) ?? ISO8601DateFormatter().date(from: text))
                        .map { $0.formatted(date: .abbreviated, time: .shortened) } ?? String(text.prefix(10))
                } ?? ""
                described[name] = (parts.joined(separator: " · "), when, String(((model["digest"] as? String) ?? "").prefix(12)))
            }
            installed = found
            facts = described
            notice = ""
            rebuild()
            // Models downloaded earlier with the Ollama app (or by NOVA, which used that folder) are added
            // automatically. They are APFS clones, so this takes no extra space.
            if !autoImported, !ollamaAppModels.isEmpty {
                autoImported = true
                refreshing = false
                _ = await importOllamaAppModels()
                return
            }
            for item in catalog + ModelSuggestion.all.map({ ($0.name, "") }) where found[item.name] == nil && registrySizes[item.name] == nil {
                if let size = await librarySize(item.name) { registrySizes[item.name] = size }
            }
            UserDefaults.standard.set(registrySizes, forKey: "registrySizes")
            let versionRequest = URLRequest(url: URL(string: "\(RuntimeFiles.ollamaBase)/api/version")!, timeoutInterval: 3)
            let version = (try? await URLSession.shared.data(for: versionRequest)).flatMap {
                (try? JSONSerialization.jsonObject(with: $0.0) as? [String: String])?["version"]
            } ?? ""
            let folder = RuntimeFiles.modelsDirectory
            let probe = FileManager.default.fileExists(atPath: folder.path) ? folder : FileManager.default.homeDirectoryForCurrentUser
            info = .init(macName: Host.current().localizedName ?? "This Mac", version: version, running: !version.isEmpty,
                         endpoint: RuntimeFiles.isManaged ? "Rova’s own Ollama server · 127.0.0.1:\(RuntimeFiles.ollamaPort)"
                            : "Ollama server you chose · \(RuntimeFiles.ollamaBase)",
                         modelsPath: RuntimeFiles.isManaged ? folder.path : "Managed by that server",
                         modelsBytes: found.values.reduce(0, +),
                         freeBytes: !RuntimeFiles.isManaged ? 0 : ((try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                            .volumeAvailableCapacityForImportantUsage ?? 0),
                         note: RuntimeFiles.isManaged ? "Only models in this folder are visible to Rova." : "Rova uses the models on that server.")
        } catch {
            notice = error.localizedDescription
            info.running = false
        }
        rebuild()
    }

    /// Returns an error message, or nil when the download started.
    @discardableResult
    func download(_ name: String) -> String? {
        guard catalog.contains(where: { $0.name == name }) else { return "That model is not in Rova’s list." }
        guard installed[name] == nil else { return "\(name) is already downloaded." }
        guard pulls.isEmpty else { return "Wait for the current download to finish." }
        guard !deleting.contains(name) else { return "\(name) is being deleted." }
        failures[name] = nil
        progress[name] = 0
        pulls[name] = Task { [weak self] in await self?.runDownload(name) }
        rebuild()
        return nil
    }

    func cancelDownload(_ name: String) { pulls[name]?.cancel() }

    private func runDownload(_ name: String) async {
        do {
            try await runtime.ensureRunning()
            var request = URLRequest(url: URL(string: "\(RuntimeFiles.ollamaBase)/api/pull")!, timeoutInterval: 900)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "stream": true])
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw RovaError("Ollama could not start the download.")
            }
            var layers: [String: (total: Double, done: Double)] = [:]
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                if let message = event["error"] as? String { throw RovaError(message) }
                if let digest = event["digest"] as? String, let total = (event["total"] as? NSNumber)?.doubleValue, total > 0 {
                    layers[digest] = (total, (event["completed"] as? NSNumber)?.doubleValue ?? 0)
                    let all = layers.values.reduce((0.0, 0.0)) { ($0.0 + $1.total, $0.1 + $1.done) }
                    progress[name] = min(all.1 / all.0, 1)
                    rebuild()
                }
            }
        } catch {
            if !Task.isCancelled { failures[name] = error.localizedDescription }
        }
        pulls[name] = nil
        progress[name] = nil
        await refresh()
    }

    @discardableResult
    func delete(_ name: String) -> String? {
        guard installed[name] != nil else { return "\(name) is not downloaded." }
        guard pulls[name] == nil, !deleting.contains(name) else { return "\(name) is busy." }
        deleting.insert(name)
        failures[name] = nil
        rebuild()
        Task {
            do {
                try await runtime.ensureRunning()
                var request = URLRequest(url: URL(string: "\(RuntimeFiles.ollamaBase)/api/delete")!, timeoutInterval: 30)
                request.httpMethod = "DELETE"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "name": name])
                let (_, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw RovaError("Ollama could not delete \(name).") }
            } catch {
                failures[name] = error.localizedDescription
            }
            deleting.remove(name)
            await refresh()
        }
        return nil
    }
}
