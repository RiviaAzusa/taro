import AppKit
import QuickLookUI
import WebKit

// Quick Look has no Edit menu to forward these commands after a click.
private final class PreviewWebView: WKWebView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command {
            switch event.charactersIgnoringModifiers {
            case "a": return tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
            case "c": return tryToPerform(#selector(NSText.copy(_:)), with: nil)
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class PreviewBridge: NSObject, WKScriptMessageHandler {
    weak var owner: PreviewViewController?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        owner?.receive(type, payload: body["payload"] as? [String: Any] ?? [:])
    }
}

final class PreviewViewController: NSViewController, QLPreviewingController, WKNavigationDelegate {
    private let assets = MarkdownAssetScheme()
    private let copyButton = NSButton()
    private var webView: WKWebView!
    private var ready = false
    private var version = 0
    private var document: (url: URL, text: String)?
    private var plainText: NSScrollView?
    var pasteboard = NSPasteboard.general

    // The containing app and its extension use the same version of the editor.
    var entryURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/EditorBundle/quick-look.html")

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 640))
        preferredContentSize = view.frame.size
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(assets, forURLScheme: MarkdownAssetScheme.scheme)
        let bridge = PreviewBridge()
        bridge.owner = self
        configuration.userContentController.add(bridge, name: "taroEditor")
        webView = PreviewWebView(frame: view.bounds, configuration: configuration)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        view.addSubview(webView)

        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copyButton.bezelStyle = .rounded
        copyButton.target = self
        copyButton.action = #selector(copyMarkdown)
        copyButton.isEnabled = false
        copyButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(copyButton)
        NSLayoutConstraint.activate([
            copyButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            copyButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        webView.loadFileURL(entryURL, allowingReadAccessTo: entryURL.deletingLastPathComponent())
    }

    func preparePreviewOfFile(at url: URL) async throws {
        loadViewIfNeeded()
        version += 1
        let request = version
        plainText?.removeFromSuperview()
        plainText = nil
        document = nil
        copyButton.isEnabled = false
        webView.isHidden = true
        let (text, truncated) = try await Self.readPreview(url)
        try Task.checkCancellation()
        guard version == request else { return }
        if truncated {
            let chinese = PreviewSettings.read().language.hasPrefix("zh")
            let notice = chinese ? "文件较大，仅显示开头部分。" : "Large file. Showing the beginning only."
            showText(notice + "\n\n" + text)
            return
        }
        document = (url, text)
        render()
    }

    @concurrent
    private static func readPreview(_ url: URL) async throws -> (String, Bool) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = 2 * 1024 * 1024
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        if bytes.count > limit {
            return (String(decoding: bytes.prefix(256 * 1024), as: UTF8.self), true)
        }
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return (text, false)
    }

    private func showText(_ text: String) {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.width, .height]
        let content = scroll.documentView as! NSTextView
        content.isEditable = false
        content.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        content.textContainerInset = NSSize(width: 16, height: 16)
        content.string = text
        view.addSubview(scroll, positioned: .below, relativeTo: copyButton)
        plainText = scroll
    }

    fileprivate func receive(_ type: String, payload: [String: Any]) {
        if type == "ready" {
            ready = true
            render()
            return
        }
        guard copyButton.isEnabled, payload["docVersion"] as? Int == version else { return }
        switch type {
        case "copyCode":
            if let text = payload["text"] as? String { copy(text) }
        case "copyImage":
            if let png = payload["png"] as? String, let data = Data(base64Encoded: png) {
                pasteboard.clearContents()
                pasteboard.setData(data, forType: .png)
            }
        case "linkClicked":
            guard let href = payload["href"] as? String, href.hasPrefix("#") else { return }
            webView.callAsyncJavaScript("""
                const editor = window.__taroEditor;
                const index = editor.headingIndex(fragment);
                if (index >= 0) editor.scrollToHeading(index);
                """, arguments: ["fragment": String(href.dropFirst()).removingPercentEncoding ?? ""], in: nil, in: .page, completionHandler: nil)
        default: break
        }
    }

    private func render() {
        guard ready, let document else { return }
        let folder = document.url.deletingLastPathComponent()
        assets.setBaseURL(folder)
        let settings = PreviewSettings.read()
        let dark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let scheme = settings.appearance == "automatic" ? (dark ? "dark" : "light") : settings.appearance
        let label = settings.language.hasPrefix("zh") ? "复制 Markdown 原文" : "Copy Markdown"
        copyButton.toolTip = label
        copyButton.setAccessibilityLabel(label)
        let request = version
        // Finder keeps first responder until the user clicks into the page.
        webView.callAsyncJavaScript("""
            const editor = window.__taroEditor;
            document.getElementById('mdp-theme-overrides').textContent = theme;
            document.getElementById('mdp-reader-layout').textContent = layout;
            document.querySelector('#source').readOnly = true;
            document.body.style.paddingBottom = '48px';
            editor.setTheme(scheme);
            editor.setZoom(zoom);
            editor.setLanguage(language);
            const state = editor.loadDocument({ markdown, baseUrl, docVersion, defaultCodeWrap, mode: 'readonly' });
            window.scrollTo(0, 0);
            return state.docVersion;
            """, arguments: [
                "markdown": document.text, "docVersion": request, "defaultCodeWrap": settings.wrapCode,
                "baseUrl": MarkdownAssetResolution.baseHref(forFolder: folder),
                "theme": settings.theme, "layout": settings.layout, "scheme": scheme,
                "zoom": settings.zoom, "language": settings.language
            ], in: nil, in: .page) { [weak self] result in
                guard let self, version == request else { return }
                if case .success(let loaded) = result, loaded as? Int == request {
                    webView.isHidden = false
                } else {
                    showText(document.text)
                }
                copyButton.isEnabled = true
            }
    }

    @objc private func copyMarkdown() {
        guard copyButton.isEnabled, let document else { return }
        copy(document.text)
    }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == entryURL ? .allow : .cancel)
    }
}
