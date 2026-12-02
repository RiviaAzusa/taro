import XCTest
@testable import MarkdownHelpers

final class AutoSaveSessionTests: XCTestCase {
    func testTimerDefersDuringCompositionAndResumesOnce() {
        var session = AutoSaveSession()

        XCTAssertFalse(session.deferIfComposing(false))
        XCTAssertTrue(session.deferIfComposing(true))
        XCTAssertTrue(session.deferIfComposing(true))
        XCTAssertTrue(session.compositionDidEnd())
        XCTAssertFalse(session.compositionDidEnd())
        XCTAssertFalse(session.deferIfComposing(false))
    }

    func testSnapshotBlockedByCompositionSchedulesRetryWithoutReportingFailure() {
        var session = AutoSaveSession()

        XCTAssertFalse(EditorCommitOutcome.deferredForComposition.reportsAutoSaveFailure)
        XCTAssertTrue(session.deferIfComposing(true))
        XCTAssertTrue(session.compositionDidEnd())
    }

    func testLateCompositionSnapshotDoesNotWaitForAnotherCompositionEnd() {
        var session = AutoSaveSession()

        XCTAssertFalse(session.deferIfComposing(false))
        XCTAssertFalse(session.compositionDidEnd())
    }

    func testRealFailureIsReported() {
        XCTAssertTrue(EditorCommitOutcome.failed.reportsAutoSaveFailure)
        XCTAssertFalse(EditorCommitOutcome.saved.reportsAutoSaveFailure)
    }
}
