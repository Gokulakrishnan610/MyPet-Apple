import AppKit
import EventKit
import SwiftUI

/// Settings → Everyday: briefing, reminders, clipboard, project folder, clean-up and shortcuts.
struct EverydaySettingsView: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject private var clipboard = ClipboardHistory.shared
    @AppStorage("briefingCity") private var city = EverydaySettings.city
    @AppStorage("briefingTopics") private var topics = EverydaySettings.newsTopics
    @AppStorage("briefingGmail") private var gmail = false
    @AppStorage("syncReminders") private var syncReminders = true
    @AppStorage("clipboardHistory") private var keepClipboard = true
    @AppStorage("copyResults") private var copyResults = true
    @AppStorage("fastModelForShort") private var fastModel = true
    @AppStorage("projectFolder") private var project = ""
    @AppStorage("cleanupDays") private var cleanupDays = 14
    @State private var briefingOn = Briefing.scheduledJob != nil
    @State private var briefingTime = Self.savedTime()
    @State private var note = ""

    private static func savedTime() -> Date {
        let saved = UserDefaults.standard.string(forKey: "briefingTime") ?? "08:00"
        let parts = saved.split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: parts.first ?? 8, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: .now) ?? .now
    }

    private func applyBriefing() {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: briefingTime)
        let time = String(format: "%02d:%02d", parts.hour ?? 8, parts.minute ?? 0)
        UserDefaults.standard.set(time, forKey: "briefingTime")
        do { try Briefing.setDaily(at: briefingOn ? time : nil); note = briefingOn ? "Briefing scheduled every day at \(time)." : "" }
        catch { note = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Morning briefing").font(.headline)
            Toggle("Show a briefing every day", isOn: $briefingOn).onChange(of: briefingOn) { _ in applyBriefing() }
            DatePicker("Time", selection: $briefingTime, displayedComponents: .hourAndMinute)
                .disabled(!briefingOn).onChange(of: briefingTime) { _ in if briefingOn { applyBriefing() } }
            LabeledContent("Weather city") { TextField("e.g. Chennai", text: $city).textFieldStyle(.roundedBorder) }
            LabeledContent("News topics") { TextField("technology, cricket, Chennai", text: $topics).textFieldStyle(.roundedBorder) }
            Toggle("Include the top of my Gmail inbox (opens Chrome)", isOn: $gmail)
            HStack {
                Button("Show briefing now") { assistant.ask("morning briefing", run: true) }
                Button("Weekly summary") { assistant.ask("weekly summary", run: true) }
            }
            .controlSize(.small)
            Text("Weather, today's calendar and reminders, Rova's jobs for the day, and headlines on your topics. Say “morning briefing” any time.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }

            Divider()
            Text("Calendar and Reminders").font(.headline)
            Toggle("Add “remind me” items to Apple Reminders", isOn: $syncReminders)
            Text("Reminders syncs through iCloud, so they alert on your iPhone too, and reminders made on the iPhone appear in the briefing. Try “add a meeting called design review tomorrow at 3pm”.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Allow Calendar") { Task { note = await CalendarStore.access(.event) ? "Calendar access is on." : "Turn on Calendars for Rova in System Settings → Privacy & Security." } }
                Button("Allow Reminders") { Task { note = await CalendarStore.access(.reminder) ? "Reminders access is on." : "Turn on Reminders for Rova in System Settings → Privacy & Security." } }
            }
            .controlSize(.small)

            Divider()
            Text("Clipboard").font(.headline)
            Toggle("Keep recent copied text (in memory only)", isOn: $keepClipboard)
            Toggle("Copy translations and fixes back to the clipboard", isOn: $copyResults)
            Text("Copy something, then say “translate this to Tamil”, “summarise this”, “fix this code”, “explain this” or “reply to this”. Passwords and card numbers are never kept.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if keepClipboard && !clipboard.items.isEmpty {
                ForEach(clipboard.items.prefix(6), id: \.self) { item in
                    HStack {
                        Text(item.replacingOccurrences(of: "\n", with: " ")).font(.caption).lineLimit(1)
                        Spacer()
                        Button { clipboard.copy(item) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy again")
                    }
                }
                Button("Clear history") { clipboard.clear() }.controlSize(.small)
            }

            Divider()
            Text("Coding project").font(.headline)
            HStack {
                Text(project.isEmpty ? "No project folder" : (project as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url { project = url.path }
                }
                if !project.isEmpty { Button("Clear") { project = "" } }
            }
            .controlSize(.small)
            if let folder = ProjectMode.folder {
                let commands = ProjectMode.commands(in: folder)
                Text("Tests: \(commands.test ?? "not detected") · Build: \(commands.build ?? "not detected")").font(.caption2).foregroundStyle(.secondary)
            }
            Text("Terminal commands run in this folder. Say “run the tests”, “fix the failing test” or “explain the error in my project”. File changes ask first and can be undone.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Divider()
            Text("Files and speed").font(.headline)
            Stepper("Clean-up sorts files older than \(cleanupDays) days", value: $cleanupDays, in: 1...365)
            Text("Say “clean up my downloads”. Files are moved into “Sorted by Rova”, never deleted, and “undo the clean-up” puts them back.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Answer short questions with a faster model", isOn: $fastModel)
            Text("On Automatic, quick questions use a small installed model (\(assistant.resolvedModels().fast ?? "none installed")) and plans use the larger one.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Divider()
            Text("Shortcuts").font(.headline)
            LabeledContent("Open Rova") { Text("⌥ Space").monospaced() }
            LabeledContent("Explain the front window") { Text("⌥ ⇧ Space").monospaced() }
            LabeledContent("From any app") { Text("Services → Ask Rova").font(.caption) }
        }
    }
}

/// One-click MCP servers. Tokens are stored only in Rova's mcp.json (readable by you alone).
struct MCPPresetsView: View {
    @State private var installed = MCPPresets.installed()
    @State private var adding: MCPPresets.Preset?
    @State private var secret = ""
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connected services (MCP)").font(.subheadline.bold())
            ForEach(MCPPresets.all) { preset in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(preset.title).font(.caption.bold())
                        Text(preset.note).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if installed.contains(preset.id) {
                        Button("Remove") { try? MCPPresets.remove(preset.id); installed = MCPPresets.installed() }
                    } else {
                        Button("Add") {
                            if preset.secret == nil { add(preset, nil) } else { secret = ""; adding = preset }
                        }
                    }
                }
                .controlSize(.small)
            }
            if let adding, let label = adding.secret?.label {
                HStack {
                    SecureField(label, text: $secret).textFieldStyle(.roundedBorder)
                    Button("Save") { add(adding, secret); self.adding = nil }.disabled(secret.isEmpty)
                    Button("Cancel") { self.adding = nil }
                }
                .controlSize(.small)
            }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func add(_ preset: MCPPresets.Preset, _ secret: String?) {
        do {
            try MCPPresets.add(preset, secret: secret)
            installed = MCPPresets.installed()
            note = "Added \(preset.title). Ask Rova to use it, for example “use github to list my open pull requests”."
        } catch {
            note = error.localizedDescription
        }
    }
}

/// First run: what this Mac can run, the recommended models, permissions, and a quick test.
struct FirstRunView: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var modelList: ModelManager
    @State private var step = 0
    @State private var downloading = false
    @State private var status = ""
    @State private var testResult = ""
    @State private var accessibility = AXIsProcessTrusted()
    @State private var screen = CGPreflightScreenCaptureAccess()
    @State private var calendar = false
    @State private var reminders = false

    private var recommended: [ModelManager.Suggested] {
        modelList.suggestions.filter { $0.best && [.agent, .coding].contains($0.suggestion.category) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Pet(style: assistant.petStyle).frame(width: 54, height: 54)
                VStack(alignment: .leading) {
                    Text("Set up Rova").font(.title2.bold())
                    Text("Step \(step + 1) of 3").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            switch step {
            case 0: models
            case 1: permissions
            default: test
            }
            Spacer(minLength: 0)
            HStack {
                Button("Skip setup") { assistant.finishOnboarding() }
                Spacer()
                if step > 0 { Button("Back") { step -= 1 } }
                Button(step == 2 ? "Finish" : "Next") {
                    if step == 2 { assistant.finishOnboarding() } else { step += 1 }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 470)
        .task { await modelList.refresh() }
    }

    private var models: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(MacHardware.current.summary).font(.callout)
            Text("GPU can use about \(ByteCountFormatter.string(fromByteCount: MacHardware.current.gpuBudget, countStyle: .memory)) for models.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Recommended for this Mac").font(.headline)
            ForEach(recommended) { row in
                HStack {
                    Image(systemName: row.installed ? "checkmark.circle.fill" : "arrow.down.circle").foregroundStyle(row.installed ? .green : .secondary)
                    VStack(alignment: .leading) {
                        Text(row.suggestion.name).font(.callout.monospaced())
                        Text(row.suggestion.why).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let bytes = row.bytes { Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)).font(.caption) }
                }
            }
            if let progress = modelList.entries.first(where: { $0.progress != nil }) {
                ProgressView(value: progress.progress ?? 0) { Text("Downloading \(progress.name)…").font(.caption) }
            }
            Button(downloading ? "Downloading…" : "Download recommended") { Task { await downloadRecommended() } }
                .disabled(downloading || recommended.allSatisfy(\.installed))
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            Text("More choices, including larger models for bigger Macs, are in Settings → Models.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func downloadRecommended() async {
        downloading = true
        defer { downloading = false }
        for row in recommended where !row.installed {
            status = "Downloading \(row.suggestion.name)…"
            if let problem = await modelList.addAndDownload(row.suggestion.name) { status = problem; return }
            while modelList.entries.contains(where: { $0.name == row.suggestion.name && $0.busy != nil }) {
                try? await Task.sleep(for: .seconds(1))
            }
        }
        status = "Models are ready."
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Rova asks before anything that sends, deletes, buys or changes files. These permissions let it see and act on the screen and read your schedule.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            row("Accessibility · clicks and typing", granted: accessibility) {
                _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
                Permissions.open(.accessibility)
            }
            ScreenPermissionRow()
            row("Calendar · briefing and events", granted: calendar) {
                Task { calendar = await CalendarStore.access(.event); if !calendar { Permissions.open(.calendars) } }
            }
            row("Reminders · iPhone sync", granted: reminders) {
                Task { reminders = await CalendarStore.access(.reminder); if !reminders { Permissions.open(.reminders) } }
            }
            Button("Check again") {
                accessibility = AXIsProcessTrusted()
                screen = CGPreflightScreenCaptureAccess()
                Task { calendar = await CalendarStore.access(.event); reminders = await CalendarStore.access(.reminder) }
            }
            .controlSize(.small)
        }
        .task {
            if #available(macOS 14.0, *) {
                calendar = EKEventStore.authorizationStatus(for: .event) == .fullAccess
                reminders = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
            }
            // Accessibility changes apply at once, so keep the row current while this page is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                accessibility = AXIsProcessTrusted()
            }
        }
    }

    private func row(_ title: String, granted: Bool, request: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(granted ? .green : .orange)
            Text(title).font(.callout)
            Spacer()
            if !granted { Button("Allow", action: request).controlSize(.small) }
        }
    }

    private var test: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try Rova").font(.headline)
            Text("This asks the local model a quick question to check everything works.").font(.callout)
            Button(testResult.isEmpty ? "Run a test" : "Run again") {
                testResult = "Working…"
                Task {
                    let result = await assistant.runQueued("what is 12 times 12?")
                    testResult = result.ok ? "✓ " + result.text : "Something went wrong: " + result.text
                }
            }
            if !testResult.isEmpty { Text(testResult).font(.callout).fixedSize(horizontal: false, vertical: true) }
            Text("Things to try next: “morning briefing”, “remind me to stretch in 30 minutes”, “what's on my calendar”, copy text and say “summarise this”, or press ⌥⇧Space on an error.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Opens the right Privacy pane, restarts Rova, and clears a stale Screen Recording entry.
enum Permissions {
    enum Pane: String {
        case screen = "Privacy_ScreenCapture", accessibility = "Privacy_Accessibility", calendars = "Privacy_Calendars"
        case reminders = "Privacy_Reminders", microphone = "Privacy_Microphone", automation = "Privacy_Automation"
    }

    /// The system flag is cached for the life of the process, so also test what the permission actually allows:
    /// other apps' window titles are visible only when Screen Recording is really granted.
    static var screenGranted: Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        let own = ProcessInfo.processInfo.processIdentifier
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { ($0[kCGWindowOwnerPID as String] as? Int32) != own
            && ($0[kCGWindowLayer as String] as? Int) == 0
            && !(($0[kCGWindowName as String] as? String) ?? "").isEmpty }
    }

    /// Written at launch so the state can be checked from outside: defaults read local.rova.pet screenDiagnosis
    static func recordDiagnosis() {
        let titles = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let named = titles.filter { !(($0[kCGWindowName as String] as? String) ?? "").isEmpty }.count
        UserDefaults.standard.set("preflight=\(CGPreflightScreenCaptureAccess()) namedWindows=\(named)/\(titles.count) path=\(Bundle.main.bundlePath) at=\(Date())",
                                  forKey: "screenDiagnosis")
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") { NSWorkspace.shared.open(url) }
    }

    /// macOS reports a new Screen Recording grant only to a freshly started app.
    @MainActor
    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    /// Removes Rova's own Screen Recording entry (often left over from an older build), then asks again.
    static func resetScreenRecording() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", "ScreenCapture", Bundle.main.bundleIdentifier ?? "local.rova.pet"]
        try? task.run()
        task.waitUntilExit()
        _ = CGRequestScreenCaptureAccess()
        open(.screen)
    }
}

/// The Screen Recording row: Allow, then a Restart button, plus a reset for entries that no longer apply.
struct ScreenPermissionRow: View {
    @State private var granted = Permissions.screenGranted
    @State private var asked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(granted ? .green : .orange)
                Text("Screen Recording · reading the screen").font(.callout)
                Spacer()
                if !granted {
                    Button(asked ? "Open Settings" : "Allow") {
                        if !asked { _ = CGRequestScreenCaptureAccess() }
                        Permissions.open(.screen)
                        asked = true
                    }
                    .controlSize(.small)
                }
            }
            if !granted && asked {
                Text("Turn Rova on in the list, then restart Rova so macOS applies it. If Rova is already on but this still shows, reset it.")
                    .onAppear { granted = Permissions.screenGranted }
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Restart Rova") { Permissions.relaunch() }
                    Button("Reset Rova's entry") { Permissions.resetScreenRecording() }
                }
                .controlSize(.small)
            }
        }
    }
}
