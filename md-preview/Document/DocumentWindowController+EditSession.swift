import Cocoa
import UniformTypeIdentifiers

extension DocumentWindowController {
    func connectEditor() {
        guard let split = mainSplit else { return }
        let editor = split.editorViewController
        editor.onContentChange = { [weak self] dirty in
            guard let self else { return }
            self.editorChangeRevision += 1
            self.hasUnsavedEditorChanges = dirty
            if dirty {
                self.stopAutoSaveTimer()
                self.startAutoSaveTimerIfNeeded()
            }
            self.scheduleInspectorRefresh()
        }
        editor.onModeChange = { [weak self] in self?.updateEditorModeUI() }
        editor.onSelectionChange = { [weak self] formatting, selection in
            self?.updateFormattingSelection(heading: formatting.heading ?? 0, commands: formatting.commands)
            self?.mainSplit?.updateInspectorSelection(selection)
        }
        split.onLiveMetadataNeedsRefresh = { [weak self] in self?.scheduleInspectorRefresh() }
    }

    func scheduleInspectorRefresh() {
        guard pendingInspectorRefresh == nil, let split = mainSplit, split.isInspectorVisible else { return }
        let work = DispatchWorkItem { [weak self, weak split] in
            guard let self, let split else { return }
            self.pendingInspectorRefresh = nil
            let version = split.editorViewController.docVersion
            let revision = self.editorChangeRevision
            let fileURL = self.currentFileURL
            split.editorViewController.fetchMarkdown { [weak self] markdown in
                guard let self, let markdown else { return }
                self.pendingInspectorComputation?.cancel()
                let work = DispatchWorkItem { @Sendable [weak self] in
                    let metadata = DocumentMetadata.make(url: fileURL, markdown: markdown)
                    DispatchQueue.main.async {
                        guard let self, self.editorChangeRevision == revision, self.currentFileURL == fileURL,
                              self.mainSplit?.editorViewController.docVersion == version else { return }
                        self.mainSplit?.applyLiveInspectorUpdate(metadata)
                    }
                }
                self.pendingInspectorComputation = work
                self.inspectorComputationQueue.async(execute: work)
            }
        }
        pendingInspectorRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.inspectorRefreshInterval, execute: work)
    }

    func requestEndEditing(completion: @escaping (Bool) -> Void) {
        guard !isResolvingDocumentExit else { completion(false); return }
        if isEditorCommitInFlight {
            pendingCommitCompletions.append { [weak self] success in
                guard let self, success else { completion(false); return }
                self.requestEndEditing(completion: completion)
            }
            return
        }
        guard let editor = mainSplit?.editorViewController, editor.hasLoadedDocument else {
            if hasUnsavedEditorChanges {
                isResolvingDocumentExit = true
                resolveDocumentExit(completion: completion)
            } else {
                completion(true)
            }
            return
        }
        isResolvingDocumentExit = true
        stopAutoSaveTimer()
        editor.fetchMarkdown { [weak self] text in
            guard let self else { completion(false); return }
            guard let text, let baseline = self.currentMarkdown else {
                self.finishDocumentExit(false, completion: completion)
                return
            }
            self.hasUnsavedEditorChanges = !text.utf8.elementsEqual(baseline.utf8)
            self.resolveDocumentExit(completion: completion)
        }
    }

    private func finishDocumentExit(_ success: Bool, completion: (Bool) -> Void) {
        isResolvingDocumentExit = false
        if hasUnsavedEditorChanges { startAutoSaveTimerIfNeeded() }
        completion(success)
    }

    private func resolveDocumentExit(completion: @escaping (Bool) -> Void) {
        let hadChanges = hasUnsavedEditorChanges
        resolveUnsavedEdits { [weak self] resolution in
            guard let self else { completion(false); return }
            switch resolution {
            case .save:
                self.commitEdits { [weak self] success in
                    guard let self else { completion(false); return }
                    if success, self.hasUnsavedEditorChanges {
                        self.resolveDocumentExit(completion: completion)
                    } else {
                        self.finishDocumentExit(success, completion: completion)
                    }
                }
            case .discard:
                if hadChanges, let baseline = self.currentMarkdown {
                    let latest: String
                    switch self.diskFileState(for: self.currentFileURL, expectedMarkdown: baseline) {
                    case .modified(let markdown): latest = markdown
                    default: latest = baseline
                    }
                    self.adoptExternalMarkdown(latest)
                }
                self.finishDocumentExit(true, completion: completion)
            case .cancel:
                self.finishDocumentExit(false, completion: completion)
            }
        }
    }

    func commitEdits(completion: ((Bool) -> Void)? = nil) {
        if let completion { pendingCommitCompletions.append(completion) }
        guard !isEditorCommitInFlight else {
            pendingEditorCommitRequested = true
            return
        }
        guard let editor = mainSplit?.editorViewController, editor.hasLoadedDocument else {
            finishEditorCommit(success: !hasUnsavedEditorChanges)
            return
        }
        isEditorCommitInFlight = true
        let version = editor.docVersion
        let revision = editorChangeRevision
        editor.fetchMarkdown { [weak self, weak editor] body in
            guard let self, let editor else { return }
            guard let body, version == editor.docVersion else {
                self.finishEditorCommit(success: false)
                return
            }
            let baseline = self.currentMarkdown
            if let baseline, body.utf8.elementsEqual(baseline.utf8), self.currentFileURL != nil {
                if self.editorChangeRevision == revision { self.hasUnsavedEditorChanges = false }
                if case .modified(let external) = self.diskFileState(for: self.currentFileURL, expectedMarkdown: baseline) {
                    self.reloadCleanDocument(external) { self.finishEditorCommit(success: $0) }
                } else {
                    self.finishEditorCommit(success: true)
                }
                return
            }
            let didSave: (EditedMarkdownSaveResult) -> Void = { [weak self, weak editor] result in
                guard let self else { return }
                guard let editor, editor.docVersion == version else {
                    self.finishEditorCommit(success: false)
                    return
                }
                switch result {
                case .saved:
                    self.updateDiskBaseline(body)
                    editor.markSaved(body, docVersion: version) { [weak self] applied in
                        if applied { self?.scheduleInspectorRefresh() }
                        self?.finishEditorCommit(success: applied)
                    }
                case .reloaded(let markdown):
                    self.adoptExternalMarkdown(markdown)
                    self.finishEditorCommit(success: true)
                case .cancelled:
                    self.finishEditorCommit(success: false)
                }
            }
            if self.currentFileURL == nil {
                self.saveUntitledMarkdown(body, completion: didSave)
            } else {
                self.saveEditedMarkdown(body, diskState: self.diskFileState(for: self.currentFileURL,
                                                                         expectedMarkdown: baseline), completion: didSave)
            }
        }
    }

    private func finishEditorCommit(success: Bool) {
        isEditorCommitInFlight = false
        if pendingEditorCommitRequested, success {
            pendingEditorCommitRequested = false
            isPerformingAutomaticSave = false
            commitEdits()
            return
        }
        pendingEditorCommitRequested = false
        if hasUnsavedEditorChanges { startAutoSaveTimerIfNeeded() }
        else { stopAutoSaveTimer() }
        let completions = pendingCommitCompletions
        pendingCommitCompletions.removeAll()
        completions.forEach { $0(success) }
    }

    private func updateDiskBaseline(_ markdown: String) {
        currentMarkdown = markdown
        if let url = currentFileURL { markdownDocument?.replaceContents(markdown: markdown, fileURL: url) }
        else { markdownDocument?.replaceContents(markdown: markdown) }
    }

    private func adoptExternalMarkdown(_ markdown: String) {
        updateDiskBaseline(markdown)
        hasUnsavedEditorChanges = false
        renderCurrentDocument(text: markdown, fileURL: currentFileURL, mode: editorMode)
    }

    func reloadCleanDocument(_ markdown: String, completion: @escaping (Bool) -> Void = { _ in }) {
        guard let url = currentFileURL, !hasUnsavedEditorChanges,
              let editor = mainSplit?.editorViewController, editor.hasLoadedDocument else { completion(false); return }
        editor.reloadDocument(markdown: markdown, fileURL: url) { [weak self] applied in
            guard let self, applied, self.currentFileURL == url else { completion(false); return }
            self.updateDiskBaseline(markdown)
            self.scheduleInspectorRefresh()
            self.refreshDocumentFind()
            completion(true)
        }
    }

    private func saveUntitledMarkdown(
        _ text: String,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Untitled.md"
        panel.message = NSLocalizedString(
            "Choose a name and location for the new Markdown file.",
            comment: "New Markdown file panel prompt"
        )
        panel.prompt = NSLocalizedString("Save", comment: "Untitled Markdown file save panel button")
        panel.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else {
                completion(.cancelled)
                return
            }
            guard self.write(text, to: url) else {
                completion(.cancelled)
                return
            }

            self.currentFileURL = url
            self.documentWindow.title = url.lastPathComponent
            self.markdownDocument?.replaceContents(markdown: text, fileURL: url)
            self.mainSplit?.openFileURLDidChange(url)
            self.resetAutoSaveFeedback()
            self.refreshOpenWithItem()
            self.refreshOpenInLLMItem()
            self.refreshOpenActionsItem()
            self.updateEditToolbarItem()
            self.startWatching(url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            completion(.saved)
        }
    }

    private func resolveUnsavedEdits(
        completion: @escaping (UnsavedEditResolution) -> Void
    ) {
        guard hasUnsavedEditorChanges || isEditorCommitInFlight else {
            completion(.discard)
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString(
            "Do you want to save your changes?",
            comment: "Unsaved changes alert title"
        )
        let fileName = currentFileURL?.lastPathComponent
            ?? NSLocalizedString("this document", comment: "Fallback document name in alerts")
        alert.informativeText = String(
            format: NSLocalizedString(
                "Your changes to %@ will be lost if you don’t save them.",
                comment: "Unsaved changes alert message"
            ),
            fileName
        )
        alert.addButton(withTitle: NSLocalizedString("Save", comment: "Alert button"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        alert.addButton(withTitle: NSLocalizedString("Don’t Save", comment: "Alert button"))
        alert.beginSheetModal(for: documentWindow) { response in
            switch response {
            case .alertFirstButtonReturn:
                completion(.save)
            case .alertThirdButtonReturn:
                completion(.discard)
            default:
                completion(.cancel)
            }
        }
    }

    func diskFileState(for url: URL?, expectedMarkdown: String?) -> DiskFileState {
        guard let url, let expectedMarkdown else { return .unreadable }
        do {
            let diskMarkdown = try MarkdownDocument.readMarkdown(from: url)
            return diskMarkdown.utf8.elementsEqual(expectedMarkdown.utf8) ? .unchanged : .modified(diskMarkdown)
        } catch {
            return FileManager.default.fileExists(atPath: url.path) ? .unreadable : .missing
        }
    }

    func saveEditedMarkdown(_ text: String,
                            diskState: DiskFileState,
                            completion: @escaping (EditedMarkdownSaveResult) -> Void) {
        guard let url = currentFileURL else {
            completion(.cancelled)
            return
        }
        if isPerformingAutomaticSave {
            guard case .unchanged = diskState else {
                completion(.cancelled)
                return
            }
        }
        switch diskState {
        case .unchanged:
            persistEditedMarkdown(text, to: url, completion: completion)
        case let .modified(externalMarkdown):
            presentExternalEditConflict(localMarkdown: text,
                                        externalMarkdown: externalMarkdown,
                                        fileURL: url,
                                        completion: completion)
        case .missing:
            presentUnavailableFileConflict(localMarkdown: text,
                                           fileURL: url,
                                           reason: NSLocalizedString(
                                               "The file was removed while it was open.",
                                               comment: "Unavailable file conflict reason"
                                           ),
                                           overwriteTitle: NSLocalizedString(
                                               "Recreate File",
                                               comment: "Unavailable file conflict button"
                                           ),
                                           completion: completion)
        case .unreadable:
            presentUnavailableFileConflict(localMarkdown: text,
                                           fileURL: url,
                                           reason: NSLocalizedString(
                                               "The file could not be read to verify that it is unchanged.",
                                               comment: "Unavailable file conflict reason"
                                           ),
                                           overwriteTitle: NSLocalizedString(
                                               "Save Anyway",
                                               comment: "Unavailable file conflict button"
                                           ),
                                           completion: completion)
        }
    }

    private func presentExternalEditConflict(
        localMarkdown: String,
        externalMarkdown: String,
        fileURL: URL,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString(
            "This document changed on disk",
            comment: "External edit conflict alert title"
        )
        alert.informativeText = String(
            format: NSLocalizedString(
                "Another app changed %@. Cancel keeps your changes unsaved. Choose which version to keep.",
                comment: "External edit conflict alert message"
            ),
            fileURL.lastPathComponent
        )
        alert.addButton(withTitle: NSLocalizedString("Keep My Changes", comment: "Conflict alert button"))
        alert.addButton(withTitle: NSLocalizedString("Reload from Disk", comment: "Conflict alert button"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        alert.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self,
                  self.currentFileURL?.standardizedFileURL == fileURL.standardizedFileURL else {
                completion(.cancelled)
                return
            }
            switch response {
            case .alertFirstButtonReturn:
                self.persistEditedMarkdown(localMarkdown, to: fileURL, completion: completion)
            case .alertSecondButtonReturn:
                // The sheet may remain open while another editor writes
                // again. Reload the latest bytes instead of the snapshot
                // captured when the conflict was first detected.
                if let latestMarkdown = try? MarkdownDocument.readMarkdown(from: fileURL) {
                    completion(.reloaded(latestMarkdown))
                } else {
                    completion(.reloaded(externalMarkdown))
                }
            default:
                completion(.cancelled)
            }
        }
    }

    private func presentUnavailableFileConflict(
        localMarkdown: String,
        fileURL: URL,
        reason: String,
        overwriteTitle: String,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString(
            "Unable to verify the document on disk",
            comment: "Unavailable file conflict alert title"
        )
        alert.informativeText = String(
            format: NSLocalizedString(
                "%@ Cancel keeps your changes unsaved.",
                comment: "Unavailable file conflict alert message"
            ),
            reason
        )
        alert.addButton(withTitle: overwriteTitle)
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        alert.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn,
                  self.currentFileURL?.standardizedFileURL == fileURL.standardizedFileURL else {
                completion(.cancelled)
                return
            }
            self.persistEditedMarkdown(localMarkdown, to: fileURL, completion: completion)
        }
    }

    private func persistEditedMarkdown(
        _ text: String,
        to url: URL,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        // Conflict and permission sheets can outlive a rename or navigation.
        // Never recreate the old path or apply its result to another document.
        guard currentFileURL?.standardizedFileURL == url.standardizedFileURL else {
            completion(.cancelled)
            return
        }
        if write(text, to: url) {
            completion(.saved)
            return
        }
        guard !isPerformingAutomaticSave else {
            completion(.cancelled)
            return
        }
        // Sandbox denied the write — the file came in through the read-only
        // filesystem exception (folder navigator) rather than a user-selected
        // grant. A save panel pointed at the same file converts the user's
        // confirmation into a read-write grant.
        let panel = NSSavePanel()
        panel.directoryURL = url.deletingLastPathComponent()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.message = NSLocalizedString(
            "Taro needs your permission to save this file.",
            comment: "Save panel permission message"
        )
        panel.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self, response == .OK, let chosen = panel.url,
                  self.currentFileURL?.standardizedFileURL == url.standardizedFileURL else {
                completion(.cancelled)
                return
            }
            let ok = self.write(text, to: chosen)
            if ok, chosen.standardizedFileURL != url.standardizedFileURL {
                // Saved under a different name — follow the new file.
                self.handleRename(to: chosen)
            }
            completion(ok ? .saved : .cancelled)
        }
    }

    private func write(_ text: String, to url: URL) -> Bool {
        // Atomic first (safe against partial writes); a file-scoped sandbox
        // grant can deny the temp-file rename, so fall back to in-place.
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            do {
                try text.write(to: url, atomically: false, encoding: .utf8)
                return true
            } catch {
                return false
            }
        }
    }
}
