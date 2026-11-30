import AppKit

enum YouTubePlayback {
    private static let chromeName = "Google Chrome"
    private static let chromeID = "com.google.Chrome"

    @MainActor
    static func play(_ query: String) async throws -> String {
        guard let destination = QuickAction.youtubeURL(query) else {
            throw NovaError("Give me a shorter song or video title.")
        }
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chromeID) else {
            throw NovaError("Google Chrome isn’t installed.")
        }
        try Task.checkCancellation()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.open([destination], withApplicationAt: chrome, configuration: config)

        let worker = Task.detached(priority: .userInitiated) {
            if let id = QuickAction.youtubeVideoID(destination) {
                return try await verifyPlayback(id: id)
            }
            return try await chooseResult(for: query)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func chooseResult(for query: String) async throws -> String {
        let fallback = "Opened YouTube results for “\(query)”. I couldn’t identify a matching video to play automatically."
        guard ToolInput.accessibilityGranted else { return fallback }
        let wanted = terms(query).subtracting(["the", "song", "video", "by"])
        guard !wanted.isEmpty else { return fallback }

        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let items = try ToolInput.uiElements(appName: chromeID).items
            if let page = pageURL(items), searchQuery(page) == query {
                for item in items where item.role == "Link" {
                    guard let url = ToolInput.url(of: item), let id = QuickAction.youtubeVideoID(url) else { continue }
                    let title = terms(item.label)
                    let variants: Set<String> = ["karaoke", "reaction", "cover", "ringtone", "slowed", "nightcore", "instrumental"]
                    guard wanted.isSubset(of: title), title.intersection(variants).isSubset(of: wanted) else { continue }
                    try Task.checkCancellation()
                    try ToolInput.activate(item, in: chromeName)
                    return try await verifyPlayback(id: id)
                }
            }
            try await Task.sleep(for: .milliseconds(450))
        }
        return fallback
    }

    private static func verifyPlayback(id: String) async throws -> String {
        let fallback = "Opened the YouTube video in Chrome. Click Play if YouTube hasn’t started it."
        guard ToolInput.accessibilityGranted else { return fallback }

        var pressedPlay = false
        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let items = try ToolInput.uiElements(appName: chromeID).items
            if let page = pageURL(items), QuickAction.youtubeVideoID(page) == id {
                let buttons = items.filter { $0.role == "Button" }
                if buttons.contains(where: { $0.label == "Pause (k)" || $0.label == "Pause" }) {
                    return "Playing the requested video on YouTube in Chrome."
                }
                let play = buttons.filter { $0.label == "Play (k)" || $0.label == "Play" }
                if !pressedPlay, play.count == 1, let control = play.first {
                    try Task.checkCancellation()
                    try ToolInput.activate(control, in: chromeName)
                    pressedPlay = true
                }
            }
            try await Task.sleep(for: .milliseconds(450))
        }
        return fallback
    }

    private static func pageURL(_ items: [ToolInput.UIElement]) -> URL? {
        items.first { $0.role == "WebArea" }.flatMap(ToolInput.url(of:))
    }

    private static func searchQuery(_ url: URL) -> String? {
        guard url.scheme == "https", url.host == "www.youtube.com", url.path == "/results",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        return components.queryItems?.first { $0.name == "search_query" }?.value
    }

    private static func terms(_ text: String) -> Set<String> {
        Set(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }
}
