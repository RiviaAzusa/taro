import AppKit
import WebKit

struct Viewport {
    let rect: CGRect

    init(width: String = "900", height: String = "700") throws {
        guard let w = Int(width), let h = Int(height),
              (1...4096).contains(w), (1...4096).contains(h) else {
            throw ProbeError("Width and height must be whole points in 1...4096")
        }
        rect = CGRect(x: 0, y: 0, width: w, height: h)
    }
}

final class WebEditor: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let view: WKWebView
    private(set) var events: [[String: Any]] = []
    private var navigationError: Error?

    init(viewport: Viewport, theme: String, activationPolicy: NSApplication.ActivationPolicy = .accessory) throws {
        guard theme == "light" || theme == "dark" else {
            throw ProbeError("Theme must be light or dark")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(activationPolicy)
        let appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        app.appearance = appearance

        let config = WKWebViewConfiguration()
        view = WKWebView(frame: viewport.rect, configuration: config)
        super.init()
        config.userContentController.add(self, name: "taroEditor")
        view.appearance = appearance
        view.navigationDelegate = self
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let event = message.body as? [String: Any] {
            events.append(event)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationError = error
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationError = error
    }

    func load(bundle: String, markdown: String, mode: String, theme: String) throws {
        guard ["wysiwyg", "readonly", "source"].contains(mode) else {
            throw ProbeError("Mode must be wysiwyg, readonly or source")
        }
        let directory = URL(fileURLWithPath: bundle, isDirectory: true)
        let index = directory.appendingPathComponent("index.html")
        guard FileManager.default.isReadableFile(atPath: index.path) else {
            throw ProbeError("Cannot read \(index.path); build the editor bundle first")
        }
        view.loadFileURL(index, allowingReadAccessTo: directory)
        try wait("editor bridge ready") {
            if let navigationError { throw navigationError }
            return events.contains { $0["type"] as? String == "ready" }
        }
        _ = try evaluate("window.__taroEditor.setTheme(theme);", arguments: ["theme": theme])
        try loadDocument(markdown: markdown, mode: mode)
    }

    func loadDocument(markdown: String, mode: String = "wysiwyg") throws {
        _ = try evaluate("return window.__taroEditor.loadDocument(request);", arguments: ["request": [
            "markdown": markdown, "mode": mode, "docVersion": 1,
        ]])
    }

    func wait(_ description: String, until condition: () throws -> Bool) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while try !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw ProbeError("Timed out waiting for \(description)")
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    func evaluate(_ body: String, arguments: [String: Any] = [:]) throws -> Any {
        var result: Result<Any, Error>?
        view.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) {
            result = $0
        }
        try wait("JavaScript evaluation") { result != nil }
        guard let result else { throw ProbeError("Missing JavaScript result") }
        return try result.get()
    }
}
