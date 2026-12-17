import Foundation
import XCTest
@testable import MarkdownHelpers

final class DocumentSaveFeedbackTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    func testExistingDocumentWithoutSessionSaveHasNoSubtitle() {
        let feedback = DocumentSaveFeedback()
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: false, isAutoSaveEnabled: true), "")
    }

    func testPendingDocumentTakesPrecedenceOverDirtyAndSavedStates() {
        var feedback = DocumentSaveFeedback()
        XCTAssertEqual(feedback.subtitle(isPending: true, isDirty: false, isAutoSaveEnabled: true), "Not saved yet")
        feedback.recordSave(at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(feedback.subtitle(isPending: true, isDirty: true, isAutoSaveEnabled: false), "Not saved yet")
    }

    func testFirstWriteAndSubsequentEditsAndSaves() {
        var feedback = DocumentSaveFeedback()
        XCTAssertEqual(feedback.subtitle(isPending: true, isDirty: true, isAutoSaveEnabled: true), "Not saved yet")

        feedback.recordSave(at: Date(timeIntervalSince1970: 52_500))
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: false, isAutoSaveEnabled: true, timeZone: utc),
                       "Last saved 14:35")
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: true, isAutoSaveEnabled: true), "Edited")
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: true, isAutoSaveEnabled: false),
                       "Edited · Auto-save off")

        feedback.recordSave(at: Date(timeIntervalSince1970: 52_560))
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: false, isAutoSaveEnabled: false, timeZone: utc),
                       "Last saved 14:36")
    }

    func testFailureTakesPrecedenceUntilADiskWriteSucceeds() {
        var feedback = DocumentSaveFeedback()
        feedback.recordSave(at: Date(timeIntervalSince1970: 0))
        feedback.autoSaveFeedback = .failed
        XCTAssertEqual(feedback.subtitle(isPending: true, isDirty: true, isAutoSaveEnabled: true), "Auto-save failed")
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: true, isAutoSaveEnabled: false), "Auto-save failed")
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: false, isAutoSaveEnabled: true), "Auto-save failed")

        feedback.recordSave(at: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: false, isAutoSaveEnabled: true, timeZone: utc),
                       "Last saved 00:05")
    }

    func testReloadDiscardAndDocumentSwitchClearFailureAndTimestamp() {
        var feedback = DocumentSaveFeedback()
        feedback.recordSave(at: Date(timeIntervalSince1970: 0))
        feedback.autoSaveFeedback = .failed
        feedback.reset()
        XCTAssertNil(feedback.lastSavedAt)
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: false, isAutoSaveEnabled: true), "")
        XCTAssertEqual(feedback.subtitle(isPending: true, isDirty: false, isAutoSaveEnabled: true), "Not saved yet")
    }

    func testSavedTimeUsesLocalTimeZoneWithZeroPadded24HourFormat() {
        var feedback = DocumentSaveFeedback()
        feedback.recordSave(at: Date(timeIntervalSince1970: 300))
        let timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!
        XCTAssertEqual(feedback.subtitle(isPending: false, isDirty: false, isAutoSaveEnabled: true, timeZone: timeZone),
                       "Last saved 08:05")
    }
}
