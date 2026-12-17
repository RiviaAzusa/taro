import AppKit
import XCTest
@testable import MarkdownHelpers

final class MermaidEditorSheetTests: XCTestCase {
    @MainActor
    func testPlainTextConfigurationAndInitialFocus() {
        _ = NSApplication.shared
        let source = "graph LR\nA[\"Draft\"] --> B"
        let sheet = MermaidEditorSheetController(source: source)
        let text = sheet.textView
        XCTAssertEqual(text.string, source)
        XCTAssertFalse(text.isRichText)
        XCTAssertFalse(text.isAutomaticQuoteSubstitutionEnabled)
        XCTAssertFalse(text.isAutomaticDashSubstitutionEnabled)
        XCTAssertFalse(text.isAutomaticTextReplacementEnabled)
        XCTAssertFalse(text.isAutomaticSpellingCorrectionEnabled)
        XCTAssertEqual(text.font, .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular))
        XCTAssertTrue(sheet.window.initialFirstResponder === text)
        XCTAssertTrue(sheet.window.styleMask.contains(.resizable))
        XCTAssertEqual(sheet.window.contentMinSize, NSSize(width: 340, height: 220))
    }

    @MainActor
    func testCancelAndUnchangedApplyReturnNoSource() {
        _ = NSApplication.shared
        let source = "graph LR"
        let cancelled = MermaidEditorSheetController(source: source)
        let unchanged = MermaidEditorSheetController(source: source)
        var results: [String?] = []
        cancelled.onClose = { results.append($0) }
        unchanged.onClose = { results.append($0) }
        cancelled.textView.string = "graph TD"
        cancelled.cancelButton.performClick(nil)
        unchanged.applyButton.performClick(nil)
        XCTAssertEqual(results, [nil, nil])
    }

    @MainActor
    func testReturnInsertsNewlineAndCommandReturnApplies() throws {
        _ = NSApplication.shared
        let source = "graph LR"
        let sheet = MermaidEditorSheetController(source: source)
        var results: [String?] = []
        sheet.onClose = { results.append($0) }
        XCTAssertEqual(sheet.cancelButton.keyEquivalent, "\u{1b}")
        XCTAssertEqual(sheet.cancelButton.keyEquivalentModifierMask, [])
        XCTAssertEqual(sheet.applyButton.keyEquivalent, "\r")
        XCTAssertEqual(sheet.applyButton.keyEquivalentModifierMask, .command)
        XCTAssertTrue(sheet.window.makeFirstResponder(sheet.textView))
        sheet.textView.setSelectedRange(NSRange(location: source.utf16.count, length: 0))

        let enter = try keyEvent("\r", code: 36, in: sheet.window)
        XCTAssertFalse(sheet.window.performKeyEquivalent(with: enter))
        sheet.textView.keyDown(with: enter)
        XCTAssertEqual(sheet.textView.string, source + "\n")
        XCTAssertTrue(results.isEmpty)

        let apply = try keyEvent("\r", code: 36, flags: .command, in: sheet.window)
        XCTAssertTrue(sheet.window.performKeyEquivalent(with: apply))
        XCTAssertEqual(results, [source + "\n"])

        let cancelled = MermaidEditorSheetController(source: source)
        cancelled.textView.string = "graph TD"
        cancelled.onClose = { results.append($0) }
        let escape = try keyEvent("\u{1b}", code: 53, in: cancelled.window)
        XCTAssertTrue(cancelled.window.performKeyEquivalent(with: escape))
        XCTAssertEqual(results, [source + "\n", nil])
    }

    @MainActor
    private func keyEvent(
        _ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = [], in window: NSWindow
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
    }
}
