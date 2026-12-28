import AppKit

extension NSToolbarItem.Identifier {
    static let openActions = NSToolbarItem.Identifier("OpenActions")
    static let inspector = NSToolbarItem.Identifier("Inspector")
    static let search = NSToolbarItem.Identifier("Search")
    static let searchForDocument = NSToolbarItem.Identifier("SearchForDocument")
    static let copyMarkdown = NSToolbarItem.Identifier("CopyMarkdown")
    static let zoom = NSToolbarItem.Identifier("Zoom")
    static let themesAndSettings = NSToolbarItem.Identifier("ThemesAndSettings")
    static let editDocument = NSToolbarItem.Identifier("EditDocument")
    static let navigation = NSToolbarItem.Identifier("Navigation")
    static let alwaysOnTop = NSToolbarItem.Identifier("AlwaysOnTop")
}

@MainActor
enum DocumentToolbar {
    typealias ID = NSToolbarItem.Identifier

    static var defaults: [ID] {
        let items: [ID] = [
            .flexibleSpace, .sidebarMode, .sidebarTrackingSeparator, .navigation, .flexibleSpace,
            .editDocument, .themesAndSettings, .inspector, .space, .openActions
        ] + PDFToolbar.actions + [.space, .search]
        if #unavailable(macOS 26.0) { return items.filter { $0 != .space } }
        return items
    }

    static let allowed: [ID] = [
        .sidebarMode, .sidebarTrackingSeparator, .navigation, .flexibleSpace, .space,
        .editDocument, .themesAndSettings, .inspector, .openActions
    ] + PDFToolbar.actions + [.search, .searchForDocument, .copyMarkdown, .zoom, .alwaysOnTop]
}
