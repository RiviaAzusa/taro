import XCTest

@testable import MarkdownHelpers

final class DocumentReloadSessionTests: XCTestCase {
    private let file = URL(fileURLWithPath: "/project/note.md")

    func testSaveCoalescesWatcherEventsAndOwnBytesNeverReload() throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "original")
        // The commit holds the read pump until its disk baseline is published.
        session.requestRecheck()
        session.requestRecheck()
        session.diskMarkdown = "\u{feff}saved\r\n"

        let read = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertNil(session.receiveDiskMarkdown("\u{feff}saved\r\n", for: read, canApply: true))
        XCTAssertNil(session.beginRead(canApply: true))
    }

    func testImmediateExternalWriteAfterSaveIsComparedByteForByte() throws {
        let saved = "caf\u{e9}\r\n"
        let external = "cafe\u{301}\r\n"
        XCTAssertEqual(saved, external)
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: saved)
        session.requestRecheck()
        let read = try XCTUnwrap(session.beginRead(canApply: true))

        XCTAssertEqual(session.receiveDiskMarkdown(external, for: read, canApply: true)?.utf8.map { $0 },
                       Array(external.utf8))
        XCTAssertTrue(session.finishReload(read, result: .applied, markdown: external))
        XCTAssertEqual(session.diskMarkdown.map { Array($0.utf8) }, Array(external.utf8))
        let verification = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertNil(session.receiveDiskMarkdown(external, for: verification, canApply: true))
        XCTAssertNil(session.beginRead(canApply: true))
    }

    func testBurstInvalidatesReadingSnapshotAndChecksAfterInFlightReload() throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "one")
        session.requestRecheck()
        let stale = try XCTUnwrap(session.beginRead(canApply: true))
        session.requestRecheck()
        session.requestRecheck()
        XCTAssertNil(session.beginRead(canApply: true))
        XCTAssertNil(session.receiveDiskMarkdown("two", for: stale, canApply: true))
        let current = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("four", for: current, canApply: true), "four")

        session.requestRecheck()
        session.requestRecheck()
        XCTAssertNil(session.beginRead(canApply: true))
        XCTAssertTrue(session.finishReload(current, result: .applied, markdown: "four"))
        let latest = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("six", for: latest, canApply: true), "six")
        XCTAssertTrue(session.finishReload(latest, result: .applied, markdown: "six"))
        let settled = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertNil(session.receiveDiskMarkdown("six", for: settled, canApply: true))
        XCTAssertNil(session.beginRead(canApply: true))
    }

    func testAppliedReloadVerifiesLatestDiskEvenWithoutAnotherWatcherEvent() throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "original")
        session.requestRecheck()
        let first = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("external", for: first, canApply: true), "external")
        XCTAssertTrue(session.finishReload(first, result: .applied, markdown: "external"))

        let verification = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertGreaterThan(verification.sequence, first.sequence)
        XCTAssertNil(session.receiveDiskMarkdown("old result", for: first, canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("latest", for: verification, canApply: true), "latest")
    }

    func testCompositionRejectionWaitsForCompositionEndAndReadsLatestBytes() throws {
        try assertDeferredRecheck(after: .composing)
    }

    func testBridgeDirtyRejectionKeepsBaselineAndUndoRechecksDisk() throws {
        try assertDeferredRecheck(after: .dirty)
    }

    private func assertDeferredRecheck(after reason: EditorReloadResult) throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "original")
        session.requestRecheck()
        let read = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("external", for: read, canApply: true), "external")
        XCTAssertTrue(session.finishReload(read, result: reason, markdown: "external"))
        XCTAssertEqual(session.diskMarkdown, "original")
        XCTAssertNil(session.beginRead(canApply: false))

        let retry = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("newer external", for: retry, canApply: true), "newer external")
    }

    func testDeletionKeepsBaselineAndDirtyRecreationWaitsForUndo() throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "original")
        session.requestRecheck()
        let deleted = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertNil(session.receiveDiskMarkdown(nil, for: deleted, canApply: true))
        XCTAssertEqual(session.diskMarkdown, "original")

        session.requestRecheck()
        let recreated = try XCTUnwrap(session.beginRead(canApply: false))
        XCTAssertNil(session.receiveDiskMarkdown("recreated", for: recreated, canApply: false))
        XCTAssertNil(session.beginRead(canApply: false))
        let undo = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("recreated", for: undo, canApply: true), "recreated")
    }

    func testRenameInvalidatesOldReadAndUsesNewAssetBase() throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "![pic](local.png)")
        session.requestRecheck()
        let old = try XCTUnwrap(session.beginRead(canApply: true))
        session.move(to: URL(fileURLWithPath: "/project/first/../new folder/renamed.md"))
        XCTAssertEqual(session.generation, old.generation)
        XCTAssertNil(session.receiveDiskMarkdown("old path content", for: old, canApply: true))
        let moved = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(moved.fileURL.path, "/project/new folder/renamed.md")
        let recoveryRequest = EditorBridgeDocument(markdown: try XCTUnwrap(session.diskMarkdown),
                                                   fileURL: moved.fileURL, mode: .wysiwyg, docVersion: 10)
        XCTAssertEqual(recoveryRequest.baseUrl, "md-asset:///project/new%20folder/")
    }

    func testRenameDuringAppliedReloadRechecksEvenIfNewPathRevertsToOriginalBytes() throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "original")
        session.requestRecheck()
        let read = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("external", for: read, canApply: true), "external")
        session.move(to: URL(fileURLWithPath: "/project/moved.md"))
        XCTAssertTrue(session.finishReload(read, result: .applied, markdown: "external"))
        let moved = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("original", for: moved, canApply: true), "original")
    }

    @MainActor
    func testReplacingOrClosingSessionCancelsEveryPendingReloadCompletion() async throws {
        for replacement in [DocumentReloadSession(), DocumentReloadSession(fileURL: file)] {
            var session = DocumentReloadSession(fileURL: file, diskMarkdown: "original")
            session.requestRecheck()
            let read = try XCTUnwrap(session.beginRead(canApply: true))
            XCTAssertEqual(session.receiveDiskMarkdown("external", for: read, canApply: true), "external")
            var results: [Bool] = []
            session.deferUntilReloadFinishes { results.append($0) }
            session.deferUntilReloadFinishes { results.append($0) }

            let completions = session.replace(with: replacement)
            XCTAssertEqual(session.generation, replacement.generation)
            XCTAssertFalse(session.finishReload(read, result: .applied, markdown: "external"))
            XCTAssertTrue(session.takeReloadCompletions().isEmpty)
            completions.forEach { $0(false) }
            XCTAssertEqual(results, [false, false])
        }
    }

    @MainActor
    func testFinishingReloadDrainsCompletionsOnce() async throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "original")
        session.requestRecheck()
        let read = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("external", for: read, canApply: true), "external")
        var results: [Bool] = []
        session.deferUntilReloadFinishes { results.append($0) }

        XCTAssertTrue(session.finishReload(read, result: .applied, markdown: "external"))
        let completions = session.takeReloadCompletions()
        completions.forEach { $0(session.generation == read.generation) }
        XCTAssertEqual(results, [true])
        XCTAssertTrue(session.takeReloadCompletions().isEmpty)
    }

    func testRapidNavigationRejectsOldReadsAndRepliesEvenWhenReturningToSameURL() throws {
        var session = DocumentReloadSession(fileURL: file, diskMarkdown: "a")
        session.requestRecheck()
        let leaving = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(session.receiveDiskMarkdown("old a", for: leaving, canApply: true), "old a")
        session = DocumentReloadSession(fileURL: URL(fileURLWithPath: "/project/next.md"), diskMarkdown: "b")
        session.requestRecheck()
        let next = try XCTUnwrap(session.beginRead(canApply: true))

        session = DocumentReloadSession(fileURL: file, diskMarkdown: "fresh a")
        session.requestRecheck()
        let returned = try XCTUnwrap(session.beginRead(canApply: true))
        XCTAssertEqual(leaving.sequence, returned.sequence)
        XCTAssertFalse(session.finishReload(leaving, result: .applied, markdown: "old a"))
        XCTAssertNil(session.receiveDiskMarkdown("b", for: next, canApply: true))
        XCTAssertNil(session.receiveDiskMarkdown("fresh a", for: returned, canApply: true))
        XCTAssertEqual(session.diskMarkdown, "fresh a")
    }
}
