import AppKit
import Carbon.HIToolbox
import SwiftUI

@main
@MainActor
enum Rova {
    static func main() {
        // `Rova tool <name> …` runs the headless tool layer used by the agent brain.
        if CommandLine.arguments.dropFirst().first == "tool" {
            exit(RovaTools.run(Array(CommandLine.arguments.dropFirst(2))))
        }
        let app = NSApplication.shared
        let delegate = RovaApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class RovaApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let assistant = Assistant()
    private let companion = MacCompanion()
    private var companionWindow: NSWindow?
    private let automation = AutomationRunner()
    private lazy var actions = QuickActions()
    private var status: NSStatusItem!
    private var petItem: NSMenuItem!
    private var wakeItem: NSMenuItem!
    private var panel: NSPanel?
    private var dailyTimer: Task<Void, Never>?
    private var chat: NSWindow?
    private var studio: NSWindow?
    private var dragAnchor: NSPoint?
    private let hotkey = GlobalHotkey()

    func applicationDidFinishLaunching(_ notification: Notification) {
        RenameMigration.run()
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(clearCompanionSnapshot(_:)),
                                  name: NSWorkspace.screensDidSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(clearCompanionSnapshot(_:)),
                                  name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        installKeyboardMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Rova")
        status.button?.toolTip = "Rova"
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(item("Open Rova   (⌥Space)", action: #selector(openChat), key: ""))
        menu.addItem(item("Automation Studio…", action: #selector(openAutomation), key: ""))
        menu.addItem(item("Dictate in Rova", action: #selector(dictate), key: ""))
        wakeItem = item("Listen for “Hey Rova”", action: #selector(toggleWake), key: "")
        menu.addItem(wakeItem)
        petItem = item("Show Pet", action: #selector(togglePet), key: "")
        menu.addItem(petItem)
        menu.addItem(item("Settings…", action: #selector(settings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Stop Activity", action: #selector(stop), key: ""))
        menu.addItem(item("Quit Rova", action: #selector(quit), key: "q"))
        menu.insertItem(item("Computer Connection…", action: #selector(openCompanion), key: ""), at: 2)
        status.menu = menu
        assistant.onWake = { [weak self] in self?.openChat() }
        assistant.onWakeRequest = { [weak self] in self?.submit() }
        assistant.startWakeListener()
        AgentCursor.shared.start()
        hotkey.register { [weak self] in self?.openChat() }
        hotkey.register(id: 2, modifiers: UInt32(optionKey | shiftKey)) { [weak self] in self?.explainScreen() }
        NSApp.servicesProvider = self
        Permissions.recordDiagnosis()
        NSUpdateDynamicServices()
        if assistant.petVisible { setPetVisible(true) }
    }

    private func installKeyboardMenu() {
        let menu = NSMenu()
        let app = NSMenuItem()
        app.submenu = NSMenu(title: "Rova")
        app.submenu?.addItem(item("Quit Rova", action: #selector(quit), key: "q"))
        menu.addItem(app)

        let edit = NSMenuItem()
        let commands = NSMenu(title: "Edit")
        for (title, selector, key) in [
            ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"),
            ("Select All", "selectAll:", "a"), ("Undo", "undo:", "z")
        ] {
            commands.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        edit.submenu = commands
        menu.addItem(edit)
        NSApp.mainMenu = menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        companion.stop()
        automation.stop()
        hotkey.unregister()
        if studio != nil { actions.browser.stop() }
        assistant.shutdown()
    }

    private func item(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func openChat() {
        if chat == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Rova"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.minSize = NSSize(width: 430, height: 520)
            window.isReleasedWhenClosed = false
            // Frosted-glass backdrop: the desktop shows through, SwiftUI draws the tinted layers on top.
            let glass = NSVisualEffectView()
            glass.material = .underWindowBackground
            glass.blendingMode = .behindWindow
            glass.state = .active
            let hosting = NSHostingView(rootView: ChatView(assistant: assistant,
                openAutomation: { [weak self] in self?.openAutomation() },
                submit: { [weak self] in self?.submit() },
                setPetVisible: { [weak self] in self?.setPetVisible($0) }))
            hosting.translatesAutoresizingMaskIntoConstraints = false
            hosting.layer?.backgroundColor = .clear
            glass.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: glass.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            ])
            window.contentView = glass
            window.center()
            chat = window
        }
        NSApp.activate(ignoringOtherApps: true)
        chat?.makeKeyAndOrderFront(nil)
    }

    /// ⌥⇧Space: reads the window that was in front and explains it, without Rova covering it first.
    private func explainScreen() {
        assistant.ask("What's on my screen?", run: false)
        assistant.requestSend()
    }

    /// Services menu → "Ask Rova": selected text, or files, from any app.
    @objc func askRova(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let file = files.first {
            openChat()
            if DocumentQA.readable.contains(file.pathExtension.lowercased()) || ["png", "jpg", "jpeg", "heic", "webp"].contains(file.pathExtension.lowercased()) {
                assistant.attachment = file
                assistant.draft = ""
            } else {
                assistant.draft = "Tell me about \(file.path)"
            }
            return
        }
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        openChat()
        assistant.draft = "About this:\n\"\"\"\n\(text.prefix(6_000))\n\"\"\"\n"
    }

    @objc private func clearCompanionSnapshot(_ notification: Notification) {
        companion.clearSnapshot()
    }

    @objc private func openCompanion() {
        companion.models = assistant.models
        companion.automate = assistant.companionAgent
        if companionWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 680),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Rova Computer Connection"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: MacCompanionView(companion: companion, chat: assistant.companionChat))
            window.center()
            companionWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        companionWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openAutomation() {
        if studio == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 585),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Rova Automation Studio"
            window.minSize = NSSize(width: 630, height: 540)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: AutomationView(runner: automation, actions: actions))
            window.center()
            studio = window
        }
        NSApp.activate(ignoringOtherApps: true)
        studio?.makeKeyAndOrderFront(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        wakeItem.state = assistant.wakeEnabled ? .on : .off
        wakeItem.title = assistant.wakeEnabled ? "Stop Listening for “Hey Rova”" : "Listen for “Hey Rova”"
    }

    @objc private func toggleWake() {
        if !assistant.wakeEnabled { openChat() }
        assistant.setWakeEnabled(!assistant.wakeEnabled)
    }

    private func submit() {
        guard assistant.attachment == nil, let action = QuickAction.parse(assistant.draft) else {
            assistant.requestSend()
            return
        }
        if !assistant.busy && !assistant.listening && !assistant.transcribing { assistant.notePetWorkStarted() }
        switch action {
        case .recentGmail(let count):
            assistant.showRecentGmail(count)
        case .openChrome:
            openApp(named: "Google Chrome", bundleID: "com.google.Chrome")
        case .openWebsite(let website):
            openApp(named: "Google Chrome", bundleID: "com.google.Chrome", page: (website.url, website.rawValue))
        case .readChromePage:
            assistant.showChromePage()
        case .youtube(let query):
            assistant.playYouTube(query)
        case .openApp(let app):
            openApp(named: app.rawValue, bundleID: app.bundleIdentifier)
        case .mail(let draft):
            assistant.mailDraft = draft
            assistant.draft = ""
        case .timer(let seconds):
            startTimer(seconds)
        case .cancelTimer:
            let reply = dailyTimer == nil ? "There’s no active timer." : "Timer canceled."
            dailyTimer?.cancel()
            dailyTimer = nil
            replyToCommand(reply)
        case .cursor(let app, let label, let press):
            prepareCursor(app: app, label: label, press: press)
        case .help:
            replyToCommand("""
                Try “Search Hostinger”, “Open Calendar”, “Open Reminders”, “Open Notes”, “Open Calculator”, “Open Safari”, or “Open Mail”.
                Say “Set a timer for 5 minutes” or “Cancel timer”.
                Say “Open Gmail”, “Open Hostinger”, or “Open Google Analytics” to open the site in Chrome.
                Say “Read the current Chrome tab” to show page text locally, or “Show my 10 recent emails” for Gmail inbox rows.
                Say “Compose email” to prepare a message and send it from your mail app.
                Ask Local or Claude to find a property and open its reports in Google Analytics.
                Say “Move cursor to button 7 in Calculator” or “Click button 7 in Calculator” to review a desktop action.
                Say “Check website http://localhost:3000 for Dashboard” to prepare a browser check.
                Say “Use Claude Code to run the tests” or “Use Codex to review this project” to prepare a coding task.
                """)
        case .google(let query):
            let opensChrome = assistant.draft.range(of: #"(?i)\bopen\s+(?:the\s+)?(?:google\s+)?chrome\b"#,
                                                   options: .regularExpression) != nil
            let asksForDetails = query.range(of: #"(?i)\b(?:and|then)\s+(?:find|read|summari[sz]e|check|verify|tell me)\b"#,
                                             options: .regularExpression) != nil
            if !assistant.usesClaude && (!opensChrome || asksForDetails) {
                assistant.researchWeb(query)
                return
            }
            guard let url = QuickAction.googleURL(query) else {
                assistant.error = "Keep the search query under 2,000 UTF-8 bytes."
                return
            }
            openApp(named: "Google Chrome", bundleID: "com.google.Chrome", page: (url, "Google search results"))
        case .browser, .coding:
            prepare(action)
            assistant.draft = ""
        }
    }

    private func openApp(named name: String, bundleID: String, page: (url: URL, title: String)? = nil) {
        guard !assistant.busy else { return }
        assistant.messages.append(Message(role: "user", content: assistant.draft))
        assistant.draft = ""
        assistant.error = nil
        assistant.busy = true
        assistant.activity = "Opening \(page?.title ?? name)…"

        Task {
            let reply: String
            do {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                    throw RovaError("\(name) isn’t installed or macOS can’t find it.")
                }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                if let page {
                    _ = try await NSWorkspace.shared.open([page.url], withApplicationAt: url, configuration: configuration)
                    reply = "Opened \(page.title) in \(name)."
                } else {
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                    reply = "Opened \(name)."
                }
            } catch {
                reply = "Couldn’t open \(name). \(error.localizedDescription)"
            }
            assistant.messages.append(Message(role: "assistant", content: reply))
            assistant.activity = "Ready"
            assistant.busy = false
            assistant.save()
            assistant.speakReplyIfNeeded()
        }
    }

    private func replyToCommand(_ reply: String) {
        guard !assistant.busy else { return }
        assistant.messages.append(Message(role: "user", content: assistant.draft))
        assistant.messages.append(Message(role: "assistant", content: reply))
        assistant.draft = ""
        assistant.error = nil
        assistant.save()
        assistant.speakReplyIfNeeded()
    }

    private func startTimer(_ seconds: Int) {
        guard (1...86_400).contains(seconds) else {
            replyToCommand("Choose a timer between 1 second and 24 hours.")
            return
        }
        guard dailyTimer == nil else {
            replyToCommand("A timer is already running. Say “Cancel timer” to clear it.")
            return
        }
        dailyTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self else { return }
            dailyTimer = nil
            openChat()
            assistant.timerFinished = true
            NSSound.beep()
        }
        let duration = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
        replyToCommand("Timer set for \(duration).")
    }

    private func prepareCursor(app: DailyApp, label: String, press: Bool) {
        do {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier)?
                .standardizedFileURL.resolvingSymlinksInPath()
            let rows = [["action": "openApp"], ["action": press ? "pressButton" : "movePointer", "value": label]]
            let data = try JSONEncoder().encode(rows)
            actions.workflowReview = try AutomationPlan(String(decoding: data, as: UTF8.self), file: nil, app: url)
            actions.tab = .workflows
            assistant.draft = ""
            openAutomation()
        } catch {
            assistant.error = error.localizedDescription
        }
    }

    private func prepare(_ action: QuickAction) {
        switch action {
        case .browser(let instruction):
            let parts = instruction.components(separatedBy: " for ")
            actions.url = parts[0]
            actions.expected = parts.dropFirst().joined(separator: " for ")
            actions.browserDraftID = UUID()
            actions.tab = .browser
        case .coding(let cli, let prompt):
            actions.cli = cli
            actions.codingPrompt = prompt
            actions.tab = .coding
        default:
            return
        }
        openAutomation()
    }

    @objc private func settings() { openChat(); assistant.showSettings = true }
    @objc private func dictate() { openChat(); assistant.toggleDictation() }
    @objc private func stop() {
        assistant.stop()
        automation.stop()
        AgentCursor.shared.stop()
        if studio != nil { actions.browser.stop() }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func togglePet() { setPetVisible(!assistant.petVisible) }

    private func setPetVisible(_ visible: Bool) {
        assistant.petVisible = visible
        if !visible {
            panel?.orderOut(nil)
            petItem.title = "Show Pet"
            return
        }
        if panel == nil {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 600)
            let saved = UserDefaults.standard.string(forKey: "petFrame").map(NSRectFromString)
            let size = NSSize(width: 154, height: 147)
            let fallback = NSRect(origin: NSPoint(x: screen.maxX - size.width - 18, y: screen.minY + 50), size: size)
            let frame = saved.flatMap { rect in
                guard let bounds = NSScreen.screens.first(where: { $0.visibleFrame.contains(rect) })?.visibleFrame
                else { return nil }
                let x = min(max(rect.midX - size.width / 2, bounds.minX), bounds.maxX - size.width)
                let y = min(max(rect.minY, bounds.minY), bounds.maxY - size.height)
                return NSRect(origin: NSPoint(x: x, y: y), size: size)
            } ?? fallback
            let new = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
            new.isOpaque = false
            new.backgroundColor = .clear
            new.hasShadow = false
            new.hidesOnDeactivate = false
            new.level = .floating
            new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            new.contentView = NSHostingView(rootView: DesktopPet(assistant: assistant, automation: automation,
                openChat: { [weak self] in self?.openChat() },
                dictate: { [weak self] in self?.dictate() },
                openAutomation: { [weak self] in self?.openAutomation() },
                hide: { [weak self] in self?.togglePet() },
                move: { [weak self] in self?.movePet(ended: $0) }))
            panel = new
        }
        panel?.orderFrontRegardless()
        petItem.title = "Hide Pet"
    }

    private func movePet(ended: Bool) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if dragAnchor == nil {
            dragAnchor = NSPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        }
        guard let anchor = dragAnchor else { return }
        var origin = NSPoint(x: mouse.x - anchor.x, y: mouse.y - anchor.y)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX), screen.maxX - panel.frame.width)
            origin.y = min(max(origin.y, screen.minY), screen.maxY - panel.frame.height)
        }
        panel.setFrameOrigin(origin)
        if ended {
            dragAnchor = nil
            UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "petFrame")
        }
    }
}
