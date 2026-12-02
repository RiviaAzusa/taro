import Cocoa

extension DocumentWindowController {
    func connectEditor() {
        guard let split = mainSplit else { return }
        let editor = split.editorViewController
        editor.onDirtyChange = { [weak self] dirty in
            guard let self else { return }
            self.hasUnsavedEditorChanges = dirty
            if dirty { self.startAutoSaveTimerIfNeeded() }
            else { self.recheckExternalChanges() }
        }
        editor.onCompositionChange = { [weak self] isComposing in
            if !isComposing {
                self?.resumeAutoSaveAfterComposition()
                self?.materializeAfterFirstEdit()
                self?.recheckExternalChanges()
            }
        }
        editor.onContentChange = { [weak self] dirty in
            guard let self else { return }
            self.editorChangeRevision += 1
            self.hasUnsavedEditorChanges = dirty
            if dirty {
                self.stopAutoSaveTimer()
                self.startAutoSaveTimerIfNeeded()
                self.materializeAfterFirstEdit()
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
        if isResolvingDocumentExit {
            pendingDocumentExitCompletions.append(completion)
            return
        }
        if reloadSession.isApplying {
            reloadSession.deferUntilReloadFinishes { [weak self] current in
                guard current, let self else { completion(false); return }
                self.requestEndEditing(completion: completion)
            }
            return
        }
        // A pending document uses this commit for both the permission sheet
        // and the first write. Wait through the save acknowledgment before closing.
        if isEditorCommitInFlight {
            pendingCommitCompletions.append { [weak self] outcome in
                guard let self, outcome == .saved else { completion(false); return }
                self.requestEndEditing(completion: completion)
            }
            return
        }
        guard let editor = mainSplit?.editorViewController, editor.hasLoadedDocument else {
            guard hasUnsavedEditorChanges else { completion(true); return }
            pendingDocumentExitCompletions.append(completion)
            isResolvingDocumentExit = true
            resolveDocumentExit()
            return
        }
        pendingDocumentExitCompletions.append(completion)
        isResolvingDocumentExit = true
        stopAutoSaveTimer()
        let revision = editorChangeRevision
        editor.fetchDirty { [weak self] dirty in
            guard let self else { return }
            guard let dirty else {
                self.finishDocumentExit(false)
                return
            }
            if self.editorChangeRevision == revision { self.hasUnsavedEditorChanges = dirty }
            self.resolveDocumentExit()
        }
    }

    private func finishDocumentExit(_ success: Bool) {
        isResolvingDocumentExit = false
        if hasUnsavedEditorChanges { startAutoSaveTimerIfNeeded() }
        let completions = pendingDocumentExitCompletions
        pendingDocumentExitCompletions.removeAll()
        completions.forEach { $0(success) }
        recheckExternalChanges()
    }

    private func resolveDocumentExit() {
        let hadChanges = hasUnsavedEditorChanges
        resolveUnsavedEdits { [weak self] resolution in
            guard let self else { return }
            switch resolution {
            case .save:
                self.commitEdits(resolvingDocumentExit: true) { [weak self] success in
                    guard let self else { return }
                    if success, self.hasUnsavedEditorChanges {
                        self.resolveDocumentExit()
                    } else {
                        self.finishDocumentExit(success)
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
                self.finishDocumentExit(true)
            case .cancel:
                self.finishDocumentExit(false)
            }
        }
    }

    func commitEdits(resolvingDocumentExit: Bool = false, completion: ((Bool) -> Void)? = nil) {
        commitEditorChanges(resolvingDocumentExit: resolvingDocumentExit,
                            completion: completion.map { callback in { callback($0 == .saved) } })
    }

    func commitEditorChanges(resolvingDocumentExit: Bool = false,
                             completion: ((EditorCommitOutcome) -> Void)? = nil) {
        guard !isResolvingDocumentExit || resolvingDocumentExit else { completion?(.failed); return }
        if reloadSession.isApplying {
            reloadSession.deferUntilReloadFinishes { [weak self] current in
                guard current, let self else { completion?(.failed); return }
                self.commitEditorChanges(resolvingDocumentExit: resolvingDocumentExit, completion: completion)
            }
            return
        }
        if let completion { pendingCommitCompletions.append(completion) }
        guard !isEditorCommitInFlight else {
            pendingEditorCommitRequested = true
            return
        }
        guard let editor = mainSplit?.editorViewController, editor.hasLoadedDocument else {
            finishEditorCommit(hasUnsavedEditorChanges ? .failed : .saved)
            return
        }
        isEditorCommitInFlight = true
        let generation = reloadSession.generation
        let version = editor.docVersion
        editor.fetchMarkdownSnapshot { [weak self, weak editor] snapshot in
            guard let self, let editor, self.reloadSession.generation == generation else { return }
            guard version == editor.docVersion else {
                self.finishEditorCommit(.failed)
                return
            }
            let body: String
            switch snapshot {
            case .ready(let markdown):
                body = markdown
            case .composing:
                self.finishEditorCommit(.deferredForComposition)
                return
            case .unavailable:
                self.finishEditorCommit(.failed)
                return
            }
            let baseline = self.currentMarkdown
            if let baseline, body.utf8.elementsEqual(baseline.utf8), self.currentFileURL != nil {
                self.requestExternalRecheck()
                editor.markSaved(body) { [weak self] applied in
                    guard let self, self.reloadSession.generation == generation else { return }
                    if applied { self.saveFeedback.autoSaveFeedback = .none }
                    self.finishEditorCommit(applied ? .saved : .failed)
                }
                return
            }
            let didSave: (EditedMarkdownSaveResult) -> Void = { [weak self, weak editor] result in
                guard let self, self.reloadSession.generation == generation else { return }
                switch result {
                case .saved:
                    self.updateDiskBaseline(body)
                    self.saveFeedback.recordSave()
                    self.requestExternalRecheck()
                    guard let editor else { self.finishEditorCommit(.saved); return }
                    editor.markSaved(body) { [weak self] applied in
                        guard let self, self.reloadSession.generation == generation else { return }
                        if applied { self.scheduleInspectorRefresh() }
                        self.finishEditorCommit(applied ? .saved : .failed)
                    }
                case .reloaded(let markdown):
                    self.adoptExternalMarkdown(markdown)
                    self.finishEditorCommit(.saved)
                case .cancelled:
                    self.finishEditorCommit(.failed)
                }
            }
            if self.isPendingNewDocument {
                self.materializePendingDocument(body, stillCurrent: { [weak self, weak editor] in
                    self?.reloadSession.generation == generation && editor?.docVersion == version
                }, completion: { saved in
                    didSave(saved ? .saved : .cancelled)
                })
            } else if self.currentFileURL != nil {
                self.saveEditedMarkdown(body, diskState: self.diskFileState(for: self.currentFileURL,
                                                                         expectedMarkdown: baseline), completion: didSave)
            } else {
                self.finishEditorCommit(.failed)
            }
        }
    }

    private func finishEditorCommit(_ outcome: EditorCommitOutcome) {
        isEditorCommitInFlight = false
        if pendingEditorCommitRequested, outcome == .saved || isPerformingAutomaticSave {
            pendingEditorCommitRequested = false
            isPerformingAutomaticSave = false
            commitEditorChanges()
            return
        }
        pendingEditorCommitRequested = false
        if hasUnsavedEditorChanges { startAutoSaveTimerIfNeeded() }
        else { stopAutoSaveTimer() }
        let completions = pendingCommitCompletions
        pendingCommitCompletions.removeAll()
        completions.forEach { $0(outcome) }
        recheckExternalChanges()
    }

    func updateDiskBaseline(_ markdown: String) {
        reloadSession.diskMarkdown = markdown
        if let url = currentFileURL { markdownDocument?.replaceContents(markdown: markdown, fileURL: url) }
        else { markdownDocument?.replaceContents(markdown: markdown) }
    }

    private func adoptExternalMarkdown(_ markdown: String) {
        updateDiskBaseline(markdown)
        saveFeedback.reset()
        hasUnsavedEditorChanges = false
        renderCurrentDocument(text: markdown, fileURL: currentFileURL, mode: editorMode)
        requestExternalRecheck()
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
            persistEditedMarkdown(text, to: url, expectedMarkdown: currentMarkdown, completion: completion)
        case .modified:
            presentExternalEditConflict(localMarkdown: text,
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
                    completion(.cancelled)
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
        expectedMarkdown: String? = nil,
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
            if chosen.standardizedFileURL == url, let expectedMarkdown {
                let latest = self.diskFileState(for: url, expectedMarkdown: expectedMarkdown)
                switch latest {
                case .unchanged:
                    break
                case .modified, .missing, .unreadable:
                    self.saveEditedMarkdown(text, diskState: latest, completion: completion)
                    return
                }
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
        let bytes = Data(text.utf8)
        do {
            try bytes.write(to: url, options: .atomic)
            return true
        } catch {
            do {
                try bytes.write(to: url)
                return true
            } catch {
                return false
            }
        }
    }
}
