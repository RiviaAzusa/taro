import XCTest
@testable import MarkdownHelpers

@MainActor
final class SidebarTrashHistoryTests: XCTestCase {
    func testMultipleUndoAndRedoOperationsUseTheLatestTrashLocation() throws {
        let folder = try makeFolder()
        let first = try writeFile("first", to: folder.appendingPathComponent("first.md"))
        let second = try writeFile("second", to: folder.appendingPathComponent("second.md"))
        let history = SidebarTrashHistory()

        for url in [first, second] {
            XCTAssertTrue(history.begin(.trash))
            history.didTrash(try trash(url, in: folder))
        }
        XCTAssertFalse(history.canPerform(.redo))

        for url in [second, first] {
            XCTAssertTrue(history.begin(.undo))
            let item = try XCTUnwrap(history.currentItem)
            XCTAssertEqual(item.originalURL, url)
            XCTAssertFalse(history.begin(.trash))
            try item.putBack()
            history.didRestore()
        }
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "first")
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "second")
        XCTAssertFalse(history.canPerform(.undo))

        for url in [first, second] {
            XCTAssertTrue(history.begin(.redo))
            let item = try XCTUnwrap(history.currentItem)
            XCTAssertEqual(item.originalURL, url)
            history.didTrash(try trash(url, in: folder, redoing: item))
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertFalse(history.canPerform(.redo))

        XCTAssertTrue(history.begin(.undo))
        try XCTUnwrap(history.currentItem).putBack()
        history.didRestore()
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "second")
    }

    func testNewTrashClearsRedoAndCancellingLeavesHistoryUnchanged() throws {
        let folder = try makeFolder()
        let first = try writeFile("first", to: folder.appendingPathComponent("same.md"))
        let history = SidebarTrashHistory()
        XCTAssertTrue(history.begin(.trash))
        history.didTrash(try trash(first, in: folder))
        XCTAssertTrue(history.begin(.undo))
        try XCTUnwrap(history.currentItem).putBack()
        history.didRestore()

        XCTAssertTrue(history.begin(.trash))
        history.cancel()
        XCTAssertTrue(history.canPerform(.redo))
        XCTAssertTrue(history.begin(.trash))
        history.didTrash(try trash(first, in: folder))
        XCTAssertFalse(history.canPerform(.redo))
    }

    func testRestoreRejectsFileAndDanglingSymlinkAtOriginalPath() throws {
        let folder = try makeFolder()
        let original = try writeFile("trashed", to: folder.appendingPathComponent("note.md"))
        let history = SidebarTrashHistory()
        XCTAssertTrue(history.begin(.trash))
        history.didTrash(try trash(original, in: folder))
        try writeFile("replacement", to: original)

        XCTAssertTrue(history.begin(.undo))
        let item = try XCTUnwrap(history.currentItem)
        XCTAssertThrowsError(try item.putBack()) { error in
            XCTAssertEqual(error as? SidebarTrashItem.Failure, .originalOccupied)
        }
        history.cancel()
        XCTAssertTrue(history.canPerform(.undo))
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "replacement")
        try FileManager.default.removeItem(at: original)

        let missingDestination = folder.appendingPathComponent("missing")
        try FileManager.default.createSymbolicLink(at: original, withDestinationURL: missingDestination)
        XCTAssertThrowsError(try item.putBack()) { error in
            XCTAssertEqual(error as? SidebarTrashItem.Failure, .originalOccupied)
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: original.path), missingDestination.path)

        try FileManager.default.removeItem(at: original)
        XCTAssertTrue(history.begin(.undo))
        try XCTUnwrap(history.currentItem).putBack()
        history.didRestore()
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "trashed")
    }

    func testMissingOrReplacedTrashItemDoesNotWriteToOriginalPath() throws {
        let folder = try makeFolder()
        let original = try writeFile("trashed", to: folder.appendingPathComponent("note.md"))
        let trashURL = folder.appendingPathComponent("renamed-in-trash.md")
        let item = try trash(original, in: folder, resultingURL: trashURL)
        let movedElsewhere = folder.appendingPathComponent("elsewhere.md")
        try FileManager.default.moveItem(at: trashURL, to: movedElsewhere)
        XCTAssertThrowsError(try item.putBack()) { error in
            XCTAssertEqual(error as? SidebarTrashItem.Failure, .missingFromTrash)
        }
        try writeFile("unrelated", to: trashURL)
        XCTAssertThrowsError(try item.putBack()) { error in
            XCTAssertEqual(error as? SidebarTrashItem.Failure, .missingFromTrash)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(try String(contentsOf: trashURL, encoding: .utf8), "unrelated")
    }

    func testPutBackRestoresFolderContentsAndRedoRefusesAReplacement() throws {
        let folder = try makeFolder()
        let original = folder.appending(path: "notes", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        try writeFile("notes", to: original.appendingPathComponent("note.md"))
        let item = try trash(original, in: folder)
        try item.putBack()
        XCTAssertEqual(try String(contentsOf: original.appendingPathComponent("note.md"), encoding: .utf8), "notes")

        try FileManager.default.moveItem(at: original, to: folder.appendingPathComponent("renamed"))
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        XCTAssertThrowsError(try trash(original, in: folder, redoing: item)) { error in
            XCTAssertEqual(error as? SidebarTrashItem.Failure, .originalChanged)
        }
        XCTAssertTrue(FolderEmptiness.isEmpty(original))
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    @discardableResult
    private func writeFile(_ contents: String, to url: URL) throws -> URL {
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func trash(_ url: URL, in folder: URL, resultingURL: URL? = nil,
                       redoing item: SidebarTrashItem? = nil) throws -> SidebarTrashItem {
        let trashed = resultingURL ?? folder.appendingPathComponent(UUID().uuidString)
        return try SidebarTrashItem.moveToTrash(url, projectRoot: folder, redoing: item) { original, result in
            try FileManager.default.moveItem(at: original, to: trashed)
            result.pointee = trashed as NSURL
        }
    }
}
