import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class WindowFileNavigatorTests: XCTestCase {
    private var root: URL!
    private var oldRecent: Any?
    private var oldMode: Any?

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
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(oldRecent, forKey: "ProjectNavigator.RecentFolders")
        UserDefaults.standard.set(oldMode, forKey: "Sidebar.Mode")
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

    private func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField { return field }
        return view.subviews.lazy.compactMap(textField).first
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

    func testNameFilterFindsExternalFilesAndTheirAncestors() async throws {
        let image = try file("assets/pixel.png")
        _ = try file("index.md")
        let tree = ProjectNavigatorView()
        tree.setRoot(root)
        let field = try XCTUnwrap(textField(in: tree.filterBar))
        field.stringValue = "pixel"
        tree.filterBar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))

        try await waitFor {
            (0..<tree.outlineView.numberOfRows).contains {
                (tree.outlineView.item(atRow: $0) as? FileNode)?.url.standardizedFileURL == image
            }
        }
        let visible = (0..<tree.outlineView.numberOfRows).compactMap {
            (tree.outlineView.item(atRow: $0) as? FileNode)?.displayName
        }
        XCTAssertEqual(visible, ["assets", "pixel.png"])
        tree.filterBar.clearFilter()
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

        // The locate button uses the active document, including one outside the workspace.
        XCTAssertTrue(tree.revealButton.isEnabled)
        tree.revealButton.performClick(nil)
        XCTAssertEqual(tree.rootURL, otherFile.deletingLastPathComponent())
        XCTAssertEqual(selected(in: tree), otherFile)
        second.prepare(for: nil)
        XCTAssertFalse(tree.revealButton.isEnabled)
        window.contentViewController = nil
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
