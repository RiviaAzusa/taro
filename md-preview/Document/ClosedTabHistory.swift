import Foundation

/// Only the uninterrupted suffix of recent closes belongs to Undo.
/// The rest remains available through Reopen Closed Tab.
struct ClosedTabHistory<State> {
    struct Entry {
        let url: URL
        let index: Int
        let pinned: Bool
        let state: State
    }

    private var recent: [Entry] = []
    private var undoCount = 0
    private var redo: [UUID] = []
    private(set) var revision = 0

    var latest: Entry? { recent.last }
    var canUndo: Bool { undoCount > 0 }
    var redoSession: UUID? { redo.last }

    mutating func interrupt() {
        revision += 1
        undoCount = 0
        redo.removeAll()
    }

    mutating func closed(_ entry: Entry, redoing session: UUID? = nil) {
        if let session, session == redo.last { redo.removeLast() }
        else { redo.removeAll() }
        recent.append(entry)
        if recent.count > 30 { recent.removeFirst() }
        undoCount = min(recent.count, undoCount + 1)
        revision += 1
    }

    mutating func reopened(session: UUID, undo: Bool) {
        discardLatest()
        if undo { redo.append(session) }
        else { interrupt() }
    }

    mutating func discardLatest() {
        _ = recent.popLast()
        undoCount = max(0, undoCount - 1)
        revision += 1
    }

    mutating func navigated(to url: URL?) {
        interrupt()
        if let url { recent.removeAll { $0.url == url.standardizedFileURL } }
    }
}
