import Foundation

extension ContextMenuBlueprint {
    static func sidebar(for surface: ContextMenuSurface) -> ContextMenuBlueprint {
        switch surface {
        case .sidebarFile:
            return .sidebarFile
        case .sidebarFolder:
            return .sidebarFolder
        case .editorCanvas, .outline, .fileSearch, .inspector:
            return ContextMenuBlueprint(sections: [ContextMenuSection]())
        }
    }

    static var sidebarFile: ContextMenuBlueprint {
        ContextMenuBlueprint(sections: [
            [
                ContextMenuItemSpec(id: .openInNewTab, titleKey: "Open in New Tab", symbolName: "macwindow"),
                ContextMenuItemSpec(id: .openInNewWindow, titleKey: "Open in New Window", symbolName: "macwindow.badge.plus"),
                ContextMenuItemSpec(
                    id: .openWithExternalEditor,
                    titleKey: "Open with External Editor",
                    symbolName: "arrow.up.right.square",
                    isEnabled: { $0.hasExternalEditor }
                ),
                ContextMenuItemSpec(
                    id: .openAs,
                    titleKey: "Open As",
                    submenu: ContextMenuBlueprint(sections: [[
                        ContextMenuItemSpec(
                            id: .noEditorsAvailable,
                            titleKey: "No editors available",
                            isVisible: { !$0.hasExternalEditor },
                            isEnabled: { _ in false }
                        ),
                    ]])
                ),
            ],
            [
                ContextMenuItemSpec(id: .newFile, titleKey: "New File", symbolName: "doc.badge.plus"),
                ContextMenuItemSpec(id: .newFolder, titleKey: "New Folder", symbolName: "folder.badge.plus"),
                ContextMenuItemSpec(id: .rename, titleKey: "Rename", symbolName: "pencil"),
            ],
            [
                ContextMenuItemSpec(id: .showInFinder, titleKey: "Show in Finder", symbolName: "folder"),
                ContextMenuItemSpec(id: .copyFileContents, titleKey: "Copy File Contents", symbolName: "document.on.clipboard"),
                ContextMenuItemSpec(id: .copyPath, titleKey: "Copy Path", symbolName: "document.on.document"),
            ],
            [
                ContextMenuItemSpec(
                    id: .moveToTrash,
                    titleKey: "Move to Trash",
                    symbolName: "trash",
                    shortcut: ContextMenuShortcut("\u{7f}", modifiers: .command)
                ),
            ],
        ])
    }

    static var sidebarFolder: ContextMenuBlueprint {
        ContextMenuBlueprint(sections: [
            [
                ContextMenuItemSpec(id: .newFile, titleKey: "New File", symbolName: "doc.badge.plus"),
                ContextMenuItemSpec(id: .newFolder, titleKey: "New Folder", symbolName: "folder.badge.plus"),
                ContextMenuItemSpec(id: .rename, titleKey: "Rename", symbolName: "pencil"),
            ],
            [
                ContextMenuItemSpec(
                    id: .setAsRootFolder,
                    titleKey: "Set as Root Folder",
                    symbolName: "folder.badge.gearshape",
                    isVisible: { $0.canSetAsRoot }
                ),
                ContextMenuItemSpec(
                    id: .addToFavorites,
                    titleKey: "Add to Favorites",
                    symbolName: "star",
                    isVisible: { !$0.isFavorite }
                ),
                ContextMenuItemSpec(
                    id: .removeFromFavorites,
                    titleKey: "Remove from Favorites",
                    symbolName: "star.slash",
                    isVisible: { $0.isFavorite }
                ),
            ],
            [
                ContextMenuItemSpec(id: .showInFinder, titleKey: "Show in Finder", symbolName: "folder"),
                ContextMenuItemSpec(id: .copyPath, titleKey: "Copy Path", symbolName: "document.on.document"),
            ],
            [
                ContextMenuItemSpec(
                    id: .moveToTrash,
                    titleKey: "Move to Trash",
                    symbolName: "trash",
                    shortcut: ContextMenuShortcut("\u{7f}", modifiers: .command)
                ),
            ],
        ])
    }
}
