import Network
import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import VisionKit

@MainActor
final class MacLinkModel: ObservableObject {
    @Published var results: [NWBrowser.Result] = []
    @Published var selected: NWEndpoint?
    @Published var code = ""
    @Published var jobs: [RovaLink.Job] = []
    @Published var notice = ""
    @Published var connected = false
    @Published var models: [RovaLink.ModelInfo] = []
    @Published var runtime: RovaLink.RuntimeInfo?
    @Published var allowsControl = false
    private var browser: NWBrowser?
    private var pairing: RovaLink.Pairing?
    private var linkID = UUID()
    private var revision = 0

    func browse() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: RovaLink.service, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard self?.browser === browser else { return }
                self?.results = results.sorted { $0.endpoint.debugDescription < $1.endpoint.debugDescription }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard self?.browser === browser else { return }
                if case .failed(let error) = state { self?.notice = error.localizedDescription }
                if case .waiting = state { self?.notice = "Check Rova’s Local Network permission and Wi-Fi." }
            }
        }
        self.browser = browser
        browser.start(queue: .global())
    }

    func pauseDiscovery() {
        browser?.cancel()
        browser = nil
        results = []
    }

    func connect() async {
        guard selected != nil, let pair = RovaLink.Pairing(code: code) else {
            notice = "Select your Mac and paste its pairing code."
            return
        }
        revision = 0
        pairing = pair
        if await request(.status) {
            connected = true
            code = ""
        } else {
            pairing = nil
        }
    }

    /// Connects from a scanned QR link. Picks the Mac named in the link, or the only Mac found nearby.
    func connect(scanned text: String) async {
        guard let pair = RovaLink.parsePairing(text) else {
            notice = "That QR code is not a Rova pairing code."
            return
        }
        notice = "Looking for your Mac…"
        for _ in 0..<25 {
            let match = results.first { result in
                if case .service(let name, _, _, _) = result.endpoint { return name == pair.name }
                return false
            } ?? (results.count == 1 ? results.first : nil)
            if let match {
                selected = match.endpoint
                code = pair.code
                await connect()
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        notice = "Could not find that Mac on this Wi‑Fi. Check that both devices are on the same network."
    }

    func disconnect() {
        linkID = UUID()
        connected = false
        pairing = nil
        jobs = []
        models = []
        runtime = nil
        allowsControl = false
        notice = ""
    }

    func windowSnapshot() async throws -> Data? {
        guard connected, let endpoint = selected, let pairing else { throw RovaLink.LinkError.frame }
        let currentLink = linkID
        let request = RovaLink.Request(token: pairing.token, operation: .snapshot)
        let reply = try await RovaLink.exchange(request, endpoint: endpoint, pairing: pairing)
        guard currentLink == linkID else { throw CancellationError() }
        if let error = reply.error { throw NSError(domain: error, code: 1, userInfo: [NSLocalizedDescriptionKey: error]) }
        return reply.snapshot
    }

    @discardableResult
    func request(_ operation: RovaLink.Request.Operation, id: UUID? = nil,
                 action: RovaLink.Action? = nil, prompt: String? = nil) async -> Bool {
        guard let endpoint = selected, let pairing else { return false }
        let currentLink = linkID
        do {
            let request = RovaLink.Request(token: pairing.token, operation: operation, id: id, action: action, prompt: prompt)
            let reply = try await RovaLink.exchange(request, endpoint: endpoint, pairing: pairing)
            guard !Task.isCancelled, currentLink == linkID else { return false }
            if reply.revision >= revision {
                revision = reply.revision
                if reply.error == nil { jobs = reply.jobs }
                if let list = reply.models { models = list }
                if let info = reply.runtime { runtime = info }
                if let allowed = reply.allowsControl { allowsControl = allowed }
                notice = reply.error ?? ""
            }
            return reply.error == nil
        } catch {
            if !Task.isCancelled && currentLink == linkID { notice = error.localizedDescription }
            return false
        }
    }
}

struct ComputerConnection: View {
    @ObservedObject var model: MacLinkModel
    @SceneStorage("rova.mac.draft") private var draft = ""
    @State private var sending = false
    @State private var pendingID: UUID?
    @State private var pendingDraft = ""
    @State private var selectedApp = RovaLink.supportedApps[0]
    @State private var pendingAction = RovaLink.Action.chat
    @State private var scanning = false

    var body: some View {
        Form {
            if model.connected {
                Section("Mac Rova") {
                    NavigationLink { MacChatView(model: model) } label: { Label("Mac Chat", systemImage: "bubble.left.and.bubble.right") }
                    NavigationLink { jobForm(.search) } label: { Label("Public Web Search", systemImage: "magnifyingglass") }
                    NavigationLink { MacAgentView(model: model) } label: { Label("Mac Agent (Automation)", systemImage: "cursorarrow.motionlines") }
                    NavigationLink { MacScreenView(model: model) } label: { Label("See My Mac (Live)", systemImage: "display") }
                    NavigationLink { activity } label: { Label("Tasks and Activity", systemImage: "list.bullet") }
                    Button("Disconnect", role: .destructive) { model.disconnect() }
                }
            } else {
                Section("Pair with a Mac") {
                    Button("Scan QR code from your Mac", systemImage: "qrcode.viewfinder") { scanning = true }
                        .disabled(sending)
                    Text("On the Mac, open Rova → Computer Connection, then choose Start Sharing. Point the camera at the QR code.")
                        .font(.footnote)
                }
                Section("Connection check") {
                    LabeledContent("Macs found on this Wi‑Fi", value: "\(model.results.count)")
                    ForEach(model.results, id: \.endpoint) { Text(name($0.endpoint)).font(.footnote) }
                    if model.results.isEmpty {
                        Text("None found. Make sure the Mac has pressed Start Sharing, both devices are on the same Wi‑Fi, and Local Network is allowed for Rova in iOS Settings → Privacy & Security → Local Network.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Search again", systemImage: "arrow.clockwise") { model.pauseDiscovery(); model.browse() }
                }
                Section {
                    DisclosureGroup("Enter the code instead") {
                        Picker("Nearby Mac", selection: $model.selected) {
                            Text("Select a Mac").tag(nil as NWEndpoint?)
                            ForEach(model.results, id: \.endpoint) { result in
                                Text(name(result.endpoint)).tag(Optional(result.endpoint))
                            }
                        }
                        SecureField("Paste pairing code", text: $model.code).textInputAutocapitalization(.never)
                        Button("Connect") {
                            sending = true
                            Task {
                                await model.connect()
                                sending = false
                            }
                        }.disabled(sending)
                    }
                }
            }
            if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.secondary) }
        }
        .navigationTitle("Computer Connection")
        .sheet(isPresented: $scanning) {
            NavigationStack {
                Group {
                    if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                        QRScanner { text in
                            scanning = false
                            sending = true
                            Task {
                                await model.connect(scanned: text)
                                sending = false
                            }
                        }.ignoresSafeArea()
                    } else {
                        ContentUnavailableView("Camera unavailable", systemImage: "camera",
                            description: Text("Allow camera access for Rova in Settings, or enter the code instead."))
                    }
                }
                .navigationTitle("Scan the Mac’s QR code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } } }
            }
        }
        .task { model.browse() }
        .onDisappear { model.pauseDiscovery() }
    }

    private func jobForm(_ kind: RovaLink.Action) -> some View {
        Form {
            TextField(kind == .chat ? "Message the Mac" : "Search public websites", text: $draft, axis: .vertical)
            Button("Submit") {
                submit(draft.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind)
            }.disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            NavigationLink("View Tasks") { activity }
            if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.secondary) }
        }
        .navigationTitle(kind == .chat ? "Mac Chat" : "Public Web Search")
    }

    private func submit(_ text: String, kind: RovaLink.Action) {
        let id = text == pendingDraft && kind == pendingAction ? (pendingID ?? UUID()) : UUID()
        pendingID = id
        pendingDraft = text
        pendingAction = kind
        sending = true
        Task {
            if await model.request(.submit, id: id, action: kind, prompt: text) {
                if kind != .openApp && draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
                pendingID = nil
            }
            sending = false
        }
    }

    private var activity: some View {
        let list = Array(model.jobs.reversed())
        return List {
            if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.secondary) }
            if list.isEmpty {
                ContentUnavailableView("No tasks yet", systemImage: "list.bullet")
            }
            ForEach(list) { job in
                VStack(alignment: .leading, spacing: 8) {
                    Label(job.action.title, systemImage: job.action.symbol).font(.caption.bold()).foregroundStyle(.secondary)
                    Text(job.prompt).font(.headline).lineLimit(3)
                    Text(job.state == .awaitingApproval ? "Awaiting Mac approval" : job.state.rawValue.capitalized).font(.caption)
                    if !job.result.isEmpty { Text(job.result).textSelection(.enabled) }
                    if job.active {
                        Button("Stop task", role: .destructive) {
                            Task { await model.request(.cancel, id: job.id) }
                        }.buttonStyle(.borderless)
                    }
                }
            }
            .onDelete { offsets in
                for index in offsets { Task { await model.request(.removeJob, id: list[index].id) } }
            }
        }
        .navigationTitle("Tasks and Activity")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Clear", systemImage: "trash") {
                    Button("Clear finished tasks") { Task { await model.request(.clearJobs, prompt: "finished") } }
                    Button("Stop everything and clear all", role: .destructive) {
                        Task { await model.request(.clearJobs, prompt: "all") }
                    }
                }.disabled(list.isEmpty)
            }
        }
        .task {
            while !Task.isCancelled && model.connected {
                await model.request(.status)
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func name(_ endpoint: NWEndpoint) -> String {
        if case .service(let name, _, _, _) = endpoint { return name }
        return "Mac Rova"
    }
}


extension RovaLink.Action {
    var title: String {
        switch self {
        case .chat: return "Mac chat"
        case .search: return "Web search"
        case .openApp: return "Open app"
        case .automate: return "Mac Agent"
        }
    }
    var symbol: String {
        switch self {
        case .chat: return "bubble.left"
        case .search: return "magnifyingglass"
        case .openApp: return "app.badge"
        case .automate: return "cursorarrow.motionlines"
        }
    }
}

/// A near-real-time view of the window or screen the Mac chose to share. It refreshes about once a second.
private struct LiveMacView: View {
    @ObservedObject var model: MacLinkModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: UIImage?
    @State private var notice = ""
    @State private var paused = false
    @State private var frames = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Live view of the paired Mac")
            } else {
                Text("On your Mac, open Rova → Computer Connection and choose Share Screen or Window.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Label(paused ? "Paused" : (image == nil ? "Waiting" : "Live"),
                      systemImage: paused ? "pause.circle" : "dot.radiowaves.left.and.right")
                    .font(.caption.bold()).foregroundStyle(paused || image == nil ? Color.secondary : Color.green)
                Spacer()
                Button(paused ? "Resume" : "Pause") { paused.toggle() }.font(.caption)
            }
            if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: scenePhase == .active && !paused) {
            guard scenePhase == .active, !paused else { return }
            while !Task.isCancelled && model.connected {
                do {
                    let data = try await model.windowSnapshot()
                    try Task.checkCancellation()
                    image = data.flatMap { UIImage(data: $0) }
                    notice = image == nil ? "The Mac is not sharing a screen or window." : ""
                    frames += 1
                } catch {
                    if Task.isCancelled { return }
                    notice = error.localizedDescription
                    try? await Task.sleep(for: .seconds(2))
                }
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { image = nil } }
        .onDisappear { image = nil }
    }
}

private struct MacScreenView: View {
    @ObservedObject var model: MacLinkModel
    var body: some View {
        ScrollView { LiveMacView(model: model).padding() }
            .navigationTitle("See My Mac")
    }
}

/// Voice, photo and text entry shared by the Mac screens.
private struct MacComposer: View {
    let placeholder: String
    let actionLabel: String
    let busy: Bool
    let onSend: (String, Bool) -> Void
    @State private var draft = ""
    @State private var fromVoice = false
    @State private var photo: PhotosPickerItem?
    @State private var attachment = ""
    @State private var notice = ""
    @StateObject private var voice = PhoneVoice()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
            if !attachment.isEmpty {
                Button("Remove photo text", systemImage: "xmark.circle") { attachment = ""; photo = nil }.font(.caption)
            }
            TextField(placeholder, text: $draft, axis: .vertical).lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
            HStack {
                PhotosPicker(selection: $photo, matching: .images) { Label("Photo", systemImage: "photo") }
                Button(voice.recording ? "Finish" : "Dictate", systemImage: voice.recording ? "stop.circle.fill" : "mic") {
                    if voice.recording { voice.stop() }
                    else { voice.start(onText: { draft = $0; fromVoice = true }, onError: { notice = $0 }) }
                }
                Spacer()
                Button(actionLabel) {
                    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    let body = attachment.isEmpty ? text : text + "\n\nText from photo:\n" + String(attachment.prefix(1600))
                    onSend(body, fromVoice)
                    draft = ""; attachment = ""; photo = nil; fromVoice = false; notice = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || voice.recording || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .font(.subheadline)
        }
        .padding().background(.bar)
        .task(id: photo) {
            guard let photo else { return }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self) else { notice = "Could not load the photo."; return }
                let text = try await PhoneOCR.text(from: data)
                attachment = text
                notice = text.isEmpty ? "No readable text was found." : "Photo text is ready to send."
            } catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
        .onDisappear { voice.stop() }
    }
}

private struct MacChatView: View {
    @ObservedObject var model: MacLinkModel
    @AppStorage("rova.autoRead") private var autoRead = false
    @AppStorage("rova.voice") private var voiceID = ""
    @State private var speaker = AVSpeechSynthesizer()
    @State private var sending = false
    @State private var spoken = Set<UUID>()
    @State private var spokeAloud = Set<UUID>()

    private var chats: [RovaLink.Job] { model.jobs.filter { $0.action == .chat } }

    private func speak(_ text: String) {
        speaker.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: voiceID) ?? AVSpeechSynthesisVoice(language: "en-US")
        speaker.speak(utterance)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if chats.isEmpty {
                        ContentUnavailableView("Chat with your Mac", systemImage: "desktopcomputer",
                            description: Text("Ask a question, dictate it, or send text from a photo. Mac Rova answers."))
                    }
                    ForEach(chats) { job in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(job.prompt).padding(10).frame(maxWidth: .infinity, alignment: .trailing)
                                .background(.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                            if job.result.isEmpty && job.active {
                                HStack { ProgressView(); Text(job.state == .queued ? "Waiting in the Mac’s queue…" : "Mac is thinking…") }
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if !job.result.isEmpty {
                                Text(job.result).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                            }
                            HStack {
                                if job.active { Button("Stop", role: .destructive) { Task { await model.request(.cancel, id: job.id) } } }
                                if !job.result.isEmpty {
                                    Button("Read reply", systemImage: "speaker.wave.2") { speak(job.result) }
                                }
                                if job.state == .failed || job.state == .cancelled {
                                    Text(job.state.rawValue.capitalized).foregroundStyle(.orange)
                                }
                            }.font(.caption).buttonStyle(.borderless)
                        }
                        .id(job.id)
                    }
                    if !model.notice.isEmpty { Text(model.notice).font(.footnote).foregroundStyle(.orange) }
                }
                .padding()
            }
            .onChange(of: chats.last?.result) { _, _ in if let id = chats.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
        }
        .navigationTitle("Mac Chat")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Toggle(isOn: $autoRead) {
                    Label("Read replies aloud", systemImage: autoRead ? "speaker.wave.2.fill" : "speaker.slash")
                }.toggleStyle(.button)
            }
        }
        .safeAreaInset(edge: .bottom) {
            MacComposer(placeholder: "Message the Mac", actionLabel: "Send", busy: sending) { text, voiceMade in
                let id = UUID()
                if voiceMade { spokeAloud.insert(id) }
                sending = true
                Task {
                    _ = await model.request(.submit, id: id, action: .chat, prompt: String(text.prefix(1900)))
                    sending = false
                }
            }
        }
        .task {
            while !Task.isCancelled && model.connected {
                await model.request(.status)
                for job in chats where job.state == .complete && !spoken.contains(job.id) {
                    spoken.insert(job.id)
                    if autoRead || spokeAloud.contains(job.id) { speak(job.result) }
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onDisappear { speaker.stopSpeaking(at: .immediate) }
    }
}

private struct MacAgentView: View {
    @ObservedObject var model: MacLinkModel
    @State private var sending = false

    private var runs: [RovaLink.Job] { model.jobs.filter { $0.action == .automate } }

    var body: some View {
        List {
            Section {
                Label(model.allowsControl ? "The Mac allows control" : "The Mac does not allow control yet",
                      systemImage: model.allowsControl ? "checkmark.shield.fill" : "lock.fill")
                    .foregroundStyle(model.allowsControl ? Color.green : Color.orange)
                if !model.allowsControl {
                    Text("On the Mac, open Rova → Computer Connection and switch on “Allow my iPhone to control this Mac”.")
                        .font(.footnote)
                }
                Text("Tell the agent what to do, for example “Open Notes and write a shopping list”. It runs on the Mac with the same safety checks as Mac Rova, and anything that sends, deletes or buys asks on the Mac first.")
                    .font(.footnote)
            }
            Section("Live view of the Mac") { LiveMacView(model: model) }
            Section("Agent runs") {
                if runs.isEmpty { Text("No runs yet.").foregroundStyle(.secondary) }
                ForEach(Array(runs.reversed())) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(job.prompt).font(.headline)
                        Text(job.state == .awaitingApproval ? "Awaiting Mac approval" : job.state.rawValue.capitalized)
                            .font(.caption).foregroundStyle(.secondary)
                        if !job.result.isEmpty { Text(job.result).font(.callout).textSelection(.enabled) }
                        if job.active {
                            Button("Stop the agent", role: .destructive) { Task { await model.request(.cancel, id: job.id) } }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.orange).font(.footnote) }
            }
        }
        .navigationTitle("Mac Agent")
        .safeAreaInset(edge: .bottom) {
            MacComposer(placeholder: "What should the Mac do?", actionLabel: "Run", busy: sending || !model.allowsControl) { text, _ in
                sending = true
                Task {
                    _ = await model.request(.submit, id: UUID(), action: .automate, prompt: String(text.prefix(1900)))
                    sending = false
                }
            }
        }
        .task {
            while !Task.isCancelled && model.connected {
                await model.request(.status)
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced, recognizesMultipleItems: false,
                                                   isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { try? controller.startScanning() }
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        if !controller.isScanning { try? controller.startScanning() }
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var finished = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue {
                    finished = true
                    dataScanner.stopScanning()
                    onCode(text)
                    return
                }
            }
        }
    }
}
