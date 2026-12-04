import AppKit
import XCTest
@testable import MarkdownHelpers

/// Reloading one folder must keep the folders open below it. The outline reads
/// that state through its data source, so it has to be collected before the
/// reloaded folder's cached children are dropped.
@MainActor
final class NavigatorOutlineRefreshTests: XCTestCase {
    private var temporaryFolders: [URL] = []

    private final class TreeDataSource: NSObject, NSOutlineViewDataSource {
        private let root: FileNode

        init(root: FileNode) {
            self.root = root
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            node(item)?.children().count ?? 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            node(item)?.children()[index] as Any
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? FileNode)?.isDirectory == true
        }

        /// The tree's root is the outline's top level, as in the navigator.
        private func node(_ item: Any?) -> FileNode? {
            item as? FileNode ?? root
        }
    }

    func testAnOpenSubfolderSurvivesARefreshOfItsParent() throws {
        let folder = try makeFolder()
        let docs = folder.appendingPathComponent("docs")
        let guide = docs.appendingPathComponent("guide")
        let deep = guide.appendingPathComponent("deep")
        let photos = folder.appendingPathComponent("photos")
        for directory in [docs, guide, deep, photos] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        writeFile("a", in: docs)
        writeFile("b", in: guide)
        writeFile("c", in: deep)
        writeFile("p", in: photos)

        let rootNode = FileNode(url: folder, isDirectory: true)
        let (window, outline, source) = makeOutline(root: rootNode)
        let docsNode = try XCTUnwrap(rootNode.children().first { $0.displayName == "docs" })
        let photosNode = try XCTUnwrap(rootNode.children().first { $0.displayName == "photos" })
        let guideNode = try XCTUnwrap(docsNode.children().first { $0.displayName == "guide" })
        let deepNode = try XCTUnwrap(guideNode.children().first { $0.displayName == "deep" })
        for node in [docsNode, guideNode, deepNode, photosNode] {
            outline.expandItem(node)
            XCTAssertTrue(outline.isItemExpanded(node), node.displayName)
        }
        let rowsBefore = outline.numberOfRows
        XCTAssertGreaterThan(rowsBefore, 0)
        withExtendedLifetime(source) {}

        // A save in `docs` replaces a file; a new one arrives with it.
        writeFile("new", in: docs)
        let scope = FolderChangeScope.select(
            changedDirectory: docsNode.url,
            root: folder,
            loadedPaths: Set([folder, docs, guide, deep, photos].map(\.standardizedFileURL.path)),
            isDirectory: { _ in true })
        XCTAssertTrue(NavigatorOutlineRefresh.children(of: scope, in: outline, of: rootNode))

        let reloadedDocs = try XCTUnwrap(rootNode.loadedNode(atPath: docs.standardizedFileURL.path))
        XCTAssertEqual(reloadedDocs.cachedChildren?.filter { !$0.isDirectory }.map(\.displayName),
                       ["a.md", "new.md"])
        let openAfter = NavigatorOutlineRefresh.expandedURLs(in: outline)
        for directory in [docs, guide, deep, photos] {
            XCTAssertTrue(openAfter.contains(directory.standardizedFileURL), directory.lastPathComponent)
        }
        XCTAssertTrue(outline.isItemExpanded(photosNode))
        XCTAssertEqual(outline.numberOfRows, rowsBefore + 1)
        window.close()
    }

    func testAScopeOutsideTheTreeReloadsNothing() throws {
        let folder = try makeFolder()
        let notes = folder.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        writeFile("draft", in: notes)

        let rootNode = FileNode(url: folder, isDirectory: true)
        let (window, outline, source) = makeOutline(root: rootNode)
        let notesNode = try XCTUnwrap(rootNode.children().first { $0.displayName == "notes" })
        outline.expandItem(notesNode)
        let rowsBefore = outline.numberOfRows
        withExtendedLifetime(source) {}

        let scope = FolderChangeScope.select(
            changedDirectory: URL(fileURLWithPath: "/tmp/elsewhere", isDirectory: true),
            root: folder,
            loadedPaths: [folder.path, notes.path],
            isDirectory: { _ in true })
        XCTAssertFalse(NavigatorOutlineRefresh.children(of: scope, in: outline, of: rootNode))
        XCTAssertNotNil(notesNode.cachedChildren)
        XCTAssertEqual(outline.numberOfRows, rowsBefore)
        window.close()
    }

    private func makeOutline(root: FileNode) -> (NSWindow, NSOutlineView, TreeDataSource) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 360),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 360))
        window.contentView = content
        let outline = NSOutlineView(frame: content.bounds)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        let source = TreeDataSource(root: root)
        outline.dataSource = source
        content.addSubview(outline)
        outline.reloadData()
        return (window, outline, source)
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temporaryFolders.append(folder)
        return folder
    }

    override func tearDown() {
        for folder in temporaryFolders {
            try? FileManager.default.removeItem(at: folder)
        }
        temporaryFolders.removeAll()
    }

    private func writeFile(_ name: String, in folder: URL) {
        try? Data(name.utf8).write(to: folder.appendingPathComponent("\(name).md"))
    }
}
