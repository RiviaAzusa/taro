import Foundation
import Markdown

nonisolated enum MarkdownTagParser {
    struct Tag: Equatable, Sendable, Codable {
        let name: String
        let line: Int
        var utf8Offset: Int?
    }

    static func parse(_ markdown: String) -> [Tag] {
        let split = MarkdownFrontmatter.split(markdown)
        return parse(in: Document(parsing: split.body), yaml: split.format == .yaml ? split.raw : nil,
                     offset: split.bodyLineOffset)
    }

    static func parse(in document: Document, yaml: String?, offset: Int) -> [Tag] {
        var collector = Collector(offset: offset)
        if let yaml { collector.tags = yamlTags(yaml) }
        collector.visit(document)
        return collector.tags
    }

    static func names(_ value: String) -> [String] {
        let trim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'[]"))
        return value.split(separator: ",").compactMap { part in
            var name = part.trimmingCharacters(in: trim)
            if name.hasPrefix("#") { name.removeFirst() }
            guard !name.isEmpty,
                  !name.split(separator: "/", omittingEmptySubsequences: false).contains("") else { return nil }
            return name
        }
    }

    static func yamlTags(_ raw: String) -> [Tag] {
        var tags: [Tag] = []
        var inList = false
        for (index, line) in raw.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty || value.hasPrefix("#") { continue }
            if line.hasPrefix("tags:") {
                value = value.dropFirst(5).trimmingCharacters(in: .whitespaces)
                inList = value.isEmpty || value.hasPrefix("# ")
                if inList { continue }
            } else if inList && value.hasPrefix("- ") {
                value.removeFirst(2)
            } else {
                inList = false
                continue
            }
            value = value.trimmingCharacters(in: .whitespaces)
            for match in value.matches(of: /\s+#/) {
                let prefix = value[..<match.range.lowerBound]
                if prefix.last == "," || prefix.last == "[" { continue }
                value = String(prefix)
                break
            }
            tags += names(value).map { Tag(name: $0, line: index + 2) }
        }
        return tags
    }

    // CommonMark exposes prose as Text, excluding code spans, blocks and link destinations.
    private struct Collector: MarkupWalker {
        let offset: Int
        var tags: [Tag] = []

        mutating func visitHeading(_ heading: Heading) {}
        mutating func visitLink(_ link: Markdown.Link) {}
        mutating func visitImage(_ image: Markdown.Image) {}

        mutating func visitText(_ text: Markdown.Text) {
            guard text.string.contains("#"), let start = text.range?.lowerBound else { return }
            for match in text.string.matches(of: /(?:^|[\s(（，,。])#([\p{L}\p{N}_][\p{L}\p{M}\p{N}_-]*(?:\/[\p{L}\p{N}_][\p{L}\p{M}\p{N}_-]*)*)/) {
                if match.1.wholeMatch(of: /(?:[a-fA-F0-9]{3,4}|[a-fA-F0-9]{6}|[a-fA-F0-9]{8})/) != nil { continue }
                let column = start.column - 1 + text.string[..<match.1.startIndex].utf8.count
                tags.append(Tag(name: String(match.1), line: start.line + offset, utf8Offset: column))
            }
        }
    }
}
