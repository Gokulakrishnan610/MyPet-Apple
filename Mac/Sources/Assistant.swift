import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class Assistant: ObservableObject {
    @Published var messages: [Message] = []
    @Published var draft = "" {
        didSet { if draft.isEmpty { petVoiceDraft = false } }
    }
    @Published var route: Route = .auto
    @Published var busy = false
    @Published var listening = false
    @Published var transcribing = false
    @Published private(set) var wakeEnabled = UserDefaults.standard.bool(forKey: "wakeEnabled")
    @Published private(set) var wakeStatus = ""
    @Published var mailDraft: MailDraft?
    @Published var timerFinished = false
    @Published var showWakeIdlePrompt = false
    @Published private(set) var petVoiceWorkStarted: Date?
    var onWake: (() -> Void)?
    var onWakeRequest: (() -> Void)?
    @Published var autoRead = false {
        didSet { UserDefaults.standard.set(autoRead, forKey: "autoRead") }
    }
    @Published var readVoiceReplies = UserDefaults.standard.object(forKey: "readVoiceReplies") as? Bool ?? true {
        didSet { UserDefaults.standard.set(readVoiceReplies, forKey: "readVoiceReplies") }
    }
    @Published private(set) var voicePreviewError: String?
    @Published var error: String?
    @Published private(set) var webRetryPrompt: String?
    @Published var activity = "Ready"
    @Published var attachment: URL?
    @Published var showSettings = false
    @Published var petVisible = UserDefaults.standard.object(forKey: "petVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(petVisible, forKey: "petVisible") }
    }
    @Published var petStyle = PetStyle.ember {
        didSet { UserDefaults.standard.set(petStyle.rawValue, forKey: "petStyle") }
    }
    /// Pet reactions: a short celebration after a finished task, a worried look after an error.
    @Published private(set) var celebrated: Date?
    @Published private(set) var worried: Date?
    @Published private(set) var lastActive = Date()
    @Published var showOnboarding = !UserDefaults.standard.bool(forKey: "onboarded")
    @Published var memory = "" {
        didSet { UserDefaults.standard.set(memory, forKey: "localMemory") }
    }
    @Published var cloudConsent = false
    @Published var visionConsent = false
    @Published var temperature = 0.35 {
        didSet { UserDefaults.standard.set(temperature, forKey: "temperature") }
    }
    @Published var primary = ModelConfig.current.primary {
        didSet { UserDefaults.standard.set(primary, forKey: "primary") }
    }
    @Published var speechLocale = "en-US" {
        didSet { UserDefaults.standard.set(speechLocale, forKey: "speechLocale") }
    }

    /// Both engines use NOVA's Mac tools. Claude is an explicit opt-in.
    @Published var usesClaude = false {
        didSet { UserDefaults.standard.set(usesClaude, forKey: "usesClaudeAgent") }
    }
    @Published var agentModel = AgentModel.sonnet {
        didSet { UserDefaults.standard.set(agentModel.rawValue, forKey: "agentModel") }
    }
    /// Local model that plans and operates apps. Empty means "pick the best one installed".
    @Published var localAgentModel = UserDefaults.standard.string(forKey: "localAgentModel") ?? "" {
        didSet { UserDefaults.standard.set(localAgentModel, forKey: "localAgentModel") }
    }
    /// Local model for coding requests. Empty means "pick the best one installed".
    @Published var codingModel = UserDefaults.standard.string(forKey: "codingModel") ?? "" {
        didSet { UserDefaults.standard.set(codingModel, forKey: "codingModel") }
    }
    /// Model used when another model declines an ordinary request. Empty means "pick an installed open model".
    @Published var retryModel = UserDefaults.standard.string(forKey: "retryModel") ?? "" {
        didSet { UserDefaults.standard.set(retryModel, forKey: "retryModel") }
    }
    /// Off by default: Local mode never suggests sending a request to Claude unless the user turns this on.
    @Published var suggestClaude = UserDefaults.standard.bool(forKey: "suggestClaude") {
        didSet {
            UserDefaults.standard.set(suggestClaude, forKey: "suggestClaude")
            if !suggestClaude { webRetryPrompt = nil }
        }
    }

    static let agentPreference = ["qwen3:4b-instruct", "qwen3:4b-instruct-2507-q4_K_M", "qwen2.5:3b", "llama3.2:3b", "phi4-mini",
                                  "gemma3:4b", "qwen3:4b", "qwen2.5:7b", "dolphin3:8b", "dolphin-phi:2.7b", "qwen3:1.7b", "qwen2.5:1.5b"]
    static let codingPreference = ["qwen2.5-coder:7b", "qwen2.5-coder:3b", "qwen2.5-coder:1.5b", "qwen3:4b-instruct",
                                   "qwen2.5:3b", "deepseek-coder:1.3b", "qwen2.5:1.5b"]

    /// The models a local request will use, given what is installed.
    func resolvedModels() -> TaskRunner.Models {
        let installed = Set(models.installedNames)
        func best(_ chosen: String, _ preference: [String], fallback: String) -> String {
            if !chosen.isEmpty, chosen == AppleModel.id || installed.contains(chosen) { return chosen }
            return preference.first(where: installed.contains) ?? fallback
        }
        let agent = best(localAgentModel, Self.agentPreference, fallback: primary)
        // Auto answers with the strongest installed model; Primary and Secondary use the chosen model.
        let configured = route == .primary ? primary : route == .secondary ? ModelConfig.current.secondary : agent
        // A chat model that was never downloaded should not stop the agent: answer with the planning model instead.
        let chat = configured == AppleModel.id || installed.isEmpty || installed.contains(configured) ? configured : agent
        let openModels = ["dolphin3:8b", "dolphin-phi:2.7b", "dolphin-mistral:7b", "dolphin-llama3:8b"]
        let retry = installed.contains(retryModel) ? retryModel
            : openModels.first(where: installed.contains)
            ?? installed.sorted().first { $0.contains("dolphin") || $0.contains("abliterated") || $0.contains("uncensored") }
        let fast = EverydaySettings.fastModel && route == .auto && localAgentModel.isEmpty
            ? ["qwen2.5:3b", "llama3.2:3b", "qwen2.5:1.5b", "gemma3:1b-it-qat"].first(where: { installed.contains($0) && $0 != agent }) : nil
        return TaskRunner.Models(chat: chat, agent: agent, coding: best(codingModel, Self.codingPreference, fallback: agent), retry: retry, fast: fast)
    }
    private var agentSession: String? {
        get { UserDefaults.standard.string(forKey: "agentSession") }
        set { UserDefaults.standard.set(newValue, forKey: "agentSession") }
    }
    private let agent = AgentBrain()
    /// True when the current request was spoken (wake word or dictation). The reply is then spoken back.
    private var voiceRequest = false
    private var petVoiceDraft = false
    private let voice = Voice()
    private let wake = WakeListener()
    private let runtime = LocalRuntime()
    lazy var models = ModelManager(runtime: runtime)
    lazy var queue = TaskQueue(assistant: self)
    @Published var showQueue = false
    private var generation: Task<Void, Never>?
    private var dictation: Task<Void, Never>?
    private let folder = URL.applicationSupportDirectory.appending(path: "NOVA", directoryHint: .isDirectory)
    private var history: URL { folder.appending(path: "history.json") }
    private let systemPrompt = """
        You are NOVA, a concise local personal assistant. Reply in English by default.
        Reply in Tamil when requested or when the user writes primarily in Tamil.
        You can explain and plan. Never claim you performed external actions.
        """

    init() {
        let defaults = UserDefaults.standard
        autoRead = defaults.bool(forKey: "autoRead")
        petStyle = PetStyle(rawValue: defaults.string(forKey: "petStyle") ?? "") ?? .ember
        memory = String((defaults.string(forKey: "localMemory") ?? "").prefix(500))
        if let value = defaults.object(forKey: "temperature") as? Double { temperature = value }
        if let value = defaults.string(forKey: "primary"), !value.isEmpty { primary = value }
        if let value = defaults.string(forKey: "speechLocale") { speechLocale = value }
        usesClaude = defaults.bool(forKey: "usesClaudeAgent")
        agentModel = AgentModel(rawValue: defaults.string(forKey: "agentModel") ?? "") ?? .sonnet
        startScheduler()
        ClipboardHistory.shared.start()
        if let unfinished = RunState.load() {
            let done = unfinished.finished.count
            messages.append(Message(role: "assistant", content: "Your last task stopped after \(done) of \(unfinished.steps.count) steps: “\(unfinished.prompt.prefix(120))”. Say “resume” to finish it."))
        }
        if FileManager.default.fileExists(atPath: history.path) {
            do {
                messages = try JSONDecoder().decode([Message].self, from: Data(contentsOf: history))
            } catch {
                self.error = "Saved chat could not be read."
            }
        }
    }

    func companionChat(_ prompt: String, onText: @escaping (String) -> Void) async throws {
        if primary != AppleModel.id { try await runtime.ensureRunning() }
        try await ModelClient.stream(route: .primary, model: primary, messages: [
            ["role": "system", "content": "You are NOVA. Reply in English. Give advice without claiming to take actions."],
            ["role": "user", "content": prompt],
        ], temperature: temperature, thinking: false, image: nil, onText: onText)
    }

    /// Runs a task sent from the paired iPhone with the same agent the Mac uses, reporting each step as text.
    func companionAgent(_ prompt: String, onText: @escaping (String) -> Void) async throws {
        guard !busy else { throw NovaError("Mac NOVA is busy with another request.") }
        busy = true
        activity = "Running a request from your iPhone…"
        var order: [String] = []
        var steps: [String: AgentStep] = [:]
        var answer = ""
        func render() -> String {
            let lines = order.compactMap { steps[$0] }.map { step -> String in
                let mark = step.state == .done ? "✓" : (step.state == .failed ? "✕" : "…")
                return "\(mark) \(step.title)" + (step.detail.isEmpty ? "" : " — " + step.detail)
            }
            return (lines + (answer.isEmpty ? [] : ["", answer])).joined(separator: "\n")
        }
        let handlers = AgentBrain.Handlers(
            session: { _ in },
            text: { text in answer = answer.isEmpty ? text : answer + "\n\n" + text; onText(render()) },
            final: { text in if answer.isEmpty { answer = text }; onText(render()) },
            step: { step in
                if steps[step.id] == nil { order.append(step.id) }
                steps[step.id] = step
                onText(render())
            },
            status: { _ in })
        defer {
            busy = false
            activity = "Ready"
            try? FileManager.default.removeItem(at: NovaTools.stopFile)
            AgentCursor.shared.stop()
        }
        do {
            try FileManager.default.createDirectory(at: NovaTools.agentFolder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try? FileManager.default.removeItem(at: NovaTools.stopFile)
            if usesClaude {
                try await agent.run(prompt: prompt, session: nil, model: agentModel, handlers: handlers)
            } else {
                if primary != AppleModel.id { try await runtime.ensureRunning() }
                if models.installedNames.isEmpty { await models.refresh() }
                let model = resolvedModels().agent
                try await LocalAgent.run(prompt: prompt, model: model, context: memory, handlers: handlers)
            }
        } catch {
            if Task.isCancelled { FileManager.default.createFile(atPath: NovaTools.stopFile.path, contents: nil) }
            throw error
        }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(messages.filter { $0.isPrivateResult != true }).write(to: history, options: .atomic)
        } catch {
            self.error = "Chat could not be saved. \(error.localizedDescription)"
        }
    }

    /// Speaks the reply when the request was voice, or when "Read replies aloud" is on.
    func speakReplyIfNeeded() {
        defer { voiceRequest = false }
        guard autoRead || (voiceRequest && readVoiceReplies) else { return }
        speak()
    }

    func notePetWorkStarted() {
        webRetryPrompt = nil
        petVoiceWorkStarted = petVoiceDraft ? .now : nil
        petVoiceDraft = false
    }

    func clear() {
        guard !busy else { return }
        messages.removeAll()
        webRetryPrompt = nil
        agentSession = nil
        save()
    }

    func researchWeb(_ query: String) {
        guard !busy, !listening, !transcribing else { return }
        runAgent(draft.trimmingCharacters(in: .whitespacesAndNewlines), researchQuery: query)
    }

    func retryWebWithClaude() {
        guard !busy, !listening, !transcribing, draft.isEmpty, let prompt = webRetryPrompt else { return }
        usesClaude = true
        runAgent(prompt)
    }

    private func runAgent(_ request: String, researchQuery: String? = nil) {
        let cloud = usesClaude
        // Secrets never reach a model, Claude, or saved history. The local runner explains why it skipped them.
        let hadSecret = Credentials.containsSecret(request)
        let prompt = Credentials.redact(request)
        let localModel = resolvedModels().chat
        let recent = cloud ? [] : contextHistory(budget: 1200, includeActions: false)
        let longTerm = cloud ? "" : LongMemory.digest()
        let context = ([memory, longTerm].filter { !$0.isEmpty } + recent.map { "\($0.role): \($0.content)" }).joined(separator: "\n")
        wake.suspendInput()
        stopDictation()
        voice.stopSpeaking()
        error = nil
        webRetryPrompt = nil
        busy = true
        activity = cloud ? "Starting Claude Code…" : "Starting local agent…"
        messages.append(Message(role: "user", content: prompt))
        messages.append(Message(role: "assistant", content: "", steps: []))
        draft = ""
        let index = messages.count - 1
        let handlers = AgentBrain.Handlers(
            session: { [weak self] in self?.agentSession = $0 },
            text: { [weak self] text in
                guard let self, messages.indices.contains(index) else { return }
                let current = messages[index].content
                messages[index].content = current.isEmpty ? text : current + "\n\n" + text
            },
            final: { [weak self] text in
                guard let self, messages.indices.contains(index) else { return }
                if messages[index].content.isEmpty { messages[index].content = text }
            },
            step: { [weak self] step in
                guard let self, messages.indices.contains(index) else { return }
                if !cloud { messages[index].isPrivateResult = true }
                var steps = messages[index].steps ?? []
                if let at = steps.firstIndex(where: { $0.id == step.id }) { steps[at] = step } else { steps.append(step) }
                messages[index].steps = steps
            },
            status: { [weak self] in self?.activity = $0 })
        generation = Task {
            do {
                if cloud {
                    if hadSecret { handlers.text(Credentials.refusal) }
                    try await agent.run(prompt: prompt, session: agentSession, model: agentModel, handlers: handlers)
                } else {
                    try FileManager.default.createDirectory(at: NovaTools.agentFolder, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    try? FileManager.default.removeItem(at: NovaTools.stopFile)
                    if let query = researchQuery {
                        do { try await runtime.ensureRunning() } catch { try Task.checkCancellation() }
                        let outcome: WebResearch.Outcome
                        do {
                            outcome = try await WebResearch.run(request: prompt, query: query, model: localModel, handlers: handlers)
                        } catch {
                            await ModelClient.unloadLocalModel(localModel)
                            throw error
                        }
                        await ModelClient.unloadLocalModel(localModel)
                        try Task.checkCancellation()
                        messages[index].content = outcome.text
                        messages[index].webSources = outcome.sources
                        messages[index].isPrivateResult = true
                        if !outcome.verified && suggestClaude { webRetryPrompt = prompt }
                    } else {
                        try await runtime.ensureRunning()
                        if models.installedNames.isEmpty { await models.refresh() }
                        let outcome = try await TaskRunner.run(prompt: request, models: resolvedModels(), context: context,
                                                               memory: memory, handlers: handlers)
                        try Task.checkCancellation()
                        messages[index].content = outcome.text
                        if !outcome.sources.isEmpty { messages[index].webSources = outcome.sources }
                        // Results that read apps, pages or stores stay out of saved history; plain answers are kept.
                        messages[index].isPrivateResult = outcome.usedTools
                        if outcome.unverifiedWeb && suggestClaude { webRetryPrompt = prompt }
                    }
                }
                activity = "Ready"
                celebrated = .now
                speakReplyIfNeeded()
            } catch is CancellationError {
                activity = "Stopped"
            } catch {
                worried = .now
                activity = "Agent stopped"
                if Task.isCancelled || FileManager.default.fileExists(atPath: NovaTools.stopFile.path) {
                    activity = "Stopped"
                } else {
                    let message = error.localizedDescription
                    self.error = cloud || !suggestClaude || message.localizedCaseInsensitiveContains("Claude")
                        ? message : message + " You can switch to Claude to continue."
                }
            }
            if messages.indices.contains(index) {
                if messages[index].content.isEmpty {
                    messages[index].content = activity == "Stopped" ? "Stopped." : "I couldn’t finish that."
                }
                // A turn that was cut off leaves no step spinning.
                messages[index].steps = messages[index].steps?.map { step in
                    var step = step
                    if step.state == .running { step.state = .failed }
                    return step
                }
            }
            try? FileManager.default.removeItem(at: NovaTools.stopFile)
            AgentCursor.shared.stop()
            save()
            generation = nil
            busy = false
            lastActive = .now
        }
    }

    /// Images go to the image model; PDFs, Word and text files are answered from their text.
    func pickImage() {
        guard !busy else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.png, .jpeg, .heic, .webP, .pdf, .plainText, .rtf, .html, .json, .sourceCode,
                                      UTType(filenameExtension: "md") ?? .plainText, UTType(filenameExtension: "docx") ?? .data,
                                      UTType(filenameExtension: "doc") ?? .data]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        if picker.runModal() == .OK { attachment = picker.url }
    }

    func showRecentGmail(_ count: Int) {
        showPrivateBrowserResult("Gmail") { try await GmailInbox.read(limit: count) }
    }

    func showChromePage() {
        showPrivateBrowserResult("Chrome page") {
            try await Task.detached(priority: .userInitiated) { try NovaTools.readChromePage() }.value
        }
    }

    func playYouTube(_ query: String) {
        showPrivateBrowserResult("YouTube", showChat: false) { try await YouTubePlayback.play(query) }
    }

    private func showPrivateBrowserResult(_ source: String, showChat: Bool = true, read: @escaping () async throws -> String) {
        guard !busy, !listening, !transcribing else { return }
        wake.suspendInput()
        messages.append(Message(role: "user", content: draft))
        draft = ""
        error = nil
        busy = true
        activity = showChat ? "Reading \(source)…" : "Opening YouTube in Chrome…"

        generation = Task {
            defer {
                generation = nil
                busy = false
                voiceRequest = false
                save()
            }
            do {
                let reply = try await read()
                try Task.checkCancellation()
                messages.append(Message(role: "assistant", content: reply, isPrivateResult: true))
                activity = "\(source) results ready"
                if showChat { onWake?() }
            } catch is CancellationError {
                activity = "Reading stopped"
            } catch {
                activity = "\(source) needs attention"
                self.error = error.localizedDescription
                onWake?()
            }
        }
    }

    func requestSend() {
        let isDocument = attachment.map { DocumentQA.readable.contains($0.pathExtension.lowercased()) } ?? false
        if isDocument, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = "Summarise the key points." }
        guard !busy, !listening, !transcribing, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if isDocument { send() }
        else if attachment != nil { visionConsent = true }
        else if route.cloud && !usesClaude { cloudConsent = true }
        else { send() }
    }

    func send() {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !listening, !transcribing, !prompt.isEmpty else { return }
        guard prompt.utf8.count <= 6_000 else {
            error = "Keep this message under 6,000 UTF-8 bytes to fit NOVA’s small context."
            return
        }
        notePetWorkStarted()
        if let document = attachment, DocumentQA.readable.contains(document.pathExtension.lowercased()) {
            attachment = nil
            draft = ""
            askDocument(prompt, file: document)
            return
        }
        if attachment == nil && (usesClaude || !route.cloud) {
            runAgent(prompt)
            return
        }
        let image = attachment
        let selected = image == nil ? route : .primary
        let config = ModelConfig.current
        let model: String
        switch selected {
        case .groq: model = config.groq
        case .openRouter: model = config.openRouter
        default:
            let installed = models.installedNames
            let seeing = ([config.vision, "qwen2.5vl:3b", "qwen2.5vl:7b", "gemma3:4b", "gemma3:4b-it-qat", "llava:7b"].first(where: installed.contains))
                ?? installed.first { ["qwen2.5vl", "llava", "moondream", "minicpm-v", "llama3.2-vision"].contains(where: $0.hasPrefix) }
            if image != nil && (primary == AppleModel.id || seeing == nil) && AppleModel.imagesSupported { model = AppleModel.id }
            else { model = seeing ?? config.vision }
        }
        let recent = image == nil ? contextHistory(budget: max(0, 4_800 - prompt.utf8.count)) : []
        wake.suspendInput()
        stopDictation()
        voice.stopSpeaking()
        error = nil
        busy = true
        activity = image == nil ? "Connecting to \(model)…" : "Preparing image…"

        generation = Task {
            do {
                var vision: ModelClient.ImageQuestion?
                if let image {
                    let encoded = try await Task.detached(priority: .userInitiated) {
                        try Self.imagePayload(image)
                    }.value
                    vision = .init(prompt: prompt, base64: encoded)
                }
                if !selected.cloud && model != AppleModel.id { try await runtime.ensureRunning() }
                try Task.checkCancellation()
                let history: [[String: Any]] = recent.map { ["role": $0.role, "content": $0.content] }
                let requestMessages = [["role": "system", "content": systemPrompt]] + history + [["role": "user", "content": prompt]]
                messages.append(Message(role: "user", content: image == nil ? prompt : prompt + "\n[Image attached]"))
                messages.append(Message(role: "assistant", content: ""))
                draft = ""
                attachment = nil
                activity = "Waiting for \(model)…"
                try await ModelClient.stream(route: selected, model: model, messages: requestMessages,
                                             temperature: temperature, thinking: false, image: vision) { token in
                    activity = "Responding · \(model)"
                    messages[messages.count - 1].content += token
                }
                if messages.last?.content.isEmpty == true {
                    throw NovaError("The model produced no visible answer. Try a shorter task or another model.")
                }
                activity = "Ready"
                speakReplyIfNeeded()
            } catch is CancellationError {
                activity = "Stopped"
            } catch let failure as URLError where failure.code == .cancelled {
                activity = "Stopped"
            } catch let failure as URLError where !selected.cloud && failure.code == .cannotConnectToHost {
                activity = "Ollama offline"
                error = "Start Ollama with scripts/serve-local.sh, then resend your message."
            } catch {
                activity = "Request failed"
                self.error = error.localizedDescription
            }
            if let last = messages.last, last.role == "assistant" && last.content.isEmpty {
                messages.removeLast()
                _ = messages.popLast()
                if draft.isEmpty {
                    draft = prompt
                    attachment = image
                }
            }
            save()
            generation = nil
            busy = false
        }
    }

    func stop() {
        petVoiceWorkStarted = nil
        petVoiceDraft = false
        voiceRequest = false
        setWakeEnabled(false)
        stopForegroundActivity()
    }

    private func askDocument(_ question: String, file: URL) {
        busy = true
        error = nil
        activity = "Reading \(file.lastPathComponent)…"
        messages.append(Message(role: "user", content: question + "\n[\(file.lastPathComponent)]"))
        messages.append(Message(role: "assistant", content: ""))
        let index = messages.count - 1
        let model = resolvedModels().chat
        generation = Task {
            do {
                if model != AppleModel.id { try await runtime.ensureRunning() }
                messages[index].content = try await DocumentQA.answer(question, about: file, model: model)
                messages[index].isPrivateResult = true
                celebrated = .now
                activity = "Ready"
                speakReplyIfNeeded()
            } catch {
                worried = .now
                messages[index].content = "Couldn’t read that: \(error.localizedDescription)"
                activity = "Ready"
            }
            save()
            generation = nil
            busy = false
            lastActive = .now
        }
    }

    /// Asks NOVA about selected text from another app (Services menu) or what is on screen (hotkey).
    func ask(_ text: String, run: Bool) {
        guard !busy else { return }
        draft = text
        onWake?()
        if run { requestSend() }
    }

    func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        showOnboarding = false
    }

    private var scheduler: Timer?

    /// Checks scheduled jobs every 15 seconds. Reminders notify at once; requests run when NOVA is free.
    private func startScheduler() {
        scheduler = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runDueJobs() }
        }
    }

    private func runDueJobs() {
        for job in Schedules.takeDue() {
            switch job.kind {
            case .remind:
                Task.detached { NovaTools.notifyNow("NOVA reminder", job.text) }
                messages.append(Message(role: "assistant", content: "⏰ Reminder: \(job.text)"))
                save()
            case .task where job.text == Briefing.jobText:
                Task {
                    let text = await Briefing.make(chatModel: nil)
                    messages.append(Message(role: "assistant", content: text, isPrivateResult: true))
                    save()
                    Task.detached { NovaTools.notifyNow("NOVA briefing", "Your morning briefing is ready.") }
                    onWake?()
                }
            case .task:
                Task { _ = await self.runQueued(job.text) }
            case .watch:
                guard let target = job.watch else { continue }
                Task {
                    let (alert, value) = await Watchers.check(target)
                    var updated = job
                    updated.watch?.last = value
                    Schedules.update(updated)
                    guard let alert else { return }
                    messages.append(Message(role: "assistant", content: "👀 " + alert))
                    save()
                    Task.detached { NovaTools.notifyNow("NOVA alert", String(alert.prefix(180))) }
                    // A price target that was reached needs no more checks.
                    if target.below != nil { Schedules.remove(job.id) }
                }
            }
        }
    }

    /// Runs one request through the same path as Send and waits for it to finish. Used by the task queue.
    func runQueued(_ prompt: String) async -> (ok: Bool, text: String) {
        while busy || listening || transcribing {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return (false, "Stopped.") }
        }
        error = nil
        runAgent(prompt)
        await generation?.value
        let text = messages.last(where: { $0.role == "assistant" })?.content ?? ""
        let ok = error == nil && !["Stopped", "Agent stopped"].contains(activity)
        return (ok, text)
    }

    /// Stops the request in progress without turning off "Hey Nova".
    func cancelGeneration() {
        agent.cancel()
        generation?.cancel()
    }

    private func stopForegroundActivity() {
        agent.cancel()
        generation?.cancel()
        stopDictation()
        voice.stopSpeaking()
    }

    func shutdown() {
        MCPHub.stopAll()
        wake.stop()
        stopForegroundActivity()
        runtime.shutdown()
    }

    private func contextHistory(budget: Int, includeActions: Bool = true) -> [Message] {
        var remaining = budget
        var result: [Message] = []
        let recent = messages.reversed().lazy.filter {
            $0.isPrivateResult != true && (includeActions || $0.steps?.isEmpty != false)
        }.prefix(8)
        for item in recent {
            remaining -= item.content.utf8.count + 32
            if remaining < 0 { break }
            result.append(item)
        }
        while result.last?.role == "assistant" { result.removeLast() }
        return result.reversed()
    }

    nonisolated static func imagePayload(_ url: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 768,
              ] as CFDictionary) else { throw NovaError("Could not decode the selected image.") }
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw NovaError("Could not prepare the image.") }
        CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw NovaError("Could not encode the image.") }
        return (data as Data).base64EncodedString()
    }

    func keepWakeSession() {
        showWakeIdlePrompt = false
        wake.keepListening()
    }

    func endWakeSession() {
        showWakeIdlePrompt = false
        wake.endSession()
    }

    func setWakeEnabled(_ enabled: Bool) {
        wakeEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "wakeEnabled")
        if enabled {
            startWakeListener()
        } else {
            wake.stop()
            showWakeIdlePrompt = false
            wakeStatus = ""
        }
    }

    func startWakeListener() {
        guard wakeEnabled else { return }
        wakeStatus = "Starting wake-word listening…"
        wake.start(available: { [weak self] in
            guard let self else { return false }
            return !busy && dictation == nil && !voice.isSpeaking && !showSettings
                && attachment == nil && mailDraft == nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }, locale: { [weak self] in
            self?.speechLocale ?? "en-US"
        }, state: { [weak self] status in
            if self?.wakeStatus != status { self?.wakeStatus = status }
        }, activated: { [weak self] in
            self?.onWake?()
        }, request: { [weak self] text in
            guard let self else { return }
            draft = text
            voiceRequest = true
            petVoiceDraft = true
            onWakeRequest?()
        }, idlePrompt: { [weak self] show in
            self?.showWakeIdlePrompt = show
            if show { self?.onWake?() }
        }, failed: { [weak self] message in
            self?.setWakeEnabled(false)
            self?.error = message
        })
    }

    func toggleDictation() {
        guard !busy, !transcribing else { return }
        if listening {
            finishDictation()
            return
        }
        guard dictation == nil else { return }
        wake.suspendInput()
        error = nil
        voice.stopSpeaking()
        dictation = Task {
            do {
                try await voice.start()
                listening = true
                try await Task.sleep(for: .seconds(45))
                finishDictation()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                stopDictation()
            }
        }
    }

    private func finishDictation() {
        dictation?.cancel()
        listening = false
        transcribing = true
        let locale = speechLocale
        dictation = Task {
            defer {
                dictation = nil
                transcribing = false
            }
            do {
                let text = try await voice.finish(locale: locale)
                draft = draft.isEmpty ? text : draft + " " + text
                voiceRequest = true
                petVoiceDraft = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func stopDictation() {
        dictation?.cancel()
        voice.cancel()
        listening = false
        if !transcribing { dictation = nil }
    }

    func speak() {
        guard let reply = messages.last(where: { $0.role == "assistant" }), !reply.content.isEmpty else { return }
        wake.suspendInput()
        stopDictation()
        // Agent replies can hold progress notes. Speak the closing paragraph, without markdown symbols.
        let closing = reply.content.components(separatedBy: "\n\n").last { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? reply.content
        let plain = closing.replacingOccurrences(of: "[*_`#]", with: "", options: .regularExpression)
        do { try voice.speak(String(plain.prefix(700))) }
        catch { self.error = error.localizedDescription }
    }

    func previewVoice() {
        guard !busy, !listening, !transcribing else { return }
        voicePreviewError = nil
        let sample = speechLocale == "ta-IN" ? "வணக்கம்! நான் நோவா." : "Hi, I’m NOVA. This is how I’ll sound when I read a reply."
        do { try voice.speak(sample) }
        catch { voicePreviewError = error.localizedDescription }
    }
}
