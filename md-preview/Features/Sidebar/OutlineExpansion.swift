import Foundation

@MainActor
final class OutlineExpansion {
    private(set) var isRestoring = false
    private var requestedItem: AnyObject?

    func shouldRecord(_ item: AnyObject? = nil, filtered: Bool = false) -> Bool {
        !isRestoring && !filtered && (requestedItem == nil || requestedItem === item)
    }

    func changing(_ item: AnyObject?, _ update: () -> Void) {
        let previous = requestedItem
        requestedItem = previous ?? item
        defer { requestedItem = previous }
        update()
    }

    func restore<Result>(_ update: () -> Result) -> Result {
        let wasRestoring = isRestoring
        isRestoring = true
        defer { isRestoring = wasRestoring }
        return update()
    }
}

nonisolated enum WorkspaceFolderPath {
    static func relative(_ folder: URL, to root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let path = folder.standardizedFileURL.path
        guard path != rootPath, folder.isDescendantOrSame(of: root) else { return nil }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return String(path.dropFirst(prefix.count))
    }

    static func urls(for paths: [String], under root: URL) -> Set<URL> {
        Set(paths.compactMap { path in
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !path.isEmpty else { return nil }
            return root.appending(path: path, directoryHint: .isDirectory).standardizedFileURL
        })
    }
}

nonisolated enum OutlineHeadingKey {
    static func keys(in items: [TOCItem]) -> [Int: String] {
        var occurrences: [String: Int] = [:]
        var result: [Int: String] = [:]

        func visit(_ items: [TOCItem]) {
            for item in items {
                let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let prefix = "L\(item.level):\(title)"
                let occurrence = occurrences[prefix, default: 0]
                result[item.id] = "\(prefix)#\(occurrence)"
                occurrences[prefix] = occurrence + 1
                visit(item.children)
            }
        }
        visit(items)
        return result
    }
}
