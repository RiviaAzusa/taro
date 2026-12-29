import Foundation
import Markdown

nonisolated struct ProjectSearchEngine {
    enum Scope: Int, CaseIterable { case all, files, headings, tags, body }
    enum Order: Int, CaseIterable { case relevance, recent, name }

    struct Options: Sendable {
        var scope: Scope = .all
        var caseSensitive = false
        var wholeWord = false
        var regex = false
    }

    struct Hit: Sendable {
        enum Kind: Sendable {
            case heading(level: Int, index: Int)
            case tag
            case body
        }

        let kind: Kind
        let line: Int
        // The editor numbers lines within the body. Frontmatter lives above its first line.
        let bodyLine: Int
        let text: String
        let ranges: [NSRange]
    }

    struct Group: Sendable {
        let url: URL
        let parent: String
        let filenameRanges: [NSRange]
        let modified: Date
        let score: Int
        let hits: [Hit]
        let count: Int
        var name: String { url.lastPathComponent }

        static func sorted(_ groups: [Group], by order: Order) -> [Group] {
            groups.sorted {
                if order == .relevance, $0.score != $1.score { return $0.score > $1.score }
                if order == .recent, $0.modified != $1.modified { return $0.modified > $1.modified }
                let comparison = $0.name.localizedStandardCompare($1.name)
                return comparison == .orderedSame ? $0.parent < $1.parent : comparison == .orderedAscending
            }
        }
    }

    private struct Term {
        let scope: Scope
        let pattern: NSRegularExpression
    }

    private let terms: [Term]

    init(query: String, options: Options = Options()) throws {
        let prefixes: [String: Scope] = ["file:": .files, "heading:": .headings, "tag:": .tags]
        var parts: [(Scope, String)] = []
        var free = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if free.hasPrefix("tag:\"#"), free.hasSuffix("\"") {
            parts.append((.tags, String(free.dropFirst(5).dropLast())))
            free = ""
        }
        for match in free.matches(of: /(?:^|\s)(file:|heading:|tag:)(\S+)/).reversed() {
            if let scope = prefixes[String(match.1)] {
                parts.append((scope, String(match.2)))
                free.removeSubrange(match.range)
            }
        }
        free = free.trimmingCharacters(in: .whitespaces)
        if !free.isEmpty { parts.append((options.scope, free)) }
        terms = try parts.map { scope, text in
            var pattern = options.regex ? text : NSRegularExpression.escapedPattern(for: text)
            if scope == .tags, !options.regex, text.hasPrefix("#") {
                pattern = "^" + NSRegularExpression.escapedPattern(for: String(text.dropFirst())) + "(?=/|$)"
            }
            if options.wholeWord { pattern = "(?<!\\w)(?:\(pattern))(?!\\w)" }
            return Term(scope: scope, pattern: try NSRegularExpression(
                pattern: pattern, options: options.caseSensitive ? [] : [.caseInsensitive]))
        }
    }

    @concurrent
    static func search(root: URL, query: String, options: Options) async throws -> [Group] {
        let engine = try ProjectSearchEngine(query: query, options: options)
        let snapshot = await ProjectFileIndex.shared.snapshot(for: root, scope: .documents)
        var groups: [Group] = []
        for candidate in snapshot.candidates {
            try Task.checkCancellation()
            let path = candidate.relativePath
            let url = snapshot.root.appending(path: path)
            if let group = engine.match(url: url, path: path, read: { try? String(contentsOf: url, encoding: .utf8) }) {
                groups.append(group)
            }
        }
        return groups
    }

    func match(url: URL, path: String, read: () -> String?) -> Group? {
        guard !terms.isEmpty else { return nil }
        var found = Set<Int>()
        var hits: [Hit] = []
        var score = 0
        var count = 0

        func includes(_ scope: Scope) -> Bool {
            terms.contains { $0.scope == .all || $0.scope == scope }
        }

        func ranges(_ text: String, _ scope: Scope) -> [NSRange] {
            var ranges = Set<NSRange>()
            for (index, term) in terms.enumerated() where term.scope == .all || term.scope == scope {
                term.pattern.enumerateMatches(in: text, options: .reportProgress,
                                              range: NSRange(text.startIndex..., in: text)) { result, _, stop in
                    if Task.isCancelled { stop.pointee = true; return }
                    guard let range = result?.range, range.length > 0 else { return }
                    found.insert(index)
                    ranges.insert(range)
                }
            }
            count += ranges.count
            return ranges.sorted { $0.location < $1.location }
        }

        let nameStart = path.utf16.count - url.lastPathComponent.utf16.count
        let pathRanges = ranges(path, .files)
        for index in terms.indices where terms[index].scope == .files && !found.contains(index) { return nil }
        let filename = pathRanges.compactMap { range -> NSRange? in
            let start = max(nameStart, range.location)
            guard range.upperBound > start else { return nil }
            return NSRange(location: start - nameStart, length: range.upperBound - start)
        }
        if !pathRanges.isEmpty { score = filename.isEmpty ? 15 : 100 }

        if terms.contains(where: { $0.scope != .files }), let markdown = read() {
            let split = MarkdownFrontmatter.split(markdown)
            let document = Document(parsing: split.body)
            if Task.isCancelled { return nil }
            var headingLines = Set<Int>()
            var inlineTags: [Int: [(Int, [NSRange])]] = [:]
            if includes(.headings) || includes(.body) {
                let headings = MarkdownTOC.extractHeadings(in: document, body: split.body, offset: split.bodyLineOffset)
                for (index, heading) in headings.enumerated() {
                    if Task.isCancelled { return nil }
                    headingLines.insert(heading.sourceLine)
                    let matches = ranges(heading.title, .headings)
                    if matches.isEmpty { continue }
                    hits.append(Hit(kind: .heading(level: heading.level, index: index), line: heading.sourceLine,
                                    bodyLine: heading.sourceLine - split.bodyLineOffset, text: heading.title, ranges: matches))
                    score += 20
                }
            }
            if includes(.tags) {
                let tags = MarkdownTagParser.parse(in: document, yaml: split.format == .yaml ? split.raw : nil,
                                                   offset: split.bodyLineOffset)
                for tag in tags {
                    if Task.isCancelled { return nil }
                    let matches = ranges(tag.name, .tags)
                    if matches.isEmpty { continue }
                    if let column = tag.utf8Offset {
                        inlineTags[tag.line, default: []].append((column, matches))
                    }
                    hits.append(Hit(kind: .tag, line: tag.line, bodyLine: max(1, tag.line - split.bodyLineOffset),
                                    text: tag.name, ranges: matches))
                    score += 10
                }
            }
            if includes(.body) {
                var line = split.bodyLineOffset
                split.body.enumerateLines { text, stop in
                    if Task.isCancelled { stop = true; return }
                    line += 1
                    guard !headingLines.contains(line) else { return }
                    var matches = ranges(text, .body)
                    // An inline tag and the same occurrence in its source line count once.
                    if let tags = inlineTags[line] {
                        for (column, tagRanges) in tags {
                            guard let start = text.utf8.index(text.startIndex, offsetBy: column, limitedBy: text.endIndex),
                                  let index = start.samePosition(in: text) else { continue }
                            let offset = index.utf16Offset(in: text)
                            for range in tagRanges {
                                let source = NSRange(location: range.location + offset, length: range.length)
                                if let duplicate = matches.firstIndex(of: source) {
                                    matches.remove(at: duplicate)
                                    count -= 1
                                }
                            }
                        }
                    }
                    if !matches.isEmpty {
                        hits.append(Self.snippet(text, line: line, offset: split.bodyLineOffset, matches: matches))
                        score += 1
                    }
                }
            }
        }
        guard found.count == terms.count else { return nil }
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return Group(url: url, parent: (path as NSString).deletingLastPathComponent, filenameRanges: filename,
                     modified: modified ?? .distantPast, score: score, hits: hits.sorted { $0.line < $1.line }, count: count)
    }

    private static func snippet(_ text: String, line: Int, offset: Int, matches: [NSRange]) -> Hit {
        let first = String.Index(utf16Offset: matches[0].location, in: text)
        let prefix = text[..<first].drop(while: \.isWhitespace)
        let context = prefix.suffix(6)
        let start = context.startIndex
        let end = text[first...].prefix(36).endIndex
        let ellipsis = prefix.startIndex == start ? "" : "…"
        let visible = NSRange(start..<end, in: text)
        let ranges = matches.compactMap { match -> NSRange? in
            guard let range = match.intersection(visible) else { return nil }
            return NSRange(location: range.location - visible.location + ellipsis.utf16.count, length: range.length)
        }
        return Hit(kind: .body, line: line, bodyLine: line - offset,
                   text: ellipsis + text[start..<end] + (end == text.endIndex ? "" : "…"),
                   ranges: ranges)
    }
}
