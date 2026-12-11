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
    /// can browse before pressing Return. Pointer clicks keep the highlight on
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

/// Outline view for the project file tree supporting Return/Enter activation
/// and Space directory toggling without interfering with inline rename fields.
@MainActor
final class NavigatorOutlineView: PersistentOutlineView {
    var isEditingRowLabel: (() -> Bool)?
    var onActivateRow: ((Int) -> Void)?
    var canToggleDirectoryAtRow: ((Int) -> Bool)?
    var onToggleDirectoryAtRow: ((Int) -> Void)?
    var onTrashRow: ((Int) -> Void)?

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

    private func isPlainReturnOrEnter(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty else { return false }
        guard let chars = event.charactersIgnoringModifiers else { return false }
        return chars == "\r" || chars == "\u{03}"
    }

    private func isPlainSpace(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty else { return false }
        return event.charactersIgnoringModifiers == " "
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleTrashShortcut(event) { return true }
        // Intercept Return ahead of default buttons (e.g. EmptyDocumentStateView)
        // when the outline itself owns first responder and has a selection.
        if window?.firstResponder === self,
           !isEditingDescendant,
           selectedRow >= 0,
           isPlainReturnOrEnter(event) {
            onActivateRow?(selectedRow)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if handleTrashShortcut(event) { return }
        guard !isEditingDescendant, selectedRow >= 0 else {
            super.keyDown(with: event)
            return
        }
        if isPlainReturnOrEnter(event) {
            onActivateRow?(selectedRow)
            return
        }
        if isPlainSpace(event), canToggleDirectoryAtRow?(selectedRow) == true {
            onToggleDirectoryAtRow?(selectedRow)
            return
        }
        super.keyDown(with: event)
    }

    private func handleTrashShortcut(_ event: NSEvent) -> Bool {
        guard ownsTreeFocus, window?.attachedSheet == nil, selectedRow >= 0, let onTrashRow,
              event.type == .keyDown,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
              event.charactersIgnoringModifiers == "\u{7f}" else { return false }
        if !event.isARepeat { onTrashRow(selectedRow) }
        return true
    }
}
