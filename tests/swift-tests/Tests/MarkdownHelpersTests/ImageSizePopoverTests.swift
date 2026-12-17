import AppKit
import XCTest
@testable import MarkdownHelpers

final class ImageSizePopoverTests: XCTestCase {
    @MainActor
    func testAuthoredWidthTakesPriorityAndResetClearsIt() {
        let picker = ImageSizePopoverController(width: 221, naturalWidth: 1600)
        var applied: [Int?] = []
        picker.onApply = { applied.append($0) }
        XCTAssertEqual(picker.widthField.stringValue, "221")
        XCTAssertEqual(picker.applyButton.keyEquivalent, "\r")
        XCTAssertTrue(picker.applyButton.isEnabled)
        NSApp.sendAction(picker.resetButton.action!, to: picker.resetButton.target, from: picker.resetButton)
        XCTAssertEqual(applied, [nil])
    }

    @MainActor
    func testReturnAppliesOnlyValidWholePixelWidths() {
        let picker = ImageSizePopoverController(width: nil, naturalWidth: 500)
        var applied: [Int?] = []
        picker.onApply = { applied.append($0) }
        XCTAssertEqual(picker.widthField.stringValue, "500")
        let field = picker.widthField
        let editor = NSTextView()
        for value in ["", "0", "10001", "1.5", "+1", "-1"] {
            field.stringValue = value
            picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            XCTAssertFalse(picker.applyButton.isEnabled, value)
            XCTAssertTrue(picker.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        }
        XCTAssertTrue(applied.isEmpty)
        field.stringValue = "10000"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertTrue(picker.applyButton.isEnabled)
        XCTAssertTrue(picker.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(applied, [10000])
        XCTAssertTrue(picker.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(applied, [10000])
    }

    @MainActor
    func testUnknownOriginalWidthAllowsResetAndStartsWithEmptyInput() {
        let picker = ImageSizePopoverController(width: nil, naturalWidth: 0)
        XCTAssertEqual(picker.widthField.stringValue, "")
        XCTAssertFalse(picker.applyButton.isEnabled)
        XCTAssertTrue(picker.resetButton.isEnabled)
    }
}
