import AppKit
import XCTest
@testable import MarkdownHelpers

final class SlashMenuTests: XCTestCase {
    private func item(_ id: String, _ section: SlashMenuItem.Section) -> SlashMenuItem {
        SlashMenuItem(id: id, section: section, command: id, snippetName: nil,
                      preview: "/\(id)", format: nil)
    }

    func testItemNavigationWrapsAndSelectionSurvivesUpdates() {
        var model = SlashMenuModel()
        model.apply([
            item("date", .datetime), item("time", .datetime),
            item("table", .blocks), item("code", .blocks),
            item("h1", .headings), item("h2", .headings),
        ])
        XCTAssertEqual(model.rows.count, 9)
        XCTAssertEqual(model.selectedItem?.id, "date")
        model.move(.down)
        XCTAssertEqual(model.selectedItem?.id, "time")
        model.move(.down)
        XCTAssertEqual(model.selectedItem?.id, "table")
        model.move(.up)
        XCTAssertEqual(model.selectedItem?.id, "time")
        model.move(.up)
        model.move(.up)
        XCTAssertEqual(model.selectedItem?.id, "h2")

        model.apply([item("date", .datetime), item("h2", .headings)])
        XCTAssertEqual(model.selectedItem?.id, "h2")
        model.apply([item("date", .datetime), item("time", .datetime)])
        XCTAssertEqual(model.selectedItem?.id, "date")
        model.apply([])
        XCTAssertNil(model.selectedItem)
        XCTAssertNil(model.selectedRow)
    }

    func testHorizontalNavigationSwitchesGroupsAndFallsBackWithinOneGroup() {
        var model = SlashMenuModel()
        model.apply([
            item("date", .datetime), item("time", .datetime),
            item("table", .blocks), item("code", .blocks),
            item("h1", .headings), item("h2", .headings),
        ])
        model.move(.left)
        XCTAssertEqual(model.selectedItem?.id, "h1")
        model.move(.right)
        XCTAssertEqual(model.selectedItem?.id, "date")
        model.move(.right)
        XCTAssertEqual(model.selectedItem?.id, "table")
        model.move(.right)
        XCTAssertEqual(model.selectedItem?.id, "h1")

        model.apply([item("date", .datetime), item("time", .datetime)])
        model.move(.left)
        XCTAssertEqual(model.selectedItem?.id, "time")
        model.move(.right)
        XCTAssertEqual(model.selectedItem?.id, "date")
    }

    func testPlacementPrefersBelowFlipsAboveAndClampsToVisibleScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let size = NSSize(width: 320, height: 200)
        XCTAssertEqual(
            SlashMenuPlacement.frame(anchor: NSRect(x: 100, y: 300, width: 0, height: 20),
                                     size: size, visibleFrame: screen),
            NSRect(x: 100, y: 94, width: 320, height: 200)
        )
        XCTAssertEqual(
            SlashMenuPlacement.frame(anchor: NSRect(x: 100, y: 150, width: 0, height: 20),
                                     size: size, visibleFrame: screen),
            NSRect(x: 100, y: 176, width: 320, height: 200)
        )
        XCTAssertEqual(
            SlashMenuPlacement.frame(anchor: NSRect(x: 980, y: 300, width: 0, height: 20),
                                     size: size, visibleFrame: screen),
            NSRect(x: 672, y: 94, width: 320, height: 200)
        )
    }

    func testSlashEventDecodesItemsAndCaretRect() throws {
        let event = try XCTUnwrap(EditorBridgeEvent.decode([
            "type": "slashMenuUpdated",
            "payload": [
                "docVersion": 7,
                "contentRevision": 3,
                "active": true,
                "from": 4,
                "to": 9,
                "query": "/date",
                "rect": ["x": 20.0, "y": 30.0, "width": 0.0, "height": 18.0],
                "items": [[
                    "id": "date", "section": "datetime", "command": "date",
                    "preview": "2026-12-21", "format": "yyyy-MM-dd",
                ]],
            ],
        ], as: SlashMenuUpdateEvent.self))
        XCTAssertEqual(event.payload.docVersion, 7)
        XCTAssertEqual(event.payload.items?.first?.id, "date")
        XCTAssertEqual(event.payload.items?.first?.section, .datetime)
        XCTAssertEqual(event.payload.rect?.appKitRect(viewHeight: 500), NSRect(x: 20, y: 452, width: 0, height: 18))
    }

    @MainActor
    func testRealPanelDoesNotActivateAndControllerBuildsNativeList() {
        let panel = SlashMenuPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        let controller = SlashMenuPanelController()
        controller.loadViewIfNeeded()
        XCTAssertNotNil(controller.view)
        panel.close()
    }
}
