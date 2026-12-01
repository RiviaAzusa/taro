import XCTest
@testable import MarkdownHelpers

final class TextAlignmentTests: XCTestCase {
    func testPersistenceAndInvalidValueFallback() throws {
        let suite = "TextAlignmentTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TextAlignmentSetting.read(from: nil), .automatic)
        XCTAssertEqual(TextAlignmentSetting.read(from: defaults), .automatic)
        for setting in TextAlignmentSetting.allCases {
            TextAlignmentSetting.write(setting, to: defaults)
            XCTAssertEqual(TextAlignmentSetting.read(from: UserDefaults(suiteName: suite)), setting)
        }
        defaults.set("invalid", forKey: TextAlignmentSetting.defaultsKey)
        XCTAssertEqual(TextAlignmentSetting.read(from: defaults), .automatic)
        TextAlignmentSetting.write(.automatic, to: defaults)
        XCTAssertNil(defaults.object(forKey: TextAlignmentSetting.defaultsKey))
    }

    func testEditorAlignmentTargetsProseAndLeavesTableAndCodeContentsAlone() {
        XCTAssertEqual(TextAlignmentSetting.automatic.editorCSS, "")
        XCTAssertTrue(TextAlignmentSetting.justified.editorCSS.contains("text-align: justify;"))
        XCTAssertTrue(TextAlignmentSetting.center.editorCSS.contains("table *, pre *"))
        XCTAssertTrue(TextAlignmentSetting.center.editorCSS.contains(".tiptap pre"))
    }
}
