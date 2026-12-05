import SwiftUI

/// Runs prompts one after another through the normal chat path. Each task can have a "done when" check that a
/// local model verifies; failed checks are retried. The whole queue can repeat until stopped.
@MainActor
final class TaskQueue: ObservableObject {
    struct Item: Codable, Identifiable, Equatable {
        enum State: String, Codable { case waiting, running, done, failed, stopped }
        var id = UUID()
        var prompt: String
        var check = ""
        var state = State.waiting
        var result = ""
        var attempts = 0
    }

    @Published var items: [Item] = [] { didSet { save() } }
    @Published var repeatQueue = false { didSet { save() } }
    @Published var waitMinutes = 0 { didSet { save() } }
    @Published var maxRounds = 0 { didSet { save() } }
    @Published private(set) var running = false
    @Published private(set) var round = 0
    @Published private(set) var status = "Add tasks, then press Start."

    private weak var assistant: Assistant?
    private var loop: Task<Void, Never>?
    private let file = URL.applicationSupportDirectory.appending(path: "NOVA/queue.json")

    private struct Saved: Codable { var items: [Item]; var repeatQueue: Bool; var waitMinutes: Int; var maxRounds: Int }

    init(assistant: Assistant) {
        self.assistant = assistant
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            items = saved.items.map { var item = $0; if item.state == .running { item.state = .stopped }; return item }
            repeatQueue = saved.repeatQueue
            waitMinutes = saved.waitMinutes
            maxRounds = saved.maxRounds
        }
    }

    private func save() {
        let saved = Saved(items: items.map { var item = $0; item.prompt = Credentials.redact(item.prompt); return item },
                          repeatQueue: repeatQueue, waitMinutes: waitMinutes, maxRounds: maxRounds)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
    }

    func add(_ prompt: String, check: String = "") {
        let text = Credentials.redact(prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty, items.count < 30 else { return }
        items.append(Item(prompt: text, check: check.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    func remove(_ id: UUID) { if !running { items.removeAll { $0.id == id } } }
    func clearFinished() { if !running { items.removeAll { $0.state == .done } } }

    func start() {
        guard !running, !items.isEmpty, let assistant else { return }
        running = true
        round = 0
        loop = Task { [weak self] in
            await self?.runRounds(assistant)
        }
    }

    func stop() {
        loop?.cancel()
        assistant?.cancelGeneration()
        status = "Stopping…"
    }

    private func runRounds(_ assistant: Assistant) async {
        defer {
            running = false
            for index in items.indices where items[index].state == .running { items[index].state = .stopped }
        }
        repeat {
            round += 1
            for index in items.indices { items[index].state = .waiting; items[index].attempts = 0 }
            for index in items.indices {
                if Task.isCancelled { status = "Stopped."; return }
                await runItem(at: index, assistant: assistant)
            }
            if Task.isCancelled { status = "Stopped."; return }
            let finished = !repeatQueue || (maxRounds > 0 && round >= maxRounds)
            if finished { break }
            if waitMinutes > 0 {
                status = "Round \(round) finished. Next round in \(waitMinutes) min."
                do { try await Task.sleep(for: .seconds(waitMinutes * 60)) } catch { status = "Stopped."; return }
            }
        } while !Task.isCancelled
        let done = items.filter { $0.state == .done }.count
        status = "Finished \(round) round\(round == 1 ? "" : "s"). \(done) of \(items.count) tasks done."
    }

    private func runItem(at index: Int, assistant: Assistant) async {
        let item = items[index]
        let limit = item.check.isEmpty ? 1 : 3
        var feedback = ""
        items[index].state = .running
        for attempt in 1...limit {
            if Task.isCancelled { items[index].state = .stopped; return }
            items[index].attempts = attempt
            status = "Round \(round) · task \(index + 1) of \(items.count)" + (attempt > 1 ? " · try \(attempt)" : "")
            let prompt = feedback.isEmpty ? item.prompt
                : item.prompt + "\n\nThe previous attempt did not finish the task: \(feedback). Try a different approach."
            let (ok, text) = await assistant.runQueued(prompt)
            items[index].result = String(text.prefix(600))
            if Task.isCancelled { items[index].state = .stopped; return }
            if item.check.isEmpty {
                items[index].state = ok ? .done : .failed
                return
            }
            let verdict = await verify(check: item.check, task: item.prompt, result: text, model: assistant.resolvedModels().agent)
            if verdict.done { items[index].state = .done; return }
            feedback = verdict.reason
        }
        items[index].state = .failed
        items[index].result += "\nCheck not met: \(feedback)"
    }

    private struct Verdict: Decodable { let done: Bool; let reason: String }

    private func verify(check: String, task: String, result: String, model: String) async -> Verdict {
        let format: [String: Any] = [
            "type": "object",
            "properties": ["done": ["type": "boolean"], "reason": ["type": "string"]],
            "required": ["done", "reason"],
        ]
        let prompt = "Task: \(task)\nDone when: \(check)\nResult NOVA reported:\n\(result.prefix(2_500))"
        guard let raw = try? await ModelClient.localDecision(model: model, instructions: """
            Decide whether the reported result meets the "done when" condition. Judge only from the result text.
            If the result says it could not finish, or the condition is not clearly met, answer done false with a short reason.
            """, prompt: prompt, format: format),
              let verdict = try? JSONDecoder().decode(Verdict.self, from: Data(raw.utf8)) else {
            return Verdict(done: false, reason: "the result could not be checked")
        }
        return verdict
    }
}

struct TaskQueueView: View {
    @ObservedObject var queue: TaskQueue
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var check = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Task queue", systemImage: "list.number").font(.title2.bold())
            Text("Tasks run one after another in chat, using the current mode (Local or Claude). Add a “done when” check to have NOVA verify and retry a task.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(Array(queue.items.enumerated()), id: \.element.id) { index, item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: icon(item.state)).foregroundStyle(color(item.state)).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(index + 1). \(item.prompt)").lineLimit(3)
                            if !item.check.isEmpty { Text("Done when: \(item.check)").font(.caption).foregroundStyle(.secondary) }
                            if !item.result.isEmpty { Text(item.result).font(.caption2).foregroundStyle(.secondary).lineLimit(3) }
                        }
                        Spacer()
                        if !queue.running {
                            Button { queue.remove(item.id) } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.borderless).help("Remove")
                        }
                    }
                }
                .onMove { from, to in if !queue.running { queue.items.move(fromOffsets: from, toOffset: to) } }
            }
            .frame(minHeight: 160)
            VStack(alignment: .leading, spacing: 6) {
                TextField("Task, for example “Play Believer on YouTube”", text: $prompt)
                TextField("Done when (optional), for example “the reply lists a price”", text: $check)
                HStack {
                    Button("Add task") { queue.add(prompt, check: check); prompt = ""; check = "" }
                        .disabled(prompt.trimmingCharacters(in: .whitespaces).isEmpty || queue.running)
                    Button("Clear finished") { queue.clearFinished() }.disabled(queue.running)
                }
            }
            Divider()
            HStack(spacing: 14) {
                Toggle("Repeat the queue", isOn: $queue.repeatQueue)
                Stepper("Wait \(queue.waitMinutes) min", value: $queue.waitMinutes, in: 0...1_440, step: 5).disabled(!queue.repeatQueue)
                Stepper(queue.maxRounds == 0 ? "Until stopped" : "\(queue.maxRounds) rounds", value: $queue.maxRounds, in: 0...100)
                    .disabled(!queue.repeatQueue)
            }
            .font(.caption)
            HStack {
                Text(queue.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if queue.running {
                    Button("Stop", role: .destructive) { queue.stop() }
                } else {
                    Button("Start") { queue.start() }.buttonStyle(.borderedProminent).disabled(queue.items.isEmpty)
                }
                Button("Close") { dismiss() }
            }
        }
        .padding(20).frame(width: 560, height: 560)
    }

    private func icon(_ state: TaskQueue.Item.State) -> String {
        switch state {
        case .waiting: return "circle"
        case .running: return "arrow.triangle.2.circlepath"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .stopped: return "stop.circle"
        }
    }

    private func color(_ state: TaskQueue.Item.State) -> Color {
        switch state {
        case .done: return .green
        case .failed: return .orange
        case .running: return .accentColor
        default: return .secondary
        }
    }
}
