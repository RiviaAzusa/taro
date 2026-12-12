//
//  DocumentWindowController.swift
//  md-preview
//
//  Created by Fauzaan on 4/28/26.
//

import Cocoa
import UniformTypeIdentifiers


// `NSMenuItemValidation` is load-bearing, not tidiness. `validateMenuItem` is only
// reachable from AppKit through an @objc entry point, and `NSWindowController` has
// no such method to override, so without this conformance the implementation below
// is never called: no menu item ever gets its state, and the failure is silent.
final class DocumentWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSharingServicePickerToolbarItemDelegate, NSSearchFieldDelegate, NSMenuDelegate, NSMenuItemValidation, NSToolbarItemValidation, NSPopoverDelegate {

    var fileSearchPalette: FileSearchPanelController?

    enum NavigationIntent {
        case normal
        case back
        case forward
    }

    enum EditedMarkdownSaveResult {
        case saved
        case reloaded(String)
        case cancelled
    }

    enum UnsavedEditResolution {
        case save
        case discard
        case cancel
    }

    struct HistoryEntry {
        let url: URL
        /// Scroll offset when the user navigated away; restored on back/forward.
        let scrollPosition: CGFloat
    }

    var currentFileURL: URL? { reloadSession.fileURL }
    var currentMarkdown: String? { reloadSession.diskMarkdown }
    var liveDocumentSnapshot: EditorDocumentSnapshot? {
        mainSplit?.editorViewController.documentSnapshot
            ?? currentMarkdown.map { EditorDocumentSnapshot(markdown: $0, details: nil) }
    }
    var reloadSession = DocumentReloadSession()
    var backHistory: [HistoryEntry] = []
    var forwardHistory: [HistoryEntry] = []
    weak var navigationItem: NSToolbarItemGroup?
    var fileWatcher: FileWatcher?
    private let fullscreenToolbarTheme = FullscreenToolbarTheme()
    private var chromeAppearanceObservation: NSKeyValueObservation?
    private var chromeTabCount = 1
    var isInspectorToggleSelected = false
    weak var openActionsItem: NSMenuToolbarItem?
    weak var openWithItem: NSMenuToolbarItem?
    weak var openInLLMItem: NSMenuToolbarItem?
    weak var inspectorButton: NSButton?
    weak var alwaysOnTopButton: NSButton?
    weak var editorModeItem: NSToolbarItem?
    weak var editorModeButton: EditorModeButton?
    var shouldFocusEditor = false
    var lastKnownEditorMode: EditorMode = .wysiwyg
    var editorChangeRevision = 0
    // Coalesces keystrokes into periodic inspector updates.
    var pendingInspectorRefresh: DispatchWorkItem?
    var pendingInspectorComputation: DispatchWorkItem?
    // Serial execution avoids concurrent full-document parses of rapid edits.
    let inspectorComputationQueue = DispatchQueue(label: "MarkdownPreview.inspectorComputation",
                                                  qos: .userInitiated)
    static let inspectorRefreshInterval: TimeInterval = 0.10
    var pendingNewDocument: PendingNewDocument?
    var isEditorCommitInFlight = false
    var isResolvingDocumentExit = false
    var pendingDocumentExitCompletions: [(Bool) -> Void] = []
    var pendingEditorCommitRequested = false
    var pendingCommitCompletions: [(EditorCommitOutcome) -> Void] = []
    /// The file read that may show the sidebar's loading spinner, the
    /// newest read's request ID, and the delayed work that shows it. See
    /// `scheduleFileLoadIndicator(for:)`.
    var fileLoadIndicatorURL: URL?
    var fileLoadIndicatorRequestID: UUID?
    var fileLoadIndicatorWork: DispatchWorkItem?
    var navigationRequestID: UUID?
    var autoSaveTimer: Timer?
    var autoSaveTimerID: UUID?
    var isPerformingAutomaticSave = false
    var autoSaveSession = AutoSaveSession()
    var saveFeedback = DocumentSaveFeedback() {
        didSet { updateWindowSubtitle() }
    }
    /// Drives the native titlebar subtitle while the editor contains changes
    /// that have not yet been written successfully.
    var hasUnsavedEditorChanges = false {
        didSet {
            guard oldValue != hasUnsavedEditorChanges else { return }
            if hasUnsavedEditorChanges {
                startAutoSaveTimerIfNeeded()
            } else {
                autoSaveSession = AutoSaveSession()
                if !isEditorCommitInFlight { stopAutoSaveTimer() }
            }
            documentWindow.isDocumentEdited = hasUnsavedEditorChanges
            updateWindowSubtitle()
        }
    }
    /// The formatting bar shown while editing. Not a titlebar accessory:
    /// AppKit pins the native tab bar to the bottom of the titlebar, below
    /// every accessory, so a bar mounted there sits above the tabs and its
    /// mount/unmount shoves the tab bar up and down. Instead the bar is an
    /// overlay in the content host, pinned to the window's
    /// contentLayoutGuide — always directly below the tab bar (or the
    /// toolbar when no tabs are shown), and the tab bar never moves.
    weak var editBar: NSView?
    weak var copyItem: NSToolbarItem?
    var copyFeedbackWork: DispatchWorkItem?
    /// The Themes & Settings popover while it is on screen.
    var themesPopover: NSPopover?
    var formattingPopover: NSPopover?
    /// Armed only while the themes popover is open.
    let themesPopoverEscapeMonitor = EscapeKeyMonitor()
    weak var searchField: NSSearchField?
    /// The Table of Contents / Project Navigator picker in the toolbar.
    var sidebarModeItem: NSToolbarItemGroup?
    /// The original position and spacer while sidebar-only items are removed.
    var collapsedSidebarModePlacement: SidebarToolbarItemOrder.Placement?
    var sidebarToolbarSyncInProgress = false
    var toolbarItemOrderPersistenceReady = false
    var toolbarPreferenceObservations: [NSKeyValueObservation] = []
    /// Timestamp of the last click handled by the sidebar mode picker.
    var sidebarToolbarHandledEventTimestamp: TimeInterval?
    var findBar: FindBar?
    /// Toolbar menus are filled when they open (`menuNeedsUpdate`), keyed
    /// by menu identity, so building them — app icons included — never
    /// shares the launch turn with the first frame.
    var deferredToolbarMenuBuilders: [ObjectIdentifier: () -> NSMenu] = [:]
    private(set) var isToolbarAttached = false
    /// Container for the find bar. Pinned as an overlay over the top of the
    /// web view below the formatting slot, so showing it never pushes the tab
    /// bar or reflows the document. Mounted on first search and toggled via
    /// isHidden.
    weak var findBarOverlay: NSView?
    var searchMode: SearchMode = .contains
    var pendingFindWork: DispatchWorkItem?
    /// The query of the last find, run or pending. The search field sends
    /// its action again when focus moves in or out of it, and a repeat of
    /// the same query would advance to the next match.
    var lastFindQuery = ""
    var appliedFind = DocumentFindQuery()
    static let findDebounceDelay: TimeInterval = 0.10

    var documentWindow: NSWindow {
        guard let window else {
            fatalError("DocumentWindowController accessed before its window was loaded")
        }
        return window
    }

    var markdownDocument: MarkdownDocument? {
        document as? MarkdownDocument
    }

    init() {
        let signpost = LaunchSignposts.begin("makeWindow")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Taro"
        window.animationBehavior = .default
        window.allowsToolTipsWhenApplicationIsInactive = false
        super.init(window: window)
        setupWindow()
        LaunchSignposts.end(signpost)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupWindow() {
        documentWindow.styleMask.insert(.fullSizeContentView)
        // Declared explicitly rather than left to AppKit's implicit default,
        // because Always on Top raises the window above the normal level and a
        // window that has not stated its full-screen capability is the first
        // thing AppKit stops offering Enter Full Screen to.
        documentWindow.collectionBehavior.insert(.fullScreenPrimary)
        applyAlwaysOnTopLevel(isFullScreen: false)
        documentWindow.delegate = self
        documentWindow.tabbingIdentifier = "MarkdownDocumentWindow"
        documentWindow.tabbingMode = .automatic
        let split = MainSplitViewController()
        split.onSelectFile = { [weak self] url in
            self?.present(url: url, intent: .normal, focusEditor: false)
        }
        split.onSelectPendingDocument = { [weak self] id in
            self?.showPendingDocument(id)
        }
        split.onOpenMarkdownLink = { [weak self] url, openInNewTab in
            if openInNewTab {
                self?.openInNewTab(url)
            } else if SettingsModel.shared.opensMarkdownLinksInNewWindows {
                self?.openInNewWindow(url)
            } else {
                self?.present(url: url)
            }
        }
        documentWindow.contentViewController = split
        documentWindow.setContentSize(NSSize(width: 1100, height: 720))
        documentWindow.center()
        documentWindow.setFrameAutosaveName("MainWindow")
        applyChromeTheme(refreshBackground: true)
        chromeAppearanceObservation = documentWindow.observe(\.effectiveAppearance) { [weak self] _, _ in
            // Let AppKit propagate inherited appearance to the other tabs first.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.chromeAppearanceObservation != nil else { return }
                self.applyChromeTheme()
            }
        }
    }

    /// The toolbar is attached by `display(markdown:fileURL:)`, after the
    /// document's render has been handed to WebKit, so the ~100 ms of item
    /// construction overlaps the web process starting up instead of
    /// preceding it. It also runs with `currentFileURL` set, so the Open
    /// item resolves its default app once instead of twice.
    func attachToolbarIfNeeded() {
        guard !isToolbarAttached else { return }
        isToolbarAttached = true
        LaunchSignposts.interval("attachToolbar") {
            // AppKit broadcasts item mutations between toolbars with a shared ID.
            // Collapse is per-window, so share saved preferences, not live items.
            let toolbar = NSToolbar(identifier: "MainToolbar-\(UUID().uuidString)")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = true
            toolbar.autosavesConfiguration = false
            documentWindow.toolbar = toolbar
            if let saved = UserDefaults.standard.dictionary(forKey: "MainToolbar.configuration")
                ?? UserDefaults.standard.dictionary(forKey: "NSToolbar Configuration MainToolbar") {
                toolbar.setConfiguration(saved)
            }
            documentWindow.toolbarStyle = .automatic
            restoreToolbarItemOrder(toolbar)
            replaceZoomToolbarItemIfNeeded(in: toolbar)
            migrateLegacySidebarToolbarIfNeeded(in: toolbar)
            observeAndPersistToolbarPreferences(toolbar)
            // A sidebar hidden before the toolbar existed (untitled
            // documents) has not collapsed its toolbar items yet.
            syncSidebarToolbarState()
        }
    }

    /// Applies the user's theme colors to this window: the native window
    /// background plus the preview and editor pages. Also run at setup so
    /// new windows start themed.

    func applyThemeColorsSetting() {
        applyChromeTheme(refreshBackground: true)
        mainSplit?.applyThemeColors()
        // The bars paint the page backgrounds; a theme edit changes those
        // colors without an appearance flip, so force a redraw.
        editBar?.needsDisplay = true
        findBarOverlay?.needsDisplay = true
    }

    private func applyWindowBackgroundTheme(to window: NSWindow) {
        // The window background shows through the transparent titlebar and tab bar.
        window.backgroundColor = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return ThemeColorsSetting.current.color(
                .windowBackground, isDark ? .dark : .light
            ) ?? ThemeColorsSetting.defaultColor(.windowBackground, isDark ? .dark : .light)
        }
    }

    private func applyChromeTheme(refreshBackground: Bool = false) {
        let tabGroup = documentWindow.tabGroup
        let windows = tabGroup?.windows ?? [documentWindow]
        let selected = tabGroup?.selectedWindow ?? documentWindow
        chromeTabCount = windows.count
        let colors = ThemeColorsSetting.current
        for window in windows {
            if refreshBackground { applyWindowBackgroundTheme(to: window) }
            DocumentTitlebarTheme.apply(to: window, colors: colors)
            // The tab bar lives in the selected window only; the others find
            // nothing and leave it alone.
            (window.windowController as? DocumentWindowController)?.applyTabBarTheme(colors: colors)
            if window !== selected {
                // Release the old tint before the selected toolbar can adopt its host.
                (window.windowController as? DocumentWindowController)?.fullscreenToolbarTheme.restore()
            }
        }
        (editBar as? EditAccessoryContainerView)?.updateFullscreenBackground()
        (findBarOverlay as? EditAccessoryContainerView)?.updateFullscreenBackground()
        (selected.windowController as? DocumentWindowController)?.updateFullscreenToolbarTheme()
    }

    private func updateFullscreenToolbarTheme() {
        guard documentWindow.styleMask.contains(.fullScreen) else {
            fullscreenToolbarTheme.restore()
            return
        }
        let scheme: ThemeColorScheme = documentWindow.effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        fullscreenToolbarTheme.update(
            window: documentWindow,
            color: ThemeColorsSetting.current.color(.windowBackground, scheme)
        )
    }

    /// The Liquid Glass tab bar (macOS 26) gives way to the theme's page
    /// color the way the titlebar does. AppKit re-shows parts of it on tab,
    /// selection, and key-state changes, so this runs at every window update.
    /// Window ▸ Show Tab Bar can also keep the bar visible for a single window.
    private func applyTabBarTheme(colors: ThemeColorsSetting = ThemeColorsSetting.current) {
        guard let tabGroup = documentWindow.tabGroup,
              tabGroup.isTabBarVisible || tabGroup.windows.count > 1 else { return }
        DocumentTabBarTheme.shared.update(window: documentWindow, colors: colors)
    }

    func windowDidUpdate(_ notification: Notification) {
        // AppKit has no tab-count notification. This is a fallback for changes
        // outside explicit tab attachment and key/main window notifications.
        if chromeTabCount != (documentWindow.tabGroup?.windows.count ?? 1) {
            applyChromeTheme()
            return
        }
        // Showing a single tab's bar can leave the tab count unchanged.
        applyTabBarTheme()
        // AppKit can create or replace the detached toolbar after the full-screen
        // notification. Refresh at window updates, with no timer or global scan.
        updateFullscreenToolbarTheme()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        applyChromeTheme()
    }

    func windowDidBecomeMain(_ notification: Notification) {
        applyChromeTheme()
    }

    /// `NSDocument.showWindows()` calls this after `display(markdown:fileURL:)`
    /// has already ordered the window front. AppKit's implementation would
    /// still run its tab-placement search (a window-server query, ~30 ms on
    /// the launch turn) for a window that is already on screen.
    override func showWindow(_ sender: Any?) {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(sender)
            return
        }
        super.showWindow(sender)
    }

    /// AppKit's automatic tab placement runs when NSDocument shows its
    /// windows — but this controller orders the window front itself (from
    /// makeWindowControllers, before showWindows), so the window is already
    /// visible and placement never happens on its own. Join the frontmost
    /// document window's tab group explicitly on first show instead — but
    /// only when the request has a host, when this app's own "Open documents
    /// in tabs" preference is on, or when the system
    /// "Prefer tabs when opening documents" setting asks for it. Plain
    /// opens (Finder, ⌘O, recents) otherwise get their own window.
    private func attachToExistingTabGroupIfNeeded(preferredHost: NSWindow?, placement: DocumentOpenPlacements.Request?) {
        if placement?.strategy == .newWindow {
            documentWindow.tabbingMode = .disallowed
            return
        }
        if let host = placement?.host ?? preferredHost,
           host.isVisible || host.tabGroup?.windows.contains(where: \.isVisible) == true {
            host.addTabbedWindow(documentWindow, ordered: .above)
            applyChromeTheme()
            return
        }
        if placement?.strategy == .newTab {
            // A tab request belongs to its original host, which may have closed during the read.
            documentWindow.tabbingMode = .disallowed
            return
        }
        guard !documentWindow.isVisible,
              // `orderedWindows` asks the window server; `windows` does not.
              // The first window of a launch has no host to join.
              NSApp.windows.contains(where: {
                  $0 !== documentWindow && $0.isVisible
                      && $0.tabbingIdentifier == documentWindow.tabbingIdentifier
              }),
              let host = ([NSApp.mainWindow] + NSApp.orderedWindows)
                  .compactMap({ $0 })
                  .first(where: {
                      $0 !== documentWindow
                          && $0.isVisible
                          && $0.tabbingIdentifier == documentWindow.tabbingIdentifier
                  }) else { return }

        let systemPreference: TabOpeningPolicy.SystemPreference
        switch NSWindow.userTabbingPreference {
        case .always: systemPreference = .always
        case .inFullScreen: systemPreference = .inFullScreen
        case .manual: systemPreference = .manual
        @unknown default: systemPreference = .manual
        }

        guard TabOpeningPolicy.joinsExistingTabGroup(
            opensDocumentsInTabs: TabOpeningPolicy.isEnabled,
            systemPreference: systemPreference,
            hostIsFullScreen: host.styleMask.contains(.fullScreen)
        ) else { return }
        host.addTabbedWindow(documentWindow, ordered: .above)
        applyChromeTheme()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard canChangeEditorMode || hasPendingEditorChanges else { return true }
        requestEndEditing { [weak self] success in
            guard success else { return }
            // close() skips windowShouldClose, so no re-entry loop.
            self?.documentWindow.close()
        }
        return false
    }

    override func newWindowForTab(_ sender: Any?) {
        newDocumentTab(sender)
    }

    func windowWillClose(_ notification: Notification) {
        mainSplit?.editorViewController.persistScrollPosition()
        removePendingPlaceholder()
        pendingNewDocument = nil
        navigationRequestID = nil
        replaceReloadSession(with: DocumentReloadSession())
        cancelFileLoadIndicator()
        chromeAppearanceObservation = nil
        fullscreenToolbarTheme.restore()
        fileWatcher?.cancel()
        fileWatcher = nil
        themesPopoverEscapeMonitor.stop()
        stopAutoSaveTimer()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        applyAlwaysOnTopLevel(isFullScreen: true)
        // Keep fullSizeContentView so the reveal bar floats over the content.
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        // The toolbar now has a separate AppKit host window.
        applyChromeTheme()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        applyAlwaysOnTopLevel(isFullScreen: false)
        // Back to the themed chrome.
        applyChromeTheme()
    }

    func display(markdown: String, fileURL: URL?, tabHost: NSWindow? = nil,
                 placement: DocumentOpenPlacements.Request? = nil) {
        replaceReloadSession(with: DocumentReloadSession(fileURL: fileURL, diskMarkdown: markdown))
        if fileURL == nil {
            stopAutoSaveTimer()
        }
        if let pendingNewDocument {
            let placeholder = registerPendingPlaceholder(pendingNewDocument)
            documentWindow.title = placeholder.url.deletingPathExtension().lastPathComponent
        } else {
            documentWindow.title = MarkdownDocument.displayName(for: fileURL ?? markdownDocument?.folderURL)
        }
        updateWindowSubtitle()
        shouldFocusEditor = fileURL != nil || isPendingNewDocument
        connectEditor()
        LaunchSignposts.interval("loadEditorBeforeShow") {
            renderCurrentDocument(text: markdown, fileURL: fileURL)
        }
        if let workspace = pendingNewDocument?.workspaceRoot {
            mainSplit?.openFolder(workspace, selectedFileURL: nil, revealSidebar: false)
        }
        attachToolbarIfNeeded()
        attachToExistingTabGroupIfNeeded(preferredHost: tabHost, placement: placement)
        LaunchSignposts.interval("orderFront") {
            documentWindow.makeKeyAndOrderFront(nil)
        }
        // The rest of this run-loop turn (the document controller finishing
        // the open, applicationDidFinishLaunching on a Finder launch) would
        // otherwise hold the frame back by 150–250 ms.
        LaunchSignposts.interval("commitFirstFrame") {
            CATransaction.flush()
        }
        // Tab placement is settled once the window is shown; a window opened
        // via "Open in New Window" goes back to normal tabbing afterwards
        // (it can host or join tabs on explicit request, but plain opens no
        // longer recapture it).
        documentWindow.tabbingMode = .automatic
        NSApp.activate()
        if let fileURL { startWatching(fileURL) }
        DispatchQueue.main.async { [weak self] in
            self?.finishFirstShow(fileURL: fileURL)
        }
    }

    /// Work that follows the first frame: nothing here changes what the
    /// frame already shows (the toolbar items were built with the file URL
    /// in hand), so it can take the next turn.
    private func finishFirstShow(fileURL: URL?) {
        LaunchSignposts.interval("postShow") {
            updateEditToolbarItem()
            if let fileURL {
                NSDocumentController.shared.noteNewRecentDocumentURL(fileURL)
                offerToBecomeDefaultHandlerIfNeeded()
            }
        }
    }

    func present(url: URL) {
        present(url: url, intent: .normal)
    }

    static func openController(for url: URL) -> DocumentWindowController? {
        let identity = FileSearchResults.resolvedIdentity(url)
        return NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }
            .first { $0.currentFileURL.map(FileSearchResults.resolvedIdentity) == identity }
    }

    func present(url: URL, intent: NavigationIntent, focusEditor: Bool = true, newlyCreated: Bool = false) {
        navigationRequestID = nil
        cancelFileLoadIndicator()
        let fragment = url.fragment?.removingPercentEncoding
        let url = Self.fileURLWithoutFragment(url)
        if url.isExistingDirectory {
            openFolder(url)
            return
        }
        func activateExisting() -> Bool {
            guard let target = Self.openController(for: url) else { return false }
            target.documentWindow.makeKeyAndOrderFront(nil)
            if let fragment { target.mainSplit?.scrollToAnchorWhenReady(fragment) }
            return true
        }
        guard !activateExisting(), mainSplit?.editorViewController.isComposing != true else { return }
        let requestID = scheduleFileLoadIndicator(for: url)
        navigationRequestID = requestID
        let generation = reloadSession.generation
        Task { [weak self] in
            let result = await Task.detached { Result { try MarkdownDocument.readMarkdown(from: url) } }.value
            guard let self, navigationRequestID == requestID else { return }
            cancelFileLoadIndicator()
            guard reloadSession.generation == generation, documentWindow.attachedSheet == nil,
                  !activateExisting(), mainSplit?.editorViewController.isComposing != true else { return }
            switch result {
            case .failure(let error):
                _ = await NSAlert(error: error).beginSheetModal(for: documentWindow)
            case .success(let markdown):
                requestEndEditing(forNavigation: true) { [weak self] success in
                    guard let self, success, self.navigationRequestID == requestID,
                          self.reloadSession.generation == generation, !activateExisting(),
                          self.mainSplit?.editorViewController.isComposing != true else { return }
                    self.navigationRequestID = nil
                    self.presentResolvedFile(url, intent: intent, fragment: fragment,
                                             loadedMarkdown: markdown, focusEditor: focusEditor, newlyCreated: newlyCreated)
                }
            }
        }
    }

    private func presentResolvedFile(_ url: URL, intent: NavigationIntent, fragment: String?,
                                     loadedMarkdown: String, focusEditor: Bool, newlyCreated: Bool) {
        let split = mainSplit
        let restoredScrollPosition = commitNavigation(to: url, intent: intent)

        removePendingPlaceholder()
        pendingNewDocument = nil
        replaceReloadSession(with: DocumentReloadSession(fileURL: url))
        if newlyCreated, documentWindow.firstResponder is NavigatorOutlineView {
            documentWindow.makeFirstResponder(nil)
        }
        shouldFocusEditor = focusEditor
        // The new page has no highlights, so the same query searches again.
        resetDocumentFind()
        markdownDocument?.replaceFileURL(url)
        documentWindow.title = MarkdownDocument.displayName(for: url)
        split?.clearContent()
        documentWindow.makeKeyAndOrderFront(nil)
        NSApp.activate()
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        refreshOpenWithItem()
        refreshOpenInLLMItem()
        refreshOpenActionsItem()
        updateEditToolbarItem()
        if let fragment {
            split?.prepareToScrollAfterNavigation(to: .anchor(fragment))
        } else if let restoredScrollPosition {
            split?.prepareToScrollAfterNavigation(to: .position(restoredScrollPosition))
        } else {
            split?.prepareToScrollAfterNavigation(to: nil)
        }
        applyLoadedMarkdown(loadedMarkdown, fileURL: url, newlyCreated: newlyCreated)
        startWatching(url)
        offerToBecomeDefaultHandlerIfNeeded()
    }

    /// Records the navigation in history, capturing the departing scroll
    /// offset. Returns the position to restore for back/forward, nil otherwise.
    private func commitNavigation(to url: URL, intent: NavigationIntent) -> CGFloat? {
        guard let currentFileURL else { return nil }
        let departed = HistoryEntry(
            url: currentFileURL.standardizedFileURL,
            scrollPosition: (documentWindow.contentViewController as? MainSplitViewController)?
                .previewScrollPosition ?? 0
        )
        defer { updateNavigationItem() }
        switch intent {
        case .normal:
            Self.appendHistory(departed, to: &backHistory)
            forwardHistory.removeAll()
            return nil
        case .back:
            guard let target = backHistory.last,
                  target.url == url.standardizedFileURL else { return nil }
            backHistory.removeLast()
            Self.appendHistory(departed, to: &forwardHistory)
            return target.scrollPosition
        case .forward:
            guard let target = forwardHistory.last,
                  target.url == url.standardizedFileURL else { return nil }
            forwardHistory.removeLast()
            Self.appendHistory(departed, to: &backHistory)
            return target.scrollPosition
        }
    }

    private static func appendHistory(_ entry: HistoryEntry, to history: inout [HistoryEntry]) {
        if history.last?.url == entry.url {
            // Same document again — keep one entry with the latest scroll.
            history[history.count - 1] = entry
        } else {
            history.append(entry)
        }
    }

    static func fileURLWithoutFragment(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.fragment != nil else { return url }
        components.fragment = nil
        return components.url ?? url
    }

    func replaceReloadSession(with session: DocumentReloadSession) {
        let reloadCompletions = reloadSession.replace(with: session)
        // Invalidate the old commit before its callbacks can see the new session.
        let commitCompletions = pendingCommitCompletions
        pendingCommitCompletions.removeAll()
        pendingEditorCommitRequested = false
        isEditorCommitInFlight = false
        isPerformingAutomaticSave = false
        stopAutoSaveTimer()
        autoSaveSession = AutoSaveSession()
        saveFeedback.reset()
        commitCompletions.forEach { $0(.failed) }
        reloadCompletions.forEach { $0(false) }
    }

    func startWatching(_ url: URL) {
        let url = url.standardizedFileURL
        let generation = reloadSession.generation
        fileWatcher?.cancel()
        let watcher = FileWatcher(url: url) { [weak self] in
            guard let self, self.reloadSession.generation == generation, self.currentFileURL == url else { return }
            self.requestExternalRecheck()
        }
        let original = URL(fileURLWithPath: url.persistedPath)
        watcher.onRename = { [weak self] newURL in
            guard let self, self.reloadSession.generation == generation, self.currentFileURL == url else { return }
            self.handleRename(to: newURL, originalURL: original)
        }
        fileWatcher = watcher
        requestExternalRecheck()
    }

    /// The currently-open file moved (Finder rename, editor save-as, etc).
    /// Update the open URL and propagate it to the title, recent docs,
    /// Open With list, sidebar selection, and inspector — without
    /// re-rendering the WebView, since the markdown content didn't change.
    func handleRename(to newURL: URL, originalURL: URL? = nil) {
        guard let currentFileURL else { return }
        let newURL = newURL.standardizedFileURL
        mainSplit?.editorViewController.persistScrollPosition()
        ViewStateStore.shared.migrateDocument(from: originalURL ?? currentFileURL, to: newURL)
        reloadSession.move(to: newURL)
        markdownDocument?.replaceFileURL(newURL)
        documentWindow.title = MarkdownDocument.displayName(for: newURL)
        updateWindowSubtitle()
        NSDocumentController.shared.noteNewRecentDocumentURL(newURL)
        refreshOpenWithItem()
        refreshOpenInLLMItem()
        refreshOpenActionsItem()
        mainSplit?.openFileURLDidChange(newURL)
        cancelFileLoadIndicator()
        if currentMarkdown == nil { loadFile(at: newURL, silentOnFailure: true) }
        startWatching(newURL)
    }

    private func offerToBecomeDefaultHandlerIfNeeded() {
        let defaults = UserDefaults.standard
        let asked = defaults.bool(forKey: DefaultHandlerPrompt.didAskKey)
        switch DefaultHandlerPrompt.decision(hasAsked: asked,
                                             currentHandlerBundleID: DefaultHandlerPrompt.currentHandlerBundleID,
                                             ownBundleID: Bundle.main.bundleIdentifier) {
        case .skip:
            // Being the default already answers the question.
            if !asked { DefaultHandlerPrompt.markAsked(in: defaults) }
        case .ask:
            askToBecomeDefaultHandler(in: defaults)
        }
    }

    /// The reader chooses; nothing changes behind their back.
    private func askToBecomeDefaultHandler(in defaults: UserDefaults) {
        guard documentWindow.isVisible, documentWindow.attachedSheet == nil else { return }

        let alert = NSAlert()
        alert.messageText = NSLocalizedString(
            "Set Taro as the default app for Markdown files?",
            comment: "Default handler question"
        )
        alert.informativeText = NSLocalizedString(
            "Taro will open .md files when you double-click them in Finder. You can change this later in Finder.",
            comment: "Default handler question"
        )
        alert.addButton(withTitle: NSLocalizedString("Set as Default", comment: "Default handler answer"))
        alert.addButton(withTitle: NSLocalizedString("Not Now", comment: "Default handler answer"))
        DefaultHandlerPrompt.markAsked(in: defaults)
        alert.beginSheetModal(for: documentWindow) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @concurrent in
                try? await DefaultHandlerPrompt.setAsDefault()
            }
        }
    }

    /// The chrome-overlay container (formatting bar, find bar) floats over
    /// the web views, whose cursor tracking (I-beam over text, hand over
    /// links) otherwise fights the bar's buttons. The bar region always
    /// shows the plain arrow.
    ///
    /// Sequoia rows use the native titlebar material with unthemed controls.
    /// On macOS 26+, a formatting container can instead remain transparent
    /// around its native Liquid Glass groups.
    final class EditAccessoryContainerView: NSView {
        private let usesFloatingGlass: Bool
        private let usesOverlayBackdrop: Bool
        weak var cursorContentView: NSView?

        private var cursorRegion: NSRect {
            guard usesFloatingGlass else { return bounds }
            guard let cursorContentView else { return .zero }
            return convert(cursorContentView.bounds, from: cursorContentView).intersection(bounds)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            guard usesFloatingGlass, let superview else { return hit }
            return cursorRegion.contains(convert(point, from: superview)) ? hit : nil
        }
        private var fullscreenBackdrop: NSVisualEffectView?
        private var fullscreenThemeFill: NSView?

        convenience init(floatingGlass: Bool = false, overlayBackdrop: Bool = false) {
            self.init(frame: .zero, floatingGlass: floatingGlass, overlayBackdrop: overlayBackdrop)
        }

        private init(frame frameRect: NSRect, floatingGlass: Bool, overlayBackdrop: Bool) {
            usesFloatingGlass = floatingGlass
            usesOverlayBackdrop = overlayBackdrop
            super.init(frame: frameRect)
            installBackdropIfNeeded()
        }

        /// Full screen on macOS 26 and later draws the toolbar on an opaque
        /// native strip instead of frosting the page, so the rows below it
        /// use the same solid theme color as the toolbar workaround. Without a
        /// custom background, retain the native titlebar material.
        ///
        /// Overlay containers (the find bar over the web view) also use this
        /// backdrop in windowed mode so scrolling content does not bleed through.
        func updateFullscreenBackground() {
            guard !usesFloatingGlass else { return }
            if usesOverlayBackdrop {
                applyThemeOrMaterialBackdrop(material: .headerView)
                return
            }
            guard #available(macOS 26.0, *) else { return }
            if window?.styleMask.contains(.fullScreen) == true {
                applyThemeOrMaterialBackdrop(material: .titlebar)
            } else {
                fullscreenBackdrop?.isHidden = true
                fullscreenThemeFill?.isHidden = true
            }
        }

        private func applyThemeOrMaterialBackdrop(material: NSVisualEffectView.Material) {
            let scheme: ThemeColorScheme = effectiveAppearance
                .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
            if let color = ThemeColorsSetting.current.color(.windowBackground, scheme) {
                if fullscreenThemeFill == nil {
                    let fill = NSView(frame: bounds)
                    fill.wantsLayer = true
                    fill.autoresizingMask = [.width, .height]
                    addSubview(fill, positioned: .below, relativeTo: subviews.first)
                    fullscreenThemeFill = fill
                }
                fullscreenThemeFill?.layer?.backgroundColor = color.cgColor
                fullscreenThemeFill?.isHidden = false
                fullscreenBackdrop?.isHidden = true
                return
            }
            fullscreenThemeFill?.isHidden = true
            if fullscreenBackdrop == nil {
                let backdrop = NSVisualEffectView(frame: bounds)
                backdrop.material = material
                backdrop.blendingMode = .withinWindow
                backdrop.state = .followsWindowActiveState
                backdrop.autoresizingMask = [.width, .height]
                addSubview(backdrop, positioned: .below, relativeTo: subviews.first)
                fullscreenBackdrop = backdrop
            } else {
                fullscreenBackdrop?.material = material
            }
            fullscreenBackdrop?.isHidden = false
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateFullscreenBackground()
        }

        override init(frame frameRect: NSRect) {
            usesFloatingGlass = false
            usesOverlayBackdrop = false
            super.init(frame: frameRect)
            installBackdropIfNeeded()
        }

        required init?(coder: NSCoder) {
            usesFloatingGlass = false
            usesOverlayBackdrop = false
            super.init(coder: coder)
            installBackdropIfNeeded()
        }

        private func installBackdropIfNeeded() {
            if usesOverlayBackdrop {
                updateFullscreenBackground()
                return
            }
            if #unavailable(macOS 26.0), fullscreenBackdrop == nil {
                let backdrop = NSVisualEffectView(frame: bounds)
                backdrop.material = .titlebar
                backdrop.blendingMode = .withinWindow
                backdrop.state = .followsWindowActiveState
                backdrop.autoresizingMask = [.width, .height]
                addSubview(backdrop)
                fullscreenBackdrop = backdrop
            }
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            // Only the controls and their inter-group gaps own the cursor.
            // The remaining transparent row belongs to the document.
            addCursorRect(cursorRegion, cursor: .arrow)
        }

        // First install: the cursor rect is computed while the accessory
        // has no frame yet and nothing re-invalidates it, so the web view's
        // cursor wins between the buttons until the bar is reinstalled.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateFullscreenBackground()
            window?.invalidateCursorRects(for: self)
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            window?.invalidateCursorRects(for: self)
        }

        override func cursorUpdate(with event: NSEvent) {
            if cursorRegion.contains(convert(event.locationInWindow, from: nil)) {
                NSCursor.arrow.set()
            }
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            cursorUpdate(with: event)
        }

        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            cursorUpdate(with: event)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas where area.owner === self {
                removeTrackingArea(area)
            }
            addTrackingArea(NSTrackingArea(
                rect: cursorRegion,
                options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved,
                          .activeInKeyWindow, .enabledDuringMouseDrag],
                owner: self
            ))
        }
    }

}
