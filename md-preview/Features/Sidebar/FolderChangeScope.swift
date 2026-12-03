//
//  FolderChangeScope.swift
//  md-preview
//

import Foundation

/// How much of the navigator tree a folder event reloads.
nonisolated enum FolderChangeScope: Equatable {
    /// Only the children of the folder at this standardized path, which the
    /// tree already holds.
    case children(of: String)
    /// The whole tree: the event cannot be placed in it.
    case wholeTree

    /// `changedDirectory` is the folder a watcher fired for, `loadedPaths` the
    /// standardized paths of the folders whose children the tree holds, and
    /// `isDirectory` whether the folder still exists as a folder.
    static func select(
        changedDirectory: URL?,
        root: URL,
        loadedPaths: Set<String>,
        isDirectory: (URL) -> Bool
    ) -> Self {
        guard let changedDirectory else { return .wholeTree }
        let changed = changedDirectory.standardizedFileURL
        // The root's rows come from the outline's data source rather than
        // from a row above it, so its own changes still reload the tree.
        guard changed.path != root.standardizedFileURL.path,
              loadedPaths.contains(changed.path),
              isDirectory(changed) else { return .wholeTree }
        return .children(of: changed.path)
    }
}
