import AppKit
import Foundation

/// Runs a planned request: each step uses a reliable skill when one fits, and the computer agent otherwise.
@MainActor
enum TaskRunner {
    struct Models {
        var chat: String
        var agent: String
        var coding: String
    }

    struct Outcome {
        var text: String
        var sources: [WebCitation] = []
        var unverifiedWeb = false
        var stepsFailed = 0
        var usedTools = false
    }

    static func run(prompt: String, models: Models, context: String, memory: String,
                    handlers: AgentBrain.Handlers) async throws -> Outcome {
        var notes: [String] = []
        if Credentials.containsSecret(prompt) { notes.append(Credentials.refusal) }

        let mode = TaskPlanner.detectMode(prompt)
        handlers.status(mode == .extended ? "Planning (extended)…" : "Planning…")
        let steps = await TaskPlanner.plan(prompt, model: models.agent)
        try Task.checkCancellation()
        let multi = steps.count > 1
        var outcome = Outcome(text: "")
        var sections: [String] = []
        var earlier: [String] = []

        for (index, step) in steps.enumerated() {
            try Task.checkCancellation()
            var marker = AgentStep(id: "plan-\(index)", icon: step.icon,
                                   title: multi ? "\(index + 1). \(step.title)" : step.title)
            handlers.step(marker)
            handlers.status(step.title)
            do {
                let result = try await perform(step, models: models, context: context, memory: memory,
                                               earlier: earlier, handlers: handlers)
                outcome.sources += result.sources
                outcome.unverifiedWeb = outcome.unverifiedWeb || result.unverifiedWeb
                marker.state = .done
                marker.detail = String(result.text.prefix(120))
                sections.append(multi ? "**\(index + 1). \(step.title)**\n\(result.text)" : result.text)
                earlier.append("\(step.title): \(result.text.prefix(400))")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                outcome.stepsFailed += 1
                marker.state = .failed
                marker.detail = error.localizedDescription
                // In extended mode, try re-planning with the error context.
                if mode == .extended && multi {
                    let fallbackText = "Couldn’t finish \(step.title): \(error.localizedDescription)"
                    sections.append("**\(index + 1). \(step.title)**\n\(fallbackText)")
                    earlier.append("FAILED \(step.title): \(error.localizedDescription)")
                } else {
                    sections.append(multi ? "**\(index + 1). \(step.title)**\nCouldn’t finish: \(error.localizedDescription)"
                                          : "Couldn’t finish: \(error.localizedDescription)")
                    if !multi { handlers.step(marker); throw error }
                }
            }
            handlers.step(marker)
        }

        // Extended mode: if there were failures, synthesize what was gathered.
        if mode == .extended && outcome.stepsFailed > 0 && !earlier.isEmpty {
            handlers.status("Reviewing results…")
            let summary = try? await answer(
                "The user asked: \(prompt)\n\nHere is what was done:\n\(earlier.joined(separator: "\n"))\n\nSummarize the results. Note what failed and what succeeded.",
                model: models.chat,
                system: "You are NOVA. Concisely summarize results from multiple steps. Note failures honestly.",
                context: "", earlier: [])
            if let summary { sections.append("**Summary**\n\(summary)") }
        }

        outcome.text = (notes + sections).joined(separator: "\n\n")
        outcome.usedTools = steps.contains { ![.chat, .coding].contains($0.skill) }
        return outcome
    }

    // MARK: Steps

    private static func perform(_ step: PlanStep, models: Models, context: String, memory: String,
                                earlier: [String], handlers: AgentBrain.Handlers) async throws -> Outcome {
        switch step.skill {
        case .youtube:
            return Outcome(text: try await YouTubePlayback.play(step.input))

        case .shop:
            return Outcome(text: try await Shopping.prices(of: step.input, store: step.store ?? TaskPlanner.defaultAmazon,
                                                           status: handlers.status))

        case .webAnswer:
            let research = try await WebResearch.run(request: step.input, query: step.input, model: models.chat, handlers: quiet(handlers))
            return Outcome(text: research.text, sources: research.sources, unverifiedWeb: !research.verified)

        case .google:
            guard let url = QuickAction.googleURL(step.input) else { throw NovaError("That search is empty or too long.") }
            try await openInChrome(url)
            return Outcome(text: "Opened Google results for “\(step.input)” in Chrome.")

        case .openURL:
            guard let url = URL(string: step.input), ["https", "http"].contains(url.scheme ?? "") else {
                throw NovaError("That web address isn’t valid.")
            }
            try await openInChrome(url)
            return Outcome(text: "Opened \(url.host ?? url.absoluteString) in Chrome.")

        case .openApp:
            let name = step.input
            let result = await Task.detached { NovaTools.perform("open_app", arguments: [name]) }.value
            if let error = result["error"] as? String { throw NovaError(error) }
            return Outcome(text: "Opened \(name).")

        case .timer:
            return Outcome(text: try startTimer(step.input))

        case .coding:
            handlers.status("Writing code with \(models.coding)…")
            let answer = try await answer(step.input, model: models.coding, system: """
                You are NOVA's coding assistant. Write correct, complete, runnable code with short explanations.
                Use fenced code blocks with the language name. Say what you assumed. Do not claim you ran the code.
                """, context: context, earlier: earlier)
            return Outcome(text: answer)

        case .chat:
            handlers.status("Thinking with \(models.chat)…")
            let reply = try await answer(step.input, model: models.chat, system: """
                You are NOVA, a concise personal assistant on the user's Mac. Reply in English unless the user writes in Tamil.
                Never claim you performed actions. \(memory.isEmpty ? "" : "User preferences: \(memory)")
                """, context: context, earlier: earlier)
            return Outcome(text: reply)

        case .computer:
            var captured = ""
            let local = AgentBrain.Handlers(
                session: handlers.session,
                text: { text in captured = captured.isEmpty ? text : captured + "\n\n" + text },
                final: { text in if captured.isEmpty { captured = text } },
                step: handlers.step, status: handlers.status)
            let goal = Credentials.redact(step.input) + (earlier.isEmpty ? "" : "\nEarlier steps in this request: " + earlier.joined(separator: " | "))
            try await LocalAgent.run(prompt: goal, model: models.agent, context: context, handlers: local)
            return Outcome(text: captured.isEmpty ? "Done." : captured)
        }
    }

    /// Hides the research helper's own step list so the plan's steps stay readable.
    private static func quiet(_ handlers: AgentBrain.Handlers) -> AgentBrain.Handlers {
        AgentBrain.Handlers(session: handlers.session, text: { _ in }, final: { _ in }, step: { _ in }, status: handlers.status)
    }

    private static func answer(_ question: String, model: String, system: String, context: String, earlier: [String]) async throws -> String {
        var messages: [[String: Any]] = [["role": "system", "content": system]]
        if !context.isEmpty { messages.append(["role": "user", "content": "Earlier conversation, for reference only:\n" + String(context.suffix(1_800))]) }
        if !earlier.isEmpty { messages.append(["role": "user", "content": "Results of earlier steps in this request:\n" + earlier.joined(separator: "\n")]) }
        messages.append(["role": "user", "content": Credentials.redact(question)])
        var text = ""
        try await ModelClient.stream(route: .primary, model: model, messages: messages, temperature: 0.3,
                                     thinking: false, image: nil) { text += $0 }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NovaError("The local model returned an empty answer.") }
        return trimmed
    }

    static func openInChrome(_ url: URL) async throws {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            NSWorkspace.shared.open(url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: configuration)
    }

    private static func startTimer(_ input: String) throws -> String {
        guard let match = input.lowercased().firstMatch(of: #/([0-9]{1,4})\s*(second|sec|minute|min|hour|hr)/#),
              let amount = Int(match.1), amount > 0 else { throw NovaError("Say how long, for example “timer for 5 minutes”.") }
        let unit = String(match.2)
        let seconds = amount * (unit.hasPrefix("h") ? 3_600 : unit.hasPrefix("m") ? 60 : 1)
        guard seconds <= 86_400 else { throw NovaError("Timers can be up to 24 hours.") }
        let label = "\(amount) \(unit.hasPrefix("h") ? "hour" : unit.hasPrefix("m") ? "minute" : "second")\(amount == 1 ? "" : "s")"
        Task.detached {
            try? await Task.sleep(for: .seconds(seconds))
            _ = NovaTools.perform("notify", arguments: ["NOVA timer", "Your \(label) timer is done."])
            NSSound(named: "Glass")?.play()
        }
        return "Started a \(label) timer. NOVA will notify you while it’s running."
    }
}

/// Reads product prices from store search pages in NOVA's isolated browser. It never buys or adds to a cart.
enum Shopping {
    static func prices(of product: String, store: String, status: @escaping (String) -> Void) async throws -> String {
        let stores = store == "compare"
            ? (TaskPlanner.defaultAmazon == "amazon.in" ? ["amazon.in", "flipkart.com"] : [TaskPlanner.defaultAmazon])
            : [store]
        var sections: [String] = []
        var failures: [String] = []
        for host in stores {
            status("Checking \(host) for \(product)…")
            do {
                let results = try await PlaywrightBrowser.runAsync("shop", value: product, query: host)
                sections.append(format(results, host: host, product: product))
            } catch {
                let message = error.localizedDescription
                if message.hasPrefix("STORE_BUSY") {
                    // The store refused the background check. Show the real page in the user's own Chrome instead.
                    if let url = searchURL(product, host: host) { try? await TaskRunner.openInChrome(url) }
                    failures.append("\(host) limited NOVA’s background check, so I opened its results in Chrome for you.")
                } else {
                    failures.append("\(host): \(message)")
                }
            }
        }
        guard !sections.isEmpty else { throw NovaError(failures.joined(separator: " ")) }
        return (sections + failures).joined(separator: "\n\n") + "\n\nPrices change often. Open a link to confirm before buying."
    }

    private static func format(_ results: [PlaywrightBrowser.Result], host: String, product: String) -> String {
        let rows = results.prefix(5).enumerated().map { index, row in
            var line = "\(index + 1). \(row.price ?? "?") · \(row.title)"
            if let rating = row.rating { line += " · \(rating)★" }
            if row.snippet == "Sponsored" { line += " · ad" }
            return line + "\n   \(row.url.absoluteString)"
        }
        let values = results.compactMap { row in row.price.flatMap(number) }
        let lowest = values.min().flatMap { low in results.first { row in row.price.flatMap(number) == low } }
        var text = "**\(host)** results for “\(product)”:\n" + rows.joined(separator: "\n")
        if let lowest, let price = lowest.price { text += "\nLowest shown: \(price) for \(lowest.title.prefix(70))." }
        return text
    }

    private static func number(_ price: String) -> Double? {
        Double(price.filter { $0.isNumber || $0 == "." })
    }

    static func searchURL(_ product: String, host: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "www." + host
        parts.path = host == "flipkart.com" ? "/search" : "/s"
        parts.queryItems = [URLQueryItem(name: host == "flipkart.com" ? "q" : "k", value: product)]
        return parts.url
    }
}
