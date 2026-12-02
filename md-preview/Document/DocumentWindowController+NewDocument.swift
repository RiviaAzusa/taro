import Cocoa

extension DocumentWindowController {
    var isPendingNewDocument: Bool { pendingNewDocument != nil }

    func materializeAfterFirstEdit() {
        guard pendingNewDocument?.phase == .awaitingEdit,
              hasUnsavedEditorChanges, !isEditorCommitInFlight,
              mainSplit?.editorViewController.isComposing == false else { return }
        commitEdits()
    }

    func materializePendingDocument(
        _ body: String,
        stillCurrent: @escaping () -> Bool,
        completion: @escaping (Bool) -> Void
    ) {
        guard let workspace = pendingNewDocument?.workspaceRoot,
              pendingNewDocument?.beginMaterialization() == true else {
            completion(false)
            return
        }
        let folder = projectRootURL ?? workspace
        FolderWriteAccess.withAccess(to: folder, presenting: documentWindow, {
            // The permission sheet may outlive the editor process.
            guard stillCurrent() else { throw CocoaError(.userCancelled) }
            return try MarkdownFileNaming.createUniqueFile(in: folder,
                                                          base: MarkdownFileNaming.newFileBaseName,
                                                          contents: Data(body.utf8))
        }, then: { [weak self] url in
            guard let self else { completion(false); return }
            self.bindMaterializedFile(url, body: body)
            completion(true)
        }, cancel: { [weak self] in
            self?.pendingNewDocument?.materializationFailed()
            completion(false)
        })
    }

    private func bindMaterializedFile(_ url: URL, body: String) {
        pendingNewDocument = nil
        // Install the bytes before starting the watcher or checking the disk.
        reloadSession.diskMarkdown = body
        reloadSession.move(to: url)
        markdownDocument?.replaceContents(markdown: body, fileURL: url)
        documentWindow.title = MarkdownDocument.displayName(for: url)
        resetAutoSaveFeedback()
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        mainSplit?.openFileURLDidChange(url)
        refreshOpenWithItem()
        refreshOpenInLLMItem()
        refreshOpenActionsItem()
        updateEditToolbarItem()
        startWatching(url)
    }
}
