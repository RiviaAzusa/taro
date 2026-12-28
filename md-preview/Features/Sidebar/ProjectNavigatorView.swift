//
//  ProjectNavigatorView.swift
//  md-preview
//

import Cocoa
import UniformTypeIdentifiers

final class ProjectNavigatorView: NSView {

    var onTrashHistoryChange: (() -> Void)?
    var onPreviewFile: ((URL?) -> Void)?
    var onSelectFile: ((URL) -> Void)?
    var onSelectPendingDocument: ((UUID) -> Void)?
    /// Asks the owner to show `folder` as the root, keeping the open file.
    var onRequestRoot: ((URL) -> Void)?

    private let scrollView = NSScrollView()
    let outlineView = NavigatorOutlineView()
    private var dragSources: [FileNode] = []
    private var springFolder: FileNode?
    private var springTimer: Timer?
    private var movedParents: Set<String> = []
    private var movingChildren: [FileNode: [FileNode]] = [:]
    var onRevealCurrentFile: (() -> Void)?
    let moreButton = NSButton()
    let tagsView = ProjectTagsView()
    let searchView = ProjectSearchView()
    var rootURL: URL? { rootNode?.url }
    /// The root folder above the tree. Its menu switches to a favorite or
    /// a recent folder.
    private let folderPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let topBar = NSView()
    private var topAccessory: NSViewController?
    /// False while the sidebar shows the headings, which have no bars.
    var accessoriesActive = false { didSet { updateBarVisibility() } }
    private lazy var favoritesTip = FavoriteFoldersTipPresenter(anchor: folderPopUp)
    private var favoritesTipCheck: DispatchWorkItem?
    private var displaySettings = FileTreeSettings.load()
    private var rootNode: FileNode?
    /// The outline uses object identity across its data source and selection queries.
    private var mergedRootChildren: [FileNode]?
    private var expansion: OutlineExpansion { outlineView.expansion }
    /// The active document is independent of the tree's browsing selection.
    private var currentFileURL: URL?
    private var currentPendingDocumentID: UUID?
    /// A file whose read is still in flight — typically a cloud file macOS
    /// is downloading. Its row shows a spinner until the document displays.
    private var loadingFileURL: URL?
    // One watcher per loaded directory; kept in sync with which FileNodes
    // currently have a populated children cache.
    private var watchers: [URL: DirectoryWatcher] = [:]
    var externalFileActions: any WorkspaceExternalFileActionHandling = WorkspaceExternalFileActions()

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
        outlineView.allowsMultipleSelection = true
        outlineView.allowsEmptySelection = true
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.setDraggingSourceOperationMask([.move, .link], forLocal: true)
        outlineView.registerForDraggedTypes([.fileURL])
        outlineView.setDraggingSourceOperationMask([], forLocal: false)
        outlineView.target = self
        outlineView.action = #selector(rowClicked)
        outlineView.doubleAction = #selector(rowDoubleClicked)
        outlineView.indentationPerLevel = 14
        outlineView.isEditingRowLabel = { [weak self] in self?.renameSession != nil }
        outlineView.canRenameRow = { [weak self] row in
            self?.outlineView.item(atRow: row) is FileNode
        }
        outlineView.onRenameRow = { [weak self] row in
            guard let self, let node = self.outlineView.item(atRow: row) as? FileNode else { return }
            self.beginRenaming(node.url, row: row)
        }
        outlineView.onBrowseRow = { [weak self] row in
            guard let self, row >= 0, let node = outlineView.item(atRow: row) as? FileNode else { return }
            onPreviewFile?(node.kind == .external ? node.url : nil)
        }
        outlineView.onActivateRow = { [weak self] row in self?.activateRow(row) }
        outlineView.onQuickLookRow = { [weak self] row in self?.activateRow(row, quickLook: true) }
        outlineView.onTrashRow = { [weak self] row in
            guard let self, let node = self.outlineView.item(atRow: row) as? FileNode,
                  node.placeholderID == nil else { return }
            self.moveToTrash(node.url)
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
        outlineView.backgroundMenu = { [weak self] in self?.makeBackgroundMenu() }
        outlineView.contextMenuContent = { [weak self] row in self?.contextMenuContent(at: row) }
        contextMenu.delegate = outlineView
        // Keep the items the system appends to a context menu out of it.
        contextMenu.allowsContextMenuPlugIns = false
        outlineView.menu = contextMenu

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
        column.isEditable = false
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        scrollView.documentView = outlineView

        folderPopUp.isBordered = false
        folderPopUp.lineBreakMode = .byTruncatingMiddle
        folderPopUp.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folderPopUp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.isBordered = false
        moreButton.imagePosition = .imageOnly
        moreButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        moreButton.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        moreButton.contentTintColor = .labelColor
        moreButton.toolTip = NSLocalizedString("More", comment: "Project navigator more button")
        moreButton.setAccessibilityLabel(moreButton.toolTip)
        moreButton.target = self
        moreButton.action = #selector(showMoreMenu(_:))
        moreButton.isEnabled = true
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        moreButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        moreButton.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let popUpRow = NSStackView(views: [folderPopUp, moreButton])
        popUpRow.orientation = .horizontal
        popUpRow.alignment = .centerY
        popUpRow.spacing = 2
        popUpRow.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 2)
        popUpRow.distribution = .fill
        let folderCapsule = Self.capsule(around: popUpRow)
        topBar.addSubview(folderCapsule)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(displaySettingsChanged(_:)),
                                               name: FileTreeSettings.didChange, object: nil)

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

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        if #available(macOS 26.1, *) {
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
            return
        }

        topBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(topBar)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    /// Wraps `content` in a fixed-height capsule: Liquid Glass on macOS 26,
    /// a quiet filled pill before it.
    private static func capsule(around content: NSView) -> NSView {
        let height: CGFloat = 28
        let surface: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = height / 2
            glass.contentView = content
            surface = glass
        } else {
            let box = NSBox()
            box.boxType = .custom
            box.borderWidth = 0
            box.cornerRadius = height / 2
            box.fillColor = .quaternarySystemFill
            box.contentViewMargins = .zero
            box.contentView = content
            surface = box
        }
        surface.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            content.topAnchor.constraint(equalTo: surface.topAnchor),
            content.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            surface.heightAnchor.constraint(equalToConstant: height),
        ])
        return surface
    }

    @available(macOS 26.1, *)
    func installAccessories(on item: NSSplitViewItem) {
        let top = topAccessory as? NSSplitViewItemAccessoryViewController
            ?? MainSplitViewController.makeSoftEdgeAccessory(for: topBar)
        topAccessory = top
        updateBarVisibility()
        item.topAlignedAccessoryViewControllers = [top]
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
    }

    @objc private func displaySettingsChanged(_ notification: Notification) {
        guard let settings = notification.object as? FileTreeSettings, settings != displaySettings else { return }
        displaySettings = settings
        guard let rootNode else { return }
        let origin = scrollView.contentView.bounds.origin
        let selected = currentlySelectedURL()
        rootNode.settings = settings
        refreshTree()
        restoreSelection(afterReload: selected)
        if selected != nil && currentlySelectedURL() == nil {
            onPreviewFile?(nil)
            externalFileActions.closeQuickLook()
            restoreDocumentSelection()
        }
        scrollView.contentView.scroll(to: origin)
    }

    func setRoot(_ url: URL?) {
        guard rootURL != url?.standardizedFileURL else { return }
        onPreviewFile?(nil)
        if rootNode != nil { externalFileActions.closeQuickLook() }
        movingChildren.removeAll()
        movedParents.removeAll()
        springLoad(nil)
        cancelAllWatchers()
        mergedRootChildren = nil
        rootNode = url.map { FileNode(url: $0.standardizedFileURL, isDirectory: true, settings: displaySettings) }
        tagsView.root = rootURL
        searchView.root = rootURL
        expansion.restore {
            outlineView.reloadData()
            if let rootNode { restoreSavedFolders(below: rootNode) }
        }
        if rootNode != nil { syncWatchers() }
        if let url { RecentFolders.record(url) }
        showRootOnFolderButton()
        updateBarVisibility()
    }

    private func childrenShown(of node: FileNode) -> [FileNode] {
        if let moving = movingChildren[node] { return moving }
        guard node === rootNode else { return node.children() }
        if let mergedRootChildren { return mergedRootChildren }
        let disk = node.children()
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
        if renameSession != nil {
            folderChangedWhileRenaming = true
            return
        }
        let selectedURL = currentlySelectedURL()
        mergedRootChildren = nil
        expansion.restore { outlineView.reloadData() }
        restoreSelection(afterReload: selectedURL)
    }

    // MARK: - Adding files

    private func addCreationItems(to menu: NSMenu) {
        addItem(to: menu, NSLocalizedString("New File", comment: ""),
                #selector(newFileFromContextMenu(_:)), url: rootURL, enabled: rootURL != nil)
        addItem(to: menu, NSLocalizedString("New Folder", comment: ""),
                #selector(newFolderFromContextMenu(_:)), url: rootURL, enabled: rootURL != nil)
        menu.addItem(.separator())
    }

    private func createItem(isFolder: Bool, in folder: URL) {
        let base = isFolder
            ? NSLocalizedString("New Folder", comment: "Name of a new folder made from the project navigator")
            : MarkdownFileNaming.newFileBaseName
        let create = { () throws -> URL in
            if !isFolder {
                return try MarkdownFileNaming.createUniqueFile(in: folder, base: base, contents: Data(),
                    excluding: Set(PendingDocumentStore.shared.placeholders(in: folder).map(\.name)))
            }
            let url = Self.uniqueURL(in: folder, base: base, extension: nil)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }
        FolderWriteAccess.withAccess(to: folder, presenting: window, grantRoot: rootNode?.url, create, then: { [weak self] url in
            guard let self else { return }
            self.handleFolderChange(changedDirectory: folder)
            if let row = self.reveal(url) {
                self.beginRenaming(url, row: row, openOnCommit: !isFolder)
            }
        })
    }

    private func showError(_ error: Error) {
        guard let window else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }

    // MARK: - Renaming in place

    /// The row whose name is being typed. Folder changes wait until it ends,
    /// because reloading the outline would throw the editing cell away.
    private var renameSession: ProjectNavigatorRename?
    private var folderChangedWhileRenaming = false

    private func beginRenaming(_ url: URL, row: Int, openOnCommit: Bool = false) {
        onPreviewFile?(nil)
        guard let node = outlineView.item(atRow: row) as? FileNode,
              let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileCellView else { return }
        renameSession = ProjectNavigatorRename(url: url, openOnCommit: openOnCommit)
        let id = node.placeholderID
        cell.validateName = { typed in
            let name = ProjectNavigatorRename.normalizedName(typed, for: url)
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains(":"),
                  id == nil || (name.hasSuffix(".md") && name.count > 3) else {
                return NSLocalizedString("Enter a valid name", comment: "Inline rename error")
            }
            if name == url.lastPathComponent { return nil }
            let folder = url.deletingLastPathComponent()
            let reserved = Set(PendingDocumentStore.shared.placeholders(in: folder).map(\.name))
            guard reserved.contains(name) || FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
                else { return nil }
            let base = (name as NSString).deletingPathExtension
            let suggestion: String
            if url.hasDirectoryPath {
                suggestion = Self.uniqueURL(in: folder, base: base, extension: nil).lastPathComponent
            } else if node.kind == .document {
                suggestion = MarkdownFileNaming.availableFileName(in: folder, base: base, reserved: reserved)
            } else {
                let ext = url.pathExtension.isEmpty ? nil : url.pathExtension
                suggestion = Self.uniqueURL(in: folder, base: base, extension: ext).lastPathComponent
            }
            return String(format: NSLocalizedString("Name taken. Try %@", comment: "Inline rename conflict"), suggestion)
        }
        cell.beginRenaming(url, in: outlineView) { [weak self] label, commit in
            self?.endRenaming(label, commit: commit, placeholderID: id)
        }
    }

    private func endRenaming(_ label: NSTextField, commit: Bool, placeholderID: UUID?) {
        guard let session = renameSession else { return }
        renameSession = nil
        let url = session.url
        var finalURL = url
        var openFileRename: (controller: DocumentSession, original: URL)?
        let labelName = ProjectNavigatorRename.normalizedName(label.stringValue, for: url)
        if let placeholderID {
            label.stringValue = url.lastPathComponent
            if commit, labelName != url.lastPathComponent,
               PendingDocumentStore.shared.rename(placeholderID, to: labelName) {
                let owner = DocumentSession.all
                    .first { $0.pendingDocumentID == placeholderID }
                owner?.title = (labelName as NSString).deletingPathExtension
            }
            if folderChangedWhileRenaming {
                folderChangedWhileRenaming = false
                handleFolderChange()
            }
            return
        }
        if commit, !labelName.isEmpty, labelName != ".", labelName != "..",
           !labelName.contains("/"), !labelName.contains(":"), labelName != url.lastPathComponent {
            let renamed = url.deletingLastPathComponent().appending(path: labelName,
                directoryHint: url.hasDirectoryPath ? .isDirectory : .notDirectory)
            do {
                if url.hasDirectoryPath {
                    let sessions = DocumentSession.all
                    try DocumentFolderRename.move(from: url, to: renamed, sessions: sessions,
                                                  fileURL: \.currentFileURL) { owner, original, newURL in
                        owner.handleRename(to: newURL, originalURL: original)
                    }
                } else {
                    let original = URL(fileURLWithPath: url.persistedPath)
                    let controller = DocumentSession.openController(for: url)
                    let openURL = controller?.currentFileURL
                    let openPath = openURL?.persistedPath
                    try FileManager.default.moveItem(at: url, to: renamed)
                    PinnedTabsStore.shared.migrate(from: original, to: renamed)
                    let movesOpenFile = openURL == url.standardizedFileURL
                        || (openPath == original.path && renamed.persistedPath != original.path)
                    if let controller, movesOpenFile {
                        openFileRename = (controller, original)
                    } else {
                        ViewStateStore.shared.migrateDocument(from: original, to: renamed)
                    }
                }
                finalURL = renamed
            } catch {
                showError(error)
            }
        }
        label.stringValue = finalURL.lastPathComponent
        refreshRowTextColors()
        if folderChangedWhileRenaming {
            // Replay the change that waited: it also refreshes the file index.
            folderChangedWhileRenaming = false
            handleFolderChange()
        } else if finalURL != url {
            refreshTree()
        }
        if let openFileRename {
            openFileRename.controller.handleRename(to: finalURL, originalURL: openFileRename.original)
        } else {
            let accepted = commit && (finalURL != url || labelName == url.lastPathComponent)
            session.finish(at: finalURL, committed: accepted, reveal: { self.reveal($0) }, onSelectFile: { [weak self] url in
                self?.documentSession?.present(url: url, intent: .normal, newlyCreated: true)
            })
        }
    }

    /// Expands the tree down to `url`, selects its row and returns it; nil
    /// when the item is not in the tree.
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
        externalFileActions.closeQuickLook()
    }

    /// A folder in the tree changed. When the event names a folder whose
    /// children are already loaded, only that node is reloaded: the other
    /// branches keep their caches, their rows and their watchers.
    private func handleFolderChange(changedDirectory: URL? = nil) {
        if renameSession != nil {
            folderChangedWhileRenaming = true
            return
        }
        if let directory = changedDirectory, movedParents.remove(directory.standardizedFileURL.path) != nil,
           let node = rootNode?.loadedNode(atPath: directory.standardizedFileURL.path) {
            let disk = FileNode(url: directory, isDirectory: true, settings: displaySettings,
                                relativePath: node.relativePath).children()
            let rows = childrenShown(of: node).filter { $0.placeholderID == nil }
            if disk.elementsEqual(rows, by: { $0.displayName == $1.displayName && $0.isDirectory == $1.isDirectory }) {
                return
            }
        }
        let selectedURL = currentlySelectedURL()
        mergedRootChildren = nil
        if !movingChildren.isEmpty || !refreshChildren(of: changedDirectory) { refreshTree() }
        restoreSelection(afterReload: selectedURL)
        if let root = rootURL {
            Task { await ProjectFileIndex.shared.invalidate(root: root) }
        }
    }

    /// Reloads just the children of `directory`, if the event can be placed
    /// in the tree. Returns false when it cannot, so the caller reloads all.
    private func refreshChildren(of directory: URL?) -> Bool {
        guard let rootNode else { return false }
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
        movingChildren.removeAll()
        let expandedURLs = NavigatorOutlineRefresh.expandedURLs(in: outlineView)
        if let rootNode { invalidateCaches(rootNode) }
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
        currentFileURL = url.map(urlInTree)
    }

    func restoreDocumentSelection() {
        updateSelection(refreshIfMissing: false)
    }

    @objc private func revealCurrentFile() { onRevealCurrentFile?() }

    @objc private func showMoreMenu(_ sender: NSButton) {
        let menu = makeMoreMenu()
        let gap: CGFloat = 4
        let y = sender.isFlipped
            ? sender.bounds.maxY + gap
            : sender.bounds.minY - menu.size.height - gap
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: sender)
    }

    @discardableResult
    private func addItem(to menu: NSMenu, _ title: String, _ action: Selector,
                         url: URL? = nil, enabled: Bool = true) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = url
        item.isEnabled = enabled
        return item
    }

    private func makeBackgroundMenu() -> NSMenu? {
        guard rootURL != nil else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.allowsContextMenuPlugIns = false
        addCreationItems(to: menu)
        addNavigationItems(to: menu)
        addPathItems(to: menu)
        return menu
    }

    private func addNavigationItems(to menu: NSMenu) {
        let search = addItem(to: menu, NSLocalizedString("Search Files…", comment: ""),
                             #selector(searchFiles(_:)), enabled: rootURL != nil)
        if let command = ShortcutRegistry.byID["searchDocument"],
           let binding = ShortcutStore.shared.bindings(for: command).first {
            search.keyEquivalent = binding.key
            search.keyEquivalentModifierMask = binding.modifiers
        }
        let expanded = (0..<outlineView.numberOfRows).contains { row in
            outlineView.isItemExpanded(outlineView.item(atRow: row))
        }
        addItem(to: menu, NSLocalizedString("Collapse All Folders", comment: ""),
                #selector(collapseAllFolders), enabled: expanded)
    }

    @objc private func searchFiles(_ sender: NSMenuItem) {
        documentSession?.searchForDocument(sender)
    }

    private func addPathItems(to menu: NSMenu) {
        menu.addItem(.separator())
        addItem(to: menu, NSLocalizedString("Show in Finder", comment: ""),
                #selector(showInFinder(_:)), url: rootURL, enabled: rootURL != nil)
        addItem(to: menu, NSLocalizedString("Copy Path", comment: ""),
                #selector(copyPath(_:)), url: rootURL, enabled: rootURL != nil)
    }

    func makeMoreMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let root = rootURL
        addCreationItems(to: menu)
        addItem(to: menu, NSLocalizedString("Locate Current File", comment: ""),
                #selector(revealCurrentFile), enabled: currentFileURL != nil)
        addNavigationItems(to: menu)
        menu.addItem(.separator())
        let favoriteTitle: String
        if let root {
            let name = FileManager.default.displayName(atPath: root.path)
            favoriteTitle = String(format: FavoriteFolders.contains(root)
                ? NSLocalizedString("Remove “%@” from Favorites", comment: "Project navigator root menu; folder name")
                : NSLocalizedString("Add “%@” to Favorites", comment: "Project navigator root menu; folder name"),
                name)
        } else {
            favoriteTitle = NSLocalizedString("Add to Favorites", comment: "Project navigator root menu")
        }
        addItem(to: menu, favoriteTitle, #selector(toggleFavorite(_:)), url: root, enabled: root != nil)
        addPathItems(to: menu)
        return menu
    }

    @objc private func collapseAllFolders() {
        guard let root = rootNode?.url else { return }
        ViewStateStore.shared.clearExpandedFolders(for: root)
        expansion.restore {
            outlineView.collapseItem(nil, collapseChildren: true)
        }
    }

    func revealFile(_ url: URL, changingRoot: Bool = true) {
        if changingRoot, rootURL.map({ !urlInTree(url).isDescendantOrSame(of: $0) }) ?? true {
            setRoot(FavoriteFolders.root(for: url, keeping: nil) ?? url.deletingLastPathComponent())
        }
        reveal(urlInTree(url))
    }

    func focusPendingFileRow(_ id: UUID) {
        guard currentPendingDocumentID == id, renameSession == nil,
              let window, window.attachedSheet == nil else { return }
        updateSelection()
        window.makeFirstResponder(outlineView)
    }

    func setCurrentPendingDocument(_ id: UUID?) {
        guard id != currentPendingDocumentID else { return }
        currentPendingDocumentID = id
    }

    func pendingDocumentDidMaterialize(_ url: URL) {
        let selected = outlineView.item(atRow: outlineView.selectedRow) as? FileNode
        let followsPlaceholder = currentPendingDocumentID != nil && selected?.placeholderID == currentPendingDocumentID
        let selectedURL = currentlySelectedURL()
        currentPendingDocumentID = nil
        refreshTree()
        setCurrentFile(url)
        if followsPlaceholder { reveal(urlInTree(url)) }
        else { restoreSelection(afterReload: selectedURL) }
    }

    private func restoreSelection(afterReload selectedURL: URL?) {
        guard let selectedURL else { return }
        for row in 0..<outlineView.numberOfRows {
            if let node = outlineView.item(atRow: row) as? FileNode,
               node.url.standardizedFileURL == selectedURL {
                outlineView.selectRowIndexes([row], byExtendingSelection: false)
                return
            }
        }
        outlineView.deselectAll(nil)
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
            if refreshIfMissing {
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
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return }
        let modifiers = ProjectNavigatorInteractionPolicy.Modifiers(NSApp.currentEvent?.modifierFlags ?? [])
        activateRow(outlineView.clickedRow, trigger: .click(modifiers: modifiers))
    }

    @objc private func rowDoubleClicked() {
        let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
        activateRow(row, trigger: .doubleClick)
    }

    private func activateRow(_ row: Int, quickLook: Bool = false) {
        activateRow(row, trigger: .keyboard(quickLook: quickLook))
    }

    private func activateRow(_ row: Int, trigger: ProjectNavigatorActivationTrigger) {
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileNode else { return }
        if node.kind != .external { onPreviewFile?(nil) }
        if let id = node.placeholderID {
            if id != currentPendingDocumentID { onSelectPendingDocument?(id) }
            return
        }
        switch ProjectNavigatorInteractionPolicy.activationAction(for: node.kind, trigger: trigger) {
        case .preview:
            window?.makeFirstResponder(outlineView)
            onPreviewFile?(node.url)
        case .select, .none:
            return
        case .openDocument(let newTab):
            if newTab {
                documentSession?.openInNewTab(node.url)
            } else {
                outlineView.activateFile(node.url, current: currentFileURL, onSelect: onSelectFile)
            }
        case .openWithDefaultApplication:
            openExternalFile(node.url)
        case .quickLook:
            quickLookExternalFile(node.url)
        case .toggleDirectory:
            // Disclosure buttons handle their own clicks in AppKit; this
            // action covers the folder's name, icon, remaining row area,
            // and keyboard activation.
            toggleExpansion(of: node)
        }
    }

    func openExternalFile(_ url: URL) {
        guard WorkspaceItemKind(url: url, isDirectory: false) == .external,
              !externalFileActions.open(withDefaultApplication: url) else { return }
        let alert = NSAlert()
        alert.messageText = String(format: NSLocalizedString("Taro couldn’t open “%@”.", comment: "External open failure"),
                                   FileManager.default.displayName(atPath: url.path))
        alert.informativeText = NSLocalizedString(
            "The file could not be opened by its default application. You can still show it in Finder.",
            comment: "External open failure suggestion"
        )
        if let window { alert.beginSheetModal(for: window) }
    }

    private func quickLookExternalFile(_ url: URL) {
        guard WorkspaceItemKind(url: url, isDirectory: false) == .external,
              !externalFileActions.quickLook(url) else { return }
        let alert = NSAlert()
        alert.messageText = String(format: NSLocalizedString("Taro couldn’t preview “%@”.", comment: "Quick Look failure"),
                                   FileManager.default.displayName(atPath: url.path))
        alert.informativeText = NSLocalizedString(
            "Quick Look does not support this file. You can still show it in Finder.",
            comment: "Quick Look failure suggestion"
        )
        if let window { alert.beginSheetModal(for: window) }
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

    @objc private func togglePinnedTab(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender),
              WorkspaceItemKind(url: url, isDirectory: false) == .document else { return }
        PinnedTabsStore.shared.toggle(url)
    }

    @objc private func openInNewTab(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender),
              WorkspaceItemKind(url: url, isDirectory: false) == .document,
              let controller = documentSession else { return }
        controller.openInNewTab(url)
    }

    @objc private func openInNewWindow(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender),
              WorkspaceItemKind(url: url, isDirectory: false) == .document,
              let controller = documentSession else { return }
        controller.openInNewWindow(url)
    }

    @objc private func openWithDefaultApplication(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender) else { return }
        openExternalFile(url)
    }

    @objc private func quickLookFromMenu(_ sender: NSMenuItem) {
        guard let url = menuItemURL(sender) else { return }
        quickLookExternalFile(url)
    }

    private func creationFolder(_ sender: NSMenuItem) -> URL? {
        if let target = sender.representedObject as? ProjectNavigatorContextMenuTarget {
            return target.creationFolderURL
        }
        return sender.representedObject as? URL
    }

    @objc private func newFileFromContextMenu(_ sender: NSMenuItem) {
        guard let folder = creationFolder(sender) else { return }
        createItem(isFolder: false, in: folder)
    }

    @objc private func newFolderFromContextMenu(_ sender: NSMenuItem) {
        guard let folder = creationFolder(sender) else { return }
        createItem(isFolder: true, in: folder)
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
        guard let url = menuItemURL(sender),
              WorkspaceItemKind(url: url, isDirectory: false) == .document else { return }
        let change = NSPasteboard.general.changeCount
        let controllers = DocumentSession.all
        let current = (window?.windowController as? DocumentWindowController)?.selected
        if let owner = ([current].compactMap { $0 } + controllers).first(where: {
            $0.currentFileURL?.standardizedFileURL == url.standardizedFileURL
        }) {
            let editor = owner.panes.editorViewController
            editor.fetchMarkdownSnapshot { [weak owner] snapshot in
                guard NSPasteboard.general.changeCount == change,
                      owner?.currentFileURL?.standardizedFileURL == url.standardizedFileURL else { return }
                switch snapshot {
                case .ready(let markdown): ContextMenuPasteboard.copyText(markdown)
                case .composing:
                    editor.showPasteHint(NSLocalizedString("Finish typing before copying the document.", comment: "Copy while composing"))
                case .unavailable: NSSound.beep()
                }
            }
            return
        }
        Task { @concurrent in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            await MainActor.run {
                guard NSPasteboard.general.changeCount == change else { return }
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
        onPreviewFile?(nil)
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
            self?.onTrashHistoryChange?()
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
        } else if !DocumentSession.windows(showingDocumentAt: url).isEmpty {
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
        let neighbors = neighborsAfterRemoving(url)
        let keepsTreeFocus = window.firstResponder === outlineView
        FolderWriteAccess.withAccess(to: url.deletingLastPathComponent(), presenting: window,
                                     grantRoot: projectRoot, { [weak self] () throws -> TrashResult in
            guard history.isCurrent(operation), self?.rootNode?.url == projectRoot else {
                throw CocoaError(.userCancelled)
            }
            // Recheck on retries from the access panel, when another window may have changed.
            let hasUnsavedDocuments = DocumentSession.windows(showingDocumentAt: url).contains {
                $0.hasPendingEditorChanges || $0.panes.editorViewController.isComposing == true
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
                self?.onTrashHistoryChange?()
                self?.didTrash(url, neighbors: neighbors, focusTree: keepsTreeFocus)
            }
        }, cancel: { history.cancel(operation) })
    }

    private func didRestore(_ url: URL) {
        documentSession?.panes.setSidebarMode(.files)
        handleFolderChange(changedDirectory: url.deletingLastPathComponent())
        reveal(url)
    }

    func neighborsAfterRemoving(_ url: URL) -> [URL] {
        let rows = (0..<outlineView.numberOfRows).compactMap { outlineView.item(atRow: $0) as? FileNode }
        guard let index = rows.firstIndex(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return [] }
        let candidates = Array(rows.dropFirst(index + 1)) + Array(rows.prefix(index).reversed())
        return candidates.filter { !$0.url.isDescendantOrSame(of: url) }.map(\.url)
    }

    func didTrash(_ url: URL, neighbors: [URL], focusTree: Bool) {
        DocumentSession.documentsLeftForTrash(at: url)
        handleFolderChange(changedDirectory: url.deletingLastPathComponent())
        let visible = Dictionary((0..<outlineView.numberOfRows).compactMap { row -> (URL, Int)? in
            guard let node = outlineView.item(atRow: row) as? FileNode else { return nil }
            return (node.url, row)
        }, uniquingKeysWith: { first, _ in first })
        if let row = neighbors.lazy.compactMap({ visible[$0] }).first {
            selectRow(row)
        }
        if focusTree { window?.makeFirstResponder(outlineView) }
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

extension ProjectNavigatorView {
    private func contextMenuContent(at row: Int) -> NavigatorOutlineView.MenuContent? {
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileNode,
              node.placeholderID == nil else { return nil }
        let url = node.url
        let editorItems = node.kind == .document
            ? documentSession?.host.contextMenuEditorItems(for: url) ?? []
            : []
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
        if node.kind == .document && PinnedTabsStore.shared.contains(url) {
            let item = NSMenuItem(title: NSLocalizedString("Unpin Tab", comment: ""),
                                  action: #selector(togglePinnedTab(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.image = NSImage(systemSymbolName: "pin.slash", accessibilityDescription: nil)
            editorItemOverrides[.togglePinnedTab] = item
        }
        let builder = AppKitContextMenuBuilder(target: self, actions: [
            .togglePinnedTab: #selector(togglePinnedTab(_:)),
            .openInNewTab: #selector(openInNewTab(_:)),
            .openInNewWindow: #selector(openInNewWindow(_:)),
            .openWithDefaultApplication: #selector(openWithDefaultApplication(_:)),
            .quickLook: #selector(quickLookFromMenu(_:)),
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
            blueprint: .sidebar(for: context.surface, fileKind: node.kind)
        )
        let target = ProjectNavigatorContextMenuTarget(
            url: url,
            isDirectory: node.isDirectory,
            row: row
        )
        return .init(builder: builder, resolved: resolved, target: target, overrides: editorItemOverrides)
    }

    private var documentSession: DocumentSession? {
        (outlineView.window?.windowController as? DocumentWindowController)?.selected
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
            ) as? SidebarLabelCellView, !cell.label.isEditable else { continue }
            cell.label.textColor = SidebarLabelCellView.textColor(
                selected: row == selected, accent: accent)
        }
    }
}

extension ProjectNavigatorView: NSOutlineViewDataSource {

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? FileNode, node.placeholderID == nil else { return nil }
        return node.url as NSURL
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                     willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
        dragSources = draggedItems.compactMap { $0 as? FileNode }
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                     endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragSources = []
        springLoad(nil)
    }

    private func springLoad(_ folder: FileNode?) {
        guard springFolder !== folder else { return }
        springTimer?.invalidate()
        springTimer = nil
        springFolder = folder
        guard let folder, !outlineView.isItemExpanded(folder), outlineView.isExpandable(folder) else { return }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                guard let folder = self.springFolder, let window = self.window else { self.springLoad(nil); return }
                let outline = self.outlineView
                let point = outline.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                guard outline.visibleRect.contains(point),
                      outline.row(at: point) == outline.row(forItem: folder) else {
                    self.springLoad(nil)
                    return
                }
                guard ProcessInfo.processInfo.systemUptime >= deadline else { return }
                self.springLoad(nil)
                outline.animator().expandItem(folder)
            }
        }
        springTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func dropTarget(for item: FileNode?) -> FileNode? {
        guard item?.placeholderID == nil else { return nil }
        guard let item else { return rootNode }
        if item.isDirectory { return item }
        return (outlineView.parent(forItem: item) as? FileNode) ?? rootNode
    }

    func movable(_ sources: [FileNode], into folder: FileNode) -> [FileNode] {
        guard let rootNode, renameSession == nil, folder.isDirectory,
              folder.placeholderID == nil, sources.allSatisfy({ $0.placeholderID == nil }) else { return [] }
        let root = rootNode.url.resolvingSymlinksInPath()
        let target = folder.url.resolvingSymlinksInPath()
        guard target.isDescendantOrSame(of: root),
              (try? target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return [] }
        let top = sources.filter { node in
            !sources.contains { $0 !== node && $0.isDirectory && node.url.isDescendantOrSame(of: $0.url) }
        }
        for node in top {
            let url = node.url.resolvingSymlinksInPath()
            guard url.path != root.path, url.isDescendantOrSame(of: root),
                  url.deletingLastPathComponent().path != target.path,
                  !target.isDescendantOrSame(of: url),
                  (try? node.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return [] }
        }
        return top
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard info.draggingSource as? NSOutlineView === self.outlineView,
              let folder = dropTarget(for: item as? FileNode), !movable(dragSources, into: folder).isEmpty else {
            springLoad(nil)
            return []
        }
        springLoad(folder === rootNode ? nil : folder)
        outlineView.setDropItem(folder === rootNode ? nil : folder, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        springLoad(nil)
        guard info.draggingSource as? NSOutlineView === self.outlineView,
              let folder = dropTarget(for: item as? FileNode) else { return false }
        return moveNodes(dragSources, into: folder)
    }

    @discardableResult
    func moveNodes(_ nodes: [FileNode], into folder: FileNode) -> Bool {
        let sources = movable(nodes, into: folder)
        guard !sources.isEmpty, let rootNode else { return false }
        var names = Set<String>()
        let moves = sources.map { node in
            (node, folder.url.appendingPathComponent(node.displayName, isDirectory: node.isDirectory))
        }
        for (node, destination) in moves {
            guard names.insert(node.displayName).inserted,
                  !FileManager.default.fileExists(atPath: destination.path) else {
                showError(CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path]))
                return false
            }
        }
        // A grant may retry the operation. Keep the completed prefix so a
        // later permission failure cannot replay a successful move.
        var completed = 0
        func finish() {
            guard completed > 0 else { return }
            Task { await ProjectFileIndex.shared.invalidate(root: rootNode.url) }
            guard self.rootNode === rootNode else { return }
            let (source, destination) = moves[completed - 1]
            if moves.count == 1 {
                self.animateMove(source, into: folder, destination: destination)
            } else {
                self.refreshTree()
                self.reveal(destination)
            }
        }
        FolderWriteAccess.withAccess(to: folder.url, presenting: window, grantRoot: rootNode.url) {
            for (source, destination) in moves.dropFirst(completed) {
                let parent = source.url.deletingLastPathComponent()
                try FolderWriteAccess.withScopedAccess(to: parent) {
                    guard self.rootNode === rootNode, !self.movable([source], into: folder).isEmpty else {
                        throw CocoaError(.userCancelled)
                    }
                    guard !FileManager.default.fileExists(atPath: destination.path) else {
                        throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
                    }
                    try DocumentFolderRename.move(from: source.url, to: destination, sessions: DocumentSession.all,
                                                  fileURL: \.currentFileURL) { owner, original, url in
                        owner.handleRename(to: url, originalURL: original)
                    }
                }
                completed += 1
                self.movedParents.formUnion([parent.standardizedFileURL.path, folder.url.standardizedFileURL.path])
            }
        } then: {
            finish()
        } cancel: {
            finish()
        }
        return true
    }

    private func animateMove(_ source: FileNode, into folder: FileNode, destination: URL) {
        guard outlineView.row(forItem: source) >= 0 else {
            refreshTree()
            reveal(destination)
            return
        }
        let oldParent = outlineView.parent(forItem: source) as? FileNode
        let newParent = folder === rootNode ? nil : folder
        let oldIndex = outlineView.childIndex(forItem: source)
        guard let rootNode, oldIndex >= 0,
              newParent == nil || outlineView.isItemExpanded(folder),
              !outlineView.isItemExpanded(source) else {
            refreshTree()
            reveal(destination)
            return
        }
        let old = oldParent ?? rootNode
        var before = childrenShown(of: old)
        var after = childrenShown(of: folder)
        guard before.indices.contains(oldIndex), before[oldIndex] === source,
              !after.contains(where: { $0.url == destination }) else {
            refreshTree()
            reveal(destination)
            return
        }
        let index = after.firstIndex { FileNode.orderedBefore(source, $0) } ?? after.count
        before.remove(at: oldIndex)
        after.insert(source, at: index)
        // AppKit tracks the row by identity until the animation finishes.
        movingChildren = [old: before, folder: after]
        let finish: @MainActor () -> Void = { [weak self] in
            guard let self, self.rootNode === rootNode, self.movingChildren[old] != nil else { return }
            self.refreshTree()
            self.reveal(destination)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            outlineView.beginUpdates()
            outlineView.moveItem(at: oldIndex, inParent: oldParent, to: index, inParent: newParent)
            outlineView.endUpdates()
        } completionHandler: {
            MainActor.assumeIsolated { finish() }
        }
    }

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

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        item is FileNode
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
              expansion.shouldRecord(node),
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
