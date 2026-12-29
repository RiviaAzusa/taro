import Foundation

nonisolated struct ProjectSearchEngine: Sendable {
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
        let source: String
        let matches: [NSRange]

        var presentation: (text: String, ranges: [NSRange]) {
            if case .body = kind { return ProjectSearchEngine.snippet(source, matches: matches) }
            return (source, matches)
        }

        var text: String { presentation.text }
        var ranges: [NSRange] { presentation.ranges }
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

    private struct Term: Sendable {
        let scope: Scope
        let pattern: NSRegularExpression
        let literal: String?
        let multiline: NSRegularExpression?

        func mayMatchBody(_ body: String) -> Bool {
            if let literal { return body.range(of: literal, options: [.literal, .caseInsensitive]) != nil }
            guard let multiline else { return true }
            var found = false
            multiline.enumerateMatches(in: body, options: .reportProgress, range: NSRange(body.startIndex..., in: body)) {
                match, _, stop in
                if match != nil { found = true }
                if found || Task.isCancelled { stop.pointee = true }
            }
            return found
        }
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
            let flags: NSRegularExpression.Options = options.caseSensitive ? [] : [.caseInsensitive]
            let exact = try NSRegularExpression(pattern: pattern, options: flags)
            // Absolute anchors and lookarounds can match a line only in isolation.
            let lineSensitive = ["\\A", "\\z", "\\Z", "\\G", "(?"].contains { text.contains($0) }
            let probe = options.regex && !lineSensitive
                ? try NSRegularExpression(pattern: pattern, options: flags.union(.anchorsMatchLines)) : nil
            let literal = scope == .tags && text.hasPrefix("#") ? String(text.dropFirst()) : text
            return Term(scope: scope, pattern: exact, literal: options.regex ? nil : literal, multiline: probe)
        }
    }

    @concurrent
    static func search(root: URL, query: String, options: Options, order: Order? = nil,
                       index: WorkspaceContentIndex = .shared,
                       preview: (@MainActor @Sendable ([Group]) -> Void)? = nil) async throws -> [Group] {
        let engine = try ProjectSearchEngine(query: query, options: options)
        guard !engine.terms.isEmpty else { return [] }
        let groups: [Group]
        if engine.terms.allSatisfy({ $0.scope == .files }) {
            let paths = try await index.paths(for: root)
            groups = try await WorkspaceContentIndex.parallel(paths) { path in
                engine.match(url: root.appending(path: path), path: path) { nil }
            }
        } else {
            let entries = try await index.snapshot(for: root, literals: engine.terms.compactMap(\.literal))
            let match: @Sendable (WorkspaceContentIndex.Entry) -> Group? = { entry in
                engine.match(url: root.appending(path: entry.path), path: entry.path, modified: entry.modified) { entry }
            }
            if let preview, entries.count > 256 {
                let first = try await WorkspaceContentIndex.parallel(Array(entries.prefix(64)), transform: match)
                if !first.isEmpty {
                    await preview(Group.sorted(first, by: order ?? .relevance))
                }
                groups = try await first + WorkspaceContentIndex.parallel(Array(entries.dropFirst(64)), transform: match)
            } else {
                groups = try await WorkspaceContentIndex.parallel(entries, transform: match)
            }
        }
        return order.map { Group.sorted(groups, by: $0) } ?? groups
    }

    func match(url: URL, path: String, read: () -> String?) -> Group? {
        match(url: url, path: path, modified: nil) {
            guard let source = read() else { return nil }
            return WorkspaceContentIndex.Entry(path: path, modified: .distantPast, size: source.utf8.count, source: source)
        }
    }

    private func match(url: URL, path: String, modified: Date?, entry: () -> WorkspaceContentIndex.Entry?) -> Group? {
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
                if Task.isCancelled { break }
                if scope != .body, let literal = term.literal, !literal.isEmpty,
                   text.range(of: literal, options: [.literal, .caseInsensitive]) == nil { continue }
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

        if terms.contains(where: { $0.scope != .files }), let entry = entry() {
            let scanBody = terms.contains { ($0.scope == .all || $0.scope == .body) && $0.mayMatchBody(entry.body) }
            if !scanBody && terms.contains(where: { $0.scope == .body }) { return nil }
            if Task.isCancelled { return nil }
            var headingLines = Set<Int>()
            var inlineTags: [Int: [(Int, [NSRange])]] = [:]
            if includes(.headings) || scanBody {
                for (index, heading) in entry.headings.enumerated() {
                    if Task.isCancelled { return nil }
                    headingLines.insert(heading.sourceLine)
                    let matches = ranges(heading.title, .headings)
                    if matches.isEmpty { continue }
                    hits.append(Hit(kind: .heading(level: heading.level, index: index), line: heading.sourceLine,
                                    bodyLine: heading.sourceLine - entry.offset, source: heading.title, matches: matches))
                    score += 20
                }
            }
            if includes(.tags) {
                for tag in entry.tags {
                    if Task.isCancelled { return nil }
                    let matches = ranges(tag.name, .tags)
                    if matches.isEmpty { continue }
                    if let column = tag.utf8Offset {
                        inlineTags[tag.line, default: []].append((column, matches))
                    }
                    hits.append(Hit(kind: .tag, line: tag.line, bodyLine: max(1, tag.line - entry.offset),
                                    source: tag.name, matches: matches))
                    score += 10
                }
            }
            for index in terms.indices where terms[index].scope == .headings || terms[index].scope == .tags {
                if !found.contains(index) { return nil }
            }
            if scanBody {
                var line = entry.offset
                entry.body.enumerateLines { text, stop in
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
                        hits.append(Hit(kind: .body, line: line, bodyLine: line - entry.offset, source: text, matches: matches))
                        score += 1
                    }
                }
            }
        }
        guard found.count == terms.count else { return nil }
        let modified = modified ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        return Group(url: url, parent: (path as NSString).deletingLastPathComponent, filenameRanges: filename,
                     modified: modified ?? .distantPast, score: score, hits: hits.sorted { $0.line < $1.line }, count: count)
    }

    private static func snippet(_ text: String, matches: [NSRange]) -> (String, [NSRange]) {
        let first = String.Index(utf16Offset: matches[0].location, in: text)
        var prefix = text[..<first].drop(while: \.isWhitespace)
        while let marker = prefix.prefixMatch(of: /(?:[-+*>]|[0-9]+[.)])\s+/) {
            prefix = prefix[marker.range.upperBound...]
        }
        var limit = text.endIndex
        // A table row reads as its matching cell.
        if text.first(where: { !$0.isWhitespace }) == "|" {
            if let bar = prefix.lastIndex(of: "|") {
                prefix = prefix[prefix.index(after: bar)...].drop(while: \.isWhitespace)
            }
            let matchEnd = String.Index(utf16Offset: matches[0].upperBound, in: text)
            limit = text[matchEnd...].firstIndex(of: "|") ?? limit
            while limit > matchEnd, text[text.index(before: limit)].isWhitespace { limit = text.index(before: limit) }
        }
        let context = prefix.suffix(6)
        let start = context.startIndex
        let end = text[first..<limit].prefix(36).endIndex
        let ellipsis = prefix.startIndex == start ? "" : "…"
        let visible = NSRange(start..<end, in: text)
        let ranges = matches.compactMap { match -> NSRange? in
            guard let range = match.intersection(visible) else { return nil }
            return NSRange(location: range.location - visible.location + ellipsis.utf16.count, length: range.length)
        }
        return (ellipsis + text[start..<end] + (end == limit ? "" : "…"), ranges)
    }
}
