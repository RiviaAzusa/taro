import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class SidebarTrashHistoryTests: XCTestCase {
    func testMultipleUndoAndRedoOperationsUseTheLatestTrashLocation() throws {
        let folder = try makeFolder()
        let first = try writeFile("first", to: folder.appendingPathComponent("first.md"))
        let second = try writeFile("second", to: folder.appendingPathComponent("second.md"))
        let history = SidebarTrashHistory()
        let window = makeWindow()

        for url in [first, second] {
            let operation = try XCTUnwrap(history.begin(.trash, in: window))
            history.didTrash(try trash(url, in: folder), for: operation)
        }
        XCTAssertFalse(history.canPerform(.redo))

        for url in [second, first] {
            let operation = try XCTUnwrap(history.begin(.undo, in: window))
            let item = try XCTUnwrap(history.currentItem(for: operation))
            XCTAssertEqual(item.originalURL, url)
            XCTAssertNil(history.begin(.trash, in: window))
            try item.putBack()
            history.didRestore(operation)
        }
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "first")
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "second")
        XCTAssertFalse(history.canPerform(.undo))

        for url in [first, second] {
            let operation = try XCTUnwrap(history.begin(.redo, in: window))
            let item = try XCTUnwrap(history.currentItem(for: operation))
            XCTAssertEqual(item.originalURL, url)
            history.didTrash(try trash(url, in: folder, redoing: item), for: operation)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertFalse(history.canPerform(.redo))

        let operation = try XCTUnwrap(history.begin(.undo, in: window))
        try XCTUnwrap(history.currentItem(for: operation)).putBack()
        history.didRestore(operation)
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "second")
    }

    func testNewTrashClearsRedoAndCancellingLeavesHistoryUnchanged() throws {
        let folder = try makeFolder()
        let first = try writeFile("first", to: folder.appendingPathComponent("same.md"))
        let history = SidebarTrashHistory()
        let window = makeWindow()
        let removal = try XCTUnwrap(history.begin(.trash, in: window))
        history.didTrash(try trash(first, in: folder), for: removal)
        let undo = try XCTUnwrap(history.begin(.undo, in: window))
        try XCTUnwrap(history.currentItem(for: undo)).putBack()
        history.didRestore(undo)

        history.cancel(try XCTUnwrap(history.begin(.trash, in: window)))
        XCTAssertTrue(history.canPerform(.redo))
        let newRemoval = try XCTUnwrap(history.begin(.trash, in: window))
        history.didTrash(try trash(first, in: folder), for: newRemoval)
        XCTAssertFalse(history.canPerform(.redo))
    }

    func testRestoreRejectsFileAndDanglingSymlinkAtOriginalPath() throws {
        let folder = try makeFolder()
        let original = try writeFile("trashed", to: folder.appendingPathComponent("note.md"))
        let item = try trash(original, in: folder)
        try writeFile("replacement", to: original)

        XCTAssertThrowsError(try item.putBack()) { error in
            XCTAssertEqual(error as? SidebarTrashItem.Failure, .originalOccupied)
        }
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "replacement")
        try FileManager.default.removeItem(at: original)

        let missingDestination = folder.appendingPathComponent("missing")
        try FileManager.default.createSymbolicLink(at: original, withDestinationURL: missingDestination)
        XCTAssertThrowsError(try item.putBack()) { error in
            XCTAssertEqual(error as? SidebarTrashItem.Failure, .originalOccupied)
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: original.path), missingDestination.path)

        try FileManager.default.removeItem(at: original)
        try item.putBack()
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

    func testMissingAndOccupiedItemsAreSkippedSoEarlierItemsCanBeRestored() throws {
        let folder = try makeFolder()
        let oldest = try writeFile("oldest", to: folder.appendingPathComponent("oldest.md"))
        let occupied = try writeFile("trashed", to: folder.appendingPathComponent("occupied.md"))
        let missing = try writeFile("missing", to: folder.appendingPathComponent("missing.md"))
        let missingTrashURL = folder.appendingPathComponent("discarded.md")
        let history = SidebarTrashHistory()
        let window = makeWindow()

        for url in [oldest, occupied, missing] {
            let operation = try XCTUnwrap(history.begin(.trash, in: window))
            history.didTrash(try trash(url, in: folder, resultingURL: url == missing ? missingTrashURL : nil),
                             for: operation)
        }
        try FileManager.default.removeItem(at: missingTrashURL)
        try writeFile("replacement", to: occupied)

        let retry = try XCTUnwrap(history.begin(.undo, in: window))
        history.discardFailedItem(retry, error: CocoaError(.fileWriteNoPermission))
        XCTAssertEqual(history.currentItem(for: retry)?.originalURL, missing)
        history.cancel(retry)

        let failures: [(URL, SidebarTrashItem.Failure)] = [(missing, .missingFromTrash), (occupied, .originalOccupied)]
        for (url, failure) in failures {
            let operation = try XCTUnwrap(history.begin(.undo, in: window))
            let item = try XCTUnwrap(history.currentItem(for: operation))
            XCTAssertEqual(item.originalURL, url)
            XCTAssertThrowsError(try item.putBack()) { error in
                XCTAssertEqual(error as? SidebarTrashItem.Failure, failure)
                history.discardFailedItem(operation, error: error)
            }
        }
        let operation = try XCTUnwrap(history.begin(.undo, in: window))
        let item = try XCTUnwrap(history.currentItem(for: operation))
        XCTAssertEqual(item.originalURL, oldest)
        try item.putBack()
        history.didRestore(operation)
        XCTAssertEqual(try String(contentsOf: occupied, encoding: .utf8), "replacement")
        XCTAssertFalse(history.canPerform(.undo))
    }

    func testItemsWithoutATrashURLAreNotRecordedAndHistoryIsBounded() throws {
        let folder = try makeFolder()
        let window = makeWindow()
        let history = SidebarTrashHistory()
        let file = try writeFile("x", to: folder.appendingPathComponent("file.md"))
        let untracked = try SidebarTrashItem.moveToTrash(file) { url, _ in
            try FileManager.default.removeItem(at: url)
        }
        history.didTrash(untracked, for: try XCTUnwrap(history.begin(.trash, in: window)))
        XCTAssertFalse(history.canPerform(.undo))

        for index in 0...50 {
            let url = try writeFile("x", to: folder.appendingPathComponent("\(index).md"))
            let operation = try XCTUnwrap(history.begin(.trash, in: window))
            history.didTrash(try trash(url, in: folder), for: operation)
        }
        for index in (1...50).reversed() {
            let operation = try XCTUnwrap(history.begin(.undo, in: window))
            let item = try XCTUnwrap(history.currentItem(for: operation))
            XCTAssertEqual(item.originalURL.lastPathComponent, "\(index).md")
            try item.putBack()
            history.didRestore(operation)
        }
        XCTAssertFalse(history.canPerform(.undo))
    }

    func testOnlyTheMatchingProjectSharesHistoryAcrossWindows() throws {
        let root = try makeFolder()
        let unrelated = try makeFolder()
        let firstWindow = makeWindow()
        let secondWindow = makeWindow()
        let histories = SidebarTrashHistories()
        let original = try writeFile("note", to: root.appendingPathComponent("note.md"))
        let first = histories.history(for: root)
        let operation = try XCTUnwrap(first.begin(.trash, in: firstWindow))
        let unrelatedHistory = histories.history(for: unrelated)
        let unrelatedOperation = try XCTUnwrap(unrelatedHistory.begin(.trash, in: secondWindow))
        unrelatedHistory.cancel(unrelatedOperation)
        first.didTrash(try trash(original, in: root), for: operation)
        firstWindow.close()

        XCTAssertNil(unrelatedHistory.begin(.undo, in: secondWindow))
        let sameProject = histories.history(for: root.appendingPathComponent("."))
        let undo = try XCTUnwrap(sameProject.begin(.undo, in: secondWindow))
        try XCTUnwrap(sameProject.currentItem(for: undo)).putBack()
        sameProject.didRestore(undo)
        XCTAssertTrue(sameProject.canPerform(.redo))
        XCTAssertFalse(unrelatedHistory.canPerform(.redo))
    }

    func testClosingSheetParentReleasesHistoryAndIgnoresLateCallbacks() throws {
        let folder = try makeFolder()
        let original = try writeFile("note", to: folder.appendingPathComponent("note.md"))
        let owner = makeWindow()
        let otherWindow = makeWindow()
        let history = SidebarTrashHistory()
        let removal = try XCTUnwrap(history.begin(.trash, in: owner))
        history.didTrash(try trash(original, in: folder), for: removal)

        let abandoned = try XCTUnwrap(history.begin(.undo, in: owner))
        let sheet = makeWindow()
        owner.beginSheet(sheet)
        XCTAssertTrue(owner.attachedSheet === sheet)
        XCTAssertNil(SidebarTrashHistory().begin(.trash, in: owner))
        otherWindow.close()
        XCTAssertTrue(history.isCurrent(abandoned))

        owner.close()
        XCTAssertFalse(history.isCurrent(abandoned))
        XCTAssertNil(owner.attachedSheet)
        let nextWindow = makeWindow()
        let next = try XCTUnwrap(history.begin(.undo, in: nextWindow))
        history.didRestore(abandoned)
        history.cancel(abandoned)
        XCTAssertTrue(history.isCurrent(next))
        try XCTUnwrap(history.currentItem(for: next)).putBack()
        history.didRestore(next)
        XCTAssertTrue(history.canPerform(.redo))
    }

    func testReadOnlyQueriesLeaveNoHistoryBehind() throws {
        let root = try makeFolder()
        let histories = SidebarTrashHistories()

        // Menu validation and keyboard routing can still trash a project
        // that never recorded an operation, without making one.
        XCTAssertTrue(histories.canPerform(.trash, for: root))
        XCTAssertFalse(histories.canPerform(.undo, for: root))
        XCTAssertFalse(histories.canPerform(.redo, for: root))
        XCTAssertNil(histories.existingHistory(for: root))
    }

    func testRecordedOperationsAreAnsweredByProjectsSharingOneHistory() throws {
        let root = try makeFolder()
        let histories = SidebarTrashHistories()
        let history = histories.history(for: root)
        let original = try writeFile("note", to: root.appendingPathComponent("note.md"))
        let operation = try XCTUnwrap(history.begin(.trash, in: makeWindow()))
        history.didTrash(try trash(original, in: root), for: operation)

        let otherTab = histories.history(for: root.appendingPathComponent("."))
        XCTAssertTrue(otherTab === history)
        XCTAssertTrue(histories.canPerform(.undo, for: root))
    }

    func testWorkspaceHistoriesAreCappedAndEvictTheLeastRecentlyUsed() throws {
        let histories = SidebarTrashHistories(limit: 2)
        let folders = try (0..<3).map { _ in try makeFolder() }

        let first = histories.history(for: folders[0])
        let second = histories.history(for: folders[1])
        // Asking for the first again makes the second the least recent.
        XCTAssertTrue(histories.history(for: folders[0]) === first)
        _ = histories.history(for: folders[2])

        XCTAssertNil(histories.existingHistory(for: folders[1]))
        XCTAssertTrue(histories.existingHistory(for: folders[0]) === first)
        XCTAssertTrue(histories.existingHistory(for: folders[2]) !== second)
    }

    func testAHistoryWithAnOpenSheetIsNotEvicted() throws {
        let histories = SidebarTrashHistories(limit: 1)
        let busy = try makeFolder()
        let next = try makeFolder()
        let window = makeWindow()

        let history = histories.history(for: busy)
        let operation = try XCTUnwrap(history.begin(.trash, in: window))
        _ = histories.history(for: next)

        XCTAssertTrue(histories.existingHistory(for: busy) === history)
        history.cancel(operation)
        _ = histories.history(for: next)
        XCTAssertNil(histories.existingHistory(for: busy))
    }

    func testAFreshHistoryIsNotEvictedByItsOwnInsertion() throws {
        let histories = SidebarTrashHistories(limit: 1)
        let window = makeWindow()
        let busy = try makeFolder()
        let fresh = try makeFolder()
        let busyHistory = histories.history(for: busy)
        let operation = try XCTUnwrap(busyHistory.begin(.trash, in: window))

        // The open sheet keeps the other workspace, so getting back under the
        // limit must not drop the history that was just asked for.
        let history = histories.history(for: fresh)
        XCTAssertTrue(histories.existingHistory(for: fresh) === history)
        busyHistory.cancel(operation)
    }

    func testResumingAWorkspaceHistoryMakesItRecent() throws {
        let histories = SidebarTrashHistories(limit: 2)
        let window = makeWindow()
        let folders = try (0..<3).map { _ in try makeFolder() }
        let first = histories.history(for: folders[0])
        let removed = try writeFile("note", to: folders[0].appendingPathComponent("note.md"))
        let trashing = try XCTUnwrap(first.begin(.trash, in: window))
        first.didTrash(try trash(removed, in: folders[0]), for: trashing)
        _ = histories.history(for: folders[1])

        let undo = try XCTUnwrap(histories.begin(.undo, for: folders[0], in: window))
        XCTAssertTrue(undo.history === first)
        _ = histories.history(for: folders[2])

        // Undo made the first project recent, so the second is the one gone.
        XCTAssertTrue(histories.existingHistory(for: folders[0]) === first)
        XCTAssertNil(histories.existingHistory(for: folders[1]))
        try XCTUnwrap(first.currentItem(for: undo.id)).putBack()
        first.didRestore(undo.id)
    }

    func testReadOnlyQueriesDoNotRefreshRecency() throws {
        let histories = SidebarTrashHistories(limit: 2)
        let window = makeWindow()
        let folders = try (0..<3).map { _ in try makeFolder() }
        let first = histories.history(for: folders[0])
        let removed = try writeFile("note", to: folders[0].appendingPathComponent("note.md"))
        let trashing = try XCTUnwrap(first.begin(.trash, in: window))
        first.didTrash(try trash(removed, in: folders[0]), for: trashing)
        _ = histories.history(for: folders[1])

        // The menu asking about Undo is not the reader using it.
        XCTAssertTrue(histories.canPerform(.undo, for: folders[0]))
        XCTAssertFalse(histories.canPerform(.redo, for: folders[0]))
        _ = histories.history(for: folders[2])

        XCTAssertNil(histories.existingHistory(for: folders[0]))
        XCTAssertNotNil(histories.existingHistory(for: folders[1]))
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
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
        return try SidebarTrashItem.moveToTrash(url, redoing: item) { original, result in
            try FileManager.default.moveItem(at: original, to: trashed)
            result.pointee = trashed as NSURL
        }
    }
}
