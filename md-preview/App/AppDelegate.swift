//
//  AppDelegate.swift
//  md-preview
//

import Cocoa

private extension AppearanceMode {
    var title: String {
        switch self {
        case .automatic: return NSLocalizedString("Automatic", comment: "Appearance mode")
        case .light: return NSLocalizedString("Light", comment: "Appearance mode")
        case .dark: return NSLocalizedString("Dark", comment: "Appearance mode")
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .automatic: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {

    /// The pictures of the menu items that the app adds, until they are
    /// set (`setSymbolImage`).
    private var pendingMenuItemSymbols: [(item: NSMenuItem, symbol: String, configuration: NSImage.SymbolConfiguration?)] = []
    private var didLoadMenuItemSymbols = false
    private var menuTrackingObserver: NSObjectProtocol?
    /// The first window's reading preferences, checked again when deferred
    /// settings initialization runs.
    private var launchLook: SharedLook?

    /// The values another instance can change behind this one's back; the
    /// same set `applicationDidBecomeActive` compares.
    private struct SharedLook: Equatable {
        let preset: ThemePreset
        let appearance: AppearanceMode
        let colors: ThemeColorsSetting
        let font: DocumentFontSetting
        let layout: ReaderLayoutSetting
        let alignment: TextAlignmentSetting
        let strictLineBreaks: Bool

        static func current() -> SharedLook {
            SharedLook(preset: ThemePreset.applied(),
                       appearance: AppearanceMode.current,
                       colors: ThemeColorsSetting.current,
                       font: DocumentFontSetting.current,
                       layout: ReaderLayoutSetting.current,
                       alignment: TextAlignmentSetting.current,
                       strictLineBreaks: StrictLineBreaksSetting.current)
        }
    }

    private var settingsWindowController: SettingsWindowController?
    /// Non-zero while `withCoalescedPreviewReloads` is holding reloads back.
    private var coalescedReloadDepth = 0
    private var needsCoalescedPreviewReload = false

    private weak var hideSidebarMenuItem: NSMenuItem?
    private weak var outlineMenuItem: NSMenuItem?
    private weak var filesMenuItem: NSMenuItem?
    private weak var automaticAppearanceMenuItem: NSMenuItem?
    private weak var lightAppearanceMenuItem: NSMenuItem?
    private weak var darkAppearanceMenuItem: NSMenuItem?
    private weak var normalContentWidthMenuItem: NSMenuItem?
    private weak var fullContentWidthMenuItem: NSMenuItem?
    private var isDocumentPromptScheduled = false
    private var documentPromptScheduleGeneration = 0
    private var didReceiveOpenURLsDuringLaunch = false
    /// True once `applicationDidFinishLaunching` has run. Window code reads
    /// it to tell a document opened by the launch itself from one created
    /// afterwards, such as a window AppKit restores.
    private(set) var hasFinishedLaunching = false
    private var pendingOpenURLCount = 0
    private var isTerminationSaveInProgress = false
    private var pendingTerminationSaveCount = 0
    private var terminationSaveFailed = false
    private let relauncher = AppRelauncher()

    func applicationWillFinishLaunching(_ notification: Notification) {
        LaunchSignposts.event("willFinishLaunching")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Read this synchronously: currentAppleEvent is only meaningful while
        // AppKit is dispatching the launch event, not in the deferred prompt.
        let launchedAsLoginItem = LaunchReason.isLoginItemLaunch(NSAppleEventManager.shared().currentAppleEvent)
        let signpost = LaunchSignposts.begin("didFinishLaunching")
        defer { LaunchSignposts.end(signpost) }
        let storedAppearance = AppearanceMode.current
        let appearanceMode = ThemePreset.applied().requiredAppearance ?? storedAppearance
        if appearanceMode != storedAppearance { AppearanceMode.current = appearanceMode }
        applyAppearanceMode(appearanceMode, reloadPreviews: false)
        launchLook = SharedLook.current()
        installAppearanceMenuItems()
        installContentWidthMenuItems()
        installSidebarViewMenuItems()
        installEditModeMenuItem()
        installCopyAsPlainTextMenuItem()
        installFormatMenu()
        installNewTabMenuItem()
        installSearchForDocumentMenuItem()
        installFileExportMenuItems()
        installGoMenu()
        installSelectTabMenuItems()
        installSettingsMenuItem()
        NSApp.windowsMenu?.delegate = self
        installViewMenuItemIcons()
        hasFinishedLaunching = true
        if !didReceiveOpenURLsDuringLaunch && !launchedAsLoginItem {
            scheduleDocumentPrompt(requiresNoDocuments: true)
        }
        // Leave settings initialization and menu images until after the first frame.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            self?.finishDeferredLaunch()
        }
    }

    private func finishDeferredLaunch() {
        if let launchLook {
            self.launchLook = nil
            SettingsModel.shared.refreshFromExternalSources()
            if launchLook != SharedLook.current() {
                applyAppearanceMode(ThemePreset.applied().requiredAppearance ?? AppearanceMode.current,
                                    reloadPreviews: true)
            }
        }
        loadMenuItemSymbols()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard hasFinishedLaunching, SettingsModel.hasLoadedShared else { return }
        let model = SettingsModel.shared
        let changed = model.appliedPreset != ThemePreset.applied()
            || model.appearance != AppearanceMode.current
            || model.themeColors != ThemeColorsSetting.current
            || model.documentFont != DocumentFontSetting.current
            || model.readerLayout != ReaderLayoutSetting.current
            || model.textAlignment != TextAlignmentSetting.current
            || model.strictLineBreaks != StrictLineBreaksSetting.current
        let languageChanged = model.appLanguage != AppLanguageSetting.selection()
        guard changed || languageChanged else { return }
        model.refreshFromExternalSources()
        // A language another instance saved applies on relaunch; only refresh
        // the picker. The restart offer belongs to the instance that changed it.
        guard changed else { return }
        // Repaint only when another instance changed the shared reading look.
        applyAppearanceMode(ThemePreset.applied().requiredAppearance ?? AppearanceMode.current,
                            reloadPreviews: true)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        scheduleDocumentPrompt(requiresNoDocuments: true)
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            scheduleDocumentPrompt(requiresNoDocuments: true)
            return false
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if !hasFinishedLaunching {
            didReceiveOpenURLsDuringLaunch = true
        }
        cancelScheduledDocumentPrompt()

        var malformedSchemeURLs: [URL] = []
        for incoming in urls {
            guard let url = ExternalOpenScheme.resolvedURL(opening: incoming) else {
                malformedSchemeURLs.append(incoming)
                continue
            }

            if url.isExistingDirectory {
                openFolder(url)
                continue
            }

            openDocument(at: url)
        }

        if !malformedSchemeURLs.isEmpty {
            presentUnsupportedSchemeURLAlert(malformedSchemeURLs)
            scheduleDocumentPromptIfIdle()
        }
    }

    private func openDocument(at url: URL) {
        pendingOpenURLCount += 1
        NSDocumentController.shared.openDocument(withContentsOf: url,
                                                 display: true) { [weak self] document, _, error in
            if let error {
                NSAlert(error: error).runModal()
            }
            guard let self else { return }
            self.showWindowIfNeeded(for: document)
            self.pendingOpenURLCount -= 1
            if error != nil {
                self.scheduleDocumentPromptIfIdle()
            }
        }
    }

    /// Re-offers the open panel once every open in the batch has failed —
    /// without it the app would sit windowless after a bad link or a
    /// vanished file.
    private func scheduleDocumentPromptIfIdle() {
        guard pendingOpenURLCount == 0 else { return }
        scheduleDocumentPrompt(requiresNoDocuments: true)
    }

    /// A malformed taro:// link tells the reader what shape the app
    /// expects instead of failing silently — the link usually comes from a
    /// hand-written web page, so the author is the one looking at the alert.
    private func presentUnsupportedSchemeURLAlert(_ urls: [URL]) {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Cannot open link",
                                              comment: "URL scheme error")
        alert.informativeText = String(
            format: NSLocalizedString(
                "“%@” is not a link Taro understands. Use taro://file/ followed by the absolute path of the file, for example taro://file/Users/me/notes/README.md.",
                comment: "URL scheme error"
            ),
            urls.map(\.absoluteString).joined(separator: "\n")
        )
        alert.runModal()
    }

    /// `openDocument(withContentsOf:display:)` returns an existing document
    /// unchanged. If its window was closed earlier (while the app kept
    /// running), the document has no window controllers and `display: true`
    /// does not create a window for it, so the file appears not to open.
    /// Make and show a window in that case.
    private func showWindowIfNeeded(for document: NSDocument?) {
        guard let document, document.windowControllers.isEmpty else { return }
        document.makeWindowControllers()
        document.showWindows()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        relauncher.terminationIsStarting()
        if isTerminationSaveInProgress {
            return .terminateLater
        }

        let controllers = NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? DocumentWindowController }
            .filter(\.hasPendingEditorChanges)
        guard !controllers.isEmpty else { return .terminateNow }

        isTerminationSaveInProgress = true
        pendingTerminationSaveCount = controllers.count
        terminationSaveFailed = false

        for controller in controllers {
            controller.commitPendingEditsForTermination { [weak self, weak sender] success in
                guard let self, let sender, self.isTerminationSaveInProgress else { return }
                self.terminationSaveFailed = self.terminationSaveFailed || !success
                self.pendingTerminationSaveCount -= 1
                guard self.pendingTerminationSaveCount == 0 else { return }

                let shouldTerminate = !self.terminationSaveFailed
                self.isTerminationSaveInProgress = false
                self.terminationSaveFailed = false
                sender.reply(toApplicationShouldTerminate: shouldTerminate)
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        relauncher.launchNewInstanceIfRequested()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Settings

    /// Places Settings after the About group in the application menu.
    private func installSettingsMenuItem() {
        // The app menu is always the first top-level item; its title is the
        // localized app name, so it can't be matched the way the others are.
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              appMenu.items.first(where: {
                  $0.action == #selector(showSettingsWindow(_:))
              }) == nil else { return }

        let item = NSMenuItem(title: L("Settings…"),
                              action: #selector(showSettingsWindow(_:)),
                              keyEquivalent: ",")
        item.keyEquivalentModifierMask = [.command]
        item.target = self
        let aboutIndex = appMenu.items.firstIndex {
            $0.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:))
        }
        let separatorIndex = aboutIndex.flatMap { about in
            appMenu.items[(about + 1)...].firstIndex(where: \.isSeparatorItem)
        }
        appMenu.insertItem(item, at: separatorIndex.map { $0 + 1 } ?? 0)
    }

    @objc func showSettingsWindow(_ sender: Any?) {
        finishDeferredLaunch()
        SettingsModel.shared.refreshFromExternalSources()
        SettingsModel.shared.reloadOpenTargets()
        let controller = settingsWindowController ?? SettingsWindowController()
        settingsWindowController = controller
        controller.show()
    }

    /// Offers to restart now, so a new language shows up right away rather
    /// than on the next manual launch. Deferred a turn: a modal opened inside
    /// a SwiftUI binding setter would re-enter the view update that set it.
    func offerRelaunchForLanguageChange() {
        DispatchQueue.main.async { [weak self] in
            self?.presentLanguageRelaunchAlert()
        }
    }

    /// Shown in the language the process loaded, since the new one is not
    /// loaded yet. Later keeps the saved choice for the next manual launch,
    /// which the picker's footer still describes.
    private func presentLanguageRelaunchAlert() {
        let alert = NSAlert()
        alert.messageText = L("Restart Taro to change the language?")
        alert.informativeText = L("The new language applies to menus, settings, and document controls after the app restarts.")
        alert.addButton(withTitle: L("Restart Now"))
        alert.addButton(withTitle: L("Later"))

        let respond: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.relauncher.relaunch()
        }
        if let window = settingsWindowController?.window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: respond)
        } else {
            respond(alert.runModal())
        }
    }

    /// Applies an appearance chosen in Settings, keeping the View menu's check
    /// marks and every open preview in step.
    func applyAppearanceSetting(_ mode: AppearanceMode) {
        let resolved = ThemePreset.applied().requiredAppearance ?? mode
        AppearanceMode.current = resolved
        applyAppearanceMode(resolved, reloadPreviews: true)
    }

    func applyTextAlignmentSetting(_ setting: TextAlignmentSetting) {
        guard setting != TextAlignmentSetting.current else { return }
        TextAlignmentSetting.current = setting
        reloadDocumentPreviewsForSettingChange()
    }

    func applyStrictLineBreaksSetting(_ enabled: Bool) {
        guard enabled != StrictLineBreaksSetting.current else { return }
        StrictLineBreaksSetting.current = enabled
        reloadDocumentPreviewsForSettingChange()
    }

    func applyContentWidthSetting(_ setting: ContentWidthSetting) {
        guard setting != ContentWidthSetting.current else { return }
        ContentWidthSetting.current = setting
        syncContentWidthMenuState()
        reloadDocumentPreviewsForSettingChange()
    }

    /// Applies a font chosen in Settings to every open document.
    func applyDocumentFontSetting(_ setting: DocumentFontSetting) {
        guard setting != DocumentFontSetting.current else { return }
        DocumentFontSetting.current = setting
        reloadDocumentPreviewsForSettingChange()
    }

    /// Applies reading layout chosen in Customize Theme (bold text and the
    /// spacing sliders). The values are CSS custom properties, so open pages
    /// are restyled in place rather than re-rendered — cheap enough to run on
    /// every slider tick, which is what makes the document itself the
    /// preview.
    func applyReaderLayoutSetting(_ setting: ReaderLayoutSetting) {
        guard setting != ReaderLayoutSetting.current else { return }
        ReaderLayoutSetting.current = setting
        documentWindowControllers.forEach { $0.applyReaderLayoutSetting() }
    }

    /// Pushes a text size chosen in Settings into every open document. The
    /// value is the same stored page zoom the windows already read, so this
    /// only asks them to pick it up now instead of at next launch.
    func applyTextSizeSetting(_ setting: TextSizeSetting) {
        TextSizeSetting.store(setting)
        documentWindowControllers.forEach { $0.applyTextSizeSetting() }
    }

    private var documentWindowControllers: [DocumentWindowController] {
        NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? DocumentWindowController }
    }

    /// Applies the app-wide Always on Top preference. Every open preview window
    /// takes the new level, and the Settings toggle, toolbar buttons and menu
    /// item are all driven from the one stored value, so whichever of them the
    /// reader used, the rest agree.
    func applyAlwaysOnTopSetting(_ isEnabled: Bool) {
        guard isEnabled != AlwaysOnTopPolicy.isEnabled else { return }
        AlwaysOnTopPolicy.isEnabled = isEnabled
        documentWindowControllers.forEach { $0.applyAlwaysOnTopSetting() }
        settingsWindowController?.applyWindowLevel()
        SettingsModel.shared.refreshFromExternalSources()
    }

    func applyAutoSaveIntervalSetting(_ minutes: Int) {
        AutoSaveSetting.store(minutes: minutes)
        NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? DocumentWindowController }
            .forEach { $0.applyAutoSaveIntervalSetting() }
    }

    /// Pushes theme colors chosen in Settings into every open document
    /// window — native backgrounds plus the loaded preview/editor pages.
    /// Cheap enough to run on every color-well tick.
    func applyThemeColorsSetting() {
        NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? DocumentWindowController }
            .forEach { $0.applyThemeColorsSetting() }
    }

    func refreshOpenTargetsInOpenDocuments() {
        documentWindowControllers.forEach { $0.refreshOpenTargets() }
    }

    @IBAction func openDocument(_ sender: Any?) {
        NSDocumentController.shared.openDocument(sender)
    }

    private var recentFilesPalette: FileSearchPanelController?

    @objc func searchForDocument(_ sender: Any?) {
        if let controller = activeDocumentWindowController {
            controller.searchForDocument(sender)
            return
        }
        if let palette = recentFilesPalette {
            palette.view.window?.makeKeyAndOrderFront(nil)
            return
        }
        let palette = FileSearchPanelController(projectRoot: nil)
        palette.onOpen = { url, _ in
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
        palette.onRequestOpenFolder = { NSDocumentController.shared.openDocument(nil) }
        palette.onDismiss = { [weak self] in self?.recentFilesPalette = nil }
        recentFilesPalette = palette
        palette.present(relativeTo: NSApp.mainWindow)
    }

    @IBAction func performFindPanelAction(_ sender: Any?) {
        activeDocumentWindowController?.handleFindAction(sender)
    }

    @IBAction func performTextFinderAction(_ sender: Any?) {
        activeDocumentWindowController?.handleFindAction(sender)
    }

    @objc private func toggleSidebarFromMenu(_ sender: Any?) {
        activeDocumentWindowController?.toggleSidebarFromMenu(sender)
        syncSidebarViewMenuState()
    }

    @objc private func hideSidebarFromMenu(_ sender: Any?) {
        activeDocumentWindowController?.hideSidebarFromMenu(sender)
        syncSidebarViewMenuState()
    }

    @objc private func selectOutlineMode(_ sender: Any?) {
        activeDocumentWindowController?.selectOutlineMode(sender)
        syncSidebarViewMenuState()
    }

    @objc private func selectFilesMode(_ sender: Any?) {
        activeDocumentWindowController?.selectFilesMode(sender)
        syncSidebarViewMenuState()
    }

    @objc private func selectAppearanceMode(_ sender: NSMenuItem) {
        guard ThemePreset.applied().requiredAppearance == nil else { return }
        guard let rawValue = sender.representedObject as? String,
              let mode = AppearanceMode(rawValue: rawValue),
              mode != AppearanceMode.current else { return }

        AppearanceMode.current = mode
        applyAppearanceMode(mode, reloadPreviews: true)
        SettingsModel.shared.refreshFromExternalSources()
    }

    @objc private func selectContentWidthSetting(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let setting = ContentWidthSetting(rawValue: rawValue),
              setting != ContentWidthSetting.current else { return }

        ContentWidthSetting.current = setting
        syncContentWidthMenuState()
        reloadDocumentPreviewsForSettingChange()
        SettingsModel.shared.refreshFromExternalSources()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        syncSidebarViewMenuState()
        syncAppearanceMenuState()
        syncContentWidthMenuState()
        switch menuItem.action {
        case #selector(toggleSidebarFromMenu(_:)),
             #selector(hideSidebarFromMenu(_:)),
             #selector(selectOutlineMode(_:)),
             #selector(selectFilesMode(_:)),
             #selector(performFindPanelAction(_:)),
             #selector(performTextFinderAction(_:)):
            return activeDocumentWindowController != nil
        case #selector(selectAppearanceMode(_:)):
            return ThemePreset.applied().requiredAppearance == nil
        case #selector(selectContentWidthSetting(_:)):
            return true
        case #selector(toggleEditModeFromMenu(_:)):
            return activeDocumentWindowController?.canToggleEditMode ?? false
        case #selector(toggleEditorSourceModeFromMenu(_:)):
            menuItem.state = EditorSourceModeSetting.current ? .on : .off
            return activeDocumentWindowController?.canFormatMarkdown ?? false
        case #selector(formatMarkdownFromMenu(_:)):
            return activeDocumentWindowController?.canFormatMarkdown ?? false
        case #selector(selectTabFromMenu(_:)):
            return tabWindow(forShortcut: menuItem.tag) != nil
        default:
            return true
        }
    }

    private var activeDocumentWindowController: DocumentWindowController? {
        if let controller = NSApp.keyWindow?.windowController as? DocumentWindowController {
            return controller
        }
        if let controller = NSApp.mainWindow?.windowController as? DocumentWindowController {
            return controller
        }
        return NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? DocumentWindowController }
            .first
    }

    private func scheduleDocumentPrompt(requiresNoDocuments: Bool = false) {
        guard !isOpenPanelVisible,
              !isDocumentPromptScheduled else { return }

        isDocumentPromptScheduled = true
        documentPromptScheduleGeneration += 1
        let scheduleGeneration = documentPromptScheduleGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.documentPromptScheduleGeneration == scheduleGeneration else { return }
            self.isDocumentPromptScheduled = false
            guard !requiresNoDocuments || NSDocumentController.shared.documents.isEmpty else { return }
            // A reader with a favorite folder gets that folder back, with the
            // file they read last in it, not a file chooser, when the app
            // has no window to show.
            if requiresNoDocuments, let folder = FavoriteFolders.folderForEmptyApp {
                self.reopen(folder)
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            NSDocumentController.shared.openDocument(nil)
        }
    }

    /// Shows `folder` with the last file the reader opened in it. A file
    /// that does not open leaves the folder alone in the window, with no
    /// alert: the reader did not ask for that file. A document the reader
    /// opened in the meantime keeps its own folder.
    private func reopen(_ folder: URL) {
        guard let file = FavoriteFolders.lastOpenedFile(in: folder) else {
            return openFolder(folder)
        }
        NSDocumentController.shared.openDocument(withContentsOf: file,
                                                 display: true) { [weak self] document, _, _ in
            guard let self else { return }
            guard let document else {
                if NSDocumentController.shared.documents.isEmpty { self.openFolder(folder) }
                return
            }
            self.showWindowIfNeeded(for: document)
        }
    }

    private func cancelScheduledDocumentPrompt() {
        NSApp.windows
            .compactMap { $0 as? NSOpenPanel }
            .forEach { $0.cancel(nil) }
        guard isDocumentPromptScheduled else { return }
        documentPromptScheduleGeneration += 1
        isDocumentPromptScheduled = false
    }

    /// AppKit opens a file for a print request itself, not through
    /// `application(_:open:)`, so the launch would show the file chooser
    /// on top of the document that is about to print.
    func documentOpenDidStart() {
        if !hasFinishedLaunching {
            didReceiveOpenURLsDuringLaunch = true
        } else if isDocumentPromptScheduled {
            documentPromptScheduleGeneration += 1
            isDocumentPromptScheduled = false
        }
    }

    func openFolder(_ url: URL) {
        if let controller = activeDocumentWindowController {
            controller.openFolder(url)
            return
        }

        let document = MarkdownDocument()
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
        guard let controller = document.windowControllers.first as? DocumentWindowController else {
            return
        }
        controller.openFolder(url)
    }

    private var isOpenPanelVisible: Bool {
        NSApp.windows.contains { $0 is NSOpenPanel && $0.isVisible }
    }

    private func installCopyAsPlainTextMenuItem() {
        let action = #selector(MarkdownWebView.copyAsPlainText(_:))
        for editMenu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            guard let copyIndex = editMenu.items.firstIndex(where: { $0.action == #selector(NSText.copy(_:)) })
            else { continue }
            guard !editMenu.items.contains(where: { $0.action == action }) else { return }
            // nil target: the reader handles it and enables it only while
            // article text is selected.
            let item = NSMenuItem(title: L("Copy as Plain Text"), action: action, keyEquivalent: "c")
            item.keyEquivalentModifierMask = [.command, .option, .shift]
            editMenu.insertItem(item, at: copyIndex + 1)
            return
        }
    }

    private func installNewTabMenuItem() {
        guard let fileMenu = topLevelSubmenu(matching: Self.fileMenuTitles),
              fileMenu.items.first(where: {
                  $0.action == #selector(DocumentWindowController.newDocumentTab(_:))
              }) == nil else { return }

        // nil target: resolves through the responder chain to the key
        // document window's controller, and disables itself when no
        // document window is open. Custom selector, not newWindowForTab —
        // see DocumentWindowController.newDocumentTab.
        let item = NSMenuItem(title: L("New Tab"),
                              action: #selector(DocumentWindowController.newDocumentTab(_:)),
                              keyEquivalent: "t")
        let insertIndex = fileMenu.items
            .firstIndex { $0.action == #selector(openDocument(_:)) } ?? 0
        fileMenu.insertItem(item, at: insertIndex)
    }

    private func installSelectTabMenuItems() {
        guard let windowMenu = NSApp.windowsMenu ?? topLevelSubmenu(matching: Self.windowMenuTitles),
              !windowMenu.items.contains(where: {
                  $0.action == #selector(selectTabFromMenu(_:))
              }) else { return }

        // Hidden, as in Safari: ⌘1–⌘8 select that tab and ⌘9 the last one.
        for number in 1...9 {
            let item = NSMenuItem(title: "Select Tab \(number)",
                                  action: #selector(selectTabFromMenu(_:)),
                                  keyEquivalent: String(number))
            item.tag = number
            item.target = self
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
            windowMenu.addItem(item)
        }
    }

    @objc private func selectTabFromMenu(_ sender: NSMenuItem) {
        tabWindow(forShortcut: sender.tag)?.makeKeyAndOrderFront(nil)
    }

    private func tabWindow(forShortcut number: Int) -> NSWindow? {
        guard let windows = NSApp.mainWindow?.tabGroup?.windows,
              windows.count > 1 else { return nil }
        if number == 9 { return windows.last }
        return windows.indices.contains(number - 1) ? windows[number - 1] : nil
    }

    private func installSearchForDocumentMenuItem() {
        guard let fileMenu = topLevelSubmenu(matching: Self.fileMenuTitles),
              fileMenu.items.first(where: {
                  $0.action == #selector(DocumentWindowController.searchForDocument(_:))
              }) == nil else { return }

        // nil target, as with New Tab: resolves through the responder chain to
        // the key document window's controller, which decides whether there is
        // a project to search.
        let item = NSMenuItem(title: L("Search for Document…"),
                              action: #selector(DocumentWindowController.searchForDocument(_:)),
                              keyEquivalent: "o")
        item.keyEquivalentModifierMask = [.command, .shift]
        let openIndex = fileMenu.items
            .firstIndex { $0.action == #selector(openDocument(_:)) }
        fileMenu.insertItem(item, at: openIndex.map { $0 + 1 } ?? 0)
    }

    private func installFileExportMenuItems() {
        guard let fileMenu = topLevelSubmenu(matching: Self.fileMenuTitles),
              let pdfIndex = fileMenu.items.firstIndex(where: {
                  $0.action == #selector(
                      MainSplitViewController.exportMarkdownAsPDF(_:))
              })
        else { return }

        let shareItem = NSDocumentController.shared.standardShareMenuItem()
        fileMenu.insertItem(shareItem, at: pdfIndex + 1)

        guard #available(macOS 26.0, *) else { return }
        let icons: [(item: NSMenuItem?, symbol: String)] = [
            (
                fileMenu.items.first {
                    $0.action == #selector(
                        MainSplitViewController.exportMarkdownDocument(_:))
                },
                "square.and.arrow.up.on.square"
            ),
            (
                fileMenu.items.first {
                    $0.action == #selector(
                        MainSplitViewController.exportMarkdownAsPDF(_:))
                },
                "arrow.up.document"
            ),
            (shareItem, "square.and.arrow.up"),
            (
                fileMenu.items.first {
                    $0.action == #selector(
                        MainSplitViewController.printMarkdown(_:))
                },
                "printer"
            ),
        ]
        for (item, symbol) in icons {
            guard let item else { continue }
            setSymbolImage(symbol, on: item)
        }
    }

    private func installGoMenu() {
        guard let mainMenu = NSApp.mainMenu,
              topLevelMenuItem(matching: Self.goMenuTitles) == nil else { return }

        func arrow(_ functionKey: Int) -> String {
            UnicodeScalar(functionKey).map { String(Character($0)) } ?? ""
        }

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)

        func makeItem(_ titleKey: String,
                      action: Selector,
                      keyEquivalent: String,
                      modifiers: NSEvent.ModifierFlags,
                      symbol: String) -> NSMenuItem {
            let title = L(titleKey)
            let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
            item.keyEquivalentModifierMask = modifiers
            setSymbolImage(symbol, on: item, configuration: symbolConfig)
            return item
        }

        let goTitle = L("Go")
        let menu = NSMenu(title: goTitle)

        menu.addItem(makeItem("Up",
                              action: #selector(NSResponder.scrollLineUp(_:)),
                              keyEquivalent: arrow(NSUpArrowFunctionKey),
                              modifiers: [],
                              symbol: "arrow.up"))
        menu.addItem(makeItem("Down",
                              action: #selector(NSResponder.scrollLineDown(_:)),
                              keyEquivalent: arrow(NSDownArrowFunctionKey),
                              modifiers: [],
                              symbol: "arrow.down"))
        menu.addItem(makeItem("Page Up",
                              action: #selector(NSResponder.scrollPageUp(_:)),
                              keyEquivalent: arrow(NSPageUpFunctionKey),
                              modifiers: [],
                              symbol: "chevron.up.square"))
        menu.addItem(makeItem("Page Down",
                              action: #selector(NSResponder.scrollPageDown(_:)),
                              keyEquivalent: arrow(NSPageDownFunctionKey),
                              modifiers: [],
                              symbol: "chevron.down.square"))

        menu.addItem(.separator())

        menu.addItem(makeItem("Previous Item",
                              action: #selector(MarkdownWebView.mdScrollPreviousHeading(_:)),
                              keyEquivalent: arrow(NSUpArrowFunctionKey),
                              modifiers: .option,
                              symbol: "arrow.up.document"))
        menu.addItem(makeItem("Next Item",
                              action: #selector(MarkdownWebView.mdScrollNextHeading(_:)),
                              keyEquivalent: arrow(NSDownArrowFunctionKey),
                              modifiers: .option,
                              symbol: "arrow.down.document"))

        menu.addItem(.separator())

        menu.addItem(makeItem("Top of Document",
                              action: #selector(NSResponder.scrollToBeginningOfDocument(_:)),
                              keyEquivalent: arrow(NSUpArrowFunctionKey),
                              modifiers: .command,
                              symbol: "arrow.up.to.line"))
        menu.addItem(makeItem("Bottom of Document",
                              action: #selector(NSResponder.scrollToEndOfDocument(_:)),
                              keyEquivalent: arrow(NSDownArrowFunctionKey),
                              modifiers: .command,
                              symbol: "arrow.down.to.line"))

        let goItem = NSMenuItem(title: goTitle, action: nil, keyEquivalent: "")
        goItem.submenu = menu

        let insertIndex = mainMenu.items.firstIndex(where: {
            Self.windowMenuTitles.contains($0.title)
        }) ?? mainMenu.items.count
        mainMenu.insertItem(goItem, at: insertIndex)
    }

    private func installViewMenuItemIcons() {
        guard let viewMenu = topLevelSubmenu(matching: Self.viewMenuTitles) else { return }
        let icons: [(titles: Set<String>, symbol: String)] = [
            (Self.actualSizeMenuTitles, "magnifyingglass"),
            (Self.xibTitles("mdp-zi-itm", "Zoom In"), "plus.magnifyingglass"),
            (Self.xibTitles("mdp-zo-itm", "Zoom Out"), "minus.magnifyingglass"),
            (Self.xibTitles("mdp-aot-itm", "Always on Top"), "pin")
        ]
        for (titles, symbol) in icons {
            guard let item = viewMenu.items.first(where: { titles.contains($0.title) }) else { continue }
            setSymbolImage(symbol, on: item)
        }
    }

    /// Gives a menu item its picture. During the launch the picture waits
    /// until the first frame is out (`loadMenuItemSymbols`): no menu is
    /// open in that frame, and the pictures of the menus were a read of
    /// about 5.6 MB of the system's symbol file, about 40 ms of a launch
    /// with nothing in the disk cache.
    private func setSymbolImage(_ symbol: String, on item: NSMenuItem,
                                configuration: NSImage.SymbolConfiguration? = nil) {
        guard didLoadMenuItemSymbols else {
            pendingMenuItemSymbols.append((item, symbol, configuration))
            // A menu that opens before the wait is over has its pictures.
            if menuTrackingObserver == nil {
                menuTrackingObserver = NotificationCenter.default.addObserver(
                    forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.loadMenuItemSymbols() }
                }
            }
            return
        }
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: item.title)
        if let configuration {
            image = image?.withSymbolConfiguration(configuration)
        }
        guard let image else { return }
        image.isTemplate = true
        item.image = image
    }

    /// Sets the pictures that waited for the first frame. Idempotent.
    private func loadMenuItemSymbols() {
        guard !didLoadMenuItemSymbols else { return }
        didLoadMenuItemSymbols = true
        if let menuTrackingObserver {
            NotificationCenter.default.removeObserver(menuTrackingObserver)
            self.menuTrackingObserver = nil
        }
        let pending = pendingMenuItemSymbols
        pendingMenuItemSymbols = []
        for entry in pending {
            setSymbolImage(entry.symbol, on: entry.item, configuration: entry.configuration)
        }
    }

    private func installAppearanceMenuItems() {
        guard let viewMenu = topLevelSubmenu(matching: Self.viewMenuTitles),
              viewMenu.items.first(where: {
                  Self.appearanceMenuTitles.contains($0.title)
              }) == nil else { return }

        let appearanceTitle = L("Appearance")
        let appearanceItem = NSMenuItem(title: appearanceTitle, action: nil, keyEquivalent: "")
        setSymbolImage("circle.lefthalf.filled", on: appearanceItem)

        let submenu = NSMenu(title: appearanceTitle)
        for mode in AppearanceMode.allCases {
            let item = NSMenuItem(title: mode.title,
                                  action: #selector(selectAppearanceMode(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            submenu.addItem(item)

            switch mode {
            case .automatic:
                automaticAppearanceMenuItem = item
            case .light:
                lightAppearanceMenuItem = item
            case .dark:
                darkAppearanceMenuItem = item
            }
        }
        appearanceItem.submenu = submenu
        viewMenu.insertItem(appearanceItem, at: 0)
        viewMenu.insertItem(.separator(), at: 1)
        syncAppearanceMenuState()
    }

    private func installContentWidthMenuItems() {
        guard let viewMenu = topLevelSubmenu(matching: Self.viewMenuTitles),
              viewMenu.items.first(where: {
                  Self.contentWidthMenuTitles.contains($0.title)
              }) == nil else { return }

        let widthTitle = L("Content Width")
        let widthItem = NSMenuItem(title: widthTitle, action: nil, keyEquivalent: "")
        setSymbolImage("arrow.left.and.right.text.vertical", on: widthItem)

        let submenu = NSMenu(title: widthTitle)
        for setting in ContentWidthSetting.allCases {
            let item = NSMenuItem(title: setting.title,
                                  action: #selector(selectContentWidthSetting(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = setting.rawValue
            submenu.addItem(item)

            switch setting {
            case .normal:
                normalContentWidthMenuItem = item
            case .fullWidth:
                fullContentWidthMenuItem = item
            }
        }
        widthItem.submenu = submenu
        let insertIndex = viewMenu.items
            .firstIndex(where: { Self.appearanceMenuTitles.contains($0.title) })
            .map { $0 + 1 } ?? 0
        viewMenu.insertItem(widthItem, at: insertIndex)
        syncContentWidthMenuState()
    }

    private func applyAppearanceMode(_ mode: AppearanceMode, reloadPreviews: Bool) {
        let appearance = mode.appearance
        NSApp.appearance = appearance
        for window in NSApp.windows {
            window.appearance = appearance
        }
        syncAppearanceMenuState()
        if reloadPreviews {
            reloadDocumentPreviewsForSettingChange()
        }
        // Themed chrome (titlebar treatment, sidebar accents) is resolved
        // per scheme; an appearance switch must re-apply it immediately.
        applyThemeColorsSetting()
    }

    private func syncAppearanceMenuState() {
        let mode = AppearanceMode.current
        automaticAppearanceMenuItem?.state = mode == .automatic ? .on : .off
        lightAppearanceMenuItem?.state = mode == .light ? .on : .off
        darkAppearanceMenuItem?.state = mode == .dark ? .on : .off
    }

    private func syncContentWidthMenuState() {
        let setting = ContentWidthSetting.current
        normalContentWidthMenuItem?.state = setting == .normal ? .on : .off
        fullContentWidthMenuItem?.state = setting == .fullWidth ? .on : .off
    }

    private func reloadDocumentPreviewsForSettingChange() {
        guard coalescedReloadDepth == 0 else {
            needsCoalescedPreviewReload = true
            return
        }
        NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? DocumentWindowController }
            .forEach { $0.reloadPreviewForSettingChange() }
    }

    /// Runs `body` with preview reloads held back, then issues at most one.
    /// Applying a theme preset changes colors, appearance, the reading face
    /// and the body weight, and each of those would otherwise re-render
    /// every open document on its own.
    func withCoalescedPreviewReloads(_ body: () -> Void) {
        coalescedReloadDepth += 1
        body()
        coalescedReloadDepth -= 1
        guard coalescedReloadDepth == 0, needsCoalescedPreviewReload else { return }
        needsCoalescedPreviewReload = false
        reloadDocumentPreviewsForSettingChange()
    }

    private func installSidebarViewMenuItems() {
        guard let viewMenu = topLevelSubmenu(matching: Self.viewMenuTitles) else { return }

        if let existing = viewMenu.items.first(where: {
            Self.showSidebarMenuTitles.contains($0.title)
        }) {
            viewMenu.removeItem(existing)
        }
        guard viewMenu.items.first(where: { $0.action == #selector(hideSidebarFromMenu(_:)) }) == nil else {
            return
        }

        let insertIndex = (viewMenu.items.firstIndex(where: { $0.isSeparatorItem }) ?? -1) + 1

        // Plain ⌘L: the panes below stay on ⌃⌘, and ⌘B — the chord this
        // would otherwise want — belongs to Format › Bold, which swallows it
        // even while disabled instead of falling through to this menu.
        let toggle = makeSidebarViewMenuItem(title: L("Toggle Sidebar"),
                                             symbol: "sidebar.leading",
                                             keyEquivalent: "l",
                                             modifiers: [.command],
                                             action: #selector(toggleSidebarFromMenu(_:)))
        viewMenu.insertItem(toggle, at: insertIndex)

        let hide = makeSidebarViewMenuItem(title: L("Hide Sidebar"),
                                           symbol: "sidebar.leading",
                                           keyEquivalent: "1",
                                           action: #selector(hideSidebarFromMenu(_:)))
        viewMenu.insertItem(hide, at: insertIndex + 1)
        hideSidebarMenuItem = hide

        let outline = makeSidebarViewMenuItem(title: L("Table of Contents"),
                                              symbol: "list.bullet.indent",
                                              keyEquivalent: "2",
                                              action: #selector(selectOutlineMode(_:)))
        viewMenu.insertItem(outline, at: insertIndex + 2)
        outlineMenuItem = outline

        let files = makeSidebarViewMenuItem(title: L("Project Navigator"),
                                            symbol: "folder",
                                            keyEquivalent: "3",
                                            action: #selector(selectFilesMode(_:)))
        viewMenu.insertItem(files, at: insertIndex + 3)
        filesMenuItem = files

        viewMenu.insertItem(.separator(), at: insertIndex + 4)
    }

    private func installEditModeMenuItem() {
        guard let viewMenu = topLevelSubmenu(matching: Self.viewMenuTitles),
              viewMenu.items.first(where: {
                  $0.action == #selector(toggleEditModeFromMenu(_:))
              }) == nil else { return }

        let item = NSMenuItem(title: L("Toggle Edit Mode"),
                              action: #selector(toggleEditModeFromMenu(_:)),
                              keyEquivalent: "e")
        item.keyEquivalentModifierMask = [.command]
        item.target = self

        let insertIndex = viewMenu.items.firstIndex(where: {
            Self.actualSizeMenuTitles.contains($0.title)
        }) ?? viewMenu.numberOfItems
        viewMenu.insertItem(item, at: insertIndex)

        let source = NSMenuItem(title: L("Show Markdown Source"),
                                action: #selector(toggleEditorSourceModeFromMenu(_:)),
                                keyEquivalent: "e")
        source.keyEquivalentModifierMask = [.command, .shift]
        source.target = self
        viewMenu.insertItem(source, at: insertIndex + 1)
        viewMenu.insertItem(.separator(), at: insertIndex + 2)
    }

    @objc private func toggleEditModeFromMenu(_ sender: Any?) {
        activeDocumentWindowController?.toggleEditMode()
    }

    /// One app-wide choice: every open editor switches, and edit mode opens
    /// in the same style next time.
    @objc private func toggleEditorSourceModeFromMenu(_ sender: Any?) {
        toggleEditorSourceMode()
    }

    func toggleEditorSourceMode() {
        EditorSourceModeSetting.current.toggle()
        documentWindowControllers.forEach { $0.applyEditorSourceModeSetting() }
    }

    private func installFormatMenu() {
        guard let mainMenu = NSApp.mainMenu,
              topLevelMenuItem(matching: Self.formatMenuTitles) == nil else { return }

        func item(_ titleKey: String,
                  command: String,
                  key: String = "",
                  modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
            let item = NSMenuItem(title: L(titleKey),
                                  action: #selector(formatMarkdownFromMenu(_:)),
                                  keyEquivalent: key)
            item.target = self
            item.representedObject = command
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        let formatTitle = L("Format")
        let menu = NSMenu(title: formatTitle)
        // ⇧⌘3/4/5 are captured system-wide for screenshots and ⌘` cycles
        // app windows (HIG), so headings live on ⌥⌘ and inline code on
        // ⇧⌘M — Apple Notes' Monostyled shortcut.
        menu.addItem(item("Body", command: "h0", key: "0", modifiers: [.option, .command]))
        menu.addItem(item("Heading 1", command: "h1", key: "1", modifiers: [.option, .command]))
        menu.addItem(item("Heading 2", command: "h2", key: "2", modifiers: [.option, .command]))
        menu.addItem(item("Heading 3", command: "h3", key: "3", modifiers: [.option, .command]))
        menu.addItem(.separator())
        menu.addItem(item("Bold", command: "bold", key: "b"))
        menu.addItem(item("Italic", command: "italic", key: "i"))
        menu.addItem(item("Strikethrough", command: "strikethrough", key: "x", modifiers: [.shift, .command]))
        menu.addItem(item("Inline Code", command: "code", key: "m", modifiers: [.shift, .command]))
        menu.addItem(item("Link", command: "link", key: "k"))
        menu.addItem(.separator())
        menu.addItem(item("Bulleted List", command: "bulletList", key: "7", modifiers: [.shift, .command]))
        menu.addItem(item("Numbered List", command: "orderedList", key: "9", modifiers: [.shift, .command]))
        menu.addItem(item("Checklist", command: "taskList", key: "l", modifiers: [.shift, .command]))
        menu.addItem(item("Block Quote", command: "quote", key: "'"))

        let rootItem = NSMenuItem(title: formatTitle, action: nil, keyEquivalent: "")
        rootItem.submenu = menu
        let insertIndex = mainMenu.items.firstIndex(where: {
            Self.viewMenuTitles.contains($0.title)
        }) ?? mainMenu.items.count
        mainMenu.insertItem(rootItem, at: insertIndex)
    }

    /// A copy of a menu bar item for a context menu. The title, command,
    /// and target stay those of the menu bar, so the copy runs and
    /// validates as the original does. The shortcuts go: a context menu
    /// shows none.
    private func contextMenuCopy(of item: NSMenuItem?) -> NSMenuItem? {
        guard let copy = item?.copy() as? NSMenuItem else { return nil }
        copy.keyEquivalent = ""
        copy.submenu?.items.forEach { $0.keyEquivalent = "" }
        return copy
    }

    /// The Format menu, as a submenu.
    func makeFormatContextMenuItem() -> NSMenuItem? {
        contextMenuCopy(of: topLevelMenuItem(matching: Self.formatMenuTitles))
    }

    /// The named Format commands, each as its own item.
    func makeFormatContextMenuItems(commands: [String]) -> [NSMenuItem] {
        let items = topLevelSubmenu(matching: Self.formatMenuTitles)?.items ?? []
        return commands.compactMap { command in
            contextMenuCopy(of: items.first { $0.representedObject as? String == command })
        }
    }

    /// Find… of Edit > Find, without an icon.
    func makeFindContextMenuItem() -> NSMenuItem? {
        let find = NSApp.mainMenu?.firstItem {
            $0.action == #selector(performFindPanelAction(_:))
                && $0.tag == NSTextFinder.Action.showFindInterface.rawValue
        }
        guard let item = contextMenuCopy(of: find) else { return nil }
        item.image = nil
        if #available(macOS 27.0, *) {
            item.preferredImageVisibility = .hidden
        }
        return item
    }

    @objc private func formatMarkdownFromMenu(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? String else { return }
        activeDocumentWindowController?.formatMarkdown(command)
    }

    private func makeSidebarViewMenuItem(title: String,
                                         symbol: String,
                                         keyEquivalent: String,
                                         modifiers: NSEvent.ModifierFlags = [.control, .command],
                                         action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        // ⌃⌘ like Safari's sidebar panes; ⌥⌘1–3 belong to Format headings.
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        setSymbolImage(symbol, on: item)
        return item
    }

    private func syncSidebarViewMenuState() {
        guard let state = activeDocumentWindowController?.sidebarMenuState else {
            hideSidebarMenuItem?.state = .off
            outlineMenuItem?.state = .off
            filesMenuItem?.state = .off
            return
        }
        hideSidebarMenuItem?.state = state.sidebarVisible ? .off : .on
        outlineMenuItem?.state = (state.sidebarVisible && state.mode == .outline) ? .on : .off
        filesMenuItem?.state = (state.sidebarVisible && state.mode == .files) ? .on : .off
    }

    private func L(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }

    private func topLevelMenuItem(matching titles: Set<String>) -> NSMenuItem? {
        NSApp.mainMenu?.items.first { titles.contains($0.title) }
    }

    private func topLevelSubmenu(matching titles: Set<String>) -> NSMenu? {
        topLevelMenuItem(matching: titles)?.submenu
    }

    // Menus and items are found by title: the English one, and the one in
    // the running language, read from the tables that name the menu, so a
    // new translation needs no entry here.
    private static let fileMenuTitles = xibTitles("dMs-cI-mzQ", "File")
    private static let viewMenuTitles = xibTitles("H8h-7b-M4v", "View")
    private static let windowMenuTitles = xibTitles("aUF-d1-5bR", "Window")
    private static let showSidebarMenuTitles = xibTitles("kIP-vf-haE", "Show Sidebar")
    private static let actualSizeMenuTitles = xibTitles("mdp-zr-itm", "Actual Size")
    private static let formatMenuTitles = codeTitles("Format")
    private static let goMenuTitles = codeTitles("Go")
    private static let appearanceMenuTitles = codeTitles("Appearance")
    private static let contentWidthMenuTitles = codeTitles("Content Width")

    /// Titles of an item this file builds with `L(_:)`.
    private static func codeTitles(_ english: String) -> Set<String> {
        [english, NSLocalizedString(english, comment: "")]
    }

    /// Titles of a `MainMenu.xib` item, by its object id.
    private static func xibTitles(_ id: String, _ english: String) -> Set<String> {
        [english, Bundle.main.localizedString(forKey: "\(id).title", value: english, table: "MainMenu")]
    }
}


extension AppDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === NSApp.windowsMenu else { return }
        let entries = menu.items.compactMap { item -> (NSMenuItem, URL)? in
            guard let window = item.target as? NSWindow,
                  let controller = window.windowController as? DocumentWindowController,
                  let url = controller.currentFileURL else { return nil }
            return (item, url)
        }
        for (item, url) in entries {
            let duplicates = entries.filter { $0.1.lastPathComponent == url.lastPathComponent }
            guard duplicates.count > 1 else {
                item.title = url.lastPathComponent
                continue
            }
            let parents = url.deletingLastPathComponent().pathComponents.filter { $0 != "/" }
            var count = 1
            while count < parents.count {
                let suffix = parents.suffix(count).joined(separator: "/")
                let ambiguous = duplicates.contains { other in
                    other.1 != url && other.1.deletingLastPathComponent().pathComponents
                        .suffix(count).joined(separator: "/") == suffix
                }
                if !ambiguous { break }
                count += 1
            }
            item.title = "\(url.lastPathComponent) (\(parents.suffix(count).joined(separator: "/")))"
        }
    }
}

private extension NSMenu {
    /// The first item that matches, in this menu or in a submenu.
    func firstItem(where matches: (NSMenuItem) -> Bool) -> NSMenuItem? {
        for item in items {
            if matches(item) { return item }
            if let found = item.submenu?.firstItem(where: matches) { return found }
        }
        return nil
    }
}
