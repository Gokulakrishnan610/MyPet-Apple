import Foundation

enum PlaywrightBrowser {
    struct Result: Codable {
        var url: URL
        var title: String
        var snippet: String?
        var excerpt: String?
        var price: String?
        var rating: String?
        var store: String?
        var text: String?
        var links: [Link]?
        var forms: [FormElement]?
    }

    struct Link: Codable { var text: String; var href: String }
    struct FormElement: Codable {
        var tag: String; var type: String; var name: String
        var placeholder: String; var label: String
        var isPassword: Bool?
    }

    private struct Response: Decodable {
        let results: [Result]?
        let error: String?
    }

    static func run(_ operation: String, value: String, query: String = "") throws -> [Result] {
        guard let worker = Bundle.main.resourceURL?.appendingPathComponent("Browser/worker.cjs"),
              FileManager.default.fileExists(atPath: worker.path),
              let node = nodePath() else {
            throw RovaError("Rova’s browser helper is missing from this copy of the app. Reinstall Rova from the latest DMG.")
        }
        let output = try RovaTools.shell(node, [worker.path, operation, value, query], timeout: 24)
        let response = try JSONDecoder().decode(Response.self, from: Data(output.utf8))
        if let error = response.error { throw RovaError(error) }
        return response.results ?? []
    }

    static func runAsync(_ operation: String, value: String, query: String = "") async throws -> [Result] {
        let task = Task.detached(priority: .userInitiated) { try run(operation, value: value, query: query) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func nodePath() -> String? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let paths = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map { "\($0)/node" } ?? []
        let versions = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        let nvm = (try? fileManager.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)) ?? []
        let installed = nvm.sorted {
            $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending
        }.map { $0.appendingPathComponent("bin/node").path }
        let candidates = [RuntimeFiles.bundledTool("node")].compactMap { $0 } + paths + ["/opt/homebrew/bin/node", "/usr/local/bin/node", home.appendingPathComponent(".volta/bin/node").path] + installed
        return candidates.first(where: fileManager.isExecutableFile)
    }
}
