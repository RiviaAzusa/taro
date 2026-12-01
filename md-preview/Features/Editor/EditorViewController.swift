import Cocoa
import os
import WebKit

final class EditorViewController: NSViewController, WKNavigationDelegate {
    private let assetScheme = MarkdownAssetScheme()
    private let logger = Logger(subsystem: "dev.azusa.taro", category: "editor")
    private var webView: WKWebView!
    private var entryURL: URL?
    private var pendingDocument: EditorBridgeDocument?
    private var assetBase: URL?
    private var bridgeReady = false
    private var pendingReloadVersion: Int?
    private var queuedReloadEvents: [EditorBridgeEvent] = []
    private var revision = 0
    private var loadingOverlay: DocumentLoadingOverlayView?
    private let chrome = NSStackView()
    private var chromeTop: NSLayoutConstraint?
    private var loadError: NSTextField?

    private(set) var docVersion = 0
    private(set) var hasLoadedDocument = false
    private(set) var mode = EditorMode.wysiwyg
    private(set) var formatting: EditorFormattingState?
    private(set) var headings: [EditorOutline.Heading] = []
    private(set) var pageZoom = TextSizeSetting.currentZoom
    private(set) var scrollPosition: CGFloat = 0

    var onContentChange: ((Bool) -> Void)?
    var onSelectionChange: ((EditorFormattingState, String) -> Void)?
    var onOutlineChange: ((EditorOutline) -> Void)?
    var onModeChange: (() -> Void)?
    var onLoad: (() -> Void)?
    var onOpenMarkdownLink: ((URL) -> Void)?

    override func loadView() {
        let container = EditorSurfaceView()
        container.appearanceChanged = { [weak self] in self?.applyAppearance() }
        view = container

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(assetScheme, forURLScheme: MarkdownAssetScheme.scheme)
        let messages = EditorMessageHandler(owner: self)
        config.userContentController.add(messages, name: "taroEditor")
        config.userContentController.add(messages, name: "taroScroll")
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)

        chrome.orientation = .vertical
        chrome.alignment = .width
        chrome.spacing = 0
        chrome.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(chrome)
        let chromeTop = chrome.topAnchor.constraint(equalTo: container.topAnchor)
        self.chromeTop = chromeTop
        let editorTop = webView.topAnchor.constraint(equalTo: chrome.bottomAnchor)
        NSLayoutConstraint.activate([
            chromeTop,
            chrome.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            chrome.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            editorTop,
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if let guide = view.window?.contentLayoutGuide as? NSLayoutGuide,
           chromeTop?.secondItem !== guide {
            chromeTop?.isActive = false
            chromeTop = chrome.topAnchor.constraint(greaterThanOrEqualTo: guide.topAnchor)
            chromeTop?.isActive = true
            let top = chrome.topAnchor.constraint(equalTo: guide.topAnchor)
            top.priority = .defaultHigh
            top.isActive = true
            chrome.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor).isActive = true
        }
        applyAppearance()
    }

    func installChrome(_ bar: NSView, at index: Int) {
        chrome.insertArrangedSubview(bar, at: min(index, chrome.arrangedSubviews.count))
    }

    func load(markdown: String, fileURL: URL?, mode: EditorMode = .wysiwyg) {
        loadViewIfNeeded()
        docVersion += 1
        pendingReloadVersion = nil
        queuedReloadEvents.removeAll()
        let request = EditorBridgeDocument(markdown: markdown, fileURL: fileURL, mode: mode, docVersion: docVersion)
        pendingDocument = request
        setAssetBase(fileURL)
        hasLoadedDocument = false
        scrollPosition = 0
        formatting = nil
        headings = []
        webView.isHidden = true
        onModeChange?()
        if bridgeReady {
            loadPendingDocument()
        } else if entryURL == nil {
            guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "EditorBundle") else {
                showLoadError()
                return
            }
            entryURL = url
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    private func loadPendingDocument() {
        guard let request = pendingDocument else { return }
        pendingDocument = nil
        applyAppearance()
        call("return window.__taroEditor.loadDocument(request)", ["request": request.arguments]) { [weak self] result in
            guard let self, self.docVersion == request.docVersion else { return }
            guard let state = EditorBridgeEvent.decode(result, as: LoadedState.self),
                  state.docVersion == request.docVersion else {
                self.showLoadError()
                return
            }
            self.hasLoadedDocument = true
            self.loadError?.removeFromSuperview()
            self.loadError = nil
            self.webView.isHidden = false
            self.applyMode(state.mode)
            self.onLoad?()
        }
    }

    func clearDocument() {
        docVersion += 1
        pendingDocument = nil
        pendingReloadVersion = nil
        queuedReloadEvents.removeAll()
        hasLoadedDocument = false
        headings = []
        scrollPosition = 0
        webView?.isHidden = true
        setAssetBase(nil)
        onModeChange?()
    }

    func setLoading(_ loading: Bool) {
        if loading, loadingOverlay == nil, !hasLoadedDocument {
            let overlay = DocumentLoadingOverlayView()
            view.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                overlay.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            ])
            loadingOverlay = overlay
        } else if !loading {
            loadingOverlay?.removeFromSuperview()
            loadingOverlay = nil
        }
    }

    private func showLoadError() {
        guard loadError == nil else { return }
        let label = NSTextField(labelWithString: NSLocalizedString("The Markdown editor could not load.", comment: "Editor load error"))
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        loadError = label
    }

    func setMode(_ mode: EditorMode) {
        guard hasLoadedDocument else { return }
        call("return window.__taroEditor.setMode(mode)", ["mode": mode.rawValue]) { [weak self] result in
            guard let self, let state = EditorBridgeEvent.decode(result, as: LoadedState.self),
                  state.docVersion == self.docVersion else { return }
            self.applyMode(state.mode)
            if state.mode != .readonly { self.focusEditor() }
        }
    }

    private func applyMode(_ mode: EditorMode) {
        self.mode = mode
        onModeChange?()
    }

    var ownsFirstResponder: Bool {
        guard isViewLoaded, let responder = view.window?.firstResponder as? NSView, let webView else { return false }
        return responder === webView || responder.isDescendant(of: webView)
    }

    func focusEditor() {
        guard hasLoadedDocument, mode != .readonly else { return }
        view.window?.makeFirstResponder(webView)
        call("document.querySelector('#source:not([hidden]), #editor:not([hidden]) .tiptap')?.focus({ preventScroll: true })")
    }

    func fetchMarkdown(_ completion: @escaping (String?) -> Void) {
        guard hasLoadedDocument else { completion(nil); return }
        let version = docVersion
        call("return window.__taroEditor.getState().isComposing ? null : JSON.stringify(window.__taroEditor.getMarkdown())") { [weak self] result in
            // Keep leading U+FEFF within a JSON string during the Foundation bridge.
            guard self?.docVersion == version, let json = result as? String else { completion(nil); return }
            completion(try? JSONDecoder().decode(String.self, from: Data(json.utf8)))
        }
    }

    func markSaved(_ markdown: String, docVersion version: Int, completion: @escaping (Bool) -> Void) {
        guard hasLoadedDocument, docVersion == version else { completion(false); return }
        call("return window.__taroEditor.markSaved(markdown, docVersion)", ["markdown": markdown, "docVersion": version]) { [weak self] result in
            completion(self?.docVersion == version && result as? Bool == true)
        }
    }

    func reloadDocument(markdown: String, fileURL: URL, completion: @escaping (Bool) -> Void) {
        guard hasLoadedDocument, pendingReloadVersion == nil else { completion(false); return }
        let expected = docVersion
        let next = expected + 1
        pendingReloadVersion = next
        // The bridge synchronously posts the new outline and selection during the reload.
        // Refresh those after the acknowledgement, when this host has adopted the version.
        call("""
        const editor = window.__taroEditor;
        if (!editor.applyExternalReload(request).applied) return null;
        return { state: editor.getState(), outline: editor.getOutline() };
        """, ["request": ["markdown": markdown, "baseUrl": MarkdownAssetResolution.baseHref(forFolder: fileURL.deletingLastPathComponent()),
                            "expectedDocVersion": expected, "docVersion": next]]) { [weak self] result in
            guard let self, self.docVersion == expected, self.pendingReloadVersion == next else { completion(false); return }
            self.pendingReloadVersion = nil
            let queuedEvents = self.queuedReloadEvents
            self.queuedReloadEvents.removeAll()
            guard let reload = EditorBridgeEvent.decode(result, as: ReloadState.self),
                  reload.state.docVersion == next else { completion(false); return }
            self.docVersion = next
            self.setAssetBase(fileURL)
            self.acceptOutline(reload.outline)
            self.formatting = reload.state.formattingState
            self.onSelectionChange?(reload.state.formattingState, reload.state.selectionText)
            self.applyMode(reload.state.mode)
            completion(true)
            queuedEvents.forEach(self.receiveEvent)
        }
    }

    private struct LoadedState: Decodable {
        let docVersion: Int
        let mode: EditorMode
        let formattingState: EditorFormattingState
        let selectionText: String
    }

    private struct ReloadState: Decodable {
        let state: LoadedState
        let outline: EditorOutline
    }

    private func setAssetBase(_ fileURL: URL?) {
        assetBase = fileURL?.deletingLastPathComponent()
        assetScheme.setBaseURL(assetBase)
    }

    func sourceFileURLDidChange(_ fileURL: URL) {
        setAssetBase(fileURL)
        if let assetBase, hasLoadedDocument {
            call("window.__taroEditor.setAssetBaseUrl(base)", ["base": MarkdownAssetResolution.baseHref(forFolder: assetBase)])
        }
    }

    func applyAppearance() {
        guard isViewLoaded else { return }
        let scheme: ThemeColorScheme = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        let colors = ThemeColorsSetting.current
        webView?.underPageBackgroundColor = colors.color(.windowBackground, scheme)
            ?? ThemeColorsSetting.defaultColor(.windowBackground, scheme)
        guard bridgeReady else { return }
        let layout = ReaderLayoutSetting.current.editorCSS(font: .current, alignment: .current, fullWidth: ContentWidthSetting.current == .fullWidth)
        call("""
        document.getElementById('mdp-theme-overrides').textContent = themeCSS;
        document.getElementById('mdp-reader-layout').textContent = layoutCSS;
        window.__taroEditor.setTheme(scheme);
        window.__taroEditor.setZoom(zoom);
        """, ["themeCSS": colors.editorOverrideCSS, "layoutCSS": layout, "scheme": scheme.rawValue, "zoom": Double(pageZoom)])
    }

    func setZoom(_ factor: CGFloat, persist: Bool) {
        pageZoom = factor
        if persist { TextSizeSetting.storeZoom(factor) }
        applyAppearance()
    }

    func find(_ query: String, beginsWith: Bool, completion: @escaping (FindResult) -> Void) {
        runFind(query.isEmpty ? "return window.__taroEditor.clearFind()" : "return window.__taroEditor.find(query, { beginsWith })",
                arguments: ["query": query, "beginsWith": beginsWith], completion: completion)
    }

    func moveFind(backwards: Bool, completion: @escaping (FindResult) -> Void) {
        runFind(backwards ? "return window.__taroEditor.findPrev()" : "return window.__taroEditor.findNext()", completion: completion)
    }

    private func runFind(_ script: String, arguments: [String: Any] = [:], completion: @escaping (FindResult) -> Void) {
        guard hasLoadedDocument else { completion(.none); return }
        let version = docVersion
        call(script, arguments) { [weak self] result in
            guard self?.docVersion == version else { return }
            completion(EditorBridgeEvent.decode(result, as: FindResult.self) ?? .none)
        }
    }

    func exec(_ nativeCommand: String) {
        guard hasLoadedDocument, mode == .wysiwyg else { return }
        var command = nativeCommand
        var payload: [String: Any] = [:]
        switch command {
        case "strikethrough": command = "strike"
        case "quote": command = "blockquote"
        case "code": command = "inlineCode"
        case "rule": command = "horizontalRule"
        case "table": command = "insertTable"
        case "paragraph", "h0":
            guard let level = formatting?.heading else { return }
            command = "heading"
            payload["level"] = level
        default:
            if command.hasPrefix("h"), let level = Int(command.dropFirst()), (1...6).contains(level) {
                command = "heading"
                payload["level"] = level
            }
        }
        call("return window.__taroEditor.execCommand(command, payload)", ["command": command, "payload": payload])
    }

    struct LinkSelection {
        let bookmark: [String: Any]
        let text: String
        let revision: Int
    }

    func fetchLinkSelection(_ completion: @escaping (LinkSelection?) -> Void) {
        let revision = revision
        let version = docVersion
        call("""
        const editor = window.__taroEditor;
        return { bookmark: editor.captureSelectionBookmark(), text: editor.getState().selectionText };
        """) { [weak self] value in
            guard let self, self.docVersion == version, self.revision == revision,
                  let result = value as? [String: Any], let bookmark = result["bookmark"] as? [String: Any],
                  let text = result["text"] as? String else { completion(nil); return }
            completion(LinkSelection(bookmark: bookmark, text: text, revision: revision))
        }
    }

    func insertLink(text: String, url: String, at selection: LinkSelection) {
        guard mode == .wysiwyg, revision == selection.revision,
              let address = MarkdownLinkTarget.url(forHref: url, assetBase: assetBase),
              ["http", "https", MarkdownAssetResolution.scheme].contains(address.scheme?.lowercased() ?? "") else {
            NSSound.beep()
            return
        }
        var action = ["type": "insertLink", "href": url]
        if !text.isEmpty && text != selection.text { action["text"] = text }
        call("return window.__taroEditor.applyAtBookmark(bookmark, action)", ["bookmark": selection.bookmark, "action": action]) { value in
            if value as? Bool != true { NSSound.beep() }
        }
    }

    func scrollToHeading(_ index: Int) {
        call("return window.__taroEditor.scrollToHeading(index)", ["index": index])
    }

    func scrollToAnchor(_ fragment: String) {
        if fragment.isEmpty { scroll(to: 0); return }
        let slug = "heading-" + fragment.precomposedStringWithCompatibilityMapping.lowercased()
        if let heading = headings.first(where: { $0.id == fragment || $0.id == slug }) {
            scrollToHeading(heading.index)
        }
    }

    func scroll(to position: CGFloat) {
        call("""
        const source = document.getElementById('source');
        if (source.hidden) window.scrollTo(0, top);
        else source.scrollTop = top;
        """, ["top": Double(position)])
    }

    @objc func mdScrollPreviousHeading(_ sender: Any?) { moveHeading(backwards: true) }
    @objc func mdScrollNextHeading(_ sender: Any?) { moveHeading(backwards: false) }

    private func moveHeading(backwards: Bool) {
        call("""
        const rows = [...document.querySelectorAll('[data-heading-id]')];
        const edge = row => row.getBoundingClientRect().top;
        return backwards ? rows.findLastIndex(row => edge(row) < 27) : rows.findIndex(row => edge(row) > 37);
        """, ["backwards": backwards]) { [weak self] result in
            if let index = result as? Int, index >= 0 { self?.scrollToHeading(index) }
        }
    }

    private func acceptOutline(_ outline: EditorOutline) {
        headings = outline.items
        onOutlineChange?(outline)
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === webView else { return }
        if message.name == "taroScroll" {
            if let y = message.body as? Double { scrollPosition = y }
            return
        }
        guard let event = EditorBridgeEvent.decode(message.body, as: EditorBridgeEvent.self) else { return }
        if let pendingReloadVersion, event.payload.docVersion == pendingReloadVersion {
            queuedReloadEvents.append(event)
        } else {
            receiveEvent(event)
        }
    }

    private func receiveEvent(_ event: EditorBridgeEvent) {
        guard event.applies(to: docVersion) else { return }
        let payload = event.payload
        switch event.type {
        case .ready:
            guard !bridgeReady else { return }
            bridgeReady = true
            call("""
            const source = document.getElementById('source');
            const report = () => window.webkit.messageHandlers.taroScroll.postMessage(source.hidden ? scrollY : source.scrollTop);
            window.addEventListener('scroll', report, { passive: true });
            source.addEventListener('scroll', report, { passive: true });
            """)
            loadPendingDocument()
        case .dirtyChanged:
            break
        case .contentChanged:
            guard let dirty = payload.dirty else { return }
            revision += 1
            onContentChange?(dirty)
        case .selectionChanged:
            guard let state = payload.formattingState else { return }
            formatting = state
            onSelectionChange?(state, payload.selectionText ?? "")
        case .outlineChanged:
            guard let items = payload.items else { return }
            acceptOutline(EditorOutline(docVersion: docVersion, items: items))
        case .modeChanged:
            if let mode = payload.mode { applyMode(mode) }
        case .linkClicked:
            if let href = payload.href { openLink(href, resolvedHref: payload.resolvedHref) }
        case .contentError:
            logger.error("TipTap returned to source mode: \(payload.message ?? "Unknown error", privacy: .private)")
        }
    }

    private func openLink(_ href: String, resolvedHref: String?) {
        guard let target = EditorBridgeEvent.linkTarget(href: href, resolvedHref: resolvedHref, assetBase: assetBase) else { return }
        switch target {
        case .fragment(let fragment): scrollToAnchor(fragment)
        case .markdownFile(let url): onOpenMarkdownLink?(url)
        case .external(let url): NSWorkspace.shared.open(url)
        case .file: break
        }
    }

    private func call(_ script: String, _ arguments: [String: Any] = [:], completion: ((Any?) -> Void)? = nil) {
        guard bridgeReady else { completion?(nil); return }
        webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { [weak self] result in
            switch result {
            case .success(let value): completion?(value)
            case .failure(let error):
                self?.logger.error("Editor bridge call failed: \(error.localizedDescription, privacy: .private)")
                completion?(nil)
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.targetFrame?.isMainFrame == true && action.request.url == entryURL ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        logger.error("Failed to load editor bundle: \(error.localizedDescription, privacy: .private)")
        showLoadError()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        bridgeReady = false
        entryURL = nil
        hasLoadedDocument = false
        showLoadError()
        onModeChange?()
    }
}

private final class EditorMessageHandler: NSObject, WKScriptMessageHandler {
    weak var owner: EditorViewController?

    init(owner: EditorViewController) { self.owner = owner }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

private final class EditorSurfaceView: NSView {
    var appearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged?()
    }
}
