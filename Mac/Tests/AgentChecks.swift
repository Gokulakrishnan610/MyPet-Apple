import Foundation

// Live check of the planner and runner with real local models. Needs Ollama and network access.
@main
@MainActor
enum AgentChecks {
    static func main() async {
        let runtime = LocalRuntime()
        let manager = ModelManager(runtime: runtime)
        await manager.refresh()
        print("Installed:", manager.installedNames.joined(separator: ", "))
        print("This Mac:", MacHardware.current.summary, "· GPU budget", ByteCountFormatter.string(fromByteCount: MacHardware.current.gpuBudget, countStyle: .memory))
        for row in manager.suggestions where row.suggestion.category == .agent || row.suggestion.category == .coding {
            print("  suggest", row.suggestion.name, row.fit?.label ?? "size unknown", row.best ? "(best)" : "")
        }
        let agent = ["qwen3:4b-instruct", "qwen2.5:3b", "qwen2.5:1.5b"].first(where: manager.installedNames.contains) ?? "qwen2.5:1.5b"
        print("Agent model:", agent)

        let ambiguous = "I need two things: the cost of a logitech mx master 3s mouse on flipkart, and a short haiku about rain"
        let start = Date()
        let planned = await TaskPlanner.modelPlan(ambiguous, model: agent) ?? []
        print(String(format: "Model plan (%.1fs):", Date().timeIntervalSince(start)), planned.map { "\($0.skill.rawValue)(\($0.input)\($0.store.map { " @" + $0 } ?? ""))" })

        let handlers = AgentBrain.Handlers(session: { _ in }, text: { _ in }, final: { _ in },
                                           step: { step in print("   step:", step.title, step.state.rawValue, step.detail.prefix(80)) },
                                           status: { _ in })
        let models = TaskRunner.Models(chat: agent, agent: agent, coding: agent)
        for request in ["what is the price of boat airdopes 141 on flipkart and then tell me what 17 times 23 is",
                        "write a python function that checks if a string is a palindrome",
                        "log in to my college portal, my password is Hunter2024"] {
            print("\nREQUEST:", request)
            let began = Date()
            do {
                let outcome = try await TaskRunner.run(prompt: request, models: models, context: "", memory: "", handlers: handlers)
                print(String(format: "RESULT (%.1fs, used tools: %@):", Date().timeIntervalSince(began), outcome.usedTools ? "yes" : "no"))
                print(outcome.text.prefix(900))
            } catch {
                print("ERROR:", error.localizedDescription)
            }
            if request.contains("college portal") { break }
        }
        runtime.shutdown()
        exit(0)
    }
}
