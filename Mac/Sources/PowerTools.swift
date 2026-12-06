import AppKit
import Foundation

/// NOVA's own folder for things the agent keeps between requests: memory, skills and scheduled jobs.
enum NovaHome {
    static var folder: URL { URL.applicationSupportDirectory.appending(path: "NOVA", directoryHint: .isDirectory) }

    static func ensure(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Runs UI on the main thread whether the caller is a background tool worker or the command-line tool.
    static func onMain<T>(_ work: () -> T) -> T {
        Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }
}

// MARK: Long-term memory

/// Facts the user asked NOVA to keep (MEMORY.md) and a daily log of finished requests (memory/YYYY-MM-DD.md). Local only.
enum LongMemory {
    static var folder: URL { NovaHome.folder.appending(path: "memory", directoryHint: .isDirectory) }
    static var file: URL { NovaHome.folder.appending(path: "MEMORY.md") }

    private static func day(_ date: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return folder.appending(path: formatter.string(from: date) + ".md")
    }

    private static func append(_ line: String, to url: URL) throws {
        NovaHome.ensure(url.deletingLastPathComponent())
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    static func remember(_ fact: String) throws {
        let clean = Credentials.redact(fact).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw ToolInput.Failure("Nothing to remember.") }
        guard !Credentials.containsSecret(fact) else { throw ToolInput.Failure("NOVA does not store passwords, codes or card numbers.") }
        try append("- " + String(clean.prefix(400)), to: file)
    }

    static func forget(_ text: String) -> Int {
        guard let content = try? String(contentsOf: file, encoding: .utf8) else { return 0 }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let kept = lines.filter { !$0.localizedCaseInsensitiveContains(text) }
        try? kept.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        return lines.count - kept.count
    }

    static func log(_ request: String, result: String) {
        let time = Date().formatted(date: .omitted, time: .shortened)
        let line = "- \(time) \(String(Credentials.redact(request).prefix(160))) → \(String(Credentials.redact(result).prefix(160)))"
        try? append(line.replacingOccurrences(of: "\n", with: " "), to: day(.now))
    }

    static var lessonsFile: URL { folder.appending(path: "lessons.md") }

    /// Short tips the reviewer learned from finished requests. Only the newest few reach the agent.
    static func lesson(_ text: String) {
        let clean = Credentials.redact(text).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard clean.count > 8, !Credentials.containsSecret(text) else { return }
        let existing = (try? String(contentsOf: lessonsFile, encoding: .utf8)) ?? ""
        guard !existing.localizedCaseInsensitiveContains(clean) else { return }
        try? append("- " + String(clean.prefix(200)), to: lessonsFile)
    }

    static var facts: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    /// What the agent sees at the start of a request: saved facts plus today's and yesterday's log, newest last.
    static func digest(limit: Int = 1_400) -> String {
        let saved = facts.trimmingCharacters(in: .whitespacesAndNewlines)
        let recent = [day(.now.addingTimeInterval(-86_400)), day(.now)]
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !saved.isEmpty { parts.append("Saved facts about the user:\n" + String(saved.suffix(limit * 2 / 3))) }
        if !recent.isEmpty { parts.append("Recent requests:\n" + String(recent.suffix(limit / 3))) }
        if let lessons = try? String(contentsOf: lessonsFile, encoding: .utf8), !lessons.isEmpty {
            parts.append("Lessons from earlier tasks:\n" + String(lessons.suffix(400)))
        }
        return parts.joined(separator: "\n")
    }

    static func search(_ query: String) -> [String] {
        let files = [file] + ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.path > $1.path }
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var hits: [String] = []
        for url in files {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where words.isEmpty || words.allSatisfy({ line.lowercased().contains($0) }) {
                hits.append(url.deletingPathExtension().lastPathComponent + ": " + line)
                if hits.count >= 30 { return hits }
            }
        }
        return hits
    }
}

// MARK: Skills

/// User-written skills: a folder per skill with a SKILL.md whose front matter has `name` and `description`.
enum UserSkills {
    struct Skill { let name, description, body: String }

    static var folder: URL { NovaHome.folder.appending(path: "skills", directoryHint: .isDirectory) }

    static func all() -> [Skill] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return entries.compactMap { dir in
            guard let text = try? String(contentsOf: dir.appending(path: "SKILL.md"), encoding: .utf8) else { return nil }
            return parse(text, fallbackName: dir.lastPathComponent)
        }.sorted { $0.name < $1.name }
    }

    static func parse(_ text: String, fallbackName: String) -> Skill {
        var name = fallbackName, description = "", body = text
        if text.hasPrefix("---"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
            let header = text[text.index(text.startIndex, offsetBy: 3)..<end.lowerBound]
            for line in header.split(separator: "\n") {
                let pair = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard pair.count == 2 else { continue }
                let value = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if pair[0] == "name" { name = value }
                if pair[0] == "description" { description = value }
            }
            body = String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Skill(name: name, description: description, body: body)
    }

    static func find(_ name: String) -> Skill? {
        all().first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            ?? all().first { $0.name.localizedCaseInsensitiveContains(name) }
    }

    static var catalog: String {
        let skills = all()
        guard !skills.isEmpty else { return "" }
        return "User skills (load one with skill \"name\" before following it):\n"
            + skills.prefix(20).map { "  \($0.name): \($0.description)" }.joined(separator: "\n")
    }

    /// Skills whose name or description share words with the request, so the planner can hand their steps to the agent.
    static func matching(_ request: String) -> [Skill] {
        let words = Set(request.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 3 })
        return all().filter { skill in
            let own = Set((skill.name + " " + skill.description).lowercased().split { !$0.isLetter && !$0.isNumber }
                .map(String.init).filter { $0.count > 3 })
            return own.intersection(words).count >= 2 || request.localizedCaseInsensitiveContains(skill.name)
        }
    }
}

// MARK: Scheduled jobs

/// Reminders and requests that run later or repeatedly. The app checks for due jobs every few seconds.
enum Schedules {
    struct Job: Codable, Identifiable, Equatable {
        enum Kind: String, Codable { case remind, task, watch }
        var id = String(UUID().uuidString.prefix(8)).lowercased()
        var kind: Kind
        var text: String
        var next: Date
        var every: TimeInterval?
        var label: String
        var watch: Watchers.Target?
    }

    static var file: URL { NovaHome.folder.appending(path: "schedules.json") }
    private static let lock = NSLock()

    static func load() -> [Job] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Job].self, from: data)) ?? []
    }

    private static func save(_ jobs: [Job]) {
        NovaHome.ensure(NovaHome.folder)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        try? encoder.encode(jobs).write(to: file, options: .atomic)
    }

    @discardableResult
    static func add(kind: Job.Kind, text: String, when: String, watch: Watchers.Target? = nil) throws -> Job {
        guard let (next, every, label) = parse(when) else {
            throw ToolInput.Failure("Say when, e.g. “in 10 minutes”, “at 18:30”, “tomorrow at 9am”, “every 2 hours” or “every day at 8:00”.")
        }
        guard !Credentials.containsSecret(text) else { throw ToolInput.Failure("Scheduled jobs cannot contain passwords or codes.") }
        let job = Job(kind: kind, text: String(text.prefix(1_000)), next: next, every: every, label: label, watch: watch)
        lock.lock(); defer { lock.unlock() }
        var jobs = load()
        guard jobs.count < 50 else { throw ToolInput.Failure("There are already 50 scheduled jobs. Remove some first.") }
        jobs.append(job)
        save(jobs)
        return job
    }

    @discardableResult
    static func remove(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        var jobs = load()
        let before = jobs.count
        jobs.removeAll { $0.id == id || (id.count > 3 && $0.text.localizedCaseInsensitiveContains(id)) }
        save(jobs)
        return jobs.count != before
    }

    static func update(_ job: Job) {
        lock.lock(); defer { lock.unlock() }
        var jobs = load()
        guard let index = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        jobs[index].watch = job.watch
        save(jobs)
    }

    /// Returns jobs that are due and moves repeating ones to their next time.
    static func takeDue(now: Date = .now) -> [Job] {
        lock.lock(); defer { lock.unlock() }
        var jobs = load()
        let due = jobs.filter { $0.next <= now }
        guard !due.isEmpty else { return [] }
        jobs = jobs.compactMap { job in
            guard job.next <= now else { return job }
            guard let every = job.every, every >= 60 else { return nil }
            var next = job
            while next.next <= now { next.next = next.next.addingTimeInterval(every) }
            return next
        }
        save(jobs)
        return due
    }

    /// Understands "in 10 minutes", "at 6:30 pm", "tomorrow at 9am", "every 2 hours", "every day at 8:00", "daily 7am", "hourly".
    static func parse(_ raw: String, now: Date = .now) -> (Date, TimeInterval?, String)? {
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let calendar = Calendar.current
        func seconds(_ amount: Double, _ unit: Substring) -> Double {
            unit.hasPrefix("s") ? amount : unit.hasPrefix("h") ? amount * 3_600 : unit.hasPrefix("d") ? amount * 86_400
                : unit.hasPrefix("w") ? amount * 604_800 : amount * 60
        }
        func clock(_ value: String) -> DateComponents? {
            guard let m = value.firstMatch(of: #/(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)?/#), var hour = Int(m.1) else { return nil }
            let minute = m.2.flatMap { Int($0) } ?? 0
            if m.3 == "pm", hour < 12 { hour += 12 }
            if m.3 == "am", hour == 12 { hour = 0 }
            guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
            return DateComponents(hour: hour, minute: minute)
        }
        func upcoming(_ time: DateComponents, tomorrow: Bool = false) -> Date? {
            var start = now
            if tomorrow { start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))! }
            let base = calendar.startOfDay(for: start)
            guard var date = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: base) else { return nil }
            if date <= now { date = calendar.date(byAdding: .day, value: 1, to: date)! }
            return date
        }
        if let m = text.firstMatch(of: #/^in\s+(\d+(?:\.\d+)?)\s*(sec|second|min|minute|hour|hr|day|week)s?$/#), let n = Double(m.1) {
            let s = seconds(n, m.2)
            guard s >= 1, s <= 60 * 86_400 else { return nil }
            return (now.addingTimeInterval(s), nil, raw)
        }
        if text == "hourly" { return (now.addingTimeInterval(3_600), 3_600, "every hour") }
        if let m = text.firstMatch(of: #/^every\s+(\d+)?\s*(min|minute|hour|hr|day|week)s?$/#) {
            let s = seconds(Double(m.1.flatMap { Int($0) } ?? 1), m.2)
            guard s >= 60 else { return nil }
            return (now.addingTimeInterval(s), s, raw)
        }
        if let m = text.firstMatch(of: #/^(?:every\s*day|daily|every\s+morning|every\s+evening)\s*(?:at\s+)?(.+)$/#),
           let time = clock(String(m.1)), let first = upcoming(time) {
            return (first, 86_400, raw)
        }
        if let m = text.firstMatch(of: #/^tomorrow\s*(?:at\s+)?(.*)$/#) {
            let time = clock(String(m.1)) ?? DateComponents(hour: 9, minute: 0)
            guard let date = upcoming(time, tomorrow: true) else { return nil }
            return (date, nil, raw)
        }
        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        if let m = text.firstMatch(of: #/^(?:on\s+|next\s+)?(sunday|monday|tuesday|wednesday|thursday|friday|saturday)\s*(?:at\s+)?(.*)$/#),
           let target = weekdays.firstIndex(of: String(m.1)) {
            let time = clock(String(m.2)) ?? DateComponents(hour: 9, minute: 0)
            let today = calendar.component(.weekday, from: now) - 1
            var ahead = (target - today + 7) % 7
            let base = calendar.startOfDay(for: now)
            if ahead == 0, let sameDay = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: base), sameDay <= now { ahead = 7 }
            guard let day = calendar.date(byAdding: .day, value: ahead, to: base),
                  let date = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day) else { return nil }
            return (date, nil, raw)
        }
        if let m = text.firstMatch(of: #/^(?:at|today at)?\s*(\d{1,2}(?:[:.]\d{2})?\s*(?:am|pm)?)$/#), let time = clock(String(m.1)),
           let date = upcoming(time) {
            return (date, nil, raw)
        }
        return nil
    }
}

// MARK: Undo for file changes

/// Copies a file before NOVA changes it, so the change can be undone.
enum FileSnapshots {
    struct Entry: Codable { let original: String; let copy: String?; let time: Date }
    static var folder: URL { NovaHome.folder.appending(path: "snapshots", directoryHint: .isDirectory) }
    private static var index: URL { folder.appending(path: "index.json") }

    static func load() -> [Entry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Entry].self, from: Data(contentsOf: index))) ?? []
    }

    private static func save(_ entries: [Entry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(entries).write(to: index, options: .atomic)
    }

    static func take(_ url: URL) {
        NovaHome.ensure(folder)
        var copy: String?
        if FileManager.default.fileExists(atPath: url.path) {
            let target = folder.appending(path: "\(Int(Date().timeIntervalSince1970 * 1000))-\(url.lastPathComponent)")
            if (try? FileManager.default.copyItem(at: url, to: target)) != nil { copy = target.path }
        }
        var entries = load() + [Entry(original: url.path, copy: copy, time: .now)]
        for old in entries.dropLast(50) { if let c = old.copy { try? FileManager.default.removeItem(atPath: c) } }
        entries = Array(entries.suffix(50))
        save(entries)
    }

    /// Restores the newest change. A file NOVA created is moved to the Trash.
    static func undo() throws -> String {
        var entries = load()
        guard let last = entries.popLast() else { throw ToolInput.Failure("There is no file change to undo.") }
        let url = URL(fileURLWithPath: last.original)
        if let copy = last.copy {
            _ = try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: copy), to: url)
            try? FileManager.default.removeItem(atPath: copy)
        } else {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        save(entries)
        return last.original
    }
}

// MARK: Tools

extension NovaTools {
    static let powerManual = """
        FILES AND TERMINAL  (writing, editing and commands ask the user first)
          shell "command"               Run a zsh command after approval, in the project folder if one is set, else home. Returns output and exit code.
          read_file "path"              Read a text file (up to 20,000 characters). ~ means the home folder.
          write_file "path" "content"   Create or replace a text file after approval.
          edit_file "path" "old" "new"  Replace one exact, unique piece of text in a file after approval.
          list_dir "path"               List a folder's files and sizes.
          find_files "name" [--in "folder"]   Find files by name with Spotlight.
          view_image "path"             Describe an image file with the vision model.
          undo_edit                     Undo NOVA's last file write or edit (asks first).
        CONNECTED SERVICES
          mcp_tools                     List tools from the user's MCP servers (GitHub, Notion, databases, …).
          mcp "server.tool" '{json}'    Call one MCP tool with JSON arguments (asks first unless the user pre-approved it).
        MEMORY AND SKILLS
          remember "fact"               Save a fact about the user for later requests.
          recall ["words"]              Search saved facts and recent request logs.
          forget "words"                Delete saved facts containing these words.
          skill "name"                  Load the steps of a user skill, then follow them.
        DOCUMENTS AND PROJECT
          doc_search "path" "question"  Find the passages in a PDF, Word or text file (or a folder of them) that answer a question.
          project_info                  The current project folder, its files, and its test and build commands.
        TIME
          schedule "request" "when"     Run a request later or repeatedly. when: "in 20 minutes", "at 18:30", "tomorrow at 9am", "every 2 hours", "every day at 8:00".
          remind "text" "when"          Show a reminder notification at that time.
          schedules                     List scheduled jobs.   unschedule "id"   Remove one.
          reminder_add "title" ["when"] Add an item to the Reminders app, optionally with a due time.
          now                           Current date, time and time zone.
          calendar [today|tomorrow]     The user's Calendar events.
          calendar_add "title" "when" [minutes]   Add a Calendar event, e.g. "tomorrow at 3pm".
          weather ["city"]              Today's weather.
        MAC
          system "action" [value]       volume 0-100 | mute | unmute | dark | light | battery | wifi | lock | sleep_display | disk
          say "text"                    Speak text aloud.
          ask "question"                Ask the user a question in a dialog and return the typed answer.
        """

    private static let blockedPaths = ["/.ssh", "/Library/Keychains", "/.gnupg", "/Library/Cookies", "/.aws/credentials", "/.netrc",
                                       "/Library/Application Support/Google/Chrome/Default/Login Data"]

    static func filePath(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolInput.Failure("Give a file path.") }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded.hasPrefix("/") ? expanded
                      : FileManager.default.homeDirectoryForCurrentUser.appending(path: expanded).path).standardizedFileURL
        let resolved = url.resolvingSymlinksInPath().path
        if blockedPaths.contains(where: { resolved.contains($0) }) {
            throw ToolInput.Failure("NOVA does not read or change key, password or cookie stores.")
        }
        return url
    }

    /// Runs a command with a shell, keeping stdout and stderr together and reporting the exit code instead of throwing.
    static func runCommand(_ command: String, timeout: TimeInterval) throws -> (output: String, code: Int32) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-lc", command]
        task.currentDirectoryURL = ProjectMode.folder ?? FileManager.default.homeDirectoryForCurrentUser
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = FileHandle.nullDevice
        var collected = Data()
        let reader = DispatchQueue(label: "nova.shell")
        let done = DispatchSemaphore(value: 0)
        reader.async {
            collected = pipe.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        try task.run()
        let deadline = Date().addingTimeInterval(timeout)
        while task.isRunning {
            if Date() > deadline || FileManager.default.fileExists(atPath: stopFile.path) {
                task.terminate()
                _ = done.wait(timeout: .now() + 2)
                throw ToolInput.Failure(Date() > deadline ? "The command ran longer than \(Int(timeout)) seconds and was stopped." : "Stopped.")
            }
            usleep(30_000)
        }
        _ = done.wait(timeout: .now() + 5)
        return (String(decoding: collected, as: UTF8.self), task.terminationStatus)
    }

    /// Notifications for timers and reminders. Not blocked by a Stop marker, since the user asked for them earlier.
    static func notifyNow(_ title: String, _ text: String) {
        _ = try? shell("/usr/bin/osascript", ["-e", "on run argv", "-e", "display notification (item 2 of argv) with title (item 1 of argv) sound name \"Glass\"",
                                              "-e", "end run", "--", title, text], timeout: 10)
    }

    static func askUser(_ question: String) -> String? {
        NovaHome.onMain {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "NOVA has a question"
            alert.informativeText = question
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            alert.accessoryView = field
            alert.addButton(withTitle: "Answer")
            alert.addButton(withTitle: "Skip")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    /// Runs async work from a tool worker thread and waits for it.
    static func blocking<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<T, Error>?
        Task.detached { do { result = .success(try await work()) } catch { result = .failure(error) }; done.signal() }
        done.wait()
        return try result!.get()
    }

    /// The newer tools. Returns nil for names it does not know.
    static func powerTool(_ name: String, _ a: Args) throws -> [String: Any]? {
        switch name {
        case "shell":
            let command = try a.text(0, "command")
            guard !Credentials.containsSecret(command) else { throw ToolInput.Failure("Commands cannot contain passwords or codes.") }
            guard confirm("NOVA wants to run this command in Terminal (zsh, \(ProjectMode.folder?.lastPathComponent ?? "home folder")):\n\n\(String(command.prefix(800)))") else {
                throw ToolInput.Failure("The user denied this action.")
            }
            let (output, code) = try runCommand(command, timeout: 120)
            let text = output.count > 6_000 ? String(output.prefix(2_500)) + "\n…\n" + String(output.suffix(3_000)) : output
            return ["exit_code": Int(code), "output": text]

        case "read_file":
            let url = try filePath(try a.text(0, "path"))
            if ["pdf", "doc", "docx", "rtf", "odt", "html", "htm"].contains(url.pathExtension.lowercased()) {
                let text = try DocumentQA.text(of: url)
                return ["path": url.path, "characters": text.count, "text": String(text.prefix(20_000)), "truncated": text.count > 20_000]
            }
            guard let data = FileManager.default.contents(atPath: url.path) else { throw ToolInput.Failure("No readable file at \(url.path).") }
            guard data.count < 5_000_000 else { throw ToolInput.Failure("The file is larger than 5 MB.") }
            guard let text = String(data: data, encoding: .utf8) else { throw ToolInput.Failure("That is not a text file. Use view_image for pictures.") }
            return ["path": url.path, "characters": text.count, "text": String(text.prefix(20_000)),
                    "truncated": text.count > 20_000]

        case "write_file":
            let url = try filePath(try a.text(0, "path"))
            let content = a.positional.count > 1 ? a.positional[1] : ""
            let exists = FileManager.default.fileExists(atPath: url.path)
            guard confirm("NOVA wants to \(exists ? "REPLACE" : "create") this file:\n\(url.path)\n\n\(String(content.prefix(500)))\(content.count > 500 ? "\n…" : "")") else {
                throw ToolInput.Failure("The user denied this action.")
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileSnapshots.take(url)
            try content.write(to: url, atomically: true, encoding: .utf8)
            return ["path": url.path, "written": content.count, "replaced": exists]

        case "edit_file":
            let url = try filePath(try a.text(0, "path"))
            let old = try a.text(1, "old text")
            let new = a.positional.count > 2 ? a.positional[2] : ""
            guard var text = try? String(contentsOf: url, encoding: .utf8) else { throw ToolInput.Failure("No readable text file at \(url.path).") }
            let count = text.components(separatedBy: old).count - 1
            guard count == 1 else {
                throw ToolInput.Failure(count == 0 ? "The old text was not found. Read the file and copy it exactly." : "The old text appears \(count) times. Include more surrounding text.")
            }
            guard confirm("NOVA wants to edit \(url.lastPathComponent):\n\n− \(String(old.prefix(300)))\n+ \(String(new.prefix(300)))") else {
                throw ToolInput.Failure("The user denied this action.")
            }
            text = text.replacingOccurrences(of: old, with: new)
            FileSnapshots.take(url)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return ["path": url.path, "edited": true]

        case "list_dir":
            let url = try filePath(a.positional.first ?? "~")
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
            let items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            let folders = items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            let files = items.filter { !folders.contains($0) }
            let recent = files.sorted {
                ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                    > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
            return ["path": url.path, "folder_count": folders.count, "file_count": files.count,
                    "folders": folders.map(\.lastPathComponent).sorted().prefix(60).map { $0 + "/" },
                    "newest_files": recent.prefix(40).map { item -> String in
                        let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                        return item.lastPathComponent + " (" + ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) + ")"
                    }]

        case "find_files":
            let query = try a.text(0, "name")
            var args = ["-name", query]
            if let folder = a.flags["in"] ?? (a.positional.count > 1 ? a.positional[1] : nil) {
                args = ["-onlyin", try filePath(folder).path] + args
            }
            let found = (try? shell("/usr/bin/mdfind", args, timeout: 15)) ?? ""
            let paths = found.split(separator: "\n").map(String.init).filter { path in !blockedPaths.contains { path.contains($0) } }
            return ["count": paths.count, "paths": Array(paths.prefix(50))]

        case "view_image":
            let url = try filePath(try a.text(0, "path"))
            guard FileManager.default.fileExists(atPath: url.path) else { throw ToolInput.Failure("No image at \(url.path).") }
            return ["path": url.path]

        case "mcp_tools":
            let tools = MCPHub.listTools()
            guard !tools.isEmpty else { return ["tools": [], "note": "No MCP servers are set up. The user can add them in Settings → Agent → MCP servers."] }
            return ["tools": tools.map { "\($0.id)(\($0.params)): \($0.description)" }]
        case "mcp":
            var parts = a.positional
            guard !parts.isEmpty else { throw ToolInput.Failure("Missing argument: server.tool.") }
            // Small models write calls in different shapes: "calc.add" {json}, "calc" "add" {json}, or a=1 b=2.
            if !parts[0].contains("."), parts.count > 1, parts[1].range(of: #"^[A-Za-z_][\w-]*$"#, options: .regularExpression) != nil {
                parts = [parts[0] + "." + parts[1]] + parts.dropFirst(2)
            }
            let id = parts[0].trimmingCharacters(in: .whitespaces)
            guard id.contains("."), MCPHub.servers()[String(id.split(separator: ".")[0])] != nil else {
                let tools = MCPHub.listTools().filter { $0.id != "error" }.map { "\($0.id)(\($0.params))" }
                throw ToolInput.Failure("The first argument must be server.tool. Available: \(tools.joined(separator: ", ")). Example: mcp \"\(tools.first.map { String($0.prefix { $0 != "(" }) } ?? "server.tool")\" {\"name\": value}")
            }
            let rest = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            var arguments: [String: Any] = [:]
            func value(_ text: String) -> Any { Double(text).map { $0 == $0.rounded() && abs($0) < 1e15 ? Int($0) as Any : $0 as Any } ?? text }
            if rest.isEmpty {
            } else if let parsed = try? JSONSerialization.jsonObject(with: Data(rest.utf8)) as? [String: Any] {
                arguments = parsed
            } else if let inner = try? JSONSerialization.jsonObject(with: Data(rest.utf8), options: .fragmentsAllowed) as? String,
                      let parsed = try? JSONSerialization.jsonObject(with: Data(inner.utf8)) as? [String: Any] {
                arguments = parsed
            } else if rest.contains("=") || rest.contains(":") {
                for pair in rest.split(whereSeparator: { $0 == " " || $0 == "," }) {
                    let kv = pair.split(maxSplits: 1, whereSeparator: { $0 == "=" || $0 == ":" }).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"' {}")) }
                    if kv.count == 2, !kv[0].isEmpty { arguments[kv[0]] = value(kv[1]) }
                }
            }
            if arguments.isEmpty, !rest.isEmpty, let only = MCPHub.parameters(of: id), only.count == 1 {
                arguments[only[0]] = value(rest)
            }
            guard rest.isEmpty || !arguments.isEmpty else {
                throw ToolInput.Failure("Give the arguments as JSON, for example mcp \"\(id)\" {\"name\": \"value\"}. Parameters: \((MCPHub.parameters(of: id) ?? []).joined(separator: ", "))")
            }
            let text = try MCPHub.call(id, arguments: arguments)
            return ["result": String(text.prefix(12_000))]

        case "calendar":
            let tomorrow = (a.positional.first ?? "").lowercased().hasPrefix("tom")
            let day = tomorrow ? Calendar.current.date(byAdding: .day, value: 1, to: .now)! : .now
            let text = try blocking { CalendarStore.describe(try await CalendarStore.events(on: day), day: tomorrow ? "tomorrow" : "today") }
            return ["events": text]
        case "calendar_add":
            let title = try a.text(0, "title")
            guard let (start, _, _) = Schedules.parse(try a.text(1, "when")) else { throw ToolInput.Failure("Say when, e.g. “tomorrow at 3pm” or “on friday at 10:30”.") }
            let minutes = a.positional.count > 2 ? Int(a.positional[2]) ?? 60 : 60
            _ = try blocking { try await CalendarStore.addEvent(title, start: start, minutes: minutes) }
            return ["added": title, "start": start.formatted(date: .abbreviated, time: .shortened)]
        case "weather":
            let city = a.positional.first ?? EverydaySettings.city
            guard let line = try blocking({ await Weather.today(city: city) }) else { throw ToolInput.Failure("Could not get the weather for \(city).") }
            return ["weather": line]
        case "doc_search":
            let url = try filePath(try a.text(0, "path"))
            let found = DocumentQA.passages(DocumentQA.files(at: url), question: a.positional.dropFirst().joined(separator: " "), limit: 4)
            guard !found.isEmpty else { throw ToolInput.Failure("No readable text found at \(url.path).") }
            return ["passages": found.map { "\($0.source): \($0.text.prefix(1_400))" }]
        case "project_info":
            guard ProjectMode.folder != nil else { return ["project": "No project folder is set. The user can choose one in Settings → Agent."] }
            return ["project": ProjectMode.summary]

        case "undo_edit":
            let last = FileSnapshots.load().last
            guard let last else { throw ToolInput.Failure("There is no file change to undo.") }
            guard confirm("Undo NOVA’s last change to this file?\n\(last.original)") else { throw ToolInput.Failure("The user denied this action.") }
            return ["restored": try FileSnapshots.undo()]

        case "remember":
            let fact = a.positional.joined(separator: " ")
            try LongMemory.remember(fact)
            return ["remembered": fact]
        case "recall":
            let hits = LongMemory.search(a.positional.joined(separator: " "))
            return ["count": hits.count, "items": hits]
        case "forget":
            return ["removed": LongMemory.forget(try a.text(0, "words"))]

        case "skill":
            let wanted = try a.text(0, "name")
            guard let skill = UserSkills.find(wanted) else {
                throw ToolInput.Failure("No skill called “\(wanted)”. Skills: " + UserSkills.all().map(\.name).joined(separator: ", "))
            }
            return ["name": skill.name, "description": skill.description, "instructions": String(skill.body.prefix(6_000))]

        case "schedule", "remind":
            let job = try Schedules.add(kind: name == "remind" ? .remind : .task, text: try a.text(0, "text"), when: try a.text(1, "when"))
            return ["id": job.id, "next": job.next.formatted(date: .abbreviated, time: .shortened), "repeats": job.every != nil]
        case "schedules":
            return ["jobs": Schedules.load().map { "\($0.id) · \($0.kind.rawValue) · \($0.label) · next \($0.next.formatted(date: .abbreviated, time: .shortened)) · \($0.text.prefix(80))" }]
        case "unschedule":
            return ["removed": Schedules.remove(try a.text(0, "id"))]

        case "reminder_add":
            let title = try a.text(0, "title")
            var source = "tell application \"Reminders\" to make new reminder with properties {name:(item 1 of argv)}"
            var arguments = [title]
            if a.positional.count > 1 {
                guard let (date, _, _) = Schedules.parse(a.positional[1]) else { throw ToolInput.Failure("Could not understand the due time.") }
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                source = """
                    set d to current date
                    set day of d to 1
                    set year of d to \(parts.year!)
                    set month of d to \(parts.month!)
                    set day of d to \(parts.day!)
                    set time of d to \(parts.hour! * 3600 + parts.minute! * 60)
                    tell application "Reminders" to make new reminder with properties {name:(item 1 of argv), remind me date:d}
                    """
                arguments = [title]
            }
            _ = try shell("/usr/bin/osascript", ["-e", "on run argv", "-e", source, "-e", "end run", "--"] + arguments, timeout: 20)
            return ["added": title]

        case "now":
            let now = Date()
            return ["date": now.formatted(date: .complete, time: .omitted), "time": now.formatted(date: .omitted, time: .standard),
                    "timeZone": TimeZone.current.identifier]

        case "say":
            let text = try a.text(0, "text")
            try shell("/usr/bin/say", [String(text.prefix(2_000))], timeout: 120)
            return ["spoke": text.count]

        case "ask":
            let question = try a.text(0, "question")
            guard let answer = askUser(question) else { return ["answered": false, "note": "The user skipped the question."] }
            return ["answered": true, "answer": answer]

        case "system":
            return try systemAction(try a.text(0, "action").lowercased(), value: a.positional.count > 1 ? a.positional[1] : nil)

        default:
            return nil
        }
    }

    private static func systemAction(_ action: String, value: String?) throws -> [String: Any] {
        switch action {
        case "volume":
            guard let value, let level = Int(value), (0...100).contains(level) else {
                return ["volume": try script("output volume of (get volume settings)")]
            }
            _ = try script("set volume output volume \(level)")
            return ["volume": level]
        case "mute": _ = try script("set volume with output muted"); return ["muted": true]
        case "unmute": _ = try script("set volume without output muted"); return ["muted": false]
        case "dark", "light":
            _ = try script("tell application \"System Events\" to tell appearance preferences to set dark mode to \(action == "dark")")
            return ["appearance": action]
        case "battery":
            return ["battery": try shell("/usr/bin/pmset", ["-g", "batt"])]
        case "wifi":
            let device = (try? shell("/usr/sbin/networksetup", ["-listallhardwareports"]))?
                .components(separatedBy: "Hardware Port: Wi-Fi").dropFirst().first?
                .firstMatch(of: #/Device: (\w+)/#).map { String($0.1) } ?? "en0"
            return ["wifi": (try? shell("/usr/sbin/networksetup", ["-getairportpower", device])) ?? "unknown",
                    "ip": (try? shell("/usr/sbin/ipconfig", ["getifaddr", device])) ?? "not connected"]
        case "lock":
            guard confirm("Lock the screen now?") else { throw ToolInput.Failure("The user denied this action.") }
            try shell("/usr/bin/pmset", ["displaysleepnow"])
            return ["locked": true]
        case "sleep_display":
            try shell("/usr/bin/pmset", ["displaysleepnow"])
            return ["display": "asleep"]
        case "disk":
            return ["disk": try shell("/bin/df", ["-h", "/"])]
        default:
            throw ToolInput.Failure("Unknown system action. Use volume, mute, unmute, dark, light, battery, wifi, lock, sleep_display, disk.")
        }
    }
}
