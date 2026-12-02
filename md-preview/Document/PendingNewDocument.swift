import Foundation

nonisolated struct PendingNewDocument {
    enum Phase: Equatable {
        case awaitingEdit
        case materializing
        case needsRetry
    }

    let id = UUID()
    let workspaceRoot: URL
    private(set) var phase = Phase.awaitingEdit

    mutating func beginMaterialization() -> Bool {
        guard phase != .materializing else { return false }
        phase = .materializing
        return true
    }

    mutating func materializationFailed() {
        phase = .needsRetry
    }

    static func workspaceRoot(
        current: URL?,
        favorite: URL?,
        recentDocuments: [URL],
        recentFolders: [URL]
    ) -> URL? {
        let candidates = [current, favorite].compactMap { $0 }
            + recentDocuments.map { $0.deletingLastPathComponent() }
            + recentFolders
        return candidates.first(where: \.isExistingDirectory)?.standardizedFileURL
    }
}
