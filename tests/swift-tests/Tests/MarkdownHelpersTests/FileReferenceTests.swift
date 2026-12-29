import SwiftUI
import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class FileReferenceTests: XCTestCase {
    func testPickerKeyboardNavigation() throws {
        let model = ReferenceChoices()
        let file = URL(fileURLWithPath: "/tmp/guide.md")
        model.items = ["#intro", "#details"].map {
            .init(file: file, title: $0, path: "guide.md", anchor: $0)
        }
        var path: String?
        model.choose = { path = $0.path + $0.anchor }
        func press(_ code: UInt16) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                       timestamp: 0, windowNumber: 0, context: nil,
                                                       characters: "", charactersIgnoringModifiers: "",
                                                       isARepeat: false, keyCode: code))
            return model.handle(event)
        }
        XCTAssertTrue(try press(126))
        XCTAssertEqual(model.selected, 1)
        XCTAssertTrue(try press(36))
        XCTAssertEqual(path, "guide.md#details")
        XCTAssertTrue(try press(125))
        XCTAssertEqual(model.selected, 0)
        XCTAssertFalse(try press(49))
    }

    func testLineTargetAndLocalFragments() {
        let file = URL(fileURLWithPath: "/tmp/guide.md")
        let links = FileReferences.links(in: "First\n\nSee [this](other.md) and [Intro](#intro)", file: file)
        XCTAssertEqual(links.first?.line, 3)
        XCTAssertEqual(links.last?.url.fragment, "intro")
        XCTAssertEqual(links.first?.context, "See this and Intro")
        XCTAssertNil(FileReferences.local("file:///tmp/a.md", base: file.deletingLastPathComponent()))
        XCTAssertNil(FileReferences.local("//example.org/a.md", base: file.deletingLastPathComponent()))
    }

    func testHoverPolicy() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        XCTAssertEqual(FileLinkHover.read(from: defaults), .direct)
        XCTAssertTrue(FileLinkHover.direct.allows(command: false))
        XCTAssertFalse(FileLinkHover.command.allows(command: false))
        XCTAssertTrue(FileLinkHover.command.allows(command: true))
        XCTAssertFalse(FileLinkHover.off.allows(command: true))
        FileLinkHover.write(.command, to: defaults)
        XCTAssertEqual(FileLinkHover.read(from: defaults), .command)
    }

    func testHistoryJumpRestoresPositionsInEitherDirection() {
        var back = [41, 200, 17]
        var forward: [Int] = []
        XCTAssertEqual(NavigationHistory.restore(steps: 2, departed: 88, from: &back, to: &forward) { $0 == 200 }, 200)
        XCTAssertEqual(back, [41])
        XCTAssertEqual(forward, [88, 17])
        XCTAssertNil(NavigationHistory.restore(steps: 1, departed: 200, from: &forward, to: &back) { $0 == 88 })
        XCTAssertEqual(NavigationHistory.restore(steps: 2, departed: 200, from: &forward, to: &back) { _ in true }, 88)
        XCTAssertEqual(back, [41, 200, 17])
    }

    func testReferences() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let note = root.appending(path: "Design Notes.md")
        let target = root.appending(path: "Design.pdf")
        let source = root.appending(path: "Index.md")
        try Data().write(to: note)
        try Data().write(to: target)
        let path = try XCTUnwrap(MarkdownAssetResolution.markdownPath(for: note, from: source))
        XCTAssertEqual(path, "Design%20Notes.md")
        try "# Index\n\n## Details\n\nSee [notes](\(path)#intro)".write(to: source, atomically: true, encoding: .utf8)
        let matches = await FileReferences.matches(root: root, query: "dsgn")
        XCTAssertEqual(matches.map(\.lastPathComponent), ["Design Notes.md", "Design.pdf"])
        let text = """
        [site](https://example.com) ![image](cover.jpg) `[code](demo.md)`
        [Brief](Design.pdf) [Gone](missing.md#intro)
        [Home][index]

        [index]: Index.md
        """
        let result = try await FileReferences.scan(.init(file: note, root: root, markdown: text))
        XCTAssertEqual(result.outgoing.map(\.title), ["Brief", "Gone", "Home"])
        XCTAssertEqual(result.outgoing.map(\.missing), [false, true, false])
        XCTAssertEqual(result.backlinks.map(\.title), ["Index"])
        XCTAssertEqual(result.backlinks.first?.heading, 1)
        XCTAssertTrue(result.backlinks.first?.context.hasPrefix("See") == true)
        let missing = await FileReferences.missing(["Design.pdf", "missing.md#intro"], base: root)
        XCTAssertEqual(missing, ["missing.md#intro"])
    }

    func testPreviewListRowsAndCode() {
        let rows = PreviewBlock.parse("""
        # Learning Log

        - 整理 **2** 篇专题：[并发](go.md)
          - [x] 已完成
        - 路线图

        3. 复习
        4. 实践

        ```swift
          let x = "**literal**"
        ```
        """)
        XCTAssertEqual(rows.map(\.marker), [nil, "•", "☑", "•", "3.", "4.", nil])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 1, 1, 1, 0])
        XCTAssertEqual(String(rows[1].text.characters), "整理 2 篇专题：并发")
        XCTAssertNil(rows[1].text.link)
        XCTAssertTrue(rows.last?.isCode == true)
        XCTAssertEqual(String(rows.last!.text.characters), #"  let x = "**literal**""#)
    }

    func testPreviewStartsAtHeading() {
        let preview = PreviewBlock.parse("# Title\n\nFirst\n\n## Notes\n\n**Hello**", start: 1)
        XCTAssertEqual(preview.map { String($0.text.characters) }, ["Notes", "Hello"])
    }
}

extension FileReferenceTests {
    func testPreviewStylesAndInertLinks() throws {
        let preview = PreviewBlock.content("""
        ---
        tags: [work, notes, reading, design, extra]
        ---
        > quoted **text**

        ---

        [Go](relative.md) and https://example.org/page plus `code`

        ~~~
        let value = 1
        ~~~
        """)
        XCTAssertEqual(preview.tags, ["work", "notes", "reading", "design"])
        XCTAssertEqual(preview.blocks.count, 4)
        XCTAssertTrue(preview.blocks[0].isQuote)
        XCTAssertEqual(String(preview.blocks[0].text.characters), "quoted text")
        XCTAssertTrue(preview.blocks[1].isDivider)
        XCTAssertTrue(preview.blocks[3].isCode)
        let text = preview.blocks[2].text
        XCTAssertTrue(text.runs.allSatisfy { $0.link == nil })
        for label in ["Go", "https://example.org/page"] {
            let range = try XCTUnwrap(text.range(of: label))
            XCTAssertEqual(text[range].swiftUI.foregroundColor, Color.accentColor)
        }
        let code = try XCTUnwrap(text.range(of: "code"))
        XCTAssertNotNil(text[code].swiftUI.backgroundColor)
        XCTAssertNotNil(text[code].swiftUI.font)
    }

    func testPreviewFitsShortAndLongDocuments() {
        _ = NSApplication.shared
        func size(_ count: Int) -> CGSize {
            let blocks = PreviewBlock.parse(Array(repeating: "One short paragraph.", count: count).joined(separator: "\n\n"))
            return ReferenceCard(file: URL(filePath: "/work/book.md"), path: "work/book.md",
                                 blocks: blocks, open: { _ in }).size
        }
        XCTAssertEqual(size(1), CGSize(width: 396, height: 148))
        XCTAssertGreaterThan(size(6).height, 148)
        XCTAssertLessThan(size(6).height, 330)
        XCTAssertEqual(size(100).height, 330)
    }
}
