import XCTest
@testable import MarkdownHelpers

final class ClosedTabHistoryTests: XCTestCase {
    private typealias History = ClosedTabHistory<Int>
    private var history = History()

    private func close(_ number: Int, redo: UUID? = nil) {
        history.closed(.init(url: URL(fileURLWithPath: "/\(number).md"), index: number,
                             pinned: number == 0, state: number), redoing: redo)
    }

    func testConsecutiveUndoAndRedoConsumeTheSameRecords() {
        let a = UUID(), b = UUID()
        close(0)
        close(1)
        XCTAssertEqual(history.latest?.index, 1)
        history.reopened(session: b, undo: true)
        XCTAssertTrue(history.canUndo)
        XCTAssertEqual(history.latest?.pinned, true)
        history.reopened(session: a, undo: true)
        XCTAssertNil(history.latest)
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.redoSession, a)
        close(0, redo: a)
        XCTAssertEqual(history.redoSession, b)
        close(1, redo: b)
        XCTAssertNil(history.redoSession)
        XCTAssertEqual(history.latest?.state, 1)
    }

    func testEditEndsBothDirectionsButKeepsIndependentReopen() {
        close(0)
        close(1)
        history.reopened(session: UUID(), undo: true)
        let revision = history.revision
        history.interrupt()
        XCTAssertNotEqual(history.revision, revision)
        XCTAssertFalse(history.canUndo)
        XCTAssertNil(history.redoSession)
        XCTAssertEqual(history.latest?.state, 0)
        close(2)
        history.reopened(session: UUID(), undo: true)
        XCTAssertFalse(history.canUndo)
        history.reopened(session: UUID(), undo: false)
        XCTAssertNil(history.latest)
        XCTAssertNil(history.redoSession)
    }

    func testManualNavigationRemovesDuplicateAndEndsUndo() {
        close(0)
        close(1)
        history.navigated(to: URL(fileURLWithPath: "/1.md"))
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.latest?.state, 0)
    }

    func testMissingFileDoesNotCrossEditBoundary() {
        close(0)
        history.interrupt()
        close(1)
        history.discardLatest()
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.latest?.state, 0)
    }

    func testLimitAndIndependentReopen() {
        for index in 0...30 { close(index) }
        for index in (1...30).reversed() {
            XCTAssertEqual(history.latest?.state, index)
            history.reopened(session: UUID(), undo: false)
            XCTAssertFalse(history.canUndo)
        }
        XCTAssertNil(history.latest)
    }
}
