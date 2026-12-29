import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class SidebarToolbarTests: XCTestCase {
    func testSavedToolbarKeepsOneMenuNextToDivider() {
        let saved: [NSToolbarItem.Identifier] = [
            .sidebarMode, .flexibleSpace, .toggleSidebar, .sidebarTrackingSeparator, .print
        ]
        let result = SidebarToolbar.migrated(saved)
        XCTAssertEqual(result, [.flexibleSpace, .sidebarMode, .sidebarTrackingSeparator, .print])
        XCTAssertEqual(SidebarToolbar.migrated(result), result)
        XCTAssertEqual(SidebarToolbar.migrated([.toggleSidebar, .sidebarMode, .print]), result)
    }

    func testCustomizedToolbarPreservesOtherItemsAndAllowsRemoval() {
        XCTAssertEqual(SidebarToolbar.migrated([.print]), [.print])
        XCTAssertEqual(SidebarToolbar.migrated([.print, .sidebarMode]), [.print, .sidebarMode])
        XCTAssertEqual(SidebarToolbar.migrated([.print, .toggleSidebar]), [.print, .sidebarMode])
    }

    @objc private func toggle(_ sender: Any?) {}
    @objc private func outline(_ sender: Any?) {}
    @objc private func tags(_ sender: Any?) {}
    @objc private func search(_ sender: Any?) {}
    @objc private func files(_ sender: Any?) {}

    func testWholeButtonOpensMenuAndUsesSidebarBindings() throws {
        _ = NSApplication.shared
        let item = SidebarToolbar.makeItem(target: self, toggle: #selector(toggle(_:)),
                                           outline: #selector(outline(_:)), files: #selector(files(_:)),
                                           search: #selector(search(_:)), tags: #selector(tags(_:)))
        XCTAssertTrue(item.showsIndicator)
        XCTAssertNotNil(item.image)
        XCTAssertNil(item.action)
        XCTAssertTrue(item.isEnabled)
        let entries = item.menu.items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(entries.map(\.action), [#selector(toggle(_:)), #selector(outline(_:)), #selector(files(_:)), #selector(search(_:)), #selector(tags(_:))])
        XCTAssertTrue(entries.allSatisfy { $0.target === self })
        let command = try XCTUnwrap(ShortcutRegistry.byID["sidebar"])
        let binding = try XCTUnwrap(ShortcutStore.shared.bindings(for: command).first)
        XCTAssertEqual(entries.first?.keyEquivalent, binding.key)
        XCTAssertEqual(entries.first?.keyEquivalentModifierMask, binding.modifiers)
    }
}
