import Foundation

nonisolated struct ProjectTagIndex: Sendable {
    enum Order: Int { case count, name }

    final class Node: Sendable {
        let path: String
        let documents: Set<String>
        let children: [Node]

        var name: String { String(path.split(separator: "/").last ?? "") }

        init(path: String, documents: Set<String>, children: [Node]) {
            self.path = path
            self.documents = documents
            self.children = children
        }
    }

    private var documents: [String: Set<String>] = [:]
    private var children: [String: Set<String>] = [:]

    mutating func add(_ file: String, tags: [String]) {
        for tag in Set(tags) {
            var parent = ""
            for segment in tag.split(separator: "/") {
                let path = parent.isEmpty ? String(segment) : parent + "/" + segment
                children[parent, default: []].insert(path)
                documents[path, default: []].insert(file)
                parent = path
            }
        }
    }

    func tree(filter: String = "", order: Order = .count) -> [Node] {
        func nodes(_ parent: String) -> [Node] {
            (children[parent] ?? []).compactMap { path -> Node? in
                let descendants = nodes(path)
                guard filter.isEmpty || !descendants.isEmpty || path.localizedCaseInsensitiveContains(filter) else { return nil }
                return Node(path: path, documents: documents[path, default: []], children: descendants)
            }.sorted {
                if order == .count, $0.documents.count != $1.documents.count {
                    return $0.documents.count > $1.documents.count
                }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        return nodes("")
    }

    @concurrent
    static func scan(root: URL) async throws -> ProjectTagIndex {
        try Task.checkCancellation()
        let files = ProjectFileIndex.shared
        await files.invalidate(root: root)
        let snapshot = await files.snapshot(for: root)
        var index = ProjectTagIndex()
        for file in snapshot.candidates {
            try Task.checkCancellation()
            let url = root.appending(path: file.relativePath)
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains("#") || text.contains("tags:") else { continue }
            index.add(file.relativePath, tags: MarkdownTagParser.parse(text).map(\.name))
        }
        return index
    }
}
