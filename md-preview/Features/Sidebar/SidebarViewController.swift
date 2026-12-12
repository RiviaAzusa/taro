//
//  SidebarViewController.swift
//  md-preview
//

import Cocoa

struct HeadingMenuTarget {
    let heading: EditorOutline.Heading
    let copySection: () -> Void
}

final class SidebarViewController: NSViewController {

    enum Mode: Int {
        case outline = 0
        case files = 1
    }

    var headingAtIndex: ((Int) -> HeadingMenuTarget?)?
    var onSelectHeading: ((Int, Int) -> Void)?
    var onSelectFile: ((URL) -> Void)?
    var onSelectPendingDocument: ((UUID) -> Void)?

    private var contentContainer: NSView!
    private var scrollView: NSScrollView!
    private var outlineView: PersistentOutlineView!
    private var projectNavigator: ProjectNavigatorView!
    private var roots: [TOCNode] = []
    private var titleItem: TitleItem?
    private var lastRenderedFileName: String?
    private var lastRenderedOutline: [TOCItem] = []
    private var resetOutlineState = false
    private var expansion: OutlineExpansion { outlineView.expansion }
    private var outlineFileURL: URL?
    private var headingKeys: [Int: String] = [:]
    private var loadedFolderURL: URL?
    private var pendingFolderURL: URL?
    private var pendingFileURL: URL?

    private static let modeDefaultsKey = "Sidebar.Mode"

    private(set) var currentMode: Mode = {
        Mode(rawValue: UserDefaults.standard.integer(forKey: SidebarViewController.modeDefaultsKey)) ?? .outline
    }()

    private var titleOffset: Int { titleItem == nil ? 0 : 1 }

    override func loadView() {
        let container = NSView()

        contentContainer = NSView()
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(contentContainer)

        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        contentContainer.addSubview(scrollView)

        let outline = HeadingOutlineView()
        outlineView = outline
        outline.activateSelection = { [weak self] row in
            guard let self, row >= 0, let node = self.outlineView.item(atRow: row) as? TOCNode else { return }
            self.onSelectHeading?(node.headingID, node.sourceLine)
        }
        outline.headingAtIndex = { [weak self] index in self?.headingAtIndex?(index) }
        outlineView.style = .sourceList
        outlineView.headerView = nil
        outlineView.allowsMultipleSelection = false
        outlineView.allowsEmptySelection = true
        outlineView.floatsGroupRows = false
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(rowClicked(_:))
        // Don't grab keyboard focus — leave first responder on the document so
        // arrow / Page keys scroll the preview instead of moving the sidebar
        // selection. Click selects rows via target/action, not via focus.
        outlineView.refusesFirstResponder = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title"))
        column.isEditable = false
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        scrollView.documentView = outlineView
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(sidebarWillStartLiveScroll),
                                               name: NSScrollView.willStartLiveScrollNotification,
                                               object: scrollView)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(sidebarDidEndLiveScroll),
                                               name: NSScrollView.didEndLiveScrollNotification,
                                               object: scrollView)

        projectNavigator = ProjectNavigatorView()
        projectNavigator.translatesAutoresizingMaskIntoConstraints = false
        projectNavigator.onSelectFile = { [weak self] url in
            self?.onSelectFile?(url)
        }
        projectNavigator.onSelectPendingDocument = { [weak self] id in
            self?.onSelectPendingDocument?(id)
        }
        projectNavigator.onRequestRoot = { [weak self] folder in
            guard let self else { return }
            self.openFolder(folder, selectedFileURL: self.pendingFileURL)
        }
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(favoriteFoldersDidChange),
                                               name: FavoriteFolders.didChangeNotification,
                                               object: nil)
        contentContainer.addSubview(projectNavigator)

        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: container.topAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            scrollView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),

            projectNavigator.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            projectNavigator.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            projectNavigator.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            projectNavigator.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
        ])

        view = container
        applyMode()
    }

    /// Gives the file tree's bars to the sidebar's split view item, so the
    /// tree scrolls under them with the system's soft edge.
    @available(macOS 26.1, *)
    func installNavigatorAccessories(on item: NSSplitViewItem) {
        loadViewIfNeeded()
        projectNavigator.installAccessories(on: item)
    }

    func focusRows(returnToDocument: @escaping () -> Void) {
        func navigator(in root: NSView) -> NavigatorOutlineView? {
            if let tree = root as? NavigatorOutlineView { return tree }
            for child in root.subviews {
                if let tree = navigator(in: child) { return tree }
            }
            return nil
        }
        let list: PersistentOutlineView? = currentMode == .files ? navigator(in: projectNavigator) : outlineView
        guard let list, let window = view.window else { return }
        list.returnToDocument = returnToDocument
        let refuses = list.refusesFirstResponder
        list.refusesFirstResponder = false
        window.makeFirstResponder(list)
        list.refusesFirstResponder = refuses
    }

    func setMode(_ newMode: Mode) {
        guard newMode != currentMode else { return }
        currentMode = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: Self.modeDefaultsKey)
        if isViewLoaded {
            applyMode()
            if newMode == .files {
                refreshNavigatorIfNeeded()
            }
        }
    }

    /// Expands the file tree down to the open file and scrolls to its row.
    /// A mode change does this itself; this is for a tree that already
    /// shows, where the user collapsed the folder or scrolled away.
    func revealOpenFile() {
        guard isViewLoaded, currentMode == .files else { return }
        refreshNavigatorIfNeeded()
    }

    private func refreshNavigatorIfNeeded() {
        if pendingFolderURL != loadedFolderURL {
            loadedFolderURL = pendingFolderURL
            projectNavigator.setRoot(pendingFolderURL)
        }
        projectNavigator.setCurrentFile(pendingFileURL)
    }

    private func applyMode() {
        switch currentMode {
        case .outline:
            scrollView.isHidden = false
            projectNavigator.isHidden = true
        case .files:
            scrollView.isHidden = true
            projectNavigator.isHidden = false
        }
        projectNavigator.accessoriesActive = currentMode == .files
    }

    func prepare(for fileURL: URL?) {
        loadViewIfNeeded()
        let isOtherFile = pendingFileURL != fileURL?.standardizedFileURL
        outlineFileURL = fileURL.map { URL(fileURLWithPath: $0.persistedPath) }
        setOpenFileURL(fileURL)
        activeHeadingID = nil
        guard isOtherFile else { return }
        // A newly opened document must not inherit another file's outline
        // choices, or its rows: until the new outline is here, a click on a
        // row of the document before would scroll this page to a heading
        // number of the other one.
        resetOutlineState = true
        titleItem = nil
        roots = []
        headingKeys = [:]
        expansion.restore { outlineView.reloadData() }
    }

    func refreshOutline(outline: [TOCItem], fileName: String) {
        loadViewIfNeeded()
        guard resetOutlineState || outline != lastRenderedOutline || fileName != lastRenderedFileName else { return }

        // Source lines can change without altering the visible heading tree.
        // Update click destinations in place rather than resetting outline UI.
        if !resetOutlineState, fileName == lastRenderedFileName,
           updateSourceLines(outline, in: roots) {
            lastRenderedOutline = outline
            return
        }

        resetOutlineState = false
        lastRenderedOutline = outline
        lastRenderedFileName = fileName
        titleItem = fileName.isEmpty ? nil : TitleItem(title: fileName)
        roots = outline.map(TOCNode.init)
        headingKeys = OutlineHeadingKey.keys(in: outline)
        let collapsed = Set(outlineFileURL.flatMap { ViewStateStore.shared.document(for: $0)?.collapsedHeadings } ?? [])
        expansion.restore {
            outlineView.reloadData()
            outlineView.expandItem(nil, expandChildren: true)
            if !collapsed.isEmpty { restoreCollapsedHeadings(collapsed, in: roots) }
        }
        outlineView.deselectAll(nil)
        if let activeHeadingID, findNode(withID: activeHeadingID, in: roots) != nil {
            setActiveHeading(activeHeadingID)
        } else {
            activeHeadingID = nil
            refreshRowTextColors()
        }
    }

    private func restoreCollapsedHeadings(_ collapsed: Set<String>, in nodes: [TOCNode]) {
        for node in nodes where !node.children.isEmpty {
            restoreCollapsedHeadings(collapsed, in: node.children)
            if let key = headingKeys[node.headingID], collapsed.contains(key) {
                outlineView.collapseItem(node)
            }
        }
    }

    /// Reuse the existing outline rows when only source locations changed.
    private func updateSourceLines(_ items: [TOCItem], in nodes: [TOCNode]) -> Bool {
        guard items.count == nodes.count else { return false }
        for (item, node) in zip(items, nodes) {
            guard item.id == node.headingID, item.level == node.level, item.title == node.title,
                  updateSourceLines(item.children, in: node.children) else { return false }
            node.sourceLine = item.sourceLine
        }
        return true
    }

    /// Update the tracked file URL after a rename — keeps the navigator
    /// selection on the open file without rebuilding the TOC.
    func openFileURLDidChange(_ newURL: URL) {
        loadViewIfNeeded()
        outlineFileURL = URL(fileURLWithPath: newURL.persistedPath)
        setOpenFileURL(newURL)
    }

    /// The open file left and nothing took its place. The tree keeps its
    /// root, since that is what the window now shows, and drops the
    /// selection.
    func openFileClosed() {
        loadViewIfNeeded()
        pendingFileURL = nil
        outlineFileURL = nil
        projectNavigator.setCurrentFile(nil)
    }

    func focusPendingFileRow(_ id: UUID) {
        guard isViewLoaded, currentMode == .files else { return }
        projectNavigator.focusPendingFileRow(id)
    }

    func setCurrentPendingDocument(_ id: UUID?) {
        loadViewIfNeeded()
        projectNavigator.setCurrentPendingDocument(id)
    }

    /// The file replaces its placeholder in the existing tree.
    func pendingDocumentDidMaterialize(_ url: URL) {
        loadViewIfNeeded()
        pendingFileURL = url.standardizedFileURL
        outlineFileURL = URL(fileURLWithPath: url.persistedPath)
        if currentMode == .files {
            projectNavigator.pendingDocumentDidMaterialize(url)
        } else {
            projectNavigator.setCurrentPendingDocument(nil)
        }
    }

    /// Spinner on the navigator row of a file that is still loading; nil
    /// clears it.
    func setLoadingFile(_ fileURL: URL?) {
        loadViewIfNeeded()
        projectNavigator.setLoadingFile(fileURL)
    }

    /// The folder the Project Navigator is rooted at — the closest thing the
    /// app has to "the current project". Read from `pendingFolderURL` rather
    /// than `loadedFolderURL` so it is right even in TOC mode, where the tree
    /// has not been enumerated yet.
    var projectRootURL: URL? { pendingFolderURL }

    func trashHistoryNavigator(inEmptyDocumentState: Bool) -> ProjectNavigatorView? {
        guard isViewLoaded, projectNavigator.routesTrashHistory(for: pendingFolderURL,
                                                                inEmptyDocumentState: inEmptyDocumentState) else {
            return nil
        }
        return projectNavigator
    }

    func activateMainMenuOpen(eventType: NSEvent.EventType?) -> Bool {
        guard isViewLoaded, currentMode == .files else { return false }
        return projectNavigator.activateSelectedRowFromMainMenu(eventType: eventType)
    }

    /// Mounts an explicitly chosen folder as the Project Navigator root.
    /// If the current document is inside that folder, keep it selected.
    func openFolder(_ folderURL: URL, selectedFileURL: URL?) {
        loadViewIfNeeded()
        let root = folderURL.standardizedFileURL
        pendingFolderURL = root
        // Kept also when it is outside `root`: the tree then selects
        // nothing, and a switch back to its folder selects it again.
        pendingFileURL = selectedFileURL?.standardizedFileURL
        if currentMode == .files {
            refreshNavigatorIfNeeded()
        }
    }

    /// Defers folder enumeration until the user is actually in the
    /// navigator (saves disk walks on every TOC-mode open). Keeps the
    /// existing root if the new file is a descendant; otherwise resets
    /// so an unrelated File → Open updates the tree.
    ///
    /// A favorite folder above the file wins over both, unless the reader
    /// already moved the root above that favorite.
    private func setOpenFileURL(_ fileURL: URL?) {
        let parent = fileURL?.deletingLastPathComponent().standardizedFileURL
        if let fileURL, let root = FavoriteFolders.root(for: fileURL, keeping: pendingFolderURL) {
            // Compared with the pending root, not the loaded one: while the
            // sidebar shows the headings, the tree has loaded no root yet.
            pendingFolderURL = root
        } else if let parent, let current = loadedFolderURL, parent.isDescendantOrSame(of: current) {
            pendingFolderURL = current
        } else {
            pendingFolderURL = parent
        }
        pendingFileURL = fileURL?.standardizedFileURL
        if currentMode == .files {
            refreshNavigatorIfNeeded()
        }
    }

    /// A favorite added in any window moves this window's root out to it
    /// when it contains the open file. A removal leaves the root as it is.
    @objc private func favoriteFoldersDidChange() {
        // A reader who switched to a folder without the open file keeps it.
        guard let file = pendingFileURL,
              pendingFolderURL.map(file.isDescendantOrSame(of:)) ?? true,
              let root = FavoriteFolders.root(for: file, keeping: pendingFolderURL),
              root != pendingFolderURL else { return }
        openFolder(root, selectedFileURL: file)
    }

    /// The heading that the page reported last, for an outline that comes
    /// after it.
    private var activeHeadingID: Int?
    private var isLiveScrollingSidebar = false
    private var liveScrollResetWork: DispatchWorkItem?

    @objc private func sidebarWillStartLiveScroll() {
        liveScrollResetWork?.cancel()
        liveScrollResetWork = nil
        isLiveScrollingSidebar = true
    }

    @objc private func sidebarDidEndLiveScroll() {
        liveScrollResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.isLiveScrollingSidebar = false
            self?.liveScrollResetWork = nil
        }
        liveScrollResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Selecting via the API doesn't dispatch the outline's action, so this
    /// won't loop back into `onSelectHeading`.
    func setActiveHeading(_ headingID: Int?) {
        loadViewIfNeeded()
        activeHeadingID = headingID
        guard let headingID,
              let node = findNode(withID: headingID, in: roots) else {
            outlineView.deselectAll(nil)
            refreshRowTextColors()
            return
        }
        let path = ancestors(of: node, in: roots) + [node]
        guard let row = path.reversed().lazy.map({ self.outlineView.row(forItem: $0) }).first(where: { $0 >= 0 })
            else { return }
        if outlineView.selectedRow != row {
            outlineView.selectRowIndexes(IndexSet(integer: row),
                                         byExtendingSelection: false)
            refreshRowTextColors()
        }
        scrollActiveRowIntoViewIfNeeded(row)
    }

    private func scrollActiveRowIntoViewIfNeeded(_ row: Int) {
        guard !isLiveScrollingSidebar, row >= 0, row < outlineView.numberOfRows else { return }
        let visible = outlineView.rows(in: outlineView.visibleRect)
        guard !visible.contains(row) else { return }
        outlineView.scrollRowToVisible(row)
    }

    /// Rows keep concrete colors for the scheme they were styled under;
    /// re-style them when the effective appearance flips (explicit switch
    /// or an Automatic system transition).
    override func viewDidLayout() {
        super.viewDidLayout()
        let appearanceName = view.effectiveAppearance.name
        if appearanceName != lastRowColorAppearance {
            lastRowColorAppearance = appearanceName
            refreshRowTextColors()
        }
    }

    private var lastRowColorAppearance: NSAppearance.Name?

    /// Theme accent for the active TOC row before macOS 27 — the link
    /// color, so the sidebar's highlight matches the page's primary color.
    /// Nil without a link override; the system accent then applies.
    private var themeAccent: NSColor? {
        let isDark = view.effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return ThemeColorsSetting.current.color(.linkColor, isDark ? .dark : .light)
    }

    /// Re-applies text colors to visible rows: before macOS 27 the
    /// selected heading gets the theme accent (or the system accent); on
    /// macOS 27, and for every other row, the plain label color.
    func refreshRowTextColors() {
        guard isViewLoaded else { return }
        view.needsDisplay = true
        projectNavigator?.refreshRowTextColors()
        let accent = themeAccent ?? .controlAccentColor
        let selected = outlineView.selectedRow
        for row in 0..<outlineView.numberOfRows {
            guard let cell = outlineView.view(
                atColumn: 0, row: row, makeIfNecessary: false
            ) as? SidebarLabelCellView else { continue }
            cell.label.textColor = SidebarLabelCellView.textColor(
                selected: row == selected, accent: accent)
        }
    }

    private func findNode(withID id: Int, in nodes: [TOCNode]) -> TOCNode? {
        for node in nodes {
            if node.headingID == id { return node }
            if let hit = findNode(withID: id, in: node.children) { return hit }
        }
        return nil
    }

    private func ancestors(of target: TOCNode, in nodes: [TOCNode]) -> [TOCNode] {
        var path: [TOCNode] = []
        func walk(_ node: TOCNode) -> Bool {
            if node === target { return true }
            for child in node.children {
                path.append(node)
                if walk(child) { return true }
                path.removeLast()
            }
            return false
        }
        for root in nodes {
            path = []
            if walk(root) { return path }
        }
        return []
    }

    @objc private func rowClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? TOCNode else { return }
        onSelectHeading?(node.headingID, node.sourceLine)
    }
}

/// Row view whose selection never draws emphasized. While the mouse is
/// down, AppKit emphasizes the pressed row and fills the selection pill
/// with the system accent color — which fights the theme. Suppressing the
/// emphasized state keeps the quiet source-list fill in every state;
/// before macOS 27 the theme accent lives in the row's text color
/// instead. Stateless, so it is created directly rather than recycled. Shared with ProjectNavigatorView.
final class QuietSelectionRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { false }
        set {}
    }
}

private final class TitleItem: NSObject {
    var title: String
    init(title: String) { self.title = title }
}

/// A row of the outline. An `NSObject`, because the outline view compares
/// its items with `isEqual:` when it expands rows and looks one up. For a
/// Swift class that is no `NSObject`, each comparison is a search of the
/// runtime for a conformance to `Equatable`: 1.9 s for a document of
/// 15,000 headings. For an `NSObject` it compares two pointers.
final class TOCNode: NSObject {
    let headingID: Int
    let level: Int
    let title: String
    var sourceLine: Int
    let children: [TOCNode]

    init(_ item: TOCItem) {
        self.headingID = item.id
        self.level = item.level
        self.title = item.title
        self.sourceLine = item.sourceLine
        self.children = item.children.map(TOCNode.init)
    }
}

extension SidebarViewController: NSOutlineViewDataSource {

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let node = item as? TOCNode { return node.children.count }
        return roots.count + titleOffset
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? TOCNode { return node.children[index] }
        if let titleItem, index == 0 { return titleItem }
        return roots[index - titleOffset]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? TOCNode else { return false }
        return !node.children.isEmpty
    }
}

extension SidebarViewController: NSOutlineViewDelegate {
    func outlineViewItemDidExpand(_ notification: Notification) {
        recordHeadingExpansion(notification, expanded: true)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        recordHeadingExpansion(notification, expanded: false)
    }

    private func recordHeadingExpansion(_ notification: Notification, expanded: Bool) {
        guard let file = outlineFileURL, let node = notification.userInfo?["NSObject"] as? TOCNode,
              expansion.shouldRecord(node), let key = headingKeys[node.headingID] else { return }
        ViewStateStore.shared.updateDocument(for: file) { state in
            var collapsed = Set(state.collapsedHeadings ?? [])
            if expanded { collapsed.remove(key) }
            else { collapsed.insert(key) }
            state.collapsedHeadings = collapsed.sorted()
        }
    }

    func outlineView(_ outlineView: NSOutlineView,
                     viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        if let titleItem = item as? TitleItem {
            return titleCell(for: titleItem, in: outlineView)
        }
        guard let node = item as? TOCNode else { return nil }

        let identifier = NSUserInterfaceItemIdentifier("TOCCell")
        let cell: SidebarLabelCellView
        if let recycled = outlineView.makeView(withIdentifier: identifier, owner: self) as? SidebarLabelCellView {
            cell = recycled
        } else {
            cell = SidebarLabelCellView(identifier: identifier)

            let textField = cell.label
            textField.lineBreakMode = .byTruncatingTail
            textField.cell?.usesSingleLineMode = true
            textField.cell?.truncatesLastVisibleLine = true
            textField.maximumNumberOfLines = 1
            textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textField.setContentHuggingPriority(.defaultLow, for: .horizontal)

            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }

        cell.label.stringValue = node.title
        let row = outlineView.row(forItem: node)
        cell.label.textColor = SidebarLabelCellView.textColor(
            selected: row >= 0 && row == outlineView.selectedRow,
            accent: themeAccent ?? .controlAccentColor)
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        QuietSelectionRowView()
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        return item is TOCNode
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        refreshRowTextColors()
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        return 30
    }

    private func titleCell(for titleItem: TitleItem, in outlineView: NSOutlineView) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("TitleCell")
        let cell: NSTableCellView
        if let recycled = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = recycled
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier

            let textField = NSTextField(labelWithString: "")
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            textField.textColor = .secondaryLabelColor
            textField.lineBreakMode = .byTruncatingMiddle
            textField.cell?.usesSingleLineMode = true
            textField.maximumNumberOfLines = 1
            cell.addSubview(textField)
            cell.textField = textField

            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                textField.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
                textField.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4)
            ])
        }
        cell.textField?.stringValue = titleItem.title
        return cell
    }
}

private final class HeadingOutlineView: PersistentOutlineView {
    var headingAtIndex: ((Int) -> HeadingMenuTarget?)?
    var activateSelection: ((Int) -> Void)?

    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(event.keyCode) {
            activateSelection?(selectedRow)
            return
        }
        super.keyDown(with: event)
    }


    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let node = item(atRow: row) as? TOCNode,
              let target = headingAtIndex?(node.headingID) else { return nil }
        return AppKitContextMenuBuilder.menu(.outline, in: ContextMenuContext(surface: .outline)) { id in
            switch id {
            case .copyHeading: ContextMenuPasteboard.copyText(target.heading.text)
            case .copyAnchorLink: ContextMenuPasteboard.copyText(target.heading.anchorLink)
            case .copySectionMarkdown: target.copySection()
            default: break
            }
        }
    }
}
