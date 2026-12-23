import AppKit
import XCTest
@testable import MarkdownHelpers

/// The mode control cycles on a click and opens the three-mode menu on a right
/// click, which is only sound if the toolbar never turns it into a menu item.
@MainActor
final class EditorModeSwitcherTests: XCTestCase {
    private final class ActionRecorder: NSObject {
        var selected: [String] = []

        @objc func selectEditorMode(_ sender: NSMenuItem) {
            selected.append(sender.representedObject as? String ?? "")
        }

        @objc func restoreDefaultMode(_ sender: NSMenuItem) {
            selected.append("restore")
        }

        @objc func cycleEditorMode(_ sender: Any?) {
            selected.append("cycle")
        }
    }

    private func makeButton(target: AnyObject?, action: Selector?) -> EditorModeButton {
        let button = EditorModeButton(image: NSImage(), target: target, action: action)
        button.setButtonType(.momentaryPushIn)
        button.isBordered = true
        return button
    }

    func testClickWalksRichTextThenReadThenSourceAndBack() {
        XCTAssertEqual(EditorModeCycle.next(after: .wysiwyg), .readonly)
        XCTAssertEqual(EditorModeCycle.next(after: .readonly), .source)
        XCTAssertEqual(EditorModeCycle.next(after: .source), .wysiwyg)
    }

    func testSourceToggleReturnsToEntryMode() {
        for mode in [EditorMode.readonly, .wysiwyg] {
            XCTAssertEqual(EditorModeCycle.togglingSource(from: mode, returningTo: mode), .source)
            XCTAssertEqual(EditorModeCycle.togglingSource(from: .source, returningTo: mode), mode)
        }
    }

    func testCycleVisitsEveryModeExactlyOnce() {
        XCTAssertEqual(EditorModeCycle.order, [.wysiwyg, .readonly, .source])
    }

    func testToolbarItemHostsTheButtonInsteadOfAMenu() throws {
        let button = makeButton(target: nil, action: nil)
        let item = EditorModeToolbarItem.make(identifier: .init("EditDocument"),
                                              label: "Editing Mode",
                                              button: button)
        XCTAssertFalse(item is NSMenuToolbarItem)
        XCTAssertFalse(item.autovalidates)
        XCTAssertTrue(try XCTUnwrap(item.view) === button)
    }

    func testClickReachesTheCyclingAction() {
        let recorder = ActionRecorder()
        let button = makeButton(target: recorder, action: #selector(ActionRecorder.cycleEditorMode(_:)))
        button.performClick(nil)
        XCTAssertEqual(recorder.selected, ["cycle"])
    }

    func testDisabledButtonIgnoresTheClick() {
        let recorder = ActionRecorder()
        let button = makeButton(target: recorder, action: #selector(ActionRecorder.cycleEditorMode(_:)))
        button.isEnabled = false
        button.performClick(nil)
        XCTAssertEqual(recorder.selected, [])
    }

    func testRightClickMenuListsTheThreeModesWithTheCurrentOneChecked() {
        let recorder = ActionRecorder()
        let menu = EditorModeMenu.make(current: .readonly,
                                       isEnabled: true,
                                       target: recorder,
                                       action: #selector(ActionRecorder.selectEditorMode(_:)))
        XCTAssertFalse(menu.allowsContextMenuPlugIns)
        XCTAssertEqual(menu.items.map(\.title), EditorModeCycle.order.map(\.title))
        XCTAssertEqual(menu.items.map { $0.state == .on },
                       [false, true, false])
        XCTAssertEqual(menu.items.compactMap { $0.representedObject as? String },
                       EditorModeCycle.order.map(\.rawValue))
        XCTAssertTrue(menu.items.allSatisfy { $0.target === recorder && $0.action == #selector(ActionRecorder.selectEditorMode(_:)) })
    }

    func testRestoreDefaultIsSeparateFromModeChoices() throws {
        _ = NSApplication.shared
        let recorder = ActionRecorder()
        let menu = EditorModeMenu.make(current: .source, isEnabled: true, target: recorder,
                                       action: #selector(ActionRecorder.selectEditorMode(_:)),
                                       restoreAction: #selector(ActionRecorder.restoreDefaultMode(_:)))
        XCTAssertTrue(menu.items[3].isSeparatorItem)
        let restore = try XCTUnwrap(menu.items.last)
        XCTAssertTrue(restore.target === recorder)
        XCTAssertNil(restore.representedObject)
        menu.performActionForItem(at: 4)
        XCTAssertEqual(recorder.selected, ["restore"])
    }

    func testRightClickAsksForAFreshMenuEachTime() {
        let recorder = ActionRecorder()
        let button = makeButton(target: recorder, action: #selector(ActionRecorder.cycleEditorMode(_:)))
        var builds = 0
        button.menuProvider = {
            builds += 1
            return EditorModeMenu.make(current: .wysiwyg,
                                       isEnabled: true,
                                       target: recorder,
                                       action: #selector(ActionRecorder.selectEditorMode(_:)))
        }
        XCTAssertEqual(button.menuForRightClick()?.items.count, 3)
        XCTAssertEqual(button.menuForRightClick()?.items.count, 3)
        XCTAssertEqual(builds, 2)
    }

    func testDisabledButtonOffersNoMenu() {
        let button = makeButton(target: nil, action: nil)
        var builds = 0
        button.menuProvider = {
            builds += 1
            return NSMenu()
        }
        button.isEnabled = false
        XCTAssertNil(button.menuForRightClick())
        XCTAssertEqual(builds, 0)
    }

    func testMenuSwitchesTheDocumentOnlyWhileEnabled() {
        let recorder = ActionRecorder()
        let enabled = EditorModeMenu.make(current: .wysiwyg,
                                          isEnabled: true,
                                          target: recorder,
                                          action: #selector(ActionRecorder.selectEditorMode(_:)))
        let disabled = EditorModeMenu.make(current: .wysiwyg,
                                           isEnabled: false,
                                           target: recorder,
                                           action: #selector(ActionRecorder.selectEditorMode(_:)))
        XCTAssertTrue(enabled.items.allSatisfy(\.isEnabled))
        XCTAssertTrue(disabled.items.allSatisfy { !$0.isEnabled })
    }
}
