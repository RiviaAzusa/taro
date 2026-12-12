import Foundation

nonisolated struct PendingDocumentPlaceholder: Equatable {
    let id: UUID
    let workspaceRoot: URL
    let name: String

    var url: URL { workspaceRoot.appendingPathComponent(name) }
}

/// Shares unwritten documents' filename reservations across windows.
@MainActor
final class PendingDocumentStore: NSObject {
    static let shared = PendingDocumentStore()
    static let didChangeNotification = Notification.Name("PendingDocumentStore.didChange")
    static let workspaceRootKey = "workspaceRoot"

    private var entries: [PendingDocumentPlaceholder] = []

    @discardableResult
    func register(id: UUID, workspaceRoot: URL,
                  base: String = MarkdownFileNaming.newFileBaseName) -> PendingDocumentPlaceholder {
        if let existing = placeholder(id) { return existing }
        let root = workspaceRoot.standardizedFileURL
        let taken = Set(entries.filter { $0.workspaceRoot == root }.map(\.name))
        let placeholder = PendingDocumentPlaceholder(
            id: id, workspaceRoot: root,
            name: MarkdownFileNaming.availableFileName(in: root, base: base, reserved: taken))
        entries.append(placeholder)
        notifyChange(in: root)
        return placeholder
    }

    func placeholder(_ id: UUID) -> PendingDocumentPlaceholder? {
        entries.first { $0.id == id }
    }

    func name(for id: UUID) -> String? { placeholder(id)?.name }

    func rename(_ id: UUID, to name: String) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              !name.contains("/"), !name.contains(":"), name.count > 3, name.hasSuffix(".md") else { return false }
        let root = entries[index].workspaceRoot
        guard !entries.contains(where: { $0.workspaceRoot == root && $0.id != id && $0.name == name }),
              !FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) else { return false }
        entries[index] = PendingDocumentPlaceholder(id: id, workspaceRoot: root, name: name)
        notifyChange(in: root)
        return true
    }

    func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: index)
        notifyChange(in: entry.workspaceRoot)
    }

    func placeholders(in workspaceRoot: URL) -> [PendingDocumentPlaceholder] {
        let root = workspaceRoot.standardizedFileURL
        return entries
            .filter { $0.workspaceRoot == root }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func notifyChange(in root: URL) {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self,
                                        userInfo: [Self.workspaceRootKey: root])
    }
}
