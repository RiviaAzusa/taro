import XCTest
@testable import MarkdownHelpers

@MainActor
final class SearchPerformanceTests: XCTestCase {
    func testWorkspaceSearch() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TARO_SEARCH_BENCH"] != nil)
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let root = base.appending(path: "notes")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let index = WorkspaceContentIndex(directory: base.appending(path: ".cache"))
        let body = String(repeating: "日常笔记 Markdown notes about the project and current progress.\n", count: 120)
        for i in 0..<1000 {
            let text = "# 笔记 \(i)\n" + body + (i % 100 == 0 ? "数据库配置" : "")
            try text.write(to: root.appending(path: "\(i).md"), atomically: false, encoding: .utf8)
        }
        for query in ["数据库", "数据库", "数据", "missing", "project"] {
            let start = ContinuousClock.now
            var firstCount = 0
            let groups = try await ProjectSearchEngine.search(root: root, query: query, options: .init(), index: index) { first in
                firstCount = first.count
                print("Search preview", query, start.duration(to: .now), first.count)
            }
            print("Search benchmark", query, start.duration(to: .now), groups.count)
            if query == "project" {
                XCTAssertGreaterThan(firstCount, 0)
                XCTAssertLessThan(firstCount, groups.count)
                XCTAssertEqual(groups.reduce(0) { $0 + $1.count }, 120_000)
            }
            await index.flush()
            XCTAssertEqual(groups.count, query == "project" ? 1000 : query == "missing" ? 0 : 10)
        }
    }
}
