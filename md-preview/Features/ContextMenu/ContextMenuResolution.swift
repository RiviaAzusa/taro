import Foundation

protocol ContextMenuPolicy {
    func makeBlueprint(
        for context: ContextMenuContext,
        defaultBlueprint: ContextMenuBlueprint
    ) -> ContextMenuBlueprint
}

/// The only customization slot. Until user configuration exists, the default
/// policy deliberately preserves the declared structure.
struct DefaultContextMenuPolicy: ContextMenuPolicy {
    func makeBlueprint(
        for context: ContextMenuContext,
        defaultBlueprint: ContextMenuBlueprint
    ) -> ContextMenuBlueprint {
        defaultBlueprint
    }
}

struct ResolvedContextMenuItem {
    let spec: ContextMenuItemSpec
    let isEnabled: Bool
    let state: ContextMenuItemState
    let submenu: ResolvedContextMenu?
}

struct ResolvedContextMenuSection {
    let items: [ResolvedContextMenuItem]
}

struct ResolvedContextMenu {
    let sections: [ResolvedContextMenuSection]

    var isEmpty: Bool { sections.isEmpty }
}

enum ContextMenuResolution {
    static func resolve(
        context: ContextMenuContext,
        blueprint: ContextMenuBlueprint,
        policy: any ContextMenuPolicy = DefaultContextMenuPolicy()
    ) -> ResolvedContextMenu {
        let configured = policy.makeBlueprint(for: context, defaultBlueprint: blueprint)
        return resolve(configured, in: context)
    }

    private static func resolve(
        _ blueprint: ContextMenuBlueprint,
        in context: ContextMenuContext
    ) -> ResolvedContextMenu {
        let sections = blueprint.sections.compactMap { section -> ResolvedContextMenuSection? in
            let items = section.items.compactMap { resolve($0, in: context) }
            return items.isEmpty ? nil : ResolvedContextMenuSection(items: items)
        }
        return ResolvedContextMenu(sections: sections)
    }

    private static func resolve(
        _ spec: ContextMenuItemSpec,
        in context: ContextMenuContext
    ) -> ResolvedContextMenuItem? {
        guard spec.isVisible(context) else { return nil }
        return ResolvedContextMenuItem(
            spec: spec,
            isEnabled: spec.isEnabled(context),
            state: spec.state(context),
            submenu: spec.submenu.map { resolve($0, in: context) }
        )
    }
}

extension ResolvedContextMenu {
    /// Stable IDs are useful in tests and logs without exposing presentation.
    var itemIDsBySection: [[ContextMenuItemID]] {
        sections.map { $0.items.map(\.spec.id) }
    }
}
