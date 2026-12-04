import AppKit

nonisolated struct SidebarTrashItem {
    let originalURL: URL
    // Keep the system URL. It carries access to this item in the Trash.
    private let trashURL: NSURL?
    private let identity: FileIdentity

    var canPutBack: Bool { trashURL != nil }

    static func moveToTrash(_ url: URL, redoing item: Self? = nil,
                            using trash: (URL, AutoreleasingUnsafeMutablePointer<NSURL?>) throws -> Void = {
                                try FileManager.default.trashItem(at: $0, resultingItemURL: $1)
                            }) throws -> Self {
        let identity = try FileIdentity(at: url)
        if let item, item.identity != identity { throw Failure.originalChanged }

        var trashURL: NSURL?
        try trash(url, &trashURL)
        return Self(originalURL: url, trashURL: trashURL, identity: identity)
    }

    func putBack() throws {
        guard let trashURL else { throw Failure.missingFromTrash }
        let source = trashURL as URL
        do {
            guard try FileIdentity(at: source) == identity else { throw Failure.missingFromTrash }
            try FileManager.default.moveItem(at: source, to: originalURL)
        } catch let error as CocoaError {
            switch error.code {
            case .fileWriteFileExists:
                throw Failure.originalOccupied
            case .fileNoSuchFile, .fileReadNoSuchFile:
                guard (try? FileIdentity(at: source)) == identity else { throw Failure.missingFromTrash }
                throw error
            default:
                throw error
            }
        }
    }

    enum Failure: LocalizedError {
        case missingFromTrash
        case originalOccupied
        case originalChanged

        var errorDescription: String? {
            switch self {
            case .missingFromTrash:
                NSLocalizedString("The original item is no longer in the Trash.", comment: "Put Back failure")
            case .originalOccupied:
                NSLocalizedString("An item with the same name already exists in the original folder.",
                                  comment: "Put Back failure")
            case .originalChanged:
                NSLocalizedString("The item at the original location has been replaced.", comment: "Trash redo failure")
            }
        }
    }

    private struct FileIdentity: Equatable {
        let volume: UInt64?
        let inode: UInt64?
        let creationDate: Date?

        init(at url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            volume = (attributes[.systemNumber] as? NSNumber)?.uint64Value
            inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
            creationDate = attributes[.creationDate] as? Date
        }
    }
}

@MainActor
final class SidebarTrashHistories {
    static let shared = SidebarTrashHistories()

    private var histories: [String: SidebarTrashHistory] = [:]
    /// Paths of the retained histories, least recently used first.
    private var recency: [String] = []
    private let limit: Int

    init(limit: Int = 20) {
        self.limit = limit
    }

    /// The history already kept for `root`, without making one. Read-only
    /// queries use this so browsing and menu validation leave no state.
    func existingHistory(for root: URL) -> SidebarTrashHistory? {
        histories[Self.path(of: root)]
    }

    /// The history shared by the tabs showing `root`, made on first use.
    /// Only a real trash operation should ask for one.
    func history(for root: URL) -> SidebarTrashHistory {
        let path = Self.path(of: root)
        let history = histories[path] ?? SidebarTrashHistory()
        histories[path] = history
        touch(path)
        evictLeastRecentlyUsed(keeping: path)
        return history
    }

    /// Starts `operation` on the history `root` already has, and makes that
    /// workspace the most recent one. Undo and redo allocate nothing: a
    /// project that never trashed an item has no stack to work on.
    func begin(
        _ operation: SidebarTrashHistory.Operation,
        for root: URL,
        in window: NSWindow
    ) -> (history: SidebarTrashHistory, id: UUID)? {
        let path = Self.path(of: root)
        guard let history = histories[path], let id = history.begin(operation, in: window) else { return nil }
        touch(path)
        return (history, id)
    }

    /// Whether `root` can perform `operation`. A project that never recorded
    /// one can still move items to the Trash.
    func canPerform(_ operation: SidebarTrashHistory.Operation, for root: URL) -> Bool {
        guard let history = existingHistory(for: root) else { return operation == .trash }
        return history.canPerform(operation)
    }

    private static func path(of root: URL) -> String {
        root.standardizedFileURL.path
    }

    private func touch(_ path: String) {
        recency.removeAll { $0 == path }
        recency.append(path)
    }

    /// Bounds the projects kept in memory. The workspace just asked for and
    /// any history whose sheet is still open belong to a window and stay.
    private func evictLeastRecentlyUsed(keeping current: String) {
        let order = recency
        for path in order where histories.count > limit {
            guard path != current, histories[path]?.isIdle == true else { continue }
            histories[path] = nil
            recency.removeAll { $0 == path }
        }
    }
}

/// Tabs browsing the same project share history. Only the window that began
/// an operation can finish it, including after a permission sheet.
@MainActor
final class SidebarTrashHistory: NSObject {
    enum Operation {
        case trash
        case undo
        case redo
    }

    private var undoItems: [SidebarTrashItem] = []
    private var redoItems: [SidebarTrashItem] = []
    private var pending: (operation: Operation, id: UUID)?
    private weak var operationWindow: NSWindow?
    private static let limit = 50

    /// No operation is waiting on a window, so the history can be released
    /// when its project is no longer among the retained ones.
    var isIdle: Bool { pending == nil }

    func canPerform(_ operation: Operation) -> Bool {
        if operationWindow == nil, let id = pending?.id { cancel(id) }
        guard pending == nil else { return false }
        switch operation {
        case .trash: return true
        case .undo: return !undoItems.isEmpty
        case .redo: return !redoItems.isEmpty
        }
    }

    func begin(_ operation: Operation, in window: NSWindow) -> UUID? {
        guard window.attachedSheet == nil, canPerform(operation) else { return nil }
        let id = UUID()
        pending = (operation, id)
        operationWindow = window
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: window)
        return id
    }

    func currentItem(for id: UUID) -> SidebarTrashItem? {
        guard isCurrent(id) else { return nil }
        return switch pending?.operation {
        case .undo: undoItems.last
        case .redo: redoItems.last
        default: nil
        }
    }

    func isCurrent(_ id: UUID) -> Bool {
        pending?.id == id
    }

    func didTrash(_ item: SidebarTrashItem, for id: UUID) {
        guard isCurrent(id) else { return }
        if pending?.operation == .redo { redoItems.removeLast() }
        else { redoItems.removeAll() }
        if item.canPutBack {
            undoItems.append(item)
            if undoItems.count > Self.limit { undoItems.removeFirst() }
        }
        cancel(id)
    }

    func didRestore(_ id: UUID) {
        guard isCurrent(id), pending?.operation == .undo else { return }
        redoItems.append(undoItems.removeLast())
        cancel(id)
    }

    func discardFailedItem(_ id: UUID, error: Error) {
        guard isCurrent(id), error is SidebarTrashItem.Failure else { return }
        switch pending?.operation {
        case .undo: undoItems.removeLast()
        case .redo: redoItems.removeLast()
        default: return
        }
        cancel(id)
    }

    func cancel(_ id: UUID) {
        guard isCurrent(id) else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: operationWindow)
        pending = nil
        operationWindow = nil
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === operationWindow,
              let id = pending?.id else { return }
        cancel(id)
        if let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .cancel)
        }
    }
}
