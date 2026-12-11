//
//  ProjectNavigatorView.swift
//  md-preview
//

import Cocoa
import UniformTypeIdentifiers

final class ProjectNavigatorView: NSView {

    var onSelectFile: ((URL) -> Void)?
    var onSelectPendingDocument: ((UUID) -> Void)?
    /// Asks the owner to show `folder` as the root, keeping the open file.
    var onRequestRoot: ((URL) -> Void)?

    private let scrollView = NSScrollView()
    private let outlineView = NavigatorOutlineView()
    private let filterBar = ProjectNavigatorFilterBar()
    /// The root folder above the tree. Its menu switches to a favorite or
    /// a recent folder.
    private let folderPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    /// The glass capsule around the pop-up, matching the filter bar.
    /// The bars above and below the tree: the folder capsule and the
    /// filter bar. On macOS 26.1 they are accessories of the sidebar's
    /// split view item, so the tree scrolls under them with the system's
    /// soft edge. Before that they are plain subviews.
    private let topBar = NSView()
    private let bottomBar = NSView()
    private var topAccessory: NSViewController?
    private var bottomAccessory: NSViewController?
    /// False while the sidebar shows the headings, which have no bars.
    var accessoriesActive = false { didSet { updateBarVisibility() } }
    private lazy var favoritesTip = FavoriteFoldersTipPresenter(anchor: folderPopUp)
    private var favoritesTipCheck: DispatchWorkItem?
    private var rootNode: FileNode?
    /// The outline uses object identity across its data source and selection queries.
    private var mergedRootChildren: [FileNode]?
    /// Paths of the files that match the filter bar, plus every folder
    /// between them and the root, while a filter is active. The data source
    /// hides all other rows of the same tree, so watching, selection and
    /// creating files need no filter cases.
    private var visiblePaths: Set<String>?
    /// Each folder's filtered children. NSOutlineView asks for children one
    /// index at a time, so filtering on every call would be quadratic.
    private var visibleChildren: [ObjectIdentifier: [FileNode]] = [:]
    private var filterTask: Task<Void, Never>?
    /// Set when a folder changes while filtering. A flag rather than a task
    /// argument, so a keystroke that replaces the pending task still drops
    /// the stale walk.
    private var indexIsStale = false
    /// The folders that were open before the filter took over the tree, so
    /// clearing the filter puts the tree back as the reader left it.
    private var expandedBeforeFilter: Set<URL> = []
    private var expansion: OutlineExpansion { outlineView.expansion }
    private var isFiltering: Bool { !filterBar.filterText.isEmpty || filterBar.showsRecentOnly }
    /// The file whose document is actually open. Keep this separate from the
    /// outline's transient click selection so a pending Save/Don't Save/Cancel
    /// decision cannot make the navigator disagree with the editor.
    private var currentFileURL: URL?
    private var currentPendingDocumentID: UUID?
    /// A file whose read is still in flight — typically a cloud file macOS
    /// is downloading. Its row shows a spinner because the highlight stays
    /// on `currentFileURL` until the new document actually displays.
    private var loadingFileURL: URL?
    // One watcher per loaded directory; kept in sync with which FileNodes
    // currently have a populated children cache.
    private var watchers: [URL: DirectoryWatcher] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        addSubview(scrollView)

        outlineView.style = .sourceList
        outlineView.headerView = nil
        outlineView.allowsMultipleSelection = false
        outlineView.allowsEmptySelection = true
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(rowClicked)
        outlineView.indentationPerLevel = 14
        outlineView.isEditingRowLabel = { [weak self] in self?.renamingURL != nil }
        outlineView.canRenameRow = { [weak self] row in
            guard let node = self?.outlineView.item(atRow: row) as? FileNode else { return false }
            return node.placeholderID == nil
        }
        outlineView.onRenameRow = { [weak self] row in
            guard let self, let node = self.outlineView.item(atRow: row) as? FileNode,
                  node.placeholderID == nil else { return }
            self.beginRenaming(node.url, row: row)
        }
        outlineView.onActivateRow = { [weak self] row in self?.activateRow(row) }
        outlineView.onTrashRow = { [weak self] row in
            guard let self, let node = self.outlineView.item(atRow: row) as? FileNode,
                  node.placeholderID == nil else { return }
            self.moveToTrash(node.url)
        }
        outlineView.canToggleDirectoryAtRow = { [weak self] row in
            (self?.outlineView.item(atRow: row) as? FileNode)?.isDirectory == true
        }
        outlineView.onToggleDirectoryAtRow = { [weak self] row in
            guard let self, let node = self.outlineView.item(atRow: row) as? FileNode, node.isDirectory else { return }
            self.toggleExpansion(of: node)
        }
        outlineView.canShowContextMenuAtRow = { [weak self] row in
            guard let self else { return false }
            let node = row >= 0 ? self.outlineView.item(atRow: row) as? FileNode : nil
            return ProjectNavigatorInteractionPolicy.canShowContextMenu(
                row: row,
                isPlaceholder: node?.placeholderID != nil
            ) && node != nil
        }

        let contextMenu = NSMenu()
        contextMenu.delegate = self
        // Keep the items the system appends to a context menu out of it.
        contextMenu.allowsContextMenuPlugIns = false
        outlineView.menu = contextMenu

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
        column.isEditable = false
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        scrollView.documentView = outlineView

        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.makeAddMenu = { [weak self] in self?.makeAddMenu() ?? NSMenu() }
        filterBar.onFilterChange = { [weak self] in self?.applyFilter() }
        bottomBar.addSubview(filterBar)

        folderPopUp.isBordered = false
        folderPopUp.lineBreakMode = .byTruncatingMiddle
        folderPopUp.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folderPopUp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let popUpRow = NSStackView(views: [folderPopUp])
        popUpRow.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 4)
        // The pop-up fills the capsule, so a click anywhere on it opens the menu.
        popUpRow.distribution = .fill
        let folderCapsule = ProjectNavigatorFilterBar.capsule(around: popUpRow)
        topBar.addSubview(folderCapsule)

        // The full menu is built only when it opens: it reads the disk,
        // and other windows change the favorites and the recent folders.
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(rebuildFolderMenu),
                                               name: NSPopUpButton.willPopUpNotification,
                                               object: folderPopUp)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(favoriteFoldersDidChange),
                                               name: FavoriteFolders.didChangeNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(pendingPlaceholdersDidChange(_:)),
                                               name: PendingDocumentStore.didChangeNotification,
                                               object: PendingDocumentStore.shared)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self,
                                                   selector: #selector(windowKeyStateChanged(_:)),
                                                   name: name,
                                                   object: nil)
        }

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(splitViewDidResize(_:)),
                                               name: NSSplitView.didResizeSubviewsNotification,
                                               object: nil)

        NSLayoutConstraint.activate([
            folderCapsule.topAnchor.constraint(equalTo: topBar.topAnchor, constant: 4),
            folderCapsule.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 10),
            folderCapsule.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -10),
            folderCapsule.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: -6),

            filterBar.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            filterBar.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            filterBar.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        if #available(macOS 26.1, *) {
            // The bars become accessories in `installAccessories(on:)`.
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
            return
        }

        for bar in [topBar, bottomBar] {
            bar.translatesAutoresizingMaskIntoConstraints = false
            addSubview(bar)
        }
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    /// Hands the two bars to the sidebar's split view item as top and
    /// bottom accessories.
    @available(macOS 26.1, *)
    func installAccessories(on item: NSSplitViewItem) {
        guard topAccessory == nil else { return }
        let top = MainSplitViewController.makeSoftEdgeAccessory(for: topBar)
        let bottom = MainSplitViewController.makeSoftEdgeAccessory(for: bottomBar)
        topAccessory = top
        bottomAccessory = bottom
        updateBarVisibility()
        item.addTopAlignedAccessoryViewController(top)
        item.addBottomAlignedAccessoryViewController(bottom)
    }

    /// The tip follows the folder button: on screen, in the key window.
    private var canShowFavoritesTip: Bool {
        accessoriesActive && rootNode != nil
            && folderPopUp.window?.isKeyWindow == true
            && !folderPopUp.isHiddenOrHasHiddenAncestor && !folderPopUp.visibleRect.isEmpty
    }

    /// Hides the tip at once, but shows it only after the state has been
    /// still for a moment: a mode switch or a sidebar toggle animates the
    /// button, and a popover opened on a moving button does not land.
    private func updateFavoritesTip() {
        favoritesTipCheck?.cancel()
        if !canShowFavoritesTip { favoritesTip.update(canShow: false) }
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.favoritesTip.update(canShow: self.canShowFavoritesTip)
        }
        favoritesTipCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: check)
    }

    /// A favorite added from any place, such as the File menu, means the
    /// reader found the feature.
    @objc private func favoriteFoldersDidChange() {
        if !FavoriteFolders.all.isEmpty { favoritesTip.invalidate() }
    }

    @objc private func windowKeyStateChanged(_ notification: Notification) {
        guard notification.object as? NSWindow === folderPopUp.window else { return }
        updateFavoritesTip()
    }

    /// The sidebar opened or closed, or changed its width.
    @objc private func splitViewDidResize(_ notification: Notification) {
        guard (notification.object as? NSView)?.window === folderPopUp.window else { return }
        updateFavoritesTip()
    }

    private func updateBarVisibility() {
        defer { updateFavoritesTip() }
        let hidesFolderBar = rootNode == nil
        topBar.isHidden = hidesFolderBar
        guard #available(macOS 26.1, *) else { return }
        (topAccessory as? NSSplitViewItemAccessoryViewController)?.isHidden = !accessoriesActive || hidesFolderBar
        (bottomAccessory as? NSSplitViewItemAccessoryViewController)?.isHidden = !accessoriesActive
    }

    func setRoot(_ url: URL?) {
        cancelAllWatchers()
        filterTask?.cancel()
        visiblePaths = nil
        visibleChildren.removeAll()
        mergedRootChildren = nil
        expandedBeforeFilter = []
        rootNode = url.map { FileNode(url: $0.standardizedFileURL, isDirectory: true) }
        expansion.restore {
            outlineView.reloadData()
            if let rootNode { restoreSavedFolders(below: rootNode) }
        }
        if rootNode != nil { syncWatchers() }
        if let url { RecentFolders.record(url) }
        showRootOnFolderButton()
        updateBarVisibility()
        if isFiltering { applyFilter() }
    }

    // MARK: - Filtering

    /// Narrows the tree to the filter bar's matches. The match runs over the
    /// project file index rather than the outline's lazy nodes, so files in
    /// folders the reader never opened are found too. `reloadingIndex` drops
    /// the cached walk first, for changes on disk.
    private func applyFilter(reloadingIndex: Bool = false) {
        filterTask?.cancel()
        if reloadingIndex { indexIsStale = true }
        guard let rootNode, isFiltering else {
            clearFilter()
            return
        }
        let query = filterBar.filterText
        let recentPaths: Set<String>? = filterBar.showsRecentOnly
            ? Set(NSDocumentController.shared.recentDocumentURLs.map { urlInTree($0).path })
            : nil
        let root = rootNode.url
        filterTask = Task { [weak self] in
            // The field reports every key; wait for a pause in the typing.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            if self.indexIsStale {
                self.indexIsStale = false
                await ProjectFileIndex.shared.invalidate(root: root)
            }
            let snapshot = await ProjectFileIndex.shared.snapshot(for: root)
            let visible = await Self.visiblePaths(in: snapshot, query: query, recentPaths: recentPaths)
            guard !Task.isCancelled else { return }
            self.showFiltered(visible)
        }
    }

    /// The matching files plus every folder between them and the root.
    @concurrent
    private nonisolated static func visiblePaths(in snapshot: ProjectFileIndex.Snapshot,
                                                 query: String,
                                                 recentPaths: Set<String>?) async -> Set<String> {
        let rootPath = snapshot.root.standardizedFileURL.path
        var visible: Set<String> = [rootPath]
        for (index, candidate) in snapshot.candidates.enumerated() {
            guard query.isEmpty || candidate.fileName.localizedCaseInsensitiveContains(query),
                  var url = snapshot.url(at: index)?.standardizedFileURL,
                  recentPaths?.contains(url.path) ?? true else { continue }
            // Stops at the first folder already added; the root always is.
            while visible.insert(url.path).inserted {
                url = url.deletingLastPathComponent()
            }
        }
        return visible
    }

    private func showFiltered(_ visible: Set<String>) {
        let selectedURL = currentlySelectedURL()
        if visiblePaths == nil {
            expandedBeforeFilter = NavigatorOutlineRefresh.expandedURLs(in: outlineView)
        }
        visiblePaths = visible
        visibleChildren.removeAll()
        mergedRootChildren = nil
        expansion.restore {
            outlineView.reloadData()
            outlineView.expandItem(nil, expandChildren: true)
        }
        syncWatchers()
        restoreSelection(afterReload: selectedURL)
    }

    private func clearFilter() {
        guard visiblePaths != nil else { return }
        expansion.restore {
            outlineView.collapseItem(nil, collapseChildren: true)
            visiblePaths = nil
            visibleChildren.removeAll()
            mergedRootChildren = nil
            outlineView.reloadData()
            if let rootNode {
                NavigatorOutlineRefresh.reExpand(rootNode, in: outlineView, expanded: expandedBeforeFilter)
            }
        }
        expandedBeforeFilter.removeAll()
        syncWatchers()
        updateSelection()
    }

    /// The children the outline shows: all of them, or the filter's matches.
    private func filteredChildren(of node: FileNode) -> [FileNode] {
        guard let visiblePaths else { return node.children() }
        let key = ObjectIdentifier(node)
        if let cached = visibleChildren[key] { return cached }
        let shown = node.children().filter { visiblePaths.contains($0.url.standardizedFileURL.path) }
        visibleChildren[key] = shown
        return shown
    }

    private func childrenShown(of node: FileNode) -> [FileNode] {
        guard node === rootNode else { return filteredChildren(of: node) }
        if let mergedRootChildren { return mergedRootChildren }
        let disk = filteredChildren(of: node)
        let diskURLs = Set(disk.map { $0.url.standardizedFileURL })
        let placeholders = PendingDocumentStore.shared.placeholders(in: node.url)
            .filter { !diskURLs.contains($0.url.standardizedFileURL) }
            .map { FileNode(url: $0.url, isDirectory: false, placeholderID: $0.id) }
        let merged = placeholders.isEmpty ? disk : (disk + placeholders).sorted(by: FileNode.orderedBefore)
        mergedRootChildren = merged
        return merged
    }

    @objc private func pendingPlaceholdersDidChange(_ notification: Notification) {
        guard let root = notification.userInfo?[PendingDocumentStore.workspaceRootKey] as? URL,
              rootNode?.url == root else { return }
        if renamingURL != nil {
            folderChangedWhileRenaming = true
            return
        }
        let selectedURL = currentlySelectedURL()
        mergedRootChildren = nil
        expansion.restore { outlineView.reloadData() }
        restoreSelection(afterReload: selectedURL)
    }

    // MARK: - Adding files

    private func makeAddMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let hasRoot = rootNode != nil
        add(NSLocalizedString("New Empty File", comment: "Project navigator add menu"),
            #selector(newEmptyFile), enabled: hasRoot)
        add(NSLocalizedString("New File from Clipboard", comment: "Project navigator add menu"),
            #selector(newFileFromClipboard),
            enabled: hasRoot && NSPasteboard.general.availableType(from: [.string]) != nil)
        menu.addItem(.separator())
        add(NSLocalizedString("New Folder", comment: "Project navigator add menu"),
            #selector(newFolder), enabled: hasRoot)
        menu.addItem(.separator())
        let folderName = newFileFolder()?.lastPathComponent ?? ""
        add(String(format: NSLocalizedString("Add Files to “%@”…", comment: "Project navigator add menu; folder name"), folderName),
            #selector(addFiles), enabled: hasRoot)
        // The root has no row to select, so it gets its own items when the
        // items above go into a folder inside it.
        if let root = rootNode?.url, newFileFolder()?.standardizedFileURL != root.standardizedFileURL {
            let rootName = FileManager.default.displayName(atPath: root.path)
            menu.addItem(.separator())
            add(String(format: NSLocalizedString("New File in “%@”", comment: "Project navigator add menu; root folder name"), rootName),
                #selector(newEmptyFileInRoot))
            add(String(format: NSLocalizedString("New Folder in “%@”", comment: "Project navigator add menu; root folder name"), rootName),
                #selector(newFolderInRoot))
        }
        return menu
    }

    @objc private func newEmptyFileInRoot() {
        createItem(contents: Data(), in: rootNode?.url)
    }

    @objc private func newFolderInRoot() {
        createItem(contents: nil, in: rootNode?.url)
    }

    @objc private func newEmptyFile() {
        createItem(contents: Data())
    }

    @objc private func newFileFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        createItem(contents: Data(text.utf8))
    }

    @objc private func newFolder() {
        createItem(contents: nil)
    }

    /// Makes a file with `contents`, or a folder when it is nil, at once
    /// under a default name, shows it in the tree, and puts its name into
    /// editing, as Xcode does. A file opens once the reader confirms the name.
    private func createItem(contents: Data?, in target: URL? = nil) {
        guard let folder = target ?? newFileFolder() else { return }
        let isFolder = contents == nil
        // A new "Untitled" row may not match the filter; show the full tree.
        filterBar.clearFilter()
        let base = isFolder
            ? NSLocalizedString("New Folder", comment: "Name of a new folder made from the project navigator")
            : MarkdownFileNaming.newFileBaseName
        let create = { () throws -> URL in
            if let contents {
                return try MarkdownFileNaming.createUniqueFile(in: folder, base: base, contents: contents)
            }
            let url = Self.uniqueURL(in: folder, base: base, extension: nil)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }
        FolderWriteAccess.withAccess(to: folder, presenting: window, grantRoot: rootNode?.url, create, then: { [weak self] url in
            guard let self else { return }
            self.handleFolderChange(changedDirectory: folder)
            if let row = self.reveal(url) {
                self.beginRenaming(url, row: row)
            } else if !isFolder {
                self.onSelectFile?(url)
            }
        })
    }

    /// Copies files the reader picks into the target folder.
    @objc private func addFiles() {
        guard let folder = newFileFolder(), let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ProjectFileIndex.markdownExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = NSLocalizedString("Add", comment: "Project navigator add files panel button")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            // The retry after an access prompt skips the files already copied.
            var remaining = panel.urls
            FolderWriteAccess.withAccess(to: folder, presenting: window, grantRoot: self.rootNode?.url, {
                while let source = remaining.first {
                    let name = source.deletingPathExtension().lastPathComponent
                    let target = Self.uniqueURL(in: folder, base: name, extension: source.pathExtension)
                    try FileManager.default.copyItem(at: source, to: target)
                    remaining.removeFirst()
                }
            }, then: { [weak self] in
                self?.handleFolderChange(changedDirectory: folder)
            })
        }
    }

    private func showError(_ error: Error) {
        guard let window else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }

    // MARK: - Renaming in place

    /// The row whose name is being typed. Folder changes wait until it ends,
    /// because reloading the outline would throw the editing cell away.
    private var renamingURL: URL?
    private var folderChangedWhileRenaming = false

    private func beginRenaming(_ url: URL, row: Int) {
        guard let node = outlineView.item(atRow: row) as? FileNode, node.placeholderID == nil,
              let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarLabelCellView else { return }
        renamingURL = url
        let label = cell.label
        label.isEditable = true
        label.isSelectable = true
        label.delegate = self
        guard window?.makeFirstResponder(label) == true else {
            endRenaming(label, commit: false)
            return
        }
        // Select the name without its extension, as the Finder does.
        let baseLength = (url.deletingPathExtension().lastPathComponent as NSString).length
        label.currentEditor()?.selectedRange = NSRange(location: 0, length: baseLength)
    }

    private func endRenaming(_ label: NSTextField, commit: Bool) {
        guard let url = renamingURL else { return }
        renamingURL = nil
        label.isEditable = false
        label.isSelectable = false
        label.delegate = nil
        var finalURL = url
        var openFileRename: (controller: DocumentWindowController, original: URL)?
        if commit, let renamed = renamedURL(for: url, typed: label.stringValue) {
            do {
                let original = URL(fileURLWithPath: url.persistedPath)
                let controller = documentWindowController
                let openURL = controller?.currentFileURL
                let openPath = openURL?.persistedPath
                try FileManager.default.moveItem(at: url, to: renamed)
                finalURL = renamed
                if !url.hasDirectoryPath {
                    let movesOpenFile = openURL == url.standardizedFileURL
                        || (openPath == original.path && renamed.persistedPath != original.path)
                    if let controller, movesOpenFile {
                        openFileRename = (controller, original)
                    } else {
                        ViewStateStore.shared.migrateDocument(from: original, to: renamed)
                    }
                }
            } catch {
                showError(error)
            }
        }
        label.stringValue = finalURL.lastPathComponent
        if folderChangedWhileRenaming {
            // Replay the change that waited: it also refreshes the file index.
            folderChangedWhileRenaming = false
            handleFolderChange()
        } else if finalURL != url {
            refreshTree()
        }
        if let openFileRename {
            openFileRename.controller.handleRename(to: finalURL, originalURL: openFileRename.original)
        } else if finalURL.hasDirectoryPath {
            reveal(finalURL)
        } else {
            onSelectFile?(finalURL)
        }
    }

    /// The new location for a typed name, or nil when the name is unchanged
    /// or cannot be used. A file named without an extension keeps `.md`.
    private func renamedURL(for url: URL, typed: String) -> URL? {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"),
              name != url.lastPathComponent else { return nil }
        let isFolder = url.hasDirectoryPath
        if !isFolder, (name as NSString).pathExtension.isEmpty {
            name += ".md"
        }
        let target = url.deletingLastPathComponent().appending(path: name, directoryHint: isFolder ? .isDirectory : .notDirectory)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            NSSound.beep()
            return nil
        }
        return target
    }

    /// Expands the tree down to `url`, selects its row and returns it; nil
    /// when the item is not in the tree or the filter hides it.
    @discardableResult
    private func reveal(_ url: URL) -> Int? {
        guard let rootNode else { return nil }
        var path: [FileNode] = []
        guard collectPath(to: url.standardizedFileURL, from: rootNode, into: &path),
              let leaf = path.last else { return nil }
        expansion.restore {
            for ancestor in path.dropLast() {
                outlineView.expandItem(ancestor)
            }
        }
        syncWatchers()
        let row = outlineView.row(forItem: leaf)
        guard row >= 0 else { return nil }
        selectRow(row)
        return row
    }

    private func selectRow(_ row: Int) {
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
        refreshRowTextColors()
    }

    /// The selected folder, else the open file's folder, else the root.
    private func newFileFolder() -> URL? {
        let row = outlineView.selectedRow
        if row >= 0, let node = outlineView.item(atRow: row) as? FileNode, node.isDirectory {
            return node.url
        }
        if let rootNode, let currentFileURL, currentFileURL.isDescendantOrSame(of: rootNode.url) {
            return currentFileURL.deletingLastPathComponent()
        }
        return rootNode?.url
    }

    private static func uniqueURL(in folder: URL, base: String, extension ext: String?) -> URL {
        func url(_ name: String) -> URL {
            guard let ext, !ext.isEmpty else { return folder.appending(path: name, directoryHint: .isDirectory) }
            return folder.appending(path: "\(name).\(ext)")
        }
        var candidate = url(base)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url("\(base) \(number)")
            number += 1
        }
        return candidate
    }

    // MARK: - Folder watching

    private func syncWatchers() {
        var live: Set<URL> = []
        if let rootNode { collectLoadedDirectories(rootNode, into: &live) }
        for url in live where watchers[url] == nil {
            watchers[url] = DirectoryWatcher(url: url) { [weak self] changed in
                self?.handleFolderChange(changedDirectory: changed)
            }
        }
        for (url, watcher) in watchers where !live.contains(url) {
            watcher.cancel()
            watchers.removeValue(forKey: url)
        }
    }

    private func collectLoadedDirectories(_ node: FileNode, into set: inout Set<URL>) {
        guard node.isDirectory else { return }
        set.insert(node.url.standardizedFileURL)
        guard let kids = node.cachedChildren else { return }
        for child in kids where child.isDirectory {
            collectLoadedDirectories(child, into: &set)
        }
    }

    private func cancelAllWatchers() {
        for watcher in watchers.values { watcher.cancel() }
        watchers.removeAll()
    }

    /// Closing a window drops this view without switching roots, so the
    /// watchers and their folder descriptors have to stop here.
    isolated deinit {
        cancelAllWatchers()
    }

    /// A folder in the tree changed. When the event names a folder whose
    /// children are already loaded, only that node is reloaded: the other
    /// branches keep their caches, their rows and their watchers.
    private func handleFolderChange(changedDirectory: URL? = nil) {
        if renamingURL != nil {
            folderChangedWhileRenaming = true
            return
        }
        let selectedURL = currentlySelectedURL()
        if !refreshChildren(of: changedDirectory) { refreshTree() }
        restoreSelection(afterReload: selectedURL)
        // The file index is shared with Search for Document; drop its walk so
        // both see the change.
        if isFiltering {
            applyFilter(reloadingIndex: true)
        } else if let root = rootNode?.url {
            Task { await ProjectFileIndex.shared.invalidate(root: root) }
        }
    }

    /// Reloads just the children of `directory`, if the event can be placed
    /// in the tree. Returns false when it cannot, so the caller reloads all.
    private func refreshChildren(of directory: URL?) -> Bool {
        guard let rootNode, !isFiltering else { return false }
        let scope = FolderChangeScope.select(
            changedDirectory: directory,
            root: rootNode.url,
            loadedPaths: Set(watchers.keys.map(\.path)),
            isDirectory: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true })
        let refreshed = expansion.restore {
            NavigatorOutlineRefresh.children(of: scope, in: outlineView, of: rootNode)
        }
        guard refreshed else { return false }
        syncWatchers()
        return true
    }

    /// Reloads the outline from disk while preserving expansion state.
    /// Selection is left to the caller.
    private func refreshTree() {
        let expandedURLs = NavigatorOutlineRefresh.expandedURLs(in: outlineView)
        if let rootNode { invalidateCaches(rootNode) }
        visibleChildren.removeAll()
        mergedRootChildren = nil
        expansion.restore {
            outlineView.reloadData()
            if let rootNode { NavigatorOutlineRefresh.reExpand(rootNode, in: outlineView, expanded: expandedURLs) }
        }
        syncWatchers()
    }

    private func invalidateCaches(_ node: FileNode) {
        guard node.isDirectory, let kids = node.cachedChildren else { return }
        for child in kids where child.isDirectory {
            invalidateCaches(child)
        }
        node.invalidateCache()
    }

    private func currentlySelectedURL() -> URL? {
        let row = outlineView.selectedRow
        guard row >= 0,
              let node = outlineView.item(atRow: row) as? FileNode,
              node.placeholderID == nil else { return nil }
        return node.url.standardizedFileURL
    }

    func setCurrentFile(_ url: URL?) {
        let treeURL = url.map(urlInTree)
        let opensOtherFile = treeURL != currentFileURL
        currentFileURL = treeURL
        // A newly opened file has just become recent; let it show. Before
        // the first filter result arrives, the pending match still holds
        // the recent list from before this open, so it is redone too.
        if opensOtherFile, filterBar.showsRecentOnly, let treeURL,
           visiblePaths?.contains(treeURL.path) != true {
            applyFilter()
        }
        updateSelection()
    }

    func setCurrentPendingDocument(_ id: UUID?) {
        guard id != currentPendingDocumentID else { return }
        currentPendingDocumentID = id
        updateSelection()
    }

    func pendingDocumentDidMaterialize(_ url: URL) {
        currentPendingDocumentID = nil
        refreshTree()
        setCurrentFile(url)
    }

    private func restoreSelection(afterReload selectedURL: URL?) {
        if currentPendingDocumentID == nil, let selectedURL, reveal(selectedURL) != nil { return }
        updateSelection(refreshIfMissing: false)
    }

    private func updateSelection(refreshIfMissing: Bool = true) {
        if let id = currentPendingDocumentID, let rootNode,
           let node = childrenShown(of: rootNode).first(where: { $0.placeholderID == id }) {
            let row = outlineView.row(forItem: node)
            if row >= 0 {
                selectRow(row)
                return
            }
        }
        if let url = currentFileURL, let rootNode, url.isDescendantOrSame(of: rootNode.url) {
            if reveal(url) != nil { return }
            // The file may have just changed on disk, before the watcher fires.
            if refreshIfMissing, visiblePaths == nil {
                refreshTree()
                if reveal(url) != nil { return }
            }
        }
        outlineView.deselectAll(nil)
    }

    private func urlInTree(_ url: URL) -> URL {
        let url = url.standardizedFileURL
        guard let root = rootNode?.url, !url.isDescendantOrSame(of: root),
              let path = WorkspaceFolderPath.relative(URL(fileURLWithPath: url.persistedPath),
                                                      to: URL(fileURLWithPath: root.persistedPath)) else { return url }
        return root.appending(path: path)
    }

    func setLoadingFile(_ url: URL?) {
        let target = url.map(urlInTree)
        guard target != loadingFileURL else { return }
        loadingFileURL = target
        for row in 0..<outlineView.numberOfRows {
            guard let cell = outlineView.view(
                atColumn: 0, row: row, makeIfNecessary: false
            ) as? FileCellView,
                  let node = outlineView.item(atRow: row) as? FileNode else { continue }
            cell.isLoading = isLoading(node)
        }
    }

    private func isLoading(_ node: FileNode) -> Bool {
        node.placeholderID == nil && !node.isDirectory && node.url.standardizedFileURL == loadingFileURL
    }

    private func collectPath(to targetURL: URL,
                             from root: FileNode,
                             into path: inout [FileNode]) -> Bool {
        // Skip subtrees that can't contain the target.
        guard targetURL.isDescendantOrSame(of: root.url) else { return false }

        for child in root.children() {
            if child.url.standardizedFileURL == targetURL {
                path.append(child)
                return true
            }
            if child.isDirectory {
                path.append(child)
                if collectPath(to: targetURL, from: child, into: &path) { return true }
                path.removeLast()
            }
        }
        return false
    }

    @objc private func rowClicked() {
        let row = outlineView.clickedRow
        let node = row >= 0 ? outlineView.item(atRow: row) as? FileNode : nil
        let openInNewTab = node.map {
            ProjectNavigatorInteractionPolicy.shouldOpenFileInNewTab(
                modifiers: ProjectNavigatorInteractionPolicy.Modifiers(NSApp.currentEvent?.modifierFlags ?? []),
                isDirectory: $0.isDirectory,
                isPlaceholder: $0.placeholderID != nil
            )
        } ?? false
        activateRow(row, openInNewTab: openInNewTab)
    }

    private func activateRow(_ row: Int, openInNewTab: Bool = false) {
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileNode else { return }
        if let id = node.placeholderID {
            if id != currentPendingDocumentID { onSelectPendingDocument?(id) }
            return
        }
        if node.isDirectory {
            // Disclosure buttons handle their own clicks in AppKit; this
            // action covers the folder's name, icon, remaining row area,
            // and Command-O/Command-Down activation.
            toggleExpansion(of: node)
        } else {
            if openInNewTab {
                documentWindowController?.openInNewTab(node.url)
                return
            }
            let requestedURL = node.url.standardizedFileURL
            guard requestedURL != currentFileURL else { return }
            // `shouldSelectItem` keeps the highlight on the committed file,
            // so there's no AppKit selection to undo here — display(markdown:)
            // selects the requested file only after navigation succeeds.
            onSelectFile?(node.url)
        }
    }

    private func toggleExpansion(of node: FileNode) {
        if outlineView.isItemExpanded(node) {
            outlineView.collapseItem(node)
        } else {
            outlineView.expandItem(node)
        }
    }

    private func menuItemURL(_ sender: NSMenuItem) -> URL? {
        if let target = sender.representedObject as? ProjectNavigatorContextMenuTarget {
            return target.url
        }
        return sender.representedObject as? URL
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func openInNewTab(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender),
              let controller = documentWindowController else { return }
        controller.openInNewTab(url)
    }

    @objc private func openInNewWindow(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender),
              let controller = documentWindowController else { return }
        controller.openInNewWindow(url)
    }

    @objc private func newFileFromContextMenu(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? ProjectNavigatorContextMenuTarget else { return }
        createItem(contents: Data(), in: target.creationFolderURL)
    }

    @objc private func newFolderFromContextMenu(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? ProjectNavigatorContextMenuTarget else { return }
        createItem(contents: nil, in: target.creationFolderURL)
    }

    @objc private func renameFromContextMenu(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? ProjectNavigatorContextMenuTarget,
              let row = target.renameRow else { return }
        beginRenaming(target.url, row: row)
    }

    @objc private func toggleFavorite(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender) else { return }
        FavoriteFolders.toggle(url)
    }

    @objc private func showFolderAsRoot(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender) else { return }
        onRequestRoot?(url)
    }

    private func folderMenuItem(_ folder: URL) -> NSMenuItem {
        // A long name must not widen the menu: cut it in the middle.
        // The tooltip has the full path.
        var name = FileManager.default.displayName(atPath: folder.path)
        let limit = 26
        if name.count > limit {
            let half = (limit - 1) / 2
            name = name.prefix(half) + "…" + name.suffix(limit - 1 - half)
        }
        let item = NSMenuItem(title: name, action: #selector(showFolderAsRoot(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = folder
        item.toolTip = (folder.path as NSString).abbreviatingWithTildeInPath
        let icon = NSWorkspace.shared.icon(forFile: folder.path)
        icon.size = NSSize(width: 16, height: 16)
        item.image = icon
        return item
    }

    /// Shows the root on the folder button. The button draws its own
    /// item, not the menu's selection, so a click on a menu item never
    /// shows on it. The rest of the menu waits for `rebuildFolderMenu`.
    private func showRootOnFolderButton() {
        folderPopUp.removeAllItems()
        guard let root = rootNode?.url, let cell = folderPopUp.cell as? NSPopUpButtonCell else { return }
        cell.usesItemFromMenu = false
        cell.menuItem = folderMenuItem(root)
        // A menu needs an item to open; `rebuildFolderMenu` replaces it.
        folderPopUp.menu?.addItem(folderMenuItem(root))
    }

    /// Fills the folder menu: the favorites, the folders shown last, and
    /// adding the root (shown on the button) to the favorites.
    @objc private func rebuildFolderMenu() {
        // Refilled in place: the menu is about to open.
        guard let menu = folderPopUp.menu, let root = rootNode?.url.standardizedFileURL else { return }
        // The user opened the menu the tip points to.
        favoritesTip.invalidate()
        menu.removeAllItems()
        // The button shows the root's item, wherever it is in the menu.
        var rootItem: NSMenuItem?
        defer { if let rootItem { folderPopUp.select(rootItem) } }

        // Favorites first. A root that is a favorite shows there only.
        let favorites = FavoriteFolders.all.filter(\.isExistingDirectory)
        if !favorites.isEmpty {
            menu.addItem(.sectionHeader(title: NSLocalizedString("Favorites", comment: "Project navigator root menu section")))
            for favorite in favorites {
                let item = folderMenuItem(favorite)
                if favorite == root { rootItem = item }
                menu.addItem(item)
            }
        }

        // Then the folders shown last. A root that is not a favorite is
        // the newest of them.
        let recents = RecentFolders.menuFolders(root: root, favorites: favorites)
        if !recents.isEmpty {
            if !favorites.isEmpty { menu.addItem(.separator()) }
            menu.addItem(.sectionHeader(title: NSLocalizedString("Recent", comment: "Project navigator root menu section")))
            for recent in recents {
                let item = folderMenuItem(recent)
                if recent == root { rootItem = item }
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let name = FileManager.default.displayName(atPath: root.path)
        let isFavorite = favorites.contains(root)
        let toggle = NSMenuItem(
            title: String(format: isFavorite
                ? NSLocalizedString("Remove “%@” from Favorites", comment: "Project navigator root menu; folder name")
                : NSLocalizedString("Add “%@” to Favorites", comment: "Project navigator root menu; folder name"),
                name),
            action: #selector(toggleFavorite(_:)),
            keyEquivalent: "")
        toggle.target = self
        toggle.representedObject = root
        menu.addItem(toggle)
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender) else { return }
        ContextMenuPasteboard.copyPath(of: url)
    }

    @objc private func copyContents(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender) else { return }
        Task { @concurrent in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            await MainActor.run {
                ContextMenuPasteboard.copyText(text)
            }
        }
    }

    // MARK: - Moving to the Trash

    @objc private func moveToTrashFromMenu(_ sender: NSMenuItem) {
        guard let window, window.attachedSheet == nil, let url = menuItemURL(sender) else { return }
        moveToTrash(url)
    }

    private func moveToTrash(_ url: URL) {
        guard let window, let projectRoot = rootNode?.url, url.isDescendantOrSame(of: projectRoot) else { return }
        let history = SidebarTrashHistories.shared.history(for: projectRoot)
        guard let operation = history.begin(.trash, in: window) else { return }
        trash(url, projectRoot: projectRoot, history: history, operation: operation)
    }

    func routesTrashHistory(for projectRoot: URL?, inEmptyDocumentState: Bool) -> Bool {
        guard let projectRoot, projectRoot == rootNode?.url else { return false }
        return outlineView.routesTrashHistory(inEmptyDocumentState: inEmptyDocumentState)
    }

    func activateSelectedRowFromMainMenu(eventType: NSEvent.EventType?) -> Bool {
        outlineView.activateSelectedRowFromMainMenu(eventType: eventType)
    }

    func canPerformTrashHistory(_ operation: SidebarTrashHistory.Operation) -> Bool {
        guard let projectRoot = rootNode?.url else { return false }
        return SidebarTrashHistories.shared.canPerform(operation, for: projectRoot)
    }

    func performTrashHistory(_ direction: SidebarTrashHistory.Operation) {
        guard let window, let projectRoot = rootNode?.url,
              let started = SidebarTrashHistories.shared.begin(direction, for: projectRoot, in: window)
        else { return }
        let history = started.history
        let operation = started.id
        guard let item = history.currentItem(for: operation) else { history.cancel(operation); return }
        if direction == .redo {
            trash(item.originalURL, projectRoot: projectRoot, history: history, operation: operation, redoing: item)
            return
        }
        FolderWriteAccess.withAccess(to: item.originalURL.deletingLastPathComponent(), presenting: window,
                                     grantRoot: projectRoot, { [weak self] in
            guard history.isCurrent(operation), self?.rootNode?.url == projectRoot else {
                throw CocoaError(.userCancelled)
            }
            do {
                try item.putBack()
            } catch {
                guard !FolderWriteAccess.isPermissionError(error) else { throw error }
                history.discardFailedItem(operation, error: error)
                throw TrashFailure(
                    message: NSLocalizedString("Taro couldn’t put back “%@”.", comment: "Put Back failure message"),
                    url: item.originalURL, underlying: error)
            }
        }, then: { [weak self] in
            history.didRestore(operation)
            self?.didRestore(item.originalURL)
        }, cancel: { history.cancel(operation) })
    }

    private func confirmTrash(_ url: URL, reasons: DocumentTrashResolution.Confirmation,
                              in window: NSWindow, completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(
            format: NSLocalizedString("Move “%@” to the Trash?", comment: "Trash confirmation title"),
            FileManager.default.displayName(atPath: url.path))
        var messages: [String] = []
        if reasons.contains(.nonEmptyFolder) {
            messages.append(NSLocalizedString("This folder is not empty. Everything inside it will be moved to the Trash.",
                                              comment: "Trash folder confirmation message"))
        }
        if reasons.contains(.unsavedDocuments) {
            messages.append(NSLocalizedString("Open documents affected by this move have unsaved changes. Those changes will be lost.",
                                              comment: "Trash unsaved changes confirmation"))
        } else if !DocumentWindowController.windows(showingDocumentAt: url).isEmpty {
            messages.append(NSLocalizedString("Documents inside it that are open in Taro will be closed.",
                                              comment: "Trash folder confirmation message"))
        }
        alert.informativeText = messages.joined(separator: " ")
        let move = alert.addButton(withTitle: NSLocalizedString("Move to Trash", comment: "Trash confirmation button"))
        move.hasDestructiveAction = true
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        alert.beginSheetModal(for: window) { response in
            completion(response == .alertFirstButtonReturn)
        }
    }

    private enum TrashResult {
        case confirmation(DocumentTrashResolution.Confirmation)
        case trashed(SidebarTrashItem)
    }

    private func trash(_ url: URL, projectRoot: URL, history: SidebarTrashHistory, operation: UUID,
                       redoing item: SidebarTrashItem? = nil,
                       confirmed: DocumentTrashResolution.Confirmation = []) {
        guard history.isCurrent(operation), let window else { history.cancel(operation); return }
        FolderWriteAccess.withAccess(to: url.deletingLastPathComponent(), presenting: window,
                                     grantRoot: projectRoot, { [weak self] () throws -> TrashResult in
            guard history.isCurrent(operation), self?.rootNode?.url == projectRoot else {
                throw CocoaError(.userCancelled)
            }
            // Recheck on retries from the access panel, when another window may have changed.
            let hasUnsavedDocuments = DocumentWindowController.windows(showingDocumentAt: url).contains {
                $0.hasPendingEditorChanges || $0.mainSplit?.editorViewController.isComposing == true
            }
            let reasons = DocumentTrashResolution.confirmation(for: url, hasUnsavedDocuments: hasUnsavedDocuments)
            if !reasons.isSubset(of: confirmed) { return .confirmation(reasons) }
            do {
                return .trashed(try SidebarTrashItem.moveToTrash(url, redoing: item))
            } catch {
                guard !FolderWriteAccess.isPermissionError(error) else { throw error }
                history.discardFailedItem(operation, error: error)
                throw TrashFailure(
                    message: NSLocalizedString("Taro couldn’t move “%@” to the Trash.", comment: "Trash failure message"),
                    url: url, underlying: error)
            }
        }, then: { [weak self, weak window] result in
            switch result {
            case .confirmation(let reasons):
                guard let self, let window else { history.cancel(operation); return }
                self.confirmTrash(url, reasons: reasons, in: window) { [weak self] accepted in
                    guard accepted, let self else { history.cancel(operation); return }
                    self.trash(url, projectRoot: projectRoot, history: history, operation: operation,
                               redoing: item, confirmed: reasons)
                }
            case .trashed(let item):
                history.didTrash(item, for: operation)
                self?.didTrash(url)
            }
        }, cancel: { history.cancel(operation) })
    }

    private func didRestore(_ url: URL) {
        documentWindowController?.mainSplit?.setSidebarMode(.files)
        handleFolderChange(changedDirectory: url.deletingLastPathComponent())
        if reveal(url) == nil, isFiltering {
            filterBar.clearFilter()
            reveal(url)
        }
    }

    private func didTrash(_ url: URL) {
        DocumentWindowController.documentsLeftForTrash(at: url)
        handleFolderChange(changedDirectory: url.deletingLastPathComponent())
        // With nothing selected — the open file was the item — the folder
        // above takes the selection, as it does in Finder.
        let parent = url.deletingLastPathComponent().standardizedFileURL
        if outlineView.selectedRow == -1, let root = rootNode?.url,
           parent != root, parent.isDescendantOrSame(of: root) {
            reveal(parent)
        }
    }
}

private struct TrashFailure: LocalizedError {
    let message: String
    let url: URL
    let underlying: Error

    var errorDescription: String? {
        String(format: message, FileManager.default.displayName(atPath: url.path))
    }

    var recoverySuggestion: String? { underlying.localizedDescription }
}

extension ProjectNavigatorView: NSTextFieldDelegate {

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let label = obj.object as? NSTextField else { return }
        endRenaming(label, commit: true)
    }

    /// Escape keeps the name the item was made with.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(cancelOperation(_:)),
              let label = control as? NSTextField else { return false }
        // abortEditing drops the typed text without the end-editing
        // notification, which would commit it.
        label.abortEditing()
        endRenaming(label, commit: false)
        return true
    }
}

extension ProjectNavigatorView: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileNode,
              node.placeholderID == nil else { return }
        let url = node.url
        let editorItems = node.isDirectory
            ? []
            : documentWindowController?.contextMenuEditorItems(for: url) ?? []
        let context: ContextMenuContext
        if node.isDirectory {
            context = .sidebarFolder(
                url: url,
                isFavorite: FavoriteFolders.contains(url),
                canSetAsRoot: url.standardizedFileURL != rootNode?.url.standardizedFileURL
            )
        } else {
            context = .sidebarFile(url: url, hasExternalEditor: editorItems.first?.isEnabled == true)
        }

        var editorItemOverrides: [ContextMenuItemID: NSMenuItem] = [:]
        for (id, item) in zip([ContextMenuItemID.openWithExternalEditor, .openAs], editorItems) {
            editorItemOverrides[id] = item
        }
        let builder = AppKitContextMenuBuilder(target: self, actions: [
            .openInNewTab: #selector(openInNewTab(_:)),
            .openInNewWindow: #selector(openInNewWindow(_:)),
            .newFile: #selector(newFileFromContextMenu(_:)),
            .newFolder: #selector(newFolderFromContextMenu(_:)),
            .rename: #selector(renameFromContextMenu(_:)),
            .setAsRootFolder: #selector(showFolderAsRoot(_:)),
            .addToFavorites: #selector(toggleFavorite(_:)),
            .removeFromFavorites: #selector(toggleFavorite(_:)),
            .showInFinder: #selector(showInFinder(_:)),
            .copyFileContents: #selector(copyContents(_:)),
            .copyPath: #selector(copyPath(_:)),
            .moveToTrash: #selector(moveToTrashFromMenu(_:)),
        ])
        let resolved = ContextMenuResolution.resolve(
            context: context,
            blueprint: .sidebar(for: context.surface)
        )
        let target = ProjectNavigatorContextMenuTarget(
            url: url,
            isDirectory: node.isDirectory,
            row: row
        )
        let built = builder.makeMenu(from: resolved, representedObject: target) { item in
            editorItemOverrides[item.spec.id]
        }
        menu.autoenablesItems = false
        menu.allowsContextMenuPlugIns = false
        for item in built.items { menu.addItem(item) }
    }

    private var documentWindowController: DocumentWindowController? {
        outlineView.window?.windowController as? DocumentWindowController
    }

    /// Theme accent for the selected file row before macOS 27 — the link
    /// color, matching the TOC outline's treatment. Nil without a link
    /// override. macOS 27 keeps the plain label color.
    fileprivate var themeAccent: NSColor? {
        let isDark = effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return ThemeColorsSetting.current.color(.linkColor, isDark ? .dark : .light)
    }

    func refreshRowTextColors() {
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
}

extension ProjectNavigatorView: NSOutlineViewDataSource {

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let node = item as? FileNode { return childrenShown(of: node).count }
        return rootNode.map { childrenShown(of: $0).count } ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? FileNode { return childrenShown(of: node)[index] }
        return childrenShown(of: rootNode!)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? FileNode else { return false }
        return node.isDirectory && !childrenShown(of: node).isEmpty
    }
}
extension ProjectNavigatorView: NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView,
                     viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let cell = fileCell()

        cell.isLoading = isLoading(node)
        cell.label.stringValue = node.displayName
        let icon = node.placeholderID == nil
            ? NSWorkspace.shared.icon(forFile: node.url.path)
            : NSWorkspace.shared.icon(for: UTType(filenameExtension: "md") ?? .plainText)
        icon.size = NSSize(width: 16, height: 16)
        cell.imageView?.image = icon
        let row = outlineView.row(forItem: node)
        cell.label.textColor = SidebarLabelCellView.textColor(
            selected: row >= 0 && row == outlineView.selectedRow,
            accent: themeAccent ?? .controlAccentColor)
        return cell
    }

    private func fileCell() -> FileCellView {
        let identifier = NSUserInterfaceItemIdentifier("FileCell")
        let cell: FileCellView
        if let recycled = outlineView.makeView(withIdentifier: identifier, owner: self) as? FileCellView {
            cell = recycled
        } else {
            cell = FileCellView(identifier: identifier)
        }
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        QuietSelectionRowView()
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        return 24
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        refreshRowTextColors()
    }

    /// A pointer click must not move the selection away from the committed
    /// file: the highlight only follows after navigation actually succeeds
    /// (`setCurrentFile`). Keyboard navigation (`↑`/`↓`) moves selection so
    /// the user can browse and press Return to open. Directories stay
    /// selectable — they have no navigation side effect.
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let node = item as? FileNode else { return false }
        return ProjectNavigatorSelectionPolicy.shouldSelectItem(
            eventType: NSApp.currentEvent?.type,
            isDirectory: node.isDirectory,
            placeholderID: node.placeholderID,
            currentPendingDocumentID: currentPendingDocumentID,
            itemURL: node.url,
            currentFileURL: currentFileURL
        )
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !expansion.isRestoring else { return }
        if let node = recordFolderExpansion(notification, expanded: true) {
            expansion.restore { restoreSavedFolders(below: node) }
        }
        // Newly loaded subtrees need watchers.
        syncWatchers()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        _ = recordFolderExpansion(notification, expanded: false)
    }

    private func recordFolderExpansion(_ notification: Notification, expanded: Bool) -> FileNode? {
        guard let node = notification.userInfo?["NSObject"] as? FileNode,
              expansion.shouldRecord(node, filtered: isFiltering || visiblePaths != nil),
              let root = rootNode?.url, let path = WorkspaceFolderPath.relative(node.url, to: root) else { return nil }
        ViewStateStore.shared.setFolder(path, expanded: expanded, for: root)
        return node
    }

    private func restoreSavedFolders(below node: FileNode) {
        guard let root = rootNode?.url else { return }
        let paths = ViewStateStore.shared.expandedFolders(for: root)
        guard !paths.isEmpty else { return }
        let urls = WorkspaceFolderPath.urls(for: paths, under: root)
        NavigatorOutlineRefresh.reExpand(node, in: outlineView, expanded: urls)
    }
}

/// Icon and name, plus a trailing spinner while the file is loading. The
/// name gives up the spinner's width only while it's shown.
private final class FileCellView: SidebarLabelCellView {
    private let spinner = NSProgressIndicator()
    private var nameTrailingToCell: NSLayoutConstraint!
    private var nameTrailingToSpinner: NSLayoutConstraint!

    var isLoading = false {
        didSet {
            guard isLoading != oldValue else { return }
            nameTrailingToCell.isActive = !isLoading
            nameTrailingToSpinner.isActive = isLoading
            if isLoading {
                spinner.startAnimation(nil)
            } else {
                spinner.stopAnimation(nil)
            }
        }
    }

    override init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(identifier: identifier)

        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        addSubview(imageView)
        self.imageView = imageView

        let textField = label
        textField.lineBreakMode = .byTruncatingTail
        textField.cell?.usesSingleLineMode = true
        textField.maximumNumberOfLines = 1

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityLabel(NSLocalizedString("Loading…", comment: "Project navigator spinner while a file loads"))
        addSubview(spinner)

        nameTrailingToCell = textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        nameTrailingToSpinner = textField.trailingAnchor.constraint(equalTo: spinner.leadingAnchor, constant: -4)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 16),
            imageView.heightAnchor.constraint(equalToConstant: 16),
            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameTrailingToCell,
            spinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 16),
            spinner.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
