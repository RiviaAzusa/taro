import XCTest
@testable import MarkdownHelpers

@MainActor
final class WorkspaceContentIndexTests: XCTestCase {
    private let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var root: URL { base.appending(path: "notes") }
    private var cache: URL { base.appending(path: "cache") }

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: base)
    }

    private func write(_ path: String, _ text: String, time: TimeInterval = 100) throws {
        let file = root.appending(path: path)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)],
                                              ofItemAtPath: file.path)
    }

    func testTrigramsNarrowCandidatesAcrossFieldsAndSurviveRestart() async throws {
        try write("book.md", "---\ntags: [work/notes]\n---\n# A **bold** title\n数据库配置 a\"b")
        try write("other.md", "数据库管理")
        try write("third.md", "unrelated")
        let index = WorkspaceContentIndex(directory: cache)
        _ = try await index.snapshot(for: root)
        await index.flush()
        for store in [index, WorkspaceContentIndex(directory: cache)] {
            for literal in ["数据库配置", "A BOLD TITLE", "work/notes", "BOOK.md", "a\"b"] {
                let entries = try await store.snapshot(for: root, literals: [literal])
                XCTAssertEqual(entries.map(\.path), ["book.md"], literal)
            }
            let pair = try await store.snapshot(for: root, literals: ["数据"])
            XCTAssertEqual(pair.map(\.path).sorted(), ["book.md", "other.md"])
            let single = try await store.snapshot(for: root, literals: ["数"])
            XCTAssertEqual(single.count, 3)
        }
    }

    func testIndexUpdatesRemoveOldTermsAndDeletedDocuments() async throws {
        let index = WorkspaceContentIndex(directory: cache)
        try write("one.md", "before")
        try write("two.md", "deleted")
        _ = try await index.snapshot(for: root)
        await index.flush()
        try write("one.md", "after", time: 300)
        try FileManager.default.removeItem(at: root.appending(path: "two.md"))
        try await expect(index, ["one.md": "after"])
        await index.flush()
        for word in ["before", "deleted", "after"] {
            let entries = try await index.snapshot(for: root, literals: [word])
            XCTAssertEqual(entries.map(\.path), word == "after" ? ["one.md"] : [])
        }
    }

    func testUnavailableCacheStillSearchesInMemory() async throws {
        try write("book.md", "测试")
        try Data().write(to: cache)
        let index = WorkspaceContentIndex(directory: cache)
        let entries = try await index.snapshot(for: root, literals: ["测试"])
        XCTAssertEqual(entries.first?.body, "测试")
    }

    func testColdCacheReusesUnchangedEntriesAndReconcilesMetadata() async throws {
        try write("a.md", "# Old\n#work")
        try write("b.md", "old")
        try write("c.md", "old")
        try write("gone.md", "old")
        try write("skip.txt", "ignored")
        try FileManager.default.createDirectory(at: root.appending(path: "vendor"), withIntermediateDirectories: true)
        try write("vendor/skip.md", "ignored")
        let index = WorkspaceContentIndex(directory: cache)
        let entries = try await index.snapshot(for: root)
        XCTAssertEqual(entries.count, 4)
        await index.flush()
        let files = try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 6)
        // A same-size replacement with the original timestamp distinguishes a cache hit from a reparse.
        try write("a.md", "# New\n#home")
        try write("b.md", "new", time: 200)
        try write("c.md", "longer")
        try FileManager.default.removeItem(at: root.appending(path: "gone.md"))
        let cold = WorkspaceContentIndex(directory: cache)
        let restored = try await cold.snapshot(for: root)
        await cold.flush()
        XCTAssertEqual(restored.count, 3)
        let a = try XCTUnwrap(restored.first { $0.path == "a.md" })
        XCTAssertEqual(a.headings.first?.title, "Old")
        XCTAssertEqual(a.tags.first?.name, "work")
        XCTAssertEqual(restored.first { $0.path == "b.md" }?.body, "new")
        XCTAssertEqual(restored.first { $0.path == "c.md" }?.body, "longer")
    }

    func testEventsRefreshEditsAdditionsAndDeletions() async throws {
        let index = WorkspaceContentIndex(directory: cache)
        try write("a.md", "before")
        try write("b.md", "delete")
        _ = try await index.snapshot(for: root)
        try write("a.md", "edited", time: 300)
        try await expect(index, ["a.md": "edited", "b.md": "delete"])
        try write("new.md", "added")
        try FileManager.default.removeItem(at: root.appending(path: "b.md"))
        try await expect(index, ["a.md": "edited", "new.md": "added"])
        await index.flush()
    }

    private func expect(_ index: WorkspaceContentIndex, _ bodies: [String: String]) async throws {
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(40))
            let entries = try await index.snapshot(for: root)
            if Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.body) }) == bodies { return }
        }
        XCTFail("FSEvents did not deliver \(bodies)")
    }

    func testIndexedSearchHandlesRenderedHeadingsTagsAndLineAnchors() async throws {
        try write("book.md", "---\ntags: [work/notes]\n---\n## A **bold** title\n> - 🍎 target target\nexact\n#work")
        try write("other.md", "unrelated")
        let results = try await ProjectSearchEngine.search(root: root, query: "A bold title", options: .init())
        XCTAssertEqual(results.first?.hits.first?.line, 4)
        for pattern in ["^exact$", #"\Aexact\z"#] {
            let matches = try await ProjectSearchEngine.search(root: root, query: pattern, options: .init(regex: true))
            XCTAssertEqual(matches.first?.hits.first?.bodyLine, 3)
        }
        let matches = try await ProjectSearchEngine.search(root: root, query: "file:book tag:#work target", options: .init())
        XCTAssertEqual(matches.first?.count, 5)
        let hit = try XCTUnwrap(matches.first?.hits.first { $0.line == 5 })
        XCTAssertEqual(hit.text, "🍎 target target")
        XCTAssertEqual(hit.ranges.map { (hit.text as NSString).substring(with: $0) }, ["target", "target"])
        let task = Task { try await ProjectSearchEngine.search(root: root, query: "target", options: .init()) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
