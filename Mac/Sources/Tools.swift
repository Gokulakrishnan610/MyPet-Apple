import AppKit
import CoreServices
import Foundation

/// The `rovactl` tool layer. The Rova binary runs it headlessly as `Rova tool <name> [args…]`.
/// Every tool prints one JSON object. The tool layer is brain-agnostic: Claude Code, Codex or a local
/// model can drive it through any shell.
enum RovaTools {
    static let agentFolder = URL.applicationSupportDirectory.appending(path: "Rova/agent", directoryHint: .isDirectory)
    static var stopFile: URL { agentFolder.appending(path: "STOP") }
    static var shotsFolder: URL { agentFolder.appending(path: "shots", directoryHint: .isDirectory) }

    /// Human-readable manual. Shown by `rovactl help` and given to the brain as its tool guide.
    static let manual = """
        OBSERVE
          screenshot                    Capture the screen to a JPEG. Read the printed path to see it. Pixels = click points.
          screen                        Screen size, pointer position, frontmost app, permission status.
          ocr [text]                    Read all on-screen text with coordinates, or only lines containing [text].
          ui [--app "Name"]             List text and controls in the frontmost or named app via Accessibility.
          apps                          Running apps.   frontmost: the active app and window title.
        POINTER AND KEYBOARD  (x, y are screen points from the top-left)
          move X Y                      Glide the visible cursor to a point.
          click X Y [--right] [--double]
          click_text "label" [--index N]   OCR the screen and click the text. Good for web pages.
          press "label" [--app "Name"] [--index N]  Press a named control in the target app.
          drag X1 Y1 X2 Y2
          scroll down|up|left|right [amount]   amount in notches, default 5. Optional --at X Y first.
          type "text"                   Type into the focused field (Unicode, newlines become Return).
          key "cmd+l"                   Press a combo: cmd shift alt ctrl + a key (return tab esc space delete up down left right f1-f12).
          paste "text"                  Put text on the clipboard and press cmd+v. Faster for long text.
        APPS AND WEB
          open_app "Name"               Launch or focus an app (Calendar, Notes, WhatsApp, Google Chrome, …).
          open_url URL [--browser Chrome|Safari]   Open a URL (default browser unless given).
          search "query" [--browser Chrome|Safari] Google search in the browser.
          web_search "query"            Search public websites and return links and snippets. Use web_read to verify a source.
          web_read "https://…"          Read a public page in an isolated Playwright browser.
          browse "https://…"            Load a page in a full Chromium browser with ad blocking. Returns page text, links and form fields. Good for reading complex pages, checking products, and interacting with sites.
          browser_tabs                  List tabs in Chrome (or --browser Safari).
          browser_text                  Visible text of the active tab.
          browser_js "code"             Run JavaScript in the active tab and return the result.
          browser_click "css selector"  Click a page element.
          browser_fill "css selector" "text"   Set an input's value and fire input events.
          browser_url                   URL and title of the active tab.
          clipboard_get / clipboard_set "text"
          wait SECONDS
        COMMUNICATION  (anything that sends asks the user to approve in a native dialog)
          mail_draft "to" "subject" "body"   Open a draft in Mail without sending.
          mail_send "to" "subject" "body"    Send through Mail after the user approves.
          whatsapp_send "+countrycode phone" "message" [--web]   Open the chat with the text filled in; send after approval.
          imessage_send "to" "message"       Send through Messages after approval.
          notify "title" "text"              Show a macOS notification.
        SAFETY
          confirm "question"            Ask the user Allow/Deny before an irreversible or outward-facing action.
          applescript "code"            Run AppleScript after the user approves.
        """ + "\n" + powerManual

    // MARK: Entry point

    static func run(_ arguments: [String]) -> Int32 {
        var args = arguments
        guard let name = args.first else { print(manual); return 0 }
        args.removeFirst()
        if name == "help" { print(manual); return 0 }
        let result = perform(name, arguments: args)
        print(json(result))
        return result["ok"] as? Bool == true ? 0 : 1
    }

    static func perform(_ name: String, arguments: [String]) -> [String: Any] {
        do {
            if let made = (try? FileManager.default.attributesOfItem(atPath: stopFile.path))?[.modificationDate] as? Date {
                // A marker left behind by a run that ended long ago must not block later tools.
                guard Date().timeIntervalSince(made) > 600 else { throw ToolInput.Failure("The user pressed Stop. End your turn now.") }
                try? FileManager.default.removeItem(at: stopFile)
            }
            var result = try execute(name, Args(arguments))
            result["ok"] = true
            return result
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    static func json(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    struct Args {
        let positional: [String]
        let flags: [String: String]

        init(_ raw: [String]) {
            var positional: [String] = [], flags: [String: String] = [:]
            var index = 0
            while index < raw.count {
                let item = raw[index]
                if item.hasPrefix("--"), item.count > 2 {
                    let key = String(item.dropFirst(2))
                    if ["app", "browser", "index", "at", "in"].contains(key), index + 1 < raw.count {
                        flags[key] = raw[index + 1]
                        index += 1
                        if key == "at", index + 1 < raw.count { flags["at"] = raw[index] + "," + raw[index + 1]; index += 1 }
                    } else {
                        flags[key] = "true"
                    }
                } else {
                    positional.append(item)
                }
                index += 1
            }
            self.positional = positional
            self.flags = flags
        }

        func text(_ index: Int, _ name: String) throws -> String {
            guard index < positional.count, !positional[index].isEmpty else { throw ToolInput.Failure("Missing argument: \(name).") }
            return positional[index]
        }

        func number(_ index: Int, _ name: String) throws -> Double {
            guard let value = Double(try text(index, name)), value.isFinite else { throw ToolInput.Failure("\(name) must be a finite number.") }
            return value
        }

        func point(_ index: Int) throws -> CGPoint { CGPoint(x: try number(index, "x"), y: try number(index + 1, "y")) }
    }

    // MARK: Dispatcher

    private static func execute(_ name: String, _ a: Args) throws -> [String: Any] {
        switch name {
        case "screenshot":
            try FileManager.default.createDirectory(at: shotsFolder, withIntermediateDirectories: true)
            pruneShots()
            return try ToolInput.screenshot(to: shotsFolder.appending(path: "shot-\(Int(Date().timeIntervalSince1970 * 1000)).jpg").path)
        case "screen":
            let size = ToolInput.screenSize, pointer = ToolInput.pointer
            return ["width": Int(size.width), "height": Int(size.height), "pointer": ["x": Int(pointer.x), "y": Int(pointer.y)],
                    "frontmost": ToolInput.frontmostApp()?.localizedName ?? "",
                    "accessibility": ToolInput.accessibilityGranted, "screenRecording": ToolInput.screenGranted]
        case "ocr", "find_text":
            let query = a.positional.first?.lowercased()
            let hits = try ToolInput.recognizeText().filter { query == nil || $0.text.lowercased().contains(query!) }
            return ["count": hits.count, "items": hits.prefix(150).map { ["text": $0.text, "x": $0.x, "y": $0.y, "w": $0.width, "h": $0.height] }]
        case "ui":
            let (app, items) = try ToolInput.uiElements(appName: a.flags["app"])
            return ["app": app, "count": items.count,
                    "items": items.map { ["role": $0.role, "label": $0.label, "x": $0.x, "y": $0.y, "w": $0.width, "h": $0.height] }]
        case "press":
            let hit = try ToolInput.press(label: try a.text(0, "label"), index: a.flags["index"].flatMap(Int.init),
                                          appName: a.flags["app"])
            return ["pressed": hit.label, "role": hit.role, "x": hit.x, "y": hit.y]
        case "move":
            try ToolInput.move(to: try a.point(0))
            return ["pointer": describe(ToolInput.pointer)]
        case "click":
            try ToolInput.click(at: try a.point(0), right: a.flags["right"] != nil,
                                count: a.flags["double"] != nil ? 2 : 1)
            return ["clicked": describe(ToolInput.pointer)]
        case "click_text":
            let label = try a.text(0, "label")
            let hits = try ToolInput.recognizeText().filter { $0.text.localizedCaseInsensitiveContains(label) }
            guard !hits.isEmpty else { throw ToolInput.Failure("“\(label)” was not found on screen.") }
            let index = a.flags["index"].flatMap(Int.init) ?? 0
            if hits.count > 1 && a.flags["index"] == nil {
                let list = hits.prefix(8).enumerated().map { "#\($0.offset) “\($0.element.text)” at (\($0.element.x),\($0.element.y))" }
                throw ToolInput.Failure("\(hits.count) matches. Re-run with --index N. " + list.joined(separator: "; "))
            }
            guard hits.indices.contains(index) else { throw ToolInput.Failure("No match at index \(index).") }
            let hit = hits[index]
            try ToolInput.click(at: CGPoint(x: hit.x, y: hit.y), label: hit.text)
            return ["clicked": hit.text, "x": hit.x, "y": hit.y]
        case "drag":
            try ToolInput.drag(from: try a.point(0), to: try a.point(2))
            return ["dragged": true]
        case "scroll":
            let direction = try a.text(0, "direction").lowercased()
            let notches = a.positional.count > 1 ? (Int(a.positional[1]) ?? 5) : 5
            if let at = a.flags["at"]?.split(separator: ",").compactMap({ Double($0) }), at.count == 2, at.allSatisfy(\.isFinite) {
                try ToolInput.move(to: CGPoint(x: at[0], y: at[1]), label: "scroll")
            } else {
                ToolInput.announce(ToolInput.pointer, "scroll \(direction)")
            }
            let amount = max(1, min(60, notches)) * 80
            switch direction {
            case "down": try ToolInput.scroll(dx: 0, dy: amount)
            case "up": try ToolInput.scroll(dx: 0, dy: -amount)
            case "right": try ToolInput.scroll(dx: amount, dy: 0)
            case "left": try ToolInput.scroll(dx: -amount, dy: 0)
            default: throw ToolInput.Failure("Direction must be down, up, left or right.")
            }
            return ["scrolled": direction, "notches": notches]
        case "type":
            let text = try a.text(0, "text")
            do { try refuseSecretEntry(text) } catch is CredentialHandled { return ["typed": 0, "credential_filled": true] }
            ToolInput.announce(ToolInput.pointer, "typing")
            try ToolInput.type(text)
            return ["typed": text.count]
        case "key":
            let combo = try a.text(0, "key")
            ToolInput.announce(ToolInput.pointer, combo)
            try ToolInput.key(combo)
            return ["pressed": combo]
        case "paste":
            let text = try a.text(0, "text")
            do { try refuseSecretEntry(text) } catch is CredentialHandled { return ["pasted": 0, "credential_filled": true] }
            setClipboard(text)
            ToolInput.announce(ToolInput.pointer, "paste")
            try ToolInput.key("cmd+v")
            return ["pasted": text.count]
        case "wait":
            let seconds = min(30, max(0, try a.number(0, "seconds")))
            Thread.sleep(forTimeInterval: seconds)
            return ["waited": (seconds * 10).rounded() / 10]
        case "apps":
            let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            return ["apps": apps.map { ["name": $0.localizedName ?? "", "active": $0.isActive] as [String: Any] }]
        case "frontmost":
            let app = ToolInput.frontmostApp()
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let title = windows.first { ($0[kCGWindowOwnerPID as String] as? Int32) == app?.processIdentifier
                && ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowName as String] as? String
            return ["app": app?.localizedName ?? "", "window": title ?? "(unavailable without Screen Recording access)"]
        case "open_app":
            let asked = try a.text(0, "app name")
            guard let app = AppFinder.find(asked) else {
                throw ToolInput.Failure("No app called “\(asked)” is installed on this Mac.")
            }
            try shell("/usr/bin/open", [app.path])
            Thread.sleep(forTimeInterval: 1.0)
            return ["opened": app.deletingPathExtension().lastPathComponent]
        case "open_url":
            let url = try validURL(try a.text(0, "url"))
            try open(url, browser: a.flags["browser"])
            return ["opened": url.absoluteString]
        case "search":
            let query = try a.text(0, "query")
            guard let url = QuickAction.googleURL(query) else { throw ToolInput.Failure("Query is empty or too long.") }
            try open(url, browser: a.flags["browser"] ?? "Google Chrome")
            return ["searched": query]
        case "web_search", "web_read":
            let operation = name == "web_search" ? "search" : "read"
            let results = try PlaywrightBrowser.run(operation, value: try a.text(0, operation == "search" ? "query" : "url"))
            return ["results": results.prefix(4).map { result in
                ["url": result.url.absoluteString, "title": result.title,
                 "text": String((result.excerpt ?? result.snippet ?? "").prefix(380))]
            }]
        case "browse":
            let url = try a.text(0, "url")
            let results = try PlaywrightBrowser.run("browse", value: url)
            guard let page = results.first else { throw ToolInput.Failure("Could not load the page.") }
            var out: [String: Any] = ["url": page.url.absoluteString, "title": page.title,
                                       "text": String((page.text ?? "").prefix(8_000))]
            if let links = page.links { out["links"] = links.prefix(15).map { ["text": $0.text, "href": $0.href] } }
            if let forms = page.forms { out["forms"] = forms.map { ["tag": $0.tag, "type": $0.type, "name": $0.name,
                                                                     "placeholder": $0.placeholder, "isPassword": $0.isPassword ?? false] as [String: Any] } }
            return out
        case "browser_tabs":
            return ["tabs": try browserScript(a.flags["browser"], chrome: """
                set out to ""
                repeat with w in windows
                    repeat with t in tabs of w
                        set out to out & (title of t) & " | " & (URL of t) & linefeed
                    end repeat
                end repeat
                return out
                """, safari: """
                set out to ""
                repeat with w in windows
                    repeat with t in tabs of w
                        set out to out & (name of t) & " | " & (URL of t) & linefeed
                    end repeat
                end repeat
                return out
                """).split(separator: "\n").map(String.init)]
        case "browser_url":
            let url = try browserScript(a.flags["browser"], chrome: "return (URL of active tab of front window) & \" | \" & (title of active tab of front window)",
                                        safari: "return (URL of front document) & \" | \" & (name of front document)")
            return ["page": url]
        case "browser_js":
            let code = try a.text(0, "code")
            if code.range(of: #"(?i)password|passwd|type\s*=\s*['"]?password|autocomplete\s*=\s*['"]?(current|new)-password|one-time-code|cc-number|cardnumber|cvc|cvv"#, options: .regularExpression) != nil,
               code.range(of: #"(?i)\.value\s*=|setRangeText|execCommand|insertText|dispatchEvent|\.click\(|submit"#, options: .regularExpression) != nil {
                throw ToolInput.Failure("Rova does not fill or submit password, code or card fields. Ask the user to do that step.")
            }
            return ["result": try browserJS(code, browser: a.flags["browser"])]
        case "browser_text":
            return ["text": try browserJS("document.body?.innerText.slice(0, 12000) ?? ''", browser: a.flags["browser"])]
        case "browser_click":
            let selector = try jsString(try a.text(0, "selector"))
            return ["result": try browserJS("(()=>{const e=document.querySelector(\(selector));if(!e)return 'NOT_FOUND';e.scrollIntoView({block:'center'});e.click();return 'clicked'})()", browser: a.flags["browser"])]
        case "browser_fill":
            let fillSelector = try a.text(0, "selector")
            let fillText = try a.text(1, "text")
            let textIsSecret = Credentials.containsSecret(fillText)
            let selectorJS = try jsString(fillSelector)
            // Check whether the target field is a credential field.
            let fieldType = try browserJS("(()=>{const e=document.querySelector(\(selectorJS));if(!e)return 'NOT_FOUND';if(e.type==='password'||/password|one-time-code|cc-number|cc-csc/i.test(e.autocomplete||''))return 'SECRET_FIELD';return 'NORMAL'})()", browser: a.flags["browser"])
            if fieldType == "NOT_FOUND" { return ["result": "NOT_FOUND"] }
            var actualValue = fillText
            if fieldType == "SECRET_FIELD" || textIsSecret {
                // Ask the user to provide the credential through a native popup.
                guard let userValue = askBrowserCredential(selector: fillSelector) else {
                    return ["result": "SKIPPED", "note": "The user chose not to enter the credential."]
                }
                actualValue = userValue
            }
            let valueJS = try jsString(actualValue)
            let result = try browserJS("(()=>{const e=document.querySelector(\(selectorJS));if(!e)return 'NOT_FOUND';e.focus();const d=Object.getOwnPropertyDescriptor(Object.getPrototypeOf(e),'value');if(d&&d.set)d.set.call(e,\(valueJS));else e.value=\(valueJS);e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));return 'filled'})()", browser: a.flags["browser"])
            return ["result": result, "credential_filled": fieldType == "SECRET_FIELD" || textIsSecret]
        case "clipboard_get":
            return ["text": NSPasteboard.general.string(forType: .string) ?? ""]
        case "clipboard_set":
            setClipboard(try a.text(0, "text"))
            return ["set": true]
        case "notify":
            _ = try script("display notification \(appleScriptString(try a.text(1, "text"))) with title \(appleScriptString(try a.text(0, "title")))")
            return ["notified": true]
        case "confirm":
            return ["approved": confirm(try a.text(0, "question"))]
        case "applescript":
            let code = try a.text(0, "code")
            guard confirm("Rova wants to run this AppleScript:\n\n\(String(code.prefix(600)))") else { throw ToolInput.Failure("The user denied this action.") }
            return ["result": try script(code)]
        case "mail_draft", "mail_send":
            return try mail(a, send: name == "mail_send")
        case "whatsapp_send":
            return try whatsapp(a)
        case "imessage_send":
            let to = try a.text(0, "recipient"), text = try a.text(1, "message")
            guard confirm("Send this message with Messages?\n\nTo: \(to)\n\n\(text)") else { throw ToolInput.Failure("The user denied sending.") }
            _ = try script("""
                tell application "Messages"
                    set targetService to 1st service whose service type = iMessage
                    send \(appleScriptString(text)) to buddy \(appleScriptString(to)) of targetService
                end tell
                """)
            return ["sent": true]
        default:
            if let result = try powerTool(name, a) { return result }
            throw ToolInput.Failure("Unknown tool “\(name)”. Run `rovactl help`.")
        }
    }

    // MARK: Communication

    private static func mail(_ a: Args, send: Bool) throws -> [String: Any] {
        let to = try a.text(0, "recipient"), subject = a.positional.count > 1 ? a.positional[1] : ""
        let body = a.positional.count > 2 ? a.positional[2] : ""
        if send {
            guard confirm("Send this email with Mail?\n\nTo: \(to)\nSubject: \(subject)\n\n\(String(body.prefix(500)))") else {
                throw ToolInput.Failure("The user denied sending.")
            }
            _ = try script("""
                tell application "Mail"
                    set m to make new outgoing message with properties {subject:\(appleScriptString(subject)), content:\(appleScriptString(body)), visible:false}
                    tell m to make new to recipient at end of to recipients with properties {address:\(appleScriptString(to))}
                    send m
                end tell
                """)
            return ["sent": true, "to": to]
        }
        var draft = MailDraft()
        draft.recipient = to; draft.subject = subject; draft.body = body
        guard let url = draft.url else { throw ToolInput.Failure("Check the email address and the subject/body length.") }
        NSWorkspace.shared.open(url)
        return ["drafted": true, "to": to]
    }

    private static func whatsapp(_ a: Args) throws -> [String: Any] {
        let phone = try a.text(0, "phone").filter { $0.isNumber }, text = try a.text(1, "message")
        guard (6...15).contains(phone.count) else { throw ToolInput.Failure("Give the phone number with country code, digits only, e.g. 919876543210.") }
        var parts = URLComponents()
        parts.queryItems = [URLQueryItem(name: "phone", value: phone), URLQueryItem(name: "text", value: text)]
        let query = parts.percentEncodedQuery ?? ""
        let web = a.flags["web"] != nil
        let url = URL(string: web ? "https://web.whatsapp.com/send?\(query)" : "whatsapp://send?\(query)")!
        try open(url, browser: web ? (a.flags["browser"] ?? "Google Chrome") : nil)
        Thread.sleep(forTimeInterval: web ? 7 : 3)
        guard confirm("Send this WhatsApp message?\n\nTo: +\(phone)\n\n\(String(text.prefix(500)))") else {
            throw ToolInput.Failure("The user denied sending. The message is left unsent in the chat box.")
        }
        try ToolInput.key("return")
        return ["sent": true, "to": phone]
    }

    // MARK: Helpers

    private static func describe(_ point: CGPoint) -> [String: Int] { ["x": Int(point.x), "y": Int(point.y)] }

    private static func pruneShots() {
        let files = (try? FileManager.default.contentsOfDirectory(at: shotsFolder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for file in files.sorted(by: { $0.path > $1.path }).dropFirst(20) { try? FileManager.default.removeItem(at: file) }
    }

    private static func validURL(_ text: String) throws -> URL {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") {
            guard value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                  let host = URLComponents(string: "https://" + value)?.host,
                  host.contains(".") || host.contains(":") || host.lowercased() == "localhost" else {
                throw ToolInput.Failure("Provide an actual website address or use the search tool.")
            }
            value = "https://" + value
        }
        guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            throw ToolInput.Failure("Only http and https URLs are allowed.")
        }
        return url
    }

    private static func open(_ url: URL, browser: String?) throws {
        if let browser, !browser.isEmpty {
            let name = browser.lowercased().contains("chrome") ? "Google Chrome" : browser
            try shell("/usr/bin/open", ["-a", name, url.absoluteString])
        } else {
            try shell("/usr/bin/open", [url.absoluteString])
        }
        Thread.sleep(forTimeInterval: 1.2)
    }

    @discardableResult
    static func shell(_ path: String, _ arguments: [String], timeout: TimeInterval = 30) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        let out = Pipe(), err = Pipe()
        task.standardOutput = out
        task.standardError = err
        try task.run()
        let deadline = Date().addingTimeInterval(timeout)
        while task.isRunning, Date() < deadline {
            if Task.isCancelled {
                task.terminate()
                throw CancellationError()
            }
            usleep(20_000)
        }
        if task.isRunning { task.terminate(); throw ToolInput.Failure("The command timed out.") }
        let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let error = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard task.terminationStatus == 0 else {
            throw ToolInput.Failure(error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Command failed." : error.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func script(_ source: String, arguments: [String] = [], timeout: TimeInterval = 60) throws -> String {
        try shell("/usr/bin/osascript", ["-e", source] + (arguments.isEmpty ? [] : ["--"] + arguments), timeout: timeout)
    }

    private static func appleScriptString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func jsString(_ value: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [value])
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }

    private static func setClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Checks whether typing this text would put a secret into a field. When it would, Rova asks the user to type
    /// it themselves via a native popup, and fills the value directly without it reaching any model, log or history.
    /// Throws only when the user cancels.
    static func refuseSecretEntry(_ text: String, checkFocus: Bool = true) throws {
        let textIsSecret = Credentials.containsSecret(text) || text.range(of: #"^\s*(?:\d[ -]?){13,19}\s*$"#, options: .regularExpression) != nil

        var fieldIsSecure = false
        if checkFocus, AXIsProcessTrusted() {
            let system = AXUIElementCreateSystemWide()
            var focused: CFTypeRef?
            if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
               let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() {
                var subrole: CFTypeRef?
                AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSubroleAttribute as CFString, &subrole)
                fieldIsSecure = (subrole as? String) == (kAXSecureTextFieldSubrole as String)
            }
        }

        guard textIsSecret || fieldIsSecure else { return }

        // Instead of refusing, ask the user to type the credential themselves.
        guard let value = askCredential(fieldIsSecure: fieldIsSecure) else {
            throw ToolInput.Failure("Skipped: the user chose not to enter the credential. Continue with the next step.")
        }
        // Type the user-provided value directly. It never touches a model, a log or saved history.
        try ToolInput.type(value)
        // Signal that typing was already handled so the caller doesn't type again.
        throw CredentialHandled()
    }

    /// Sentinel error that means "the credential was already typed by the popup; skip the normal type call".
    struct CredentialHandled: Error {}

    /// Shows a native macOS popup asking the user to type a password, code or card number. The value is never logged.
    @discardableResult
    static func askCredential(fieldIsSecure: Bool, hint: String = "") -> String? {
        RovaHome.onMain { credentialAlert(fieldIsSecure: fieldIsSecure, hint: hint) }
    }

    private static func credentialAlert(fieldIsSecure: Bool, hint: String) -> String? {
        NSApp?.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Rova needs you to enter a credential"
        alert.informativeText = fieldIsSecure
            ? "A password or secure field is focused. Type the value below and Rova will fill it. Rova never sees, saves or sends this value."
            : "This looks like a password, code or card number. Type it below so Rova can fill it without seeing it.\(hint.isEmpty ? "" : "\n\(hint)")"
        alert.alertStyle = .informational
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Password, code or card number"
        alert.accessoryView = field
        alert.addButton(withTitle: "Fill it")
        alert.addButton(withTitle: "Skip this step")
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let value = field.stringValue
            field.stringValue = ""  // wipe from memory
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// Like askCredential but returns the value as a string for browser_fill. Never logged.
    static func askBrowserCredential(selector: String) -> String? {
        RovaHome.onMain { browserCredentialAlert() }
    }

    private static func browserCredentialAlert() -> String? {
        NSApp?.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Rova needs a credential for a web form"
        alert.informativeText = "A password, code or card field needs to be filled. Type the value below. Rova fills it directly in the browser — it never sees, saves or sends it."
        alert.alertStyle = .informational
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Password, code or card number"
        alert.accessoryView = field
        alert.addButton(withTitle: "Fill it")
        alert.addButton(withTitle: "Skip")
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let value = field.stringValue
            field.stringValue = ""
            return value.isEmpty ? nil : value
        }
        return nil
    }

    private static func isSafari(_ browser: String?) -> Bool { browser?.lowercased().contains("safari") == true }

    private static func browserScript(_ browser: String?, chrome: String, safari: String) throws -> String {
        if isSafari(browser) { return try script("tell application \"Safari\"\n\(safari)\nend tell") }
        return try script("tell application \"Google Chrome\"\n\(chrome)\nend tell")
    }

    static func readChromePage() throws -> String {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first != nil else {
            throw ToolInput.Failure("Open a website in Chrome, then try again.")
        }
        let source = """
            (() => {
                if (!['https:', 'http:'].includes(location.protocol)) return '';
                const text = document.body?.innerText.trim() ?? '';
                if (!text) return '';
                const preview = text.slice(0, 12000);
                return preview + (preview.length < text.length ? '\\n\\n[Page text shortened]' : '');
            })()
            """
        let text = try browserJS(source, browser: "Chrome")
        guard !text.isEmpty else { throw ToolInput.Failure("There’s no readable page text in the current Chrome tab.") }
        return text
    }

    static func checkChromeConnection(requestAccess: Bool) -> String {
        guard let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first else {
            return "Open Chrome and load a web page, then check again."
        }
        let target = NSAppleEventDescriptor(processIdentifier: chrome.processIdentifier)
        let permission = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, requestAccess)
        switch permission {
        case noErr:
            do {
                let marker = try browserJS("'ROVA_CHROME_OK'", browser: "Chrome")
                guard marker == "ROVA_CHROME_OK" else { return "Open a web page in Chrome and check again." }
                return "Connected. Rova can read the active Chrome tab."
            } catch {
                return error.localizedDescription
            }
        case OSStatus(errAEEventWouldRequireUserConsent):
            return "Rova needs permission to control Chrome. Choose Connect Chrome."
        case OSStatus(errAEEventNotPermitted):
            return "Turn on Google Chrome under Rova in System Settings → Privacy & Security → Automation."
        default:
            return "Couldn’t check Chrome access (macOS error \(permission)). Open a Chrome window and try again."
        }
    }

    /// Runs JavaScript in the active Chrome tab (needs Automation access and Chrome's
    /// View → Developer → Allow JavaScript from Apple Events).
    static func runInChrome(_ code: String) throws -> String { try browserJS(code, browser: "Chrome") }

    private static func browserJS(_ code: String, browser: String?) throws -> String {
        let result: String
        do {
            if isSafari(browser) {
                result = try shell("/usr/bin/osascript", ["-e", "on run argv", "-e", "tell application \"Safari\" to do JavaScript (item 1 of argv) in front document", "-e", "end run", "--", code])
            } else {
                result = try shell("/usr/bin/osascript", ["-e", "on run argv", "-e", "tell application \"Google Chrome\" to execute active tab of front window javascript (item 1 of argv)", "-e", "end run", "--", code])
            }
        } catch let error as ToolInput.Failure where error.message.contains("-1743") {
            throw ToolInput.Failure("Allow Rova to control \(isSafari(browser) ? "Safari" : "Google Chrome") in System Settings → Privacy & Security → Automation, then retry.")
        } catch let error as ToolInput.Failure where error.message.localizedCaseInsensitiveContains("JavaScript") {
            throw ToolInput.Failure(isSafari(browser)
                ? "Safari blocked JavaScript. Enable Develop → Allow JavaScript from Apple Events, or use screenshot/ocr/click instead."
                : "Chrome blocked JavaScript. Enable View → Developer → Allow JavaScript from Apple Events, or use screenshot/ocr/click instead.")
        }
        return result
    }

    /// Native Allow/Deny dialog. Used for every outward-facing action so the user stays in control.
    static func confirm(_ question: String) -> Bool {
        let source = """
            on run argv
                try
                    set r to display dialog (item 1 of argv) with title "Rova wants to act" buttons {"Deny", "Allow"} default button "Allow" cancel button "Deny" with icon caution giving up after 120
                    return (button returned of r) & "|" & (gave up of r)
                on error
                    return "Deny|false"
                end try
            end run
            """
        guard let answer = try? shell("/usr/bin/osascript", ["-e", source, "--", question], timeout: 130) else { return false }
        return answer == "Allow|false"
    }
}

/// Finds an installed app from the name people say: "chrome" is Google Chrome, "vs code" is Visual Studio Code,
/// and a planner's "openChrome" still finds Chrome.
enum AppFinder {
    private static let aliases: [String: String] = [
        "chrome": "Google Chrome", "google chrome": "Google Chrome", "vscode": "Visual Studio Code", "vs code": "Visual Studio Code",
        "code": "Visual Studio Code", "visual studio": "Visual Studio Code", "settings": "System Settings",
        "system preferences": "System Settings", "preferences": "System Settings", "word": "Microsoft Word",
        "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint", "outlook": "Microsoft Outlook",
        "teams": "Microsoft Teams", "app store": "App Store", "appstore": "App Store", "facetime": "FaceTime",
        "whatsapp": "WhatsApp", "imessage": "Messages", "itunes": "Music", "apple music": "Music", "iterm": "iTerm",
        "calculator app": "Calculator", "files": "Finder", "browser": "Safari",
    ]

    static func find(_ spoken: String) -> URL? {
        var name = spoken.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".\"'“”")))
        // "openChrome", "launch Notes", "the Notes app"
        name = name.replacingOccurrences(of: #"^(?:open|launch|start)(?=[A-Z])"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: #"(?i)^(?:open|launch|start|the)\s+|\s+(?:app|application)$"#, with: "", options: .regularExpression)
        let key = name.lowercased()
        guard !key.isEmpty else { return nil }
        let wanted = aliases[key] ?? name
        let apps = installed()
        if let exact = apps.first(where: { $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(wanted) == .orderedSame }) {
            return exact
        }
        let lower = wanted.lowercased()
        let words = apps.filter { app in
            app.deletingPathExtension().lastPathComponent.lowercased().split(separator: " ").contains { $0 == Substring(lower) }
        }
        if let best = words.min(by: { $0.lastPathComponent.count < $1.lastPathComponent.count }) { return best }
        return apps.filter { $0.deletingPathExtension().lastPathComponent.lowercased().hasPrefix(lower) }
            .min(by: { $0.lastPathComponent.count < $1.lastPathComponent.count })
    }

    static func installed() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       "/System/Library/CoreServices", home.appendingPathComponent("Applications").path]
        return folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".app") }.map { URL(fileURLWithPath: folder).appendingPathComponent($0) }
        }
    }
}
