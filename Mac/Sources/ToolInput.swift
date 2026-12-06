import AppKit
import ApplicationServices
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Low-level Mac control used by the `rovactl` tool layer: pointer, keyboard, screen capture, OCR and accessibility.
/// Everything here is synchronous so it can run in the headless `Rova tool …` process.
enum ToolInput {
    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    // MARK: Permissions

    static var accessibilityGranted: Bool { AXIsProcessTrusted() }
    static var screenGranted: Bool { CGPreflightScreenCaptureAccess() }

    static func requireAccessibility() throws {
        guard AXIsProcessTrusted() else {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
            throw Failure("Accessibility access is off. Ask the user to enable Rova in System Settings → Privacy & Security → Accessibility, then retry.")
        }
    }

    static func requireScreen() throws {
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            throw Failure("Screen Recording access is off. Ask the user to enable Rova in System Settings → Privacy & Security → Screen Recording, then retry.")
        }
    }

    // MARK: Screen geometry

    static var screenSize: CGSize { CGDisplayBounds(CGMainDisplayID()).size }
    static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    static func clamp(_ point: CGPoint) -> CGPoint {
        let size = screenSize
        return CGPoint(x: min(max(point.x, 0), size.width - 1), y: min(max(point.y, 0), size.height - 1))
    }

    /// Tells the Rova app to animate its on-screen cursor overlay.
    static func announce(_ point: CGPoint, _ label: String) {
        DistributedNotificationCenter.default().postNotificationName(
            .init("local.rova.cursor"), object: nil,
            userInfo: ["x": Double(point.x), "y": Double(point.y), "label": label],
            deliverImmediately: true)
    }

    // MARK: Pointer

    private static let source = CGEventSource(stateID: .hidSystemState)

    static func move(to target: CGPoint, label: String = "") throws {
        try requireAccessibility()
        let end = clamp(target)
        announce(end, label)
        let start = pointer
        let steps = max(8, min(40, Int(hypot(end.x - start.x, end.y - start.y) / 25)))
        for step in 1...steps {
            let t = Double(step) / Double(steps)
            let ease = t * t * (3 - 2 * t)
            let point = CGPoint(x: start.x + (end.x - start.x) * ease, y: start.y + (end.y - start.y) * ease)
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            usleep(7_000)
        }
        usleep(60_000)
    }

    static func click(at target: CGPoint, right: Bool = false, count: Int = 1, label: String = "click") throws {
        try move(to: target, label: label)
        let point = clamp(target)
        let down: CGEventType = right ? .rightMouseDown : .leftMouseDown
        let up: CGEventType = right ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = right ? .right : .left
        for index in 1...max(1, count) {
            for type in [down, up] {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                event?.post(tap: .cghidEventTap)
                usleep(35_000)
            }
        }
    }

    static func drag(from start: CGPoint, to end: CGPoint) throws {
        try move(to: start, label: "drag")
        let a = clamp(start), b = clamp(end)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: a, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(80_000)
        announce(b, "drop")
        for step in 1...24 {
            let t = Double(step) / 24
            let point = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            usleep(12_000)
        }
        CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: b, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    /// `dy` > 0 scrolls the content down (like pressing the Page Down direction); `dx` > 0 scrolls right.
    static func scroll(dx: Int, dy: Int) throws {
        try requireAccessibility()
        var remainingX = dx, remainingY = dy
        while remainingX != 0 || remainingY != 0 {
            let stepY = max(-120, min(120, remainingY)), stepX = max(-120, min(120, remainingX))
            let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                wheel1: Int32(-stepY), wheel2: Int32(-stepX), wheel3: 0)
            event?.post(tap: .cghidEventTap)
            remainingY -= stepY
            remainingX -= stepX
            usleep(16_000)
        }
    }

    // MARK: Keyboard

    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111,
    ]

    /// Presses a combo such as `cmd+l`, `return`, or `cmd+shift+4`.
    static func key(_ combo: String) throws {
        try requireAccessibility()
        var flags: CGEventFlags = []
        var name = ""
        for part in combo.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init) {
            switch part {
            case "cmd", "command", "super": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "": name = "+"
            default: name = part
            }
        }
        guard let code = keyCodes[name] else { throw Failure("Unknown key “\(name)”.") }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        usleep(60_000)
    }

    static func type(_ text: String) throws {
        try requireAccessibility()
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").enumerated() {
            if line.offset > 0 { try key("return") }
            let units = Array(line.element.utf16)
            var index = 0
            while index < units.count {
                let chunk = Array(units[index..<min(index + 16, units.count)])
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                    event?.post(tap: .cghidEventTap)
                }
                index += chunk.count
                usleep(25_000)
            }
        }
        usleep(60_000)
    }

    // MARK: Screen capture and OCR

    /// Captures the main display scaled to logical points, so image pixels equal click coordinates.
    static func captureImage() throws -> CGImage {
        try requireScreen()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("rova-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: temp) }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-t", "png", "-D", "1", temp.path]
        try task.run()
        task.waitUntilExit()
        guard let source = CGImageSourceCreateWithURL(temp as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw Failure("Screen capture failed. Check Screen Recording access for Rova.")
        }
        return image
    }

    static func screenshot(to path: String) throws -> [String: Any] {
        let image = try captureImage()
        let size = screenSize
        let width = Int(size.width), height = Int(size.height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw Failure("Could not scale the screenshot.")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { throw Failure("Could not scale the screenshot.") }
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure("Could not write the screenshot.")
        }
        CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure("Could not write the screenshot.") }
        let pointer = pointer
        return ["path": path, "width": width, "height": height,
                "note": "Image pixels equal screen points. Click coordinates are (x, y) from the top-left.",
                "pointer": ["x": Int(pointer.x), "y": Int(pointer.y)]]
    }

    struct TextHit { let text: String; let x: Int; let y: Int; let width: Int; let height: Int }

    static func recognizeText() throws -> [TextHit] {
        let image = try captureImage()
        let size = screenSize
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return TextHit(text: candidate.string,
                           x: Int((box.midX) * size.width), y: Int((1 - box.midY) * size.height),
                           width: Int(box.width * size.width), height: Int(box.height * size.height))
        }
    }

    // MARK: Accessibility

    struct UIElement {
        let role: String, label: String, x: Int, y: Int, width: Int, height: Int
        let element: AXUIElement
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func url(of item: UIElement) -> URL? {
        let value = attribute(item.element, kAXURLAttribute)
        if let url = value as? URL { return url }
        return (value as? String).flatMap(URL.init(string:))
    }

    private static let interactive: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXComboBox", "AXSlider", "AXTab", "AXDisclosureTriangle",
        "AXSearchField", "AXSwitch", "AXStaticText", "AXHeading", "AXWebArea", "AXImage", "AXCell", "AXRow",
    ]

    static func frontmostApp() -> NSRunningApplication? {
        NSWorkspace.shared.frontmostApplication
    }

    /// Flattens text and controls from an app's current window and menu bar.
    static func uiElements(maxCount: Int = 220, includeText: Bool = true, appName: String? = nil) throws -> (app: String, items: [UIElement]) {
        try requireAccessibility()
        let app: NSRunningApplication
        if let appName {
            let matches = NSWorkspace.shared.runningApplications.filter {
                $0.localizedName?.caseInsensitiveCompare(appName) == .orderedSame || $0.bundleIdentifier == appName
            }
            guard matches.count == 1, let match = matches.first else {
                throw Failure("Couldn’t identify a single running app named “\(appName)”. Use `rovactl apps` to check its name or bundle identifier.")
            }
            app = match
        } else {
            guard let current = frontmostApp() else { throw Failure("No frontmost application.") }
            app = current
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        // Chromium and Electron only build their accessibility tree when asked.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        var starts: [AXUIElement] = []
        if let window = attribute(root, kAXFocusedWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() {
            starts.append(window as! AXUIElement)
        } else if let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement], let first = windows.first {
            starts.append(first)
        }
        if let bar = attribute(root, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() {
            starts.append(bar as! AXUIElement)
        }

        var items: [UIElement] = []
        var visited = 0
        let deadline = Date().addingTimeInterval(4)
        var queue = starts
        var seen = Set<AXUIElement>()
        while !queue.isEmpty, items.count < maxCount, visited < 3_000, Date() < deadline {
            let element = queue.removeFirst()
            guard seen.insert(element).inserted else { continue }
            visited += 1
            let role = attribute(element, kAXRoleAttribute) as? String ?? ""
            if interactive.contains(role), includeText || role != "AXStaticText" {
                var fields = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute]
                if attribute(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole {
                    fields.insert(kAXValueAttribute, at: 2)
                }
                let label = fields
                    .compactMap { attribute(element, $0 as String) as? String }
                    .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
                if let frame = frame(of: element), frame.width > 1, frame.height > 1,
                   !(label.isEmpty && ["AXStaticText", "AXImage", "AXCell", "AXRow"].contains(role)),
                   CGRect(origin: .zero, size: screenSize).intersects(frame) {
                    items.append(UIElement(role: role.replacingOccurrences(of: "AX", with: ""),
                                           label: String(label.prefix(90)).replacingOccurrences(of: "\n", with: " "),
                                           x: Int(frame.midX), y: Int(frame.midY),
                                           width: Int(frame.width), height: Int(frame.height), element: element))
                }
            }
            queue.append(contentsOf: attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
        }
        return (app.localizedName ?? "App", items)
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    static func press(label: String, index: Int?, appName: String? = nil) throws -> UIElement {
        let (app, items) = try uiElements(maxCount: 600, includeText: false, appName: appName)
        let wanted = label.lowercased()
        let exact = items.filter { $0.label.lowercased() == wanted }
        let partial = items.filter { $0.label.lowercased().contains(wanted) }
        let matches = exact.isEmpty ? partial : exact
        guard !matches.isEmpty else { throw Failure("No control matched “\(label)”. Run `rovactl ui` or `rovactl ocr` to see what is on screen.") }
        if matches.count > 1 && index == nil {
            let list = matches.prefix(8).enumerated().map { "#\($0.offset) \($0.element.role) “\($0.element.label)” at (\($0.element.x),\($0.element.y))" }
            throw Failure("\(matches.count) controls matched “\(label)”. Re-run with --index N. " + list.joined(separator: "; "))
        }
        let selected = index ?? 0
        guard matches.indices.contains(selected) else { throw Failure("No match at index \(selected).") }
        let match = matches[selected]
        try activate(match, in: appName == nil ? nil : app)
        return match
    }

    static func activate(_ item: UIElement, in app: String? = nil) throws {
        let point = CGPoint(x: item.x, y: item.y)
        if AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success {
            announce(point, item.label)
        } else {
            if let app, frontmostApp()?.localizedName != app {
                throw Failure("Focus \(app) before using a pointer click on that control.")
            }
            try click(at: point, label: item.label)
        }
    }
}
