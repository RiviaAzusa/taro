import Cocoa
import Quartz

@MainActor
protocol WorkspaceExternalFileActionHandling: AnyObject {
    func open(withDefaultApplication url: URL) -> Bool
    func quickLook(_ url: URL) -> Bool
    func closeQuickLook()
}

/// System integration for files Taro does not load into a document session.
@MainActor
final class WorkspaceExternalFileActions: NSObject, WorkspaceExternalFileActionHandling {
    private var previewURL: URL?

    func open(withDefaultApplication url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    func quickLook(_ url: URL) -> Bool {
        guard let panel = QLPreviewPanel.shared() else { return false }
        previewURL = url
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    func closeQuickLook() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared() else {
            previewURL = nil
            return
        }
        guard panel.dataSource === self else {
            previewURL = nil
            return
        }
        panel.orderOut(nil)
        panel.dataSource = nil
        previewURL = nil
    }
}

extension WorkspaceExternalFileActions: @MainActor QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard index == 0, let previewURL else { return nil }
        return previewURL as NSURL
    }
}
