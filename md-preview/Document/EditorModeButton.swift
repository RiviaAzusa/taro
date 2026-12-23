import Cocoa

/// The mode control is a plain button, not an `NSMenuToolbarItem`: a left click
/// walks the three modes and a right click opens the menu. `NSMenuToolbarItem`
/// clicks straight into its menu and paints a chevron beside the glyph, neither
/// of which survives a cycling button.
final class EditorModeButton: NSButton {
    /// Asked on every right click, so the menu always reflects the mode and
    /// the document that are current at that moment.
    var menuProvider: (() -> NSMenu)?

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuForRightClick() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// `nil` when the button is disabled: a disabled control must not hand out
    /// a menu whose items would still switch the document.
    func menuForRightClick() -> NSMenu? {
        guard isEnabled else { return nil }
        return menuProvider?()
    }
}

@MainActor
enum EditorModeMenu {
    static func make(current: EditorMode,
                     isEnabled: Bool,
                     target: AnyObject?,
                     action: Selector,
                     restoreAction: Selector? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        for mode in EditorModeCycle.order {
            let item = NSMenuItem(title: mode.title, action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = mode.rawValue
            item.state = mode == current ? .on : .off
            item.isEnabled = isEnabled
            menu.addItem(item)
        }
        if let restoreAction { addRestoreItem(to: menu, target: target, action: restoreAction) }
        return menu
    }

    static func addRestoreItem(to menu: NSMenu, target: AnyObject?, action: Selector) {
        menu.addItem(.separator())
        let title = NSLocalizedString("Restore Default Mode", comment: "Clear the document's opening mode")
        menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = target
    }
}

@MainActor
enum EditorModeToolbarItem {
    static func make(identifier: NSToolbarItem.Identifier,
                     label: String,
                     button: NSButton) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.view = button
        item.label = label
        item.paletteLabel = label
        // Enabled state follows the document, not `validateToolbarItem`, which
        // answers yes for every item it does not know.
        item.autovalidates = false
        return item
    }
}
