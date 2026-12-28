import Cocoa

@MainActor
enum EditorModeMenu {
    static func make(current: EditorMode,
                     isEnabled: Bool,
                     target: AnyObject?,
                     action: Selector,
                     restoreAction: Selector? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        for mode in EditorMode.allCases {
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
    static func make() -> NSMenuToolbarItem {
        let item = NSMenuToolbarItem(itemIdentifier: .editDocument)
        item.label = NSLocalizedString("Editing Mode", comment: "Document mode toolbar item")
        item.paletteLabel = item.label
        item.showsIndicator = true
        item.isBordered = true
        item.autovalidates = false
        return item
    }

    static func update(_ item: NSMenuToolbarItem, mode: EditorMode, enabled: Bool,
                       target: AnyObject, action: Selector) {
        item.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: mode.title)
        item.toolTip = String(format: NSLocalizedString("Editing mode: %@", comment: "Current mode"), mode.title)
        item.isEnabled = enabled
        item.menu = EditorModeMenu.make(current: mode, isEnabled: enabled, target: target, action: action)
    }
}
