import AppKit
import XCTest
@testable import MarkdownHelpers

final class ProjectSearchTests: XCTestCase {
    typealias Engine = ProjectSearchEngine

    private func search(_ query: String, _ options: Engine.Options = .init(),
                        text: String = "---\ntags: [work, 设计]\n---\n## Architecture\nRouting routes") throws -> Engine.Group? {
        try Engine(query: query, options: options).match(url: URL(filePath: "/Docs/PRD.md"), path: "Docs/PRD.md") { text }
    }

    func testOptionsAndScopes() throws {
        XCTAssertNil(try search("routing", .init(caseSensitive: true)))
        XCTAssertNil(try search("rout", .init(wholeWord: true)))
        XCTAssertEqual(try search("routing", .init(wholeWord: true))?.count, 1)
        XCTAssertEqual(try search("rou(tes|ting)", .init(regex: true))?.count, 2)
        XCTAssertThrowsError(try search("[", .init(regex: true)))
        XCTAssertNil(try search("routing", .init(scope: .headings)))
        XCTAssertNil(try search("work", .init(scope: .body)))
        XCTAssertNil(try search("Architecture", .init(scope: .body)))
        XCTAssertNil(try search("PRD", .init(scope: .tags)))
        XCTAssertEqual(try search("Docs", .init(scope: .files))?.parent, "Docs")
        XCTAssertEqual(try search("设计", .init(scope: .tags))?.hits.first?.line, 2)
        XCTAssertEqual(try search("Architecture", .init(scope: .headings))?.hits.first?.line, 4)
        let body = try XCTUnwrap(search("routes", .init(scope: .body))?.hits.first)
        XCTAssertEqual(body.line, 5)
        XCTAssertEqual(body.bodyLine, 2)
        XCTAssertEqual(try search("tag:work")?.hits.first?.bodyLine, 1)
        XCTAssertEqual(try search("tag:work", text: "---\ntitle: A\n---\nIntro\n#work")?.hits.first?.bodyLine, 2)
    }

    func testPrefixesRequireAllTermsInOneFile() throws {
        XCTAssertEqual(try search("file:prd")?.filenameRanges, [NSRange(location: 0, length: 3)])
        XCTAssertEqual(try search("tag:work routing")?.hits.map(\.line), [2, 5])
        XCTAssertEqual(try search("file:prd heading:arch tag:work routing")?.count, 4)
        XCTAssertNil(try search("routing tag:missing"))
        XCTAssertNil(try search("heading:routing"))
    }

    func testTags() {
        let text = """
        ---
        tags:
          - work
          - '设计'
        ---
        # Title
        #inline and `#ignored` https://example.org/#anchor [link](#fragment)
        ~~~swift
        #hidden
        ~~~
        #中文/笔记
        """
        let tags = MarkdownTagParser.parse(text)
        XCTAssertEqual(tags.map(\.name), ["work", "设计", "inline", "中文/笔记"])
        XCTAssertEqual(tags.map(\.line), [3, 4, 7, 11])
        XCTAssertEqual(MarkdownTagParser.parse("---\ntags: [a, \"b\"]\n---").map(\.name), ["a", "b"])
        XCTAssertEqual(MarkdownTagParser.parse("---\ntags: personal\n---").map(\.name), ["personal"])
    }

    func testInlineTagCountsOnceAlongsideProse() throws {
        let result = try XCTUnwrap(search("work", text: "设计 #work for work"))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.hits.count, 2)
        XCTAssertEqual(result.hits.last?.ranges.count, 1)
    }

    @MainActor
    func testProjectSnapshotAndOrdering() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["B-work.md", "A.markdown", "ignored.txt"] {
            let file = root.appending(path: name)
            try "## Work\nWork".write(to: file, atomically: true, encoding: .utf8)
            let date = Date(timeIntervalSince1970: name.hasPrefix("A") ? 200 : 100)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        let results = try await Engine.search(root: root, query: "work", options: .init())
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(Engine.Group.sorted(results, by: .relevance).first?.name, "B-work.md")
        XCTAssertEqual(Engine.Group.sorted(results, by: .recent).first?.name, "A.markdown")
        XCTAssertEqual(Engine.Group.sorted(results, by: .name).first?.name, "A.markdown")
    }

    func testSnippet() throws {
        let text = "     " + String(repeating: "内容🍎", count: 100) + "Routing" + String(repeating: "x", count: 200)
        let hit = try XCTUnwrap(search("routing", text: text)?.hits.first)
        let range = try XCTUnwrap(hit.ranges.first)
        XCTAssertEqual((hit.text as NSString).substring(with: range), "Routing")
        for (query, source) in [("e", "e\u{301}"), ("💻", "👩‍💻")] {
            let part = try XCTUnwrap(search(query, .init(scope: .body), text: "> - " + source)?.hits.first)
            let range = try XCTUnwrap(part.ranges.first)
            XCTAssertEqual((part.text as NSString).substring(with: range), query)
        }
        XCTAssertLessThan(hit.text.count, 50)
        XCTAssertLessThan(range.location, 12)
        XCTAssertEqual(try search("routing", text: "   Routing")?.hits.first?.text, "Routing")
        let cell = try XCTUnwrap(search("agent", text: "| Layer | Multi-Agent 层   | Agent |")?.hits.first)
        XCTAssertEqual(cell.text, "Multi-Agent 层")
        XCTAssertEqual(cell.ranges, [NSRange(location: 6, length: 5)])
        XCTAssertEqual(try search("a | b", text: "| a | b | c |")?.hits.first?.text, "a | b")
    }

    @MainActor
    func testSearchShowsTwoSnippetsBeforeExpansion() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, count) in [("A.md", 27), ("B.md", 1)] {
            let text = (1...count).map { "## Agent \($0)" }.joined(separator: "\n")
            try text.write(to: root.appending(path: name), atomically: true, encoding: .utf8)
        }

        let view = ProjectSearchView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        view.field.stringValue = "agent"
        view.changeOption(view.scopes[Engine.Scope.headings.rawValue])
        view.root = root
        for _ in 0..<100 where table.numberOfRows == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertEqual(table.numberOfRows, 5)
        var line: Int?
        view.onOpen = { _, hit, _ in line = hit?.line }
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                   timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
                                                   charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        table.keyDown(with: enter)
        XCTAssertEqual(line, 2)
        func press(_ code: UInt16) throws {
            table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)))
        }
        try press(124)
        XCTAssertEqual(table.numberOfRows, 30)
        XCTAssertEqual(table.selectedRow, 2)
        table.selectRowIndexes(IndexSet(integer: 20), byExtendingSelection: false)
        try press(123)
        XCTAssertEqual(table.numberOfRows, 5)
        XCTAssertEqual(table.selectedRow, 0)
        func disclosure(_ row: Int) throws -> NSButton {
            let cell = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true))
            return try XCTUnwrap(cell.subviews.compactMap { $0 as? NSButton }.first)
        }
        XCTAssertEqual(try disclosure(0).title, "27")
        XCTAssertTrue(try disclosure(1).isHidden)
        XCTAssertTrue(try disclosure(3).isHidden)
        line = nil
        try disclosure(0).performClick(nil)
        XCTAssertNil(line)
        XCTAssertEqual(table.numberOfRows, 30)
        let toggle = try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first {
            $0.toolTip == NSLocalizedString("Collapse All", comment: "")
        })
        toggle.performClick(nil)
        XCTAssertEqual(table.numberOfRows, 5)
        toggle.performClick(nil)
        XCTAssertEqual(table.numberOfRows, 30)

        view.field.stringValue = "Agent 27"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: view.field))
        XCTAssertEqual(table.numberOfRows, 30)
        var opened: URL?
        view.onOpen = { file, _, _ in opened = file }
        XCTAssertTrue(view.control(view.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertNil(opened)
        for _ in 0..<100 where opened == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(opened?.lastPathComponent, "A.md")
        XCTAssertEqual(table.numberOfRows, 2)
        let clear = try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("clearSearch")
        })
        clear.performClick(nil)
        XCTAssertEqual(view.field.stringValue, "")
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertTrue(clear.isHidden)
    }

    @MainActor
    func testHitRowsShareAnInsetAndUseTextEmphasis() throws {
        _ = NSApplication.shared
        let file = try XCTUnwrap(search("work", text: "## work\n#work\n- work"))
        let row = SearchRow(frame: NSRect(x: 0, y: 0, width: 190, height: 27))
        var origins = Set<CGFloat>()
        XCTAssertEqual(file.hits.count, 3)
        for hit in file.hits {
            row.configure(file, hit: hit)
            row.layoutSubtreeIfNeeded()
            let title = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "work" })
            origins.insert(title.frame.minX)
            XCTAssertNotNil(title.attributedStringValue.attribute(.backgroundColor, at: 0, effectiveRange: nil))
            row.backgroundStyle = .emphasized
            XCTAssertEqual(title.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                           .alternateSelectedControlTextColor)
            row.backgroundStyle = .normal
        }
        XCTAssertEqual(origins.count, 1)
    }

    @MainActor
    func testSidebarSearchAtNarrowWidth() throws {
        _ = NSApplication.shared
        let navigator = ProjectNavigatorView()
        let controller = SidebarViewController(navigator: navigator)
        let saved = UserDefaults.standard.object(forKey: "Sidebar.Mode")
        defer { UserDefaults.standard.set(saved, forKey: "Sidebar.Mode") }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 250, height: 640),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 250, height: 640))
        controller.attachNavigator(navigator)
        controller.setMode(.search)
        controller.view.layoutSubtreeIfNeeded()
        let search = navigator.searchView
        for inset: CGFloat in [48, 64, 0] {
            controller.view.additionalSafeAreaInsets.top = inset
            controller.view.layoutSubtreeIfNeeded()
            let pane = search.convert(search.bounds, to: controller.view)
            XCTAssertEqual(controller.view.bounds.maxY - pane.maxY, inset, accuracy: 1)
            XCTAssertEqual(pane.minY, 0, accuracy: 1)
        }
        XCTAssertEqual(search.bounds.width, 250)
        XCTAssertFalse(search.isHidden)
        XCTAssertTrue(navigator.isHidden)
        XCTAssertTrue(search.chips.isEmpty)
        XCTAssertLessThan(search.field.frame.maxX, search.filter.frame.minX)
        XCTAssertTrue(search.bounds.contains(search.filter.frame))
        XCTAssertEqual(search.menuOptions.items.filter { $0.action != nil }.count, 11)
        search.changeOption(search.scopes[Engine.Scope.headings.rawValue])
        for item in search.toggles { search.changeOption(item) }
        let recent = try XCTUnwrap(search.menuOptions.items.last(where: { $0.title == NSLocalizedString("Recently Modified", comment: "") }))
        search.changeOption(recent)
        search.layoutSubtreeIfNeeded()
        XCTAssertEqual(search.chips.count, 5)
        XCTAssertTrue(search.chips.allSatisfy { search.bounds.contains($0.frame) && $0.frame.width > 0 })
        XCTAssertEqual(search.filter.contentTintColor, .controlAccentColor)
        for _ in 0..<5 { search.chips.first?.performClick(nil) }
        XCTAssertTrue(search.chips.isEmpty)
        XCTAssertEqual(search.scopes[0].state, .on)
        XCTAssertEqual(recent.state, .off)
        search.searchTag("work notes")
        XCTAssertEqual(search.field.stringValue, "tag:\"#work notes\"")
        search.field.stringValue = "routing"
        controller.focusRows(returnToDocument: {})
        XCTAssertEqual(search.field.currentEditor()?.selectedRange, NSRange(location: 0, length: 7))
        controller.setMode(.files)
        XCTAssertTrue(search.isHidden)
        XCTAssertFalse(navigator.isHidden)
        controller.setMode(.outline)
        XCTAssertTrue(search.isHidden)
        XCTAssertTrue(navigator.isHidden)
    }
}
