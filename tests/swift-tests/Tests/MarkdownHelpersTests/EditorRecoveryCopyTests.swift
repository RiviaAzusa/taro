import Foundation
import XCTest
@testable import MarkdownHelpers

final class EditorRecoveryCopyTests: XCTestCase {
    func testCopyIsAvailableOnlyForAnUnloadedEditorAfterRecoveryFails() {
        var budget = EditorProcessRestartBudget()
        let now = ContinuousClock.now
        for _ in 0..<3 { XCTAssertTrue(budget.allowRestart(at: now)) }
        XCTAssertNil(EditorRecoveryCopy(lastReceivedDraft: "draft", isEditorLoaded: false,
                                        recoveryFailed: budget.isExhausted))

        XCTAssertFalse(budget.allowRestart(at: now))
        XCTAssertEqual(EditorRecoveryCopy(lastReceivedDraft: "draft", isEditorLoaded: false,
                                          recoveryFailed: budget.isExhausted)?.markdown, "draft")
        XCTAssertNil(EditorRecoveryCopy(lastReceivedDraft: "draft", isEditorLoaded: true, recoveryFailed: true))
        XCTAssertNil(EditorRecoveryCopy(lastReceivedDraft: nil, isEditorLoaded: false, recoveryFailed: true))
        XCTAssertEqual(EditorRecoveryCopy(lastReceivedDraft: "", isEditorLoaded: false, recoveryFailed: true)?.markdown, "")
    }

    func testRecoveryExportLeavesOriginalAndDraftIntact() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("original.md")
        let alias = directory.appendingPathComponent("alias.md")
        let hardLink = directory.appendingPathComponent("hard-link.md")
        let destination = directory.appendingPathComponent("recovered.md")
        let diskBytes = Data("original\n".utf8)
        let draft = "\u{FEFF}草稿\r\n"
        let recovery = try XCTUnwrap(EditorRecoveryCopy(lastReceivedDraft: draft, isEditorLoaded: false,
                                                        recoveryFailed: true))
        try diskBytes.write(to: original)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: original)
        try FileManager.default.linkItem(at: original, to: hardLink)

        guard case .failed = recovery.export(to: original, originalURL: original),
              case .failed = recovery.export(to: alias, originalURL: original),
              case .failed = recovery.export(to: hardLink, originalURL: original) else {
            return XCTFail("A recovery copy must have its own destination")
        }
        guard case .saved = recovery.export(to: destination, originalURL: original) else {
            return XCTFail("Expected an exported recovery copy")
        }
        XCTAssertEqual(try Data(contentsOf: original), diskBytes)
        XCTAssertEqual(try Data(contentsOf: destination), Data(draft.utf8))
        XCTAssertEqual(recovery.markdown, draft)
        XCTAssertNotEqual(EditorCommitOutcome.recoveryCopyExported, .saved)
    }
}
