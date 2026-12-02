//
//  MarkdownDocumentController.swift
//  md-preview
//

import Cocoa
import UniformTypeIdentifiers

final class MarkdownDocumentController: NSDocumentController {
    static let recentDocumentsDidClear = Notification.Name("MarkdownDocumentController.recentDocumentsDidClear")

    override func clearRecentDocuments(_ sender: Any?) {
        super.clearRecentDocuments(sender)
        NotificationCenter.default.post(name: Self.recentDocumentsDidClear, object: self)
    }

    private static let markdownFileExtensions = ["md", "markdown", "mdown", "mdx", "txt"]

    override func beginOpenPanel(
        _ openPanel: NSOpenPanel,
        forTypes inTypes: [String]?
    ) async -> Int {
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = true
        openPanel.message = NSLocalizedString(
            "Choose a Markdown file or folder",
            comment: "Open panel prompt"
        )
        openPanel.allowedContentTypes = Self.markdownFileExtensions
            .compactMap { UTType(filenameExtension: $0) }
        return await super.beginOpenPanel(openPanel, forTypes: inTypes)
    }

    override func openDocument(
        withContentsOf url: URL,
        display displayDocument: Bool,
        completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void
    ) {
        let appDelegate = NSApp.delegate as? AppDelegate
        if url.isExistingDirectory, let appDelegate {
            appDelegate.openFolder(url)
            completionHandler(nil, false, nil)
            return
        }
        appDelegate?.documentOpenDidStart()

        super.openDocument(
            withContentsOf: url,
            display: displayDocument,
            completionHandler: completionHandler
        )
    }

    override func openUntitledDocumentAndDisplay(_ displayDocument: Bool) throws -> NSDocument {
        try openPendingDocument(display: displayDocument)
    }

    func openPendingDocument(
        in workspace: URL? = nil,
        display: Bool = true,
        asTabOf origin: DocumentWindowController? = nil
    ) throws -> NSDocument {
        let current = origin ?? (NSApp.delegate as? AppDelegate)?.activeDocumentWindowController
        guard let workspace = workspace ?? PendingNewDocument.workspaceRoot(
            current: current?.projectRootURL,
            favorite: FavoriteFolders.folderForEmptyApp,
            recentDocuments: recentDocumentURLs,
            recentFolders: RecentFolders.recorded
        ) ?? chooseWorkspace() else {
            throw CocoaError(.userCancelled)
        }
        let document = try super.openUntitledDocumentAndDisplay(false)
        guard let document = document as? MarkdownDocument else {
            document.close()
            throw CocoaError(.fileWriteUnknown)
        }
        document.newDocumentWorkspace = workspace
        document.newDocumentTabHost = origin?.documentWindow
        if display {
            document.makeWindowControllers()
            document.showWindows()
        }
        return document
    }

    private func chooseWorkspace() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = NSLocalizedString("Choose a workspace folder for the new document.",
                                          comment: "New document workspace picker")
        guard panel.runModal() == .OK, let folder = panel.url else { return nil }
        FolderWriteAccess.remember(folder)
        return folder
    }
}
