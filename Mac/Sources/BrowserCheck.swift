import AppKit
import SwiftUI
import WebKit

struct BrowserPlan: Identifiable {
    let id = UUID()
    let url: URL?
    let field, value, button, expected: String
    let movePointer: Bool

    static func webURL(_ input: String) -> URL? {
        guard let parts = URLComponents(string: input),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }
}

@MainActor
final class BrowserSession: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var running = false
    @Published private(set) var result = "Ready"
    let web: WKWebView
    private var task: Task<Void, Never>?
    private var navigation: WKNavigation?
    private var loaded = false
    private var failure: String?
    private var origin: URL?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
    }

    func start(_ plan: BrowserPlan) {
        guard task == nil else { return }
        running = true
        result = "Loading page…"
        origin = plan.url
        failure = nil
        loaded = false
        if let url = plan.url {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            navigation = web.load(request)
        } else {
            navigation = web.loadHTMLString("""
            <!doctype html><html lang="en"><meta charset="utf-8"><title>NOVA test fixture</title>
            <style>body{font:18px system-ui;padding:30px}input,button{font:inherit;padding:8px}</style>
            <h1>NOVA checkout demo</h1><label>Project <input id="project"></label>
            <button id="preview">Preview</button><p id="result"></p>
            <script>document.querySelector('#preview').onclick = () => {
            document.querySelector('#result').textContent = 'Preview ready for ' + document.querySelector('#project').value
            }</script></html>
            """, baseURL: nil)
        }
        task = Task {
            defer { running = false; task = nil }
            do {
                try await until(seconds: 18) { self.loaded }
                if !plan.field.isEmpty {
                    result = "Filling field…"
                    try await interact("fill", selector: plan.field, value: plan.value, move: plan.movePointer)
                }
                if !plan.button.isEmpty {
                    result = "Clicking control…"
                    try await interact("click", selector: plan.button, value: "", move: plan.movePointer)
                }
                if !plan.expected.isEmpty {
                    result = "Checking visible text…"
                    try await until(seconds: 8) {
                        (try? await self.web.callAsyncJavaScript(
                            "return document.body?.innerText.includes(expected) === true;",
                            arguments: ["expected": plan.expected], in: nil, contentWorld: .defaultClient
                        )) as? Bool == true
                    }
                }
                try Task.checkCancellation()
                if let failure { throw NovaError(failure) }
                result = plan.expected.isEmpty ? "Actions completed" : "Passed · expected text found"
            } catch is CancellationError {
                result = "Stopped"
            } catch {
                result = "Failed · \(error.localizedDescription)"
            }
        }
    }

    func stop() {
        guard let task else { return }
        task.cancel()
        web.stopLoading()
    }

    private func until(seconds: Int, _ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        repeat {
            try Task.checkCancellation()
            if let failure { throw NovaError(failure) }
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(160))
        } while ContinuousClock.now < deadline
        throw NovaError("Timed out waiting for the page or expected text.")
    }

    private func interact(_ action: String, selector: String, value: String, move: Bool) async throws {
        let element = """
        const matches = document.querySelectorAll(selector);
        if (matches.length !== 1) throw new Error('The selector must match exactly one element');
        const element = matches[0];
        const rect = element.getBoundingClientRect();
        if (!rect.width || !rect.height || getComputedStyle(element).visibility !== 'visible' ||
            element.matches(':disabled')) throw new Error('The control is hidden or disabled');
        """
        if move {
            let point = try await web.callAsyncJavaScript(element + """
                element.scrollIntoView({block: 'center', inline: 'nearest'});
                const bounds = element.getBoundingClientRect();
                return [bounds.left + bounds.width / 2, bounds.top + bounds.height / 2];
                """, arguments: ["selector": selector], in: nil, contentWorld: .defaultClient)
            try Task.checkCancellation()
            guard let coordinates = point as? [Double], coordinates.count == 2,
                  let window = web.window, window.isKeyWindow, let screen = NSScreen.screens.first else {
                throw NovaError("Keep the browser check window in front to move the Mac pointer.")
            }
            let local = CGPoint(x: coordinates[0], y: web.isFlipped ? coordinates[1] : web.bounds.height - coordinates[1])
            guard web.bounds.contains(local) else { throw NovaError("The control is outside the browser viewport.") }
            let position = window.convertPoint(toScreen: web.convert(local, to: nil))
            guard CGWarpMouseCursorPosition(CGPoint(x: position.x, y: screen.frame.maxY - position.y)) == .success else {
                throw NovaError("Could not move the Mac pointer.")
            }
            try await Task.sleep(for: .milliseconds(240))
        }
        try Task.checkCancellation()
        let script = action == "fill" ? """
            if (!(element instanceof HTMLInputElement || element instanceof HTMLTextAreaElement) ||
                element.readOnly || (element instanceof HTMLInputElement &&
                !['text','search','url','email','tel','number'].includes(element.type)))
                throw new Error('Choose an editable text input or textarea');
            element.focus();
            const proto = element instanceof HTMLInputElement ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype;
            Object.getOwnPropertyDescriptor(proto, 'value').set.call(element, value);
            element.dispatchEvent(new Event('input', {bubbles: true}));
            element.dispatchEvent(new Event('change', {bubbles: true}));
            return element.value === value;
            """ : """
            element.scrollIntoView({block: 'center', inline: 'nearest'});
            if (!(element instanceof HTMLElement)) throw new Error('Choose an HTML control');
            element.click();
            return true;
            """
        let ok = try await web.callAsyncJavaScript(element + script,
                                                   arguments: ["selector": selector, "value": value],
                                                   in: nil, contentWorld: .defaultClient)
        guard ok as? Bool == true else { throw NovaError("The page rejected the requested change.") }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation == self.navigation { loaded = true }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if running, (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if running, (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            if running { failure = "The page returned HTTP \(http.statusCode)." }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let frame = action.targetFrame else { return .cancel }
        guard frame.isMainFrame else { return .allow }
        guard let url = action.request.url else { return .cancel }
        if let origin {
            guard BrowserPlan.webURL(url.absoluteString) != nil,
                  origin.scheme?.lowercased() == url.scheme?.lowercased(),
                  origin.host?.lowercased() == url.host?.lowercased(),
                  (origin.port ?? (origin.scheme == "https" ? 443 : 80)) ==
                    (url.port ?? (url.scheme == "https" ? 443 : 80)) else {
                if running { failure = "Navigation left the reviewed site." }
                return .cancel
            }
        } else if url.absoluteString != "about:blank" {
            return .cancel
        }
        return .allow
    }
}

struct BrowserSurface: NSViewRepresentable {
    let session: BrowserSession
    func makeNSView(context: Context) -> WKWebView { session.web }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
