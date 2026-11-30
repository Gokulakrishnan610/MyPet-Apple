import Foundation

enum CodingCLI: String, CaseIterable, Identifiable {
    case codex = "Codex"
    case claude = "Claude Code"

    var id: Self { self }

    var executable: String? {
        let paths: [String]
        switch self {
        case .codex:
            paths = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex",
                     "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"]
        case .claude:
            paths = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                     FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude").path]
        }
        return paths.first(where: FileManager.default.isExecutableFile)
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    func command(executable: String, directory: String, prompt: String) -> String {
        let permissions = self == .codex ? "--sandbox workspace-write --ask-for-approval on-request"
            : "--permission-mode default"
        return "cd -- \(Self.quote(directory)) || exit 1\nexec \(Self.quote(executable)) \(permissions) -- \(Self.quote(prompt))"
    }
}

enum DailyApp: String, CaseIterable {
    case calendar = "Calendar"
    case reminders = "Reminders"
    case notes = "Notes"
    case calculator = "Calculator"
    case mail = "Mail"
    case safari = "Safari"

    var bundleIdentifier: String {
        switch self {
        case .calendar: return "com.apple.iCal"
        case .reminders: return "com.apple.reminders"
        case .notes: return "com.apple.Notes"
        case .calculator: return "com.apple.calculator"
        case .mail: return "com.apple.mail"
        case .safari: return "com.apple.Safari"
        }
    }

    init?(spokenName: String) {
        guard let app = Self.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(spokenName) == .orderedSame })
        else { return nil }
        self = app
    }
}

struct MailDraft: Identifiable {
    let id = UUID()
    var recipient = ""
    var subject = ""
    var body = ""

    var url: URL? {
        let address = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.isEmpty || address.range(
            of: #"^[A-Za-z0-9_%+.-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#,
            options: .regularExpression
        ) != nil,
              !subject.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              subject.utf8.count <= 500, body.utf8.count <= 8_000 else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: lines.replacingOccurrences(of: "\n", with: "\r\n"))
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}

enum QuickAction {
    enum Website: String {
        case gmail = "Gmail"
        case hostinger = "Hostinger"
        case analytics = "Google Analytics"

        var url: URL {
            switch self {
            case .gmail: return URL(string: "https://mail.google.com/")!
            case .hostinger: return URL(string: "https://hpanel.hostinger.com/")!
            case .analytics: return URL(string: "https://analytics.google.com/analytics/web/")!
            }
        }
    }

    case openChrome
    case openWebsite(Website)
    case readChromePage
    case openApp(DailyApp)
    case mail(MailDraft)
    case timer(Int)
    case cancelTimer
    case cursor(DailyApp, String, press: Bool)
    case help
    case google(String)
    case youtube(String)
    case recentGmail(Int)
    case browser(String)
    case coding(CodingCLI, String)

    static func parse(_ input: String) -> Self? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for greeting in ["hi nova,", "hey nova,", "nova,", "hey no,"] where text.lowercased().hasPrefix(greeting) {
            text = String(text.dropFirst(greeting.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        let lower = text.lowercased()
        let command = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if ["open chrome", "open the chrome", "open google chrome", "open the google chrome"].contains(command) {
            return .openChrome
        }
        switch command {
        case "open gmail": return .openWebsite(.gmail)
        case "open hostinger", "open hostinger dashboard": return .openWebsite(.hostinger)
        case "open google analytics": return .openWebsite(.analytics)
        case "read this page", "read current chrome tab", "read the current chrome tab": return .readChromePage
        default: break
        }
        if ["what can you do", "show commands", "nova help"].contains(command) ||
            command.wholeMatch(of: #/what are (?:your|the) (?:abilities|capabilities)(?: you have)?/#) != nil {
            return .help
        }
        if command.wholeMatch(of: #/.*\b(?:show|list|read)\b.*\b(?:recent|latest|last|newest)\b.*\b(?:gmail|emails?|mails?|inbox)\b.*/#) != nil ||
            command.wholeMatch(of: #/(?:show|list|read) (?:my |the )?(?:gmail )?inbox/#) != nil {
            let count = command.firstMatch(of: #/\b([0-9]+) (?:most )?(?:recent|latest|last|newest)\b|\b(?:recent|latest|last|newest) ([0-9]+)\b/#)
                .flatMap { ($0.1 ?? $0.2).flatMap { Int($0) } } ?? 10
            return .recentGmail(min(10, max(1, count)))
        }
        if command == "cancel timer" || command == "stop timer" { return .cancelTimer }
        if command.hasPrefix("open "), let app = DailyApp(spokenName: String(command.dropFirst(5))) {
            return .openApp(app)
        }
        if let timer = command.wholeMatch(of: #/(?:set|start) (?:a )?timer for ([0-9]{1,4}) (second|minute|hour)s?/#),
           let amount = Int(timer.1) {
            let scale = ["second": 1, "minute": 60, "hour": 3_600]
            return .timer(amount * (scale[String(timer.2)] ?? 1))
        }
        if ["compose email", "compose mail", "draft email", "send email", "send mail"].contains(command) {
            return .mail(MailDraft())
        }
        if let email = text.wholeMatch(of: #/(?i)(?:compose|draft|send) (?:an )?(?:email|mail) to ([^\s]+)(?: subject ([\s\S]+?)(?: body ([\s\S]+))?)?/#) {
            var draft = MailDraft()
            draft.recipient = String(email.1).trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
            draft.subject = email.2.map(String.init) ?? ""
            draft.body = email.3.map(String.init) ?? ""
            return .mail(draft)
        }
        let cursorText = text.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        if let song = cursorText.wholeMatch(of: #/(?i)play\s+(.+?)\s+(?:from|on|in)\s+you\s*tube(?:\s+please)?/#) {
            return .youtube(String(song.1))
        }
        if let cursor = cursorText.wholeMatch(of: #/(?i)(move (?:the )?(?:cursor|pointer) to|click) (?:the )?button (.+) in ([^\s]+)/#) {
            let name = String(cursor.3)
            if let app = DailyApp(spokenName: name) {
                let label = cursor.2.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
                return .cursor(app, label, press: cursor.1.lowercased() == "click")
            }
        }
        if let opener = text.range(
            of: #"^open\s+(?:the\s+)?(?:google\s+)?chrome[\s,.]+(?:and\s+)?(?=search\b|google\b)"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            text.removeSubrange(opener)
        }
        let search = text.lowercased()
        let prefixes: [(String, (String) -> Self)] = [
            ("search in google for ", Self.google), ("search on google for ", Self.google),
            ("search google for ", Self.google), ("search in google ", Self.google),
            ("search on google ", Self.google), ("search google ", Self.google),
            ("search for ", Self.google), ("search ", Self.google), ("google ", Self.google),
            ("check functionality in ", Self.browser), ("check website ", Self.browser), ("check browser ", Self.browser), ("test website ", Self.browser),
            ("use codex to ", { .coding(.codex, $0) }), ("codex: ", { .coding(.codex, $0) }),
            ("use claude code to ", { .coding(.claude, $0) }), ("use claude to ", { .coding(.claude, $0) }),
            ("claude: ", { .coding(.claude, $0) })
        ]
        for (prefix, make) in prefixes where search.hasPrefix(prefix) {
            let argument = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            if !argument.isEmpty { return make(argument) }
        }
        return nil
    }

    static func youtubeURL(_ request: String) -> URL? {
        let query = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.utf8.count <= 2_000 else { return nil }
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let title = words.filter { $0 != "song" && $0 != "the" }.joined(separator: " ")
        if ["fa fa funk sir", "fa fa fa funk sir", "fah fah funk sir"].contains(title) {
            return URL(string: "https://www.youtube.com/watch?v=slL2-2sNW_E")
        }
        if let direct = URL(string: query), youtubeVideoID(direct) != nil { return direct }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/results"
        components.queryItems = [URLQueryItem(name: "search_query", value: query)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    static func youtubeVideoID(_ url: URL) -> String? {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              ["www.youtube.com", "youtube.com", "m.youtube.com"].contains(url.host?.lowercased() ?? ""),
              url.path == "/watch" else { return nil }
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        guard let id, id.wholeMatch(of: #/[A-Za-z0-9_-]{11}/#) != nil else { return nil }
        return id
    }

    static func googleURL(_ query: String) -> URL? {
        var search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if search.hasSuffix(".") && !search.hasSuffix("..") { search.removeLast() }
        search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty, search.utf8.count <= 2_000 else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "q", value: search)]
        // Google interprets a bare plus sign in a query string as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}
