//
//  DocumentWindowController+Autosave.swift
//  md-preview
//
//  Automatic saving of edited documents.
//

import Cocoa

extension DocumentWindowController {
    // MARK: - Autosave

    func applyAutoSaveIntervalSetting() {
        updateWindowSubtitle()
        stopAutoSaveTimer()
        startAutoSaveTimerIfNeeded()
    }

    func startAutoSaveTimerIfNeeded() {
        guard autoSaveTimer == nil,
              !isResolvingDocumentExit,
              currentFileURL != nil,
              hasUnsavedEditorChanges,
              let interval = AutoSaveSetting.interval else { return }
        guard !autoSaveSession.deferIfComposing(mainSplit?.editorViewController.isComposing == true) else { return }
        let timerID = UUID()
        autoSaveTimerID = timerID
        autoSaveTimer = Timer.scheduledTimer(
            withTimeInterval: interval,
            repeats: false
        ) { [weak self, timerID] _ in
            Task { @MainActor [weak self] in
                guard let self, self.autoSaveTimerID == timerID else { return }
                self.autoSaveTimer = nil
                self.autoSaveTimerID = nil
                self.performAutomaticSave()
            }
        }
    }

    func stopAutoSaveTimer() {
        autoSaveTimer?.invalidate()
        autoSaveTimer = nil
        autoSaveTimerID = nil
    }

    private func performAutomaticSave() {
        guard hasUnsavedEditorChanges,
              !isEditorCommitInFlight,
              !isResolvingDocumentExit,
              currentFileURL != nil else { return }
        guard !autoSaveSession.deferIfComposing(mainSplit?.editorViewController.isComposing == true) else { return }

        let generation = reloadSession.generation
        isPerformingAutomaticSave = true
        commitEditorChanges { [weak self] outcome in
            guard let self else { return }
            self.isPerformingAutomaticSave = false
            guard self.reloadSession.generation == generation else { return }
            if self.autoSaveSession.shouldReportFailure(outcome,
                    isComposing: self.mainSplit?.editorViewController.isComposing == true) {
                self.autoSaveFeedback = .failed
            }
        }
    }

    func resumeAutoSaveAfterComposition() {
        if autoSaveSession.compositionDidEnd() { startAutoSaveTimerIfNeeded() }
    }

    func resetAutoSaveFeedback() {
        autoSaveFeedback = .none
    }

    func updateWindowSubtitle() {
        documentWindow.subtitle = windowSubtitle
    }

    private var windowSubtitle: String {
        if case .failed = autoSaveFeedback {
            return NSLocalizedString(
                "Auto-save failed", comment: "Window subtitle after an automatic save failure")
        }
        if isPendingNewDocument, !hasUnsavedEditorChanges {
            return NSLocalizedString(
                "Not saved yet", comment: "Window subtitle for a new document not yet written to disk")
        }
        guard hasUnsavedEditorChanges else { return "" }
        if AutoSaveSetting.interval == nil {
            return NSLocalizedString(
                "Edited · Auto-save off", comment: "Window subtitle for unsaved changes while automatic saving is off")
        }
        return NSLocalizedString("Edited", comment: "Window subtitle for unsaved changes")
    }
}
