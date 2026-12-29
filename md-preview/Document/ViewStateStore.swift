import Foundation

nonisolated struct PersistedViewState: Codable, Equatable, Sendable {
    var version = 1
    var documents: [String: DocumentViewState] = [:]
    var openingModes: [String: String]?
    var workspaces: [String: WorkspaceViewState] = [:]
}

nonisolated struct DocumentViewState: Codable, Equatable, Sendable {
    var lastAccessedAt: TimeInterval = 0
    var scrollY: Double?
    var position: ReadingPosition?
    var codeWrapOverrides: [String: Bool]?
    var foldedHeadings: [String]?
    var collapsedHeadings: [String]?

    mutating func compact() -> Bool {
        if let y = scrollY, !y.isFinite || y < 20 { scrollY = nil }
        if scrollY == nil { position = nil }
        if codeWrapOverrides?.isEmpty == true { codeWrapOverrides = nil }
        if let headings = foldedHeadings {
            foldedHeadings = headings.isEmpty ? nil : Set(headings).sorted()
        }
        if let headings = collapsedHeadings {
            collapsedHeadings = headings.isEmpty ? nil : Set(headings).sorted()
        }
        return scrollY == nil && codeWrapOverrides == nil && collapsedHeadings == nil && foldedHeadings == nil
    }
}

nonisolated struct WorkspaceViewState: Codable, Equatable, Sendable {
    var lastAccessedAt: TimeInterval
    var expandedFolders: [String]
}

@MainActor
final class ViewStateStore {
    #if SWIFT_PACKAGE
    static let shared = ViewStateStore(fileURL: FileManager.default.temporaryDirectory
        .appending(path: UUID().uuidString).appending(path: "view-state.json"))
    #else
    static let shared = ViewStateStore(fileURL: URL.applicationSupportDirectory.appending(path: "Taro/view-state.json"))
    #endif

    private typealias Key = ViewStateDatabase.Key
    private typealias Value = ViewStateDatabase.Value
    private let databaseURL: URL
    private let reader: ViewStateDatabase?
    private let writer = DispatchQueue(label: "Taro.view-state", qos: .utility)
    private var changes: [Key: Value] = [:]
    private var pendingWrite: DispatchWorkItem?
    private var generation = 0

    init(fileURL: URL) {
        databaseURL = fileURL.deletingLastPathComponent().appending(path: "state.sqlite")
        do {
            let database = try ViewStateDatabase(url: databaseURL)
            try database.prepare(legacyURL: fileURL)
            reader = database
        } catch {
            reader = nil
            NSLog("Taro: could not open view state (%@)", String(describing: error))
        }
    }

    private func value(_ key: Key) -> Value? {
        if let change = changes[key] { return change }
        guard let reader else { return .deleted }
        return try? reader.read(key)
    }

    func resolveOpeningMode(for url: URL?, newlyCreated: Bool, fallback: () -> EditorMode) -> EditorMode {
        guard let url else { return .wysiwyg }
        if newlyCreated {
            setOpeningMode(nil, for: url)
            let mode = fallback()
            return mode == .readonly ? .wysiwyg : mode
        }
        return openingMode(for: url) ?? fallback()
    }

    func openingMode(for url: URL) -> EditorMode? {
        guard case .mode(let mode) = value(Key(.mode, url.persistedPath)) else { return nil }
        return EditorMode(rawValue: mode)
    }

    func setOpeningMode(_ mode: EditorMode?, for url: URL) {
        let key = Key(.mode, url.persistedPath)
        let next = mode.map { Value.mode($0.rawValue) } ?? .deleted
        guard let previous = value(key), previous != next else { return }
        changes[key] = next
        scheduleWrite()
    }

    func document(for url: URL) -> DocumentViewState? {
        guard case .document(let document) = value(Key(.document, url.persistedPath)) else { return nil }
        return document
    }

    func updateDocument(for url: URL, _ update: (inout DocumentViewState) -> Void) {
        let key = Key(.document, url.persistedPath)
        guard let previous = value(key) else { return }
        var document = DocumentViewState()
        if case .document(let saved) = previous { document = saved }
        update(&document)
        if document.compact() {
            guard previous != .deleted else { return }
            changes[key] = .deleted
        } else {
            guard previous != .document(document) else { return }
            document.lastAccessedAt = Date.timeIntervalSinceReferenceDate
            changes[key] = .document(document)
        }
        scheduleWrite()
    }

    func migrateDocument(from oldURL: URL, to newURL: URL) {
        let oldKey = oldURL.persistedPath
        let newKey = newURL.persistedPath
        guard oldKey != newKey else { return }
        if case .mode(let mode) = value(Key(.mode, oldKey)) {
            changes[Key(.mode, oldKey)] = .deleted
            changes[Key(.mode, newKey)] = .mode(mode)
            scheduleWrite()
        }
        guard case .document(var document) = value(Key(.document, oldKey)),
              let target = value(Key(.document, newKey)) else { return }
        if case .document(let destination) = target {
            if document.scrollY == nil {
                document.scrollY = destination.scrollY
                document.position = destination.position
            }
            document.codeWrapOverrides = document.codeWrapOverrides ?? destination.codeWrapOverrides
            document.foldedHeadings = document.foldedHeadings ?? destination.foldedHeadings
            document.collapsedHeadings = document.collapsedHeadings ?? destination.collapsedHeadings
        }
        document.lastAccessedAt = Date.timeIntervalSinceReferenceDate
        changes[Key(.document, oldKey)] = .deleted
        changes[Key(.document, newKey)] = .document(document)
        scheduleWrite()
    }

    func expandedFolders(for root: URL) -> [String] {
        guard case .workspace(let workspace) = value(Key(.workspace, root.persistedPath)) else { return [] }
        return workspace.expandedFolders
    }

    func clearExpandedFolders(for root: URL) {
        let key = Key(.workspace, root.persistedPath)
        guard case .workspace = value(key) else { return }
        changes[key] = .deleted
        scheduleWrite()
    }

    func setFolder(_ relativePath: String, expanded: Bool, for root: URL) {
        let key = Key(.workspace, root.persistedPath)
        guard let previous = value(key) else { return }
        var folders = Set<String>()
        if case .workspace(let workspace) = previous { folders = Set(workspace.expandedFolders) }
        let changed = expanded ? folders.insert(relativePath).inserted : folders.remove(relativePath) != nil
        guard changed else { return }
        changes[key] = folders.isEmpty ? .deleted : .workspace(WorkspaceViewState(
            lastAccessedAt: Date.timeIntervalSinceReferenceDate, expandedFolders: folders.sorted()))
        scheduleWrite()
    }

    private func scheduleWrite() {
        generation += 1
        pendingWrite?.cancel()
        let write = DispatchWorkItem { [weak self] in self?.write() }
        pendingWrite = write
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: write)
    }

    private func write() {
        pendingWrite = nil
        guard reader != nil, !changes.isEmpty else { return }
        writer.async { [weak self, databaseURL, changes, generation] in
            do {
                try ViewStateDatabase(url: databaseURL).save(changes)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.changes.removeAll()
                }
            } catch {
                NSLog("Taro: could not save view state (%@)", String(describing: error))
            }
        }
    }

    func flushSync() {
        pendingWrite?.cancel()
        pendingWrite = nil
        guard reader != nil, !changes.isEmpty else { return }
        do {
            try writer.sync { [databaseURL, changes] in
                try ViewStateDatabase(url: databaseURL).save(changes)
            }
            changes.removeAll()
        } catch {
            NSLog("Taro: could not flush view state (%@)", String(describing: error))
        }
    }
}
