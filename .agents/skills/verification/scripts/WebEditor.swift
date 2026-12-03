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
        let request = try JSONSerialization.data(withJSONObject: [
            "markdown": markdown, "mode": mode, "docVersion": 1,
        ])
        _ = try evaluate("""
            window.__taroEditor.setTheme(theme);
            return window.__taroEditor.loadDocument(\(String(decoding: request, as: UTF8.self)));
            """, arguments: ["theme": theme])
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

    private func snapshotBitmap(_ config: WKSnapshotConfiguration) throws -> NSBitmapImageRep {
        var pending: Result<NSImage, Error>?
        view.takeSnapshot(with: config) { image, error in
            pending = image.map(Result.success) ?? .failure(error ?? ProbeError("WKWebView returned no snapshot"))
        }
        try wait("WKWebView snapshot") { pending != nil }
        guard let bitmap = try pending?.get().tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) else {
            throw ProbeError("Cannot read snapshot pixels")
        }
        return bitmap
    }

    func snapshot(to path: String, allowBlank: Bool) throws -> String {
        _ = try evaluate("await document.fonts.ready;")
        let config = WKSnapshotConfiguration()
        config.rect = view.bounds
        config.snapshotWidth = NSNumber(value: Double(view.bounds.width))
        let width = Int(view.bounds.width) * 2
        let height = Int(view.bounds.height) * 2
        var bitmap = try snapshotBitmap(config)
        if bitmap.pixelsWide != width || bitmap.pixelsHigh != height {
            // snapshotWidth is in points, and WebKit applies the backing scale.
            let scale = Double(bitmap.pixelsWide) / view.bounds.width
            config.snapshotWidth = NSNumber(value: Double(width) / scale)
            bitmap = try snapshotBitmap(config)
        }
        guard bitmap.pixelsWide == width, bitmap.pixelsHigh == height else {
            throw ProbeError("WKWebView could not produce a \(width)×\(height) snapshot")
        }
        guard let image = bitmap.cgImage else { throw ProbeError("Cannot read snapshot pixels") }
        let colors = try distinctColors(in: image, limit: 3)
        guard allowBlank || colors > 2 else {
            throw ProbeError("Blank snapshot: distinctColors=\(colors). Use --allow-blank if this is intentional.")
        }
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw ProbeError("Cannot encode snapshot as PNG")
        }
        try png.write(to: URL(fileURLWithPath: path), options: .atomic)
        let colorCount = colors == 3 ? ">=3" : "=\(colors)"
        return "\(path) \(width)x\(height) distinctColors\(colorCount)"
    }
}
