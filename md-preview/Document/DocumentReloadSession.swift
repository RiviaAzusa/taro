import Foundation

nonisolated enum EditorReloadResult: String, Decodable {
    case applied, dirty, composing
    case versionMismatch = "version-mismatch"
    case notReady = "not-ready"
}

/// One open document's disk baseline and serialized read/reload pipeline.
nonisolated struct DocumentReloadSession {
    struct Read: Equatable, Sendable {
        let generation: UUID
        let fileURL: URL
        let sequence: Int
    }

    private enum Phase {
        case reading(Read)
        case applying(Read)
    }

    let generation = UUID()
    private(set) var fileURL: URL?
    var diskMarkdown: String?
    private var sequence = 0
    private var pendingRead = false
    private var retryWhenClean = false
    private var phase: Phase?
    private var reloadCompletions: [@MainActor (Bool) -> Void] = []

    init(fileURL: URL? = nil, diskMarkdown: String? = nil) {
        self.fileURL = fileURL?.standardizedFileURL
        self.diskMarkdown = diskMarkdown
    }

    var hasPendingRead: Bool { pendingRead }

    var isApplying: Bool {
        if case .applying = phase { return true }
        return false
    }

    mutating func deferUntilReloadFinishes(_ completion: @escaping @MainActor (Bool) -> Void) {
        reloadCompletions.append(completion)
    }

    mutating func takeReloadCompletions() -> [@MainActor (Bool) -> Void] {
        let completions = reloadCompletions
        reloadCompletions.removeAll()
        return completions
    }

    mutating func replace(with session: Self) -> [@MainActor (Bool) -> Void] {
        let completions = reloadCompletions
        self = session
        return completions
    }

    mutating func move(to url: URL) {
        fileURL = url.standardizedFileURL
        requestRecheck()
    }

    mutating func requestRecheck() {
        sequence += 1
        pendingRead = true
    }

    mutating func beginRead(canApply: Bool) -> Read? {
        guard let fileURL, diskMarkdown != nil, phase == nil,
              pendingRead || (retryWhenClean && canApply) else { return nil }
        sequence += 1
        let read = Read(generation: generation, fileURL: fileURL, sequence: sequence)
        pendingRead = false
        retryWhenClean = false
        phase = .reading(read)
        return read
    }

    mutating func receiveDiskMarkdown(_ markdown: String?, for read: Read, canApply: Bool) -> String? {
        guard case .reading(let active) = phase, active == read else { return nil }
        phase = nil
        guard read.sequence == sequence, read.fileURL == fileURL,
              let markdown, let diskMarkdown,
              !markdown.utf8.elementsEqual(diskMarkdown.utf8) else { return nil }
        guard canApply else {
            retryWhenClean = true
            return nil
        }
        phase = .applying(read)
        return markdown
    }

    @discardableResult
    mutating func finishReload(_ read: Read, result: EditorReloadResult, markdown: String) -> Bool {
        guard case .applying(let active) = phase, active == read else { return false }
        phase = nil
        if result == .applied {
            // A rename can move the same document while JS acknowledges the reload.
            // Record the bytes that reached the model, then check the new path.
            diskMarkdown = markdown
            // Verify again after acknowledgment, including writes still pending in the watcher.
            pendingRead = true
        } else {
            retryWhenClean = true
        }
        return true
    }
}
