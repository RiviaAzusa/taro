//
//  NavigatorOutlineRefresh.swift
//  md-preview
//

import Cocoa

/// The outline half of a folder refresh: which rows are open, and putting them
/// back after the rows below one folder were read again.
@MainActor
enum NavigatorOutlineRefresh {
    /// Reloads the children of the folder `scope` names, keeping the folders
    /// open below it. Returns false when `scope` names no loaded folder, so
    /// the caller reloads the whole tree.
    static func children(of scope: FolderChangeScope, in outlineView: NSOutlineView,
                         of root: FileNode) -> Bool {
        // Read the open rows before dropping the cache: a fresh child node has
        // never been expanded, so the walk would stop at the reloaded folder.
        let expanded = expandedURLs(in: outlineView)
        guard let node = root.invalidateChildren(for: scope) else { return false }
        outlineView.reloadItem(node, reloadChildren: true)
        reExpand(node, in: outlineView, expanded: expanded)
        return true
    }

    /// The standardized paths of the folders the outline has open.
    static func expandedURLs(in outlineView: NSOutlineView) -> Set<URL> {
        var result: Set<URL> = []
        func walk(_ item: Any?) {
            let count = outlineView.numberOfChildren(ofItem: item)
            for index in 0..<count {
                let child = outlineView.child(index, ofItem: item)
                if let node = child as? FileNode, outlineView.isItemExpanded(node) {
                    result.insert(node.url.standardizedFileURL)
                    walk(child)
                }
            }
        }
        walk(nil)
        return result
    }

    /// Opens the folders below `node` that were open before. Folders that are
    /// gone are skipped.
    static func reExpand(_ node: FileNode, in outlineView: NSOutlineView, expanded: Set<URL>) {
        guard node.isDirectory else { return }
        for child in node.children() where child.isDirectory {
            if expanded.contains(child.url.standardizedFileURL) {
                outlineView.expandItem(child)
                reExpand(child, in: outlineView, expanded: expanded)
            }
        }
    }
}


// AppKit also notifies for descendants it hides and shows with their parent.
@MainActor
class PersistentOutlineView: NSOutlineView {
    var returnToDocument: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, window?.firstResponder === self, let returnToDocument {
            returnToDocument()
            return
        }
        super.keyDown(with: event)
    }

    let expansion = OutlineExpansion()

    override func expandItem(_ item: Any?, expandChildren: Bool) {
        expansion.changing(expandChildren ? nil : item as AnyObject?) {
            super.expandItem(item, expandChildren: expandChildren)
        }
    }

    override func collapseItem(_ item: Any?, collapseChildren: Bool) {
        expansion.changing(collapseChildren ? nil : item as AnyObject?) {
            super.collapseItem(item, collapseChildren: collapseChildren)
        }
    }
}
