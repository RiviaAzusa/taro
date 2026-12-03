import Foundation

nonisolated struct SidebarTrashItem {
    let originalURL: URL
    let projectRoot: URL?
    // Keep the system URL. It carries access to this item in the Trash.
    private let trashURL: NSURL?
    private let identity: FileIdentity

    static func moveToTrash(_ url: URL, projectRoot: URL?, redoing item: Self? = nil,
                            using trash: (URL, AutoreleasingUnsafeMutablePointer<NSURL?>) throws -> Void = {
                                try FileManager.default.trashItem(at: $0, resultingItemURL: $1)
                            }) throws -> Self {
        let identity = try FileIdentity(at: url)
        if let item, item.identity != identity { throw Failure.originalChanged }

        var trashURL: NSURL?
        try trash(url, &trashURL)
        return Self(originalURL: url, projectRoot: projectRoot, trashURL: trashURL, identity: identity)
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

/// Sidebar history survives closing the document tab that initiated a move.
/// A confirmation or folder access sheet can keep a single operation pending.
@MainActor
final class SidebarTrashHistory {
    static let shared = SidebarTrashHistory()

    enum Operation {
        case trash
        case undo
        case redo
    }

    private var undoItems: [SidebarTrashItem] = []
    private var redoItems: [SidebarTrashItem] = []
    private var operation: Operation?

    func canPerform(_ operation: Operation) -> Bool {
        guard self.operation == nil else { return false }
        switch operation {
        case .trash: return true
        case .undo: return !undoItems.isEmpty
        case .redo: return !redoItems.isEmpty
        }
    }

    func begin(_ operation: Operation) -> Bool {
        guard canPerform(operation) else { return false }
        self.operation = operation
        return true
    }

    var currentItem: SidebarTrashItem? {
        switch operation {
        case .undo: undoItems.last
        case .redo: redoItems.last
        default: nil
        }
    }

    func didTrash(_ item: SidebarTrashItem) {
        if operation == .redo { redoItems.removeLast() }
        else { redoItems.removeAll() }
        undoItems.append(item)
        operation = nil
    }

    func didRestore() {
        redoItems.append(undoItems.removeLast())
        operation = nil
    }

    func cancel() {
        operation = nil
    }
}
