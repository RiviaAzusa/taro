import AppKit
import SwiftUI
import XCTest
@testable import MarkdownHelpers

final class ShortcutTests: XCTestCase {
    @MainActor
    func testRegistryHasUniqueValidCustomizableDefaults() async {
        let store = makeStore()
        let defaults = ShortcutRegistry.commands.flatMap(\.defaults)
        XCTAssertEqual(Set(defaults).count, defaults.count)
        XCTAssertEqual(ShortcutRegistry.all.count, ShortcutRegistry.byID.count)
        for command in ShortcutRegistry.commands {
            XCTAssertEqual(store.validate(.restoreDefault, for: command.id), .allowed, command.id)
        }
        for id in ["mode.wysiwyg", "mode.readonly", "mode.source", "toggleSource", "appearance.light",
                   "width.fullWidth", "codeBlock", "horizontalRule", "insertTable"] {
            XCTAssertEqual(ShortcutRegistry.byID[id]?.defaults, [], id)
        }
    }

    @MainActor
    func testNormalizesModifiersAndFindsShortcutsByTitleGroupKeywordAndKey() async throws {
        let binding = ShortcutBinding("B", [.command, .shift, .capsLock, .numericPad])
        XCTAssertEqual(binding, .init("b", [.command, .shift]))
        XCTAssertEqual(binding.display, "⇧⌘B")
        XCTAssertEqual(ShortcutBinding("+", [.command, .shift]), .init("+"))
        XCTAssertEqual(ShortcutBinding(ShortcutBinding.functionKey(NSF8FunctionKey), []).display, "F8")

        let documentSearch = try XCTUnwrap(ShortcutRegistry.byID["searchDocument"])
        XCTAssertTrue(ShortcutSearch.matches("file ⌘⇧o", descriptor: documentSearch, bindings: documentSearch.defaults))
        XCTAssertFalse(ShortcutSearch.matches("⌘b", descriptor: documentSearch, bindings: documentSearch.defaults))

        let source = try XCTUnwrap(ShortcutRegistry.byID["mode.source"])
        XCTAssertTrue(ShortcutSearch.matches("Source", descriptor: source, bindings: []))
        XCTAssertTrue(ShortcutSearch.matches("编辑模式", descriptor: source, bindings: []))
    }

    @MainActor
    func testPersistenceDistinguishesClearedAndRestoredBindings() async throws {
        let defaults = makeDefaults()
        let store = ShortcutStore(defaults: defaults)
        let bold = try XCTUnwrap(ShortcutRegistry.byID["bold"])
        let custom = ShortcutBinding("b", [.control, .command])
        XCTAssertEqual(store.apply(.binding(custom), to: bold.id), .allowed)
        XCTAssertEqual(ShortcutStore(defaults: defaults).bindings(for: bold), [custom])

        XCTAssertEqual(store.apply(.unbound, to: bold.id), .allowed)
        let reopened = ShortcutStore(defaults: defaults)
        XCTAssertEqual(reopened.bindings(for: bold), [])
        XCTAssertTrue(reopened.isCustomized(bold.id))

        XCTAssertEqual(reopened.apply(.restoreDefault, to: bold.id), .allowed)
        XCTAssertEqual(ShortcutStore(defaults: defaults).bindings(for: bold), bold.defaults)
        XCTAssertFalse(reopened.isCustomized(bold.id))

        reopened.apply(.unbound, to: bold.id)
        reopened.resetAll()
        XCTAssertEqual(ShortcutStore(defaults: defaults).bindings(for: bold), bold.defaults)
    }

    @MainActor
    func testReservedAndLocalKeysAreRejected() async {
        let store = makeStore()
        for binding: ShortcutBinding in [
            .init("q"), .init("h"), .init("h", [.option, .command]), .init("`"),
            .init("3", [.shift, .command]), .init("4", [.shift, .command]),
            .init("5", [.shift, .command]), .init("q", [.control, .command]),
            .init("v", [.option, .command]), .init("\r"), .init("a", .control),
        ] {
            guard case .reserved = store.apply(.binding(binding), to: "bold") else {
                XCTFail("Accepted \(binding.display)")
                continue
            }
        }
        for binding: ShortcutBinding in [.init("b", []), .init("b", .option), .init("b", .shift), .init("")] {
            XCTAssertEqual(store.apply(.binding(binding), to: "bold"), .invalid)
        }
        XCTAssertEqual(store.apply(.unbound, to: "system.terminate:"), .invalid)
        XCTAssertEqual(store.validate(.binding(.init(ShortcutBinding.functionKey(NSF9FunctionKey), [])), for: "bold"), .allowed)
        XCTAssertEqual(store.validate(.restoreDefault, for: "previousHeading"), .allowed)
    }

    @MainActor
    func testReplacementAndResetRequireApprovalForEveryCurrentOwner() async throws {
        let defaults = makeDefaults()
        let store = ShortcutStore(defaults: defaults)
        let zoom = try XCTUnwrap(ShortcutRegistry.byID["zoomIn"])
        let replacement = ShortcutStore.Change.binding(.init("="))
        XCTAssertEqual(store.apply(replacement, to: "bold"), .conflict(["zoomIn"]))
        XCTAssertEqual(store.apply(replacement, to: "bold", replacing: ["zoomIn"]), .allowed)
        XCTAssertEqual(ShortcutStore(defaults: defaults).bindings(for: zoom), [])

        XCTAssertEqual(store.apply(.binding(.init("+")), to: "italic"), .allowed)
        XCTAssertEqual(store.apply(.restoreDefault, to: zoom.id), .conflict(["bold", "italic"]))
        XCTAssertEqual(store.apply(.restoreDefault, to: zoom.id, replacing: ["bold"]), .conflict(["bold", "italic"]))
        XCTAssertEqual(store.apply(.restoreDefault, to: zoom.id, replacing: ["bold", "italic"]), .allowed)
        XCTAssertEqual(store.bindings(for: zoom), zoom.defaults)
        XCTAssertTrue(store.isCustomized("bold"))
        XCTAssertTrue(store.isCustomized("italic"))
    }

    @MainActor
    func testAppKitMenuUpdatesKeysAndHiddenAliasOnStoreChanges() async throws {
        let store = makeStore()
        let bindings = ShortcutMenuBindings(store: store)
        let menu = NSMenu()
        let action = #selector(MenuTarget.invoke(_:))
        let target = MenuTarget()
        let zoom = NSMenuItem(title: "Zoom In", action: action, keyEquivalent: "")
        let hidden = NSMenuItem(title: "Select Tab 1", action: action, keyEquivalent: "")
        hidden.isHidden = true
        hidden.allowsKeyEquivalentWhenHidden = true
        zoom.target = target
        hidden.target = target
        menu.addItem(zoom)
        menu.addItem(hidden)
        bindings.attach(zoom, to: "zoomIn")
        bindings.attach(hidden, to: "tab.1")

        let alias = try XCTUnwrap(menu.items.first { $0.keyEquivalent == "=" })
        XCTAssertTrue(alias.isHidden && alias.allowsKeyEquivalentWhenHidden)
        XCTAssertTrue(alias.target === target)
        XCTAssertEqual(zoom.keyEquivalent, "+")
        XCTAssertEqual(hidden.keyEquivalent, "1")

        store.apply(.binding(.init("z", [.control, .command])), to: "zoomIn")
        store.apply(.unbound, to: "tab.1")
        XCTAssertEqual(zoom.keyEquivalent, "z")
        XCTAssertEqual(zoom.keyEquivalentModifierMask, [.control, .command])
        XCTAssertEqual(hidden.keyEquivalent, "")
        XCTAssertTrue(hidden.allowsKeyEquivalentWhenHidden)
        XCTAssertEqual(alias.keyEquivalent, "")
        store.resetAll()
        XCTAssertEqual(zoom.keyEquivalent, "+")
        XCTAssertEqual(alias.keyEquivalent, "=")
        XCTAssertEqual(hidden.keyEquivalent, "1")
    }

    @MainActor
    func testAppKitDispatchesShiftedKeysAndZoomAliases() async throws {
        _ = NSApplication.shared
        let store = makeStore()
        let menuBindings = ShortcutMenuBindings(store: store)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let target = MenuTarget()
        for id in ["searchDocument", "bulletList", "zoomIn"] {
            let item = NSMenuItem(title: id, action: #selector(MenuTarget.invoke(_:)), keyEquivalent: "")
            item.target = target
            menu.addItem(item)
            menuBindings.attach(item, to: id)
        }

        let shiftCommand: NSEvent.ModifierFlags = [.command, .shift]
        let shiftedSeven = try event("7", flags: shiftCommand, keyCode: 26)
            .characters(byApplyingModifiers: shiftCommand) ?? "7"
        XCTAssertTrue(menu.performKeyEquivalent(with: try event("O", flags: shiftCommand, keyCode: 31)))
        XCTAssertTrue(menu.performKeyEquivalent(with: try event(shiftedSeven, flags: shiftCommand, keyCode: 26)))
        XCTAssertTrue(menu.performKeyEquivalent(with: try event("+", flags: shiftCommand, keyCode: 24)))
        XCTAssertTrue(menu.performKeyEquivalent(with: try event("=", flags: .command, keyCode: 24)))
        XCTAssertEqual(target.titles, ["searchDocument", "bulletList", "zoomIn", "zoomIn"])

        store.apply(.unbound, to: "zoomIn")
        XCTAssertFalse(menu.performKeyEquivalent(with: try event("+", flags: shiftCommand, keyCode: 24)))
        XCTAssertFalse(menu.performKeyEquivalent(with: try event("=", flags: .command, keyCode: 24)))
    }

    @MainActor
    func testOffscreenSettingsRecordingAndCancel() async throws {
        _ = NSApplication.shared
        let store = makeStore()
        let host = NSHostingController(rootView: ShortcutsSettingsView(store: store))
        let window = NSWindow(contentViewController: host)
        let size = host.sizeThatFits(in: CGSize(width: 580, height: 440))
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(size.height, 440, accuracy: 0.5)

        var recording = ShortcutRecording()
        recording.start("bold")
        let reserved = try event("q", flags: .command, keyCode: 12)
        XCTAssertTrue(recording.handle(reserved, store: store))
        XCTAssertEqual(recording.validation, .reserved("system.terminate:"))
        let conflict = try event("i", flags: .command, keyCode: 34)
        XCTAssertTrue(recording.handle(conflict, store: store))
        XCTAssertEqual(recording.conflicts, ["italic"])
        XCTAssertFalse(store.isCustomized("italic"))

        let escape = try event("\u{1b}", flags: [], keyCode: 53)
        XCTAssertTrue(recording.handle(escape, store: store))
        XCTAssertNil(recording.id)
        XCTAssertNil(recording.pending)
        XCTAssertFalse(store.isCustomized("bold"))

        recording.start("bold")
        XCTAssertTrue(recording.handle(conflict, store: store))
        let change = try XCTUnwrap(recording.pending)
        recording.apply(change, to: "bold", store: store, replacing: recording.conflicts)
        XCTAssertNil(recording.id)
        XCTAssertTrue(store.isCustomized("italic"))
        XCTAssertTrue(store.isCustomized("bold"))
    }

    @MainActor
    private func event(_ key: String, flags: NSEvent.ModifierFlags, keyCode: UInt16) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: 0, windowNumber: 0, context: nil, characters: key,
                                     charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode))
    }

    @MainActor
    private func makeStore() -> ShortcutStore {
        ShortcutStore(defaults: makeDefaults())
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "ShortcutTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }
}

@MainActor
private final class MenuTarget: NSObject {
    private(set) var titles: [String] = []

    @objc func invoke(_ sender: NSMenuItem) { titles.append(sender.title) }
}
