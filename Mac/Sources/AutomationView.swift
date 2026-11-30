import AppKit
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

struct AutomationView: View {
    @ObservedObject var runner: AutomationRunner
    @ObservedObject var actions: QuickActions
    @State private var source = AutomationPlan.example
    @State private var file = Bundle.main.url(forResource: "models", withExtension: "json")
    @State private var app: URL?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Automation Studio", systemImage: "play.rectangle.on.rectangle")
                .font(.system(size: 24, weight: .semibold, design: .rounded))
            Text("Build a small test, review its exact steps, then start it yourself.")
                .foregroundStyle(.secondary)
            TabView(selection: $actions.tab) {
                workflow.tabItem { Label("Workflows", systemImage: "checklist") }.tag(QuickActions.Tab.workflows)
                BrowserView(actions: actions, session: actions.browser)
                    .tabItem { Label("Browser", systemImage: "globe") }.tag(QuickActions.Tab.browser)
                CodingView(actions: actions)
                    .tabItem { Label("Coding CLI", systemImage: "chevron.left.forwardslash.chevron.right") }.tag(QuickActions.Tab.coding)
                TerminalReview().tabItem { Label("Terminal", systemImage: "terminal") }.tag(QuickActions.Tab.terminal)
            }
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 550)
        .preferredColorScheme(.dark)
        .tint(Color(red: 0.64, green: 0.98, blue: 0.84))
        .sheet(isPresented: Binding(get: { actions.workflowReview != nil }, set: { if !$0 { actions.workflowReview = nil } })) {
            if let plan = actions.workflowReview { reviewSheet(plan) }
        }
    }

    private var workflow: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Workflow steps", systemImage: "list.number").font(.headline)
                HStack {
                    Menu("Examples") {
                        Button("Validate NOVA model configuration") {
                            source = AutomationPlan.example
                            file = Bundle.main.url(forResource: "models", withExtension: "json")
                        }
                        Button("Check Swift source") {
                            source = "[{ \"action\": \"checkSwift\" }]"
                        }
                        Button("Open an app") {
                            source = "[{ \"action\": \"openApp\" }]"
                        }
                        Button("Test an app button") {
                            source = """
                            [
                              { "action": "openApp" },
                              { "action": "assertButton", "value": "Exact button label" },
                              { "action": "movePointer", "value": "Exact button label" }
                            ]
                            """
                        }
                    }
                    Spacer()
                    Button("Choose File…") { file = pickFile() ?? file }
                    Button("Choose App…") { app = pickFile(appsOnly: true) ?? app }
                }
                LabeledContent("File", value: file?.lastPathComponent ?? "None").lineLimit(1)
                LabeledContent("App", value: app?.lastPathComponent ?? "None").lineLimit(1)
                TextEditor(text: $source)
                    .font(.system(.body, design: .monospaced))
                    .accessibilityLabel("Workflow JSON")
                    .frame(minHeight: 155)
                Text("Actions: checkJSON, checkSwift, containsText, openApp, assertButton, movePointer, pressButton.")
                    .font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.orange).font(.callout) }
                HStack {
                    Button("Enable Accessibility…") {
                        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                        if AXIsProcessTrustedWithOptions(options as CFDictionary) {
                            error = "Accessibility is enabled."
                        } else {
                            error = "Enable NOVA in System Settings → Privacy & Security → Accessibility."
                        }
                    }
                    Spacer()
                    Button("Review Workflow") {
                        do {
                            actions.workflowReview = try AutomationPlan(source, file: file, app: app)
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .disabled(runner.running)
            .frame(maxWidth: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Label("Run log", systemImage: "list.bullet.rectangle").font(.headline)
                Text(runner.status).font(.system(.callout, design: .monospaced))
                    .foregroundStyle(runner.status == "Failed" ? Color.orange : Color.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(runner.events.enumerated()), id: \.offset) { entry in
                            Text(entry.element).font(.callout).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if runner.running {
                    Button("Stop Automation", role: .cancel, action: runner.stop)
                }
            }
            .frame(width: 155)
        }
        .padding(14)
    }

    private func reviewSheet(_ plan: AutomationPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Review workflow", systemImage: "checkmark.shield").font(.title2.bold())
            if let file = plan.file { Text("Read file: \(file.path)").textSelection(.enabled) }
            if let app = plan.app { Text("Target app: \(app.path)").textSelection(.enabled) }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(plan.steps.enumerated()), id: \.offset) { entry in
                        Text("\(entry.offset + 1). \(entry.element.title)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 230)
            if plan.steps.contains(where: \.usesAccessibility) {
                Text("The selected app must stay in front. Press steps activate real buttons and may change that app’s data.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { actions.workflowReview = nil }.keyboardShortcut(.cancelAction)
                Button("Start") {
                    actions.workflowReview = nil
                    runner.start(plan)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func pickFile(appsOnly: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        if appsOnly { panel.allowedContentTypes = [.applicationBundle] }
        guard panel.runModal() == .OK else { return nil }
        return panel.url?.standardizedFileURL.resolvingSymlinksInPath()
    }
}

private struct TerminalReview: View {
    @State private var command = "pwd"
    @State private var notes = ""
    @State private var feedback = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Command review", systemImage: "terminal").font(.headline)
            Text("Paste a command or code snippet here to review it. Copy it when ready, then paste and run it yourself in Terminal with your normal account permissions.")
                .foregroundStyle(.secondary)
            TextEditor(text: $command)
                .font(.system(.body, design: .monospaced))
                .accessibilityLabel("Command draft")
                .frame(minHeight: 100)
            TextField("Review notes or comments", text: $notes, axis: .vertical)
                .lineLimit(2...4)
            HStack {
                Text(feedback).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(command, forType: .string) {
                        feedback = "Command copied. Review it before running."
                    }
                }
                .disabled(command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Open Terminal") {
                    Task { await openTerminal() }
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    @MainActor
    private func openTerminal() async {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app", isDirectory: true)
        do {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            feedback = "Terminal opened."
        } catch {
            feedback = error.localizedDescription
        }
    }
}
