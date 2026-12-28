import Foundation
import Markdown

nonisolated enum FileReferences {
    @concurrent static func matches(root: URL, query: String) async -> [URL] {
        let snapshot = await ProjectFileIndex.shared.snapshot(for: root, scope: .allFiles)
        guard let indices = try? FileSearchMatcher.rankCancellably(query: query, candidates: snapshot.candidates) else { return [] }
        var documents: [URL] = []
        var files: [URL] = []
        for index in indices {
            guard !Task.isCancelled, let url = snapshot.url(at: index) else { return [] }
            if MarkdownLinkTarget.isMarkdownDocument(url) { documents.append(url) }
            else { files.append(url) }
        }
        return documents + files
    }

    static func local(_ href: String, base: URL) -> URL? {
        guard !href.hasPrefix("/"), URL(string: href)?.scheme == nil,
              let url = MarkdownLinkTarget.url(forHref: href, assetBase: base) else { return nil }
        switch MarkdownLinkTarget.resolve(url, assetBase: base) {
        case .markdownFile(let file), .file(let file): return file
        default: return nil
        }
    }

    struct Entry: Equatable, Sendable {
        let url: URL
        let title: String
        let context: String
        var heading: Int?
        var line: Int?
        var missing = false
    }

    struct Report: Sendable {
        var backlinks: [Entry] = []
        var outgoing: [Entry] = []
    }

    struct Input: Equatable, Sendable {
        let file: URL
        let root: URL
        let markdown: String
    }

    @concurrent static func scan(_ input: Input) async throws -> Report {
        var report = Report()
        report.outgoing = links(in: input.markdown, file: input.file).map { link in
            var result = link
            result.heading = nil
            result.line = nil
            result.missing = !FileManager.default.fileExists(atPath: link.url.path)
            return result
        }
        let snapshot = await ProjectFileIndex.shared.snapshot(for: input.root, scope: .documents)
        let path = input.file.standardizedFileURL.path
        for index in snapshot.candidates.indices {
            try Task.checkCancellation()
            guard let file = snapshot.url(at: index), file.standardizedFileURL.path != path,
                  let text = try? String(contentsOf: file, encoding: .utf8), text.contains("]"),
                  let link = links(in: text, file: file).first(where: { $0.url.standardizedFileURL.path == path }) else { continue }
            report.backlinks.append(Entry(url: file, title: file.deletingPathExtension().lastPathComponent,
                                          context: link.context, heading: link.heading, line: link.line))
        }
        return report
    }

    static func links(in source: String, file: URL) -> [Entry] {
        let body = MarkdownFrontmatter.split(source).body
        var scanner = Scanner(file: file)
        scanner.visit(Document(parsing: body))
        return scanner.entries
    }

    private struct Scanner: MarkupWalker {
        let file: URL
        var entries: [Entry] = []
        var headings = 0

        mutating func visitHeading(_ heading: Heading) {
            headings += 1
            descendInto(heading)
        }

        mutating func visitLink(_ link: Markdown.Link) {
            guard let href = link.destination else { return }
            let url = href.hasPrefix("#") ? URL(string: href, relativeTo: file)?.absoluteURL
                : FileReferences.local(href, base: file.deletingLastPathComponent())
            guard let target = url else { return }
            let context = (link.parent as? Paragraph)?.plainText ?? link.plainText
            entries.append(Entry(url: target, title: link.plainText.isEmpty ? target.lastPathComponent : link.plainText,
                                 context: String(context.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)),
                                 heading: headings > 0 ? headings - 1 : nil,
                                 line: headings == 0 ? link.range?.lowerBound.line : nil))
        }
    }

    @concurrent static func missing(_ keys: [String], base: URL) async -> [String] {
        keys.filter {
            guard let file = local($0, base: base) else { return false }
            return !FileManager.default.fileExists(atPath: file.path)
        }
    }
}
