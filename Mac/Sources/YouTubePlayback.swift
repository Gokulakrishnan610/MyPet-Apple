import AppKit

enum YouTubePlayback {
    private static let chromeName = "Google Chrome"
    private static let chromeID = "com.google.Chrome"

    @MainActor
    static func play(_ query: String) async throws -> String {
        guard var destination = QuickAction.youtubeURL(query) else {
            throw RovaError("Give me a shorter song or video title.")
        }
        // Find the video from YouTube's results page first, so playback doesn't depend on clicking a result
        // (which needs Accessibility access). Only the search words are sent, as when opening the results page.
        var found: (id: String, title: String)?
        if QuickAction.youtubeVideoID(destination) == nil, let video = await firstVideo(for: query),
           let watch = URL(string: "https://www.youtube.com/watch?v=\(video.id)") {
            destination = watch
            found = video
        }
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chromeID) else {
            throw RovaError("Google Chrome isn’t installed.")
        }
        try Task.checkCancellation()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.open([destination], withApplicationAt: chrome, configuration: config)

        let chosen = found
        let worker = Task.detached(priority: .userInitiated) {
            if let id = QuickAction.youtubeVideoID(destination) {
                let result = try await verifyPlayback(id: id)
                if let chosen, !ToolInput.accessibilityGranted { return "Playing “\(chosen.title)” on YouTube in Chrome." }
                return result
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

    /// The best matching video on YouTube's results page: the first whose title has every word asked for and isn't
    /// a karaoke, cover or similar version unless that was asked for; otherwise the first result.
    static func firstVideo(for query: String) async -> (id: String, title: String)? {
        var parts = URLComponents(string: "https://www.youtube.com/results")!
        parts.queryItems = [URLQueryItem(name: "search_query", value: query), URLQueryItem(name: "hl", value: "en")]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, let page = String(data: data, encoding: .utf8) else { return nil }
        return pickVideo(from: page, query: query)
    }

    static func pickVideo(from page: String, query: String) -> (id: String, title: String)? {
        let pattern = try! NSRegularExpression(pattern: #""videoRenderer":\{"videoId":"([\w-]{11})".{0,1500}?"title":\{"runs":\[\{"text":"((?:[^"\\]|\\.)*)""#,
                                               options: [.dotMatchesLineSeparators])
        let videos: [(String, String)] = pattern.matches(in: page, range: NSRange(page.startIndex..., in: page)).prefix(12).compactMap { match in
            guard let id = Range(match.range(at: 1), in: page), let title = Range(match.range(at: 2), in: page) else { return nil }
            let text = String(page[title]).replacingOccurrences(of: #"\u0026"#, with: "&").replacingOccurrences(of: #"\""#, with: "\"")
            return (String(page[id]), text)
        }
        let wanted = terms(query).subtracting(["the", "song", "video", "by", "play", "on", "youtube"])
        let variants: Set<String> = ["karaoke", "reaction", "cover", "ringtone", "slowed", "nightcore", "instrumental", "kids"]
        let best = videos.first { _, title in
            let words = terms(title)
            return wanted.isSubset(of: words) && words.intersection(variants).isSubset(of: wanted)
        } ?? videos.first
        return best.map { (id: $0.0, title: $0.1) }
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
