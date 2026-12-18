import Foundation

/// How the workspace treats one item, shared by navigation, menus and rename.
nonisolated enum WorkspaceItemKind: Equatable {
    case directory
    case document
    case external

    init(url: URL, isDirectory: Bool, isPlaceholder: Bool = false) {
        if isDirectory {
            self = .directory
        } else if isPlaceholder || MarkdownFileTypes.openPanelExtensions.contains(url.pathExtension.lowercased()) {
            self = .document
        } else {
            self = .external
        }
    }
}
