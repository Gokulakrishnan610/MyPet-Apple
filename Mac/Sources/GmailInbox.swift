import AppKit

enum GmailInbox {
    private struct Page: Decodable {
        struct Row: Decodable {
            let sender: String
            let subject: String
            let date: String
        }
        let inbox: Bool
        let empty: Bool
        let rows: [Row]
    }

    @MainActor
    static func read(limit: Int) async throws -> String {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            throw RovaError("Install Google Chrome and sign in to Gmail there.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: chrome, configuration: configuration)
        let worker = Task.detached(priority: .userInitiated) { () async throws -> String in
            try Task.checkCancellation()
            let tabID = try chromeScript(prepareTab, timeout: 30)
            let javascript = extractor(limit: limit)
            for _ in 0..<12 {
                try Task.checkCancellation()
                let output = try chromeScript(readTab, arguments: [tabID, javascript], timeout: 5)
                if let page = try? JSONDecoder().decode(Page.self, from: Data(output.utf8)), page.inbox {
                    if page.empty { return "The current Gmail inbox view is empty." }
                    if !page.rows.isEmpty {
                        let items = page.rows.enumerated().map { index, row in
                            let date = row.date.isEmpty ? "" : " · \(row.date)"
                            return "\(index + 1). \(row.sender) · \(row.subject)\(date)"
                        }
                        return (["Top \(items.count) conversations in your current Gmail inbox view"] + items).joined(separator: "\n")
                    }
                }
                try await Task.sleep(for: .milliseconds(500))
            }
            throw RovaError("I opened Gmail but couldn’t read the inbox rows. Sign in to the right Gmail account in Chrome, open Inbox, and retry.")
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func chromeScript(_ source: String, arguments: [String] = [], timeout: TimeInterval) throws -> String {
        do {
            return try RovaTools.script(source, arguments: arguments, timeout: timeout)
        } catch {
            let details = error.localizedDescription
            if details.contains("-1743") {
                throw RovaError("Allow Rova to control Google Chrome in System Settings → Privacy & Security → Automation, then retry.")
            }
            if details.localizedCaseInsensitiveContains("JavaScript") {
                throw RovaError("In Chrome, enable View → Developer → Allow JavaScript from Apple Events, then retry.")
            }
            throw error
        }
    }

    // Keep the active Gmail account if the front tab is already on Gmail.
    private static let prepareTab = """
    tell application "Google Chrome"
        if (count of windows) is 0 then make new window
        set w to front window
        set t to active tab of w
        set currentURL to URL of t
        if currentURL is missing value then set currentURL to ""
        set inboxURL to "https://mail.google.com/mail/#inbox"
        if currentURL starts with "https://mail.google.com/mail/" then
            if currentURL contains "#" then
                set hashOffset to offset of "#" in currentURL
                set inboxURL to (text 1 thru hashOffset of currentURL) & "inbox"
            else
                set inboxURL to currentURL & "#inbox"
            end if
            if currentURL does not end with "#inbox" then set URL of t to inboxURL
        else
            set t to make new tab at end of tabs of w with properties {URL:inboxURL}
            set active tab index of w to (count of tabs of w)
        end if
        return (id of t) as text
    end tell
    """

    private static let readTab = """
    on run argv
        set targetID to (item 1 of argv) as integer
        set jsCode to item 2 of argv
        tell application "Google Chrome"
            repeat with w in windows
                repeat with t in tabs of w
                    if (id of t) is targetID then
                        if (URL of t) starts with "https://mail.google.com/mail/" then
                            return execute t javascript jsCode
                        end if
                        return ""
                    end if
                end repeat
            end repeat
            error "The Gmail tab was closed."
        end tell
    end run
    """

    static func extractor(limit: Int) -> String {
        """
        (() => {
          const inbox = location.origin === 'https://mail.google.com' && location.hash === '#inbox';
          if (!inbox) return JSON.stringify({inbox, empty: false, rows: []});
          const main = document.querySelector('[role=main]');
          const text = (node, max) => (node?.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, max);
          const rows = [];
          for (const row of main?.querySelectorAll('tr.zA, [role=row].zA') || []) {
            if (!row.getClientRects().length) continue;
            const subjectNode = row.querySelector('.bog');
            const senderNode = row.querySelector('.yW');
            if (!subjectNode || !senderNode) continue;
            const dateNode = row.querySelector('.xW [title]') || row.querySelector('.xW');
            rows.push({
              sender: text(senderNode, 65) || '(unknown sender)',
              subject: text(subjectNode, 120) || '(no subject)',
              date: (dateNode?.getAttribute('title') || text(dateNode, 35)).slice(0, 35)
            });
            if (rows.length >= \(min(10, max(1, limit)))) break;
          }
          const empty = !rows.length && /no conversations in (?:your |this )?inbox/i.test(main?.innerText || '');
          return JSON.stringify({inbox, empty, rows});
        })()
        """
    }
}
