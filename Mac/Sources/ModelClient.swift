import Foundation
import Security

struct ModelConfig: Decodable {
    let primary, secondary, vision, tamil: String
    let localChoices: [String]
    let groq, openRouter: String
    private let context, outputTokens: Int

    /// Bigger Macs get longer context and answers; 8 GB keeps the file's values so models stay in memory.
    private static let memoryScale: Int = {
        let gb = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
        return gb >= 32 ? 4 : gb >= 16 ? 2 : 1
    }()
    var contextTokens: Int { context * Self.memoryScale }
    var replyTokens: Int { outputTokens * min(Self.memoryScale, 2) }
    static var decisionContext: Int { 4096 * memoryScale }

    static let current: Self = {
        let url = Bundle.main.url(forResource: "models", withExtension: "json")!
        return try! JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }()
}

enum Route: String, CaseIterable, Identifiable {
    case auto = "Auto · local"
    case primary = "Primary · local"
    case secondary = "Secondary · local"
    case groq = "Groq · thinking"
    case openRouter = "OpenRouter · free"
    var id: String { rawValue }
    var cloud: Bool { self == .groq || self == .openRouter }
}

/// One visible action in an agent turn, such as a click, a screenshot or a search.
struct AgentStep: Codable, Identifiable, Hashable {
    var id: String
    var icon: String
    var title: String
    var detail: String = ""
    var state: State = .running

    enum State: String, Codable { case running, done, failed }
}

struct Message: Codable, Identifiable {
    var id = UUID()
    let role: String
    var content: String
    var steps: [AgentStep]?
    var isPrivateResult: Bool?
    var webSources: [WebCitation]?
}

struct WebCitation: Codable, Hashable {
    let title: String
    let url: URL
}

struct RovaError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Keys {
    static func query(_ route: Route, service: String = "local.rova.pet") -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: route.rawValue]
    }

    static func isSaved(_ route: Route) -> Bool {
        SecItemCopyMatching(query(route) as CFDictionary, nil) == errSecSuccess
            || SecItemCopyMatching(query(route, service: RenameMigration.oldKeychainService) as CFDictionary, nil) == errSecSuccess
    }

    static func read(_ route: Route) -> String? {
        if let value = read(query(route)) { return value }
        // A key saved before the NOVA → Rova rename: move it to the new name.
        let old = query(route, service: RenameMigration.oldKeychainService)
        guard let value = read(old), (try? save(value, for: route)) != nil else { return nil }
        SecItemDelete(old as CFDictionary)
        return value
    }

    private static func read(_ query: [String: Any]) -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String, for route: Route) throws {
        let request = query(route)
        let data = Data(value.utf8)
        var status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(request as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            status = SecItemUpdate(request as CFDictionary, [kSecValueData: data] as CFDictionary)
            if status == errSecItemNotFound {
                var item = request
                item[kSecValueData as String] = data
                status = SecItemAdd(item as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw RovaError("Keychain error (\(status)).") }
    }
}

struct ModelClient {
    struct ImageQuestion {
        let prompt: String
        let base64: String
    }

    private struct Frame: Decodable {
        struct Delta: Decodable { let content: String? }
        struct Choice: Decodable { let delta: Delta }
        let response: String?
        let message: Delta?
        let choices: [Choice]?
        let done: Bool?
    }

    static func localDecision(model: String, instructions: String, prompt: String,
                              format: [String: Any]) async throws -> String {
        if model == AppleModel.id {
            let schema = (try? JSONSerialization.data(withJSONObject: format)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            var text = try await AppleModel.respond(
                instructions: instructions + "\nReply with exactly one JSON object and no other text. It must match this JSON schema: " + schema,
                prompt: prompt, temperature: 0)
            if let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close {
                text = String(text[open...close])
            }
            return text
        }
        var body: [String: Any] = [
            "model": model, "stream": false, "format": format, "keep_alive": "45s",
            "messages": [["role": "system", "content": instructions], ["role": "user", "content": prompt]],
            "options": ["num_ctx": ModelConfig.decisionContext, "num_predict": 420, "temperature": 0],
        ]
        if model.hasPrefix("qwen3:") { body["think"] = false }
        let data = try await localRequest("chat", body: body, timeout: 90)
        let reply = try JSONDecoder().decode(Frame.self, from: data)
        guard reply.done == true, let content = reply.message?.content, !content.isEmpty else {
            throw RovaError("The local model did not return a complete action or answer.")
        }
        return content
    }

    static func unloadLocalModel(_ model: String) async {
        if model == AppleModel.id { return }
        _ = try? await localRequest("generate", body: ["model": model, "keep_alive": 0, "stream": false], timeout: 5)
    }

    private static func localRequest(_ endpoint: String, body: [String: Any], timeout: TimeInterval) async throws -> Data {
        var request = URLRequest(url: URL(string: "\(RuntimeFiles.ollamaBase)/api/\(endpoint)")!, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            if (response as? HTTPURLResponse)?.statusCode == 404, let model = body["model"] as? String {
                throw RovaError("Model missing. Run: ollama pull \(model)")
            }
            throw RovaError("The local Ollama request failed. Check the model and server.")
        }
        return data
    }

    @MainActor
    static func stream(route: Route, model: String, messages: [[String: Any]], temperature: Double,
                       thinking: Bool, image: ImageQuestion?, onText: (String) -> Void) async throws {
        let config = ModelConfig.current
        if !route.cloud && model == AppleModel.id {
            let system = messages.first(where: { $0["role"] as? String == "system" })?["content"] as? String ?? "You are Rova."
            let turns = messages.filter { $0["role"] as? String != "system" }.compactMap { item -> String? in
                guard let role = item["role"] as? String, let text = item["content"] as? String else { return nil }
                return (role == "user" ? "User: " : "Rova: ") + text
            }
            let question = image?.prompt ?? ""
            let prompt = image == nil ? turns.joined(separator: "\n") : question
            try await AppleModel.stream(instructions: system, prompt: prompt,
                                        image: image.flatMap { Data(base64Encoded: $0.base64) },
                                        temperature: temperature, onText: onText)
            return
        }
        let endpoint: String
        switch route {
        case .groq: endpoint = "https://api.groq.com/openai/v1/chat/completions"
        case .openRouter: endpoint = "https://openrouter.ai/api/v1/chat/completions"
        default: endpoint = RuntimeFiles.ollamaBase + "/api/" + (image == nil ? "chat" : "generate")
        }
        var request = URLRequest(url: URL(string: endpoint)!, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["model": model, "stream": true]
        if let image {
            // Moondream expects the image marker before the Question/Answer template.
            body["raw"] = true
            body["prompt"] = "[img-0]\n\nQuestion: \(image.prompt)\n\nAnswer:"
            body["images"] = [image.base64]
        } else {
            body["messages"] = messages
        }
        if route.cloud {
            guard let key = Keys.read(route) else {
                throw RovaError("Add your \(route.rawValue) API key in Settings.")
            }
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            if route == .groq {
                body["max_completion_tokens"] = config.replyTokens * 2
                body["reasoning_effort"] = "medium"
            } else {
                guard model == "openrouter/free" || model.hasSuffix(":free") else {
                    throw RovaError("Rova accepts only free OpenRouter model IDs.")
                }
                body["max_tokens"] = config.replyTokens * 2
            }
        } else {
            body["keep_alive"] = 0
            body["options"] = ["num_ctx": config.contextTokens,
                               "num_predict": thinking ? config.replyTokens * 2 : config.replyTokens,
                               "temperature": temperature]
            if model.hasPrefix("qwen3:") { body["think"] = thinking }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw RovaError("The model returned an invalid response.")
        }
        guard (200..<300).contains(status) else {
            if status == 404 && !route.cloud { throw RovaError("Model missing. Run: ollama pull \(model)") }
            if status == 429 { throw RovaError("Provider rate limit reached. Try again later or switch to local.") }
            throw RovaError("Model request failed (HTTP \(status)). Check the model or provider settings.")
        }
        var finished = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let payload: String
            if route.cloud {
                guard line.hasPrefix("data:") else { continue }
                payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { finished = true; break }
            } else {
                payload = line
            }
            let data = Data(payload.utf8)
            if let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               envelope["error"] != nil {
                throw RovaError("The model reported an error during generation.")
            }
            let frame = try JSONDecoder().decode(Frame.self, from: data)
            if let token = frame.response ?? frame.message?.content ?? frame.choices?.first?.delta.content { onText(token) }
            if frame.done == true { finished = true; break }
        }
        guard finished else { throw RovaError("The connection closed before the response finished.") }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
