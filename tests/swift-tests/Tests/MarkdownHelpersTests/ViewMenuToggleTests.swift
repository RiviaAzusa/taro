import Foundation
import XCTest
@testable import MarkdownHelpers

final class ViewMenuToggleTests: XCTestCase {
    func testSidebarItemNamesTheStateTheClickReaches() {
        XCTAssertEqual(ViewMenuToggle.sidebar.titleKey(isVisible: true), "Hide Sidebar")
        XCTAssertEqual(ViewMenuToggle.sidebar.titleKey(isVisible: false), "Show Sidebar")
    }

    func testInspectorItemNamesTheStateTheClickReaches() {
        XCTAssertEqual(ViewMenuToggle.inspector.titleKey(isVisible: true), "Hide Inspector")
        XCTAssertEqual(ViewMenuToggle.inspector.titleKey(isVisible: false), "Show Inspector")
    }

    func testEveryTitleResolvesToAReadableWord() {
        for toggle in [ViewMenuToggle.sidebar, .inspector] {
            for isVisible in [true, false] {
                XCTAssertFalse(toggle.title(isVisible: isVisible).isEmpty)
            }
        }
    }

    func testEachPaneGetsTheSymbolForItsSideOfTheWindow() {
        XCTAssertEqual(ViewMenuToggle.sidebar.symbolName, "sidebar.leading")
        XCTAssertEqual(ViewMenuToggle.inspector.symbolName, "sidebar.trailing")
    }
}
