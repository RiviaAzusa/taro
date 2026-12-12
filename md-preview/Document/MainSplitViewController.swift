import Cocoa

enum NavigationScrollTarget {
    case anchor(String)
    case heading(Int)
    case position(CGFloat)
    case history(DocumentWindowController.HistoryEntry)
}

final class MainSplitViewController: NSSplitViewController, NSMenuItemValidation {
    static let didSeedKey = "MainSplitView.didSeedInitialState"
    private static let minimumSidebarWidth: CGFloat = 230

    let editorViewController = EditorViewController()
    var onSelectFile: ((URL) -> Void)?
    var onSelectPendingDocument: ((UUID) -> Void)?
    var onOpenMarkdownLink: ((URL, Bool) -> Void)?
    var onLiveMetadataNeedsRefresh: (() -> Void)?
    private var sidebarCollapseObservation: NSKeyValueObservation?
    private var inspectorCollapseObservation: NSKeyValueObservation?
    private var fileName = ""
    private var pendingScroll: NavigationScrollTarget?
    private var didRestoreSidebar = false

    override func viewDidLoad() {
        super.viewDidLoad()

        let sidebarVC = SidebarViewController()
        sidebarVC.headingAtIndex = { [weak self] index in
            self?.editorViewController.headingMenuTarget(at: index)
        }
        sidebarVC.onSelectHeading = { [weak self] index, _ in
            self?.sidebarViewController?.setActiveHeading(index)
            self?.editorViewController.scrollToHeading(index)
        }
        sidebarVC.onSelectFile = { [weak self] url in self?.onSelectFile?(url) }
        sidebarVC.onSelectPendingDocument = { [weak self] id in self?.onSelectPendingDocument?(id) }
        let sidebar = Self.makeSidebarItem(for: sidebarVC)
        let content = NSSplitViewItem(viewController: editorViewController)
        content.minimumThickness = 420
        let inspector = NSSplitViewItem(inspectorWithViewController: InspectorViewController())
        inspector.minimumThickness = 270
        inspector.maximumThickness = 500
        inspector.isCollapsed = true
        inspector.canCollapseFromWindowResize = false

        addSplitViewItem(sidebar)
        addSplitViewItem(content)
        addSplitViewItem(inspector)

        sidebarCollapseObservation = sidebar.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in
                (self?.view.window?.windowController as? DocumentWindowController)?.syncSidebarToolbarState()
            }
        }
        inspectorCollapseObservation = inspector.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in
                (self?.view.window?.windowController as? DocumentWindowController)?.refreshInspectorToggleItem()
                guard let self, self.isInspectorVisible else { return }
                self.onLiveMetadataNeedsRefresh?()
            }
        }
        splitView.autosaveName = "MainSplitView"

        editorViewController.onOutlineChange = { [weak self] outline in
            guard let self else { return }
            if self.isInspectorVisible { self.onLiveMetadataNeedsRefresh?() }
            self.sidebarViewController?.refreshOutline(outline: outline.tree, fileName: self.fileName)
        }
        editorViewController.onActiveHeadingChange = { [weak self] index in
            self?.sidebarViewController?.setActiveHeading(index >= 0 ? index : nil)
        }
        editorViewController.onOpenMarkdownLink = { [weak self] url, openInNewTab in
            self?.onOpenMarkdownLink?(url, openInNewTab)
        }
        editorViewController.onLoad = { [weak self] in
            guard let self else { return }
            self.editorViewController.restoreNavigationScroll(to: self.pendingScroll)
            self.pendingScroll = nil
            let controller = self.view.window?.windowController as? DocumentWindowController
            controller?.editorDidLoad()
            controller?.recordSuccessfulRead()
        }
    }

    func display(markdown: String, fileName: String, url: URL?, mode: EditorMode) {
        loadViewIfNeeded()
        self.fileName = fileName
        sidebarViewController?.prepare(for: url)
        sidebarViewController?.setActiveHeading(nil)
        sidebarViewController?.refreshOutline(outline: [], fileName: fileName)
        inspectorViewController?.setSelectedText(nil)
        editorViewController.load(markdown: markdown, fileURL: url, mode: mode)
        if isInspectorVisible { onLiveMetadataNeedsRefresh?() }
    }

    func updateInspectorSelection(_ text: String?) {
        inspectorViewController?.setSelectedText(text)
    }

    func applyLiveInspectorUpdate(_ metadata: DocumentMetadata) {
        var metadata = metadata
        if editorViewController.hasLoadedDocument {
            metadata.headingCount = editorViewController.headings.count
        }
        let editor = editorViewController
        let version = editor.docVersion
        let revision = editor.documentSnapshot?.details?.contentRevision
        inspectorViewController?.locateProperty = { [weak editor] key in
            guard let revision else { return }
            editor?.locateProperty(key, version: version, revision: revision)
        }
        inspectorViewController?.display(metadata: metadata)
    }

    func openFileURLDidChange(_ url: URL) {
        updateFileURL(url)
        sidebarViewController?.openFileURLDidChange(url)
        onLiveMetadataNeedsRefresh?()
    }

    func setCurrentPendingDocument(_ id: UUID?) {
        loadViewIfNeeded()
        sidebarViewController?.setCurrentPendingDocument(id)
    }

    func pendingDocumentDidMaterialize(_ url: URL) {
        updateFileURL(url)
        sidebarViewController?.pendingDocumentDidMaterialize(url)
        onLiveMetadataNeedsRefresh?()
    }

    private func updateFileURL(_ url: URL) {
        fileName = MarkdownDocument.displayName(for: url)
        editorViewController.sourceFileURLDidChange(url)
        inspectorViewController?.updateFileURL(url)
    }

    func openFolder(_ folderURL: URL, selectedFileURL: URL?, revealSidebar: Bool = true) {
        loadViewIfNeeded()
        sidebarViewController?.openFolder(folderURL, selectedFileURL: selectedFileURL)
        setSidebarMode(.files)
        if revealSidebar { showSidebar() }
    }

    func setLoadingFile(_ fileURL: URL?) {
        sidebarViewController?.setLoadingFile(fileURL)
        editorViewController.setLoading(fileURL != nil)
    }

    func clearContent() {
        pendingScroll = nil
        editorViewController.clearDocument()
        sidebarViewController?.setActiveHeading(nil)
        sidebarViewController?.refreshOutline(outline: [], fileName: "")
        inspectorViewController?.setSelectedText(nil)
    }

    /// The window keeps its folder but holds no document: the page area
    /// shows the empty page, and the inspector reports nothing.
    func showEmptyDocumentState(onNewDocument: @escaping () -> Void, onOpenDocument: @escaping () -> Void) {
        editorViewController.showEmptyStatePage(onNewDocument: onNewDocument, onOpenDocument: onOpenDocument)
        if isInspectorVisible { inspectorViewController?.display(metadata: DocumentMetadata()) }
    }

    /// The open file left and nothing took its place: the tree keeps its
    /// root and loses its selection, so the next click is a fresh open.
    func openFileClosed() {
        sidebarViewController?.openFileClosed()
    }

    func prepareToScrollAfterNavigation(to target: NavigationScrollTarget?) {
        pendingScroll = target
    }

    func scrollToHeadingWhenReady(_ index: Int) {
        if editorViewController.hasLoadedDocument { editorViewController.scrollToHeading(index) }
        else { pendingScroll = .heading(index) }
    }

    func scrollToAnchorWhenReady(_ fragment: String) {
        if editorViewController.hasLoadedDocument { editorViewController.scrollToAnchor(fragment) }
        else { pendingScroll = .anchor(fragment) }
    }

    var documentPageZoom: CGFloat { editorViewController.pageZoom }

    @IBAction func zoomInDocument(_ sender: Any?) {
        persistZoom(TextSizeSetting.nextZoomStep(from: documentPageZoom, increasing: true))
    }

    @IBAction func zoomOutDocument(_ sender: Any?) {
        persistZoom(TextSizeSetting.nextZoomStep(from: documentPageZoom, increasing: false))
    }

    @IBAction func resetDocumentZoom(_ sender: Any?) {
        persistZoom(1)
    }

    /// A zoom from the menu or the toolbar popover is stored like a text
    /// size chosen in Settings, so the Reading pane is told about it while
    /// it is open rather than showing the size it had when it appeared.
    /// Silent adoption: this window already applied the zoom, and the other
    /// windows keep their own until the reader picks a size in Settings.
    private func persistZoom(_ factor: CGFloat) {
        editorViewController.setZoom(factor, persist: true)
        SettingsModel.shared.adoptDocumentZoom()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(resetDocumentZoom(_:)) { return abs(documentPageZoom - 1) > 0.001 }
        return true
    }

    private enum Panel { case sidebar, inspector }
    private var preferredPanel = Panel.sidebar
    private var temporarilyHidden: Panel?

    override func viewDidLayout() {
        super.viewDidLayout()
        guard splitViewItems.count == 3 else { return }
        reconcilePanels()
    }

    private func reconcilePanels(showing panel: Panel? = nil) {
        let items = splitViewItems
        let required = items.reduce(2 * splitView.dividerThickness) { $0 + $1.minimumThickness }
        let narrow = splitView.bounds.width < required
        if let panel { preferredPanel = panel }
        let sidebar = panel == .sidebar || isSidebarVisible || temporarilyHidden == .sidebar
        let inspector = panel == .inspector || isInspectorVisible || temporarilyHidden == .inspector
        temporarilyHidden = narrow && sidebar && inspector
            ? (preferredPanel == .sidebar ? .inspector : .sidebar) : nil
        let hideLeft = !sidebar || temporarilyHidden == .sidebar
        let hideRight = !inspector || temporarilyHidden == .inspector
        if hideLeft && isSidebarVisible { items[0].isCollapsed = true }
        if hideRight && isInspectorVisible { items[2].isCollapsed = true }
        if !hideLeft && !isSidebarVisible { items[0].isCollapsed = false }
        if !hideRight && !isInspectorVisible { items[2].isCollapsed = false }
    }

    var isInspectorVisible: Bool {
        !(splitViewItems.last?.isCollapsed ?? true)
    }

    @discardableResult
    func toggleInspector() -> Bool {
        guard let inspector = splitViewItems.last else { return false }
        let shouldShow = inspector.isCollapsed
        if !shouldShow { inspector.isCollapsed = true }
        reconcilePanels(showing: shouldShow ? .inspector : nil)
        return shouldShow
    }

    var isSidebarVisible: Bool {
        !(splitViewItems.first?.isCollapsed ?? true)
    }

    /// Target of the system `.toggleSidebar` toolbar item. The themed layout
    /// uses a plain split view item, which the stock implementation ignores,
    /// so both layouts go through the app's own toggle and the toolbar's
    /// pane picker is kept in step.
    override func toggleSidebar(_ sender: Any?) {
        toggleSidebar()
        (view.window?.windowController as? DocumentWindowController)?.syncSidebarToolbarState()
    }

    @discardableResult
    func toggleSidebar() -> Bool {
        guard let sidebar = splitViewItems.first else { return false }
        let shouldShow = sidebar.isCollapsed
        SidebarVisibility.write(!shouldShow)
        if !shouldShow { sidebar.isCollapsed = true }
        reconcilePanels(showing: shouldShow ? .sidebar : nil)
        return shouldShow
    }

    func showSidebar() {
        guard let sidebar = splitViewItems.first, sidebar.isCollapsed else { return }
        reconcilePanels(showing: .sidebar)
        editorViewController.refreshActiveHeading()
    }

    var sidebarMode: SidebarViewController.Mode {
        sidebarViewController?.currentMode ?? .outline
    }

    func setSidebarMode(_ mode: SidebarViewController.Mode) {
        sidebarViewController?.setMode(mode)
        if mode == .outline { editorViewController.refreshActiveHeading() }
    }

    func focusSidebarRows() {
        sidebarViewController?.focusRows { [weak self] in self?.editorViewController.returnFromSidebar() }
    }

    func focusPendingFileRow(_ id: UUID) {
        guard isSidebarVisible else { return }
        sidebarViewController?.focusPendingFileRow(id)
    }

    func revealOpenFileInNavigator() {
        sidebarViewController?.revealOpenFile()
    }

    func applyThemeColors() {
        editorViewController.applyAppearance()
        sidebarViewController?.refreshRowTextColors()
    }

    func applyTextSizeSetting() {
        editorViewController.setZoom(TextSizeSetting.currentZoom, persist: false)
    }

    func installFormattingBar(_ bar: NSView) {
        editorViewController.installFormattingBar(bar)
    }

    func removeFormattingBar() {
        editorViewController.removeFormattingBar()
    }

    func installFindOverlay(_ bar: NSView) {
        editorViewController.installFindOverlay(bar)
    }

    @available(macOS 26.1, *)
    static func makeSoftEdgeAccessory(for bar: NSView) -> NSSplitViewItemAccessoryViewController {
        let accessory = NSSplitViewItemAccessoryViewController()
        accessory.automaticallyAppliesContentInsets = false
        accessory.preferredScrollEdgeEffectStyle = .soft
        accessory.view = bar
        bar.setFrameSize(bar.fittingSize)
        return accessory
    }

    private static func makeSidebarItem(for viewController: SidebarViewController) -> NSSplitViewItem {
        let item = NSSplitViewItem(sidebarWithViewController: viewController)
        item.minimumThickness = minimumSidebarWidth
        item.maximumThickness = 400
        item.canCollapse = true
        item.canCollapseFromWindowResize = false
        item.allowsFullHeightLayout = true
        item.holdingPriority = NSLayoutConstraint.Priority(260)
        if #available(macOS 26.1, *) {
            viewController.installNavigatorAccessories(on: item)
        }
        return item
    }

    /// Brings restored widths into the supported range, including narrow
    /// widths saved before the sidebar gained its pane picker.
    private func normalizeSidebarWidthIfNeeded() {
        guard let sidebar = splitViewItems.first, !sidebar.isCollapsed else { return }
        let width = sidebar.viewController.view.frame.width
        if width < sidebar.minimumThickness || width > sidebar.maximumThickness {
            splitView.setPosition(Self.minimumSidebarWidth, ofDividerAt: 0)
        }
    }

    /// The project the sidebar has mounted, which the document search
    /// palette searches.
    var projectRootURL: URL? { sidebarViewController?.projectRootURL }

    var trashHistoryNavigator: ProjectNavigatorView? {
        sidebarViewController?.trashHistoryNavigator(inEmptyDocumentState: editorViewController.canvas.isEmpty)
    }

    func activateMainMenuOpen(eventType: NSEvent.EventType?) -> Bool {
        sidebarViewController?.activateMainMenuOpen(eventType: eventType) ?? false
    }

    private var sidebarViewController: SidebarViewController? {
        splitViewItems.first?.viewController as? SidebarViewController
    }

    private var inspectorViewController: InspectorViewController? {
        splitViewItems.last?.viewController as? InspectorViewController
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        defer {
            (view.window?.windowController as? DocumentWindowController)?.syncSidebarToolbarState()
        }

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.didSeedKey) {
            splitView.setPosition(Self.minimumSidebarWidth, ofDividerAt: 0)
            defaults.set(true, forKey: Self.didSeedKey)
        }
        guard !didRestoreSidebar else { return }
        didRestoreSidebar = true
        splitViewItems.first?.isCollapsed = SidebarVisibility.read()
        splitViewItems.last?.isCollapsed = true
        normalizeSidebarWidthIfNeeded()
    }
}
