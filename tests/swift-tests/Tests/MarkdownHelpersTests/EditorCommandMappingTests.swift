import XCTest
@testable import MarkdownHelpers

final class EditorCommandMappingTests: XCTestCase {
    func testMapsHeadingLevelsIncludingBody() {
        for level in 0...6 {
            let (command, payload) = EditorCommandMapping.translate("h\(level)")
            XCTAssertEqual(command, "heading")
            XCTAssertEqual(payload, ["level": level])
        }
    }

    func testMapsNativeFormattingAliases() {
        let aliases = ["strikethrough": "strike", "quote": "blockquote", "code": "inlineCode"]
        for (nativeCommand, expected) in aliases {
            let (command, payload) = EditorCommandMapping.translate(nativeCommand)
            XCTAssertEqual(command, expected)
            XCTAssertTrue(payload.isEmpty)
        }
    }

    func testPassesThroughOtherCommands() {
        for nativeCommand in ["bold", "bulletList", "undo", "heading", "h7", "unknown"] {
            let (command, payload) = EditorCommandMapping.translate(nativeCommand)
            XCTAssertEqual(command, nativeCommand)
            XCTAssertTrue(payload.isEmpty)
        }
    }
}
