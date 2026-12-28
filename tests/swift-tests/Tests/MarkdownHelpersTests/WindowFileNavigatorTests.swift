import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class WindowFileNavigatorTests: XCTestCase {
    private var root: URL!
    private var oldRecent: Any?
    private var oldMode: Any?
    private var oldFavorites: Any?

    @MainActor
    private final class MockExternalActions: WorkspaceExternalFileActionHandling {
        var opened: [URL] = []
        var previews: [URL] = []
        var closeCount = 0

        func open(withDefaultApplication url: URL) -> Bool {
            opened.append(url)
            return true
        }

        func quickLook(_ url: URL) -> Bool {
            previews.append(url)
            return true
        }

        func closeQuickLook() { closeCount += 1 }
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        oldRecent = UserDefaults.standard.object(forKey: "ProjectNavigator.RecentFolders")
        oldMode = UserDefaults.standard.object(forKey: "Sidebar.Mode")
        oldFavorites = UserDefaults.standard.object(forKey: "ProjectNavigator.PinnedFolders")
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(oldRecent, forKey: "ProjectNavigator.RecentFolders")
        UserDefaults.standard.set(oldMode, forKey: "Sidebar.Mode")
        UserDefaults.standard.set(oldFavorites, forKey: "ProjectNavigator.PinnedFolders")
        if let root { ViewStateStore.shared.clearExpandedFolders(for: root) }
        try FileManager.default.removeItem(at: root)
    }

    private func file(_ path: String) throws -> URL {
        let url = root.appending(path: path).standardizedFileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# \(path)".utf8).write(to: url)
        return url
    }

    private func row(_ url: URL, in tree: ProjectNavigatorView) throws -> Int {
        try XCTUnwrap((0..<tree.outlineView.numberOfRows).first {
            (tree.outlineView.item(atRow: $0) as? FileNode)?.url.standardizedFileURL == url.standardizedFileURL
        })
    }

    private func selected(in tree: ProjectNavigatorView) -> URL? {
        (tree.outlineView.item(atRow: tree.outlineView.selectedRow) as? FileNode)?.url.standardizedFileURL
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Condition was not met within five seconds")
    }

    private func menuItems(in tree: ProjectNavigatorView) -> [NSMenuItem] {
        tree.makeMoreMenu().items.filter { !$0.isSeparatorItem }
    }

    private func menuItem(_ title: String, in tree: ProjectNavigatorView) throws -> NSMenuItem {
        try XCTUnwrap(menuItems(in: tree).first { $0.title == title })
    }

    @discardableResult
    private func perform(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }

    func testGlobalDisplayChangesRestoreVisibleSelectionAndExpansion() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let note = try file("folder/note.md")
        let image = try file("folder/image.png")
        _ = try file("folder/code.swift")
        let trees = [ProjectNavigatorView(), ProjectNavigatorView()]
        for tree in trees {
            tree.setRoot(root)
            tree.setCurrentFile(note)
            tree.restoreDocumentSelection()
            XCTAssertEqual(tree.outlineView.numberOfRows, 3)
            tree.outlineView.selectRowIndexes([try row(image, in: tree)], byExtendingSelection: false)
        }
        var dismissed = 0
        for tree in trees {
            tree.onPreviewFile = { if $0 == nil { dismissed += 1 } }
        }
        let settings = FileTreeSettings(mode: .documents, attachments: [.images], rules: [.init(pattern: "**/drafts")])
        settings.save(to: defaults)
        XCTAssertEqual(FileTreeSettings.load(from: defaults), settings)
        XCTAssertEqual(dismissed, 2)
        for tree in trees {
            XCTAssertEqual(tree.outlineView.numberOfRows, 2)
            XCTAssertEqual(selected(in: tree), note)
        }
        FileTreeSettings(mode: .all).save(to: defaults)
        for tree in trees {
            XCTAssertEqual(tree.outlineView.numberOfRows, 4)
            XCTAssertEqual(selected(in: tree), note)
        }
    }

    func testBrowsingExternalFilesNeverChangesTheDocumentSession() throws {
        let tree = ProjectNavigatorView()
        let document = try file("note.md")
        let image = try file("image.png")
        let pdf = try file("report.pdf")
        tree.setRoot(root)
        tree.setCurrentFile(document)
        tree.outlineView.selectRowIndexes([try row(pdf, in: tree)], byExtendingSelection: false)
        tree.restoreDocumentSelection()
        XCTAssertEqual(selected(in: tree), document)
        tree.onSelectFile = { _ in XCTFail("Preview selected a new document") }
        var items: [URL?] = []
        tree.onPreviewFile = { items.append($0?.standardizedFileURL) }
        tree.outlineView.onBrowseRow?(try row(image, in: tree))
        tree.outlineView.onBrowseRow?(try row(pdf, in: tree))
        tree.outlineView.onBrowseRow?(try row(document, in: tree))
        XCTAssertEqual(items, [image, pdf, nil])
        tree.outlineView.onBrowseRow?(try row(image, in: tree))
        tree.setRoot(nil)
        XCTAssertEqual(items, [image, pdf, nil, image, nil])
    }

    func testExternalDoubleClickAndQuickLookUseInjectedSystemActionsOnce() throws {
        let document = try file("index.md")
        let external = try file("pixel.png")
        let other = try file("other/index.md")
        let tree = ProjectNavigatorView()
        let actions = MockExternalActions()
        tree.externalFileActions = actions
        tree.setRoot(root)
        tree.setCurrentFile(document)
        var documentSelections: [URL] = []
        tree.onSelectFile = { documentSelections.append($0) }
        let externalRow = try row(external, in: tree)
        tree.outlineView.selectRowIndexes([externalRow], byExtendingSelection: false)

        let doubleAction = try XCTUnwrap(tree.outlineView.doubleAction)
        XCTAssertTrue(NSApp.sendAction(doubleAction, to: tree.outlineView.target, from: tree.outlineView))
        XCTAssertEqual(actions.opened.map { $0.resolvingSymlinksInPath() }, [external.resolvingSymlinksInPath()])
        XCTAssertTrue(actions.previews.isEmpty)

        tree.outlineView.onQuickLookRow?(externalRow)
        XCTAssertEqual(actions.opened.map { $0.resolvingSymlinksInPath() }, [external.resolvingSymlinksInPath()])
        XCTAssertEqual(actions.previews.map { $0.resolvingSymlinksInPath() }, [external.resolvingSymlinksInPath()])
        XCTAssertTrue(documentSelections.isEmpty)
        XCTAssertEqual(selected(in: tree), external)

        tree.setRoot(other.deletingLastPathComponent())
        XCTAssertEqual(actions.closeCount, 1)
    }

    func testMarkdownAndPlainTextKeyboardActivationStillOpenInTheDocumentSession() throws {
        let current = try file("current.md")
        let markdown = try file("next.md")
        let text = try file("notes.txt")
        let tree = ProjectNavigatorView()
        let actions = MockExternalActions()
        tree.externalFileActions = actions
        tree.setRoot(root)
        tree.setCurrentFile(current)
        var opened: [URL] = []
        tree.onSelectFile = { opened.append($0.standardizedFileURL) }

        tree.outlineView.onActivateRow?(try row(markdown, in: tree))
        tree.outlineView.onActivateRow?(try row(text, in: tree))

        XCTAssertEqual(opened, [markdown, text])
        XCTAssertTrue(actions.opened.isEmpty)
        XCTAssertTrue(actions.previews.isEmpty)
    }

    func testBackgroundMenuTargetsRootWithSelectedChildFolder() throws {
        _ = try file("Folder/child.md")
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        let outline = tree.outlineView
        outline.selectRowIndexes([0], byExtendingSelection: false)
        let folder = try XCTUnwrap(outline.item(atRow: 0) as? FileNode)
        outline.expandItem(folder)
        let menu = try XCTUnwrap(outline.backgroundMenu?())
        XCTAssertFalse(menu.allowsContextMenuPlugIns)
        let actions = menu.items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(actions.map(\.title), [
            "New File", "New Folder",
            "Search Files…", "Collapse All Folders", "Show in Finder", "Copy Path",
        ])
        for item in actions.prefix(2) + actions.suffix(2) {
            XCTAssertEqual(item.representedObject as? URL, root)
        }
        XCTAssertTrue(actions[3].isEnabled)
        let creation = menuItems(in: tree).prefix(2)
        XCTAssertEqual(creation.map(\.title), ["New File", "New Folder"])
        XCTAssertTrue(creation.allSatisfy { $0.representedObject as? URL == root })
        XCTAssertTrue(perform(actions[1]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "New Folder").path))
    }

    func testEmptyTreeReceivesBackgroundMenuAndUsesFullHeight() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 440),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let tree = ProjectNavigatorView()
        window.contentView = tree
        let outline = tree.outlineView
        XCTAssertNil(outline.backgroundMenu?())
        tree.setRoot(root)
        tree.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(outline.enclosingScrollView)
        XCTAssertEqual(scroll.frame.minY, tree.bounds.minY, accuracy: 1)
        let point = outline.convert(NSPoint(x: 80, y: 300), to: nil)
        XCTAssertTrue(tree.hitTest(point) === outline)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(outline.menu(for: event))
        XCTAssertEqual(menu.item(withTitle: "New File")?.isEnabled, true)
        XCTAssertEqual(menu.item(withTitle: "Collapse All Folders")?.isEnabled, false)
    }

    func testExternalDirectoryChangesRefreshOnlyLoadedRowsAndPreserveExpansion() async throws {
        let existing = try file("assets/existing.png")
        let other = try file("other/keep.md")
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        tree.revealFile(other)
        tree.revealFile(existing)
        let assets = existing.deletingLastPathComponent()
        let otherFolder = other.deletingLastPathComponent()
        let assetsNode = try XCTUnwrap((0..<tree.outlineView.numberOfRows).lazy.compactMap {
            tree.outlineView.item(atRow: $0) as? FileNode
        }.first { $0.url.standardizedFileURL == assets })
        XCTAssertTrue(tree.outlineView.isItemExpanded(assetsNode))

        let added = try file("assets/added.pdf")
        try await waitFor {
            (0..<tree.outlineView.numberOfRows).contains {
                (tree.outlineView.item(atRow: $0) as? FileNode)?.url.standardizedFileURL == added
            }
        }
        try FileManager.default.removeItem(at: existing)
        try await waitFor {
            !(0..<tree.outlineView.numberOfRows).contains {
                (tree.outlineView.item(atRow: $0) as? FileNode)?.url.standardizedFileURL == existing
            }
        }
        let expanded = NavigatorOutlineRefresh.expandedURLs(in: tree.outlineView)
        XCTAssertTrue(expanded.contains(assets))
        XCTAssertTrue(expanded.contains(otherFolder))
        XCTAssertNotNil(try? row(added, in: tree))
    }

    func testSwitchingDocumentsPreservesWindowTreeAndRoutesOpenToActiveDocument() throws {
        let firstFile = try file("workspace/Folder/first.md")
        let otherFile = try file("elsewhere/pinned.md")
        let workspace = root.appending(path: "workspace").standardizedFileURL
        for index in 0..<50 { _ = try file("workspace/row-\(index).md") }
        let tree = ProjectNavigatorView()
        tree.setRoot(workspace)
        let first = SidebarViewController(navigator: tree)
        let second = SidebarViewController(navigator: tree)
        first.prepare(for: firstFile)
        second.prepare(for: otherFile)
        first.setMode(.files)
        second.setMode(.files)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = first
        first.attachNavigator(tree)
        first.view.layoutSubtreeIfNeeded()
        tree.revealFile(firstFile)
        let folder = try XCTUnwrap(tree.outlineView.item(atRow: 0) as? FileNode)
        XCTAssertTrue(tree.outlineView.isItemExpanded(folder))
        let browseFile = root.appending(path: "workspace/row-30.md").standardizedFileURL
        let browseRow = try row(browseFile, in: tree)
        tree.outlineView.selectRowIndexes([browseRow], byExtendingSelection: false)
        tree.outlineView.scrollRowToVisible(browseRow)
        let scroll = try XCTUnwrap(tree.outlineView.enclosingScrollView)
        let position = scroll.contentView.bounds.origin
        var firstOpened: [URL] = []
        var secondOpened: [URL] = []
        first.onSelectFile = { firstOpened.append($0) }
        second.onSelectFile = { secondOpened.append($0) }
        var returnedToSecond = false
        second.onReturnToDocument = { returnedToSecond = true }

        first.detachNavigator()
        window.contentViewController = second
        second.attachNavigator(tree)
        second.view.layoutSubtreeIfNeeded()
        tree.outlineView.returnToDocument?()
        XCTAssertTrue(returnedToSecond)
        XCTAssertEqual(tree.rootURL, workspace)
        XCTAssertEqual(selected(in: tree), browseFile)
        XCTAssertTrue(tree.outlineView.isItemExpanded(folder))
        XCTAssertEqual(scroll.contentView.bounds.origin, position)
        second.focusRows(returnToDocument: {})
        tree.outlineView.onActivateRow?(browseRow)
        XCTAssertEqual(secondOpened.map(\.standardizedFileURL), [browseFile])
        XCTAssertTrue(firstOpened.isEmpty)
        XCTAssertTrue(window.firstResponder === tree.outlineView)

        // Background document events cannot move the active navigator.
        first.prepare(for: try file("third/background.md"))
        first.setCurrentPendingDocument(UUID())
        first.openFileClosed()
        XCTAssertEqual(selected(in: tree), browseFile)
        XCTAssertEqual(tree.rootURL, workspace)
        XCTAssertEqual(scroll.contentView.bounds.origin, position)

        // Locate uses the active document, including one outside the workspace.
        let locate = try menuItem("Locate Current File", in: tree)
        XCTAssertTrue(locate.isEnabled)
        XCTAssertTrue(perform(locate))
        XCTAssertEqual(tree.rootURL, otherFile.deletingLastPathComponent())
        XCTAssertEqual(selected(in: tree), otherFile)
        second.prepare(for: nil)
        XCTAssertFalse(try menuItem("Locate Current File", in: tree).isEnabled)
        window.contentViewController = nil
    }

    func testMoreButtonStyleAndSharedCapsule() throws {
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        XCTAssertTrue(tree.moreButton.isEnabled)
        XCTAssertEqual(tree.moreButton.contentTintColor, .labelColor)
        XCTAssertEqual(tree.moreButton.toolTip, "More")
        XCTAssertEqual(tree.moreButton.accessibilityLabel(), "More")

        let row = try XCTUnwrap(tree.moreButton.superview as? NSStackView)
        let popUp = try XCTUnwrap(row.arrangedSubviews.compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertEqual(row.arrangedSubviews.count, 2)
        XCTAssertTrue(popUp.superview === row)
        XCTAssertTrue(tree.moreButton.superview === row)
        let capsule = try XCTUnwrap(row.superview?.superview)
        if #available(macOS 26.0, *) {
            XCTAssertTrue(capsule is NSGlassEffectView || capsule is NSBox)
        } else {
            XCTAssertTrue(capsule is NSBox)
        }
        let topBar = try XCTUnwrap(capsule.superview)
        topBar.frame = NSRect(x: 0, y: 0, width: 260, height: 38)
        topBar.needsLayout = true
        topBar.layoutSubtreeIfNeeded()
        let popUpFrame = popUp.frame
        let moreFrame = tree.moreButton.frame
        XCTAssertFalse(popUpFrame.isEmpty)
        XCTAssertFalse(moreFrame.isEmpty)
        XCTAssertTrue(popUpFrame.intersection(moreFrame).isEmpty)
        XCTAssertLessThanOrEqual(moreFrame.maxX, row.bounds.maxX + 0.5)
    }

    func testMoreMenuWithoutRootDisablesEveryAction() {
        let tree = ProjectNavigatorView()
        XCTAssertTrue(tree.moreButton.isEnabled)
        let items = menuItems(in: tree)
        XCTAssertEqual(items.map(\.title), [
            "New File",
            "New Folder",
            "Locate Current File",
            "Search Files…",
            "Collapse All Folders",
            "Add to Favorites",
            "Show in Finder",
            "Copy Path",
        ])
        XCTAssertTrue(items.allSatisfy { !$0.isEnabled })
        XCTAssertTrue(items.allSatisfy { $0.representedObject == nil })
        XCTAssertFalse(tree.makeMoreMenu().autoenablesItems)
    }

    func testMoreMenuRootActionsAndFavoriteToggle() throws {
        let file = try file("current.md")
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        tree.setCurrentFile(file)
        let name = FileManager.default.displayName(atPath: root.path)
        let items = menuItems(in: tree)
        XCTAssertEqual(items.map(\.title), [
            "New File",
            "New Folder",
            "Locate Current File",
            "Search Files…",
            "Collapse All Folders",
            "Add “\(name)” to Favorites",
            "Show in Finder",
            "Copy Path",
        ])
        XCTAssertTrue(items.filter { $0.title != "Collapse All Folders" }.allSatisfy(\.isEnabled))
        let locate = items[2]
        let collapse = items[4]
        XCTAssertFalse(collapse.isEnabled)
        let favorite = items[5]
        let showInFinder = items[6]
        let copyPath = items[7]
        XCTAssertNil(locate.representedObject)
        XCTAssertNil(collapse.representedObject)
        XCTAssertEqual(favorite.representedObject as? URL, root.standardizedFileURL)
        XCTAssertEqual(showInFinder.representedObject as? URL, root.standardizedFileURL)
        XCTAssertEqual(copyPath.representedObject as? URL, root.standardizedFileURL)

        XCTAssertTrue(perform(favorite))
        XCTAssertTrue(FavoriteFolders.contains(root))
        let remove = try menuItem("Remove “\(name)” from Favorites", in: tree)
        XCTAssertTrue(remove.isEnabled)
        XCTAssertTrue(perform(remove))
        XCTAssertFalse(FavoriteFolders.contains(root))
    }

    func testMoreMenuCollapsesAllFoldersAndClearsPersistedExpansion() throws {
        _ = try file("Folder/Nested/child.md")
        _ = try file("Other/child.md")
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        let folderURL = root.appending(path: "Folder", directoryHint: .isDirectory)
        let nestedURL = folderURL.appending(path: "Nested", directoryHint: .isDirectory)
        let folder = try XCTUnwrap(tree.outlineView.item(atRow: try row(folderURL, in: tree)) as? FileNode)
        tree.outlineView.expandItem(folder)
        let nested = try XCTUnwrap(tree.outlineView.item(atRow: try row(nestedURL, in: tree)) as? FileNode)
        tree.outlineView.expandItem(nested)
        XCTAssertTrue(tree.outlineView.isItemExpanded(folder))
        XCTAssertTrue(tree.outlineView.isItemExpanded(nested))
        XCTAssertEqual(ViewStateStore.shared.expandedFolders(for: root), ["Folder", "Folder/Nested"])

        let collapse = try menuItem("Collapse All Folders", in: tree)
        XCTAssertTrue(collapse.isEnabled)
        XCTAssertTrue(perform(collapse))
        XCTAssertFalse(tree.outlineView.isItemExpanded(folder))
        XCTAssertFalse(tree.outlineView.isItemExpanded(nested))
        XCTAssertTrue(ViewStateStore.shared.expandedFolders(for: root).isEmpty)

        tree.setRoot(nil)
        tree.setRoot(root)
        let reopened = try XCTUnwrap(tree.outlineView.item(atRow: try row(folderURL, in: tree)) as? FileNode)
        XCTAssertFalse(tree.outlineView.isItemExpanded(reopened))
    }

    func testExplicitLocateExpandsCurrentWorkspaceWithoutChangingRoot() throws {
        let url = try file("Folder/nested/document.md")
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        tree.setCurrentFile(url)
        XCTAssertEqual(tree.outlineView.numberOfRows, 1)
        XCTAssertEqual(tree.outlineView.selectedRow, -1)
        tree.revealFile(url)
        XCTAssertEqual(tree.rootURL, root)
        XCTAssertEqual(selected(in: tree), url)
        tree.setCurrentFile(nil)
        XCTAssertEqual(selected(in: tree), url)
    }

    func testRestoringWorkspaceAfterNestedDocumentKeepsRequestedRoot() throws {
        let workspace = root.appending(path: "workspace", directoryHint: .isDirectory)
        let nestedFile = try file("workspace/Folder/nested/document.md")
        let tree = ProjectNavigatorView()
        let sidebar = SidebarViewController(navigator: tree)
        sidebar.prepare(for: nestedFile)
        XCTAssertEqual(tree.rootURL, nestedFile.deletingLastPathComponent())

        sidebar.openFolder(workspace, selectedFileURL: nestedFile)

        XCTAssertEqual(tree.rootURL, workspace)
        XCTAssertEqual(selected(in: tree), nestedFile)
    }

    func testDeletionSelectsNextThenPreviousAndKeepsTreeFocus() throws {
        let files = try ["A.md", "B.md", "C.md"].map(file)
        let tree = ProjectNavigatorView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let window = NSWindow(contentRect: tree.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = tree
        tree.setRoot(root)
        tree.outlineView.selectRowIndexes([try row(files[1], in: tree)], byExtendingSelection: false)
        XCTAssertTrue(window.makeFirstResponder(tree.outlineView))
        for (removed, expected) in [(files[1], files[2]), (files[2], files[0])] {
            let neighbors = tree.neighborsAfterRemoving(removed)
            try FileManager.default.removeItem(at: removed)
            tree.didTrash(removed, neighbors: neighbors, focusTree: true)
            XCTAssertEqual(selected(in: tree), expected)
            XCTAssertTrue(window.firstResponder === tree.outlineView)
        }
        let neighbors = tree.neighborsAfterRemoving(files[0])
        try FileManager.default.removeItem(at: files[0])
        tree.didTrash(files[0], neighbors: neighbors, focusTree: true)
        XCTAssertEqual(tree.outlineView.selectedRow, -1)
        XCTAssertTrue(window.firstResponder === tree.outlineView)
        window.contentView = nil
    }

    func testDeletingExpandedFolderSkipsItsDescendants() throws {
        let nested = try file("Folder/child.md")
        let next = try file("Z.md")
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        tree.revealFile(nested)
        let folder = nested.deletingLastPathComponent()
        XCTAssertEqual(tree.neighborsAfterRemoving(folder).map(\.standardizedFileURL), [next])
    }

    func testEachDocumentKeepsItsOwnOutline() throws {
        let tree = ProjectNavigatorView()
        let first = SidebarViewController(navigator: tree)
        let second = SidebarViewController(navigator: tree)
        first.prepare(for: try file("a.md"))
        second.prepare(for: try file("b.md"))
        first.refreshOutline(outline: MarkdownTOC.parse("# Alpha"), fileName: "a.md")
        second.refreshOutline(outline: MarkdownTOC.parse("# Beta"), fileName: "b.md")
        func outline(in view: NSView) -> NSOutlineView? {
            if let outline = view as? NSOutlineView { return outline }
            return view.subviews.lazy.compactMap { outline(in: $0) }.first
        }
        let a = try XCTUnwrap(outline(in: first.view))
        let b = try XCTUnwrap(outline(in: second.view))
        XCTAssertEqual((a.item(atRow: 1) as? TOCNode)?.title, "Alpha")
        XCTAssertEqual((b.item(atRow: 1) as? TOCNode)?.title, "Beta")
    }

    func testTabMenuOffersLocateForSavedAndPinnedDocuments() {
        let bar = DocumentTabBar()
        for (id, saved) in [(DocumentTab.regular(UUID()), true), (.pinned("/tmp/pinned.md"), true), (.regular(UUID()), false)] {
            let item = DocumentTabBar.Item(id: id, title: "file", edited: false, canPin: saved)
            let menu = bar.menu(for: item)
            let action = menu.items.last
            XCTAssertEqual((action?.representedObject as? (DocumentTab, DocumentTabBar.Action))?.1, .reveal)
            XCTAssertTrue(menu.items[menu.items.count - 2].isSeparatorItem)
            XCTAssertEqual(action?.isEnabled, saved)
        }
    }
}
