//
//  NavigatorFileNode.swift
//  md-preview
//

import Cocoa

/// A row of the project navigator tree. Children are read from disk the
/// first time the row is opened and kept until a folder event invalidates
/// them.
final class FileNode: NSObject {
    let url: URL
    let isDirectory: Bool
    let kind: WorkspaceItemKind
    let placeholderID: UUID?
    let relativePath: String
    var settings: FileTreeSettings
    private var loadedChildren: [FileNode]?

    init(url: URL, isDirectory: Bool, placeholderID: UUID? = nil,
         settings: FileTreeSettings = .init(), relativePath: String = "") {
        self.settings = settings
        self.relativePath = relativePath
        self.url = url
        self.isDirectory = isDirectory
        self.kind = WorkspaceItemKind(url: url, isDirectory: isDirectory, isPlaceholder: placeholderID != nil)
        self.placeholderID = placeholderID
    }

    var displayName: String { url.lastPathComponent }

    static func orderedBefore(_ lhs: FileNode, _ rhs: FileNode) -> Bool {
        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
    }

    /// Children if `children()` has populated the cache; nil otherwise.
    var cachedChildren: [FileNode]? { loadedChildren }

    func invalidateCache() { loadedChildren = nil }

    func children() -> [FileNode] {
        if let cached = loadedChildren { return cached }
        guard isDirectory else {
            loadedChildren = []
            return []
        }
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey],
            options: [.skipsHiddenFiles])) ?? []
        let nodes: [FileNode] = entries.compactMap { entry in
            guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey])
            else { return nil }
            let isPackage = values.isPackage == true
            let directory = values.isDirectory == true && !isPackage
            guard directory || isPackage || values.isRegularFile == true else { return nil }
            let name = entry.lastPathComponent
            let path = relativePath.isEmpty ? name : relativePath + "/" + name
            guard settings.includes(entry, relativePath: path, isDirectory: directory) else { return nil }
            return FileNode(url: entry, isDirectory: directory, settings: settings, relativePath: path)
        }
        let sorted = nodes.sorted(by: Self.orderedBefore)
        loadedChildren = sorted
        return sorted
    }

    /// The folder node at a standardized path already in the tree, read from
    /// the caches so no folder that is not loaded is read.
    func loadedNode(atPath path: String) -> FileNode? {
        var pending = [self]
        while let node = pending.popLast() {
            if node.url.standardizedFileURL.path == path { return node }
            if let children = node.cachedChildren {
                pending.append(contentsOf: children.filter(\.isDirectory))
            }
        }
        return nil
    }

    /// Drops the cached children of the one folder `scope` names, so the
    /// other branches keep theirs. Returns that node, or nil when the change
    /// cannot be placed in this tree.
    func invalidateChildren(for scope: FolderChangeScope) -> FileNode? {
        guard case .children(let path) = scope, let node = loadedNode(atPath: path) else { return nil }
        node.invalidateCache()
        return node
    }
}
