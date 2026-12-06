import Foundation
import Network

@main
@MainActor
enum CompanionSmoke {
    static func main() async throws {
        let bridge = MacCompanion()
        bridge.models = ModelManager(runtime: LocalRuntime())
        await bridge.start { prompt, onText in
            try await Task.sleep(for: .seconds(1))
            onText("Reply to " + prompt)
        }
        defer { bridge.stop() }
        for _ in 0..<50 {
            if !bridge.pairingCode.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let pairing = RovaLink.Pairing(code: bridge.pairingCode), let port = bridge.port else {
            throw NSError(domain: bridge.status, code: 1)
        }
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: port)
        func exchange(_ operation: RovaLink.Request.Operation, id: UUID? = nil, text: String? = nil) async throws -> RovaLink.Reply {
            try await RovaLink.exchange(.init(token: pairing.token, operation: operation, id: id,
                                              action: text == nil ? nil : .chat, prompt: text),
                                        endpoint: endpoint, pairing: pairing)
        }
        let scanned = RovaLink.parsePairing(bridge.pairingLink)
        precondition(scanned?.code == bridge.pairingCode && scanned?.name != nil)
        precondition(bridge.pairingLink.contains("&h=") && bridge.pairingLink.contains("&p=\(port.rawValue)"),
                     "the QR link should carry address hints")
        let capabilityCheck = try await exchange(.status)
        precondition(capabilityCheck.capabilities?.contains("chat") == true)
        precondition(RovaLink.parsePairing("rovalink://pair?c=bad") == nil)
        precondition(RovaLink.parsePairing(bridge.pairingCode)?.code == bridge.pairingCode)
        precondition(RuntimeFiles.normalized("192.168.1.20:11434") == "http://192.168.1.20:11434")
        precondition(RuntimeFiles.normalized("https://ollama.example.com/") == "https://ollama.example.com")
        precondition(RuntimeFiles.normalized("http://user:pw@host") == nil)
        precondition(RuntimeFiles.normalized("ftp://host") == nil)
        precondition(RuntimeFiles.normalized("http://host/api") == nil)
        precondition(ModelManager.fit(bytes: 986_000_000).label == "Fits comfortably")
        precondition(ModelManager.fit(bytes: 9_000_000_000).label == "May not fit")
        let first = UUID(), second = UUID()
        let started = try await exchange(.submit, id: first, text: "first")
        precondition(started.jobs.first?.state == .running)
        let queued = try await exchange(.submit, id: second, text: "second")
        precondition(queued.jobs.last?.state == .queued)
        let replay = try await exchange(.submit, id: first, text: "first")
        precondition(replay.jobs.count == 2)
        let cancelled = try await exchange(.cancel, id: second)
        precondition(cancelled.jobs.last?.state == .cancelled)
        for _ in 0..<30 {
            if try await exchange(.status).jobs.first?.state == .complete { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let status = try await exchange(.status)
        precondition(status.jobs.first?.result == "Reply to first")
        let appID = UUID()
        func appRequest(_ name: String) async throws -> RovaLink.Reply {
            try await RovaLink.exchange(.init(token: pairing.token, operation: .submit, id: appID,
                                              action: .openApp, prompt: name), endpoint: endpoint, pairing: pairing)
        }
        let invalidApp = try await appRequest("Terminal")
        precondition(invalidApp.error != nil)
        let review = try await appRequest("Calculator")
        precondition(review.jobs.last?.state == .awaitingApproval)
        bridge.reviewApp(appID, approved: false)
        let declined = try await exchange(.status)
        precondition(declined.jobs.last?.state == .cancelled)
        let snapshot = try await exchange(.snapshot)
        precondition(snapshot.snapshot == nil)
        let denied = try await RovaLink.exchange(.init(token: pairing.token, operation: .submit, id: UUID(),
                                                       action: .automate, prompt: "open Notes"), endpoint: endpoint, pairing: pairing)
        precondition(denied.error != nil)
        bridge.allowControl = true
        bridge.automate = { prompt, onText in onText("✓ step one"); try await Task.sleep(for: .milliseconds(200)); onText("✓ step one\n\ndone") }
        let agentID = UUID()
        _ = try await RovaLink.exchange(.init(token: pairing.token, operation: .submit, id: agentID,
                                              action: .automate, prompt: "open Notes"), endpoint: endpoint, pairing: pairing)
        for _ in 0..<30 {
            if try await exchange(.status).jobs.last?.state == .complete { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let agentDone = try await exchange(.status)
        precondition(agentDone.jobs.last?.state == .complete && agentDone.jobs.last?.result.hasSuffix("done") == true)
        precondition(agentDone.allowsControl == true)
        let removed = try await exchange(.removeJob, id: agentID)
        precondition(!removed.jobs.contains { $0.id == agentID })
        let cleared = try await RovaLink.exchange(.init(token: pairing.token, operation: .clearJobs, prompt: "finished"),
                                                  endpoint: endpoint, pairing: pairing)
        precondition(cleared.jobs.allSatisfy { $0.active })
        bridge.allowControl = false
        let catalog = try await exchange(.models)
        precondition((catalog.models?.count ?? 0) >= 4 && catalog.error == nil)
        let rogue = try await RovaLink.exchange(.init(token: pairing.token, operation: .pullModel, prompt: "evil:latest"),
                                                endpoint: endpoint, pairing: pairing)
        precondition(rogue.error != nil)
        let rogueDelete = try await RovaLink.exchange(.init(token: pairing.token, operation: .deleteModel, prompt: "../x"),
                                                      endpoint: endpoint, pairing: pairing)
        precondition(rogueDelete.error != nil)
        let wrong = RovaLink.Pairing(fingerprint: Data(repeating: 1, count: 32), token: pairing.token)
        let badPin = try? await RovaLink.exchange(.init(token: pairing.token, operation: .status),
                                                  endpoint: endpoint, pairing: wrong)
        precondition(badPin == nil)
        let badToken = try? await RovaLink.exchange(.init(token: Data(repeating: 0, count: 32), operation: .status),
                                                    endpoint: endpoint, pairing: pairing)
        precondition(badToken == nil)
        print("Passed TLS pinning, token checks, queued chat, deduplication, cancellation, app review, snapshot privacy, and model-list safety, agent gating and job clearing.")
    }
}
