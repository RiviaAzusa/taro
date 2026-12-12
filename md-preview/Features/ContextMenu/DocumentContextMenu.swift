import AppKit

extension ContextMenuBlueprint {
    static var outline: Self {
        Self(sections: [[.init(id: .copyHeading, titleKey: "Copy Heading"),
                         .init(id: .copyAnchorLink, titleKey: "Copy Anchor Link"),
                         .init(id: .copySectionMarkdown, titleKey: "Copy Section Markdown")]])
    }

    static var fileSearch: Self {
        Self(sections: [[.newTab, .newWindow], [.finder, .path]])
    }

    static var inspectorPath: Self { Self(sections: [[.path, .finder]]) }
    static var inspectorValue: Self { Self(sections: [[.copy]]) }
}

extension EditorOutline.Heading {
    var anchorLink: String {
        let fragment = anchor ?? id
        return "#" + (fragment.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? fragment)
    }
}

extension AppKitContextMenuBuilder {
    static func fileMenu(_ blueprint: ContextMenuBlueprint, surface: ContextMenuSurface, url: URL,
                         open: @escaping (ContextMenuItemID) -> Void = { _ in }) -> NSMenu {
        menu(blueprint, in: ContextMenuContext(surface: surface, fileURL: url)) { id in
            switch id {
            case .copyPath: ContextMenuPasteboard.copyPath(of: url)
            case .showInFinder: NSWorkspace.shared.activateFileViewerSelecting([url])
            case .openInNewTab, .openInNewWindow: open(id)
            default: break
            }
        }
    }
}
