import XCTest

@testable import MarkdownHelpers

final class DocumentTrashResolutionTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/notes", isDirectory: true)

    // MARK: Affecting open documents

    func testTheFileItselfAndAnythingInsideItAreAffected() {
        XCTAssertTrue(DocumentTrashResolution.affects(URL(fileURLWithPath: "/tmp/notes"), trashed: folder))
        XCTAssertTrue(DocumentTrashResolution.affects(URL(fileURLWithPath: "/tmp/notes/a.md"), trashed: folder))
        XCTAssertTrue(DocumentTrashResolution.affects(URL(fileURLWithPath: "/tmp/notes/drafts/old/b.md"), trashed: folder))
        XCTAssertTrue(DocumentTrashResolution.affects(URL(fileURLWithPath: "/tmp/notes/a.md"), trashed: URL(fileURLWithPath: "/tmp/notes/a.md")))
    }

    func testASiblingSharingTheNamePrefixIsSpared() {
        XCTAssertFalse(DocumentTrashResolution.affects(URL(fileURLWithPath: "/tmp/notes.md"), trashed: folder))
        XCTAssertFalse(DocumentTrashResolution.affects(URL(fileURLWithPath: "/tmp/notes-old/a.md"), trashed: folder))
        XCTAssertFalse(DocumentTrashResolution.affects(URL(fileURLWithPath: "/tmp/no/a.md"), trashed: folder))
    }

    func testTheTrashedFolderIsNotAffectedByAFileInsideIt() {
        XCTAssertFalse(DocumentTrashResolution.affects(folder, trashed: URL(fileURLWithPath: "/tmp/notes/a.md")))
    }

    func testUnstandardizedPathsAreComparedByTheirResolvedLocation() {
        XCTAssertTrue(DocumentTrashResolution.affects(
            URL(fileURLWithPath: "/tmp/other/../notes/a.md"), trashed: folder))
        XCTAssertTrue(DocumentTrashResolution.affects(
            URL(fileURLWithPath: "/tmp/notes/a.md"), trashed: URL(fileURLWithPath: "/tmp/notes/./")))
    }

    func testTheVolumeRootAffectsEverythingUnderIt() {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        XCTAssertTrue(DocumentTrashResolution.affects(URL(fileURLWithPath: "/Users/me/a.md"), trashed: root))
    }

    // MARK: What the window does afterwards

    func testTheLastTabKeepsTheWindowOnItsFolder() {
        XCTAssertEqual(DocumentTrashResolution.disposition(isOnlyTab: true, hasFolder: true), .showEmptyState)
    }

    func testATabWithNeighborsCloses() {
        XCTAssertEqual(DocumentTrashResolution.disposition(isOnlyTab: false, hasFolder: true), .closeWindow)
        XCTAssertEqual(DocumentTrashResolution.disposition(isOnlyTab: false, hasFolder: false), .closeWindow)
    }

    func testTheLastTabClosesWhenThereIsNoFolderToShow() {
        XCTAssertEqual(DocumentTrashResolution.disposition(isOnlyTab: true, hasFolder: false), .closeWindow)
    }

    // MARK: Folder emptiness

    func testAFolderWithoutEntriesIsEmpty() throws {
        XCTAssertTrue(FolderEmptiness.isEmpty(try makeFolder()))
    }

    func testAFileHiddenOrNotMakesTheFolderNotEmpty() throws {
        let visible = try makeFolder()
        try Data("x".utf8).write(to: visible.appending(path: "a.md"))
        XCTAssertFalse(FolderEmptiness.isEmpty(visible))

        let hidden = try makeFolder()
        try Data("x".utf8).write(to: hidden.appending(path: ".DS_Store"))
        XCTAssertFalse(FolderEmptiness.isEmpty(hidden))

        let nested = try makeFolder()
        try FileManager.default.createDirectory(at: nested.appending(path: "empty"), withIntermediateDirectories: false)
        XCTAssertFalse(FolderEmptiness.isEmpty(nested))
    }

    func testAFolderThatCannotBeReadIsNotEmpty() {
        XCTAssertFalse(FolderEmptiness.isEmpty(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")))
    }

    func testSavedFilesMoveDirectlyAndDirtyFilesRequireConfirmation() throws {
        let file = try makeFolder().appendingPathComponent("note.md")
        try Data().write(to: file)
        XCTAssertTrue(DocumentTrashResolution.confirmation(for: file, hasUnsavedDocuments: false).isEmpty)
        XCTAssertEqual(DocumentTrashResolution.confirmation(for: file, hasUnsavedDocuments: true), .unsavedDocuments)
    }

    func testNonEmptyFolderCanAlsoRequireUnsavedChangesConfirmation() throws {
        let folder = try makeFolder()
        XCTAssertTrue(DocumentTrashResolution.confirmation(for: folder, hasUnsavedDocuments: false).isEmpty)
        try Data().write(to: folder.appendingPathComponent("note.md"))
        XCTAssertEqual(DocumentTrashResolution.confirmation(for: folder, hasUnsavedDocuments: false), .nonEmptyFolder)
        XCTAssertEqual(DocumentTrashResolution.confirmation(for: folder, hasUnsavedDocuments: true),
                       [.nonEmptyFolder, .unsavedDocuments])
    }

    // MARK: The empty page

    func testThePageStartsOnADocumentAndRecoversOnTheNextLoad() {
        var canvas = DocumentCanvasState()
        XCTAssertFalse(canvas.isEmpty)

        canvas.showEmptyPage()
        XCTAssertTrue(canvas.isEmpty)

        canvas.showDocument()
        XCTAssertFalse(canvas.isEmpty)
    }

    func testShowingTheEmptyPageTwiceStaysEmpty() {
        var canvas = DocumentCanvasState()
        canvas.showEmptyPage()
        canvas.showEmptyPage()
        XCTAssertTrue(canvas.isEmpty)
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.standardizedFileURL
    }
}
