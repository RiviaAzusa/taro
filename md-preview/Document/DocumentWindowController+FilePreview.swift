import AppKit

extension DocumentWindowController {
    func previewFile(_ url: URL?) {
        guard let url else {
            guard mainSplit.isPreviewing else { return }
            previewEscape.stop()
            mainSplit.dismissPreview()
            if let previewToolbarVisible { documentWindow.toolbar?.isVisible = previewToolbarVisible }
            previewToolbarVisible = nil
            if let selected {
                documentWindow.title = selected.title
                selected.updateWindowSubtitle()
            }
            return
        }

        if !mainSplit.isPreviewing {
            previewToolbarVisible = documentWindow.toolbar?.isVisible
            previewEscape.start { [weak self] in
                guard let self, documentWindow.isKeyWindow, documentWindow.attachedSheet == nil,
                      !(documentWindow.firstResponder is NavigatorOutlineView),
                      !(documentWindow.firstResponder is NSTextView) else { return false }
                returnFromPreview()
                return true
            }
        }
        mainSplit.showPreview(url) { [weak self] in self?.returnFromPreview() }
        documentWindow.title = url.lastPathComponent
        documentWindow.subtitle = ""
        documentWindow.toolbar?.isVisible = false
    }

    private func returnFromPreview() {
        previewFile(nil)
        mainSplit.navigator.restoreDocumentSelection()
        selected?.panes.editorViewController.returnFromSidebar()
    }
}
