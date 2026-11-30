import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import Network
import ScreenCaptureKit
import Security
import SwiftUI

@MainActor
final class MacCompanion: ObservableObject {
    @Published private(set) var pairingCode = ""
    @Published private(set) var status = "Sharing is off"
    @Published private(set) var jobs: [NovaLink.Job] = []

    var models: ModelManager?
    var automate: ((String, @escaping (String) -> Void) async throws -> Void)?
    /// The Mac owner must switch this on for each sharing session before the phone can run the Mac Agent.
    @Published var allowControl = false
    private var liveFilter: Any?
    private var liveTask: Task<Void, Never>?
    private var lastViewed = Date.distantPast
    private var screenPicker: AnyObject?
    @Published private(set) var snapshot: Data?
    @Published private(set) var screenStatus = ""

    var pairingLink: String {
        guard !pairingCode.isEmpty else { return "" }
        return NovaLink.pairingLink(code: pairingCode, name: Host.current().localizedName ?? "Mac NOVA",
                                    hosts: Self.localAddresses(), port: port?.rawValue)
    }

    /// The Mac's private IPv4 addresses, offered as a fallback for phones whose Wi-Fi blocks Bonjour discovery.
    nonisolated static func localAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var found: [String] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = pointer.pointee
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  Int32(item.ifa_flags) & IFF_UP != 0, Int32(item.ifa_flags) & IFF_LOOPBACK == 0 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let text = String(cString: buffer)
            if text.hasPrefix("169.254.") || found.contains(text) { continue }
            let parts = text.split(separator: ".").compactMap { Int($0) }
            // Only private network addresses are shared.
            let isPrivate = parts.count == 4 && (parts[0] == 10 || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 192 && parts[1] == 168))
            if isPrivate { found.append(text) }
        }
        return Array(found.prefix(4))
    }

    private var capabilityList: [String] {
        var list = ["chat", "search", "screen"]
        if automate != nil { list.append("agent") }
        if models != nil { list.append("models") }
        return list
    }

    private var listener: NWListener?
    private var pairing: NovaLink.Pairing?
    private var connections: [UUID: NWConnection] = [:]
    private var workers: [UUID: (action: NovaLink.Action, task: Task<Void, Never>)] = [:]
    private var preparing = false
    private var epoch = UUID()
    private var revision = 0
    var port: NWEndpoint.Port? { listener?.port }
    private var chat: ((String, @escaping (String) -> Void) async throws -> Void)?
    private var expiry: Task<Void, Never>?

    func start(chat: @escaping (String, @escaping (String) -> Void) async throws -> Void) async {
        guard listener == nil, !preparing else { return }
        preparing = true
        let attempt = epoch
        defer { if epoch == attempt { preparing = false } }
        status = "Preparing a secure connection…"
        do {
            let identity = try await Task.detached { try Self.createIdentity() }.value
            try Task.checkCancellation()
            guard epoch == attempt else { return }
            let pairing = NovaLink.Pairing(fingerprint: identity.fingerprint, token: Self.secret())
            let server = try NWListener(using: NovaLink.parameters(identity: identity.value))
            server.service = .init(name: Host.current().localizedName ?? "Mac NOVA", type: NovaLink.service)
            server.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection, token: pairing.token) ?? connection.cancel() }
            }
            server.stateUpdateHandler = { [weak self, weak server] state in
                Task { @MainActor in
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready:
                        self.pairingCode = pairing.code
                        self.status = "Ready to connect · expires in one hour"
                    case .failed(let error):
                        self.stop()
                        self.status = error.localizedDescription
                    default: break
                    }
                }
            }
            self.chat = chat
            self.pairing = pairing
            listener = server
            server.start(queue: .global())
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3600)) } catch { return }
                self?.stop()
            }
        } catch {
            if epoch == attempt { status = error.localizedDescription }
        }
    }

    func stop() {
        epoch = UUID()
        preparing = false
        expiry?.cancel()
        expiry = nil
        listener?.cancel()
        listener = nil
        pairing = nil
        pairingCode = ""
        chat = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        for worker in workers.values { worker.task.cancel() }
        jobs.removeAll()
        allowControl = false
        clearSnapshot()
        status = "Sharing is off"
    }

    private func accept(_ connection: NWConnection, token: Data) {
        guard pairing?.token == token, connections.count < 8 else {
            connection.cancel()
            return
        }
        let id = UUID()
        connections[id] = connection
        connection.start(queue: .global())
        Task {
            let deadline = Task {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                connection.cancel()
            }
            defer {
                deadline.cancel()
                connection.cancel()
                connections[id] = nil
            }
            do {
                let request = try await NovaLink.receive(NovaLink.Request.self, from: connection)
                guard pairing?.token == token,
                      request.token.count == token.count,
                      zip(request.token, token).reduce(UInt8(0), { $0 | ($1.0 ^ $1.1) }) == 0 else { return }
                var reply = handle(request)
                reply.allowsControl = allowControl
                reply.capabilities = capabilityList
                revision += 1
                reply.revision = revision
                try await NovaLink.send(reply, on: connection)
            } catch {
                // A rejected or disconnected client has no effect on queued work.
            }
        }
    }

    private func handle(_ request: NovaLink.Request) -> NovaLink.Reply {
        guard request.version == NovaLink.version else { return .init(error: "Update NOVA on both devices.") }
        switch request.operation {
        case .status:
            break
        case .snapshot:
            lastViewed = Date()
            return .init(snapshot: snapshot)
        case .removeJob:
            if let id = request.id, let index = jobs.firstIndex(where: { $0.id == id }) {
                if jobs[index].active { workers[id]?.task.cancel() }
                jobs.remove(at: index)
            }
        case .clearJobs:
            let everything = request.prompt == "all"
            for job in jobs where everything && job.active { workers[job.id]?.task.cancel() }
            jobs.removeAll { everything || !$0.active }
        case .models, .pullModel, .cancelModel, .deleteModel:
            guard let models else { return .init(error: "Models are unavailable on this Mac.") }
            let name = request.prompt ?? ""
            var problem: String?
            switch request.operation {
            case .pullModel: problem = models.download(name)
            case .cancelModel: models.cancelDownload(name)
            case .deleteModel: problem = models.delete(name)
            default: break
            }
            Task { await models.refresh() }
            var reply = NovaLink.Reply(jobs: jobs, models: models.entries, runtime: models.info)
            reply.error = problem
            return reply
        case .cancel:
            if let id = request.id, let index = jobs.firstIndex(where: { $0.id == id && $0.active }) {
                jobs[index].state = .cancelled
                workers[id]?.task.cancel()
            }
        case .submit:
            guard let id = request.id, let action = request.action, let prompt = request.prompt,
                  !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  prompt.utf8.count <= (action == .search ? 450 : 4000) else {
                return .init(error: "Enter a shorter request.")
            }
            if action == .openApp, !NovaLink.supportedApps.contains(prompt) {
                return .init(error: "Select a supported Mac app.")
            }
            if action == .automate, !allowControl {
                return .init(jobs: jobs, error: "Turn on “Allow my iPhone to control this Mac” in NOVA’s Computer Connection window on the Mac.")
            }
            if !jobs.contains(where: { $0.id == id }) {
                guard jobs.count < 12 else { return .init(error: "This session has 12 tasks. Start a new Mac session for more.") }
                jobs.append(.init(id: id, action: action, prompt: prompt,
                                  state: action == .openApp ? .awaitingApproval : .queued))
                if action == .openApp, allowControl { reviewApp(id, approved: true) }
            }
        }
        schedule()
        return .init(jobs: jobs)
    }

    func clearFinished() { jobs.removeAll { !$0.active } }

    func reviewApp(_ id: UUID, approved: Bool) {
        guard pairing != nil,
              let job = jobs.first(where: { $0.id == id && $0.state == .awaitingApproval }),
              job.action == .openApp else { return }
        guard approved else {
            update(id) { $0.state = .cancelled }
            return
        }
        guard let app = DailyApp(rawValue: job.prompt),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier),
              NSWorkspace.shared.open(url) else {
            update(id) { $0.state = .failed; $0.result = "The Mac could not open this app." }
            return
        }
        update(id) { $0.state = .complete; $0.result = "macOS accepted the request to open \(job.prompt)." }
    }

    func shareWindow() {
        guard pairing != nil else { return }
        guard #available(macOS 14, *) else {
            screenStatus = "Window snapshots require macOS 14 or later."
            return
        }
        clearSnapshot()
        let session = epoch
        let picker = CompanionWindowPicker()
        screenPicker = picker
        screenStatus = "Choose a window in the Mac picker."
        picker.present { [weak self, weak picker] result in
            guard let self, let picker, self.epoch == session, self.screenPicker === picker else { return }
            self.screenPicker = nil
            switch result {
            case .success(let filter):
                self.liveFilter = filter
                self.lastViewed = Date()
                self.screenStatus = "Sharing this with the paired iPhone as a live view. Choose Clear Snapshot to stop."
                self.startLive()
            case .failure(let error):
                self.screenStatus = error.localizedDescription
            }
        }
    }

    @available(macOS 14, *)
    private func startLive() {
        liveTask?.cancel()
        let session = epoch
        liveTask = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                guard let self, self.epoch == session, let filter = self.liveFilter as? SCContentFilter else { return }
                if first || Date().timeIntervalSince(self.lastViewed) < 6 {
                    if let data = try? await CompanionWindowPicker.capture(filter), self.epoch == session, self.liveFilter != nil {
                        self.snapshot = data
                    }
                    first = false
                }
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    func clearSnapshot() {
        liveTask?.cancel()
        liveTask = nil
        liveFilter = nil
        if #available(macOS 14, *), let picker = screenPicker as? CompanionWindowPicker { picker.cancel() }
        screenPicker = nil
        snapshot = nil
        screenStatus = ""
    }

    private func schedule() {
        guard let chat, let token = pairing?.token else { return }
        for job in jobs where job.state == .queued {
            let limit = (job.action == .chat || job.action == .automate) ? 1 : 2
            let active = workers.values.filter { $0.action == job.action }.count
            guard active < limit else { continue }
            update(job.id) { $0.state = .running }
            let worker = Task {
                defer {
                    workers[job.id] = nil
                    schedule()
                }
                do {
                    if job.action == .chat {
                        try await chat(job.prompt) { chunk in
                            guard self.pairing?.token == token else { return }
                            self.update(job.id) { $0.result = String(($0.result + chunk).prefix(3000)) }
                        }
                    } else if job.action == .automate {
                        guard let automate, allowControl else { throw NovaError("The Mac Agent is not allowed right now.") }
                        try await automate(job.prompt) { text in
                            guard self.pairing?.token == token else { return }
                            self.update(job.id) { $0.result = String(text.suffix(3500)) }
                        }
                    } else {
                        let results = try await PlaywrightBrowser.runAsync("search", value: job.prompt)
                        try Task.checkCancellation()
                        guard pairing?.token == token else { return }
                        update(job.id) {
                            $0.result = String(results.prefix(5).map {
                                "\($0.title)\n\($0.url.absoluteString)"
                            }.joined(separator: "\n\n").prefix(3000))
                        }
                    }
                    try Task.checkCancellation()
                    guard pairing?.token == token else { return }
                    update(job.id) { $0.state = .complete }
                } catch {
                    guard pairing?.token == token else { return }
                    let cancelled = Task.isCancelled
                    update(job.id) {
                        $0.state = cancelled ? .cancelled : .failed
                        if !cancelled { $0.result = error.localizedDescription }
                    }
                }
            }
            workers[job.id] = (job.action, worker)
        }
    }

    private func update(_ id: UUID, _ change: (inout NovaLink.Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id && $0.active }) else { return }
        change(&jobs[index])
    }

    nonisolated private static func secret() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    nonisolated private static func createIdentity() throws -> (value: SecIdentity, fingerprint: Data) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nova-link-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        func openssl(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.currentDirectoryURL = folder
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw NovaLink.LinkError.identity }
        }
        try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=NOVA Link",
                     "-days", "1", "-keyout", "key.pem", "-outform", "DER", "-out", "cert.der"])
        try openssl(["rsa", "-in", "key.pem", "-outform", "DER", "-out", "key.der"])
        let certificateData = try Data(contentsOf: folder.appendingPathComponent("cert.der"))
        let keyData = try Data(contentsOf: folder.appendingPathComponent("key.der"))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        guard let certificate = SecCertificateCreateWithData(nil, certificateData as CFData),
              let key = SecKeyCreateWithData(keyData as CFData, attributes, nil),
              let identity = SecIdentityCreate(nil, certificate, key) else { throw NovaLink.LinkError.identity }
        return (identity, Data(SHA256.hash(data: certificateData)))
    }
}

struct MacCompanionView: View {
    @ObservedObject var companion: MacCompanion
    let chat: (String, @escaping (String) -> Void) async throws -> Void
    @State private var starting = false

    private func qr(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Computer Connection").font(.title2.bold())
            Text(companion.status)
            if companion.pairingCode.isEmpty {
                Button("Start Sharing") {
                    starting = true
                    Task {
                        await companion.start(chat: chat)
                        starting = false
                    }
                }.disabled(starting)
            } else {
                if let image = qr(companion.pairingLink) {
                    VStack(spacing: 6) {
                        Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                            .frame(width: 190, height: 190).padding(10).background(.white, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityLabel("Pairing QR code")
                        Text("On your iPhone: NOVA → Computer Connection → Scan QR code")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
                Toggle("Allow my iPhone to control this Mac", isOn: $companion.allowControl)
                    .toggleStyle(.switch)
                Text(companion.allowControl
                     ? "The phone can now send tasks to NOVA’s Mac Agent, which can click, type and open apps. Sending or deleting still asks you first. Stop Sharing turns this off."
                     : "Off: the phone can chat and search, but cannot control this Mac.")
                    .font(.caption).foregroundStyle(companion.allowControl ? Color.orange : Color.secondary)
                HStack {
                    Button("Share Screen or Window") { companion.shareWindow() }
                    Button("Clear Snapshot") { companion.clearSnapshot() }
                    Spacer()
                    Button("Stop Sharing", role: .destructive) { companion.stop() }
                }
                if !companion.screenStatus.isEmpty {
                    Text(companion.screenStatus).font(.caption)
                }
            }
            if !companion.jobs.isEmpty {
                HStack {
                    Text("Tasks").font(.headline)
                    Spacer()
                    Button("Clear finished") { companion.clearFinished() }.controlSize(.small)
                }
            }
            List(companion.jobs) { job in
                VStack(alignment: .leading) {
                    Text(job.prompt).lineLimit(2)
                    Text(job.state == .awaitingApproval ? "Awaiting Mac approval" : job.state.rawValue.capitalized)
                        .font(.caption).foregroundStyle(.secondary)
                    if job.state == .awaitingApproval {
                        HStack {
                            Button("Open \(job.prompt)") { companion.reviewApp(job.id, approved: true) }
                            Button("Decline", role: .cancel) { companion.reviewApp(job.id, approved: false) }
                        }.buttonStyle(.borderless)
                    }
                }
            }
            if !companion.pairingCode.isEmpty {
                HStack(spacing: 8) {
                    Text("Code: " + companion.pairingCode).font(.caption2.monospaced()).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(companion.pairingCode, forType: .string)
                    }.controlSize(.small)
                }
                Text("Anyone who has the QR code or this code can use this session. Stop Sharing makes both invalid.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(20).frame(width: 440, height: 680)
    }
}
