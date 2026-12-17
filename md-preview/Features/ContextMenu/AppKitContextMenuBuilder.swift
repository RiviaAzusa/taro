import AppKit

@MainActor
struct AppKitContextMenuBuilder {
    typealias ItemProvider = (ResolvedContextMenuItem) -> NSMenuItem?

    private var handler: ((ContextMenuItemID) -> Void)?
    let target: AnyObject?
    let actions: [ContextMenuItemID: Selector]

    init(target: AnyObject?, actions: [ContextMenuItemID: Selector]) {
        self.target = target
        self.actions = actions
    }

    func makeMenu(
        from resolved: ResolvedContextMenu,
        representedObject: Any? = nil,
        itemProvider: ItemProvider? = nil
    ) -> NSMenu {
        let menu = NSMenu()
        populate(menu, from: resolved, representedObject: representedObject, itemProvider: itemProvider)
        return menu
    }

    func populate(
        _ menu: NSMenu,
        from resolved: ResolvedContextMenu,
        representedObject: Any? = nil,
        itemProvider: ItemProvider? = nil
    ) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        menu.allowsContextMenuPlugIns = false
        for (sectionIndex, section) in resolved.sections.enumerated() {
            if sectionIndex > 0 { menu.addItem(.separator()) }
            for resolvedItem in section.items {
                let item = makeItem(
                    from: resolvedItem,
                    representedObject: representedObject,
                    itemProvider: itemProvider
                )
                menu.addItem(item)
            }
        }
    }

    private func makeItem(
        from resolved: ResolvedContextMenuItem,
        representedObject: Any?,
        itemProvider: ItemProvider?
    ) -> NSMenuItem {
        if let provided = itemProvider?(resolved) {
            provided.isEnabled = provided.isEnabled && resolved.isEnabled
            disablePlugIns(in: provided.submenu)
            return provided
        }

        let spec = resolved.spec
        let action = actions[spec.id]
        let item = NSMenuItem(
            title: NSLocalizedString(spec.titleKey, comment: "Context menu item"),
            action: action,
            keyEquivalent: spec.shortcut?.key ?? ""
        )
        item.target = action == nil ? nil : target
        item.representedObject = representedObject
        item.isEnabled = resolved.isEnabled && (action != nil || resolved.submenu != nil)
        if let handler, resolved.submenu == nil {
            let invocation = MenuAction { handler(spec.id) }
            item.target = invocation
            item.action = #selector(MenuAction.invoke(_:))
            item.representedObject = invocation
            item.isEnabled = resolved.isEnabled
        }
        item.toolTip = spec.toolTip
        item.state = controlState(resolved.state)
        if let shortcut = spec.shortcut {
            item.keyEquivalentModifierMask = modifierFlags(shortcut.modifiers)
        }
        if let symbolName = spec.symbolName {
            item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        }
        if let submenu = resolved.submenu {
            item.submenu = makeMenu(
                from: submenu,
                representedObject: representedObject,
                itemProvider: itemProvider
            )
        }
        return item
    }

    private func disablePlugIns(in menu: NSMenu?) {
        guard let menu else { return }
        menu.allowsContextMenuPlugIns = false
        for item in menu.items {
            disablePlugIns(in: item.submenu)
        }
    }

    private func controlState(_ state: ContextMenuItemState) -> NSControl.StateValue {
        switch state {
        case .off: return .off
        case .on: return .on
        case .mixed: return .mixed
        }
    }

    private func modifierFlags(_ modifiers: ContextMenuModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
}

@MainActor
private final class MenuAction: NSObject {
    let perform: () -> Void

    init(_ perform: @escaping () -> Void) {
        self.perform = perform
    }

    @objc func invoke(_ sender: NSMenuItem) {
        perform()
    }
}

extension AppKitContextMenuBuilder {
    static func menu(_ blueprint: ContextMenuBlueprint, in context: ContextMenuContext,
                     override: @escaping (ContextMenuItemID) -> NSMenuItem? = { _ in nil },
                     perform: @escaping (ContextMenuItemID) -> Void) -> NSMenu {
        let resolved = ContextMenuResolution.resolve(context: context, blueprint: blueprint)
        var builder = Self(target: nil, actions: [:])
        builder.handler = perform
        return builder.makeMenu(from: resolved) { override($0.spec.id) }
    }
}
