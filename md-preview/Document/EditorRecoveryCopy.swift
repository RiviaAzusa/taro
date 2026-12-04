import Foundation

struct EditorRecoveryCopy {
    let markdown: String

    init?(lastReceivedDraft: String?, isEditorLoaded: Bool, recoveryFailed: Bool) {
        guard !isEditorLoaded, recoveryFailed, let lastReceivedDraft else { return nil }
        markdown = lastReceivedDraft
    }

    func export(to url: URL, originalURL: URL?, presenter: NSFilePresenter? = nil) -> DocumentFileWriter.Result {
        DocumentFileWriter().commit(markdown, to: url, expecting: .savePanelDestination,
                                    presenter: presenter, excluding: originalURL)
    }
}
