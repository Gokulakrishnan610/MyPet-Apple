import AppKit
import ApplicationServices
import Combine

struct AutomationPlan {
    enum Step {
        case checkJSON, checkSwift, containsText(String), openApp, assertButton(String), movePointer(String), pressButton(String)

        var title: String {
            switch self {
            case .checkJSON: return "Validate JSON syntax"
            case .checkSwift: return "Check Swift syntax with swiftc"
            case .containsText(let value): return "Assert file contains “\(value)”"
            case .openApp: return "Open selected app"
            case .assertButton(let label): return "Assert button “\(label)” exists"
            case .movePointer(let label): return "Move pointer to “\(label)”"
            case .pressButton(let label): return "Press button “\(label)”"
            }
        }

        var usesFile: Bool {
            switch self { case .checkJSON, .checkSwift, .containsText: return true; default: return false }
        }

        var usesAccessibility: Bool {
            switch self { case .assertButton, .movePointer, .pressButton: return true; default: return false }
        }
    }

    static let example = """
    [
      { "action": "checkJSON" },
      { "action": "containsText", "value": "primary" }
    ]
    """

    let steps: [Step]
    let file: URL?
    let app: URL?
    let appIdentifier: String?

    init(_ source: String, file: URL?, app: URL?) throws {
        guard source.utf8.count <= 8_192,
              let rows = (try? JSONSerialization.jsonObject(with: Data(source.utf8))) as? [[String: String]],
              (1...12).contains(rows.count) else {
            throw NovaError("Enter a JSON array with 1–12 steps and string fields only.")
        }
        let steps: [Step] = try rows.enumerated().map { index, row in
            let value = row["value"] ?? ""
            let validValue = !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && value.count <= 120 && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            switch (row["action"], row.count) {
            case ("checkJSON", 1): return .checkJSON
            case ("checkSwift", 1): return .checkSwift
            case ("openApp", 1): return .openApp
            case ("containsText", 2) where validValue: return .containsText(value)
            case ("assertButton", 2) where validValue: return .assertButton(value)
            case ("movePointer", 2) where validValue: return .movePointer(value)
            case ("pressButton", 2) where validValue: return .pressButton(value)
            default: throw NovaError("Step \(index + 1) has an unsupported action or field.")
            }
        }

        var launched = false
        for step in steps {
            if case .openApp = step { launched = true }
            if step.usesAccessibility && !launched {
                throw NovaError("Place openApp before any desktop button step.")
            }
        }
        let needsFile = steps.contains(where: \.usesFile)
        if needsFile && file == nil { throw NovaError("Choose the file to test.") }

        var identifier: String?
        if launched {
            guard let app, let bundle = Bundle(url: app), let id = bundle.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier else {
                throw NovaError("Choose an installed application other than NOVA.")
            }
            identifier = id
        }
        self.steps = steps
        self.file = needsFile ? file : nil
        self.app = launched ? app : nil
        self.appIdentifier = identifier
    }
}

@MainActor
final class AutomationRunner: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var events: [String] = []
    @Published private(set) var status = "Ready"
    private var task: Task<Void, Never>?
    private let syntax = SwiftSyntax()

    func start(_ plan: AutomationPlan) {
        guard task == nil else { return }
        events = []
        if plan.steps.contains(where: \.usesAccessibility) && !AXIsProcessTrusted() {
            status = "Accessibility permission required"
            events = ["Enable Accessibility for NOVA before starting desktop button steps."]
            return
        }
        running = true
        status = "Running"
        task = Task {
            defer { running = false; task = nil }
            do {
                try await execute(plan)
                status = "Passed"
            } catch is CancellationError {
                status = "Stopped"
            } catch {
                status = "Failed"
                events.append(error.localizedDescription)
            }
        }
    }

    func stop() {
        if running { status = "Stopping" }
        task?.cancel()
        syntax.stop()
    }

    private func execute(_ plan: AutomationPlan) async throws {
        try Task.checkCancellation()
        let data = try plan.file.map(Self.readTestFile)
        var target: NSRunningApplication?
        for (index, step) in plan.steps.enumerated() {
            try Task.checkCancellation()
            switch step {
            case .checkJSON:
                guard let data, (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else {
                    throw NovaError("Step \(index + 1): the selected file is not valid JSON.")
                }
            case .checkSwift:
                guard let data else { throw NovaError("Choose a Swift source file.") }
                try await syntax.check(data)
            case .containsText(let value):
                guard let data, let text = String(data: data, encoding: .utf8), text.contains(value) else {
                    throw NovaError("Step \(index + 1): expected text was not found in the UTF-8 file.")
                }
            case .openApp:
                guard let app = plan.app, Bundle(url: app)?.bundleIdentifier == plan.appIdentifier else {
                    throw NovaError("The selected application changed after review.")
                }
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                let runningApp = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
                guard runningApp.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path == app.path,
                      runningApp.bundleIdentifier == plan.appIdentifier else {
                    throw NovaError("macOS opened a different copy of the selected application.")
                }
                target = runningApp
            case .assertButton(let label), .movePointer(let label), .pressButton(let label):
                guard let target, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
                    throw NovaError("The selected app must stay in the foreground during desktop steps.")
                }
                let app = AXUIElementCreateApplication(target.processIdentifier)
                AXUIElementSetMessagingTimeout(app, 0.15)
                let (window, button) = try await findButton(label, in: app)
                try Task.checkCancellation()
                guard AXIsProcessTrusted(),
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
                    throw NovaError("Desktop permission or focus changed before the action.")
                }
                guard let currentWindow = attribute(app, kAXFocusedWindowAttribute),
                      CFEqual(currentWindow, window) else {
                    throw NovaError("The focused window changed before the action.")
                }
                if case .movePointer = step { try movePointer(to: button) }
                if case .pressButton = step {
                    guard attribute(button, kAXEnabledAttribute) as? Bool == true,
                          AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                        throw NovaError("The selected button could not be pressed.")
                    }
                }
            }
            events.append("\(index + 1). \(step.title) · passed")
            switch step {
            case .openApp: try await Task.sleep(for: .milliseconds(500))
            case .pressButton: try await Task.sleep(for: .milliseconds(250))
            default: await Task.yield()
            }
        }
        try Task.checkCancellation()
    }

    private static func readTestFile(_ url: URL) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NovaError("Could not open the selected test file.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var metadata = stat()
        let limit = 1_048_576
        guard fstat(fd, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG,
              metadata.st_size <= limit,
              let data = try handle.read(upToCount: limit + 1), data.count <= limit else {
            throw NovaError("Choose a regular test file no larger than 1 MiB.")
        }
        return data
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func findButton(_ label: String, in app: AXUIElement) async throws -> (CFTypeRef, AXUIElement) {
        guard let focused = attribute(app, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            throw NovaError("The selected app has no focused accessible window.")
        }
        var queue = [focused as! AXUIElement]
        var matches: [AXUIElement] = []
        var visited: Set<AXUIElement> = []
        let deadline = ContinuousClock.now + .seconds(3)
        while let element = queue.popLast() {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline, visited.count < 250 else {
                throw NovaError("The accessible window was too large or slow to match safely.")
            }
            guard visited.insert(element).inserted else { continue }
            if attribute(element, kAXRoleAttribute) as? String == kAXButtonRole,
               [kAXTitleAttribute, kAXDescriptionAttribute].contains(where: {
                   attribute(element, $0) as? String == label
               }) {
                matches.append(element)
                if matches.count > 1 { throw NovaError("More than one button matched “\(label)”.") }
            }
            let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            guard queue.count + children.count <= 500 else {
                throw NovaError("The accessible window has too many controls to match safely.")
            }
            queue.append(contentsOf: children)
            await Task.yield()
        }
        guard let match = matches.first else { throw NovaError("No button matched “\(label)” in the focused window.") }
        return (focused, match)
    }

    private func movePointer(to button: AXUIElement) throws {
        guard let position = attribute(button, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(button, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else {
            throw NovaError("The button has no visible position.")
        }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0 else {
            throw NovaError("The button bounds are invalid.")
        }
        let center = CGPoint(x: point.x + dimensions.width / 2, y: point.y + dimensions.height / 2)
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(center, 0, nil, &count) == .success, count > 0,
              CGWarpMouseCursorPosition(center) == .success else {
            throw NovaError("The button is outside the visible displays.")
        }
    }
}
