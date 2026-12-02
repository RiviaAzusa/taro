//
//  MarkdownDocument.swift
//  md-preview
//

import Cocoa
import Synchronization

final class MarkdownDocument: NSDocument {

    private nonisolated let markdownStorage = Mutex("")
    private nonisolated let folderStorage = Mutex<URL?>(nil)

    var markdown: String {
        markdownStorage.withLock { $0 }
    }

    private var folderURL: URL? {
        folderStorage.withLock { $0 }
    }

    var newDocumentWorkspace: URL?
    weak var newDocumentTabHost: NSWindow?

    override init() {
        super.init()
        hasUndoManager = false
    }

    override nonisolated class var autosavesInPlace: Bool {
        false
    }

    override var isDocumentEdited: Bool {
        false
    }

    override var allowsDocumentSharing: Bool {
        guard let fileURL else { return false }
        return !fileURL.isExistingDirectory
    }

    override func makeWindowControllers() {
        let signpost = LaunchSignposts.begin("makeWindowController")
        defer { LaunchSignposts.end(signpost) }
        let controller = DocumentWindowController()
        addWindowController(controller)
        if let workspace = folderURL ?? (fileURL == nil ? newDocumentWorkspace : nil) {
            controller.pendingNewDocument = PendingNewDocument(workspaceRoot: workspace)
            controller.display(markdown: "", fileURL: nil, tabHost: newDocumentTabHost)
        } else {
            controller.display(markdown: markdown, fileURL: fileURL)
        }
    }

    override nonisolated func read(from url: URL, ofType typeName: String) throws {
        if url.isExistingDirectory {
            folderStorage.withLock { $0 = url.standardizedFileURL }
            markdownStorage.withLock { $0 = "" }
            return
        }

        let data = try Data(contentsOf: url)
        try read(from: data, ofType: typeName)
    }

    nonisolated static func readMarkdown(from url: URL) throws -> String {
        try decodeMarkdown(Data(contentsOf: url))
    }

    private nonisolated static func decodeMarkdown(_ data: Data) throws -> String {
        // The UTF-8 BOM belongs to the document bytes.
        guard let text = String(validating: data, as: UTF8.self) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text
    }

    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        let text = try Self.decodeMarkdown(data)
        folderStorage.withLock { $0 = nil }
        markdownStorage.withLock { $0 = text }
    }

    override nonisolated func data(ofType typeName: String) throws -> Data {
        throw CocoaError(.fileWriteNoPermission)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        // Saving goes through the edit session, never through NSDocument.
        case #selector(save(_:)):
            return false
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    func replaceContents(markdown: String, fileURL: URL) {
        markdownStorage.withLock { $0 = markdown }
        replaceFileURL(fileURL)
    }

    func replaceContents(markdown: String) {
        markdownStorage.withLock { $0 = markdown }
        updateChangeCount(.changeCleared)
    }

    static func displayName(for fileURL: URL?) -> String {
        fileURL?.lastPathComponent
            ?? NSLocalizedString("Untitled", comment: "Window title when no document is open")
    }

    func replaceFileURL(_ fileURL: URL) {
        folderStorage.withLock { $0 = nil }
        self.fileURL = fileURL
        updateChangeCount(.changeCleared)
    }
}
