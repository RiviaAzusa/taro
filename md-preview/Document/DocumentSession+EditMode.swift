import Cocoa

extension DocumentSession {
    var editorMode: EditorMode { panes.editorViewController.mode }
    var canChangeEditorMode: Bool { panes.editorViewController.hasLoadedDocument }
    var canFormatMarkdown: Bool { !host.mainSplit.isPreviewing && canChangeEditorMode && editorMode == .wysiwyg }
    var hasPendingEditorChanges: Bool {
        hasUnsavedEditorChanges || isEditorCommitInFlight || panes.editorViewController.recoveryCopy != nil
    }

    func formatMarkdown(_ command: String) {
        guard canFormatMarkdown else { return }
        if command == "link" {
            showLinkEditor()
        } else {
            panes.editorViewController.exec(command)
        }
    }

    func commitPendingEditsForTermination(completion: @escaping (Bool) -> Void) {
        requestEndEditing(completion: completion)
    }

    func updateEditorModeUI() {
        activeHost?.updateEditToolbarItem()
        if !canFormatMarkdown { linkPopover?.close() }
        if isSelected, shouldFocusEditor, canChangeEditorMode {
            shouldFocusEditor = false
            if !(documentWindow.firstResponder is NavigatorOutlineView) {
                panes.editorViewController.focusEditor()
            }
        }
    }

    var canRestoreDefaultMode: Bool {
        canChangeEditorMode && panes.editorViewController.hasModeOverride
    }

    func setEditorMode(_ mode: EditorMode?) {
        panes.editorViewController.selectMode(mode)
    }

    func toggleEditorSourceMode() {
        let editor = panes.editorViewController
        setEditorMode(editorMode.togglingSource(returningTo: editor.sourceEntryMode))
    }
}

extension DocumentWindowController {
    func makeEditItem(willBeInsertedIntoToolbar: Bool) -> NSToolbarItem {
        let item = EditorModeToolbarItem.make()
        if willBeInsertedIntoToolbar { editorModeItem = item }
        refreshModeControl(item)
        return item
    }

    func updateEditToolbarItem() {
        updateExportPDFItem()
        if let editorModeItem { refreshModeControl(editorModeItem) }
    }

    private func refreshModeControl(_ item: NSMenuToolbarItem) {
        EditorModeToolbarItem.update(item, mode: editorMode, enabled: canChangeEditorMode,
                                     target: self, action: #selector(selectEditorMode(_:)))
    }

    @objc func restoreDefaultMode(_ sender: NSMenuItem) {
        guard selected?.canRestoreDefaultMode == true else { return }
        selected?.setEditorMode(nil)
    }

    @objc func selectEditorMode(_ sender: NSMenuItem) {
        guard canChangeEditorMode, let raw = sender.representedObject as? String, let mode = EditorMode(rawValue: raw) else { return }
        selected?.setEditorMode(mode)
    }

}
