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

        XCTAssertFalse(session.shouldReportFailure(.deferredForComposition, isComposing: true))
        XCTAssertTrue(session.compositionDidEnd())
    }

    func testLateCompositionSnapshotDoesNotWaitForAnotherCompositionEnd() {
        var session = AutoSaveSession()

        XCTAssertFalse(session.shouldReportFailure(.deferredForComposition, isComposing: false))
        XCTAssertFalse(session.compositionDidEnd())
        XCTAssertFalse(session.deferIfComposing(false))
    }

    func testRealFailureIsReportedEvenIfCompositionHasStartedDuringSave() {
        var session = AutoSaveSession()

        XCTAssertTrue(session.shouldReportFailure(.failed, isComposing: true))
        XCTAssertFalse(session.compositionDidEnd())
        XCTAssertFalse(session.shouldReportFailure(.saved, isComposing: false))
    }
}
