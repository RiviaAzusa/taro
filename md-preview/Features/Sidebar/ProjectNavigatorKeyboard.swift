//
//  ProjectNavigatorKeyboard.swift
//  md-preview
//
//  Keyboard selection policy and outline view key handling for the project
//  navigator file tree.
//

import Cocoa

enum ProjectNavigatorSelectionPolicy {
    static func isKeyboardNavigation(_ eventType: NSEvent.EventType?) -> Bool {
        eventType == .keyDown || eventType == .keyUp
    }

    /// Keyboard arrow navigation moves the tree highlight freely so the user
    /// can browse before pressing Command-O. Pointer clicks keep the highlight on
    /// the committed document until navigation succeeds.
    static func shouldSelectItem(
        eventType: NSEvent.EventType?,
        isDirectory: Bool,
        placeholderID: UUID?,
        currentPendingDocumentID: UUID?,
        itemURL: URL,
        currentFileURL: URL?
    ) -> Bool {
        if isKeyboardNavigation(eventType) { return true }
        if let placeholderID { return placeholderID == currentPendingDocumentID }
        if isDirectory { return true }
        return itemURL.standardizedFileURL == currentFileURL?.standardizedFileURL
    }
}

/// Finder-like file tree keys and native context-menu targeting, without
/// interfering with inline rename fields.
@MainActor
final class NavigatorOutlineView: PersistentOutlineView {
    var isEditingRowLabel: (() -> Bool)?
    var onRenameRow: ((Int) -> Void)?
    var onActivateRow: ((Int) -> Void)?
    var canToggleDirectoryAtRow: ((Int) -> Bool)?
    var onToggleDirectoryAtRow: ((Int) -> Void)?
    var onTrashRow: ((Int) -> Void)?
    var canShowContextMenuAtRow: ((Int) -> Bool)?

    private var ownsTreeFocus: Bool {
        window?.firstResponder === self && !isEditingDescendant && !isHiddenOrHasHiddenAncestor
    }

    func routesTrashHistory(inEmptyDocumentState: Bool) -> Bool {
        guard let window, window.attachedSheet == nil else { return false }
        if ownsTreeFocus { return true }
        return inEmptyDocumentState && !isEditingDescendant
            && !(window.firstResponder is NSText) && !(window.firstResponder is NSTextField)
    }

    private var isEditingDescendant: Bool {
        if isEditingRowLabel?() == true { return true }
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder !== self && responder.isDescendant(of: self)
    }

    /// Returning super's menu preserves AppKit's context-target focus ring.
    /// Blank rows and pending placeholders never get an empty menu shell.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard canShowContextMenuAtRow?(row) == true else { return nil }
        return super.menu(for: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleTrashShortcut(event) { return true }
        // Return must beat a default button; Command-O must beat Open Document.
        guard window?.firstResponder === self, selectedRow >= 0,
              let action = action(for: event) else {
            return super.performKeyEquivalent(with: event)
        }
        switch action {
        case .rename:
            onRenameRow?(selectedRow)
            return true
        case .activate:
            onActivateRow?(selectedRow)
            return true
        case .toggleDirectory, .moveToTrash:
            return super.performKeyEquivalent(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        if handleTrashShortcut(event) { return }
        guard selectedRow >= 0, let action = action(for: event) else {
            super.keyDown(with: event)
            return
        }
        switch action {
        case .rename:
            onRenameRow?(selectedRow)
        case .activate:
            onActivateRow?(selectedRow)
        case .toggleDirectory:
            guard canToggleDirectoryAtRow?(selectedRow) == true else {
                super.keyDown(with: event)
                return
            }
            onToggleDirectoryAtRow?(selectedRow)
        case .moveToTrash:
            super.keyDown(with: event)
        }
    }

    private func action(for event: NSEvent) -> ProjectNavigatorKeyAction? {
        ProjectNavigatorInteractionPolicy.keyboardAction(
            characters: event.charactersIgnoringModifiers ?? "",
            modifiers: ProjectNavigatorInteractionPolicy.Modifiers(event.modifierFlags),
            isEditing: isEditingDescendant
        )
    }

    private func handleTrashShortcut(_ event: NSEvent) -> Bool {
        guard ownsTreeFocus, window?.attachedSheet == nil, selectedRow >= 0, let onTrashRow,
              event.type == .keyDown, action(for: event) == .moveToTrash else { return false }
        if !event.isARepeat { onTrashRow(selectedRow) }
        return true
    }
}

extension ProjectNavigatorInteractionPolicy.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.shift) { insert(.shift) }
    }
}
