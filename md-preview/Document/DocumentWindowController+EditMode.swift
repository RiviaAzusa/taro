import Cocoa

extension DocumentWindowController {
    var mainSplit: MainSplitViewController? {
        documentWindow.contentViewController as? MainSplitViewController
    }

    var editorMode: EditorMode { mainSplit?.editorViewController.mode ?? .wysiwyg }
    var canChangeEditorMode: Bool { mainSplit?.editorViewController.hasLoadedDocument == true }
    var canFormatMarkdown: Bool { canChangeEditorMode && editorMode == .wysiwyg }
    var hasPendingEditorChanges: Bool { hasUnsavedEditorChanges || isEditorCommitInFlight }

    func formatMarkdown(_ command: String) {
        guard canFormatMarkdown else { return }
        if command == "link" {
            showLinkEditor()
        } else {
            mainSplit?.editorViewController.exec(command)
        }
    }

    func commitPendingEditsForTermination(completion: @escaping (Bool) -> Void) {
        requestEndEditing(completion: completion)
    }

    func makeEditItem(willBeInsertedIntoToolbar: Bool) -> NSToolbarItem {
        let label = NSLocalizedString("Editing Mode", comment: "Document mode toolbar item")
        let item = NSMenuToolbarItem(itemIdentifier: .editDocument)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.isBordered = true
        item.autovalidates = false
        let menu = NSMenu()
        for mode in EditorMode.allCases {
            let choice = NSMenuItem(title: mode.title, action: #selector(selectEditorMode(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = mode.rawValue
            menu.addItem(choice)
        }
        item.menu = menu
        if willBeInsertedIntoToolbar { editorModeItem = item }
        item.image = NSImage(systemSymbolName: editorMode.symbol, accessibilityDescription: label)
        item.isEnabled = canChangeEditorMode
        return item
    }

    func updateEditToolbarItem() {
        editorModeItem?.image = NSImage(systemSymbolName: editorMode.symbol, accessibilityDescription: editorMode.title)
        editorModeItem?.isEnabled = canChangeEditorMode
    }

    func updateEditorModeUI() {
        updateEditToolbarItem()
        if canFormatMarkdown {
            showEditAccessory()
            if let state = mainSplit?.editorViewController.formatting {
                updateFormattingSelection(heading: state.heading ?? 0, commands: state.commands)
            }
        } else {
            dismissEditChrome()
        }
        if shouldFocusEditor, canChangeEditorMode {
            shouldFocusEditor = false
            mainSplit?.editorViewController.focusEditor()
        }
        if lastKnownEditorMode != editorMode {
            lastKnownEditorMode = editorMode
            refreshDocumentFind()
        }
    }

    @objc func selectEditorMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = EditorMode(rawValue: raw) else { return }
        setEditorMode(mode)
    }

    func setEditorMode(_ mode: EditorMode) {
        mainSplit?.editorViewController.setMode(mode)
    }

    func toggleEditorSourceMode() {
        setEditorMode(editorMode == .source ? .wysiwyg : .source)
    }

    func focusEditorWhenReady() {
        if canChangeEditorMode { mainSplit?.editorViewController.focusEditor() }
        else { shouldFocusEditor = true }
    }
}
