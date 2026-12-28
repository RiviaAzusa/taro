import Foundation
import Markdown

nonisolated enum MarkdownTagParser {
    struct Tag: Equatable, Sendable {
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

    private static func yamlTags(_ raw: String) -> [Tag] {
        var tags: [Tag] = []
        var inList = false
        for (index, line) in raw.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty || value.hasPrefix("#") { continue }
            if line.hasPrefix("tags:") {
                value = value.dropFirst(5).trimmingCharacters(in: .whitespaces)
                inList = value.isEmpty || value.hasPrefix("#")
                if inList { continue }
            } else if inList && value.hasPrefix("- ") {
                value.removeFirst(2)
            } else {
                inList = false
                continue
            }
            if let comment = value.range(of: " #") { value.removeSubrange(comment.lowerBound...) }
            value = value.trimmingCharacters(in: .whitespaces)
            let fields = value.hasPrefix("[") && value.hasSuffix("]") ? value.dropFirst().dropLast().split(separator: ",") : [value[...]]
            for field in fields {
                var name = field.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'")))
                if name.hasPrefix("#") { name.removeFirst() }
                if !name.isEmpty { tags.append(Tag(name: name, line: index + 2)) }
            }
        }
        return tags
    }

    // CommonMark exposes prose as Text, excluding code spans, blocks and link destinations.
    private struct Collector: MarkupWalker {
        let offset: Int
        var tags: [Tag] = []

        mutating func visitText(_ text: Markdown.Text) {
            guard text.string.contains("#"), let start = text.range?.lowerBound else { return }
            for match in text.string.matches(of: /(?:^|[\s(（，,。])#([\p{L}\p{N}_][\p{L}\p{M}\p{N}_\/-]*)/) {
                let column = start.column - 1 + text.string[..<match.1.startIndex].utf8.count
                tags.append(Tag(name: String(match.1), line: start.line + offset, utf8Offset: column))
            }
        }
    }
}
