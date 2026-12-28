import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class ProjectTagsTests: XCTestCase {
    func testFrontmatterAndProse() {
        let markdown = """
        ---
        tags: [work/prd, "#review", #产品/需求] # note
        ---
        # Heading #skip
        #work/spec #产品/需求 #fff #ff00aa #1c1c1c &#123; &amp;
        [#hidden](notes.md#section) `#code` https://example.org/#fragment
        ~~~
        #example
        ~~~

        - #todo
        > #review
        """
        XCTAssertEqual(MarkdownTagParser.parse(markdown).map(\.name),
                       ["work/prd", "review", "产品/需求", "work/spec", "产品/需求", "todo", "review"])
        XCTAssertEqual(MarkdownTagParser.parse("---\ntags: 'design notes'\n---").map(\.name), ["design notes"])
        for value in ["#work, #review", "'work, review'", "\n  - '#work'\n  - review"] {
            XCTAssertEqual(MarkdownTagParser.parse("---\ntags: \(value)\n---").map(\.name), ["work", "review"])
        }
    }

    func testParentCountsAndOrdering() throws {
        var index = ProjectTagIndex()
        index.add("A.md", tags: ["work/prd", "work/spec", "work", "work/prd"])
        index.add("B.md", tags: ["work/prd", "draft"])
        let work = try XCTUnwrap(index.tree().first)
        XCTAssertEqual(work.path, "work")
        XCTAssertEqual(work.documents, ["A.md", "B.md"])
        XCTAssertEqual(work.children.map(\.documents), [["A.md", "B.md"], ["A.md"]])
        XCTAssertEqual(index.tree(order: .name).map(\.name), ["draft", "work"])
        XCTAssertEqual(index.tree(filter: "SPEC").first?.children.map(\.path), ["work/spec"])
        XCTAssertTrue(index.tree(filter: "missing").isEmpty)
    }

    func testSearchIncludesOnlySelectedBranch() throws {
        let search = try ProjectSearchEngine(query: "tag:#work")
        let result = search.match(url: URL(filePath: "/A.md"), path: "A.md") { "#work #work/prd #homework #workshop" }
        XCTAssertEqual(result?.hits.map(\.text), ["work", "work/prd"])
    }

    func testScanReadsSavedChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "doc.md")
        try "#first".write(to: file, atomically: true, encoding: .utf8)
        let first = try await ProjectTagIndex.scan(root: root)
        XCTAssertEqual(first.tree().map(\.name), ["first"])
        try "#second".write(to: file, atomically: true, encoding: .utf8)
        try "#skip".write(to: root.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
        let second = try await ProjectTagIndex.scan(root: root)
        XCTAssertEqual(second.tree().map(\.name), ["second"])
    }

    func testNarrowSidebarAndSearchHandoff() throws {
        _ = NSApplication.shared
        let saved = UserDefaults.standard.object(forKey: "Sidebar.Mode")
        defer { UserDefaults.standard.set(saved, forKey: "Sidebar.Mode") }
        let frame = NSRect(x: 0, y: 0, width: 260, height: 640)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let navigator = ProjectNavigatorView()
        let sidebar = SidebarViewController(navigator: navigator)
        window.contentViewController = sidebar
        window.setContentSize(frame.size)
        sidebar.attachNavigator(navigator)
        sidebar.setMode(.tags)
        XCTAssertEqual(sidebar.currentMode.rawValue, 3)
        let view = navigator.tagsView
        var index = ProjectTagIndex()
        index.add("Docs/A.md", tags: ["工作/需求", "工作/周报"])
        view.display(index)
        view.select("工作/需求")
        sidebar.view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isHidden)
        XCTAssertTrue(navigator.searchView.isHidden)
        XCTAssertEqual(view.bounds.size, frame.size)
        XCTAssertEqual(view.tree.numberOfRows, 3)
        XCTAssertEqual(view.list.numberOfRows, 1)
        let tree = try XCTUnwrap(view.tree.enclosingScrollView)
        let list = try XCTUnwrap(view.list.enclosingScrollView)
        XCTAssertTrue(view.bounds.contains(tree.frame))
        XCTAssertTrue(view.bounds.contains(list.frame))
        XCTAssertLessThan(tree.frame.maxY, list.frame.minY)
        view.onSearch?("工作/需求")
        XCTAssertTrue(view.isHidden)
        XCTAssertEqual(sidebar.currentMode, .search)
        XCTAssertEqual(navigator.searchView.field.stringValue, "tag:#工作/需求")
    }
}
