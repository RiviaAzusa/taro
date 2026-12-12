import Foundation
import Markdown

nonisolated struct DocumentCounts: Equatable, Sendable {
    let words: Int
    let characters: Int
    let lines: Int
    let headings: Int
    let links: Int
    let images: Int

    init(markdown: String) {
        let body = MarkdownFrontmatter.split(markdown).body
        var reader = Reader()
        reader.visit(Document(parsing: body))
        words = Self.wordCount(reader.text)
        characters = Self.characterCount(reader.text)
        lines = Self.sourceLines(markdown)
        headings = reader.headings
        links = reader.links
        images = reader.images
    }

    static func sourceLines(_ text: String) -> Int {
        var lines = 1
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if byte == 13 || (byte == 10 && previous != 13) { lines += 1 }
            previous = byte
        }
        return lines
    }

    static func characterCount(_ text: String) -> Int {
        text.count { !$0.isWhitespace }
    }

    static func wordCount(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) {
            _, _, _, _ in count += 1
        }
        return count
    }

    private struct Reader: MarkupWalker {
        var text = ""
        var headings = 0
        var links = 0
        var images = 0

        mutating func visitText(_ node: Text) { text += node.string }
        mutating func visitInlineCode(_ node: InlineCode) { text += node.code }
        mutating func visitCodeBlock(_ node: CodeBlock) { text += node.code + "\n" }
        mutating func visitSoftBreak(_ node: SoftBreak) { text += "\n" }
        mutating func visitLineBreak(_ node: LineBreak) { text += "\n" }
        mutating func visitImage(_ image: Image) { images += 1 }

        mutating func visitLink(_ link: Link) {
            links += 1
            descendInto(link)
        }

        mutating func visitHeading(_ heading: Heading) {
            headings += 1
            descendInto(heading)
            text += "\n"
        }

        mutating func visitParagraph(_ paragraph: Paragraph) {
            descendInto(paragraph)
            text += "\n"
        }

        mutating func visitTableCell(_ cell: Table.Cell) {
            descendInto(cell)
            text += "\n"
        }
    }
}
