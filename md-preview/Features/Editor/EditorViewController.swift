import Cocoa
import os
import WebKit

final class EditorViewController: NSViewController, WKNavigationDelegate {
    private let assetScheme = MarkdownAssetScheme()
    private let logger = Logger(subsystem: "dev.azusa.taro", category: "editor")
    private var webView: WKWebView!
    private var entryURL: URL?
    private var bundleNavigation: WKNavigation?
    private var pageGeneration = 0
    private var didRetryBundleLoad = false
    private var processRestartBudget = EditorProcessRestartBudget()
    private var needsDocumentLoad = false
    private var knownMarkdown: String?
    private var knownDraft: String?
    private var sourceURL: URL?
    private var assetBase: URL?
    private var bridgeReady = false
    private var pendingReloadVersion: Int?
    private var queuedReloadEvents: [EditorBridgeEvent] = []
    private var revision = 0
    private var loadingOverlay: DocumentLoadingOverlayView?
    private var codeLanguagePopover: CodeLanguagePopoverController?
    private var imageSizePopover: ImageSizePopoverController?
    private var mermaidEditorSheet: MermaidEditorSheetController?
    private let chrome = NSStackView()
    private let formattingSlot = FormattingBarSlot()
    private var chromeTop: NSLayoutConstraint?
    private weak var findOverlay: NSView?
    private var loadError: NSTextField?
    private var imagePasteInProgress = false
    private var pasteHint: NSTextField?

    private var lastIssuedDocVersion = 0
    private(set) var docVersion = 0
    private(set) var hasLoadedDocument = false
    var recoveryCopy: EditorRecoveryCopy? {
        EditorRecoveryCopy(lastReceivedDraft: knownDraft, isEditorLoaded: hasLoadedDocument,
                           recoveryFailed: loadError != nil)
    }
    /// Whether the page area shows the empty page instead of a document.
    private(set) var canvas = DocumentCanvasState()
    private var emptyStatePage: EmptyDocumentStateView?
    private(set) var isComposing = false
    private var compositionRevision = 0
    private(set) var mode = EditorMode.wysiwyg
    private(set) var formatting: EditorFormattingState?
    private(set) var headings: [EditorOutline.Heading] = []
    private(set) var activeHeadingIndex = -1
    private(set) var pageZoom = TextSizeSetting.currentZoom
    private(set) var scrollPosition: CGFloat = 0

    var onContentChange: ((Bool) -> Void)?
    var onDirtyChange: ((Bool) -> Void)?
    var onCompositionChange: ((Bool) -> Void)?
    var onSelectionChange: ((EditorFormattingState, String) -> Void)?
    var onOutlineChange: ((EditorOutline) -> Void)?
    var onActiveHeadingChange: ((Int) -> Void)?
    var onModeChange: (() -> Void)?
    var onLoad: (() -> Void)?
    var onOpenMarkdownLink: ((URL, Bool) -> Void)?

    override func loadView() {
        let container = EditorSurfaceView()
        container.appearanceChanged = { [weak self] in self?.applyAppearance() }
        container.pasteImageShortcut = { [weak self] in
            guard let self, self.ownsFirstResponder, self.view.window?.attachedSheet == nil else { return false }
            return self.pasteImages(from: .general)
        }
        view = container

        let config = EditorWebConfiguration.make()
        config.setURLSchemeHandler(assetScheme, forURLScheme: MarkdownAssetScheme.scheme)
        let messages = EditorMessageHandler(owner: self)
        config.userContentController.add(messages, name: "taroEditor")
        config.userContentController.add(messages, name: "taroScroll")
        webView = WKWebView(frame: .zero, configuration: config)
        container.editorView = webView
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)

        chrome.orientation = .vertical
        chrome.alignment = .width
        chrome.spacing = 0
        // The formatting row is reserved up front and stays in the stack in
        // every mode, so switching modes never resizes the chrome and never
        // moves the page top.
        chrome.addArrangedSubview(formattingSlot)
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
        refreshActiveHeading()
    }

    func installFindOverlay(_ overlay: NSView) {
        loadViewIfNeeded()
        if findOverlay === overlay { return }
        findOverlay?.removeFromSuperview()
        findOverlay = overlay
        EditorOverlayLayout.pinFindOverlay(
            overlay,
            in: view,
            above: emptyStatePage ?? webView,
            topAnchorView: webView
        )
    }

    func installFormattingBar(_ bar: NSView) {
        formattingSlot.host(bar)
    }

    func removeFormattingBar() {
        formattingSlot.host(nil)
    }

    func load(markdown: String, fileURL: URL?, mode: EditorMode = .wysiwyg) {
        loadViewIfNeeded()
        hideEmptyStatePage()
        if knownMarkdown == nil || sourceURL?.standardizedFileURL != fileURL?.standardizedFileURL {
            processRestartBudget = EditorProcessRestartBudget()
        }
        loadError?.removeFromSuperview()
        loadError = nil
        knownMarkdown = markdown
        knownDraft = nil
        setAssetBase(fileURL)
        self.mode = mode
        scrollPosition = 0
        if !bridgeReady && bundleNavigation == nil { didRetryBundleLoad = false }
        queueDocumentLoad()
    }

    private func queueDocumentLoad() {
        invalidateDocument()
        needsDocumentLoad = knownMarkdown != nil
        guard !processRestartBudget.isExhausted else { showLoadError(); return }
        if bridgeReady { loadPendingDocument() }
        else if bundleNavigation == nil { bootstrapBundle() }
    }

    private func issueDocVersion() -> Int {
        lastIssuedDocVersion += 1
        return lastIssuedDocVersion
    }

    private func invalidateDocument() {
        codeLanguagePopover?.close()
        codeLanguagePopover = nil
        imageSizePopover?.close()
        imageSizePopover = nil
        docVersion = issueDocVersion()
        mermaidEditorSheet?.cancel(nil)
        pendingReloadVersion = nil
        queuedReloadEvents.removeAll()
        hasLoadedDocument = false
        isComposing = false
        formatting = nil
        headings = []
        activeHeadingIndex = -1
        onActiveHeadingChange?(-1)
        webView?.isHidden = true
        onModeChange?()
    }

    private func bootstrapBundle() {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "EditorBundle") else {
            showLoadError()
            return
        }
        entryURL = url
        bundleNavigation = webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    private func loadPendingDocument() {
        guard needsDocumentLoad, let knownMarkdown else { return }
        needsDocumentLoad = false
        let request = EditorBridgeDocument(markdown: knownMarkdown, draftMarkdown: knownDraft, fileURL: sourceURL,
                                           mode: mode, docVersion: docVersion)
        applyAppearance()
        call("return window.__taroEditor.loadDocument(request)", ["request": request.arguments]) { [weak self] result in
            guard let self, self.docVersion == request.docVersion else { return }
            guard let state = EditorBridgeEvent.decode(result, as: LoadedState.self),
                  state.docVersion == request.docVersion else {
                self.recoverBundle()
                return
            }
            self.didRetryBundleLoad = false
            self.hasLoadedDocument = true
            self.loadError?.removeFromSuperview()
            self.loadError = nil
            self.webView.isHidden = false
            if self.scrollPosition > 0 { self.scroll(to: self.scrollPosition) }
            self.onDirtyChange?(state.dirty)
            self.applyMode(state.mode)
            self.onLoad?()
        }
    }

    func clearDocument() {
        hideEmptyStatePage()
        loadError?.removeFromSuperview()
        loadError = nil
        knownMarkdown = nil
        knownDraft = nil
        needsDocumentLoad = false
        scrollPosition = 0
        setAssetBase(nil)
        invalidateDocument()
    }

    /// Shows the empty page in place of the document: the window keeps its
    /// folder but has nothing open. Any later `load` replaces it.
    func showEmptyStatePage(onNewDocument: @escaping () -> Void, onOpenDocument: @escaping () -> Void) {
        loadViewIfNeeded()
        let page: EmptyDocumentStateView
        if let emptyStatePage {
            page = emptyStatePage
        } else {
            page = EmptyDocumentStateView()
            page.translatesAutoresizingMaskIntoConstraints = false
            if let findOverlay {
                view.addSubview(page, positioned: .below, relativeTo: findOverlay)
            } else {
                view.addSubview(page, positioned: .above, relativeTo: webView)
            }
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: chrome.bottomAnchor),
                page.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                page.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                page.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            emptyStatePage = page
        }
        page.onNewDocument = onNewDocument
        page.onOpenDocument = onOpenDocument
        page.applyTheme()
        canvas.showEmptyPage()
        page.isHidden = false
    }

    func hideEmptyStatePage() {
        canvas.showDocument()
        emptyStatePage?.isHidden = true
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
        if mode != .wysiwyg {
            codeLanguagePopover?.close()
            codeLanguagePopover = nil
            imageSizePopover?.close()
            imageSizePopover = nil
            mermaidEditorSheet?.cancel(nil)
        }
        onModeChange?()
    }

    var ownsFirstResponder: Bool {
        isViewLoaded && (view as? EditorSurfaceView)?.ownsEditorFocus == true
    }

    func focusEditor() {
        guard hasLoadedDocument, !canvas.isEmpty, mode != .readonly else { return }
        view.window?.makeFirstResponder(webView)
        call("document.querySelector('#source:not([hidden]), #editor:not([hidden]) .tiptap')?.focus({ preventScroll: true })")
    }

    func fetchMarkdown(_ completion: @escaping (String?) -> Void) {
        fetchMarkdownSnapshot { snapshot in
            if case .ready(let markdown) = snapshot { completion(markdown) }
            else { completion(nil) }
        }
    }

    func fetchMarkdownSnapshot(_ completion: @escaping (EditorMarkdownSnapshot) -> Void) {
        guard hasLoadedDocument else { completion(.unavailable); return }
        let version = docVersion
        call("""
        const editor = window.__taroEditor;
        const state = editor.getState();
        if (state.docVersion !== version) return null;
        if (state.isComposing) return { composing: true };
        return { markdown: JSON.stringify(editor.getMarkdown()) };
        """, ["version": version]) { [weak self] result in
            guard self?.docVersion == version, let payload = result as? [String: Any] else {
                completion(.unavailable)
                return
            }
            if payload["composing"] as? Bool == true {
                completion(.composing)
                return
            }
            // Keep leading U+FEFF within a JSON string during the Foundation bridge.
            guard let json = payload["markdown"] as? String,
                  let markdown = try? JSONDecoder().decode(String.self, from: Data(json.utf8)) else {
                completion(.unavailable)
                return
            }
            completion(.ready(markdown))
        }
    }

    func fetchDirty(_ completion: @escaping (Bool?) -> Void) {
        let version = docVersion
        call("""
        const state = window.__taroEditor.getState();
        return state.docVersion !== version || state.isComposing ? null : state.dirty;
        """, ["version": version]) { [weak self] result in
            completion(self?.docVersion == version ? result as? Bool : nil)
        }
    }

    func markSaved(_ markdown: String, completion: @escaping (Bool) -> Void) {
        knownMarkdown = markdown
        if knownDraft?.utf8.elementsEqual(markdown.utf8) == true { knownDraft = nil }
        guard hasLoadedDocument else {
            if bridgeReady { queueDocumentLoad() }
            onDirtyChange?(knownDraft != nil)
            completion(true)
            return
        }
        let version = docVersion
        call("return window.__taroEditor.markSaved(markdown, docVersion)", ["markdown": markdown, "docVersion": version]) { [weak self] result in
            completion(self?.docVersion == version && result as? Bool == true)
        }
    }

    func reloadDocument(markdown: String, completion: @escaping (EditorReloadResult) -> Void) {
        guard hasLoadedDocument, pendingReloadVersion == nil else { completion(.notReady); return }
        let expected = docVersion
        let next = issueDocVersion()
        let compositionRevision = compositionRevision
        pendingReloadVersion = next
        call("""
        const editor = window.__taroEditor;
        if (!editor) return { applied: false, reason: 'not-ready' };
        const result = editor.applyExternalReload(request);
        return result.applied ? { ...result, state: editor.getState(), outline: editor.getOutline() } : result;
        """, ["request": ["markdown": markdown, "expectedDocVersion": expected, "docVersion": next]]) { [weak self] result in
            guard let self, self.docVersion == expected, self.pendingReloadVersion == next else {
                completion(.versionMismatch)
                return
            }
            self.pendingReloadVersion = nil
            let queuedEvents = self.queuedReloadEvents
            self.queuedReloadEvents.removeAll()
            guard let reload = EditorBridgeEvent.decode(result, as: ReloadReply.self) else {
                completion(.notReady)
                return
            }
            guard reload.applied else {
                let reason = reload.reason ?? .notReady
                if reason == .composing, self.compositionRevision == compositionRevision { self.isComposing = true }
                completion(reason)
                return
            }
            guard let state = reload.state, let outline = reload.outline, state.docVersion == next else {
                completion(.versionMismatch)
                return
            }
            self.docVersion = next
            self.imageSizePopover?.close()
            self.activeHeadingIndex = -1
            self.onActiveHeadingChange?(-1)
            self.knownMarkdown = markdown
            self.knownDraft = nil
            self.acceptOutline(outline)
            self.formatting = state.formattingState
            self.onSelectionChange?(state.formattingState, state.selectionText)
            self.applyMode(state.mode)
            queuedEvents.forEach(self.receiveEvent)
            completion(.applied)
        }
    }

    private struct LoadedState: Decodable {
        let docVersion: Int
        let mode: EditorMode
        let dirty: Bool
        let formattingState: EditorFormattingState
        let selectionText: String
    }

    private struct ReloadReply: Decodable {
        let applied: Bool
        let reason: EditorReloadResult?
        let state: LoadedState?
        let outline: EditorOutline?
    }

    private func setAssetBase(_ fileURL: URL?) {
        sourceURL = fileURL
        assetBase = fileURL?.deletingLastPathComponent()
        assetScheme.setBaseURL(assetBase)
    }

    func sourceFileURLDidChange(_ fileURL: URL) {
        setAssetBase(fileURL)
        if let assetBase, bridgeReady {
            call("window.__taroEditor.setAssetBaseUrl(base)", ["base": MarkdownAssetResolution.baseHref(forFolder: assetBase)])
        }
    }

    func applyAppearance() {
        guard isViewLoaded else { return }
        let scheme: ThemeColorScheme = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        let colors = ThemeColorsSetting.current
        webView?.underPageBackgroundColor = colors.color(.windowBackground, scheme)
            ?? ThemeColorsSetting.defaultColor(.windowBackground, scheme)
        emptyStatePage?.applyTheme()
        guard bridgeReady else { return }
        let layout = ReaderLayoutSetting.current.editorCSS(font: .current, alignment: .current, fullWidth: ContentWidthSetting.current == .fullWidth)
        call("""
        document.getElementById('mdp-theme-overrides').textContent = themeCSS;
        document.getElementById('mdp-reader-layout').textContent = layoutCSS;
        window.__taroEditor.setTheme(scheme);
        window.__taroEditor.setZoom(zoom);
        window.__taroEditor.setLanguage(language);
        """, ["themeCSS": colors.editorOverrideCSS, "layoutCSS": layout, "scheme": scheme.rawValue,
              "zoom": Double(pageZoom), "language": AppLanguageSetting.loadedLanguage()])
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
        let (command, payload) = EditorCommandMapping.translate(nativeCommand)
        call("return window.__taroEditor.execCommand(command, payload)", ["command": command, "payload": payload]) { [weak self] _ in
            self?.focusEditor()
        }
    }

    func addFrontmatter() {
        guard hasLoadedDocument, mode == .wysiwyg else { return }
        view.window?.makeFirstResponder(webView)
        call("""
        const editor = window.__taroEditor;
        return editor.getState().docVersion === version && editor.execCommand('addFrontmatter');
        """, ["version": docVersion])
    }

    func checkFrontmatterFocus(handling command: String, completion: @escaping (Bool?) -> Void) {
        let version = docVersion
        call("""
        const editor = window.__taroEditor;
        if (editor.getState().docVersion !== version) return;
        if (!document.getElementById('frontmatter').contains(document.activeElement)) return false;
        if (command) editor.execCommand(command);
        return true;
        """, ["command": command, "version": version]) { [weak self] result in
            guard self?.docVersion == version else { completion(nil); return }
            completion(result as? Bool)
        }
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

    func pasteImages(from pasteboard: NSPasteboard) -> Bool {
        guard hasLoadedDocument, mode != .readonly,
              let items = PasteboardImageImporter.items(from: pasteboard) else { return false }
        guard let file = sourceURL else {
            showPasteHint(NSLocalizedString("Save this document before pasting images.", comment: "Image paste requires a file"))
            return true
        }
        guard !imagePasteInProgress, !isComposing, pendingReloadVersion == nil else { return true }

        imagePasteInProgress = true
        let version = docVersion
        let revision = revision
        let mode = mode
        let folder = file.deletingLastPathComponent()
        let stillCurrent = { [weak self] in
            guard let self else { return false }
            return self.hasLoadedDocument && self.docVersion == version && self.revision == revision &&
                self.mode == mode && self.sourceURL == file && !self.isComposing && self.pendingReloadVersion == nil
        }
        call("return window.__taroEditor.captureSelectionBookmark()") { [weak self] value in
            guard let self else { return }
            guard stillCurrent(), let bookmark = value as? [String: Any],
                  bookmark["docVersion"] as? Int == version, bookmark["mode"] as? String == mode.rawValue else {
                self.imagePasteInProgress = false
                return
            }
            let images: [PastedImage]
            do {
                images = try items.map { try $0.image() }
            } catch {
                self.imagePasteInProgress = false
                self.showPasteHint(NSLocalizedString("The clipboard image could not be read.", comment: "Image paste read error"))
                return
            }
            _ = FolderWriteAccess.restore(for: folder)
            FolderWriteAccess.withAccess(to: folder, presenting: self.view.window, {
                guard stillCurrent() else { throw CocoaError(.userCancelled) }
                return try AttachmentStoragePolicy.pastedImages.save(images, for: file)
            }, then: { urls in
                let paths = urls.compactMap { MarkdownAssetResolution.markdownPath(for: $0, from: file) }
                guard stillCurrent(), paths.count == urls.count, let first = paths.first else {
                    AttachmentStoragePolicy.remove(urls)
                    self.imagePasteInProgress = false
                    return
                }
                let action: [String: Any] = ["type": "insertImage", "src": first, "alt": "",
                                             "additionalSources": Array(paths.dropFirst())]
                self.call("return window.__taroEditor.applyAtBookmark(bookmark, action)",
                          ["bookmark": bookmark, "action": action]) { result in
                    self.imagePasteInProgress = false
                    // A missing reply can also mean the insertion ran before the WebView reloaded.
                    if result as? Bool == false { AttachmentStoragePolicy.remove(urls) }
                }
            }, cancel: { self.imagePasteInProgress = false })
        }
        return true
    }

    private func showPasteHint(_ message: String) {
        pasteHint?.removeFromSuperview()
        let label = NSTextField(labelWithString: message)
        label.backgroundColor = .windowBackgroundColor
        label.drawsBackground = true
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
        ])
        pasteHint = label
        NSAccessibility.post(element: view, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak label] in
            guard let label, self?.pasteHint === label else { return }
            label.removeFromSuperview()
            self?.pasteHint = nil
        }
    }

    func scrollToHeading(_ index: Int) {
        call("return window.__taroEditor.scrollToHeading(index)", ["index": index])
    }

    func refreshActiveHeading() {
        guard hasLoadedDocument else { return }
        let version = docVersion
        call("""
        const editor = window.__taroEditor;
        return editor.getState().docVersion === version ? editor.getActiveHeading() : null;
        """, ["version": version]) { [weak self] result in
            guard let self, self.docVersion == version,
                  let index = result as? Int, index >= -1 else { return }
            self.activeHeadingIndex = index
            self.onActiveHeadingChange?(index)
        }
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
        call("return window.__taroEditor.moveHeading(backwards)", ["backwards": backwards])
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
            guard !bridgeReady, !processRestartBudget.isExhausted else { return }
            bridgeReady = true
            call("""
            const source = document.getElementById('source');
            const report = () => window.webkit.messageHandlers.taroScroll.postMessage(source.hidden ? scrollY : source.scrollTop);
            window.addEventListener('scroll', report, { passive: true });
            source.addEventListener('scroll', report, { passive: true });
            """)
            loadPendingDocument()
        case .dirtyChanged:
            if let dirty = payload.dirty { onDirtyChange?(dirty) }
        case .contentChanged:
            guard let dirty = payload.dirty else { return }
            knownDraft = dirty ? payload.markdown : nil
            revision += 1
            onContentChange?(dirty)
        case .compositionChanged:
            guard let isComposing = payload.isComposing else { return }
            compositionRevision += 1
            self.isComposing = isComposing
            onCompositionChange?(isComposing)
        case .selectionChanged:
            guard let state = payload.formattingState else { return }
            formatting = state
            onSelectionChange?(state, payload.selectionText ?? "")
        case .outlineChanged:
            guard let items = payload.items else { return }
            acceptOutline(EditorOutline(docVersion: docVersion, items: items))
        case .activeHeadingChanged:
            guard let index = payload.index, index >= -1 else { return }
            activeHeadingIndex = index
            onActiveHeadingChange?(index)
        case .modeChanged:
            if let mode = payload.mode { applyMode(mode) }
        case .linkClicked:
            if let href = payload.href {
                openLink(href, resolvedHref: payload.resolvedHref, openInNewTab: payload.openInNewTab ?? false)
            }
        case .codeLanguageClicked:
            guard mode == .wysiwyg, let pos = payload.pos, let language = payload.language,
                  let rect = payload.rect else { return }
            showCodeLanguagePopover(pos: pos, language: language, viewportRect: rect)
        case .imageSizeClicked:
            guard mode == .wysiwyg, let pos = payload.pos, let rect = payload.rect,
                  let naturalWidth = payload.naturalWidth else { return }
            showImageSizePopover(pos: pos, width: payload.width, naturalWidth: naturalWidth, viewportRect: rect)
        case .mermaidEditClicked:
            guard mode == .wysiwyg, let pos = payload.pos, let source = payload.source else { return }
            showMermaidEditor(pos: pos, source: source)
        case .copyCode:
            guard mode != .source else { return }
            event.copyCode(to: .general)
        case .contentError:
            logger.error("TipTap returned to source mode: \(payload.message ?? "Unknown error", privacy: .private)")
        }
    }

    private func showCodeLanguagePopover(pos: Int, language: String, viewportRect: EditorViewportRect) {
        codeLanguagePopover?.close()
        codeLanguagePopover = nil
        let picker = CodeLanguagePopoverController()
        let version = docVersion
        let anchor = viewportRect.appKitRect(viewHeight: webView.bounds.height, isFlipped: webView.isFlipped)
        picker.onSelect = { [weak self] language in
            self?.setCodeBlockLanguage(language, pos: pos, docVersion: version)
        }
        picker.onClose = { [weak self, weak picker] in
            guard let self else { return }
            if self.codeLanguagePopover === picker { self.codeLanguagePopover = nil }
            self.focusEditor()
        }
        codeLanguagePopover = picker
        picker.show(relativeTo: anchor, of: webView, language: language)
    }

    private func setCodeBlockLanguage(_ language: String, pos: Int, docVersion version: Int) {
        guard hasLoadedDocument, mode == .wysiwyg, docVersion == version else { return }
        call("return window.__taroEditor.setCodeBlockLanguage(docVersion, pos, language)",
             ["docVersion": version, "pos": pos, "language": language]) { [weak self] result in
            guard let self, self.docVersion == version else { return }
            if result as? Bool != true { NSSound.beep() }
        }
    }

    private func showImageSizePopover(pos: Int, width: Int?, naturalWidth: Int, viewportRect: EditorViewportRect) {
        guard hasLoadedDocument, webView.window != nil, pendingReloadVersion == nil else { return }
        codeLanguagePopover?.close()
        imageSizePopover?.close()
        let picker = ImageSizePopoverController(width: width, naturalWidth: naturalWidth)
        let version = docVersion
        let revision = revision
        let anchor = viewportRect.appKitRect(viewHeight: webView.bounds.height, isFlipped: webView.isFlipped)
        picker.onApply = { [weak self] width in
            guard let self, self.hasLoadedDocument, self.mode == .wysiwyg else { return }
            guard self.docVersion == version, self.revision == revision,
                  self.pendingReloadVersion == nil else { NSSound.beep(); return }
            self.call("return window.__taroEditor.setImageWidth(docVersion, pos, width)",
                      ["docVersion": version, "pos": pos, "width": width.map { $0 as Any } ?? NSNull()]) { [weak self] result in
                guard self?.docVersion == version else { return }
                if result as? Bool != true { NSSound.beep() }
            }
        }
        picker.onClose = { [weak self, weak picker] in
            guard let self, self.imageSizePopover === picker else { return }
            self.imageSizePopover = nil
            self.focusEditor()
        }
        imageSizePopover = picker
        picker.show(relativeTo: anchor, of: webView)
    }

    private func showMermaidEditor(pos: Int, source: String) {
        guard hasLoadedDocument, mermaidEditorSheet == nil,
              let parent = view.window, parent.attachedSheet == nil else { return }
        codeLanguagePopover?.close()
        let sheet = MermaidEditorSheetController(source: source)
        let version = docVersion
        let revision = revision
        sheet.onClose = { [weak self] updatedSource in
            guard let self else { return }
            self.mermaidEditorSheet = nil
            guard self.hasLoadedDocument, self.mode == .wysiwyg else { return }
            self.focusEditor()
            guard let updatedSource else { return }
            guard self.docVersion == version, self.revision == revision else { NSSound.beep(); return }
            self.call("return window.__taroEditor.setMermaidSource(docVersion, pos, source)",
                      ["docVersion": version, "pos": pos, "source": updatedSource]) { [weak self] result in
                guard self?.docVersion == version else { return }
                if result as? Bool != true { NSSound.beep() }
            }
        }
        mermaidEditorSheet = sheet
        sheet.show(for: parent)
    }

    private func openLink(_ href: String, resolvedHref: String?, openInNewTab: Bool) {
        guard let target = EditorBridgeEvent.linkTarget(href: href, resolvedHref: resolvedHref, assetBase: assetBase) else { return }
        switch target {
        case .fragment(let fragment): scrollToAnchor(fragment)
        case .markdownFile(let url): onOpenMarkdownLink?(url, openInNewTab)
        case .external(let url): NSWorkspace.shared.open(url)
        case .file: break
        }
    }

    private func call(_ script: String, _ arguments: [String: Any] = [:], completion: ((Any?) -> Void)? = nil) {
        guard bridgeReady else { completion?(nil); return }
        let pageGeneration = pageGeneration
        webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { [weak self] result in
            guard self?.pageGeneration == pageGeneration else { completion?(nil); return }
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
        recoverFailedNavigation(navigation, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        recoverFailedNavigation(navigation, error: error)
    }

    private func recoverFailedNavigation(_ navigation: WKNavigation?, error: Error) {
        guard let navigation, navigation === bundleNavigation else { return }
        logger.error("Failed to load editor bundle: \(error.localizedDescription, privacy: .private)")
        recoverBundle()
    }

    private func recoverBundle(afterProcessTermination: Bool = false) {
        pageGeneration += 1
        bridgeReady = false
        bundleNavigation = nil
        invalidateDocument()
        needsDocumentLoad = knownMarkdown != nil
        guard needsDocumentLoad else { return }
        guard !processRestartBudget.isExhausted else { showLoadError(); return }
        if afterProcessTermination {
            guard processRestartBudget.allowRestart() else { showLoadError(); return }
        } else {
            guard !didRetryBundleLoad else { showLoadError(); return }
            didRetryBundleLoad = true
        }
        bootstrapBundle()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        recoverBundle(afterProcessTermination: true)
    }
}

private final class EditorMessageHandler: NSObject, WKScriptMessageHandler {
    weak var owner: EditorViewController?

    init(owner: EditorViewController) { self.owner = owner }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}
