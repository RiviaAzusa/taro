import XCTest
@testable import MarkdownHelpers

/// A folder event names the folder that changed. The navigator reloads that
/// folder's children and leaves the other open branches alone.
final class FolderChangeScopeTests: XCTestCase {
    private var temporaryFolders: [URL] = []

    private var root: URL { URL(fileURLWithPath: "/tmp/project", isDirectory: true).standardizedFileURL }
    private func path(_ relative: String) -> String {
        root.appendingPathComponent(relative).standardizedFileURL.path
    }
    private func url(_ relative: String) -> URL {
        URL(fileURLWithPath: path(relative), isDirectory: true)
    }

    func testAChangeToALoadedFolderOnlyReloadsItsChildren() {
        let scope = FolderChangeScope.select(
            changedDirectory: url("notes"),
            root: root,
            loadedPaths: [root.path, path("notes"), path("notes/drafts"), path("photos")],
            isDirectory: { _ in true })
        XCTAssertEqual(scope, .children(of: path("notes")))
    }

    func testEachSiblingFolderKeepsItsOwnScope() {
        let loaded = Set([root.path, path("notes"), path("photos")])
        XCTAssertEqual(
            FolderChangeScope.select(changedDirectory: url("photos"), root: root,
                                     loadedPaths: loaded, isDirectory: { _ in true }),
            .children(of: path("photos")))
        XCTAssertEqual(
            FolderChangeScope.select(changedDirectory: url("notes"), root: root,
                                     loadedPaths: loaded, isDirectory: { _ in true }),
            .children(of: path("notes")))
    }

    func testPathVariantsOfOneFolderSelectTheSameChildren() {
        let notes = url("notes")
        for variant in [notes.appendingPathComponent("."),
                        URL(fileURLWithPath: path("other/../notes"), isDirectory: true)] {
            XCTAssertEqual(
                FolderChangeScope.select(changedDirectory: variant, root: root,
                                         loadedPaths: [root.path, path("notes")],
                                         isDirectory: { _ in true }),
                .children(of: path("notes")))
        }
    }

    func testUnknownEventsAndTheRootReloadTheWholeTree() {
        let loaded: Set<String> = [root.path, path("notes")]
        XCTAssertEqual(
            FolderChangeScope.select(changedDirectory: nil, root: root,
                                     loadedPaths: loaded, isDirectory: { _ in true }),
            .wholeTree)
        XCTAssertEqual(
            FolderChangeScope.select(changedDirectory: url("never-opened"), root: root,
                                     loadedPaths: loaded, isDirectory: { _ in true }),
            .wholeTree)
        XCTAssertEqual(
            FolderChangeScope.select(changedDirectory: root, root: root,
                                     loadedPaths: loaded, isDirectory: { _ in true }),
            .wholeTree)
    }

    func testAFolderThatIsGoneReloadsTheWholeTree() {
        XCTAssertEqual(
            FolderChangeScope.select(changedDirectory: url("notes"), root: root,
                                     loadedPaths: [root.path, path("notes")],
                                     isDirectory: { _ in false }),
            .wholeTree)
    }

    func testOnlyTheChangedFolderLosesItsChildren() throws {
        let folder = try makeFolder()
        _ = try makeFolder(folder.appendingPathComponent("notes"))
        _ = try makeFolder(folder.appendingPathComponent("photos"))
        writeFile("draft", in: folder.appendingPathComponent("notes"))
        writeFile("trip", in: folder.appendingPathComponent("photos"))

        let rootNode = FileNode(url: folder, isDirectory: true)
        let notes = try XCTUnwrap(rootNode.children().first { $0.displayName == "notes" })
        let photos = try XCTUnwrap(rootNode.children().first { $0.displayName == "photos" })
        let notesChildren = notes.children()
        let photosChildren = photos.children()
        XCTAssertFalse(notesChildren.isEmpty)
        XCTAssertFalse(photosChildren.isEmpty)

        let scope = FolderChangeScope.select(
            changedDirectory: notes.url,
            root: folder,
            loadedPaths: Set([folder, notes.url, photos.url].map(\.standardizedFileURL.path)),
            isDirectory: { _ in true })
        let invalidated = try XCTUnwrap(rootNode.invalidateChildren(for: scope))

        XCTAssertTrue(invalidated === notes)
        XCTAssertNil(notes.cachedChildren)
        XCTAssertEqual(photos.cachedChildren?.count, photosChildren.count)
        XCTAssertTrue(photos.cachedChildren?.first === photosChildren.first)
        XCTAssertEqual(rootNode.children().count, 2)
    }

    func testAChangeOutsideTheLoadedTreeInvalidatesNothing() throws {
        let folder = try makeFolder()
        _ = try makeFolder(folder.appendingPathComponent("notes"))
        let rootNode = FileNode(url: folder, isDirectory: true)
        let notes = try XCTUnwrap(rootNode.children().first { $0.displayName == "notes" })
        _ = notes.children()

        let scope = FolderChangeScope.select(
            changedDirectory: URL(fileURLWithPath: "/tmp/elsewhere", isDirectory: true),
            root: folder,
            loadedPaths: Set([folder, notes.url].map(\.standardizedFileURL.path)),
            isDirectory: { _ in true })
        XCTAssertNil(rootNode.invalidateChildren(for: scope))
        XCTAssertNotNil(notes.cachedChildren)
    }

    private func makeFolder(_ url: URL? = nil) throws -> URL {
        let folder = url ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if url == nil { temporaryFolders.append(folder) }
        return folder
    }

    override func tearDown() {
        for folder in temporaryFolders {
            try? FileManager.default.removeItem(at: folder)
        }
        temporaryFolders.removeAll()
    }

    private func writeFile(_ contents: String, in folder: URL) {
        try? Data(contents.utf8).write(to: folder.appendingPathComponent("\(contents).md"))
    }
}
