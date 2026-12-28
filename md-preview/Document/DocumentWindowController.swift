import Cocoa

private final class DocumentWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, EditorToolbarBackdrop.beginDrag(in: self, with: event) {
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let host = windowController as? DocumentWindowController, attachedSheet == nil {
            let key = ShortcutBinding(event: event)
            if key == ShortcutBinding("z") || key == ShortcutBinding("z", [.command, .shift]) {
                let redo = key.modifiers.contains(.shift)
                if host.handlesTabHistory(redo: redo) {
                    host.performTabHistory(redo: redo)
                    return true
                }
            } else if let command = ShortcutRegistry.byID["reopenClosedTab"],
                      ShortcutStore.shared.bindings(for: command).contains(key), host.canReopenTab {
                host.reopenTab()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// One AppKit window and toolbar for the lifetime of a tab group.
/// NSDocumentController retains the documents, whose sessions retain this host.
final class DocumentWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSharingServicePickerToolbarItemDelegate, NSMenuDelegate, NSMenuItemValidation, NSToolbarItemValidation, NSPopoverDelegate {

    let mainSplit = MainSplitViewController()
    let previewEscape = EscapeKeyMonitor()
    struct Member { weak var session: DocumentSession? }
    var members: [Member] = []
    weak var selected: DocumentSession?
    let closer = TabCloseSequence()
    var closedTabs = ClosedTabHistory<DocumentSession.HistoryEntry?>()
    var openingClosedTab = false
    var installingClosedTab = false
    let accessory = DocumentTabAccessory()
    let store = PinnedTabsStore.shared
    var alwaysVisible = false { didSet { refresh() } }

    var currentFileURL: URL? { selected?.currentFileURL }
    var isPendingNewDocument: Bool { selected?.isPendingNewDocument == true }
    var liveDocumentSnapshot: EditorDocumentSnapshot? { selected?.liveDocumentSnapshot }
    var editorMode: EditorMode { selected?.editorMode ?? .wysiwyg }
    var canChangeEditorMode: Bool { !mainSplit.isPreviewing && selected?.canChangeEditorMode == true }
    var projectRootURL: URL? { selected?.projectRootURL }
    var backHistory: [DocumentSession.HistoryEntry] { selected?.backHistory ?? [] }
    var forwardHistory: [DocumentSession.HistoryEntry] { selected?.forwardHistory ?? [] }

    weak var navigationItem: NSToolbarItemGroup?
    private let fullscreenToolbarTheme = FullscreenToolbarTheme()
    private var chromeAppearanceObservation: NSKeyValueObservation?
    private var accessibilityDisplayObserver: NSObjectProtocol?
    var isInspectorToggleSelected = false
    weak var openActionsItem: NSMenuToolbarItem?
    weak var openWithItem: NSMenuToolbarItem?
    weak var openInLLMItem: NSMenuToolbarItem?
    weak var inspectorButton: NSButton?
    weak var alwaysOnTopButton: NSButton?
    weak var editorModeItem: NSToolbarItem?
    weak var editorModeButton: EditorModeButton?
    weak var copyItem: NSToolbarItem?
    var copyFeedbackWork: DispatchWorkItem?
    /// The Themes & Settings popover while it is on screen.
    var themesPopover: NSPopover?
    var exportPopover: NSPopover?
    let exportEscapeMonitor = EscapeKeyMonitor()
    var exportingPDF = false { didSet { updateExportPDFItem() } }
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
    /// Toolbar menus are filled when they open (`menuNeedsUpdate`), keyed
    /// by menu identity, so building them — app icons included — never
    /// shares the launch turn with the first frame.
    var deferredToolbarMenuBuilders: [ObjectIdentifier: () -> NSMenu] = [:]
    private(set) var isToolbarAttached = false
    var documentWindow: NSWindow {
        guard let window else {
            fatalError("DocumentWindowController accessed before its window was loaded")
        }
        return window
    }

    init() {
        let signpost = LaunchSignposts.begin("makeWindow")
        let window = DocumentWindow(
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
        documentWindow.tabbingMode = .disallowed
        configureTabs()
        mainSplit.navigator.onPreviewFile = { [weak self] url in self?.previewFile(url) }
        documentWindow.contentViewController = DocumentContentController(split: mainSplit)
        documentWindow.setContentSize(NSSize(width: 1100, height: 720))
        documentWindow.center()
        documentWindow.setFrameAutosaveName("MainWindow")
        applyChromeTheme(refreshBackground: true)
        observeWindowAppearance()
    }

    func observeWindowAppearance() {
        chromeAppearanceObservation = documentWindow.observe(\.effectiveAppearance) { [weak self] _, _ in
            // Let AppKit propagate inherited appearance to the other tabs first.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.chromeAppearanceObservation != nil else { return }
                self.applyChromeTheme()
            }
        }
        accessibilityDisplayObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyThemeColorsSetting()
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

    func applyThemeColorsSetting() {
        applyChromeTheme(refreshBackground: true)
        for session in sessions {
            session.panes.applyThemeColors()
            session.findBarOverlay?.needsDisplay = true
        }
    }

    private func applyWindowBackgroundTheme(to window: NSWindow) {
        let surface = ThemeSurfaceSetting.current
        let colors = ThemeColorsSetting.current
        let isFullScreen = window.styleMask.contains(.fullScreen)
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let activeGlass = surface.usesGlassBackdrop && !isFullScreen && !reduceTransparency

        if let content = window.contentViewController as? DocumentContentController {
            content.applyBackdrop(surface: surface, colors: colors, isFullScreen: isFullScreen)
        }

        if activeGlass {
            if window.isOpaque { window.isOpaque = false }
            window.backgroundColor = .clear
        } else {
            if !window.isOpaque { window.isOpaque = true }
            // The window background shows through the transparent titlebar and tab bar.
            window.backgroundColor = NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return ThemeColorsSetting.current.color(
                    .windowBackground, isDark ? .dark : .light
                ) ?? ThemeColorsSetting.defaultColor(.windowBackground, isDark ? .dark : .light)
            }
        }
    }

    private func applyChromeTheme(refreshBackground: Bool = false) {
        let surface = ThemeSurfaceSetting.current
        if refreshBackground || surface.usesGlassBackdrop {
            applyWindowBackgroundTheme(to: documentWindow)
        }
        DocumentTitlebarTheme.apply(to: documentWindow, colors: ThemeColorsSetting.current, surface: surface)
        refresh()
        selected?.findBarOverlay?.updateBackground()
        updateFullscreenToolbarTheme()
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

    func windowDidUpdate(_ notification: Notification) {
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

    static func destination(preferredHost: NSWindow?, placement: DocumentOpenPlacements.Request?) -> DocumentWindowController {
        if placement?.strategy == .newWindow { return DocumentWindowController() }
        if let host = placement?.host ?? preferredHost,
           let owner = host.windowController as? DocumentWindowController,
           host.isVisible, host.attachedSheet == nil {
            return owner
        }
        guard placement?.strategy != .newTab,
              let host = ([NSApp.mainWindow] + NSApp.orderedWindows).compactMap({ $0 }).first(where: {
                  $0.isVisible && $0.attachedSheet == nil
                      && $0.windowController is DocumentWindowController
              }), let owner = host.windowController as? DocumentWindowController else {
            return DocumentWindowController()
        }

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
        ) else { return DocumentWindowController() }
        return owner
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeWindow()
        return false
    }

    /// File > Save (⌘S): save pending edits in either mode without switching modes.
    /// Intercepts the responder chain ahead of MarkdownDocument, whose
    /// NSDocument save machinery stays disabled.
    @IBAction func saveDocument(_ sender: Any?) {
        guard canChangeEditorMode || selected?.hasPendingEditorChanges == true else {
            NSSound.beep()
            return
        }
        selected?.commitEdits()
    }

    override func newWindowForTab(_ sender: Any?) {
        selected?.newDocumentTab(sender)
    }

    func windowWillClose(_ notification: Notification) {
        previewFile(nil)
        chromeAppearanceObservation = nil
        if let observer = accessibilityDisplayObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            accessibilityDisplayObserver = nil
        }
        fullscreenToolbarTheme.restore()
        themesPopoverEscapeMonitor.stop()
        exportEscapeMonitor.stop()
        exportPopover?.close()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        applyAlwaysOnTopLevel(isFullScreen: true)
        // Keep fullSizeContentView so the reveal bar floats over the content.
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        // The toolbar now has a separate AppKit host window.
        applyThemeColorsSetting()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        applyAlwaysOnTopLevel(isFullScreen: false)
        // Back to the themed chrome.
        applyThemeColorsSetting()
    }
}
