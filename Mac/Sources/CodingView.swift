import AppKit
import SwiftUI

struct CodingView: View {
    @ObservedObject var actions: QuickActions
    @State private var project: URL?
    @State private var status = ""
    @State private var launching = false
    @State private var review: LaunchReview?

    private struct LaunchReview: Identifiable {
        var id = UUID()
        let cli: CodingCLI
        let directory: URL
        let executable: String
        let prompt: String

        var command: String { cli.command(executable: executable, directory: directory.path, prompt: prompt) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Coding agents", systemImage: "terminal").font(.headline)
            Picker("Agent", selection: $actions.cli) {
                ForEach(CodingCLI.allCases) { Text($0.rawValue).tag($0) }
            }
            Text(actions.cli.executable ?? "Executable missing. Install this CLI and sign in from Terminal.")
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Button("Choose Project…") {
                    let picker = NSOpenPanel()
                    picker.canChooseFiles = false
                    picker.canChooseDirectories = true
                    picker.allowsMultipleSelection = false
                    if picker.runModal() == .OK { project = picker.url?.resolvingSymlinksInPath() }
                }
                Text(project?.path ?? "No project selected").lineLimit(1).truncationMode(.middle)
            }
            TextEditor(text: $actions.codingPrompt)
                .accessibilityLabel("Coding task")
                .frame(minHeight: 135)
            Text("The interactive CLI uses its existing sign-in and usage limits. Rova requests the CLI’s approval mode. Its provider receives the task and any project context the CLI sends.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(status).font(.caption)
                Spacer()
                Button("Review CLI Task") {
                    guard let executable = actions.cli.executable, let project else { return }
                    review = LaunchReview(cli: actions.cli, directory: project,
                                          executable: executable, prompt: actions.codingPrompt)
                }
                .buttonStyle(.borderedProminent)
                .disabled(project == nil || actions.cli.executable == nil || launching
                          || actions.codingPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || actions.codingPrompt.utf8.count > 8_192 || actions.codingPrompt.contains("\0"))
            }
        }
        .padding(14)
        .sheet(item: $review) { task in
            VStack(alignment: .leading, spacing: 12) {
                Text("Start \(task.cli.rawValue) in Terminal?").font(.title2.bold())
                Text("Review the executable, project directory, and task below.")
                ScrollView {
                    Text(task.command).font(.system(.body, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 95, maxHeight: 225)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { review = nil }.keyboardShortcut(.cancelAction)
                    Button("Start in Terminal") {
                        review = nil
                        launching = true
                        Task {
                            defer { launching = false }
                            do {
                                try await launch(task)
                                status = "Handed off to Terminal. Use the CLI there to continue or stop."
                            } catch { status = error.localizedDescription }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(22).frame(width: 510)
        }
    }

    @MainActor
    private func launch(_ task: LaunchReview) async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("rova-cli-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        let script = folder.appendingPathComponent("Rova-\(task.cli.id == .codex ? "Codex" : "Claude").command")
        do {
            // The launcher is single-use. Shell quoting keeps the task a single literal argument.
            let text = "#!/bin/bash\n/bin/rm -f -- \"$0\"\n/bin/rmdir -- \(CodingCLI.quote(folder.path))\n"
                + task.command + "\n"
            guard fm.createFile(atPath: script.path, contents: Data(text.utf8),
                                attributes: [.posixPermissions: 0o700]) else {
                throw RovaError("Could not prepare the Terminal launcher.")
            }
            let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app", isDirectory: true)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: configuration)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }
}
