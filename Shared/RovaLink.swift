import CryptoKit
import Foundation
import Network
import Security

enum RovaLink {
    static let service = "_rovalink._tcp"
    static let version = 3
    static let supportedApps = ["Calendar", "Reminders", "Notes", "Calculator", "Mail", "Safari"]

    enum Action: String, Codable, CaseIterable {
        case chat, search, openApp, automate
    }

    enum State: String, Codable {
        case queued, awaitingApproval, running, complete, failed, cancelled
    }

    struct Job: Codable, Identifiable {
        let id: UUID
        let action: Action
        let prompt: String
        var state: State = .queued
        var result = ""
        var active: Bool { state == .queued || state == .awaitingApproval || state == .running }
    }

    struct Request: Codable {
        enum Operation: String, Codable { case status, submit, cancel, snapshot, models, pullModel, cancelModel, deleteModel, clearJobs, removeJob }
        var version = RovaLink.version
        let token: Data
        let operation: Operation
        var id: UUID?
        var action: Action?
        var prompt: String?
    }

    struct ModelInfo: Codable, Identifiable, Hashable {
        var id: String { name }
        let name: String
        var role = ""
        var installed = false
        var bytes: Int64 = 0
        var progress: Double?
        var busy: String?
        var error: String?
        var details: String?
        var modified: String?
        var digest: String?
        var builtIn: Bool?
        var fit: String?
        var fitNote: String?
        var custom: Bool?
    }

    struct RuntimeInfo: Codable, Hashable {
        var macName = ""
        var version = ""
        var running = false
        var endpoint = ""
        var modelsPath = ""
        var modelsBytes: Int64 = 0
        var freeBytes: Int64 = 0
        var note = ""
    }

    struct Reply: Codable {
        var revision = 0
        var jobs: [Job] = []
        var models: [ModelInfo]?
        var runtime: RuntimeInfo?
        var allowsControl: Bool?
        /// What this host can do: chat, search, agent, screen, models. Absent on older hosts, which means "assume everything".
        var capabilities: [String]?
        var error: String?
        var snapshot: Data?
    }

    struct Pairing {
        let fingerprint: Data
        let token: Data

        var code: String { (fingerprint + token).base64EncodedString() }

        init(fingerprint: Data, token: Data) {
            self.fingerprint = fingerprint
            self.token = token
        }

        init?(code: String) {
            guard let bytes = Data(base64Encoded: code.trimmingCharacters(in: .whitespacesAndNewlines)),
                  bytes.count == 64 else { return nil }
            fingerprint = Data(bytes.prefix(32))
            token = Data(bytes.suffix(32))
        }
    }

    /// The QR code holds a link such as rovalink://pair?n=My%20Mac&c=<code>.
    /// `hosts` and `port` are optional address hints for phones that cannot use Bonjour. Older apps ignore them.
    static func pairingLink(code: String, name: String, hosts: [String] = [], port: UInt16? = nil) -> String {
        var parts = URLComponents()
        parts.scheme = "rovalink"
        parts.host = "pair"
        var items = [URLQueryItem(name: "n", value: name), URLQueryItem(name: "c", value: code)]
        if !hosts.isEmpty, let port {
            items.append(URLQueryItem(name: "h", value: hosts.joined(separator: ",")))
            items.append(URLQueryItem(name: "p", value: String(port)))
        }
        parts.queryItems = items
        return parts.string ?? code
    }

    /// Accepts a scanned link or a bare pairing code. The name is only a hint for picking the Mac.
    static func parsePairing(_ text: String) -> (code: String, name: String?)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parts = URLComponents(string: trimmed), parts.scheme == "rovalink", parts.host == "pair" {
            let items = parts.queryItems ?? []
            guard let code = items.first(where: { $0.name == "c" })?.value, Pairing(code: code) != nil else { return nil }
            return (code, items.first(where: { $0.name == "n" })?.value)
        }
        return Pairing(code: trimmed) == nil ? nil : (trimmed, nil)
    }

    enum LinkError: LocalizedError {
        case frame, identity, timeout
        var errorDescription: String? {
            switch self {
            case .frame: return "The Mac connection closed or sent an invalid message."
            case .identity: return "This Mac could not create a pairing identity."
            case .timeout: return "The Mac did not respond. Check the pairing code and local network."
            }
        }
    }

    static func parameters(identity: SecIdentity? = nil, fingerprint: Data? = nil) throws -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        if let identity, let local = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, local)
        } else if let fingerprint {
            sec_protocol_options_set_verify_block(options, { _, trust, complete in
                let trust = sec_trust_copy_ref(trust).takeRetainedValue()
                let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
                let digest = leaf.map { Data(SHA256.hash(data: SecCertificateCopyData($0) as Data)) }
                complete(digest == fingerprint)
            }, .global())
        } else {
            throw LinkError.identity
        }
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.prohibitExpensivePaths = true
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    // One bounded request and reply per connection. Closing the connection also releases pending reads.
    static func send<T: Encodable>(_ value: T, on connection: NWConnection) async throws {
        let body = try JSONEncoder().encode(value)
        guard body.count <= 256_000 else { throw LinkError.frame }
        var length = UInt32(body.count).bigEndian
        let bytes = withUnsafeBytes(of: &length) { Data($0) } + body
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if let error { result.resume(throwing: error) }
                else { result.resume() }
            })
        }
    }

    static func receive<T: Decodable>(_ type: T.Type, from connection: NWConnection) async throws -> T {
        let header = try await read(4, from: connection)
        let count = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...256_000).contains(count) else { throw LinkError.frame }
        return try JSONDecoder().decode(type, from: await read(count, from: connection))
    }

    private static func read(_ count: Int, from connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { result in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { bytes, _, _, error in
                if let error { result.resume(throwing: error) }
                else if let bytes, bytes.count == count { result.resume(returning: bytes) }
                else { result.resume(throwing: LinkError.frame) }
            }
        }
    }

    static func exchange(_ request: Request, endpoint: NWEndpoint, pairing: Pairing) async throws -> Reply {
        let connection = NWConnection(to: endpoint, using: try parameters(fingerprint: pairing.fingerprint))
        connection.start(queue: .global())
        defer { connection.cancel() }
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Reply.self) { group in
                group.addTask {
                    try await send(request, on: connection)
                    return try await receive(Reply.self, from: connection)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(8))
                    connection.cancel()
                    throw LinkError.timeout
                }
                defer { group.cancelAll() }
                guard let reply = try await group.next() else { throw LinkError.frame }
                return reply
            }
        } onCancel: { connection.cancel() }
    }
}
