import AppKit
import XCTest
@testable import MarkdownHelpers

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
    }

    func testSourceToggleReturnsToEntryMode() {
        for mode in [EditorMode.readonly, .wysiwyg] {
            XCTAssertEqual(mode.togglingSource(returningTo: mode), .source)
            XCTAssertEqual(EditorMode.source.togglingSource(returningTo: mode), mode)
        }
    }

    func testToolbarLayout() {
        let defaults = DocumentToolbar.defaults
        XCTAssertEqual(defaults.filter { $0 != .space }, [
            .flexibleSpace, .sidebarMode, .sidebarTrackingSeparator, .navigation, .flexibleSpace,
            .editDocument, .themesAndSettings, .inspector, .openActions, .exportPDF, .share, .search
        ])
        XCTAssertTrue(Set(defaults).isSubset(of: DocumentToolbar.allowed))
        XCTAssertEqual(DocumentToolbar.allowed.filter { $0 == .openActions }.count, 1)
    }

    func testWholeButtonOpensModeMenu() {
        _ = NSApplication.shared
        let recorder = ActionRecorder()
        let item = EditorModeToolbarItem.make()
        func update(_ mode: EditorMode, enabled: Bool) {
            EditorModeToolbarItem.update(item, mode: mode, enabled: enabled, target: recorder,
                                         action: #selector(ActionRecorder.selectEditorMode(_:)))
        }
        update(.wysiwyg, enabled: true)
        XCTAssertEqual(item.menu.items.map(\.title), EditorMode.allCases.map(\.title))
        XCTAssertTrue(item.showsIndicator)
        XCTAssertNil(item.action)
        XCTAssertTrue(item.menuFormRepresentation?.submenu === item.menu)
        XCTAssertNotNil(item.image)
        XCTAssertFalse(item.autovalidates)
        XCTAssertTrue(item.isEnabled)
        item.menu.performActionForItem(at: 2)
        XCTAssertEqual(recorder.selected, ["source"])
        update(.source, enabled: true)
        XCTAssertEqual(item.menu.items.prefix(3).map(\.state), [.off, .off, .on])
        XCTAssertTrue(item.toolTip?.contains(EditorMode.source.title) == true)
        update(.readonly, enabled: false)
        XCTAssertFalse(item.isEnabled)
    }

    func testMenuListsTheThreeModesWithTheCurrentOneChecked() {
        let recorder = ActionRecorder()
        let menu = EditorModeMenu.make(current: .readonly,
                                       isEnabled: true,
                                       target: recorder,
                                       action: #selector(ActionRecorder.selectEditorMode(_:)))
        XCTAssertFalse(menu.allowsContextMenuPlugIns)
        XCTAssertEqual(menu.items.map(\.title), EditorMode.allCases.map(\.title))
        XCTAssertEqual(menu.items.map { $0.state == .on },
                       [false, true, false])
        XCTAssertEqual(menu.items.compactMap { $0.representedObject as? String },
                       EditorMode.allCases.map(\.rawValue))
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
