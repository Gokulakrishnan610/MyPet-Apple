import SwiftUI

struct ChatView: View {
    @ObservedObject var assistant: Assistant
    let openAutomation: () -> Void
    let submit: () -> Void
    let setPetVisible: (Bool) -> Void
    @State private var confirmClear = false
    @FocusState private var composerFocused: Bool
    private let mint = Color(red: 0.55, green: 0.95, blue: 0.85)
    private let violet = Color(red: 0.62, green: 0.50, blue: 1.0)
    private let sky = Color(red: 0.36, green: 0.74, blue: 1.0)

    var body: some View {
        ZStack {
            Aurora(mint: mint, violet: violet, sky: sky).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                transcript
                composer
            }
        }
        .preferredColorScheme(.dark)
        .tint(mint)
        .sheet(isPresented: $assistant.showSettings) {
            SettingsView(assistant: assistant, modelList: assistant.models, setPetVisible: setPetVisible)
        }
        .sheet(item: $assistant.mailDraft) { draft in MailComposer(draft: draft) }
        .sheet(isPresented: $assistant.showQueue) { TaskQueueView(queue: assistant.queue) }
        .sheet(isPresented: $assistant.showOnboarding) { FirstRunView(assistant: assistant, modelList: assistant.models) }
        .alert("Timer finished", isPresented: $assistant.timerFinished) {
            Button("OK", role: .cancel) {}
        }
        .alert("Send to \(assistant.route == .groq ? "Groq" : "OpenRouter")?", isPresented: $assistant.cloudConsent) {
            Button("Send") { assistant.send() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your prompt and recent chat context will leave this Mac. Use a free-tier key for Groq.")
        }
        .alert("Analyze image locally?", isPresented: $assistant.visionConsent) {
            Button("Analyze") { assistant.send() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("NOVA will load \(ModelConfig.current.vision) for this request and ask Ollama to unload it afterward.")
        }
        .alert("Are you still speaking?", isPresented: $assistant.showWakeIdlePrompt) {
            Button("Keep Listening") { assistant.keepWakeSession() }
            Button("Stop Listening", role: .cancel) { assistant.endWakeSession() }
        } message: {
            Text("NOVA hasn’t heard a request for two minutes. Keep listening or return to wake-word standby?")
        }
        .alert("Clear the saved conversation?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { assistant.clear() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Pet(style: assistant.petStyle, active: assistant.busy || assistant.listening || assistant.transcribing)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("NOVA").font(.system(size: 19, weight: .bold, design: .rounded)).tracking(3)
                    .fixedSize()
                HStack(spacing: 5) {
                    Circle().fill(assistant.busy ? mint : .green.opacity(0.8)).frame(width: 6, height: 6)
                        .shadow(color: assistant.busy ? mint : .clear, radius: 4)
                    Text(assistant.busy ? assistant.activity : (assistant.usesClaude ? "Claude agent" : "Local agent"))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            modeSwitch
            HStack(spacing: 2) {
                iconButton("Automation Studio", icon: "play.rectangle.on.rectangle", action: openAutomation)
                iconButton(assistant.queue.running ? "Task queue (running)" : "Task queue", icon: "list.number") { assistant.showQueue = true }
                iconButton("New conversation", icon: "plus.bubble") { confirmClear = true }
                    .disabled(assistant.busy)
                iconButton("Settings", icon: "slider.horizontal.3") { assistant.showSettings = true }
            }
            .fixedSize()
        }
        .padding(.horizontal, 16).padding(.top, 26).padding(.bottom, 12)
        .overlay(alignment: .bottom) { Divider().opacity(0.55) }
    }

    private var modeSwitch: some View {
        HStack(spacing: 2) {
            modeButton("Local", icon: "macbook", on: !assistant.usesClaude) { assistant.usesClaude = false }
            modeButton("Claude", icon: "cloud", on: assistant.usesClaude) { assistant.usesClaude = true }
        }
        .padding(3)
        .background(.black.opacity(0.22), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.12)) }
        .fixedSize()
        .disabled(assistant.busy)
        .help("Both use NOVA’s Mac tools. Local runs on this Mac. Claude uses your signed-in account.")
    }

    private func modeButton(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
                .font(.system(size: 11, weight: .semibold))
                .frame(minWidth: 62, minHeight: 28)
                .background {
                    if on { Capsule().fill(LinearGradient(colors: [mint.opacity(0.9), sky.opacity(0.9)], startPoint: .leading, endPoint: .trailing)) }
                }
                .contentShape(Capsule())
                .foregroundStyle(on ? Color.black.opacity(0.85) : .white.opacity(0.7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func iconButton(_ title: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(active ? mint : .white.opacity(0.8))
                .frame(width: 30, height: 30)
                .background(active ? mint.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .help(title)
    }

    // MARK: Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if assistant.messages.isEmpty { welcome }
                LazyVStack(spacing: 14) {
                    ForEach(assistant.messages) { message in
                        bubble(message)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: assistant.messages.last?.content) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: assistant.messages.last?.steps?.count) { _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Pet(style: assistant.petStyle).frame(width: 96, height: 96)
            Text("What should I do on your Mac?")
                .font(.system(size: 23, weight: .semibold, design: .rounded)).multilineTextAlignment(.center)
            Text("Ask a question or have NOVA browse, inspect apps, and work with their controls.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 12)
            VStack(spacing: 8) {
                chip("Open Calculator, press 7, and verify the display", "plus.forwardslash.minus")
                chip("Take a screenshot and tell me what’s on my screen", "camera.viewfinder")
                chip("Open example.com in Chrome and read its heading", "globe")
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 30)
    }

    private func chip(_ text: String, _ icon: String) -> some View {
        Button { assistant.draft = text; composerFocused = true } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(mint).frame(width: 20)
                Text(text).font(.system(size: 12.5, design: .rounded)).multilineTextAlignment(.leading).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .glass(radius: 14, tint: .white.opacity(0.04))
        }
        .buttonStyle(.plain)
    }

    /// Agent answers use **bold** headings and [links](…); show them formatted, keeping line breaks.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func bubble(_ message: Message) -> some View {
        let isUser = message.role == "user"
        return HStack(alignment: .top, spacing: 0) {
            if isUser { Spacer(minLength: 48) }
            VStack(alignment: .leading, spacing: 9) {
                if let steps = message.steps, !steps.isEmpty { StepsView(steps: steps, mint: mint) }
                if message.content.isEmpty {
                    if message.steps != nil, assistant.busy, message.id == assistant.messages.last?.id { ThinkingDots(color: mint) }
                    else if message.steps == nil { Text("…").foregroundStyle(.secondary) }
                } else {
                    Text(Self.markdown(message.content)).font(.system(size: 14, design: .rounded)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).lineSpacing(2)
                }
                if let sources = message.webSources, !sources.isEmpty {
                    ForEach(sources, id: \.url) { source in
                        Link(destination: source.url) {
                            Label(source.title, systemImage: "link").lineLimit(2)
                        }
                        .font(.caption)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .glass(radius: 18, tint: isUser ? sky.opacity(0.14) : .white.opacity(0.02), strong: isUser)
            if !isUser { Spacer(minLength: 28) }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = assistant.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, design: .rounded)).foregroundStyle(.orange).textSelection(.enabled)
                    .padding(10).glass(radius: 12, tint: .orange.opacity(0.10))
            }
            if assistant.webRetryPrompt != nil && !assistant.busy && assistant.draft.isEmpty {
                Button("Retry with Claude", action: assistant.retryWebWithClaude)
                    .help("Send the original request to Claude and switch to Claude mode.")
            }
            if let attachment = assistant.attachment {
                HStack {
                    Label(attachment.lastPathComponent,
                          systemImage: DocumentQA.readable.contains(attachment.pathExtension.lowercased()) ? "doc.text" : "photo").lineLimit(1)
                    Button { assistant.attachment = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .help("Remove attachment").accessibilityLabel("Remove attachment").disabled(assistant.busy)
                }
                .font(.caption).buttonStyle(.borderless)
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField("Tell NOVA what to do…", text: $assistant.draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14, design: .rounded))
                    .lineLimit(1...5).focused($composerFocused)
                    .onSubmit { if !assistant.draft.isEmpty { submit() } }
                    .disabled(assistant.busy).padding(.horizontal, 5).padding(.top, 5)
                HStack(spacing: 4) {
                    iconButton("Attach an image, PDF or document", icon: "paperclip", active: assistant.attachment != nil) {
                        assistant.pickImage()
                    }
                    .disabled(assistant.busy)
                    iconButton(assistant.listening ? "Transcribe recording" : "Start dictation",
                               icon: assistant.listening ? "mic.fill" : "mic", active: assistant.listening) {
                        assistant.toggleDictation()
                    }
                    .disabled(assistant.busy || assistant.transcribing)
                    iconButton("Read latest reply", icon: "speaker.wave.2", action: assistant.speak)
                        .disabled(assistant.busy || assistant.listening || assistant.transcribing ||
                                  assistant.messages.last(where: { $0.role == "assistant" })?.content.isEmpty != false)
                    Spacer()
                    sendButton
                }
            }
            .padding(8)
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(composerFocused ? mint.opacity(0.55) : .white.opacity(0.14))
                    .allowsHitTesting(false)
            }

            HStack {
                if !assistant.usesClaude {
                    Picker("Model", selection: $assistant.route) {
                        ForEach(Route.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().frame(maxWidth: 165).disabled(assistant.busy)
                } else {
                    Label("Claude Code · \(assistant.agentModel.rawValue)", systemImage: "brain.head.profile")
                        .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(assistant.listening ? "Recording · tap mic to transcribe" :
                        assistant.transcribing ? "Transcribing · on device" :
                        assistant.busy ? assistant.activity : assistant.wakeStatus)
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 6)
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 14)
    }

    private var sendButton: some View {
        Group {
            if assistant.busy || assistant.transcribing {
                Button(action: assistant.stop) {
                    Image(systemName: "stop.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(LinearGradient(colors: [.red.opacity(0.95), .orange.opacity(0.9)], startPoint: .top, endPoint: .bottom)))
                }
                .help("Stop everything").accessibilityLabel("Stop")
            } else {
                let empty = assistant.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(.black.opacity(0.85))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(LinearGradient(colors: [mint, sky], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .shadow(color: mint.opacity(0.5), radius: 8)
                        .opacity(empty || assistant.listening ? 0.35 : 1)
                }
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(assistant.listening || empty).accessibilityLabel("Send")
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Glass building blocks

private extension View {
    /// Frosted card: blur, a faint tint, a bright top-left edge and a soft shadow.
    @ViewBuilder
    func glass(radius: CGFloat, tint: Color = .white.opacity(0.05), strong: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            // Apple's Liquid Glass: it bends and highlights whatever is behind it.
            self.glassEffect(.regular.tint(tint), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            self.legacyGlass(radius: radius, tint: tint, strong: strong)
        }
    }

    func legacyGlass(radius: CGFloat, tint: Color, strong: Bool) -> some View {
        background {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.ultraThinMaterial).opacity(0.38)
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.01)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(strong ? 0.6 : 0.38), .white.opacity(0.04), .white.opacity(strong ? 0.28 : 0.12)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
    }
}

/// Slow-drifting colored light behind the glass so the blur has something to refract.
private struct Aurora: View {
    let mint: Color, violet: Color, sky: Color
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(red: 0.03, green: 0.04, blue: 0.09).opacity(0.10)
                blob(violet, size: proxy.size.width * 0.9).offset(x: drift ? -90 : -150, y: drift ? -150 : -230)
                blob(sky, size: proxy.size.width * 0.8).offset(x: drift ? 170 : 110, y: drift ? 120 : 190)
                blob(mint, size: proxy.size.width * 0.65).offset(x: drift ? -120 : -40, y: drift ? 330 : 260)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { drift = true }
        }
        .accessibilityHidden(true)
    }

    private func blob(_ color: Color, size: CGFloat) -> some View {
        Circle().fill(color.opacity(0.26)).frame(width: size, height: size).blur(radius: 90)
    }
}

private struct ThinkingDots: View {
    let color: Color
    @State private var phase = false

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { index in
                Circle().fill(color).frame(width: 7, height: 7)
                    .scaleEffect(phase ? 1 : 0.5).opacity(phase ? 1 : 0.35)
                    .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(index) * 0.18), value: phase)
            }
        }
        .onAppear { phase = true }
        .accessibilityLabel("Working")
    }
}

/// The agent's action timeline: one line per tool call, collapsed once it is finished.
private struct StepsView: View {
    let steps: [AgentStep]
    let mint: Color
    @State private var expanded = true

    private var running: Bool { steps.contains { $0.state == .running } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0)).font(.system(size: 9, weight: .bold))
                    Text("\(steps.count) action\(steps.count == 1 ? "" : "s")")
                    if running { ProgressView().controlSize(.mini).scaleEffect(0.7) }
                    Spacer()
                }
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced)).tracking(0.6)
                .foregroundStyle(mint.opacity(0.9))
            }
            .buttonStyle(.plain)
            if expanded || running {
                ForEach(steps.suffix(expanded ? 40 : 1)) { step in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: step.icon).font(.system(size: 11)).frame(width: 16).foregroundStyle(.white.opacity(0.75))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.title).font(.system(size: 12, weight: .medium, design: .rounded)).lineLimit(1)
                            if !step.detail.isEmpty {
                                Text(step.detail).font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(step.state == .failed ? Color.orange : .secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        switch step.state {
                        case .running: ProgressView().controlSize(.mini).scaleEffect(0.7)
                        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(mint).font(.system(size: 11))
                        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).font(.system(size: 11))
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
        .padding(10)
        .background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

struct SettingsView: View {
    enum Page: String, CaseIterable {
        case agent = "Agent"
        case everyday = "Everyday"
        case companion = "Pet"
        case models = "Models"
        case about = "About"
    }

    @ObservedObject var assistant: Assistant
    @ObservedObject var modelList: ModelManager
    let setPetVisible: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var groqKey = ""
    @State private var routerKey = ""
    @State private var status = ""
    @State private var hasGroq = false
    @State private var hasRouter = false
    @State var page = Page.agent
    @State private var accessibility = AXIsProcessTrusted()
    @State private var screen = CGPreflightScreenCaptureAccess()
    @State private var chromeConnection = ""
    @State private var checkingChrome = false
    @State private var claudeConnection = ""
    @State private var serverURL = UserDefaults.standard.string(forKey: RuntimeFiles.urlKey) ?? ""
    @State private var serverStatus = ""
    @State private var newModel = ""
    @State private var addStatus = ""
    @State private var showSuggestions = true

    private var textModels: [String] {
        modelList.installedNames.filter { name in
            !["moondream", "qwen2.5vl", "llava", "nomic-embed", "mxbai-embed"].contains { name.hasPrefix($0) }
        }
    }

    private var primaryChoices: [String] {
        var names = textModels
        for name in ModelConfig.current.localChoices + [assistant.primary] where name != AppleModel.id && !names.contains(name) {
            names.append(name)
        }
        return names
    }

    @State private var jobs = Schedules.load()

    private var scheduledJobs: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Scheduled").font(.subheadline.bold())
            if jobs.isEmpty {
                Text("Nothing scheduled. Try “remind me to stretch in 30 minutes” or “every day at 8am, summarise today’s news”.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(jobs) { job in
                HStack(alignment: .top) {
                    Image(systemName: job.kind == .remind ? "bell" : "calendar.badge.clock").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(job.text).font(.caption).lineLimit(2)
                        Text("\(job.next.formatted(date: .abbreviated, time: .shortened))\(job.every == nil ? "" : " · " + job.label)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { Schedules.remove(job.id); jobs = Schedules.load() } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless).help("Remove")
                }
            }
        }
        .onAppear { jobs = Schedules.load() }
    }

    private func openNovaFile(_ url: URL, seed: String) {
        NovaHome.ensure(url.deletingLastPathComponent())
        if !FileManager.default.fileExists(atPath: url.path) { try? seed.write(to: url, atomically: true, encoding: .utf8) }
        NSWorkspace.shared.open(url)
    }

    private func openSkills() {
        let folder = UserSkills.folder
        let sample = folder.appending(path: "daily-standup/SKILL.md")
        if UserSkills.all().isEmpty {
            NovaHome.ensure(sample.deletingLastPathComponent())
            try? """
                ---
                name: daily-standup
                description: Write my daily standup from today's git commits
                ---
                1. Ask which project folder to use if it is not known (use recall first).
                2. Run: git -C <folder> log --since=yesterday --oneline
                3. Write three short lines: Yesterday, Today, Blockers.
                """.write(to: sample, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(folder)
    }

    private var localAgentSettings: some View {
        let chosen = assistant.resolvedModels()
        return VStack(alignment: .leading, spacing: 10) {
            Text("Local agent").font(.headline)
            Picker("Planning and actions", selection: $assistant.localAgentModel) {
                Text("Automatic (\(chosen.agent))").tag("")
                ForEach(textModels, id: \.self) { Text($0).tag($0) }
            }
            Picker("Coding", selection: $assistant.codingModel) {
                Text("Automatic (\(chosen.coding))").tag("")
                ForEach(textModels, id: \.self) { Text($0).tag($0) }
            }
            Picker("If a reply is declined", selection: $assistant.retryModel) {
                Text(chosen.retry.map { "Automatic (\($0))" } ?? "Automatic (none installed)").tag("")
                ForEach(textModels, id: \.self) { Text($0).tag($0) }
            }
            Text("NOVA plans each request into steps, uses built-in skills for YouTube, shop prices, web answers and apps, and operates other apps step by step. Bigger models plan better; see Models for what fits this Mac.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            scheduledJobs
            MCPPresetsView()
            HStack {
                Button("Saved memory") { openNovaFile(LongMemory.file, seed: "# What NOVA remembers\n") }
                Button("Skills folder") { openSkills() }
                Button("Edit mcp.json") { openNovaFile(MCPHub.configFile, seed: MCPHub.example) }
            }
            .controlSize(.small)
            Text("NOVA remembers facts you ask it to keep, logs finished requests by day, and follows skills you add as folders with a SKILL.md file. All of it stays on this Mac. MCP servers in mcp.json add tools such as GitHub or Notion; each call asks first unless listed in autoApprove.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Suggest Claude when the local agent gets stuck", isOn: $assistant.suggestClaude)
            Text("Off: Local mode never suggests Claude. When a password or code is needed, NOVA asks you in a secure popup and fills it without seeing or saving it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var agent: some View {
        VStack(alignment: .leading, spacing: 12) {
            localAgentSettings
            Divider()
            Toggle("Use Claude", isOn: $assistant.usesClaude).disabled(assistant.busy)
            Picker("Claude model", selection: $assistant.agentModel) {
                ForEach(AgentModel.allCases) { Text($0.rawValue).tag($0) }
            }
            LabeledContent("Claude Code") {
                Text(claudeConnection.isEmpty ? (AgentBrain.claudePath == nil ? "Not installed" : "Installed") : claudeConnection)
                    .font(.caption)
            }
            Divider()
            Text("Permissions").font(.headline)
            permission("Accessibility · clicks, typing, scrolling", granted: accessibility) {
                _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
                Permissions.open(.accessibility)
            }
            ScreenPermissionRow()
            HStack {
                Button("Re-check setup") { checkAgentSetup() }
                Button("Connect Chrome") { checkChrome(requestAccess: true) }
                    .disabled(checkingChrome)
            }
            if !chromeConnection.isEmpty {
                Text(chromeConnection).font(.caption).foregroundStyle(.secondary)
            }
            Text("Local uses the downloaded models and works without an account. Claude uses your Claude Code sign-in and receives the page or window content it reads.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Sending mail or messages, running AppleScript and other outward actions always show an Allow/Deny dialog. Pressing Stop ends the agent immediately.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { checkAgentSetup() }
    }

    private func checkAgentSetup() {
        accessibility = AXIsProcessTrusted()
        screen = CGPreflightScreenCaptureAccess()
        checkChrome(requestAccess: false)
        guard let claude = AgentBrain.claudePath else { return }
        Task {
            claudeConnection = await Task.detached {
                do {
                    _ = try NovaTools.shell(claude, ["auth", "status", "--text"], timeout: 5)
                    return "Signed in"
                } catch {
                    return "Sign-in needed or unavailable"
                }
            }.value
        }
    }

    private func checkChrome(requestAccess: Bool) {
        guard !checkingChrome else { return }
        checkingChrome = true
        chromeConnection = "Checking Chrome…"
        Task {
            chromeConnection = await Task.detached {
                NovaTools.checkChromeConnection(requestAccess: requestAccess)
            }.value
            checkingChrome = false
        }
    }

    private func permission(_ title: String, granted: Bool, request: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(granted ? .green : .orange)
            Text(title).font(.callout)
            Spacer()
            if !granted { Button("Grant", action: request) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Label("NOVA Settings", systemImage: "slider.horizontal.3").font(.title2.bold())
                Picker("Settings section", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .frame(maxWidth: .infinity)
            }
            .padding(16)
            Divider()
            ScrollView {
                Group {
                    switch page {
                    case .agent: agent
                    case .everyday: EverydaySettingsView(assistant: assistant)
                    case .companion: companion
                    case .models: models
                    case .about: about
                    }
                }
                .frame(width: 388, alignment: .leading)
                .padding(16)
            }
            .id(page)
            .frame(height: 400)
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(width: 420)
        .task(id: page) { await modelList.refresh() }
    }

    private var companion: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Show desktop pet", isOn: Binding(get: { assistant.petVisible }, set: setPetVisible))
            HStack(spacing: 12) {
                ForEach(PetStyle.allCases) { style in
                    Button {
                        assistant.petStyle = style
                    } label: {
                        VStack(spacing: 4) {
                            Pet(style: style).frame(width: 88, height: 88)
                            Text(style.rawValue).font(.headline)
                            Text(style.species).font(.caption).foregroundStyle(.secondary)
                            Text(assistant.petStyle == style ? "Selected" : "Choose")
                                .font(.caption.bold()).foregroundStyle(style.highlight)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(style.base.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(style.base.opacity(
                            assistant.petStyle == style ? 0.9 : 0.28)) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(style.rawValue), \(style.species)\(assistant.petStyle == style ? ", selected" : "")")
                }
            }
            Text("Local memory").font(.headline)
            Text("Save preferences for local text replies. Memory is kept on this Mac and is separate from chat history.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: Binding(get: { assistant.memory }, set: { assistant.memory = String($0.prefix(500)) }))
                .accessibilityLabel("Local memory")
                .frame(height: 62)
            Text("\(assistant.memory.count) / 500").font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }

    private var models: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Local models").font(.headline)
            Text("Download or delete the models NOVA can run on this Mac. Downloads can be several hundred megabytes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !modelList.notice.isEmpty {
                Text(modelList.notice).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            macBox
            serverBox
            runtimeBox
            VStack(spacing: 0) {
                ForEach(modelList.entries) { entry in
                    MacModelRow(model: entry, selected: entry.name == assistant.primary,
                                download: { modelList.download(entry.name) },
                                forget: { modelList.removeFromList(entry.name) },
                                cancel: { modelList.cancelDownload(entry.name) },
                                remove: { modelList.delete(entry.name) })
                    Divider()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Add a model from Ollama").font(.subheadline.bold())
                HStack {
                    TextField("e.g. llama3.2:3b", text: $newModel).textFieldStyle(.roundedBorder)
                        .onSubmit(addModel)
                    Button("Add & download", action: addModel)
                        .disabled(newModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !addStatus.isEmpty { Text(addStatus).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                Link("Browse Ollama’s library", destination: URL(string: "https://ollama.com/library")!).font(.caption)
            }
            Picker("Primary model", selection: $assistant.primary) {
                if AppleModel.status().ready { Text("Apple on-device (built in)").tag(AppleModel.id) }
                ForEach(primaryChoices, id: \.self) { Text($0).tag($0) }
            }
            if assistant.primary == AppleModel.id {
                Text("Apple’s model runs inside macOS. It reads images too, but not Tamil, so NOVA still uses its Tamil model for Tamil.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Picker("Dictation language", selection: $assistant.speechLocale) {
                Text("English").tag("en-US")
                Text("தமிழ்").tag("ta-IN")
            }
            Toggle("Listen for “Hey Nova”", isOn: Binding(
                get: { assistant.wakeEnabled }, set: assistant.setWakeEnabled))
            Text("NOVA listens on this Mac while it is running. Say “Hey Nova” or “Nova”, then speak your request.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Read every reply aloud", isOn: $assistant.autoRead)
            Toggle("Speak replies to voice requests", isOn: $assistant.readVoiceReplies)
                .disabled(assistant.autoRead)
            Button(action: assistant.previewVoice) { Label("Preview voice", systemImage: "speaker.wave.2") }
                .disabled(assistant.busy || assistant.listening || assistant.transcribing)
            if let voicePreviewError = assistant.voicePreviewError {
                Text(voicePreviewError).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Text("Local temperature")
                Slider(value: $assistant.temperature, in: 0...1, step: 0.05)
                Text(assistant.temperature.formatted(.number.precision(.fractionLength(2)))).monospacedDigit()
            }
            Divider()
            Text("Optional cloud access").font(.headline)
            Text("Keys are stored in macOS Keychain. Select a provider in chat to use it.")
                .font(.caption).foregroundStyle(.secondary)
            keyField("Groq", route: .groq, value: $groqKey, saved: hasGroq)
            keyField("OpenRouter", route: .openRouter, value: $routerKey, saved: hasRouter)
            if !status.isEmpty { Text(status).font(.caption) }
        }
        .onAppear(perform: refresh)
    }

    private func addModel() {
        let name = newModel
        addStatus = "Checking Ollama’s library…"
        Task {
            if let problem = await modelList.addAndDownload(name) { addStatus = problem }
            else { addStatus = ""; newModel = "" }
        }
    }

    private func saveServer() {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || RuntimeFiles.normalized(trimmed) == RuntimeFiles.defaultBase {
            UserDefaults.standard.removeObject(forKey: RuntimeFiles.urlKey)
            serverURL = ""
            serverStatus = "Using NOVA’s own local server."
        } else if let clean = RuntimeFiles.normalized(trimmed) {
            UserDefaults.standard.set(clean, forKey: RuntimeFiles.urlKey)
            serverURL = clean
            serverStatus = "Checking \(clean)…"
        } else {
            serverStatus = "Enter an address like http://192.168.1.20:11434 or https://ollama.example.com."
            return
        }
        Task {
            await modelList.refresh()
            if !modelList.notice.isEmpty { serverStatus = modelList.notice }
            else if RuntimeFiles.isManaged { serverStatus = "Using NOVA’s own local server." }
            else { serverStatus = "Connected to \(RuntimeFiles.ollamaBase)." }
        }
    }

    private var serverBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Ollama server").font(.subheadline.bold())
            HStack {
                TextField("Default: NOVA’s own local server", text: $serverURL).textFieldStyle(.roundedBorder)
                    .onSubmit(saveServer)
                Button("Save", action: saveServer)
                Button("Default") { serverURL = ""; saveServer() }
            }
            Text("Leave empty for NOVA’s own local server (\(RuntimeFiles.defaultBase)). Enter another address to use an Ollama server hosted elsewhere, such as your team’s. Prompts are sent to that server, so use only servers you trust. Plain http works for addresses on your local network; use https for anything else.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !serverStatus.isEmpty { Text(serverStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var macBox: some View {
        let mac = MacHardware.current
        let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory) }
        return VStack(alignment: .leading, spacing: 8) {
            Label("This Mac", systemImage: "laptopcomputer").font(.subheadline.bold())
            Text(mac.summary).font(.caption)
            Text("GPU can use about \(size(mac.gpuBudget)) for models · \(ByteCountFormatter.string(fromByteCount: mac.freeDisk, countStyle: .file)) free disk")
                .font(.caption2).foregroundStyle(.secondary)
            if !modelList.ollamaAppModels.isEmpty {
                HStack(alignment: .top) {
                    Text("The Ollama app has \(modelList.ollamaAppModels.joined(separator: ", ")). Add them to NOVA without using extra space.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button("Add") { Task { addStatus = await modelList.importOllamaAppModels() ?? "Added. They are ready to use." } }
                        .controlSize(.small)
                }
            }
            DisclosureGroup("Suggested for this Mac", isExpanded: $showSuggestions) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ModelSuggestion.Category.allCases, id: \.self) { category in
                        Text(category.rawValue).font(.caption.bold()).padding(.top, 4)
                        ForEach(modelList.suggestions.filter { $0.suggestion.category == category }) { row in
                            suggestionRow(row)
                        }
                    }
                }.padding(.top, 4)
            }.font(.caption)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func suggestionRow(_ row: ModelManager.Suggested) -> some View {
        let color: Color = row.fit?.label == "Fits comfortably" ? .green : row.fit?.label == "Tight on this Mac" ? .orange : row.fit == nil ? .secondary : .red
        let verdict = row.fit.map { $0.label == "Fits comfortably" ? "Runs well" : $0.label == "Tight on this Mac" ? "Tight fit" : "Too large" } ?? "Size unknown"
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.suggestion.name).font(.caption.monospaced())
                    if row.best { Text("Best pick").font(.caption2.bold()).foregroundStyle(.green) }
                }
                Text(row.suggestion.why).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(verdict + (row.bytes.map { " · " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""))
                    .font(.caption2.bold()).foregroundStyle(color).help(row.fit?.note ?? "")
            }
            Spacer(minLength: 6)
            if row.installed {
                Text("Installed").font(.caption2).foregroundStyle(.secondary)
            } else {
                Button(row.fit?.label == "May not fit" ? "Download anyway" : "Download") {
                    addStatus = row.fit?.label == "May not fit"
                        ? "\(row.suggestion.name) is bigger than this Mac’s GPU memory, so it will run slowly, partly on the CPU."
                        : "Checking Ollama’s library…"
                    Task { if let problem = await modelList.addAndDownload(row.suggestion.name) { addStatus = problem } }
                }
                .controlSize(.small)
            }
        }
    }

    private var runtimeBox: some View {
        let info = modelList.info
        let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        return VStack(alignment: .leading, spacing: 4) {
            Label(info.running ? "Runtime running · Ollama \(info.version)" : "Runtime not running",
                  systemImage: info.running ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption.bold()).foregroundStyle(info.running ? Color.green : Color.orange)
            if !info.modelsPath.isEmpty {
                Text("Folder: \(info.modelsPath)").font(.caption2.monospaced()).textSelection(.enabled)
                Text("\(modelList.entries.filter(\.installed).count) downloaded · \(size(info.modelsBytes)) used · \(size(info.freeBytes)) free")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Pet(style: assistant.petStyle).frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text("NOVA").font(.title2.bold())
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("Version \(version)").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Made by Gokulakrishnan").font(.callout.weight(.semibold))
                }
            }
            Divider()
            Text("Keyboard shortcuts").font(.headline)
            LabeledContent("Open NOVA") { Text("⌥ Space").monospaced() }
            LabeledContent("Explain the front window") { Text("⌥ ⇧ Space").monospaced() }
            LabeledContent("Send message") { Text("⌘ Return").monospaced() }
            LabeledContent("Ask about selected text or a file") { Text("Services → Ask NOVA").font(.caption) }
            Button("Run first-time setup again") { assistant.showSettings = false; assistant.showOnboarding = true }
        }
    }

    private func keyField(_ label: String, route: Route, value: Binding<String>, saved: Bool) -> some View {
        HStack {
            SecureField(saved ? "\(label) key saved" : "\(label) API key", text: value)
            Button("Save") {
                update(value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines), route: route)
                value.wrappedValue = ""
            }
            .disabled(value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if saved { Button("Remove") { update("", route: route) } }
        }
    }

    private func refresh() {
        hasGroq = Keys.isSaved(.groq)
        hasRouter = Keys.isSaved(.openRouter)
    }

    private func update(_ value: String, route: Route) {
        do { try Keys.save(value, for: route); refresh(); status = value.isEmpty ? "Key removed." : "Key saved." }
        catch { status = error.localizedDescription }
    }
}

private struct MacModelRow: View {
    let model: NovaLink.ModelInfo
    let selected: Bool
    let download: () -> Void
    var forget: () -> Void = {}
    let cancel: () -> Void
    let remove: () -> Void
    @State private var confirming = false

    private var fitColor: Color {
        switch model.fit {
        case "Fits comfortably": return .green
        case "Tight on this Mac": return .orange
        case "May not fit": return .red
        default: return .secondary
        }
    }

    private var detail: String {
        if let error = model.error { return error }
        if model.builtIn == true {
            return "Built into macOS · ready" + (selected ? " · In use" : "") + "\n" + (model.details ?? "")
        }
        if let busy = model.busy {
            return model.progress.map { "\(busy) · \(Int($0 * 100))%" } ?? busy
        }
        let state = model.installed
            ? "Downloaded · " + ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)
            : "Not downloaded" + (model.bytes > 0 ? " · " + ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file) : "")
        let extra = [model.details, model.modified.map { $0.isEmpty ? nil : "Updated " + $0 } ?? nil].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return model.role + " · " + state + (selected ? " · In use" : "") + (extra.isEmpty ? "" : "\n" + extra)
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(model.error == nil ? Color.secondary : Color.orange)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let fit = model.fit, model.builtIn != true {
                    Label(fit, systemImage: "memorychip").font(.caption2.bold()).foregroundStyle(fitColor)
                        .help(model.fitNote ?? "")
                }
                if let progress = model.progress { ProgressView(value: progress) }
            }
            Spacer(minLength: 6)
            if model.builtIn == true {
                Text("Built in").font(.caption.bold()).foregroundStyle(.secondary)
            } else if model.progress != nil {
                Button("Cancel", action: cancel)
            } else if model.busy != nil {
                ProgressView().controlSize(.small)
            } else if model.installed {
                Button("Delete", role: .destructive) { confirming = true }
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    Button("Download", action: download)
                    if model.custom == true { Button("Remove", action: forget).font(.caption) }
                }
            }
        }
        .padding(.vertical, 7)
        .confirmationDialog("Delete \(model.name)?", isPresented: $confirming) {
            Button("Delete", role: .destructive, action: remove)
        } message: {
            Text("This frees disk space. You can download it again later.")
        }
    }
}

private struct MailComposer: View {
    @State var draft: MailDraft
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compose email").font(.title2.bold())
            TextField("Recipient email address", text: $draft.recipient)
            TextField("Subject", text: $draft.subject)
            TextEditor(text: $draft.body).frame(minHeight: 120).accessibilityLabel("Email body")
            Text("Review the message and send it from your mail app.").foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open Mail Draft") {
                    guard let url = draft.url else {
                        error = "Check the email address and shorten the subject or message."
                        return
                    }
                    if NSWorkspace.shared.open(url) { dismiss() }
                    else { error = "macOS could not open your default mail app." }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22).frame(width: 480)
    }
}
