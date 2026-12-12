import Foundation

/// Project matches precede recent files from other folders.
nonisolated enum FileSearchResults {
    struct Entry: Sendable, Equatable {
        let url: URL
        let candidate: FileSearchMatcher.Candidate
        let projectRoot: URL?
        var headingIndex: Int? = nil
    }

    enum Row: Sendable, Equatable {
        case recentHeading
        case filesHeading
        case file(Entry)

        var entry: Entry? {
            if case .file(let entry) = self { return entry }
            return nil
        }
    }

    static func outlineEntries(for url: URL, tree: [TOCItem]) -> [Entry] {
        var entries: [Entry] = []
        func append(_ items: [TOCItem], parent: String) {
            for item in items {
                let title = item.title.isEmpty ? "#" : item.title
                let path = parent + "/" + title
                entries.append(Entry(url: url, candidate: .init(fileName: title, relativePath: path),
                                     projectRoot: nil, headingIndex: item.id))
                append(item.children, parent: path)
            }
        }
        append(tree, parent: url.lastPathComponent)
        if entries.isEmpty {
            let title = NSLocalizedString("Open File", comment: "Search fallback for an empty outline")
            entries.append(Entry(url: url, candidate: .init(fileName: title, relativePath: url.path),
                                 projectRoot: nil))
        }
        return entries
    }

    /// Shared by result deduplication and the current-tab no-op check.
    static func resolvedIdentity(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    static func rows(query: String, recentURLs: [URL], snapshot: ProjectFileIndex.Snapshot?) throws -> [Row] {
        let blank = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let recent = recentURLs.map {
            Entry(url: $0, candidate: .init(relativePath: $0.path), projectRoot: nil)
        }
        let rankedRecent = blank ? Array(recent.indices) :
            try FileSearchMatcher.rankCancellably(query: query, candidates: recent.map(\.candidate))
        // Match every path first: an earlier alias may not match the query.
        // The first surviving identity wins by recency (blank) or relevance.
        var seen = Set<URL>()
        let uniqueRecent = rankedRecent.filter { seen.insert(resolvedIdentity(recent[$0].url)).inserted }
        let recentIndices = blank ? Array(uniqueRecent.prefix(10)) : uniqueRecent
        var history = recentIndices.map { recent[$0] }
        var rows: [Row] = []
        if !blank, let snapshot {
            let ranked = try FileSearchMatcher.rankCancellably(query: query, candidates: snapshot.candidates)
            let root = resolvedIdentity(snapshot.root)
            var exact: [Entry] = []
            var local: [Entry] = []
            var files: [Entry] = []
            var matched = Set<URL>()
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            for index in ranked {
                try Task.checkCancellation()
                guard let url = snapshot.url(at: index) else { continue }
                let entry = Entry(url: url, candidate: snapshot.candidates[index], projectRoot: snapshot.root)
                let isRecent = !history.isEmpty && seen.contains(resolvedIdentity(url))
                if isRecent { matched.insert(resolvedIdentity(url)) }
                if entry.candidate.fileName.localizedCaseInsensitiveCompare(needle) == .orderedSame {
                    exact.append(entry)
                } else if isRecent {
                    local.append(entry)
                } else {
                    files.append(entry)
                }
            }
            history.removeAll { entry in
                let identity = resolvedIdentity(entry.url)
                if matched.contains(identity) { return true }
                if identity.pathComponents.starts(with: root.pathComponents) {
                    local.append(entry)
                    return true
                }
                return false
            }
            if !exact.isEmpty || !local.isEmpty || !files.isEmpty {
                rows.append(.filesHeading)
                rows += (exact + local + files).map(Row.file)
            }
        }
        if !history.isEmpty { rows += [.recentHeading] + history.map(Row.file) }
        return rows
    }
}
