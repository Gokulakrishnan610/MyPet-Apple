import Foundation

/// One step of a request, handled by a reliable built-in skill or by the general computer agent.
struct PlanStep: Codable, Equatable {
    enum Skill: String, Codable, CaseIterable {
        case youtube      // play a song or video on YouTube in Chrome
        case shop         // read product prices from store search pages
        case webAnswer    // search public websites and answer with sources
        case google       // open Google results in Chrome
        case openApp      // open a Mac app
        case openURL      // open a web address in Chrome
        case timer        // remind after a delay
        case coding       // write or explain code with the coding model
        case chat         // answer from the local model, no actions
        case computer     // operate apps and websites step by step
        case remember     // save a fact about the user
        case reminder     // notify the user at a time
        case schedule     // run a request later or on repeat
        case system       // Mac controls: volume, appearance, battery, lock
        case briefing     // morning briefing: weather, calendar, reminders, news
        case calendar     // read today's or tomorrow's events
        case calendarAdd  // add a calendar event
        case watch        // alert when a price drops or a page changes
        case weekly       // summary of the last seven days
        case cleanup      // sort older files in Downloads
        case undoCleanup  // put the last clean-up back
        case clipboard    // translate, summarise, fix or explain copied text
        case screen       // explain what is in the front window
        case document     // answer from a PDF, Word or text file, or a folder
        case saveSkill    // keep the last request as a skill
        case resume       // continue the unfinished request
    }

    var skill: Skill
    var input: String
    /// For shop: the store (amazon.in, flipkart.com, …) or "compare".
    var store: String?
    /// For reminder and schedule: when to run, e.g. "in 10 minutes" or "every day at 8:00".
    var when: String?

    /// Lookups that do not depend on earlier steps or touch the screen, so they can run at the same time.
    var isIndependent: Bool { skill == .webAnswer || skill == .shop }

    var title: String {
        switch skill {
        case .youtube: return "Play “\(input)” on YouTube"
        case .shop: return "Find the price of \(input)"
        case .webAnswer: return "Look up \(input)"
        case .google: return "Search Google for \(input)"
        case .openApp: return "Open \(input)"
        case .openURL: return "Open \(input)"
        case .timer: return "Timer: \(input)"
        case .coding: return "Write code"
        case .chat: return "Answer"
        case .computer:
            let line = input.split(separator: "\n").first.map(String.init) ?? input
            return line.count > 70 ? String(line.prefix(67)) + "…" : line
        case .remember: return "Remember: \(input.prefix(60))"
        case .reminder: return "Reminder \(when ?? ""): \(input.prefix(50))"
        case .schedule: return "Schedule \(when ?? ""): \(input.prefix(50))"
        case .system: return "Mac: \(input)"
        case .briefing: return "Morning briefing"
        case .calendar: return "Calendar \(input)"
        case .calendarAdd: return "Add event: \(input.prefix(50))"
        case .watch: return "Watch: \(input.prefix(60))"
        case .weekly: return "Weekly summary"
        case .cleanup: return "Tidy \(URL(fileURLWithPath: input).lastPathComponent)"
        case .undoCleanup: return "Undo the last clean-up"
        case .clipboard: return "Copied text: \(input)"
        case .screen: return "Read the front window"
        case .document: return "Read \(URL(fileURLWithPath: store ?? input).lastPathComponent)"
        case .saveSkill: return "Save as a skill"
        case .resume: return "Resume the unfinished task"
        }
    }

    var icon: String {
        switch skill {
        case .youtube: return "play.rectangle"
        case .shop: return "cart"
        case .webAnswer: return "globe"
        case .google: return "magnifyingglass"
        case .openApp: return "app"
        case .openURL: return "link"
        case .timer: return "timer"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .chat: return "text.bubble"
        case .computer: return "cursorarrow.motionlines"
        case .remember: return "brain"
        case .reminder: return "bell"
        case .schedule: return "calendar.badge.clock"
        case .system: return "gearshape"
        case .briefing: return "sun.max"
        case .calendar, .calendarAdd: return "calendar"
        case .watch: return "eye"
        case .weekly: return "chart.bar"
        case .cleanup, .undoCleanup: return "folder"
        case .clipboard: return "doc.on.clipboard"
        case .screen: return "macwindow"
        case .document: return "doc.text.magnifyingglass"
        case .saveSkill: return "square.and.arrow.down"
        case .resume: return "arrow.clockwise"
        }
    }
}

enum TaskPlanner {
    /// How deep the planner should go.
    enum PlanMode { case quick, extended }

    /// Detects whether this request needs deep planning or can be handled quickly.
    static func detectMode(_ text: String) -> PlanMode {
        let words = text.split(whereSeparator: \.isWhitespace).count
        let parts = split(text)
        // Multi-part requests with 3+ parts need extended planning
        if parts.count >= 3 { return .extended }
        // Research, comparison, analysis, detailed tasks
        let extended = #"(?i)\b(research|analy[sz]e|compar[ei]|investigate|detailed|thorough|report|summariz|design|build|create a.*project|architecture|plan|step.by.step|3d|model|blender|cad|civil)\b"#
        if text.range(of: extended, options: .regularExpression) != nil { return .extended }
        // Long, complex descriptions
        if words > 30 { return .extended }
        return .quick
    }

    /// Splits a request into ordered steps. Rules handle common requests instantly; the local model plans the rest.
    /// In extended mode, the model gets richer instructions and can produce sub-steps.
    static func plan(_ request: String, model: String?) async -> [PlanStep] {
        withContext(await basePlan(request, model: model))
    }

    /// A search right after opening a site searches that site: "open youtube.com and search for lofi music".
    static func withContext(_ steps: [PlanStep]) -> [PlanStep] {
        var out = steps
        for i in out.indices.dropFirst() where out[i].skill == .google {
            guard out[i - 1].skill == .openURL, let opened = URL(string: out[i - 1].input)?.host?.lowercased() else { continue }
            let host = opened.hasPrefix("www.") ? String(opened.dropFirst(4)) : opened
            let query = out[i].input
            if host == "youtube.com" || host == "m.youtube.com" {
                var parts = URLComponents(string: "https://www.youtube.com/results")!
                parts.queryItems = [URLQueryItem(name: "search_query", value: query)]
                if let url = parts.url?.absoluteString {
                    out[i - 1] = PlanStep(skill: .openURL, input: url)
                    out.remove(at: i)
                    return withContext(out)
                }
            } else if let store = storeName(host) {
                out[i] = PlanStep(skill: .shop, input: query, store: store)
            } else {
                out[i].input = query + " site:" + host
            }
        }
        return out
    }

    private static func basePlan(_ request: String, model: String?) async -> [PlanStep] {
        let text = Credentials.redact(request).trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = detectMode(text)
        let parts = split(text)
        let ruled = parts.map(classify)
        if let skill = UserSkills.matching(text).first, ruled.allSatisfy({ $0 == nil || [.computer, .chat, .webAnswer, .google].contains($0!.skill) }) {
            return [PlanStep(skill: .computer, input: text + "\nFollow these steps from the user's skill “\(skill.name)”:\n" + String(skill.body.prefix(3_000)))]
        }

        // Quick mode: rules cover it → done. Otherwise single fallback, no model call needed for simple tasks.
        if mode == .quick {
            if !ruled.contains(where: { $0 == nil }) { return ruled.compactMap { $0 } }
            // Keep every part the rules understood; only the unknown parts go to the agent or chat.
            // (A small model re-planning the whole request made up steps such as "openChrome".)
            if ruled.contains(where: { $0 != nil }) || parts.count == 1 {
                return parts.enumerated().map { index, part in ruled[index] ?? fallback(part) }
            }
        }

        // If rules cover everything, use them even in extended mode.
        if !ruled.contains(where: { $0 == nil }) { return ruled.compactMap { $0 } }

        // Model planning with richer instructions for extended mode.
        if let model {
            let planned = mode == .extended
                ? await extendedModelPlan(text, model: model)
                : await modelPlan(text, model: model)
            if let planned, !planned.isEmpty { return planned }
        }

        return parts.enumerated().map { index, part in ruled[index] ?? fallback(part) }
    }

    /// Extended model planning: allows more steps, verification hints, and sub-task decomposition.
    private static func extendedModelPlan(_ request: String, model: String) async -> [PlanStep]? {
        let format: [String: Any] = [
            "type": "object",
            "properties": [
                "steps": [
                    "type": "array", "maxItems": 10,
                    "items": [
                        "type": "object",
                        "properties": [
                            "skill": ["type": "string", "enum": PlanStep.Skill.allCases.map(\.rawValue)],
                            "input": ["type": "string"],
                            "store": ["type": "string"],
                            "when": ["type": "string"],
                        ],
                        "required": ["skill", "input"],
                    ],
                ],
            ],
            "required": ["steps"],
        ]
        let instructions = """
            You turn a complex user request into ordered steps for Rova, a Mac assistant. Break complex tasks into clear sub-tasks. Return JSON only.
            Skills:
            youtube: play a song or video on YouTube. input = the song or video name.
            shop: find product prices on a store. input = product name only. store = amazon.in, amazon.com, flipkart.com, or compare.
            webAnswer: for facts that need the internet: news, prices, schedules, details. input = a short search query.
            google: open Google search results in Chrome. input = the query.
            openApp: open a Mac app. input = app name.   openURL: open a web address. input = the full https URL.
            timer: input like "5 minute".
            coding: write, fix or explain code, generate scripts, create HTML/CSS/JS. Can handle 3D code (Three.js, SceneKit), designs, and projects. input = the full request.
            chat: answer from knowledge, write something, summarize, translate, explain. input = the request.
            computer: anything that needs clicking, typing, reading apps or websites, using any Mac app (Blender, Figma, Notes, etc.), reading or writing files, or running terminal commands. input = a clear instruction.
            remember: save a fact the user wants kept. input = the fact.
            reminder: notify the user later. input = what to remind, when = "in 10 minutes", "at 18:30", "tomorrow at 9am".
            schedule: run a request later or repeatedly. input = the request, when = "every day at 8:00", "every 2 hours", "in 30 minutes".
            system: Mac controls. input = "volume 40", "mute", "unmute", "dark", "light", "battery" or "lock".
            briefing: the morning briefing. input = "today".   calendar: read events. input = "today" or "tomorrow".
            calendarAdd: add an event. input = the title, when = "tomorrow at 3pm".   weekly: weekly summary. input = "7".
            screen: explain what is in the front window. input = the question.
            PLANNING RULES:
            - Break complex tasks into 3-8 clear steps.
            - For research tasks: search first, read results, then summarize.
            - For comparison tasks: check each source, then compare.
            - For creative/building tasks: plan the structure, then create each part.
            - If a task involves an app (Blender, SketchUp, Xcode, etc.), use computer skill to operate it.
            - Use coding for generating code, scripts, HTML files, 3D code (Three.js, SceneKit).
            - Keep the user's order. Copy names and numbers exactly. Never include passwords or codes.
            Example: "research the best laptops under 50k, check prices on Amazon and Flipkart, and summarize" →
            {"steps":[{"skill":"webAnswer","input":"best laptops under 50000 rupees 2026"},{"skill":"shop","input":"laptop","store":"amazon.in"},{"skill":"shop","input":"laptop","store":"flipkart.com"},{"skill":"chat","input":"Summarize the research and price findings for laptops under 50000"}]}
            """
        guard let raw = try? await ModelClient.localDecision(model: model, instructions: instructions, prompt: request, format: format),
              let plan = try? JSONDecoder().decode(ModelPlan.self, from: Data(raw.utf8)) else { return nil }
        return plan.steps.prefix(10).compactMap { step in
            let input = step.input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !input.isEmpty, input.utf8.count <= 2_000 else { return nil }
            var cleaned = PlanStep(skill: step.skill, input: input, store: step.store, when: step.when)
            if [.reminder, .schedule, .calendarAdd].contains(cleaned.skill), cleaned.when.flatMap({ Schedules.parse($0) }) == nil { cleaned.skill = .computer }
            if [.watch, .cleanup, .undoCleanup, .clipboard, .document, .saveSkill, .resume].contains(cleaned.skill) { cleaned.skill = .computer }
            if cleaned.skill == .shop {
                cleaned.store = cleaned.store.flatMap { ["amazon.in", "amazon.com", "amazon.co.uk", "flipkart.com", "compare"].contains($0) ? $0 : nil }
                    ?? storeName(request.lowercased()) ?? defaultAmazon
            }
            if cleaned.skill == .openURL, URL(string: cleaned.input)?.scheme?.hasPrefix("http") != true { cleaned.skill = .computer }
            return refine(cleaned)
        }
    }

    /// Tidies a step a model wrote: "openYoutube" becomes "open Youtube", and when the rules know a more exact
    /// skill for the input (a site, an app, YouTube, a price), that skill is used instead.
    static func refine(_ step: PlanStep) -> PlanStep {
        var step = step
        if !step.input.contains(" "), step.input.range(of: #"^[a-z]+[A-Z][A-Za-z0-9]*$"#, options: .regularExpression) != nil {
            step.input = step.input.replacingOccurrences(of: #"([a-z])([A-Z])"#, with: "$1 $2", options: .regularExpression)
        }
        guard [.computer, .chat, .openApp].contains(step.skill) else { return step }
        let phrased = step.skill == .openApp && !step.input.lowercased().hasPrefix("open") ? "open " + step.input : step.input
        if let better = classify(phrased), ![.computer, .chat].contains(better.skill) { return better }
        return step
    }

    // MARK: Splitting

    private static let verbs = "play|search|find|look up|open|launch|check|tell|show|get|set|start|write|compare|go to|navigate|create|send|price|research|google|summari[sz]e|explain|make|add|read|type|click"

    static func split(_ text: String) -> [String] {
        var working = text
        // Turn joining words into one separator, then split. "and" only separates when a new action follows.
        let separators = [
            #"(?i)\s*;\s*"#, #"(?i),?\s+and then\s+"#, #"(?i),?\s+after that,?\s+"#, #"(?i),?\s+then\s+"#,
            #"(?i)\.\s+(?:next|then|also),?\s+"#, #"(?i),?\s+and\s+(?=(?:\#(verbs))\b)"#, #"(?i)\.\s+(?=(?:\#(verbs))\b)"#,
        ]
        for pattern in separators {
            working = working.replacingOccurrences(of: pattern, with: "\u{1E}", options: .regularExpression)
        }
        let parts = working.split(separator: "\u{1E}").map {
            $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,")))
        }.filter { !$0.isEmpty }
        return Array((parts.isEmpty ? [text] : parts).prefix(8))
    }

    // MARK: Rules

    static func classify(_ raw: String) -> PlanStep? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in [#"(?i)^(?:then|and|also|next|after that),?\s+"#, #"(?i)^(?:hey |hi |ok )?rova,?\s*"#,
                     #"(?i)^(?:please|can you|could you|would you|kindly)\s+"#,
                     // Speech often adds a filler before the command: "a open chrome", "um, play believer".
                     #"(?i)^(?:a|uh|um|umm|ah|er|so|okay|ok|now),?\s+(?=(?:\#(verbs))\b)"#] {
            text = text.replacingOccurrences(of: lead, with: "", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"(?i)\s*(?:please|for me)\s*[.!?]*$"#, with: "", options: .regularExpression)
        let lower = text.lowercased()
        guard !text.isEmpty else { return nil }

        // Memory, reminders, schedules and Mac controls
        if let match = text.firstMatch(of: #/(?i)^remember\s+(?:that\s+)?(.{3,})$/#) {
            return PlanStep(skill: .remember, input: String(match.1))
        }
        let when = #"(in\s+\d+(?:\.\d+)?\s*(?:sec|second|min|minute|hour|hr|day|week)s?|at\s+\d{1,2}(?:[:.]\d{2})?\s*(?:am|pm)?|tomorrow(?:\s+(?:at\s+)?\d{1,2}(?:[:.]\d{2})?\s*(?:am|pm)?)?|(?:every\s*day|daily)\s+(?:at\s+)?\d{1,2}(?:[:.]\d{2})?\s*(?:am|pm)?|every\s+(?:\d+\s*)?(?:min|minute|hour|hr|day|week)s?|hourly)"#
        if let match = text.firstMatch(of: try! Regex("(?i)^remind me\\s+(?:to\\s+|about\\s+)?(.+?)\\s+" + when + "$")),
           let what = match.output[1].substring, let time = match.output[2].substring {
            return PlanStep(skill: .reminder, input: String(what), when: String(time))
        }
        if let match = text.firstMatch(of: try! Regex("(?i)^remind me\\s+" + when + "\\s+(?:to\\s+|about\\s+)?(.+)$")),
           let time = match.output[1].substring, let what = match.output[2].substring {
            return PlanStep(skill: .reminder, input: String(what), when: String(time))
        }
        if let match = text.firstMatch(of: try! Regex("(?i)^" + when + ",?\\s+(.{4,})$")),
           let time = match.output[1].substring, let what = match.output[2].substring, time.lowercased().hasPrefix("every") || time.lowercased().hasPrefix("daily") || time.lowercased() == "hourly" {
            return PlanStep(skill: .schedule, input: String(what), when: String(time))
        }
        if let match = text.firstMatch(of: try! Regex("(?i)^(.{4,}?)\\s+(every\\s+(?:\\d+\\s*)?(?:min|minute|hour|hr|day|week)s?|(?:every\\s*day|daily)\\s+(?:at\\s+)?\\d{1,2}(?:[:.]\\d{2})?\\s*(?:am|pm)?|hourly)$")),
           let what = match.output[1].substring, let time = match.output[2].substring {
            return PlanStep(skill: .schedule, input: String(what), when: String(time))
        }
        if let match = lower.firstMatch(of: #/^(?:set\s+(?:the\s+)?)?volume\s+(?:to\s+)?(\d{1,3})\s*%?$/#) {
            return PlanStep(skill: .system, input: "volume \(match.1)")
        }
        if lower.range(of: #"^(mute|unmute)(\s+(the\s+)?(mac|sound|volume|audio))?$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .system, input: lower.hasPrefix("un") ? "unmute" : "mute")
        }
        if lower.range(of: #"^(turn on|enable|switch to|use)\s+dark\s+mode$|^dark mode( on)?$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .system, input: "dark")
        }
        if lower.range(of: #"^(turn off dark mode|(turn on|enable|switch to|use)\s+light\s+mode|light mode( on)?)$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .system, input: "light")
        }
        if lower.range(of: #"^(what'?s|what is|show|check)?\s*(my\s+|the\s+)?battery(\s+(level|status|percentage))?\??$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .system, input: "battery")
        }
        if lower.range(of: #"^(what('?s| is)\s+the\s+(time|date|day)|what\s+time\s+is\s+it|what\s+day\s+is\s+(it|today)|(what('?s| is)\s+)?today'?s\s+date|current\s+(time|date))\b"#, options: .regularExpression) != nil,
           lower.range(of: #"\b(in|at)\s+[a-z]+\s*(\?|$)|\bnews\b"#, options: .regularExpression) == nil {
            return PlanStep(skill: .system, input: "now")
        }
        if lower.range(of: #"^lock\s+(the\s+|my\s+)?(screen|mac)$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .system, input: "lock")
        }

        // Everyday helpers
        if lower.range(of: #"^(give me (my|the|a) |show (me )?(my|the) |start (my|the) )?(morning|daily) (briefing|brief|summary)$|^brief me$|^what'?s my day( look like)?\??$|^(good morning|kaalai vanakkam)( rova)?$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .briefing, input: "today")
        }
        if lower.range(of: #"^(what'?s|what is|show|read|check|tell me)?\s*(on )?(my |the )?(calendar|schedule|events|meetings|agenda)( for| on)?( today| tomorrow)?\??$|^(do i have|any) (meetings|events)( today| tomorrow)?\??$"#, options: .regularExpression) != nil,
           lower.contains("calendar") || lower.contains("meeting") || lower.contains("event") || lower.contains("agenda") || lower.contains("schedule") {
            return PlanStep(skill: .calendar, input: lower.contains("tomorrow") ? "tomorrow" : "today")
        }
        if let m = text.firstMatch(of: #/(?i)^(?:add|create|put|schedule|book)\s+(?:an?\s+)?(?:event|meeting|appointment|call)?\s*(?:called|named|titled|for|:)?\s*[“"']?(.+?)[”"']?\s+((?:on\s+|next\s+)?(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b.*|tomorrow\b.*|at\s+\d.*|today at\s+\d.*|in\s+\d+\s*(?:minute|min|hour|hr|day)s?)$/#),
           lower.range(of: #"\b(event|meeting|appointment|calendar|call)\b"#, options: .regularExpression) != nil {
            let when = String(m.2).replacingOccurrences(of: #"(?i)\s+(?:to|in|on)\s+(?:my\s+)?calendar$"#, with: "", options: .regularExpression)
            return PlanStep(skill: .calendarAdd, input: String(m.1).replacingOccurrences(of: #"(?i)\s+(?:to|in|on)\s+(?:my\s+)?calendar$"#, with: "", options: .regularExpression), when: when)
        }
        if Watchers.parse(text) != nil {
            return PlanStep(skill: .watch, input: text)
        }
        if lower.range(of: #"^(give me |show (me )?)?(my |a |the )?(weekly|week'?s) (summary|report|recap)$|^what did (you|rova|we) do this week\??$|^weekly summary$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .weekly, input: "7")
        }
        if lower.range(of: #"^undo (the |my )?(last )?(clean[- ]?up|tidy|sort)"#, options: .regularExpression) != nil {
            return PlanStep(skill: .undoCleanup, input: "")
        }
        if let m = lower.firstMatch(of: #/^(?:clean[- ]?up|tidy( up)?|organi[sz]e|sort)\s+(?:my\s+|the\s+)?(downloads|desktop|documents)(?:\s+folder)?$/#) {
            let name = String(m.2)
            return PlanStep(skill: .cleanup, input: FileManager.default.homeDirectoryForCurrentUser.appending(path: name.prefix(1).uppercased() + name.dropFirst()).path)
        }
        if let m = lower.firstMatch(of: #/^(translate|summari[sz]e|fix|explain|reply to|rewrite|improve|proofread|shorten)\s+(?:this|that|it|the clipboard|my clipboard|what i(?:'ve)? copied|the copied (?:text|code))(?:\s+(?:code|text|email))?(?:\s+(?:to|into|in)\s+(\w+))?$/#) {
            return PlanStep(skill: .clipboard, input: String(m.1) + (m.2.map { " to " + $0 } ?? ""))
        }
        if lower.range(of: #"^(what'?s|what is) (on )?(my|the|this) (screen|window)\??$|^(explain|read|help me with) (this|the|my) (screen|window|error)( on (my|the) screen)?$|^what does this error mean\??$|^(look at|check) my screen$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .screen, input: text)
        }
        if let m = text.firstMatch(of: #/(?i)^(?:ask|read|summari[sz]e|search|in|from|using)\s+(?:the\s+)?(?:file|pdf|document|doc|folder)?\s*((?:~|\/)[^\s]+(?:\.[A-Za-z0-9]+)?)\s*[,:]?\s*(.*)$/#) {
            let question = String(m.2).trimmingCharacters(in: .whitespaces)
            return PlanStep(skill: .document, input: question.isEmpty ? "Summarise the key points." : question, store: String(m.1))
        }
        if let m = lower.firstMatch(of: #/^(?:save|keep|remember)\s+(?:that|this|the last (?:request|task))\s+as\s+a\s+skill(?:\s+(?:called|named)\s+(.+))?$/#) {
            return PlanStep(skill: .saveSkill, input: m.1.map(String.init) ?? "")
        }
        if lower.range(of: #"^(resume|continue|finish)( the| my)?( last| unfinished)?( task| request)?$"#, options: .regularExpression) != nil {
            return PlanStep(skill: .resume, input: "")
        }
        if ProjectMode.folder != nil,
           lower.range(of: #"^(run|fix|explain|check)\s+(the\s+)?(tests?|build|failing tests?|errors?|lint)\b|\b(in|of) (my|the|this) (project|repo|repository|codebase)\b"#, options: .regularExpression) != nil {
            return PlanStep(skill: .computer, input: text + "\nWork in the current project folder. Use project_info first, then read_file, shell and edit_file as needed.")
        }

        // YouTube, including Tamil-English such as "youtube la believer song podu"
        if let match = text.firstMatch(of: #/(?i)^(?:you\s*tube\s+(?:la|le|il|lla)\s+)?(.+?)\s+(?:song\s+|video\s+|paatu\s+|paattu\s+)?(?:podu|poadu|play pannu|paadu|kelu)$/#) {
            return PlanStep(skill: .youtube, input: String(match.1))
        }
        if let match = text.firstMatch(of: #/(?i)^play\s+(?:the\s+)?(?:song\s+|video\s+)?(.+?)(?:\s+(?:song|video))?(?:\s+(?:on|in|from|using)\s+(?:you\s*tube|yt))?$/#) {
            return PlanStep(skill: .youtube, input: String(match.1))
        }
        if let match = text.firstMatch(of: #/(?i)^(?:search|find|look up|open)\s+(?:for\s+)?(.+?)\s+(?:on|in)\s+you\s*tube$/#) {
            return PlanStep(skill: .youtube, input: String(match.1))
        }

        // Shopping prices
        let store = storeName(lower)
        let mentionsPrice = lower.range(of: #"\b(price|prices|rate|rates|cost|costs|how much|cheapest|deal|deals|vilai|evlo|evvalavu)\b"#, options: .regularExpression) != nil
        if mentionsPrice && (store != nil || lower.range(of: #"\b(online|buy|shop|store)\b"#, options: .regularExpression) != nil) {
            let product = productName(text)
            if !product.isEmpty { return PlanStep(skill: .shop, input: product, store: store) }
        }

        // Coding
        if lower.range(of: #"\b(write|create|generate|fix|debug|refactor|explain|review|convert|optimi[sz]e)\b"#, options: .regularExpression) != nil,
           lower.range(of: #"\b(code|function|script|program|class|method|regex|sql|query|bug|algorithm|python|swift|swiftui|javascript|typescript|java|kotlin|rust|golang|c\+\+|c#|html|css|react|api|json|bash|shell)\b"#, options: .regularExpression) != nil {
            return PlanStep(skill: .coding, input: text)
        }

        // Web addresses and apps
        if let url = text.firstMatch(of: #/(?i)\bhttps?:\/\/[^\s]+/#), lower.range(of: #"^(open|go to|visit|launch|show)\b"#, options: .regularExpression) != nil {
            return PlanStep(skill: .openURL, input: String(url.0))
        }
        if let match = text.firstMatch(of: #/(?i)^(?:open|launch|start|go to|visit)\s+(?:the\s+)?(.+?)(?:\s+(?:app|application|website|site))?$/#) {
            // "open youtube in the chrome": the site opens in Chrome anyway.
            let target = String(match.1).replacingOccurrences(of: #"(?i)\s+(?:in|on|using|with)\s+(?:the\s+|a\s+|my\s+)?(?:google\s+)?(?:chrome|safari|browser|web browser)$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if let site = knownSite(target) { return PlanStep(skill: .openURL, input: site) }
            if target.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+(/\S*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return PlanStep(skill: .openURL, input: "https://" + target)
            }
            if target.split(separator: " ").count <= 3, !target.contains(where: { "?,".contains($0) }) {
                return PlanStep(skill: .openApp, input: target)
            }
        }

        // Timer
        if let match = lower.firstMatch(of: #/(?:set|start)\s+(?:a\s+)?timer\s+for\s+([0-9]{1,4})\s*(second|sec|minute|min|hour|hr)s?/#) {
            return PlanStep(skill: .timer, input: "\(match.1) \(match.2)")
        }

        // Web: open results, or research an answer
        if let match = text.firstMatch(of: #/(?i)^(?:search|google)\s+(?:for\s+)?(.+?)(?:\s+(?:on|in|using)\s+(?:google|chrome))?$/#),
           lower.range(of: #"\b(latest|news)\b"#, options: .regularExpression) == nil {
            return PlanStep(skill: .google, input: String(match.1))
        }
        if lower.range(of: #"^(look up|research|find out|find information|check online)\b|\b(latest|news|today'?s?|this week|right now|current(ly)?|online|on the (web|internet))\b"#, options: .regularExpression) != nil {
            let query = text.replacingOccurrences(of: #"(?i)^(look up|research|find out(?: about)?|find information (?:about|on)|check online(?: for)?)\s+"#, with: "", options: .regularExpression)
            return PlanStep(skill: .webAnswer, input: query)
        }

        // Files and folders: only the agent can really look, so a chat answer would be made up.
        if text.range(of: #"(?:^|\s)(?:~/|/Users/|/Applications|/Volumes/)"#, options: .regularExpression) != nil
            || lower.range(of: #"^(list|show|find|count|which|what)\b.*\b(files?|folders?|directory|directories|downloads folder|desktop)\b"#, options: .regularExpression) != nil {
            return PlanStep(skill: .computer, input: text)
        }

        // Things done on the Mac itself
        if lower.range(of: #"^(click|type|fill|press|scroll|select|send|reply|forward|create|add|delete|move|close|minimi[sz]e|copy|paste|download|upload|sign in|log in|turn (on|off)|enable|disable|drag|rename|save|print|compose|draft|schedule|book)\b"#, options: .regularExpression) != nil
            || lower.range(of: #"\b(in|on|using) (notes|calendar|reminders|finder|mail|safari|chrome|whatsapp|messages|calculator|settings|system settings|music|photos|preview|pages|numbers|keynote|xcode|terminal|vs ?code)\b"#, options: .regularExpression) != nil {
            return PlanStep(skill: .computer, input: text)
        }

        // Questions and writing that need no action
        if text.hasSuffix("?") || lower.range(of: #"^(what|who|why|how|when|where|which|is|are|can|does|do|should|tell me|explain|summari[sz]e|translate|define|describe|compare|give me|suggest|write (a|an|me)|help me)\b"#, options: .regularExpression) != nil {
            return PlanStep(skill: .chat, input: text)
        }
        return nil
    }

    private static func fallback(_ text: String) -> PlanStep {
        text.range(of: #"(?i)\b(click|open|go to|type|fill|send|scroll|create|add|move|in chrome|on the screen)\b"#, options: .regularExpression) != nil
            ? PlanStep(skill: .computer, input: text) : PlanStep(skill: .chat, input: text)
    }

    static func storeName(_ lower: String) -> String? {
        if lower.range(of: #"\b(compare|everywhere|all stores|both)\b"#, options: .regularExpression) != nil { return "compare" }
        if lower.contains("flipkart") { return "flipkart.com" }
        if lower.range(of: #"amazon\.com\b|amazon us\b"#, options: .regularExpression) != nil { return "amazon.com" }
        if lower.range(of: #"amazon\.co\.uk|amazon uk"#, options: .regularExpression) != nil { return "amazon.co.uk" }
        if lower.contains("amazon") { return defaultAmazon }
        return nil
    }

    static var defaultAmazon: String {
        switch Locale.current.region?.identifier {
        case "IN": return "amazon.in"
        case "GB": return "amazon.co.uk"
        default: return "amazon.com"
        }
    }

    static func productName(_ text: String) -> String {
        var product = " " + text + " "
        let filler = #"(?i)\b(tell me|show me|show|find|get|check|what('?s| is| are)|how much (is|are|does|do)|does|do|cost|costs|the|current|today'?s?|latest|price|prices|rate|rates|of|for|on|in|at|from|amazon(\.in|\.com|\.co\.uk)?|flipkart|online|store|stores|compare|everywhere|all|both|cheapest|deal|deals|buy|shop|me|please|search|look up|and|la|le|il|lla|sollu|sol|paaru|paru|enna|evlo|evvalavu|vilai|kaatu|venum|thedu|podu|pannu)\b"#
        product = product.replacingOccurrences(of: filler, with: " ", options: .regularExpression)
        product = product.replacingOccurrences(of: #"[?!.,]"#, with: " ", options: .regularExpression)
        return product.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func knownSite(_ name: String) -> String? {
        let sites = ["youtube": "https://www.youtube.com", "gmail": "https://mail.google.com", "amazon": "https://www.\(defaultAmazon)",
                     "flipkart": "https://www.flipkart.com", "google": "https://www.google.com", "github": "https://github.com",
                     "chatgpt": "https://chatgpt.com", "whatsapp web": "https://web.whatsapp.com", "netflix": "https://www.netflix.com",
                     "linkedin": "https://www.linkedin.com", "instagram": "https://www.instagram.com", "twitter": "https://x.com", "x": "https://x.com",
                     "reddit": "https://www.reddit.com", "stackoverflow": "https://stackoverflow.com", "stack overflow": "https://stackoverflow.com",
                     "spotify": "https://open.spotify.com", "wikipedia": "https://en.wikipedia.org", "notion": "https://www.notion.so",
                     "figma": "https://www.figma.com", "canva": "https://www.canva.com", "drive": "https://drive.google.com",
                     "docs": "https://docs.google.com", "sheets": "https://sheets.google.com", "slides": "https://slides.google.com",
                     "maps": "https://maps.google.com", "calendar": "https://calendar.google.com",
                     "claude": "https://claude.ai", "perplexity": "https://www.perplexity.ai"]
        return sites[name.lowercased()]
    }

    // MARK: Model planning

    private struct ModelPlan: Decodable { let steps: [PlanStep] }

    static func modelPlan(_ request: String, model: String) async -> [PlanStep]? {
        let format: [String: Any] = [
            "type": "object",
            "properties": [
                "steps": [
                    "type": "array", "maxItems": 6,
                    "items": [
                        "type": "object",
                        "properties": [
                            "skill": ["type": "string", "enum": PlanStep.Skill.allCases.map(\.rawValue)],
                            "input": ["type": "string"],
                            "store": ["type": "string"],
                            "when": ["type": "string"],
                        ],
                        "required": ["skill", "input"],
                    ],
                ],
            ],
            "required": ["steps"],
        ]
        let instructions = """
            You turn a user's request into ordered steps for Rova, a Mac assistant. Return JSON only.
            Skills:
            youtube: play a song or video on YouTube. input = the song or video name.
            shop: find product prices on a store. input = product name only. store = amazon.in, amazon.com, flipkart.com, or compare.
            webAnswer: only for facts that need the internet: news, prices of services, schedules, recent events, details you cannot know. input = a short search query.
            google: open Google search results in Chrome. input = the query.
            openApp: open a Mac app. input = app name.   openURL: open a web address. input = the full https URL.
            timer: input like "5 minute".
            coding: write, fix or explain code. input = the full coding request.
            chat: answer from knowledge or write something (poems, emails, explanations, maths, advice) with no action. input = the request.
            computer: anything that needs clicking, typing or reading apps or websites, files or terminal commands. input = a clear, complete instruction.
            remember: save a fact the user wants kept. input = the fact.
            reminder: notify the user later. input = what to remind, when = "in 10 minutes", "at 18:30", "tomorrow at 9am".
            schedule: run a request later or repeatedly. input = the request, when = "every day at 8:00", "every 2 hours", "in 30 minutes".
            system: Mac controls. input = "volume 40", "mute", "unmute", "dark", "light", "battery" or "lock".
            briefing: the morning briefing. input = "today".   calendar: read events. input = "today" or "tomorrow".
            calendarAdd: add an event. input = the title, when = "tomorrow at 3pm".   weekly: weekly summary. input = "7".
            screen: explain what is in the front window. input = the question.
            Keep the user's order. One step per separate task. Copy names and numbers exactly. Never include passwords or codes.
            Example: "play believer and tell me the price of airpods pro on amazon" →
            {"steps":[{"skill":"youtube","input":"believer"},{"skill":"shop","input":"airpods pro","store":"\(defaultAmazon)"}]}
            Example: "write a haiku about rain, then open notes" →
            {"steps":[{"skill":"chat","input":"write a haiku about rain"},{"skill":"openApp","input":"Notes"}]}
            """
        guard let raw = try? await ModelClient.localDecision(model: model, instructions: instructions, prompt: request, format: format),
              let plan = try? JSONDecoder().decode(ModelPlan.self, from: Data(raw.utf8)) else { return nil }
        return plan.steps.prefix(6).compactMap { step in
            let input = step.input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !input.isEmpty, input.utf8.count <= 2_000 else { return nil }
            var cleaned = PlanStep(skill: step.skill, input: input, store: step.store, when: step.when)
            if [.reminder, .schedule, .calendarAdd].contains(cleaned.skill), cleaned.when.flatMap({ Schedules.parse($0) }) == nil { cleaned.skill = .computer }
            if [.watch, .cleanup, .undoCleanup, .clipboard, .document, .saveSkill, .resume].contains(cleaned.skill) { cleaned.skill = .computer }
            if cleaned.skill == .shop {
                cleaned.store = cleaned.store.flatMap { ["amazon.in", "amazon.com", "amazon.co.uk", "flipkart.com", "compare"].contains($0) ? $0 : nil }
                    ?? storeName(request.lowercased()) ?? defaultAmazon
            }
            if cleaned.skill == .openURL, URL(string: cleaned.input)?.scheme?.hasPrefix("http") != true { cleaned.skill = .computer }
            return refine(cleaned)
        }
    }
}

/// Rova never types passwords, passcodes or payment details, even when the user includes them in a request.
enum Credentials {
    private static let secretAfterLabel = #"(?i)\b(password|passwd|pwd|passcode|pass code|pin|otp|one[- ]time code|verification code|2fa code|cvv|cvc|security code|api key|secret key|token)\b(\s*(?:is|=|:|-)\s*|\s+)(["']?)([^\s"',]{3,})\3"#
    private static let cardNumber = #"\b(?:\d[ -]?){13,19}\b"#

    static func containsSecret(_ text: String) -> Bool {
        text.range(of: secretAfterLabel, options: .regularExpression) != nil
            || text.range(of: cardNumber, options: .regularExpression) != nil
    }

    /// Hides secrets so they never reach a model, a log, or saved chat history.
    static func redact(_ text: String) -> String {
        text.replacingOccurrences(of: secretAfterLabel, with: "$1$2••••", options: .regularExpression)
            .replacingOccurrences(of: cardNumber, with: "•••• card number ••••", options: .regularExpression)
    }

    static let refusal = """
        I won’t type passwords, passcodes, one-time codes or card details directly. \
        I removed them from this chat. When a password or code is needed, I’ll show a popup \
        so you can type it yourself — I’ll fill it without ever seeing or saving it.
        """
}
