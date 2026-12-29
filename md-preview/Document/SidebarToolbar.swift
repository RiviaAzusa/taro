import AppKit

extension NSToolbarItem.Identifier {
    static let sidebarMode = Self("SidebarMode")
}

@MainActor
enum SidebarToolbar {
    typealias ID = NSToolbarItem.Identifier

    static func migrated(_ saved: [ID]) -> [ID] {
        guard saved.contains(.toggleSidebar) else { return saved }
        if saved.starts(with: [.toggleSidebar, .sidebarMode]), !saved.contains(.sidebarTrackingSeparator) {
            return [.flexibleSpace, .sidebarMode, .sidebarTrackingSeparator] + saved.dropFirst(2)
        }
        // Keep the toggle's position at the trailing edge of the sidebar.
        return saved.filter { $0 != .sidebarMode }.map { $0 == .toggleSidebar ? .sidebarMode : $0 }
    }

    static func makeItem(target: AnyObject, toggle: Selector, outline: Selector, files: Selector, search: Selector, tags: Selector) -> NSMenuToolbarItem {
        let item = NSMenuToolbarItem(itemIdentifier: .sidebarMode)
        item.label = NSLocalizedString("Sidebar Mode", comment: "Sidebar toolbar menu")
        item.paletteLabel = item.label
        item.toolTip = item.label
        item.image = NSImage(systemSymbolName: ViewMenuToggle.sidebar.symbolName, accessibilityDescription: item.label)
        item.showsIndicator = true
        item.isBordered = true
        item.autovalidates = false
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ command: String) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = target
            entry.identifier = .init(command)
        }
        add(ViewMenuToggle.sidebar.title(isVisible: false), toggle, "sidebar")
        menu.addItem(.separator())
        add(NSLocalizedString("Table of Contents", comment: ""), outline, "outline")
        add(NSLocalizedString("Project Navigator", comment: ""), files, "navigator")
        add(NSLocalizedString("Search", comment: ""), search, "searchProject")
        add(NSLocalizedString("Tags", comment: ""), tags, "tags")
        item.menu = menu
        updateShortcuts(item)
        return item
    }

    static func updateShortcuts(_ item: NSMenuToolbarItem) {
        for entry in item.menu.items {
            guard let id = entry.identifier?.rawValue, let command = ShortcutRegistry.byID[id] else { continue }
            let binding = ShortcutStore.shared.bindings(for: command).first
            entry.keyEquivalent = binding?.key ?? ""
            entry.keyEquivalentModifierMask = binding?.modifiers ?? []
        }
    }
}
